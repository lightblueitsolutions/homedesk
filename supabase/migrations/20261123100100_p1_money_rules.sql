-- P1 money 2/5: the calculations every money screen and rule uses (Phase 1 sections 9.2 to 9.6).
-- Tier C (money). One function per rule, used by the screens, the completion check and the
-- reminders alike, so a number can never mean two things.

-- ---------------------------------------------------------------------------
-- Small shared pieces
-- ---------------------------------------------------------------------------

-- The bill a job belongs to: its trip when it has one (one grand total, paid once), else itself.
create or replace function app.money_bill_id(p_job public.jobs) returns uuid
language sql immutable
set search_path = ''
as $$ select coalesce(p_job.trip_id, p_job.id) $$;

-- The open business day of a branch (Phase 1 section 9.6): today in the tenant's time zone, or the
-- next day that is not closed. A closed day never receives anything new.
create or replace function app.money_open_date(p_tenant_id uuid, p_branch_id uuid) returns date
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_day date := app.tenant_today(p_tenant_id);
begin
  while exists (select 1 from public.day_closes d
                where d.tenant_id = p_tenant_id and d.branch_id = p_branch_id and d.business_date = v_day) loop
    v_day := v_day + 1;
  end loop;
  return v_day;
end;
$$;

comment on function app.money_open_date(uuid, uuid) is
  'The business date new money rows of a branch get: today (tenant time zone) or the next day not yet closed.';

-- Serialises money writes of one branch against its day close: writers share, the close is alone.
create or replace function app.money_lock_branch(p_branch_id uuid, p_exclusive boolean default false) returns void
language plpgsql
set search_path = ''
as $$
begin
  if p_exclusive then
    perform pg_advisory_xact_lock(hashtextextended('homedesk.money.branch:' || p_branch_id::text, 0));
  else
    perform pg_advisory_xact_lock_shared(hashtextextended('homedesk.money.branch:' || p_branch_id::text, 0));
  end if;
end;
$$;

-- Serialises everything that takes cash out of one person's (or driver's) hand.
create or replace function app.money_lock_holder(p_holder_id uuid) returns void
language sql
set search_path = ''
as $$ select pg_advisory_xact_lock(hashtextextended('homedesk.money.holder:' || p_holder_id::text, 0)) $$;

-- ---------------------------------------------------------------------------
-- The bill (Phase 1 sections 9.2, 7.5): grand total = invoice rows + delivery fee; paid = payments.
-- Rows of a cancelled job leave the total; the delivery fee stays while any job of the bill went.
-- ---------------------------------------------------------------------------

create or replace function app.money_bill_totals(p_tenant_id uuid, p_bill_id uuid,
  out invoice_amount numeric, out delivery_fee_amount numeric, out grand_total_amount numeric,
  out paid_amount numeric, out balance_due_amount numeric, out has_live_job boolean)
language plpgsql stable security definer
set search_path = ''
as $$
begin
  select coalesce(sum(r.amount), 0) into invoice_amount
  from public.invoice_rows r
  join public.jobs j on j.tenant_id = r.tenant_id and j.id = r.job_id
  where r.tenant_id = p_tenant_id and r.bill_id = p_bill_id and j.cancelled_at is null;

  select exists (select 1 from public.jobs j
                 where j.tenant_id = p_tenant_id and coalesce(j.trip_id, j.id) = p_bill_id and j.cancelled_at is null
                   and (j.id = p_bill_id or j.trip_id = p_bill_id))
    into has_live_job;

  select case when has_live_job then coalesce((select f.amount from public.delivery_fees f
                                               where f.tenant_id = p_tenant_id and f.bill_id = p_bill_id
                                               order by f.created_at desc, f.id desc limit 1), 0)
              else 0 end
    into delivery_fee_amount;

  select coalesce(sum(p.signed_amount), 0) into paid_amount
  from public.payments p where p.tenant_id = p_tenant_id and p.bill_id = p_bill_id;

  grand_total_amount := invoice_amount + delivery_fee_amount;
  balance_due_amount := grand_total_amount - paid_amount;
end;
$$;

comment on function app.money_bill_totals(uuid, uuid) is
  'Grand total (invoice rows of jobs not cancelled + delivery fee), paid, and balance due of one bill.';

-- Net invoice amount of one job (its rows and their corrections).
create or replace function app.money_job_invoice_amount(p_tenant_id uuid, p_job_id uuid) returns numeric
language sql stable security definer
set search_path = ''
as $$
  select coalesce(sum(r.amount), 0) from public.invoice_rows r where r.tenant_id = p_tenant_id and r.job_id = p_job_id
$$;

-- The job's share of its bill's delivery fee: split equally across the jobs of the trip that went
-- (Phase 1 section 7.5). For the earnings module.
create or replace function app.money_job_delivery_fee_share(p_job_id uuid) returns numeric
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_job   public.jobs;
  v_bill  uuid;
  v_fee   numeric;
  v_went  integer;
begin
  select * into v_job from public.jobs where id = p_job_id;
  if v_job.id is null or v_job.cancelled_at is not null then
    return 0;
  end if;
  v_bill := app.money_bill_id(v_job);
  select t.delivery_fee_amount into v_fee from app.money_bill_totals(v_job.tenant_id, v_bill) t;
  select count(*) into v_went from public.jobs j
  where j.tenant_id = v_job.tenant_id and coalesce(j.trip_id, j.id) = v_bill and j.cancelled_at is null;
  return round(v_fee / greatest(v_went, 1), 2);
end;
$$;

-- ---------------------------------------------------------------------------
-- Completion (Phase 1 section 7.6): at least one invoice row, or "No invoice for this job" with a
-- reason; and the balance due is zero (the remaining amount is recorded with a mode). This replaces
-- the jobs module's empty hook.
-- ---------------------------------------------------------------------------

create or replace function app.job_money_blockers(p_job_id uuid) returns text[]
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_job  public.jobs;
  v_out  text[] := '{}';
  v_bal  numeric;
begin
  select * into v_job from public.jobs where id = p_job_id;
  if v_job.id is null then
    return v_out;
  end if;
  if not (app.money_job_invoice_amount(v_job.tenant_id, v_job.id) > 0
          or exists (select 1 from public.invoice_rows r
                     where r.tenant_id = v_job.tenant_id and r.job_id = v_job.id and r.row_kind = 'no_invoice')) then
    v_out := v_out || 'invoice_missing'::text;
  end if;
  select t.balance_due_amount into v_bal from app.money_bill_totals(v_job.tenant_id, app.money_bill_id(v_job)) t;
  if v_bal > 0 then
    v_out := v_out || 'balance_due'::text;
  end if;
  return v_out;
end;
$$;

comment on function app.job_money_blockers(uuid) is
  'Money reasons a job cannot be Completed yet: invoice_missing (no invoice row and no "No invoice"), balance_due.';

-- ---------------------------------------------------------------------------
-- Cash in hand (Phase 1 section 9.4) = cash-like payments a person collected in the field
-- - cash they handed over (confirmed) + reverse entries. Older than the company's overdue hours is
-- Overdue; handovers settle the oldest cash first, so the overdue part is what remains after the
-- cash collected within the overdue window.
-- ---------------------------------------------------------------------------

create or replace function app.money_staff_cash(p_tenant_id uuid, p_staff_id uuid, p_now timestamptz default now(),
  out cash_in_hand_amount numeric, out overdue_amount numeric, out oldest_collected_at timestamptz)
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_hours   integer;
  v_recent  numeric;
  v_running numeric := 0;
  v_row     record;
begin
  select ts.cash_overdue_after_hours into v_hours from public.tenant_settings ts where ts.tenant_id = p_tenant_id;
  select coalesce(sum(p.signed_amount), 0),
         coalesce(sum(p.signed_amount) filter (where p.created_at > p_now - make_interval(hours => coalesce(v_hours, 12))), 0)
    into cash_in_hand_amount, v_recent
  from public.payments p
  where p.tenant_id = p_tenant_id and p.collected_by_staff_id = p_staff_id and p.is_cash_like and not p.is_desk_collection;
  cash_in_hand_amount := cash_in_hand_amount - coalesce((
    select sum(case when h.kind = 'reverse' then -h.amount else h.amount end)
    from public.cash_handovers h where h.tenant_id = p_tenant_id and h.from_staff_id = p_staff_id), 0);
  overdue_amount := greatest(0, cash_in_hand_amount - greatest(v_recent, 0));
  oldest_collected_at := null;
  if cash_in_hand_amount > 0 then
    -- Walk back from the newest cash until the amount in hand is covered: that payment is the oldest held.
    for v_row in
      select p.created_at, p.signed_amount from public.payments p
      where p.tenant_id = p_tenant_id and p.collected_by_staff_id = p_staff_id and p.is_cash_like and not p.is_desk_collection
      order by p.created_at desc, p.id desc
    loop
      v_running := v_running + v_row.signed_amount;
      oldest_collected_at := v_row.created_at;
      exit when v_running >= cash_in_hand_amount;
    end loop;
  end if;
end;
$$;

comment on function app.money_staff_cash(uuid, uuid, timestamptz) is
  'Cash in hand of a staff member, the overdue part of it, and when the oldest cash still held was collected.';

create or replace function app.money_driver_cash(p_tenant_id uuid, p_driver_id uuid) returns numeric
language sql stable security definer
set search_path = ''
as $$
  select coalesce((select sum(p.signed_amount) from public.payments p
                   where p.tenant_id = p_tenant_id and p.collected_by_external_driver_id = p_driver_id and p.is_cash_like), 0)
       - coalesce((select sum(case when h.kind = 'reverse' then -h.amount else h.amount end) from public.cash_handovers h
                   where h.tenant_id = p_tenant_id and h.from_external_driver_id = p_driver_id), 0)
$$;

comment on function app.money_driver_cash(uuid, uuid) is
  'Cash an external driver collected and has not yet handed to the desk.';

-- Expected desk cash of a branch for one business day (Phase 1 section 9.6): cash-like money taken
-- at the desk + cash received from field staff and external drivers - reverse entries, that day.
create or replace function app.money_expected_desk_cash(p_tenant_id uuid, p_branch_id uuid, p_day date) returns numeric
language sql stable security definer
set search_path = ''
as $$
  select coalesce((select sum(p.signed_amount) from public.payments p
                   where p.tenant_id = p_tenant_id and p.branch_id = p_branch_id and p.business_date = p_day
                     and p.is_cash_like and p.is_desk_collection), 0)
       + coalesce((select sum(case when h.kind = 'reverse' then -h.amount else h.amount end) from public.cash_handovers h
                   where h.tenant_id = p_tenant_id and h.branch_id = p_branch_id and h.business_date = p_day), 0)
$$;

-- ---------------------------------------------------------------------------
-- Who may receive cash and close the day at a branch (Phase 1 sections 4.5, 4.6, 9.5).
-- Level 1 = "Receive cash handover"; a child branch's in-charge also may when the Owner switched
-- that on for the branch. Level 2 = "View all cash and overdue". Close = "Close the day" or the
-- in-charge's switch.
-- ---------------------------------------------------------------------------

create or replace function app.money_can_receive(p_branch_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce(app.has_permission('money.receive_handover') and app.can_see_branch(p_branch_id), false)
      or exists (select 1 from public.branches b
                 where b.tenant_id = app.current_tenant_id() and b.id = p_branch_id and b.is_active
                   and b.in_charge_staff_id = app.current_staff_id() and b.is_in_charge_cash_receiver)
$$;

create or replace function app.money_can_close(p_branch_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce(app.has_permission('money.close_day') and app.can_see_branch(p_branch_id), false)
      or exists (select 1 from public.branches b
                 where b.tenant_id = app.current_tenant_id() and b.id = p_branch_id and b.is_active
                   and b.in_charge_staff_id = app.current_staff_id() and b.is_in_charge_day_closer)
$$;

create or replace function app.money_is_level2(p_branch_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce(app.has_permission('money.view_all_cash') and app.can_see_branch(p_branch_id), false)
$$;

-- Staff of a branch (working in it or managing it) who hold a permission, without the Owner unless
-- they work there. For reminders.
create or replace function app.money_branch_managers(p_tenant_id uuid, p_branch_id uuid) returns setof uuid
language sql stable security definer
set search_path = ''
as $$
  select distinct bm.staff_id
  from public.branch_managers bm
  join public.branches b on b.tenant_id = bm.tenant_id and b.id = p_branch_id
  join public.staff_profiles sp on sp.tenant_id = bm.tenant_id and sp.id = bm.staff_id and sp.status = 'active'
  where bm.tenant_id = p_tenant_id and bm.is_active and (bm.branch_id = b.id or bm.branch_id = b.parent_branch_id)
$$;

-- ---------------------------------------------------------------------------
-- External driver cash limit (Phase 1 section 9.5): a job whose bill is not already fully paid
-- cannot go to an external driver whose cash not yet handed over is above the company limit,
-- unless a branch manager recorded an override with a reason for that bill (job or trip) and driver. Applies to
-- every route that sets the driver (it is a rule on the jobs table).
-- ---------------------------------------------------------------------------

-- The company's external driver cash limit, with the default when no setting row exists (review
-- of PR 15, N3: one rule everywhere).
create or replace function app.money_driver_limit(p_tenant_id uuid) returns numeric
language sql stable security definer
set search_path = ''
as $$
  select coalesce((select ts.external_driver_cash_limit_amount from public.tenant_settings ts
                   where ts.tenant_id = p_tenant_id), 5000.00)::numeric(14, 2)
$$;

create or replace function app.tg_jobs_driver_cash_limit() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_limit   numeric;
  v_pending numeric;
  v_totals  record;
  v_paid_up boolean;
begin
  if new.external_driver_id is null or new.external_driver_id is not distinct from old.external_driver_id
     or new.completed_at is not null or new.cancelled_at is not null then
    return new;
  end if;
  v_limit := app.money_driver_limit(new.tenant_id);
  v_pending := app.money_driver_cash(new.tenant_id, new.external_driver_id);
  if v_pending <= v_limit then
    return new;
  end if;
  select * into v_totals from app.money_bill_totals(new.tenant_id, coalesce(new.trip_id, new.id));
  v_paid_up := v_totals.invoice_amount > 0 and v_totals.balance_due_amount <= 0;
  if v_paid_up then
    return new;
  end if;
  -- An override recorded on any job of the bill covers the whole bill: dispatching a trip sets the
  -- driver on every job of it at once (review of PR 15, S4).
  if exists (select 1 from public.cash_limit_overrides o
             join public.jobs oj on oj.tenant_id = o.tenant_id and oj.id = o.job_id
             where o.tenant_id = new.tenant_id and o.external_driver_id = new.external_driver_id
               and coalesce(oj.trip_id, oj.id) = coalesce(new.trip_id, new.id)) then
    return new;
  end if;
  raise exception 'This external driver has cash above the company limit that is not handed over yet.'
    using errcode = '23514', hint = 'driver_cash_limit';
end;
$$;

create trigger jobs_driver_cash_limit before update of external_driver_id on public.jobs
  for each row execute function app.tg_jobs_driver_cash_limit();

-- ---------------------------------------------------------------------------
-- Rights: these are internal. The completion hook keeps the grant the jobs module gave it.
-- ---------------------------------------------------------------------------

revoke execute on function
  app.money_bill_id(public.jobs), app.money_open_date(uuid, uuid), app.money_lock_branch(uuid, boolean),
  app.money_lock_holder(uuid), app.money_bill_totals(uuid, uuid), app.money_job_invoice_amount(uuid, uuid),
  app.money_job_delivery_fee_share(uuid), app.money_staff_cash(uuid, uuid, timestamptz), app.money_driver_cash(uuid, uuid),
  app.money_expected_desk_cash(uuid, uuid, date), app.money_can_receive(uuid), app.money_can_close(uuid),
  app.money_is_level2(uuid), app.money_branch_managers(uuid, uuid), app.tg_jobs_driver_cash_limit(),
  app.money_driver_limit(uuid)
from public, anon, authenticated;
grant execute on function app.job_money_blockers(uuid) to authenticated;
grant execute on all functions in schema app to service_role;
