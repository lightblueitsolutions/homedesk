-- P2 step 6, driver pay 2/3: the actions. Tier C (money, permissions).
-- Phase 2 document section 8; cards TC-P2M5-01 to TC-P2M5-06; decisions DL-760 to DL-775.
--
-- Same design as the money and Pay Later actions: security definer functions in the app schema,
-- called only through a server-only door (driver_pay_action) with the person's live session and
-- verified visitor address. Each checks, itself, who may do it; refusals carry a short key in HINT.
--
--   save_profile, set_profile_active   : "Manage payment profiles" (Owner by default)
--   assign_driver                      : "Manage payment profiles", or a branch manager for drivers
--                                        of their branches (section 8.1 "Assign drivers: OW, BM")
--   override                           : the desk (dispatch) or "Approve and settle driver payouts"
--                                        in the line's branch, with a reason, before approval
--   approve, settle, correct           : "Approve and settle driver payouts" in the line's branch
--   record_tip                         : whoever may record money on the job

-- ===========================================================================
-- Small shared pieces
-- ===========================================================================

-- A number from the screen (text or JSON number): an amount (0 to below 100 crore, two decimals),
-- a distance in km (0 to 9,999.99) or a percent (above 0, at most 100). Null stays null.
create or replace function app.driver_pay_num(p_value jsonb, p_kind text) returns numeric
language plpgsql immutable
set search_path = ''
as $$
declare
  v_text text;
  v      numeric;
begin
  if p_value is null or p_value = 'null'::jsonb or (jsonb_typeof(p_value) = 'string' and btrim(p_value #>> '{}') = '') then
    return null;
  end if;
  v_text := btrim(p_value #>> '{}');
  if v_text !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' then
    perform app.jobs_fail('rule_value_invalid', 'Type numbers with at most two decimals.');
  end if;
  v := v_text::numeric;
  if (p_kind = 'km' and v > 9999.99) or (p_kind = 'percent' and (v <= 0 or v > 100)) then
    perform app.jobs_fail('rule_value_invalid', 'A number is out of range.');
  end if;
  return v;
end;
$$;

-- Checks the rules the editor sends and returns them in the saved shape (the same shape
-- app.driver_pay_math reads). Every rule's own required fields must be there (section 8.2).
create or replace function app.driver_pay_clean_rules(p_rules jsonb) returns jsonb
language plpgsql immutable
set search_path = ''
as $$
declare
  v_rule  jsonb;
  v_type  text;
  v_out   jsonb := '[]';
  v_one   jsonb;
begin
  if p_rules is null or jsonb_typeof(p_rules) <> 'array' then
    perform app.jobs_fail('rules_required', 'Add at least one rule.');
  end if;
  if jsonb_array_length(p_rules) = 0 then
    perform app.jobs_fail('rules_required', 'Add at least one rule.');
  end if;
  if jsonb_array_length(p_rules) > 30 then
    perform app.jobs_fail('rules_too_many', 'A profile has at most 30 rules.');
  end if;
  for v_rule in select r from jsonb_array_elements(p_rules) r loop
    if coalesce(jsonb_typeof(v_rule), '') <> 'object' then
      perform app.jobs_fail('value_invalid', 'A rule is not valid.', '22023');
    end if;
    v_type := v_rule ->> 'rule_type';
    v_one := jsonb_strip_nulls(jsonb_build_object(
      'rule_type', v_type,
      'amount', app.driver_pay_num(v_rule -> 'amount', 'amount'),
      'percent', app.driver_pay_num(v_rule -> 'percent', 'percent'),
      'minimum_amount', app.driver_pay_num(v_rule -> 'minimum_amount', 'amount'),
      'included_km', app.driver_pay_num(v_rule -> 'included_km', 'km'),
      'per_km_amount', app.driver_pay_num(v_rule -> 'per_km_amount', 'amount'),
      'from_km', app.driver_pay_num(v_rule -> 'from_km', 'km'),
      'to_km', app.driver_pay_num(v_rule -> 'to_km', 'km'),
      'from_value', app.driver_pay_num(v_rule -> 'from_value', 'amount'),
      'to_value', app.driver_pay_num(v_rule -> 'to_value', 'amount')));
    -- Keep only the fields of the rule's type, so a hidden field the screen left behind never counts.
    if v_type in ('flat_per_delivery', 'full_time_fixed') then
      v_one := jsonb_strip_nulls(jsonb_build_object('rule_type', v_type, 'amount', v_one -> 'amount'));
      if v_one -> 'amount' is null then
        perform app.jobs_fail('rule_amount_required', 'Type the amount.');
      end if;
    elsif v_type = 'distance_minimum' then
      v_one := jsonb_strip_nulls(jsonb_build_object('rule_type', v_type, 'minimum_amount', v_one -> 'minimum_amount',
                                                    'included_km', v_one -> 'included_km',
                                                    'per_km_amount', v_one -> 'per_km_amount'));
      if v_one -> 'minimum_amount' is null or v_one -> 'included_km' is null or v_one -> 'per_km_amount' is null then
        perform app.jobs_fail('rule_distance_required', 'Type the minimum amount, the km it covers and the rate per km after that.');
      end if;
    elsif v_type = 'distance_band' then
      v_one := jsonb_strip_nulls(jsonb_build_object('rule_type', v_type, 'from_km', v_one -> 'from_km',
                                                    'to_km', v_one -> 'to_km', 'amount', v_one -> 'amount'));
      if v_one -> 'from_km' is null or v_one -> 'amount' is null then
        perform app.jobs_fail('rule_band_required', 'Type where the band starts and its amount.');
      end if;
      if v_one -> 'to_km' is not null and (v_one ->> 'to_km')::numeric <= (v_one ->> 'from_km')::numeric then
        perform app.jobs_fail('rule_band_order', 'A band must end after it starts.');
      end if;
    elsif v_type = 'order_value_band' then
      v_one := jsonb_strip_nulls(jsonb_build_object('rule_type', v_type, 'from_value', v_one -> 'from_value',
                                                    'to_value', v_one -> 'to_value', 'amount', v_one -> 'amount',
                                                    'percent', v_one -> 'percent'));
      if v_one -> 'from_value' is null or (v_one -> 'amount' is null) = (v_one -> 'percent' is null) then
        perform app.jobs_fail('rule_band_required', 'Type where the band starts and either an amount or a percent.');
      end if;
      if v_one -> 'to_value' is not null and (v_one ->> 'to_value')::numeric <= (v_one ->> 'from_value')::numeric then
        perform app.jobs_fail('rule_band_order', 'A band must end after it starts.');
      end if;
    elsif v_type = 'delivery_fee_share' then
      v_one := jsonb_strip_nulls(jsonb_build_object('rule_type', v_type, 'percent', v_one -> 'percent'));
      if v_one -> 'percent' is null then
        perform app.jobs_fail('rule_percent_required', 'Type the percent.');
      end if;
    else
      perform app.jobs_fail('value_invalid', 'Choose a rule type.', '22023');
    end if;
    v_out := v_out || jsonb_build_array(v_one);
  end loop;
  return v_out;
end;
$$;

create or replace function app.driver_pay_can_manage() returns boolean
language sql stable
set search_path = ''
as $$ select coalesce(app.has_permission('earnings.manage_payment_profiles'), false) $$;

-- May the caller put this driver on a profile or take them off? "Manage payment profiles", or a
-- branch manager when the driver works at a branch they can see (DL-773).
create or replace function app.driver_pay_can_assign(p_tenant_id uuid, p_staff_id uuid, p_driver_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce(app.driver_pay_can_manage()
    or (app.is_branch_manager_role(app.current_role_id())
        and ((p_staff_id is not null and exists (select 1 from public.staff_branches sb
                                                 where sb.tenant_id = p_tenant_id and sb.staff_id = p_staff_id and sb.is_active
                                                   and sb.branch_id = any (app.visible_branch_ids())))
             or (p_driver_id is not null and exists (select 1 from public.external_driver_branches eb
                                                     where eb.tenant_id = p_tenant_id and eb.driver_id = p_driver_id
                                                       and eb.branch_id = any (app.visible_branch_ids()))))), false)
$$;

create or replace function app.driver_pay_can_settle(p_branch_id uuid) returns boolean
language sql stable
set search_path = ''
as $$ select coalesce(app.has_permission('earnings.settle_driver_payouts') and app.can_see_branch(p_branch_id), false) $$;

-- A payout line of the caller's company, locked for the change.
create or replace function app.driver_pay_load_line(p_tenant_id uuid, p_id text) returns public.driver_payouts
language plpgsql
set search_path = ''
as $$
declare
  v public.driver_payouts;
begin
  if p_id is null or p_id !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    perform app.jobs_fail('value_invalid', 'Choose a payout line.', '22023');
  end if;
  select * into v from public.driver_payouts d where d.tenant_id = p_tenant_id and d.id = p_id::uuid for update;
  if v.id is null then
    perform app.jobs_fail('not_found', 'Payout line not found.', 'P0002');
  end if;
  return v;
end;
$$;

-- The ids of a list action (approve, settle): 1 to 200 distinct line ids.
create or replace function app.driver_pay_ids(p_args jsonb) returns uuid[]
language plpgsql immutable
set search_path = ''
as $$
declare
  v uuid[];
begin
  if coalesce(jsonb_typeof(p_args -> 'payout_ids'), '') <> 'array' or jsonb_array_length(p_args -> 'payout_ids') not between 1 and 200 then
    perform app.jobs_fail('payouts_required', 'Choose at least one line.');
  end if;
  select array_agg(distinct x::uuid) into v from jsonb_array_elements_text(p_args -> 'payout_ids') x;
  return v;
end;
$$;

-- ===========================================================================
-- Profiles (section 8.1, 8.2)
-- ===========================================================================

create or replace function app.driver_pay_save_profile(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller   record;
  v_id       uuid := nullif(p_args ->> 'profile_id', '')::uuid;
  v_name     text := app.money_text(p_args ->> 'name', 80);
  v_rules    jsonb;
  v_old      jsonb;
  v_profile  public.payment_profiles;
  v_rule     jsonb;
  v_i        integer := 0;
begin
  select * into v_caller from app.jobs_caller();
  if not app.driver_pay_can_manage() then
    perform app.jobs_fail('not_allowed', 'You cannot manage payment profiles.', '42501');
  end if;
  if v_name is null or char_length(v_name) < 2 then
    perform app.jobs_fail('name_required', 'Type a name of at least two letters.');
  end if;
  if coalesce(jsonb_typeof(p_args -> 'is_tips_pass_through'), '') <> 'boolean' or coalesce(jsonb_typeof(p_args -> 'is_full_time'), '') <> 'boolean' then
    perform app.jobs_fail('value_invalid', 'A switch is not valid.', '22023');
  end if;
  v_rules := app.driver_pay_clean_rules(p_args -> 'rules');
  if exists (select 1 from public.payment_profiles p
             where p.tenant_id = v_caller.tenant_id and lower(p.name) = lower(v_name) and p.id is distinct from v_id) then
    perform app.jobs_fail('name_taken', 'Another profile has this name.');
  end if;

  if v_id is null then
    insert into public.payment_profiles (tenant_id, name, is_tips_pass_through, is_full_time, created_by)
    values (v_caller.tenant_id, v_name, (p_args ->> 'is_tips_pass_through')::boolean, (p_args ->> 'is_full_time')::boolean,
            v_caller.staff_id)
    returning * into v_profile;
  else
    select * into v_profile from public.payment_profiles p where p.tenant_id = v_caller.tenant_id and p.id = v_id for update;
    if v_profile.id is null then
      perform app.jobs_fail('not_found', 'Profile not found.', 'P0002');
    end if;
    v_old := app.driver_pay_profile_rules(v_caller.tenant_id, v_id);
    update public.payment_profiles
    set name = v_name, is_tips_pass_through = (p_args ->> 'is_tips_pass_through')::boolean,
        is_full_time = (p_args ->> 'is_full_time')::boolean
    where id = v_id;
    -- The rules are replaced as a whole. Lines already made keep the rules they were made with
    -- (they are copied onto each line), so only new lines use the new rules (DL-772). The old set is
    -- kept in the activity log.
    delete from public.payment_profile_rules r where r.tenant_id = v_caller.tenant_id and r.profile_id = v_id;
    perform app.log_activity(v_caller.tenant_id, 'earnings.payment_profile.rules_replaced', 'payment_profiles', v_id, null,
                             jsonb_build_object('rules', v_old), jsonb_build_object('rules', v_rules));
  end if;

  for v_rule in select r from jsonb_array_elements(v_rules) r loop
    v_i := v_i + 1;
    insert into public.payment_profile_rules (tenant_id, profile_id, rule_type, amount, percent, minimum_amount, included_km,
                                              per_km_amount, from_km, to_km, from_value, to_value, sort_order, created_by)
    values (v_caller.tenant_id, v_profile.id, v_rule ->> 'rule_type', (v_rule ->> 'amount')::numeric,
            (v_rule ->> 'percent')::numeric, (v_rule ->> 'minimum_amount')::numeric, (v_rule ->> 'included_km')::numeric,
            (v_rule ->> 'per_km_amount')::numeric, (v_rule ->> 'from_km')::numeric, (v_rule ->> 'to_km')::numeric,
            (v_rule ->> 'from_value')::numeric, (v_rule ->> 'to_value')::numeric, v_i * 10, v_caller.staff_id);
  end loop;
  return jsonb_build_object('profile_id', v_profile.id);
end;
$$;

-- Pause or resume a profile. Drivers stay on a paused profile; it makes no new lines while paused
-- (DL-772), and no one new can be put on it.
create or replace function app.driver_pay_set_profile_active(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_id     uuid := nullif(p_args ->> 'profile_id', '')::uuid;
begin
  select * into v_caller from app.jobs_caller();
  if not app.driver_pay_can_manage() then
    perform app.jobs_fail('not_allowed', 'You cannot manage payment profiles.', '42501');
  end if;
  if coalesce(jsonb_typeof(p_args -> 'is_active'), '') <> 'boolean' then
    perform app.jobs_fail('value_invalid', 'A switch is not valid.', '22023');
  end if;
  update public.payment_profiles set is_active = (p_args ->> 'is_active')::boolean
  where tenant_id = v_caller.tenant_id and id = v_id;
  if not found then
    perform app.jobs_fail('not_found', 'Profile not found.', 'P0002');
  end if;
  return jsonb_build_object('profile_id', v_id);
end;
$$;

-- Put a driver on a profile (on) or take them off (off). One profile per driver: putting a driver
-- on another profile ends their current one in the same save (section 8.1). Only drivers (staff
-- whose role is a driver, and external drivers) are accepted, by the database rule of step 1.
create or replace function app.driver_pay_assign_driver(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller  record;
  v_profile uuid := nullif(p_args ->> 'profile_id', '')::uuid;
  v_staff   uuid := nullif(p_args ->> 'staff_id', '')::uuid;
  v_driver  uuid := nullif(p_args ->> 'external_driver_id', '')::uuid;
  v_on      boolean;
begin
  select * into v_caller from app.jobs_caller();
  if (v_staff is null) = (v_driver is null) or coalesce(jsonb_typeof(p_args -> 'on'), '') <> 'boolean' then
    perform app.jobs_fail('value_invalid', 'Choose one driver.', '22023');
  end if;
  v_on := (p_args ->> 'on')::boolean;
  if not exists (select 1 from public.payment_profiles p where p.tenant_id = v_caller.tenant_id and p.id = v_profile) then
    perform app.jobs_fail('not_found', 'Profile not found.', 'P0002');
  end if;
  if v_staff is not null and not exists (select 1 from public.staff_profiles s where s.tenant_id = v_caller.tenant_id and s.id = v_staff)
     or v_driver is not null and not exists (select 1 from public.external_drivers d
                                             where d.tenant_id = v_caller.tenant_id and d.id = v_driver) then
    perform app.jobs_fail('not_found', 'Driver not found.', 'P0002');
  end if;
  if not app.driver_pay_can_assign(v_caller.tenant_id, v_staff, v_driver) then
    perform app.jobs_fail('not_allowed', 'You cannot assign this driver.', '42501');
  end if;
  -- One change at a time for a driver.
  perform pg_advisory_xact_lock(hashtextextended('homedesk.driver_pay.driver:' || coalesce(v_staff, v_driver)::text, 0));

  if v_on then
    if exists (select 1 from public.driver_profile_assignments a
               where a.tenant_id = v_caller.tenant_id and a.is_active and a.profile_id = v_profile
                 and (a.staff_id = v_staff or a.external_driver_id = v_driver)) then
      return jsonb_build_object('profile_id', v_profile, 'repeated', true);
    end if;
    if v_staff is not null and not exists (
         select 1 from public.staff_profiles sp join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id
         where sp.tenant_id = v_caller.tenant_id and sp.id = v_staff and r.is_driver) then
      perform app.jobs_fail('not_a_driver', 'Only drivers can be given a payment profile.');
    end if;
    if not exists (select 1 from public.payment_profiles p
                   where p.tenant_id = v_caller.tenant_id and p.id = v_profile and p.is_active) then
      perform app.jobs_fail('profile_paused', 'This payment profile is paused.');
    end if;
    update public.driver_profile_assignments set is_active = false, ended_at = now()
    where tenant_id = v_caller.tenant_id and is_active and (staff_id = v_staff or external_driver_id = v_driver);
    insert into public.driver_profile_assignments (tenant_id, profile_id, staff_id, external_driver_id, created_by)
    values (v_caller.tenant_id, v_profile, v_staff, v_driver, v_caller.staff_id);
  else
    update public.driver_profile_assignments set is_active = false, ended_at = now()
    where tenant_id = v_caller.tenant_id and is_active and profile_id = v_profile
      and (staff_id = v_staff or external_driver_id = v_driver);
  end if;
  return jsonb_build_object('profile_id', v_profile);
end;
$$;

-- ===========================================================================
-- Payout lines (section 8.3): override, approve, settle, correct
-- ===========================================================================

-- The desk's override (section 8.3, "External drivers"): a different amount with a reason, only
-- while the line is Calculated (step 1 rule). Tips passed through stay on top of it. Logged by the
-- activity trigger on the line.
create or replace function app.driver_pay_override(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_line   public.driver_payouts;
  v_reason text := app.money_text(p_args ->> 'reason', 300);
  v_amount numeric;
begin
  select * into v_caller from app.jobs_caller();
  v_line := app.driver_pay_load_line(v_caller.tenant_id, p_args ->> 'payout_id');
  -- Settlers in the line's branch, or the desk (Dispatch) for EXTERNAL drivers' lines only
  -- (DL-769, review B2). Nobody changes their own pay.
  if not (app.driver_pay_can_settle(v_line.branch_id)
          or (v_line.external_driver_id is not null
              and coalesce(app.has_permission('jobs.dispatch') and app.can_see_branch(v_line.branch_id), false))) then
    perform app.jobs_fail('not_allowed', 'You cannot change driver pay.', '42501');
  end if;
  if v_line.staff_id = v_caller.staff_id then
    perform app.jobs_fail('own_payout', 'Someone else changes your own pay.', '42501');
  end if;
  if v_line.line_kind <> 'payout' then
    perform app.jobs_fail('correct_original', 'Change the original line.');
  end if;
  if v_line.status <> 'calculated' then
    perform app.jobs_fail('payout_not_calculated', 'This line is already approved. Add a correction instead.');
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  v_amount := app.money_amount_or_zero(p_args ->> 'amount');
  update public.driver_payouts set override_amount = v_amount, override_reason = v_reason where id = v_line.id;
  return jsonb_build_object('id', v_line.id);
end;
$$;

-- Approve Calculated lines, or settle Approved ones, as a list (one save: all or none). Nobody
-- approves or settles their own line (DL-770).
create or replace function app.driver_pay_move(p_args jsonb, p_to text) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_ids    uuid[] := app.driver_pay_ids(p_args);
  v_line   public.driver_payouts;
  v_from   text := case when p_to = 'approved' then 'calculated' else 'approved' end;
  v_count  integer := 0;
begin
  select * into v_caller from app.jobs_caller();
  for v_line in
    select * from public.driver_payouts d
    where d.tenant_id = v_caller.tenant_id and d.id = any (v_ids)
    order by d.id
    for update
  loop
    v_count := v_count + 1;
    if not app.driver_pay_can_settle(v_line.branch_id) then
      perform app.jobs_fail('not_allowed', 'You cannot approve or settle driver pay.', '42501');
    end if;
    if v_line.staff_id = v_caller.staff_id then
      perform app.jobs_fail('own_payout', 'Someone else approves and settles your own pay.', '42501');
    end if;
    if v_line.status <> v_from then
      perform app.jobs_fail(case when p_to = 'approved' then 'payout_not_calculated' else 'payout_not_approved' end,
                            'A chosen line has already moved on. Refresh the list.');
    end if;
    -- The trip went to another driver after this line was made (DL-767, review S1): it is approved
    -- only after someone has confirmed its amount (an override, 0 when the driver did not go).
    if p_to = 'approved' and v_line.line_kind = 'payout' and v_line.override_amount is null
       and app.driver_pay_current_driver(v_line.tenant_id, coalesce(v_line.trip_id, v_line.job_id))
           is distinct from coalesce(v_line.staff_id, v_line.external_driver_id) then
      perform app.jobs_fail('driver_changed_confirm', 'Confirm the amount of a line whose driver changed first.');
    end if;
    if p_to = 'approved' then
      update public.driver_payouts set status = 'approved', approved_at = now(), approved_by = v_caller.staff_id
      where id = v_line.id;
    else
      update public.driver_payouts set status = 'settled', settled_at = now(), settled_by = v_caller.staff_id
      where id = v_line.id;
    end if;
  end loop;
  if v_count <> cardinality(v_ids) then
    perform app.jobs_fail('not_found', 'A chosen line was not found.', 'P0002');
  end if;
  return jsonb_build_object('count', v_count);
end;
$$;

-- A correction of an approved or settled line (section 8.3): more or less, with a reason. It is a
-- new line that starts Calculated and is approved and settled like any other (DL-771). Lines that
-- are still Calculated are changed with the override instead.
create or replace function app.driver_pay_correct(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_key    uuid := app.money_key(p_args ->> 'request_key');
  v_line   public.driver_payouts;
  v_reason text := app.money_text(p_args ->> 'reason', 300);
  v_amount numeric;
  v_left   numeric;
  v_prev   jsonb;
  v_id     uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_prev := app.money_repeat('driver_payouts', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  v_line := app.driver_pay_load_line(v_caller.tenant_id, p_args ->> 'payout_id');
  if not app.driver_pay_can_settle(v_line.branch_id) then
    perform app.jobs_fail('not_allowed', 'You cannot correct driver pay.', '42501');
  end if;
  if v_line.staff_id = v_caller.staff_id then
    perform app.jobs_fail('own_payout', 'Someone else corrects your own pay.', '42501');
  end if;
  if v_line.line_kind <> 'payout' then
    perform app.jobs_fail('correct_original', 'Correct the original line.');
  end if;
  if v_line.status = 'calculated' then
    perform app.jobs_fail('use_override', 'This line is not approved yet. Change its amount instead.');
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  v_amount := app.money_amount(p_args ->> 'amount');
  if p_args ->> 'direction' = 'minus' then
    -- Never below zero for the line and its corrections together.
    select v_line.payout_amount + coalesce(sum(c.payout_amount), 0) into v_left
    from public.driver_payouts c where c.tenant_id = v_line.tenant_id and c.corrects_payout_id = v_line.id;
    if v_amount > v_left then
      perform app.jobs_fail('correction_too_large', 'A correction cannot take back more than the line pays.');
    end if;
    v_amount := -v_amount;
  elsif p_args ->> 'direction' is distinct from 'plus' then
    perform app.jobs_fail('value_invalid', 'Choose more or less.', '22023');
  end if;
  insert into public.driver_payouts (tenant_id, branch_id, line_kind, profile_id, staff_id, external_driver_id, trip_id, job_id,
                                     calculated_amount, calculation, corrects_payout_id, reason, business_date, request_key,
                                     created_by)
  values (v_line.tenant_id, v_line.branch_id, 'correction', v_line.profile_id, v_line.staff_id, v_line.external_driver_id,
          v_line.trip_id, v_line.job_id, v_amount, jsonb_build_object('kind', 'correction'), v_line.id, v_reason,
          app.money_open_date(v_line.tenant_id, v_line.branch_id), v_key, v_caller.staff_id)
  returning id into v_id;
  return jsonb_build_object('id', v_id);
end;
$$;

-- ===========================================================================
-- Tips (section 8.3, DL-768): a "Tip" payment line on the job, in a mode, by whoever may record
-- money on the job. It never counts towards the bill. Cash tips are cash in hand like any other cash
-- and go through the handover. Corrections use the money module's correct_payment.
-- ===========================================================================

create or replace function app.driver_pay_record_tip(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller    record;
  v_key       uuid := app.money_key(p_args ->> 'request_key');
  v_job       public.jobs;
  v_amount    numeric;
  v_mode      public.payment_modes;
  v_reference text;
  v_prev      jsonb;
  v_id        uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_prev := app.money_repeat('payments', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  v_job := app.money_load_job(nullif(p_args ->> 'job_id', '')::uuid);
  if not app.money_may_record(v_job) then
    perform app.jobs_fail('not_allowed', 'You cannot record money on this job.', '42501');
  end if;
  if v_job.cancelled_at is not null or v_job.is_pending_lead then
    perform app.jobs_fail('job_ended', 'A tip is recorded on a job that went out.');
  end if;
  v_amount := app.money_amount(p_args ->> 'amount');
  if p_args ->> 'reference' is not null and btrim(p_args ->> 'reference') <> '' then
    v_reference := app.money_text(p_args ->> 'reference', 80);
    if v_reference is null or v_reference ~ '[[:cntrl:]]' then
      perform app.jobs_fail('reference_invalid', 'The reference is too long.');
    end if;
  end if;
  select * into v_mode from public.payment_modes m
  where m.tenant_id = v_job.tenant_id and m.id = nullif(p_args ->> 'payment_mode_id', '')::uuid;
  if v_mode.base_key in ('pay_later', 'loyalty_points') then
    perform app.jobs_fail('tip_mode_invalid', 'A tip is paid now, not on Pay Later or with points.');
  end if;
  v_id := app.money_insert_payment(v_job, 'tip', v_mode.id, v_amount, v_reference, app.money_collector(v_job, p_args),
                                   null, null, v_key);
  return jsonb_build_object('id', v_id);
end;
$$;

-- ===========================================================================
-- The door
-- ===========================================================================

create or replace function public.driver_pay_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v      jsonb := coalesce(p_args, '{}'::jsonb);
  v_out  jsonb;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  case p_action
    when 'save_profile' then v_out := app.driver_pay_save_profile(v);
    when 'set_profile_active' then v_out := app.driver_pay_set_profile_active(v);
    when 'assign_driver' then v_out := app.driver_pay_assign_driver(v);
    when 'override' then v_out := app.driver_pay_override(v);
    when 'approve' then v_out := app.driver_pay_move(v, 'approved');
    when 'settle' then v_out := app.driver_pay_move(v, 'settled');
    when 'correct' then v_out := app.driver_pay_correct(v);
    when 'record_tip' then v_out := app.driver_pay_record_tip(v);
    else
      perform app.jobs_fail('value_invalid', 'Unknown driver pay action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  when invalid_text_representation or numeric_value_out_of_range or invalid_datetime_format then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$$;

comment on function public.driver_pay_action(uuid, inet, text, jsonb) is
  'Server only: runs one driver pay action as the person of a live session, logging the verified visitor address.';

revoke execute on function
  app.driver_pay_num(jsonb, text), app.driver_pay_clean_rules(jsonb), app.driver_pay_can_manage(),
  app.driver_pay_can_assign(uuid, uuid, uuid), app.driver_pay_can_settle(uuid), app.driver_pay_load_line(uuid, text),
  app.driver_pay_ids(jsonb), app.driver_pay_save_profile(jsonb), app.driver_pay_set_profile_active(jsonb),
  app.driver_pay_assign_driver(jsonb), app.driver_pay_override(jsonb), app.driver_pay_move(jsonb, text),
  app.driver_pay_correct(jsonb), app.driver_pay_record_tip(jsonb)
from public, anon, authenticated;
grant execute on all functions in schema app to service_role;

revoke execute on function public.driver_pay_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.driver_pay_action(uuid, inet, text, jsonb) to service_role;
