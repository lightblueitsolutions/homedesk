-- P2 step 6, driver pay 1/3: database rules. Tier C (money, schema).
-- Phase 2 document section 8; cards TC-P2M5-01 to TC-P2M5-06; decisions DL-760 to DL-775.
--
-- Step 1 (PR 27) made the payment profile tables and the payout lines with their status rules.
-- This step makes them work:
--   * one calculation (app.driver_pay_math) used by the profile editor's preview and by the real
--     payout line, so the two always agree for the same inputs (section 8.4);
--   * a payout line is calculated when a job, or the first job of a trip, is dispatched to a driver
--     who has an active payment profile; once per trip per driver (DL-760, DL-767);
--   * "Tip" payment lines never count towards the bill (DL-215) and, with tips pass-through on, go
--     to the driver's payout line (DL-768);
-- Nothing here lets a signed-in user write a driver pay table: the actions are in migration 2/3.

-- ===========================================================================
-- 1. Once per trip per driver (DL-767)
-- ===========================================================================

-- Step 1 allowed one payout line per trip. When the desk hands a dispatched trip to another driver,
-- the new driver needs a line of their own; the first driver's line stays (the desk may override it
-- with a reason). Still one line per trip for each driver, never one per job of the trip.
drop index public.driver_payouts_trip_uq;
drop index public.driver_payouts_job_uq;
create unique index driver_payouts_trip_uq on public.driver_payouts
  (tenant_id, trip_id, (coalesce(staff_id, external_driver_id)))
  where line_kind = 'payout' and trip_id is not null;
create unique index driver_payouts_job_uq on public.driver_payouts
  (tenant_id, job_id, (coalesce(staff_id, external_driver_id)))
  where line_kind = 'payout' and trip_id is null;

-- ===========================================================================
-- 2. Bills leave out Tip lines (DL-215, DL-768)
-- ===========================================================================

-- A payment line that belongs to the bill: not a Pay Later settlement (step 5), not a tip (it goes
-- to the driver, not towards what the customer owes), nor a correction of either.
create or replace function app.money_is_bill_payment(p_pay public.payments) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select p_pay.kind not in ('pay_later_settlement', 'tip')
     and not (p_pay.corrects_payment_id is not null
              and exists (select 1 from public.payments o
                          where o.tenant_id = p_pay.tenant_id and o.id = p_pay.corrects_payment_id
                            and o.kind in ('pay_later_settlement', 'tip')))
$$;

-- Same as step 5's version, with tips and their corrections left out of "paid" as well.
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

  grand_total_amount := invoice_amount + delivery_fee_amount;
  balance_due_amount := grand_total_amount - paid_amount;
end;
$$;

-- Net tips of a bill: tip lines and their corrections.
create or replace function app.driver_pay_bill_tips(p_tenant_id uuid, p_bill_id uuid) returns numeric
language sql stable security definer
set search_path = ''
as $$
  select coalesce(sum(p.signed_amount), 0)
  from public.payments p
  where p.tenant_id = p_tenant_id and p.bill_id = p_bill_id
    and (p.kind = 'tip'
         or (p.corrects_payment_id is not null
             and exists (select 1 from public.payments o
                         where o.tenant_id = p.tenant_id and o.id = p.corrects_payment_id and o.kind = 'tip')))
$$;

-- ===========================================================================
-- 3. The calculation (section 8.2): every rule of the profile, added together
-- ===========================================================================

-- p_rules: a JSON list of rules, each with rule_type and its fields, exactly as the profile editor
-- and the saved profile give them. p_distance may be null (no location for the customer): the
-- distance rules then pay their minimum (DL-763) and the result says the distance was unknown.
-- Bands include their "from" and stop before their "to"; an empty "to" has no end (DL-766). The
-- per-km part uses the distance to one decimal, never rounded up (DL-764). Every part is rounded to
-- the paisa (two decimals).
create or replace function app.driver_pay_math(p_rules jsonb, p_distance numeric, p_order_value numeric, p_fee numeric)
returns jsonb
language plpgsql immutable
set search_path = ''
as $$
declare
  v_rule   jsonb;
  v_type   text;
  v_part   numeric;
  v_total  numeric := 0;
  v_parts  jsonb := '[]';
  v_dist   numeric := round(p_distance, 1);
  v_value  numeric := coalesce(p_order_value, 0);
  v_fee    numeric := coalesce(p_fee, 0);
  v_n      numeric;
begin
  for v_rule in select r from jsonb_array_elements(coalesce(p_rules, '[]')) r loop
    v_type := v_rule ->> 'rule_type';
    v_part := 0;
    if v_type in ('flat_per_delivery', 'full_time_fixed') then
      v_part := coalesce((v_rule ->> 'amount')::numeric, 0);
    elsif v_type = 'distance_minimum' then
      v_part := coalesce((v_rule ->> 'minimum_amount')::numeric, 0);
      if v_dist is not null and v_dist > coalesce((v_rule ->> 'included_km')::numeric, 0) then
        v_part := v_part + (v_dist - coalesce((v_rule ->> 'included_km')::numeric, 0))
                           * coalesce((v_rule ->> 'per_km_amount')::numeric, 0);
      end if;
    elsif v_type = 'distance_band' then
      if v_dist is not null and v_dist >= coalesce((v_rule ->> 'from_km')::numeric, 0)
         and (v_rule ->> 'to_km' is null or v_dist < (v_rule ->> 'to_km')::numeric) then
        v_part := coalesce((v_rule ->> 'amount')::numeric, 0);
      end if;
    elsif v_type = 'order_value_band' then
      if v_value >= coalesce((v_rule ->> 'from_value')::numeric, 0)
         and (v_rule ->> 'to_value' is null or v_value < (v_rule ->> 'to_value')::numeric) then
        v_n := (v_rule ->> 'percent')::numeric;
        v_part := case when v_n is not null then v_value * v_n / 100 else coalesce((v_rule ->> 'amount')::numeric, 0) end;
      end if;
    elsif v_type = 'delivery_fee_share' then
      v_part := v_fee * coalesce((v_rule ->> 'percent')::numeric, 0) / 100;
    end if;
    v_part := round(greatest(v_part, 0), 2);
    v_total := v_total + v_part;
    v_parts := v_parts || jsonb_build_object('rule_type', v_type, 'amount', v_part);
  end loop;
  return jsonb_build_object('amount', v_total, 'parts', v_parts, 'distance_km', v_dist,
                            'is_distance_known', v_dist is not null, 'order_value', v_value, 'delivery_fee', v_fee);
end;
$$;

comment on function app.driver_pay_math(jsonb, numeric, numeric, numeric) is
  'Driver pay for one delivery or trip from a list of profile rules (section 8.2). Used by the preview and the real line.';

-- The saved rules of a profile, in the same shape the editor sends.
create or replace function app.driver_pay_profile_rules(p_tenant_id uuid, p_profile_id uuid) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
           'id', r.id, 'rule_type', r.rule_type, 'amount', r.amount, 'percent', r.percent,
           'minimum_amount', r.minimum_amount, 'included_km', r.included_km, 'per_km_amount', r.per_km_amount,
           'from_km', r.from_km, 'to_km', r.to_km, 'from_value', r.from_value, 'to_value', r.to_value))
         order by r.sort_order, r.created_at, r.id), '[]')
  from public.payment_profile_rules r
  where r.tenant_id = p_tenant_id and r.profile_id = p_profile_id
$$;

-- ===========================================================================
-- 4. Who is paid for a job, and with which profile
-- ===========================================================================

-- The driver of a job (DL-761): the company driver of the vehicle, else the external driver, else
-- the assigned staff member when their role is a driver (a delivery person on their own bike).
create or replace function app.driver_pay_driver_of(p_job public.jobs, out staff_id uuid, out external_driver_id uuid)
language plpgsql stable security definer
set search_path = ''
as $$
begin
  if p_job.driver_staff_id is not null then
    staff_id := p_job.driver_staff_id;
  elsif p_job.external_driver_id is not null then
    external_driver_id := p_job.external_driver_id;
  else
    select a.staff_id into staff_id
    from public.job_assignments a
    join public.staff_profiles sp on sp.tenant_id = a.tenant_id and sp.id = a.staff_id
    join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id
    where a.tenant_id = p_job.tenant_id and a.job_id = p_job.id and a.assignment_role = 'assigned'
      and a.removed_at is null and r.is_driver
    limit 1;
  end if;
end;
$$;

-- The driver's active profile, when it is not paused (a paused profile makes no new lines, DL-772).
create or replace function app.driver_pay_profile_of(p_tenant_id uuid, p_staff_id uuid, p_driver_id uuid)
returns public.payment_profiles
language sql stable security definer
set search_path = ''
as $$
  select p.* from public.driver_profile_assignments a
  join public.payment_profiles p on p.tenant_id = a.tenant_id and p.id = a.profile_id
  where a.tenant_id = p_tenant_id and a.is_active and p.is_active
    and ((p_staff_id is not null and a.staff_id = p_staff_id)
         or (p_driver_id is not null and a.external_driver_id = p_driver_id))
  limit 1
$$;

-- The inputs of a bill at this moment (section 8.3, DL-763, DL-765): straight-line distance from
-- the branch (its map position, else its pin code centre) to the farthest customer location among the bill's jobs that are not cancelled, the
-- invoice amount of those jobs, and the bill's delivery fee.
create or replace function app.driver_pay_inputs(p_tenant_id uuid, p_bill_id uuid, p_branch_id uuid,
  out distance_km numeric, out order_value numeric, out delivery_fee numeric)
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_totals record;
begin
  -- The branch's own map position, else the centre of its pin code (the same fallback customer
  -- addresses use).
  select max(app.field_distance_km(coalesce(b.latitude, pc.latitude), coalesce(b.longitude, pc.longitude),
                                   ad.latitude, ad.longitude))
    into distance_km
  from public.jobs j
  join public.branches b on b.tenant_id = j.tenant_id and b.id = p_branch_id
  left join public.pincode_centres pc on pc.pin_code = b.pin_code and b.latitude is null
  join public.customer_addresses ad on ad.tenant_id = j.tenant_id and ad.id = j.address_id
  where j.tenant_id = p_tenant_id and coalesce(j.trip_id, j.id) = p_bill_id and j.cancelled_at is null;
  select * into v_totals from app.money_bill_totals(p_tenant_id, p_bill_id);
  order_value := v_totals.invoice_amount;
  delivery_fee := v_totals.delivery_fee_amount;
end;
$$;

-- The driver the bill's jobs are with now (the first job not cancelled, by number), staff or external.
create or replace function app.driver_pay_current_driver(p_tenant_id uuid, p_bill_id uuid) returns uuid
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_job    public.jobs;
  v_driver record;
begin
  select * into v_job from public.jobs j
  where j.tenant_id = p_tenant_id and coalesce(j.trip_id, j.id) = p_bill_id and j.cancelled_at is null
  order by j.job_number limit 1;
  if v_job.id is null then
    return null;
  end if;
  select * into v_driver from app.driver_pay_driver_of(v_job);
  return coalesce(v_driver.staff_id, v_driver.external_driver_id);
end;
$$;

-- Who a line made by the database is recorded as made by: the signed-in person when they belong to
-- the line's company, else the given person (the dispatcher, or whoever made the line).
create or replace function app.driver_pay_actor(p_tenant_id uuid, p_fallback uuid) returns uuid
language sql stable security definer
set search_path = ''
as $$
  select coalesce((select s.id from public.staff_profiles s where s.tenant_id = p_tenant_id and s.id = app.current_staff_id()),
                  p_fallback)
$$;

-- ===========================================================================
-- 5. Tips follow the line (DL-768)
-- ===========================================================================

-- Brings the payout line of a bill's current driver (else the newest line) in line with the bill's net tips. The line remembers, from
-- when it was made, whether its profile passed tips through; when it did not, nothing moves. While
-- the line is Calculated the tip sits on the line; after approval, the difference is a correction
-- line (approved and settled like any other).
create or replace function app.driver_pay_sync_tips(p_tenant_id uuid, p_bill_id uuid) returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_holder  uuid;
  v_line    public.driver_payouts;
  v_net     numeric := greatest(app.driver_pay_bill_tips(p_tenant_id, p_bill_id), 0);
  v_target  numeric;
  v_now     numeric;
begin
  -- The bill's tips sit on ONE line only (review B1): the current driver's line when its profile
  -- passes tips through. Every other payout line of the bill is brought back to no tip, so a tip
  -- moves with a driver change and is never paid twice. Lines are locked in id order.
  select d.id into v_holder from public.driver_payouts d
  where d.tenant_id = p_tenant_id and d.line_kind = 'payout' and coalesce(d.trip_id, d.job_id) = p_bill_id
  order by coalesce(d.staff_id, d.external_driver_id) = app.driver_pay_current_driver(p_tenant_id, p_bill_id) desc nulls last,
           d.created_at desc, d.id desc
  limit 1;
  for v_line in
    select * from public.driver_payouts d
    where d.tenant_id = p_tenant_id and d.line_kind = 'payout' and coalesce(d.trip_id, d.job_id) = p_bill_id
    order by d.id
    for update
  loop
    v_target := case when v_line.id = v_holder
                       and coalesce((v_line.calculation ->> 'tips_pass_through')::boolean, false)
                     then v_net else 0 end;
    v_now := v_line.tip_amount + coalesce((select sum(c.calculated_amount) from public.driver_payouts c
                                           where c.tenant_id = p_tenant_id and c.corrects_payout_id = v_line.id
                                             and c.calculation ->> 'kind' = 'tip'), 0);
    continue when v_target = v_now;
    if v_line.status = 'calculated' then
      -- A Calculated line has no corrections yet (corrections come after approval).
      update public.driver_payouts set tip_amount = v_target where id = v_line.id;
    else
      insert into public.driver_payouts (tenant_id, branch_id, line_kind, profile_id, staff_id, external_driver_id, trip_id,
                                         job_id, calculated_amount, calculation, corrects_payout_id, reason, business_date,
                                         request_key, created_by)
      values (v_line.tenant_id, v_line.branch_id, 'correction', v_line.profile_id, v_line.staff_id, v_line.external_driver_id,
              v_line.trip_id, v_line.job_id, v_target - v_now, jsonb_build_object('kind', 'tip'), v_line.id,
              case when v_line.id = v_holder then 'Tip changed after the line was approved'
                   else 'Tip moved to the driver now on the delivery' end,
              app.money_open_date(v_line.tenant_id, v_line.branch_id),
              gen_random_uuid(), app.driver_pay_actor(v_line.tenant_id, v_line.created_by));
    end if;
  end loop;
end;
$$;

create or replace function app.tg_payments_driver_tips() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if new.kind = 'tip'
     or (new.corrects_payment_id is not null
         and exists (select 1 from public.payments o
                     where o.tenant_id = new.tenant_id and o.id = new.corrects_payment_id and o.kind = 'tip')) then
    perform app.driver_pay_sync_tips(new.tenant_id, new.bill_id);
  end if;
  return null;
end;
$$;

create trigger payments_driver_tips after insert on public.payments
  for each row execute function app.tg_payments_driver_tips();

-- A tip is never in the Pay Later mode or loyalty points: it is money the driver receives (DL-768).
create or replace function app.tg_payments_tip_mode() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  -- A tip, or a correction of a tip (review N4), is never in the Pay Later or points mode.
  if (new.kind = 'tip'
      or (new.corrects_payment_id is not null
          and exists (select 1 from public.payments o
                      where o.tenant_id = new.tenant_id and o.id = new.corrects_payment_id and o.kind = 'tip')))
     and exists (select 1 from public.payment_modes m
                 where m.tenant_id = new.tenant_id and m.id = new.payment_mode_id
                   and m.base_key in ('pay_later', 'loyalty_points')) then
    raise exception 'A tip is paid now, not on Pay Later or with points.' using errcode = '23514', hint = 'tip_mode_invalid';
  end if;
  return new;
end;
$$;

create trigger payments_tip_mode before insert on public.payments
  for each row when (new.kind = 'tip' or new.corrects_payment_id is not null) execute function app.tg_payments_tip_mode();

-- ===========================================================================
-- 6. The payout line at dispatch (section 8.3, DL-760)
-- ===========================================================================

-- Makes the payout line of a job's bill for its driver, when there is none yet for that driver and
-- the driver has an active profile. The inputs and the profile's rules at this moment are kept on
-- the line, so the line never changes when the profile or the bill changes later (cancelling one
-- job of a trip does not change driver pay).
create or replace function app.driver_pay_make_line(p_job public.jobs) returns uuid
language plpgsql security definer
set search_path = ''
as $$
declare
  v_bill     uuid := app.money_bill_id(p_job);
  v_driver   record;
  v_profile  public.payment_profiles;
  v_rules    jsonb;
  v_in       record;
  v_calc     jsonb;
  v_id       uuid;
begin
  select * into v_driver from app.driver_pay_driver_of(p_job);
  if v_driver.staff_id is null and v_driver.external_driver_id is null then
    return null;
  end if;
  v_profile := app.driver_pay_profile_of(p_job.tenant_id, v_driver.staff_id, v_driver.external_driver_id);
  if v_profile.id is null then
    return null;
  end if;
  -- One maker at a time for a bill (two jobs of one trip dispatched in two windows at once).
  perform pg_advisory_xact_lock(hashtextextended('homedesk.driver_pay.bill:' || v_bill::text, 0));
  if exists (select 1 from public.driver_payouts d
             where d.tenant_id = p_job.tenant_id and d.line_kind = 'payout' and coalesce(d.trip_id, d.job_id) = v_bill
               and coalesce(d.staff_id, d.external_driver_id) = coalesce(v_driver.staff_id, v_driver.external_driver_id)) then
    return null;
  end if;
  v_rules := app.driver_pay_profile_rules(p_job.tenant_id, v_profile.id);
  select * into v_in from app.driver_pay_inputs(p_job.tenant_id, v_bill, p_job.branch_id);
  v_calc := app.driver_pay_math(v_rules, v_in.distance_km, v_in.order_value, v_in.delivery_fee)
            || jsonb_build_object('rules', v_rules, 'profile_name', v_profile.name,
                                  'tips_pass_through', v_profile.is_tips_pass_through,
                                  'is_full_time', v_profile.is_full_time);
  insert into public.driver_payouts (tenant_id, branch_id, line_kind, profile_id, staff_id, external_driver_id, trip_id, job_id,
                                     calculated_amount, calculation, business_date, request_key, created_by)
  values (p_job.tenant_id, p_job.branch_id, 'payout', v_profile.id, v_driver.staff_id, v_driver.external_driver_id,
          p_job.trip_id, case when p_job.trip_id is null then p_job.id end, (v_calc ->> 'amount')::numeric, v_calc,
          app.money_open_date(p_job.tenant_id, p_job.branch_id), gen_random_uuid(),
          app.driver_pay_actor(p_job.tenant_id, p_job.dispatched_by))
  returning id into v_id;
  -- Tips taken before dispatch (rare) join the new line at once.
  perform app.driver_pay_sync_tips(p_job.tenant_id, v_bill);
  return v_id;
end;
$$;

-- Every way a job reaches Dispatched sets dispatched_at once; every way its driver changes after
-- that updates the driver columns or the assignment. Both make the line, whoever calls.
create or replace function app.tg_jobs_driver_pay() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if new.dispatched_at is not null and new.cancelled_at is null and not new.is_pending_lead
     and (old.dispatched_at is null
          or (new.driver_staff_id, new.external_driver_id) is distinct from (old.driver_staff_id, old.external_driver_id)) then
    perform app.driver_pay_make_line(new);
  end if;
  return null;
end;
$$;

create trigger jobs_driver_pay after update of dispatched_at, driver_staff_id, external_driver_id on public.jobs
  for each row execute function app.tg_jobs_driver_pay();

-- A new assigned person on a dispatched job (a delivery person on their own bike) is a driver change too.
create or replace function app.tg_job_assignments_driver_pay() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_job public.jobs;
begin
  if new.assignment_role = 'assigned' and new.removed_at is null then
    select * into v_job from public.jobs j where j.tenant_id = new.tenant_id and j.id = new.job_id;
    if v_job.dispatched_at is not null and v_job.cancelled_at is null and v_job.completed_at is null
       and v_job.driver_staff_id is null and v_job.external_driver_id is null then
      perform app.driver_pay_make_line(v_job);
    end if;
  end if;
  return null;
end;
$$;

create trigger job_assignments_driver_pay after insert on public.job_assignments
  for each row execute function app.tg_job_assignments_driver_pay();

-- ===========================================================================
-- Rights: none of these is for signed-in users directly.
-- ===========================================================================

revoke execute on function
  app.driver_pay_bill_tips(uuid, uuid), app.driver_pay_math(jsonb, numeric, numeric, numeric),
  app.driver_pay_profile_rules(uuid, uuid), app.driver_pay_driver_of(public.jobs),
  app.driver_pay_profile_of(uuid, uuid, uuid), app.driver_pay_inputs(uuid, uuid, uuid),
  app.driver_pay_sync_tips(uuid, uuid), app.driver_pay_current_driver(uuid, uuid), app.driver_pay_actor(uuid, uuid), app.tg_payments_driver_tips(), app.tg_payments_tip_mode(),
  app.driver_pay_make_line(public.jobs), app.tg_jobs_driver_pay(), app.tg_job_assignments_driver_pay()
from public, anon, authenticated;
grant execute on all functions in schema app to service_role;
