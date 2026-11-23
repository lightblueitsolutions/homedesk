-- P3 step 7, 2/3: the database rules for free delivery, the urgent surcharge and late-delivery
-- compensation (Phase 3 section 8). Tier C (money). Cards TC-P3M7-02 to TC-P3M7-05; DL-1420 to DL-1439.
--
--   * app.offers_bill_surcharge: the urgent surcharges in force on a bill (live jobs only).
--   * app.money_bill_totals REDEFINED (last version: P2 driver pay, 20261125100000): the grand total
--     now adds the urgent surcharges. Same columns as before, so every caller keeps working; the
--     surcharge is read with app.offers_bill_surcharge. Nothing else in it changes.
--   * urgent_surcharges -> jobs.is_urgent (the only writer of the column).
--   * delivery_fees: a fee the customer pays is refused while free delivery covers a live job of
--     the bill ("the delivery fee toggle is off and locked", section 8.1). Switching a fee off is
--     always allowed.
--   * A job completed later than the workspace's promise after Dispatched gets one suggested
--     compensation (section 8.3); without "Needs approval" it is given at once.
--   * Free delivery ending in 7 days: one alert to the person who added it and the managers of the
--     customer's branch (nightly).

-- ===========================================================================
-- 1. Urgent surcharge on the bill
-- ===========================================================================

-- The surcharge in force on each live (not cancelled) job of the bill, added up. A trip bill with two
-- urgent jobs carries both workspaces' surcharges (DL-1422).
create or replace function app.offers_bill_surcharge(p_tenant_id uuid, p_bill_id uuid) returns numeric
language sql stable security definer
set search_path = ''
as $$
  select coalesce(sum(s.amount), 0)
  from public.jobs j
  cross join lateral (select u.amount from public.urgent_surcharges u
                      where u.tenant_id = j.tenant_id and u.job_id = j.id
                      order by u.created_at desc, u.id desc limit 1) s
  where j.tenant_id = p_tenant_id and (j.id = p_bill_id or j.trip_id = p_bill_id) and j.cancelled_at is null
$$;

comment on function app.offers_bill_surcharge(uuid, uuid) is
  'Urgent surcharges in force on the live jobs of a bill (Phase 3 section 8.2).';

-- Same as the driver pay version (20261125100000), with the urgent surcharge added to the grand
-- total. The output columns are unchanged on purpose: no caller has to change.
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

  -- Pay Later settlements pay off the customer's wallet and tips go to the driver: neither pays
  -- this bill, and neither do their corrections.
  select coalesce(sum(p.signed_amount), 0) into paid_amount
  from public.payments p
  where p.tenant_id = p_tenant_id and p.bill_id = p_bill_id
    and p.kind not in ('pay_later_settlement', 'tip')
    and not exists (select 1 from public.payments o
                    where o.tenant_id = p.tenant_id and o.id = p.corrects_payment_id
                      and o.kind in ('pay_later_settlement', 'tip'));

  -- Phase 3 section 8.2: the urgent surcharge is added on top of the grand total, like the fee.
  grand_total_amount := invoice_amount + delivery_fee_amount + app.offers_bill_surcharge(p_tenant_id, p_bill_id);
  balance_due_amount := grand_total_amount - paid_amount;
end;
$$;

-- The newest urgent row of a job decides jobs.is_urgent.
create or replace function app.tg_urgent_surcharges_mark_job() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  perform set_config('app.urgent_writer', 'on', true);
  update public.jobs j set is_urgent = new.is_urgent
  where j.tenant_id = new.tenant_id and j.id = new.job_id and j.is_urgent is distinct from new.is_urgent;
  perform set_config('app.urgent_writer', '', true);
  return null;
end;
$$;

create trigger urgent_surcharges_mark_job after insert on public.urgent_surcharges
  for each row execute function app.tg_urgent_surcharges_mark_job();

-- ===========================================================================
-- 2. Free delivery
-- ===========================================================================

-- Is free delivery in force for this customer in this workspace now?
create or replace function app.offers_free_delivery_active(p_tenant_id uuid, p_customer_id uuid, p_workspace_id uuid)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (select 1 from public.free_delivery_entitlements e
                 where e.tenant_id = p_tenant_id and e.customer_id = p_customer_id and e.removed_at is null
                   and p_workspace_id = any (e.workspace_ids) and (e.ends_at is null or e.ends_at > now()))
$$;

-- Does free delivery cover any live job of this bill? Then the customer pays no delivery fee on it.
create or replace function app.offers_bill_free_delivery(p_tenant_id uuid, p_bill_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (select 1 from public.jobs j
                 where j.tenant_id = p_tenant_id and (j.id = p_bill_id or j.trip_id = p_bill_id) and j.cancelled_at is null
                   and not j.is_number_pending
                   and app.offers_free_delivery_active(j.tenant_id, j.customer_id, j.workspace_id))
$$;

-- One free delivery change at a time per customer: adding an entitlement and charging a delivery
-- fee to the same customer take this lock, so a fee saved at the same moment as the entitlement
-- waits for it and is then refused (DL-1433).
create or replace function app.offers_lock_free_delivery(p_tenant_id uuid, p_customer_id uuid) returns void
language sql volatile
set search_path = ''
as $$ select pg_advisory_xact_lock(hashtextextended('free_delivery:' || p_tenant_id::text || ':' || p_customer_id::text, 0)) $$;

-- "The delivery fee toggle is off and locked" (section 8.1), checked by the database whatever code
-- writes the fee. A fee set before the entitlement stays until someone switches it off (DL-1426).
create or replace function app.tg_delivery_fees_free_delivery() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_customer uuid;
begin
  if not new.is_customer_paying then
    return new;
  end if;
  for v_customer in
    select distinct j.customer_id from public.jobs j
    where j.tenant_id = new.tenant_id and (j.id = new.bill_id or j.trip_id = new.bill_id) and j.cancelled_at is null
    order by 1
  loop
    perform app.offers_lock_free_delivery(new.tenant_id, v_customer);
  end loop;
  if app.offers_bill_free_delivery(new.tenant_id, new.bill_id) then
    raise exception 'This customer has free delivery: no delivery fee can be charged.'
      using errcode = '23514', hint = 'free_delivery_active';
  end if;
  return new;
end;
$$;

create trigger delivery_fees_free_delivery before insert on public.delivery_fees
  for each row execute function app.tg_delivery_fees_free_delivery();

-- Seven days before an entitlement ends: one alert to whoever added it and to the people who manage
-- free delivery in the customer's branch (the Owners when the customer has no branch). Nightly.
create or replace function app.run_free_delivery_alerts(p_now timestamptz default now()) returns integer
language plpgsql security definer
set search_path = ''
as $$
declare
  e       record;
  v_staff uuid;
  v_n     integer := 0;
begin
  for e in
    select f.*, c.name as customer_name, c.preferred_branch_id
    from public.free_delivery_entitlements f
    join public.customers c on c.tenant_id = f.tenant_id and c.id = f.customer_id
    where f.removed_at is null and f.ending_alert_at is null and f.ends_at is not null
      and f.ends_at > p_now and f.ends_at <= p_now + interval '7 days'
    for update of f skip locked
  loop
    for v_staff in
      select distinct x from (
        select e.created_by as x where e.created_by is not null
        union all
        select s from app.branch_staff_with(e.tenant_id, e.preferred_branch_id, 'customers.manage_free_delivery') s
        where e.preferred_branch_id is not null
        union all
        select sp.id from public.staff_profiles sp join public.roles r on r.id = sp.role_id
        where e.preferred_branch_id is null and sp.tenant_id = e.tenant_id and r.base_key = 'owner' and sp.status = 'active'
      ) t
      where x is not null
    loop
      perform app.notify(e.tenant_id, v_staff, 'customers.free_delivery_ending',
                         jsonb_build_object('customer', coalesce(e.customer_name, ''),
                                            'ends_on', to_char(e.ends_at at time zone coalesce((select ts.time_zone from public.tenant_settings ts where ts.tenant_id = e.tenant_id), 'UTC'), 'DD Mon YYYY')),
                         'customers', e.customer_id, '/customers/' || e.customer_id);
    end loop;
    update public.free_delivery_entitlements set ending_alert_at = p_now where tenant_id = e.tenant_id and id = e.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end;
$$;

-- ===========================================================================
-- 3. Late-delivery compensation
-- ===========================================================================

-- Gives a compensation: points become one batch for the customer (expiring like earned points);
-- a voucher is recorded as given and shown on the job (the discount itself is applied in the
-- billing software like every voucher, assumption 03-5; DL-1431).
create or replace function app.offers_give_compensation(p_comp public.compensations, p_by uuid) returns public.compensations
language plpgsql security definer
set search_path = ''
as $$
declare
  v_set    public.loyalty_settings;
  v_active uuid;
  v_date   date;
  v_entry  uuid;
  v_out    public.compensations;
begin
  if p_comp.kind = 'points' then
    select * into v_set from public.loyalty_settings s where s.tenant_id = p_comp.tenant_id;
    -- The same lock as every points change of the customer family (step 3's points_lock).
    v_active := coalesce(app.pay_later_active_customer(p_comp.tenant_id, p_comp.customer_id), p_comp.customer_id);
    perform pg_advisory_xact_lock(hashtextextended('points:' || p_comp.tenant_id::text || ':' || v_active::text, 0));
    v_date := app.money_open_date(p_comp.tenant_id, p_comp.branch_id);
    insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, expires_on, job_id, reason,
                                      business_date, request_key, created_by)
    values (p_comp.tenant_id, p_comp.branch_id, p_comp.customer_id, 'compensation', p_comp.points,
            case when v_set.expiry_months is not null then (v_date + make_interval(months => v_set.expiry_months))::date end,
            p_comp.job_id, 'Late delivery compensation', v_date, md5('compensation:' || p_comp.id::text)::uuid, p_by)
    on conflict (tenant_id, request_key) do nothing
    returning id into v_entry;
    if v_entry is null then
      select pe.id into v_entry from public.point_entries pe
      where pe.tenant_id = p_comp.tenant_id and pe.request_key = md5('compensation:' || p_comp.id::text)::uuid;
    end if;
  end if;
  update public.compensations c
  set status = 'given', decided_by = p_by, decided_at = clock_timestamp(), point_entry_id = v_entry
  where c.tenant_id = p_comp.tenant_id and c.id = p_comp.id
  returning * into v_out;
  return v_out;
end;
$$;

-- When a job is Completed later than the workspace's promise after Dispatched, one compensation is
-- suggested (section 8.3). Points need loyalty switched on; a job with no customer number yet, a job
-- never dispatched and a company with compensation "None" get nothing (DL-1428, DL-1429).
create or replace function app.tg_jobs_late_compensation() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_set   public.compensation_settings;
  v_late  numeric;
  v_comp  public.compensations;
  v_staff uuid;
begin
  if old.completed_at is not null or new.completed_at is null or new.cancelled_at is not null
     or new.dispatched_at is null or new.is_number_pending then
    return null;
  end if;
  select * into v_set from public.compensation_settings s where s.tenant_id = new.tenant_id and s.workspace_id = new.workspace_id;
  if v_set.id is null or v_set.compensation_kind = 'none' then
    return null;
  end if;
  v_late := extract(epoch from (new.completed_at - new.dispatched_at)) / 60 - v_set.promised_minutes;
  if v_late <= 0 then
    return null;
  end if;
  if v_set.compensation_kind = 'points'
     and not coalesce((select s.is_loyalty_on from public.loyalty_settings s where s.tenant_id = new.tenant_id), false) then
    return null;
  end if;
  insert into public.compensations (tenant_id, branch_id, job_id, customer_id, kind, points, voucher_id, late_minutes,
                                    created_by)
  values (new.tenant_id, new.branch_id, new.id, new.customer_id, v_set.compensation_kind,
          case when v_set.compensation_kind = 'points' then v_set.compensation_points end,
          case when v_set.compensation_kind = 'voucher' then v_set.compensation_voucher_id end,
          greatest(ceil(v_late)::integer, 1),
          case when app.current_tenant_id() = new.tenant_id then app.current_staff_id() end)
  on conflict (tenant_id, job_id) do nothing
  returning * into v_comp;
  if v_comp.id is null then
    return null;
  end if;
  if not v_set.needs_approval then
    perform app.offers_give_compensation(v_comp, null);
    return null;
  end if;
  for v_staff in select s from app.branch_staff_with(new.tenant_id, new.branch_id, 'loyalty.approve_compensation') s loop
    perform app.notify(new.tenant_id, v_staff, 'loyalty.compensation_waiting',
                       jsonb_build_object('job_number', new.job_number, 'minutes', v_comp.late_minutes),
                       'jobs', new.id, '/jobs/' || new.id);
  end loop;
  return null;
end;
$$;

create trigger jobs_late_compensation after update of completed_at on public.jobs
  for each row execute function app.tg_jobs_late_compensation();

-- ===========================================================================
-- Rights and the nightly run
-- ===========================================================================

revoke execute on function
  app.offers_lock_free_delivery(uuid, uuid), app.offers_bill_surcharge(uuid, uuid), app.tg_urgent_surcharges_mark_job(), app.tg_jobs_urgent_guard(),
  app.offers_free_delivery_active(uuid, uuid, uuid), app.offers_bill_free_delivery(uuid, uuid),
  app.tg_delivery_fees_free_delivery(), app.run_free_delivery_alerts(timestamptz),
  app.offers_give_compensation(public.compensations, uuid), app.tg_jobs_late_compensation()
from public, anon, authenticated;

-- The reads (as the signed-in person) use these; everything else runs only inside the database.
grant execute on function app.offers_bill_surcharge(uuid, uuid), app.offers_free_delivery_active(uuid, uuid, uuid),
  app.offers_bill_free_delivery(uuid, uuid)
to authenticated, service_role;
grant execute on function app.run_free_delivery_alerts(timestamptz), app.offers_give_compensation(public.compensations, uuid),
  app.offers_lock_free_delivery(uuid, uuid)
to service_role;

select cron.schedule('homedesk-free-delivery-alerts', '15 2 * * *', $$select app.run_free_delivery_alerts()$$);
