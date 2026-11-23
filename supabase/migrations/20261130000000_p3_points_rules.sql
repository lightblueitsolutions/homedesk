-- P3 step 3, loyalty points 1/3: database rules. Tier C (money, points).
-- Phase 3 document section 4; cards TC-P3M2-01 to TC-P3M2-06; decisions DL-927 to DL-940, DL-1030 to DL-1036.
--
-- Step 1 (PR 57) made loyalty_settings and the append-only point_entries. This step makes points a
-- working feature, whoever writes:
--   * the "Loyalty Points" payment mode is unlocked and follows the company's loyalty switch;
--   * a points payment line always has its point entries (checked when the change is saved);
--   * points are earned when a job is Completed, reversed when it is cancelled or written off;
--   * a points payment that is taken back gives the points back as a new batch;
--   * a nightly run writes expiry entries.
-- Nobody signed in can write points: the actions are in migration 2/3, behind a server-only door.

-- ===========================================================================
-- 1. Point entries: a "refund" batch (points given back when a points payment is taken back)
-- ===========================================================================

alter table public.point_entries drop constraint point_entries_entry_kind_check;
alter table public.point_entries add constraint point_entries_entry_kind_check
  check (entry_kind in ('earn', 'advance', 'referral', 'compensation', 'correction_plus', 'refund',
                        'redeem', 'expire', 'reverse', 'correction_minus'));
alter table public.point_entries alter column signed_points set expression as
  (case when entry_kind in ('earn', 'advance', 'referral', 'compensation', 'correction_plus', 'refund')
        then points else -points end);
alter table public.point_entries drop constraint point_entries_check;
alter table public.point_entries add constraint point_entries_batch_check
  check ((entry_kind in ('earn', 'advance', 'referral', 'compensation', 'correction_plus', 'refund')) = (batch_id is null));
alter table public.point_entries add constraint point_entries_refund_payment_check
  check (entry_kind <> 'refund' or payment_id is not null);

-- An earn batch keeps the sale it was earned on (the job's invoice less its points share), so a
-- later cut of the invoice or a Pay Later write-off takes back points at the batch's own rate
-- (review B4 and S6, DL-1035 and DL-1033). Null on batches written before this column existed.
alter table public.point_entries add column earn_base_amount numeric(14, 2)
  check (earn_base_amount is null or (entry_kind = 'earn' and earn_base_amount > 0));
comment on column public.point_entries.earn_base_amount is
  'Earn batches only: the sale the points were earned on (invoice less the share paid with points).';

-- One earn batch per job, whatever runs twice.
create unique index point_entries_earn_once_uq on public.point_entries (tenant_id, job_id) where entry_kind = 'earn';

-- ===========================================================================
-- 2. The Loyalty Points payment mode follows the company's loyalty switch (DL-927)
-- ===========================================================================

update public.payment_modes set is_locked = false, is_active = false where base_key = 'loyalty_points' and is_locked;
update public.payment_modes m set is_active = ls.is_loyalty_on
from public.loyalty_settings ls
where ls.tenant_id = m.tenant_id and m.base_key = 'loyalty_points' and m.is_active is distinct from ls.is_loyalty_on;

-- New companies get both later-phase modes unlocked and off.
create or replace function app.create_builtin_payment_modes(p_tenant_id uuid) returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.payment_modes (tenant_id, name, base_key, is_built_in, is_cash_like, is_active, is_locked, sort_order)
  values
    (p_tenant_id, 'Cash',           'cash',           true, true,  true,  false, 10),
    (p_tenant_id, 'UPI',            'upi',            true, false, true,  false, 20),
    (p_tenant_id, 'Card',           'card',           true, false, true,  false, 30),
    (p_tenant_id, 'Loyalty Points', 'loyalty_points', true, false, false, false, 40),
    (p_tenant_id, 'Pay Later',      'pay_later',      true, false, false, false, 50)
  on conflict do nothing;
end;
$$;

create or replace function app.tg_loyalty_settings_mode() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  perform set_config('app.loyalty_mode_writer', 'on', true);
  update public.payment_modes set is_active = new.is_loyalty_on
  where tenant_id = new.tenant_id and base_key = 'loyalty_points' and is_active is distinct from new.is_loyalty_on;
  perform set_config('app.loyalty_mode_writer', '', true);
  return null;
end;
$$;

create trigger loyalty_settings_mode after insert or update of is_loyalty_on on public.loyalty_settings
  for each row execute function app.tg_loyalty_settings_mode();

create or replace function app.tg_payment_modes_loyalty_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.base_key = 'loyalty_points' and new.is_active is distinct from old.is_active
     and current_setting('app.loyalty_mode_writer', true) is distinct from 'on' then
    raise exception 'Loyalty points are switched on and off in the loyalty settings.'
      using errcode = '42501', hint = 'loyalty_switch';
  end if;
  return new;
end;
$$;

create trigger payment_modes_loyalty_guard before update of is_active on public.payment_modes
  for each row execute function app.tg_payment_modes_loyalty_guard();

create or replace function app.tg_payment_mode_used() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_mode_id uuid := (to_jsonb(new) ->> tg_argv[0])::uuid;
  v_mode    record;
begin
  if v_mode_id is null then
    return null;
  end if;
  -- Lock the mode row so it cannot be switched off between this check and the commit.
  select pm.is_active, pm.is_locked, pm.base_key into v_mode
  from public.payment_modes pm
  where pm.tenant_id = new.tenant_id and pm.id = v_mode_id
  for share;
  if not found then
    raise exception 'This payment mode does not exist for this company.' using errcode = '23503';
  end if;
  if v_mode.is_locked then
    raise exception 'This payment mode is available in a later update.' using errcode = '23514';
  end if;
  -- Phase 1 rule (review P7-S1): nothing in a switched-off mode. One exception (DL-705, DL-929): a
  -- minus correction of a Pay Later or points line, so it can still be taken off after the Owner
  -- switches the feature off.
  if not v_mode.is_active
     and not (v_mode.base_key in ('pay_later', 'loyalty_points') and coalesce(to_jsonb(new) ->> 'kind', '') = 'correction_minus') then
    raise exception 'This payment mode is switched off.' using errcode = '23514';
  end if;
  update public.payment_modes
     set first_used_at = now()
   where tenant_id = new.tenant_id and id = v_mode_id and first_used_at is null;
  return null;
end;
$$;

-- ===========================================================================
-- 3. Balances: every batch with what is left of it, over a customer and the records merged into it
-- ===========================================================================

-- Points stay on the record they were written for (the merge never moves an append-only list), so
-- a customer's points are those of their whole family of merged records (DL-936).
create or replace function app.points_batches(p_tenant_id uuid, p_customer_id uuid)
returns table (batch_id uuid, customer_id uuid, branch_id uuid, entry_kind text, expires_on date,
               created_at timestamptz, points numeric, taken_back numeric, left_points numeric)
language sql stable security definer
set search_path = ''
as $$
  select b.id, b.customer_id, b.branch_id, b.entry_kind, b.expires_on, b.created_at, b.points,
         coalesce(sum(m.points) filter (where m.entry_kind in ('expire', 'reverse')), 0),
         b.points + coalesce(sum(m.signed_points), 0)
  from public.point_entries b
  left join public.point_entries m on m.tenant_id = b.tenant_id and m.batch_id = b.id
  where b.tenant_id = p_tenant_id
    and b.customer_id = any (app.customer_family_ids(p_tenant_id, p_customer_id))
    and b.batch_id is null
  group by b.id
$$;

-- Points the customer can spend today: what is left of batches not yet expired. A batch below zero
-- (points reversed after they were spent) counts against the rest (section 4.2) for as long as it
-- is below zero, whatever its own expiry date: a debt never expires (review B3, DL-1032).
create or replace function app.points_available(p_tenant_id uuid, p_customer_id uuid) returns numeric
language sql stable security definer
set search_path = ''
as $$
  select greatest(coalesce(sum(b.left_points), 0), 0)::numeric(14, 2)
  from app.points_batches(p_tenant_id, p_customer_id) b
  where b.left_points < 0 or b.expires_on is null or b.expires_on >= app.tenant_today(p_tenant_id)
$$;

-- The balance shown on the customer card: every entry, so it can be below zero (shown in red).
create or replace function app.points_balance(p_tenant_id uuid, p_customer_id uuid) returns numeric
language sql stable security definer
set search_path = ''
as $$
  select coalesce(sum(e.signed_points), 0)::numeric(14, 2)
  from public.point_entries e
  where e.tenant_id = p_tenant_id and e.customer_id = any (app.customer_family_ids(p_tenant_id, p_customer_id))
$$;

-- One change at a time per customer family: earn, spend, reverse, expire and corrections lock the
-- family's active record first.
create or replace function app.points_lock(p_tenant_id uuid, p_customer_id uuid) returns uuid
language plpgsql security definer
set search_path = ''
as $$
declare
  v_active uuid := coalesce(app.pay_later_active_customer(p_tenant_id, p_customer_id), p_customer_id);
begin
  perform pg_advisory_xact_lock(hashtextextended('points:' || p_tenant_id::text || ':' || v_active::text, 0));
  return v_active;
end;
$$;

-- The staff member to stamp on an entry written by a rule: the signed-in person of the same company.
create or replace function app.points_actor(p_tenant_id uuid) returns uuid
language sql stable security definer
set search_path = ''
as $$ select case when app.current_tenant_id() = p_tenant_id then app.current_staff_id() end $$;

-- Takes points from a customer's batches, nearest expiry first (never-expiring last), oldest first
-- within a day. Writes one movement per batch it takes from. Refuses when there are not enough.
create or replace function app.points_take(p_tenant_id uuid, p_customer_id uuid, p_points numeric, p_kind text,
                                           p_branch_id uuid, p_job_id uuid, p_payment_id uuid, p_reason text,
                                           p_key uuid) returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_left  numeric := p_points;
  v_batch record;
  v_take  numeric;
begin
  if app.points_available(p_tenant_id, p_customer_id) < p_points then
    perform app.jobs_fail('points_not_enough', 'The customer does not have that many points.');
  end if;
  for v_batch in
    select b.* from app.points_batches(p_tenant_id, p_customer_id) b
    where b.left_points > 0 and (b.expires_on is null or b.expires_on >= app.tenant_today(p_tenant_id))
    order by b.expires_on nulls last, b.created_at, b.batch_id
  loop
    v_take := least(v_left, v_batch.left_points);
    insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, batch_id, job_id, payment_id,
                                      reason, business_date, request_key, created_by)
    values (p_tenant_id, p_branch_id, v_batch.customer_id, p_kind, v_take, v_batch.batch_id, p_job_id, p_payment_id,
            p_reason, app.money_open_date(p_tenant_id, p_branch_id),
            md5(p_key::text || ':' || v_batch.batch_id::text)::uuid, app.points_actor(p_tenant_id));
    v_left := v_left - v_take;
    exit when v_left <= 0;
  end loop;
end;
$$;

-- ===========================================================================
-- 4. Points payment lines and their entries (DL-931)
-- ===========================================================================

-- A line in the Loyalty Points mode is a final payment (points spent) or a minus correction of one
-- (points given back); only the points actions write them. Refused at once otherwise.
create or replace function app.tg_payments_points_kind() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_is_pts boolean;
  v_orig   public.payments;
begin
  select m.base_key = 'loyalty_points' into v_is_pts from public.payment_modes m
  where m.tenant_id = new.tenant_id and m.id = new.payment_mode_id;
  if not coalesce(v_is_pts, false) then
    return new;
  end if;
  if current_setting('app.points_writer', true) is distinct from 'on' then
    raise exception 'Points are used with the customer''s code, from "Use points".'
      using errcode = '23514', hint = 'points_use_redeem';
  end if;
  -- A final payment spends points; a refund in points turns money paid above the bill (an advance
  -- of a cancelled job) into points that never expire (section 4.2 "Advance points", DL-940).
  if new.kind in ('final', 'refund') then
    return new;
  end if;
  select * into v_orig from public.payments o where o.tenant_id = new.tenant_id and o.id = new.corrects_payment_id;
  if new.kind = 'correction_minus' and v_orig.kind = 'final' and v_orig.payment_mode_id = new.payment_mode_id then
    return new;
  end if;
  raise exception 'Points are used only for the final payment.' using errcode = '23514', hint = 'points_final_only';
end;
$$;

create trigger payments_points_kind before insert on public.payments
  for each row execute function app.tg_payments_points_kind();

-- Checked when the change is saved: a points line has point entries for exactly its amount (spent
-- for a final, given back for a correction), for the customer of its job. So points can never pay
-- a bill without leaving the customer, or the other way round, whatever code writes the rows. The
-- check runs for every new points line and again for every new point entry that names a payment,
-- so a second movement for a line that already exists is refused too (review B1, DL-1030).
create or replace function app.points_line_check(p_tenant_id uuid, p_payment_id uuid) returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_pay    public.payments;
  v_is_pts boolean;
  v_kind   text;
  v_sum    numeric;
begin
  select * into v_pay from public.payments p where p.tenant_id = p_tenant_id and p.id = p_payment_id;
  select m.base_key = 'loyalty_points' into v_is_pts from public.payment_modes m
  where m.tenant_id = p_tenant_id and m.id = v_pay.payment_mode_id;
  if not coalesce(v_is_pts, false) then
    raise exception 'Point entries can only name a points payment line.' using errcode = '23514', hint = 'points_entry_missing';
  end if;
  v_kind := case v_pay.kind when 'final' then 'redeem' when 'refund' then 'advance' else 'refund' end;
  select coalesce(sum(e.points), 0) into v_sum
  from public.point_entries e
  join public.jobs j on j.tenant_id = p_tenant_id and j.id = v_pay.job_id
  where e.tenant_id = p_tenant_id and e.payment_id = v_pay.id and e.entry_kind = v_kind
    and e.customer_id = any (app.customer_family_ids(p_tenant_id, j.customer_id));
  if v_sum <> v_pay.amount
     or exists (select 1 from public.point_entries e where e.tenant_id = p_tenant_id and e.payment_id = v_pay.id
                and e.entry_kind <> v_kind) then
    raise exception 'A points payment line must move the customer''s points by the same amount.'
      using errcode = '23514', hint = 'points_entry_missing';
  end if;
end;
$$;

create or replace function app.tg_payments_points_entries() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if exists (select 1 from public.payment_modes m where m.tenant_id = new.tenant_id and m.id = new.payment_mode_id
             and m.base_key = 'loyalty_points') then
    perform app.points_line_check(new.tenant_id, new.id);
  end if;
  return null;
end;
$$;

create constraint trigger payments_points_entries after insert on public.payments
  deferrable initially deferred
  for each row execute function app.tg_payments_points_entries();

create or replace function app.tg_point_entries_line() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  perform app.points_line_check(new.tenant_id, new.payment_id);
  return null;
end;
$$;

create constraint trigger point_entries_line after insert on public.point_entries
  deferrable initially deferred
  for each row when (new.payment_id is not null)
  execute function app.tg_point_entries_line();

-- Gives back points of a points payment line: a minus correction of the line and a "refund" batch
-- that expires on the latest expiry of the batches the points came from (never, if any never
-- expired) (DL-930). Used when a job is cancelled and by the "Give points back" action.
create or replace function app.points_give_back(p_pay public.payments, p_points numeric, p_reason text, p_key uuid)
returns uuid
language plpgsql security definer
set search_path = ''
as $$
declare
  v_job     public.jobs;
  v_corr    uuid;
  v_expires date;
  v_never   boolean;
  v_cust    uuid;
begin
  select * into v_job from public.jobs j where j.tenant_id = p_pay.tenant_id and j.id = p_pay.job_id;
  select bool_or(b.expires_on is null), max(b.expires_on), (array_agg(r.customer_id order by r.points desc))[1]
    into v_never, v_expires, v_cust
  from public.point_entries r
  join public.point_entries b on b.tenant_id = r.tenant_id and b.id = r.batch_id
  where r.tenant_id = p_pay.tenant_id and r.payment_id = p_pay.id and r.entry_kind = 'redeem';
  -- The line is written like Phase 2's Pay Later reversal: same branch, same collector, by the person
  -- acting (or, for a rule with nobody signed in, the person who took the points).
  perform app.money_lock_branch(p_pay.branch_id);
  perform set_config('app.points_writer', 'on', true);
  insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                               collected_by_staff_id, collected_by_external_driver_id, is_desk_collection,
                               corrects_payment_id, reason, business_date, request_key, created_by)
  values (p_pay.tenant_id, p_pay.branch_id, p_pay.job_id, p_pay.bill_id, 'correction_minus', p_pay.payment_mode_id,
          p_pay.is_cash_like, p_points, p_pay.collected_by_staff_id, p_pay.collected_by_external_driver_id,
          p_pay.is_desk_collection, p_pay.id, p_reason, app.money_open_date(p_pay.tenant_id, p_pay.branch_id), p_key,
          coalesce(app.points_actor(p_pay.tenant_id), p_pay.created_by))
  returning id into v_corr;
  perform set_config('app.points_writer', '', true);
  insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, expires_on, job_id, payment_id,
                                    reason, business_date, request_key, created_by)
  values (p_pay.tenant_id, p_pay.branch_id, coalesce(v_cust, v_job.customer_id), 'refund', p_points,
          case when coalesce(v_never, false) then null else v_expires end, v_job.id, v_corr, p_reason,
          app.money_open_date(p_pay.tenant_id, p_pay.branch_id), md5(p_key::text || ':refund')::uuid,
          coalesce(app.points_actor(p_pay.tenant_id), p_pay.created_by));
  return v_corr;
end;
$$;

-- What is still in a points line (amount less what was already given back).
create or replace function app.points_line_left(p_pay public.payments) returns numeric
language sql stable security definer
set search_path = ''
as $$
  select p_pay.amount - coalesce((select sum(c.amount) from public.payments c
                                  where c.tenant_id = p_pay.tenant_id and c.corrects_payment_id = p_pay.id
                                    and c.kind = 'correction_minus'), 0)
$$;

-- ===========================================================================
-- 5. Earning at Completed (section 4.2; DL-928)
-- ===========================================================================

-- The sale a job earns on: its invoice amount, less the share of its bill paid with points.
-- p_add is added to both the job's invoice and the bill's (the sale just before a correction row).
create or replace function app.points_earn_base(p_job public.jobs, p_add numeric default 0) returns numeric
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_bill     uuid := coalesce(p_job.trip_id, p_job.id);
  v_inv      numeric;
  v_bill_inv numeric;
  v_pts_paid numeric;
begin
  v_inv := coalesce(app.money_job_invoice_amount(p_job.tenant_id, p_job.id), 0) + p_add;
  if v_inv <= 0 then
    return 0;
  end if;
  select coalesce(sum(r.amount), 0) + p_add into v_bill_inv
  from public.invoice_rows r
  join public.jobs j on j.tenant_id = r.tenant_id and j.id = r.job_id
  where r.tenant_id = p_job.tenant_id and r.bill_id = v_bill and j.cancelled_at is null;
  select coalesce(sum(p.signed_amount), 0) into v_pts_paid
  from public.payments p
  join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
  where p.tenant_id = p_job.tenant_id and p.bill_id = v_bill and m.base_key = 'loyalty_points';
  return greatest(v_inv - case when v_bill_inv > 0 then least(v_pts_paid, v_bill_inv) * v_inv / v_bill_inv else 0 end, 0);
end;
$$;

-- When a job is first Completed, the customer earns the company's percentage of the job's recorded
-- sale (app.points_earn_base), rounded to 2 decimals, as one batch that expires after the
-- company's months (or never). The batch keeps the sale it was earned on. Nothing when loyalty is
-- off, the job's workspace is switched off for earning, the job's number is still pending, or the
-- bill went on Pay Later and Pay Later jobs do not earn.
create or replace function app.points_earn_for_job(p_job public.jobs) returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_set     public.loyalty_settings;
  v_bill    uuid := coalesce(p_job.trip_id, p_job.id);
  v_base    numeric;
  v_points  numeric;
  v_date    date;
begin
  select * into v_set from public.loyalty_settings s where s.tenant_id = p_job.tenant_id;
  if not coalesce(v_set.is_loyalty_on, false) or v_set.earn_percent <= 0
     or p_job.workspace_id = any (v_set.no_earn_workspace_ids) or p_job.is_number_pending then
    return;
  end if;
  if not v_set.is_earn_on_pay_later
     and exists (select 1 from public.payments p
                 join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
                 where p.tenant_id = p_job.tenant_id and p.bill_id = v_bill and p.kind = 'final'
                   and m.base_key = 'pay_later') then
    return;
  end if;
  v_base := round(app.points_earn_base(p_job), 2);
  v_points := round(v_base * v_set.earn_percent / 100, 2);
  if v_points <= 0 then
    return;
  end if;
  perform app.points_lock(p_job.tenant_id, p_job.customer_id);
  v_date := app.money_open_date(p_job.tenant_id, p_job.branch_id);
  insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, expires_on, job_id,
                                    business_date, request_key, created_by, earn_base_amount)
  values (p_job.tenant_id, p_job.branch_id, p_job.customer_id, 'earn', v_points,
          case when v_set.expiry_months is not null
               then (v_date + make_interval(months => v_set.expiry_months))::date end,
          p_job.id, v_date, md5('earn:' || p_job.id::text)::uuid, app.points_actor(p_job.tenant_id), v_base)
  on conflict do nothing;
end;
$$;

create or replace function app.tg_jobs_points_earn() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  perform app.points_earn_for_job(new);
  return null;
end;
$$;

create trigger jobs_points_earn after update of completed_at on public.jobs
  for each row when (old.completed_at is null and new.completed_at is not null and new.cancelled_at is null)
  execute function app.tg_jobs_points_earn();

-- ===========================================================================
-- 6. Cancelling a job gives back the points it was paid with (DL-932)
-- ===========================================================================

-- A Completed job cannot be cancelled (Phase 1 rule: a job is completed or cancelled, never both),
-- so the "cancelled after Completed" reversal of section 4.2 cannot arise; earned points are
-- reversed by a Pay Later write-off (section 7 below) or by the Owner's correction.

-- Takes back what is still standing of a batch (its points less what already expired or was
-- reversed). If the customer already spent them, their balance goes below zero by that amount and
-- shows in red (section 4.2).
create or replace function app.points_reverse_batch(p_tenant_id uuid, p_batch_id uuid, p_points numeric,
                                                    p_job_id uuid, p_reason text, p_key uuid) returns numeric
language plpgsql security definer
set search_path = ''
as $$
declare
  v_b    record;
  v_take numeric;
begin
  select b.* into v_b from public.point_entries e
  cross join lateral app.points_batches(e.tenant_id, e.customer_id) b
  where e.tenant_id = p_tenant_id and e.id = p_batch_id and b.batch_id = p_batch_id;
  v_take := least(coalesce(p_points, v_b.points), v_b.points - v_b.taken_back);
  if v_take is null or v_take <= 0 then
    return 0;
  end if;
  insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, batch_id, job_id, reason,
                                    business_date, request_key, created_by)
  values (p_tenant_id, v_b.branch_id, v_b.customer_id, 'reverse', v_take, p_batch_id, p_job_id, p_reason,
          app.money_open_date(p_tenant_id, v_b.branch_id), p_key, app.points_actor(p_tenant_id));
  return v_take;
end;
$$;

-- Points paid on a bill above what its live jobs now come to go back to the customer, newest line
-- first, before any money is refunded: when a job is cancelled, and when an invoice correction
-- leaves the bill paid above its total (review B2, DL-1031). Points never leave as money.
create or replace function app.points_give_back_over(p_job public.jobs, p_reason text, p_key_text text) returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_bill   uuid := coalesce(p_job.trip_id, p_job.id);
  v_totals record;
  v_over   numeric;
  v_pay    public.payments;
  v_left   numeric;
  v_take   numeric;
begin
  if not exists (select 1 from public.payments p
                 join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
                 where p.tenant_id = p_job.tenant_id and p.bill_id = v_bill and p.kind = 'final'
                   and m.base_key = 'loyalty_points') then
    return;
  end if;
  perform app.points_lock(p_job.tenant_id, p_job.customer_id);
  perform app.money_lock_holder(v_bill);
  select * into v_totals from app.money_bill_totals(p_job.tenant_id, v_bill);
  v_over := -v_totals.balance_due_amount;
  for v_pay in
    select p.* from public.payments p
    join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
    where p.tenant_id = p_job.tenant_id and p.bill_id = v_bill and p.kind = 'final' and m.base_key = 'loyalty_points'
    order by p.created_at desc, p.id desc
  loop
    exit when v_over <= 0;
    v_left := app.points_line_left(v_pay);
    v_take := least(v_left, v_over);
    continue when v_take <= 0;
    perform app.points_give_back(v_pay, v_take, p_reason, md5(p_key_text || ':' || v_pay.id::text)::uuid);
    v_over := v_over - v_take;
  end loop;
end;
$$;

create or replace function app.points_on_cancel(p_job public.jobs) returns void
language plpgsql security definer
set search_path = ''
as $$
begin
  perform app.points_give_back_over(p_job, 'Job cancelled: points given back', 'cancel:' || p_job.id::text);
end;
$$;

create or replace function app.tg_jobs_points_cancel() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  perform app.points_on_cancel(new);
  return null;
end;
$$;

-- Named after jobs_pay_later_cancel so it runs after it (triggers run in name order): a Pay Later
-- amount is reversed first, then points paid above the bill.
create trigger jobs_points_cancel after update of cancelled_at on public.jobs
  for each row when (old.cancelled_at is null and new.cancelled_at is not null)
  execute function app.tg_jobs_points_cancel();

-- Earned points follow a cut of the invoice made after Completed (review B4, DL-1035): the job's
-- earn batch loses its points in proportion to the sale cut, at the batch's own rate, so refunding
-- the cut never leaves the customer with points for money they got back. Points already spent
-- leave the batch below zero (a debt, DL-1032). A later increase earns nothing more.
create or replace function app.points_earned_follow_cut(p_job public.jobs, p_row_id uuid, p_cut numeric) returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_batch  public.point_entries;
  v_before numeric;
  v_after  numeric;
  v_rate_base numeric;
  v_pts    numeric;
begin
  if p_job.completed_at is null or p_job.cancelled_at is not null or p_cut <= 0 then
    return;
  end if;
  select * into v_batch from public.point_entries e
  where e.tenant_id = p_job.tenant_id and e.job_id = p_job.id and e.entry_kind = 'earn';
  if v_batch.id is null then
    return;
  end if;
  perform app.points_lock(p_job.tenant_id, p_job.customer_id);
  v_before := app.points_earn_base(p_job, p_cut);
  v_after := app.points_earn_base(p_job);
  v_rate_base := coalesce(v_batch.earn_base_amount, v_before);
  if v_before <= v_after or v_rate_base <= 0 then
    return;
  end if;
  v_pts := round(v_batch.points * (v_before - v_after) / v_rate_base, 2);
  if v_pts <= 0 then
    return;
  end if;
  perform app.points_reverse_batch(p_job.tenant_id, v_batch.id, v_pts, p_job.id, 'Invoice cut: earned points taken back',
                                   md5('invoice-earn:' || p_row_id::text)::uuid);
end;
$$;

create or replace function app.tg_invoice_rows_points() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_job public.jobs;
begin
  select * into v_job from public.jobs j where j.tenant_id = new.tenant_id and j.id = new.job_id;
  perform app.points_give_back_over(v_job, 'Invoice corrected: points given back', 'invoice:' || new.id::text);
  perform app.points_earned_follow_cut(v_job, new.id, -new.amount);
  return null;
end;
$$;

create trigger invoice_rows_points after insert on public.invoice_rows
  for each row when (new.row_kind = 'correction' and new.amount < 0)
  execute function app.tg_invoice_rows_points();

-- A lower delivery fee can leave the bill paid above its total too.
create or replace function app.tg_delivery_fees_points() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_job public.jobs;
begin
  select * into v_job from public.jobs j where j.tenant_id = new.tenant_id and j.id = new.job_id;
  perform app.points_give_back_over(v_job, 'Delivery fee lowered: points given back', 'fee:' || new.id::text);
  return null;
end;
$$;

create trigger delivery_fees_points after insert on public.delivery_fees
  for each row execute function app.tg_delivery_fees_points();

-- A refund (in any mode, points included) of a bill still paid partly with points is only the part
-- paid above the bill in money: what is over, less what still stands in points lines. Points go
-- back first (above), so this refuses only what would turn points into money (review B2, DL-1031).
create or replace function app.tg_payments_points_refund() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_pts    numeric;
  v_totals record;
begin
  if new.kind <> 'refund' then
    return new;
  end if;
  select coalesce(sum(app.points_line_left(p)), 0) into v_pts
  from public.payments p
  join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
  where p.tenant_id = new.tenant_id and p.bill_id = new.bill_id and p.kind = 'final' and m.base_key = 'loyalty_points';
  if v_pts <= 0 then
    return new;
  end if;
  select * into v_totals from app.money_bill_totals(new.tenant_id, new.bill_id);
  if new.amount > greatest(-v_totals.balance_due_amount - v_pts, 0) then
    raise exception 'Part of this bill was paid with points. Give the points back first; points are never refunded as money.'
      using errcode = '23514', hint = 'points_refund_first';
  end if;
  return new;
end;
$$;

create trigger payments_points_refund before insert on public.payments
  for each row execute function app.tg_payments_points_refund();

-- ===========================================================================
-- 7. A Pay Later write-off reverses the points earned on Pay Later (DL-933)
-- ===========================================================================

-- Points come back at the rate each batch was earned (review S2 and S6, DL-1033): a batch earned
-- E points on a sale of S (its earn base); writing off money M of its bill's Pay Later charge takes
-- back E x M / S. A bill paid half in cash and half on Pay Later loses only the Pay Later half's
-- points. The written-off money is matched to the customer's Pay Later bills newest first, each up
-- to what of its charge is not already covered by earlier reversals of that batch.
create or replace function app.tg_wallet_entries_points_write_off() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_money numeric := new.amount;
  v_batch record;
  v_job   public.jobs;
  v_base  numeric;
  v_open  numeric;
  v_cover numeric;
  v_pts   numeric;
  v_n     integer := 0;
begin
  perform app.points_lock(new.tenant_id, new.customer_id);
  for v_batch in
    select b.batch_id, b.points, b.points - b.taken_back as standing, e.job_id, e.earn_base_amount,
           coalesce((select sum(r.points) from public.point_entries r
                     where r.tenant_id = new.tenant_id and r.batch_id = b.batch_id and r.entry_kind = 'reverse'), 0) as reversed,
           (select sum(w.amount) from public.wallet_entries w
            join public.jobs j on j.tenant_id = w.tenant_id and j.id = w.job_id
            join public.jobs ej on ej.tenant_id = e.tenant_id and ej.id = e.job_id
            where w.tenant_id = new.tenant_id and w.entry_kind = 'charge'
              and coalesce(j.trip_id, j.id) = coalesce(ej.trip_id, ej.id)) as charged
    from app.points_batches(new.tenant_id, new.customer_id) b
    join public.point_entries e on e.tenant_id = new.tenant_id and e.id = b.batch_id
    where b.entry_kind = 'earn'
      and exists (select 1 from public.wallet_entries w
                  join public.jobs j on j.tenant_id = w.tenant_id and j.id = w.job_id
                  join public.jobs ej on ej.tenant_id = e.tenant_id and ej.id = e.job_id
                  where w.tenant_id = new.tenant_id and w.entry_kind = 'charge'
                    and coalesce(j.trip_id, j.id) = coalesce(ej.trip_id, ej.id))
    order by b.created_at desc, b.batch_id desc
  loop
    exit when v_money <= 0;
    continue when v_batch.charged is null or v_batch.charged <= 0 or v_batch.reversed >= v_batch.points;
    v_base := v_batch.earn_base_amount;
    if v_base is null then
      select * into v_job from public.jobs j where j.tenant_id = new.tenant_id and j.id = v_batch.job_id;
      v_base := app.points_earn_base(v_job);
    end if;
    continue when v_base is null or v_base <= 0;
    v_open := greatest(v_batch.charged - v_batch.reversed * v_base / v_batch.points, 0);
    v_cover := least(v_money, v_open);
    continue when v_cover <= 0;
    v_money := v_money - v_cover;
    v_pts := least(round(v_batch.points * v_cover / v_base, 2), v_batch.standing);
    continue when v_pts <= 0;
    v_n := v_n + 1;
    perform app.points_reverse_batch(new.tenant_id, v_batch.batch_id, v_pts, v_batch.job_id, 'Pay Later written off',
                                     md5('writeoff:' || new.id::text || ':' || v_n)::uuid);
  end loop;
  return null;
end;
$$;

create trigger wallet_entries_points_write_off after insert on public.wallet_entries
  for each row when (new.entry_kind = 'write_off' and new.bucket = 'pay_later')
  execute function app.tg_wallet_entries_points_write_off();

-- ===========================================================================
-- 8. Nightly expiry (section 4.2; DL-934)
-- ===========================================================================

-- Every batch whose expiry day has passed (in the company's own time zone) with points still left
-- gets an "expire" entry for what is left of it. Safe to run twice: the entry's key is the batch.
-- A batch with nothing left is not looked at again (review S3), and one batch that fails is
-- skipped with a warning instead of stopping every company's expiry. Returns the entries written.
create or replace function app.run_points_expiry() returns integer
language plpgsql security definer
set search_path = ''
as $$
declare
  v_b record;
  v_k integer;
  v_n integer := 0;
begin
  for v_b in
    select b.tenant_id, b.customer_id, b.id
    from public.point_entries b
    where b.batch_id is null and b.expires_on is not null and b.expires_on < app.tenant_today(b.tenant_id)
      and b.points + coalesce((select sum(x.signed_points) from public.point_entries x
                               where x.tenant_id = b.tenant_id and x.batch_id = b.id), 0) > 0
    order by b.tenant_id, b.customer_id
  loop
    begin
      perform app.points_lock(v_b.tenant_id, v_b.customer_id);
      insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, batch_id, business_date,
                                        request_key)
      select v_b.tenant_id, l.branch_id, l.customer_id, 'expire', l.left_points, l.batch_id,
             app.tenant_today(v_b.tenant_id), md5('expire:' || l.batch_id::text)::uuid
      from app.points_batches(v_b.tenant_id, v_b.customer_id) l
      where l.batch_id = v_b.id and l.left_points > 0
      on conflict do nothing;
      get diagnostics v_k = row_count;
      v_n := v_n + v_k;
    exception when others then
      raise warning 'Points expiry skipped batch %: %', v_b.id, sqlerrm;
    end;
  end loop;
  return v_n;
end;
$$;

-- 01:10 India time (19:40 UTC the day before): after midnight in the company's zone.
select cron.schedule('homedesk-points-expiry', '40 19 * * *', $$select app.run_points_expiry()$$);

-- ===========================================================================
-- Rights: rules only. Nothing here is callable by a signed-in user.
-- ===========================================================================

revoke execute on function
  app.tg_loyalty_settings_mode(), app.tg_payment_modes_loyalty_guard(),
  app.points_batches(uuid, uuid), app.points_available(uuid, uuid), app.points_balance(uuid, uuid),
  app.points_lock(uuid, uuid), app.points_actor(uuid),
  app.points_take(uuid, uuid, numeric, text, uuid, uuid, uuid, text, uuid),
  app.tg_payments_points_kind(), app.tg_payments_points_entries(), app.points_line_check(uuid, uuid),
  app.tg_point_entries_line(), app.points_give_back_over(public.jobs, text, text), app.tg_invoice_rows_points(), app.tg_delivery_fees_points(),
  app.tg_payments_points_refund(),
  app.points_give_back(public.payments, numeric, text, uuid), app.points_line_left(public.payments),
  app.points_earn_base(public.jobs, numeric), app.points_earned_follow_cut(public.jobs, uuid, numeric),
  app.points_earn_for_job(public.jobs), app.tg_jobs_points_earn(),
  app.points_reverse_batch(uuid, uuid, numeric, uuid, text, uuid), app.points_on_cancel(public.jobs),
  app.tg_jobs_points_cancel(), app.tg_wallet_entries_points_write_off(), app.run_points_expiry()
from public, anon, authenticated;
grant execute on all functions in schema app to service_role;
