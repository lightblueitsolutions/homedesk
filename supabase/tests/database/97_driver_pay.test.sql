-- Phase 2 step 6: driver pay (Phase 2 section 8). Profiles and their rules, the preview, assigning
-- drivers, the payout line at dispatch (once per trip), override, approve, settle, corrections,
-- tips (never on the bill, into the payout, cash into cash in hand), paused profiles, a driver
-- change, the reads and two companies. Every acceptance line of section 8.4 is marked [8.4].
-- Separation of the driver pay tables runs in 10_separation.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set cust1 '''d1d00000-0000-4000-8000-000000000001'''
\set auto '''d1f10000-0000-4000-8000-000000000001'''
\set b_auto '''e2f10000-0000-4000-8000-000000000001'''

-- One action through a server-only door, as the server calls it: 'ok', or the rule key (HINT),
-- else the error code.
create function pg_temp.door(p_door text, p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    execute format('select public.%I($1, $2, $3, $4)', p_door) using v_session, '198.51.100.97'::inet, p_action, p_args;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    perform app.set_visitor_ip(null);
    return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return 'ok';
end;
$$;
create function pg_temp.dp(p_user uuid, p_action text, p_args jsonb) returns text
language sql as $$ select pg_temp.door('driver_pay_action', p_user, p_action, p_args) $$;
create function pg_temp.m(p_user uuid, p_action text, p_args jsonb) returns text
language sql as $$ select pg_temp.door('money_action', p_user, p_action, p_args) $$;
create function pg_temp.dp_do(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v jsonb; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  v := public.driver_pay_action(v_session, '198.51.100.97'::inet, p_action, p_args);
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return v -> 'data';
end;
$$;
create function pg_temp.read_as(p_user uuid, p_sql text) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;
create function pg_temp.as_role(p_user uuid, p_role text, p_sql text) returns text
language plpgsql as $$
declare v_state text; v_hint text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', p_role, true);
  begin
    execute p_sql;
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate, v_hint = pg_exception_hint;
    perform set_config('role', 'none', true);
    return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  return 'ok';
end;
$$;
create function pg_temp.k() returns text language sql as $$ select gen_random_uuid()::text $$;
create function pg_temp.job(p_number text) returns uuid language sql as $$ select id from public.jobs where job_number = p_number $$;
create function pg_temp.mode(p_key text) returns uuid
language sql as $$ select id from public.payment_modes where tenant_id = 'd1000000-0000-4000-8000-000000000000' and base_key = p_key $$;
create function pg_temp.due(p_number text) returns numeric
language sql as $$
  select t.balance_due_amount from public.jobs j, app.money_bill_totals(j.tenant_id, coalesce(j.trip_id, j.id)) t
  where j.job_number = p_number
$$;
create function pg_temp.in_hand(p_staff uuid) returns numeric
language sql as $$
  select c.cash_in_hand_amount from public.staff_profiles s, app.money_staff_cash(s.tenant_id, s.id) c where s.id = p_staff
$$;
-- The payout line of a job's bill for a driver (staff or external).
create function pg_temp.line(p_number text, p_driver uuid) returns public.driver_payouts
language sql as $$
  select d.* from public.driver_payouts d join public.jobs j on coalesce(j.trip_id, j.id) = coalesce(d.trip_id, d.job_id)
  where j.job_number = p_number and d.line_kind = 'payout' and coalesce(d.staff_id, d.external_driver_id) = p_driver
$$;
create function pg_temp.lines(p_number text) returns bigint
language sql as $$
  select count(*) from public.driver_payouts d join public.jobs j on coalesce(j.trip_id, j.id) = coalesce(d.trip_id, d.job_id)
  where j.job_number = p_number and d.line_kind = 'payout'
$$;
-- A customer address a given distance (km) due north of the branch's pin code centre (682001).
create function pg_temp.address_at(p_km numeric) returns uuid
language sql as $$
  insert into public.customer_addresses (tenant_id, customer_id, address_text, pin_code, map_link)
  values ('d1000000-0000-4000-8000-000000000000', 'd1d00000-0000-4000-8000-000000000001', 'Driver pay test ' || p_km,
          '682001', 'https://www.google.com/maps/@' || round(9.966700 + p_km / 111.19508, 6) || ',76.242700,15z')
  returning id
$$;
-- A new open job of tenant A (New stage, no pending lead), optionally on a trip, with an invoice.
create function pg_temp.new_job(p_number text, p_ws uuid, p_trip uuid, p_address uuid, p_amount text) returns uuid
language plpgsql as $$
declare v uuid;
begin
  insert into public.jobs (tenant_id, branch_id, workspace_id, trip_id, job_number, customer_id, address_id, requested_on,
                           needs_text, is_pending_lead, stage_id, first_entry_by, created_by)
  values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', p_ws, p_trip, p_number,
          'd1d00000-0000-4000-8000-000000000001', p_address, current_date, 'Driver pay test', false,
          (select id from public.workspace_stages where workspace_id = p_ws and tag = 'new'),
          'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003')
  returning id into v;
  if p_amount is not null then
    perform pg_temp.m('d1c00000-0000-4000-8000-000000000002', 'add_invoice_row',
                      jsonb_build_object('job_id', v, 'invoice_number', 'INV-' || p_number, 'amount', p_amount,
                                         'request_key', pg_temp.k()));
  end if;
  return v;
end;
$$;
-- Dispatch details as the branch manager (through the jobs function, as the server runs it).
create function pg_temp.set_dispatch(p_job uuid, p_dispatch jsonb) returns void
language plpgsql as $$
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000002');
  perform set_config('role', 'service_role', true);
  perform public.set_job_dispatch(p_job, p_dispatch);
  perform set_config('role', 'none', true);
end;
$$;
create function pg_temp.to_external(p_job uuid, p_driver uuid) returns void
language sql as $$
  select pg_temp.set_dispatch(p_job, jsonb_build_object(
    'external_driver_id', p_driver,
    'transport_option_id', (select t.id from public.transport_options t
                            where t.tenant_id = 'd1000000-0000-4000-8000-000000000000' and t.is_external limit 1)))
$$;
-- Moves a job to its workspace's Dispatched stage the way the jobs functions do (stage and the time).
create function pg_temp.dispatched(p_job uuid) returns void
language sql as $$
  update public.jobs j set stage_id = (select s.id from public.workspace_stages s where s.workspace_id = j.workspace_id and s.tag = 'dispatched'),
                           stage_changed_at = now(), dispatched_at = coalesce(dispatched_at, now()),
                           dispatched_by = coalesce(dispatched_by, 'd1c00000-0000-4000-8000-000000000002')
  where j.id = p_job
$$;
create function pg_temp.rules_auto() returns jsonb
language sql as $$ select '[{"rule_type": "distance_minimum", "minimum_amount": "100", "included_km": "5", "per_km_amount": "22"}]'::jsonb $$;
create function pg_temp.preview(p_user uuid, p_rules jsonb, p_km text, p_value text default null, p_fee text default null,
                                p_tip text default null, p_pass boolean default true) returns jsonb
language sql as $$
  select pg_temp.read_as(p_user, format('select public.driver_pay_preview(%L::jsonb, %L, %L, %L, %L, %L)',
                                        p_rules, p_pass, p_km, p_value, p_fee, p_tip))
$$;

-- ======================================================================== the door
select is(pg_temp.as_role(:a_owner, 'authenticated',
  format($$select public.driver_pay_action(%L, '1.2.3.4', 'save_profile', '{}')$$, gen_random_uuid())), '42501',
  'signed-in users cannot call the driver pay door');
select is_empty($$
  select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'app' and p.proname like 'driver\_pay\_%' and has_function_privilege('authenticated', p.oid, 'execute')
$$, 'no driver pay action or calculation can be called directly by a signed-in user');
select is(pg_temp.as_role(:a_owner, 'authenticated',
  $$update public.driver_payouts set override_amount = 1, override_reason = 'x'$$), '42501',
  'the Owner cannot change a payout line directly');
select is(pg_temp.as_role(:a_owner, 'authenticated',
  format($$insert into public.payment_profiles (tenant_id, name) values (%L, 'Direct')$$, :tenant_a)), '42501',
  'the Owner cannot write a profile directly');

-- ======================================================================== the calculation (section 8.2)
select is((app.driver_pay_math(pg_temp.rules_auto(), 4, 0, 0) ->> 'amount')::numeric, 100::numeric,
  '[8.4] "minimum 100 up to 5 km, then 22 per km" pays 100 for 4 km');
select is((app.driver_pay_math(pg_temp.rules_auto(), 7, 0, 0) ->> 'amount')::numeric, 144::numeric,
  '[8.4] and 144 for 7 km');
select is((app.driver_pay_math(pg_temp.rules_auto(), 5, 0, 0) ->> 'amount')::numeric, 100::numeric, 'exactly 5 km is the minimum');
select is((app.driver_pay_math(pg_temp.rules_auto(), 7.5, 0, 0) ->> 'amount')::numeric, 155::numeric,
  'the per-km part uses the distance to one decimal, not rounded up (DL-764)');
select is((app.driver_pay_math(pg_temp.rules_auto(), null, 0, 0) ->> 'amount')::numeric, 100::numeric,
  'an unknown distance pays the minimum (DL-763)');
select is(app.driver_pay_math(pg_temp.rules_auto(), null, 0, 0) ->> 'is_distance_known', 'false', 'and says so');
select is((app.driver_pay_math('[{"rule_type": "flat_per_delivery", "amount": 40},
                                 {"rule_type": "delivery_fee_share", "percent": 50},
                                 {"rule_type": "order_value_band", "from_value": 0, "to_value": 1000, "amount": 10},
                                 {"rule_type": "order_value_band", "from_value": 1000, "percent": 2},
                                 {"rule_type": "distance_band", "from_km": 0, "to_km": 3, "amount": 15},
                                 {"rule_type": "distance_band", "from_km": 3, "amount": 30},
                                 {"rule_type": "full_time_fixed", "amount": 5}]', 3, 1500, 60) ->> 'amount')::numeric,
  (40 + 30 + 30 + 30 + 5)::numeric,
  'every rule is added together: flat 40 + half the 60 fee + 2% of 1,500 + the 3 km band (from 3 on) + 5 full-time');
select is((app.driver_pay_math('[{"rule_type": "order_value_band", "from_value": 0, "to_value": 1000, "amount": 10}]', 0, 1000, 0)
           ->> 'amount')::numeric, 0::numeric, 'a band stops before its "to" value (DL-766)');
select is((app.driver_pay_math('[{"rule_type": "delivery_fee_share", "percent": 33.33}]', 0, 0, 10) ->> 'amount')::numeric,
  3.33::numeric, 'parts are rounded to the paisa');

-- ======================================================================== profiles (section 8.1)
select is(pg_temp.dp(:a_manager, 'save_profile', jsonb_build_object('name', 'Auto-rickshaw', 'is_tips_pass_through', true,
  'is_full_time', false, 'rules', pg_temp.rules_auto())), 'not_allowed', 'a branch manager cannot make a profile (Owner only)');
select is(pg_temp.dp(:a_owner, 'save_profile', jsonb_build_object('name', 'Auto-rickshaw', 'is_tips_pass_through', true,
  'is_full_time', false, 'rules', '[]'::jsonb)), 'rules_required', 'a profile needs at least one rule');
select is(pg_temp.dp(:a_owner, 'save_profile', jsonb_build_object('name', 'Auto-rickshaw', 'is_tips_pass_through', true,
  'is_full_time', false, 'rules', '[{"rule_type": "distance_minimum", "minimum_amount": "100"}]'::jsonb)), 'rule_distance_required',
  'a distance rule needs its minimum, its km and its rate');
select is(pg_temp.dp(:a_owner, 'save_profile', jsonb_build_object('name', 'Auto-rickshaw', 'is_tips_pass_through', true,
  'is_full_time', false, 'rules', '[{"rule_type": "distance_band", "from_km": "5", "to_km": "3", "amount": "10"}]'::jsonb)),
  'rule_band_order', 'a band must end after it starts');
select is(pg_temp.dp(:a_owner, 'save_profile', jsonb_build_object('name', 'Auto-rickshaw', 'is_tips_pass_through', true,
  'is_full_time', false, 'rules', '[{"rule_type": "delivery_fee_share", "percent": "150"}]'::jsonb)),
  'rule_value_invalid', 'a percent is at most 100');
select is(pg_temp.dp(:a_owner, 'save_profile', jsonb_build_object('name', 'Auto-rickshaw', 'is_tips_pass_through', true,
  'is_full_time', false, 'rules', '[{"rule_type": "flat_per_delivery", "amount": "-4"}]'::jsonb)),
  'rule_value_invalid', 'no negative amounts');
select is(pg_temp.dp(:a_owner, 'save_profile', jsonb_build_object('name', 'Auto-rickshaw', 'is_tips_pass_through', 'yes',
  'is_full_time', false, 'rules', pg_temp.rules_auto())), 'value_invalid', 'the switches are on or off');
select is(pg_temp.dp(:a_owner, 'save_profile', jsonb_build_object('name', 'Auto-rickshaw', 'is_tips_pass_through', true,
  'is_full_time', false, 'rules', pg_temp.rules_auto()
    || '[{"rule_type": "flat_per_delivery", "amount": "5", "percent": "9", "from_km": "3"}]'::jsonb)), 'ok',
  'the Owner makes the auto-rickshaw profile');
select is((select count(*) from public.payment_profile_rules r join public.payment_profiles p on p.id = r.profile_id
           where p.name = 'Auto-rickshaw'), 2::bigint, 'with its two rules');
select is((select r.percent from public.payment_profile_rules r join public.payment_profiles p on p.id = r.profile_id
           where p.name = 'Auto-rickshaw' and r.rule_type = 'flat_per_delivery'), null,
  'a field that does not belong to the rule type is dropped, never saved');
\set prof '(select id from public.payment_profiles where name = ''Auto-rickshaw'')'
select is(pg_temp.dp(:a_owner, 'save_profile', jsonb_build_object('name', 'auto-RICKSHAW', 'is_tips_pass_through', true,
  'is_full_time', false, 'rules', pg_temp.rules_auto())), 'name_taken', 'two profiles cannot share a name');
select is(pg_temp.dp(:a_owner, 'save_profile', jsonb_build_object('profile_id', :prof, 'name', 'Auto-rickshaw',
  'is_tips_pass_through', true, 'is_full_time', false, 'rules', pg_temp.rules_auto())), 'ok', 'the Owner edits it back to one rule');
select is((select count(*) from public.payment_profile_rules where profile_id = :prof), 1::bigint, 'the rules are replaced as a whole');
select ok(exists (select 1 from public.activity_log a where a.record_id = :prof
                  and a.action = 'earnings.payment_profile.rules_replaced' and a.old_values -> 'rules' ->> 1 is not null
                  and a.ip_address = '198.51.100.97'),
  'the old rules are kept in the activity log, with the verified visitor address');
select is(pg_temp.dp(:b_owner, 'save_profile', jsonb_build_object('profile_id', :prof, 'name', 'Taken over',
  'is_tips_pass_through', true, 'is_full_time', false, 'rules', pg_temp.rules_auto())), 'not_found',
  'another company''s Owner cannot reach this profile');

-- The preview (section 8.1) uses the saved checks and the same calculation.
select is((pg_temp.preview(:a_owner, pg_temp.rules_auto(), '7', '500', '40', '20') ->> 'payout_amount')::numeric, 164::numeric,
  'the preview shows 144 for 7 km plus a 20 tip passed through');
select is((pg_temp.preview(:a_owner, pg_temp.rules_auto(), '7', '500', '40', '20', false) ->> 'payout_amount')::numeric, 144::numeric,
  'without tips pass-through the tip is not added');
select is(pg_temp.preview(:a_manager, pg_temp.rules_auto(), '7'), null, 'only the profile manager sees the preview');
select is(pg_temp.as_role(:a_owner, 'authenticated',
  $$select public.driver_pay_preview('[{"rule_type": "distance_minimum"}]', true, '7', null, null, null)$$), 'rule_distance_required',
  'the preview refuses the same rules a save refuses');

-- ======================================================================== assign drivers (section 8.1)
select is(pg_temp.dp(:a_owner, 'assign_driver', jsonb_build_object('profile_id', :prof, 'staff_id', :a_reception, 'on', true)),
  'not_a_driver', '[8.4] a non-driver cannot be assigned to a profile');
select throws_ok(format($$insert into public.driver_profile_assignments (tenant_id, profile_id, staff_id)
                          values (%L, %L, %L)$$, :tenant_a, :prof, :a_reception),
  '23514', null, '[8.4] the database refuses it whoever writes');
select is(pg_temp.dp(:a_reception, 'assign_driver', jsonb_build_object('profile_id', :prof, 'external_driver_id', :auto, 'on', true)),
  'not_allowed', 'a receptionist cannot assign drivers');
select is(pg_temp.dp(:a_manager, 'assign_driver', jsonb_build_object('profile_id', :prof, 'external_driver_id', :auto, 'on', true)),
  'ok', 'a branch manager assigns the branch''s external driver (Assign drivers: OW, BM)');
select is((select count(*) from public.driver_profile_assignments where external_driver_id = :auto and is_active), 1::bigint,
  'one profile per driver: the fixture profile ended in the same save');
select is((select profile_id from public.driver_profile_assignments where external_driver_id = :auto and is_active), :prof,
  'and the driver is on the new one');
select is(pg_temp.dp(:a_owner, 'assign_driver', jsonb_build_object('profile_id', :prof, 'staff_id', :a_field2, 'on', true)), 'ok',
  'the Owner assigns the staff driver');
select is(pg_temp.dp(:a_owner, 'assign_driver', jsonb_build_object('profile_id', :prof, 'external_driver_id', :b_auto, 'on', true)),
  'not_found', 'another company''s driver cannot be assigned');
select is(jsonb_array_length(pg_temp.read_as(:a_manager, 'select public.driver_pay_profiles()') -> 'drivers'), 2,
  'the branch manager sees the drivers of their branches');
select is(pg_temp.read_as(:a_reception, 'select public.driver_pay_profiles()'), null, 'a receptionist sees no profiles');

-- ======================================================================== the line at dispatch (section 8.3)
insert into public.trips (id, tenant_id, branch_id) values ('d1970000-0000-4000-8000-000000000001', :tenant_a, :a_branch_parent);
select pg_temp.new_job('PD-970001', :ws_pd, 'd1970000-0000-4000-8000-000000000001', pg_temp.address_at(4), '300');
select pg_temp.new_job('LS-970002', :ws_ls, 'd1970000-0000-4000-8000-000000000001', pg_temp.address_at(7), '200');
select pg_temp.to_external(pg_temp.job('PD-970001'), :auto);
select is(pg_temp.lines('PD-970001'), 0::bigint, 'choosing the driver alone makes no line');
select pg_temp.dispatched(pg_temp.job('PD-970001'));
select pg_temp.dispatched(pg_temp.job('LS-970002'));
select is(pg_temp.lines('PD-970001'), 1::bigint, '[8.4] a trip with two jobs creates one payout line');
select is((pg_temp.line('PD-970001', :auto)).calculated_amount, 144.00::numeric(14,2),
  'the farthest stop of the trip (7 km) sets the distance: 144');
select is((pg_temp.line('PD-970001', :auto)).calculated_amount,
  (pg_temp.preview(:a_owner, pg_temp.rules_auto(), (pg_temp.line('PD-970001', :auto)).calculation ->> 'distance_km',
                   (pg_temp.line('PD-970001', :auto)).calculation ->> 'order_value',
                   (pg_temp.line('PD-970001', :auto)).calculation ->> 'delivery_fee') ->> 'amount')::numeric,
  '[8.4] the preview matches the real payout line for the same inputs');
select is(((pg_temp.line('PD-970001', :auto)).calculation ->> 'order_value')::numeric, 500::numeric,
  'the line keeps the order value it used (both jobs'' invoices)');
select is((pg_temp.line('PD-970001', :auto)).status, 'calculated', 'a new line is Calculated');
select is(((pg_temp.line('PD-970001', :auto)).calculation #>> '{rules,0,per_km_amount}')::numeric, 22::numeric,
  'the line keeps a copy of the rules it was worked out with');

-- Cancelling one job of a trip does not change driver pay (section 8.3).
update public.jobs set cancelled_at = now(), cancel_reason = 'customer_cancelled', cancelled_by = :a_manager,
  stage_id = (select id from public.workspace_stages where workspace_id = :ws_ls and tag = 'cancelled')
where id = pg_temp.job('LS-970002');
select is((pg_temp.line('PD-970001', :auto)).payout_amount, 144.00::numeric(14,2), 'cancelling one job of the trip leaves the pay');

-- The real path: a single job, dispatched to the staff driver on their own bike, through move_job_stage.
select pg_temp.new_job('LS-970003', :ws_ls, null, pg_temp.address_at(4), '100');
select pg_temp.set_dispatch(pg_temp.job('LS-970003'), jsonb_build_object('assigned_staff_id', :a_field2,
  'transport_option_id', (select id from public.transport_options where tenant_id = :tenant_a and name = 'Own bike')));
select pg_temp.job('LS-970003') as moved_job,
       (select id from public.workspace_stages where workspace_id = :ws_ls and tag = 'dispatched') as moved_to \gset
select pg_temp.login_as(:a_manager);
set local role service_role;
select public.move_job_stage(:'moved_job', :'moved_to', null);
reset role;
select is((pg_temp.line('LS-970003', :a_field2)).calculated_amount, 100.00::numeric(14,2),
  'dispatching through the jobs screen pays the assigned delivery person (a driver role) by their profile (DL-761)');
select is((pg_temp.line('LS-970003', :a_field2)).created_by, :a_manager, 'the line is made by the person who dispatched');

-- No profile, no line; a paused profile makes no new lines (DL-772).
select is(pg_temp.dp(:a_owner, 'set_profile_active', jsonb_build_object('profile_id', :prof, 'is_active', false)), 'ok',
  'the Owner pauses the profile');
select is(pg_temp.dp(:a_owner, 'assign_driver', jsonb_build_object('profile_id', :prof, 'staff_id', :a_field2, 'on', true)), 'ok',
  'a driver already on it stays (repeat)');
select pg_temp.new_job('LS-970004', :ws_ls, null, pg_temp.address_at(4), '100');
select pg_temp.to_external(pg_temp.job('LS-970004'), :auto);
select pg_temp.dispatched(pg_temp.job('LS-970004'));
select is(pg_temp.lines('LS-970004'), 0::bigint, 'a paused profile makes no new line');
select is(pg_temp.dp(:a_owner, 'set_profile_active', jsonb_build_object('profile_id', :prof, 'is_active', true)), 'ok',
  'the Owner resumes it');

-- A driver change after dispatch (DL-767): the new driver gets their own line; the first stays, flagged.
select pg_temp.set_dispatch(pg_temp.job('LS-970004'), jsonb_build_object('assigned_staff_id', :a_field2,
  'transport_option_id', (select id from public.transport_options where tenant_id = :tenant_a and name = 'Own bike')));
select is(pg_temp.lines('LS-970004'), 1::bigint, 'handing the job to the staff driver makes their line');
select pg_temp.dp(:a_owner, 'set_profile_active', jsonb_build_object('profile_id', :prof, 'is_active', true));
select pg_temp.to_external(pg_temp.job('LS-970003'), :auto);
select is(pg_temp.lines('LS-970003'), 2::bigint, 'handing a dispatched job to another driver makes a second line, one per driver');
select is((select (l ->> 'is_driver_changed')::boolean
           from jsonb_array_elements(pg_temp.read_as(:a_manager, 'select public.driver_pay_payouts()') -> 'lines') l
           where (l ->> 'id')::uuid = (pg_temp.line('LS-970003', :a_field2)).id), true,
  'the first driver''s line is flagged for the desk to check');

-- ======================================================================== tips (section 8.3)
select is(pg_temp.dp(:a_field1, 'record_tip', jsonb_build_object('job_id', pg_temp.job('PD-970001'), 'amount', '20',
  'payment_mode_id', pg_temp.mode('cash'), 'request_key', pg_temp.k())), 'not_found',
  'someone off the job without "Record payments" cannot add a tip (they do not even see the job)');
select is(pg_temp.dp(:a_reception, 'record_tip', jsonb_build_object('job_id', pg_temp.job('PD-970001'), 'amount', '20',
  'payment_mode_id', pg_temp.mode('pay_later'), 'request_key', pg_temp.k())), 'tip_mode_invalid',
  'a tip is never on Pay Later');
select is(pg_temp.due('PD-970001'), 300.00::numeric, 'the trip owes 300 before the tip (the cancelled job''s 200 left the bill)');
select is(pg_temp.dp(:a_reception, 'record_tip', jsonb_build_object('job_id', pg_temp.job('PD-970001'), 'amount', '30',
  'payment_mode_id', pg_temp.mode('upi'), 'request_key', pg_temp.k())), 'ok', 'the desk records a 30 UPI tip');
select is(pg_temp.due('PD-970001'), 300.00::numeric, 'a tip never counts towards the bill');
select is((pg_temp.line('PD-970001', :auto)).tip_amount, 30.00::numeric(14,2), 'with tips pass-through on, the tip joins the payout line');
select is((pg_temp.line('PD-970001', :auto)).payout_amount, 174.00::numeric(14,2), 'which now pays 144 + 30');
-- A cash tip the staff driver collects is cash in their hand (assumption: cash tips enter cash handover).
select is(pg_temp.in_hand(:a_field2), pg_temp.in_hand(:a_field2), 'baseline');
create temp table hand_before as select pg_temp.in_hand(:a_field2) as amount;
select is(pg_temp.dp(:a_reception, 'record_tip', jsonb_build_object('job_id', pg_temp.job('LS-970004'), 'amount', '15',
  'payment_mode_id', pg_temp.mode('cash'), 'collected_by_staff_id', :a_field2, 'request_key', pg_temp.k())), 'ok',
  'a 15 cash tip the staff driver took');
select is(pg_temp.in_hand(:a_field2) - (select amount from hand_before), 15.00::numeric,
  'a cash tip enters the collector''s cash in hand, so it goes through the cash handover');
select is((pg_temp.line('LS-970004', :a_field2)).tip_amount, 15.00::numeric(14,2),
  'and joins the newest line of the bill (the current driver)');
select is((pg_temp.line('LS-970004', :auto)), null::public.driver_payouts, 'no line for the paused-profile dispatch');

-- ======================================================================== override, approve, settle (section 8.3)
\set l1 '(pg_temp.line(''PD-970001'', ''d1f10000-0000-4000-8000-000000000001'')).id'
select is(pg_temp.dp(:a_manager, 'override', jsonb_build_object('payout_id', :l1, 'amount', '160')), 'reason_required',
  'an override needs a reason');
select is(pg_temp.dp(:a_field1, 'override', jsonb_build_object('payout_id', :l1, 'amount', '160', 'reason', 'x')), 'not_allowed',
  'field staff cannot override driver pay');
select is(pg_temp.dp(:a_reception, 'override', jsonb_build_object('payout_id', :l1, 'amount', '160',
  'reason', 'Driver says the rate is 160 after the trip')), 'ok', 'the desk overrides with a reason');
select is((pg_temp.line('PD-970001', :auto)).payout_amount, 190.00::numeric(14,2), 'the override replaces the calculation; the tip stays on top');
select ok(exists (select 1 from public.activity_log a where a.record_id = :l1 and a.new_values ? 'override_amount'),
  'the override is logged');
select is(pg_temp.dp(:a_reception, 'approve', jsonb_build_object('payout_ids', jsonb_build_array(:l1))), 'not_allowed',
  'the desk cannot approve (Approve and settle driver payouts: OW, BM, CA)');
select is(pg_temp.dp(:a_cashier, 'settle', jsonb_build_object('payout_ids', jsonb_build_array(:l1))), 'payout_not_approved',
  'a Calculated line cannot be settled');
select is(pg_temp.dp(:a_cashier, 'approve', jsonb_build_object('payout_ids', jsonb_build_array(:l1))), 'ok', 'the cashier approves');
select is((pg_temp.line('PD-970001', :auto)).status, 'approved', 'the line is Approved');
select is(pg_temp.dp(:a_manager, 'override', jsonb_build_object('payout_id', :l1, 'amount', '1', 'reason', 'x')),
  'payout_not_calculated', 'an approved line''s amount cannot change');
select is(pg_temp.dp(:a_reception, 'record_tip', jsonb_build_object('job_id', pg_temp.job('PD-970001'), 'amount', '10',
  'payment_mode_id', pg_temp.mode('upi'), 'request_key', pg_temp.k())), 'ok', 'another 10 tip after approval');
select is((select sum(c.calculated_amount) from public.driver_payouts c where c.corrects_payout_id = :l1 and c.calculation ->> 'kind' = 'tip'),
  10.00::numeric, 'it reaches the driver as a correction line');
select is(pg_temp.dp(:a_cashier, 'settle', jsonb_build_object('payout_ids', jsonb_build_array(:l1))), 'ok', 'the cashier settles');
select is((pg_temp.line('PD-970001', :auto)).status, 'settled', 'the line is Settled');
select throws_ok(format($$update public.driver_payouts set tip_amount = 0 where id = %L$$, :l1), '42501', null,
  'a settled line never changes, whoever writes');
select throws_ok(format($$delete from public.driver_payouts where id = %L$$, :l1), '42501', null, 'payout lines are never deleted');

-- A tip taken back after settlement is a minus correction (money module), and the driver's pay follows.
select is(pg_temp.m(:a_manager, 'correct_payment', jsonb_build_object('payment_id',
    (select p.id from public.payments p where p.job_id = pg_temp.job('PD-970001') and p.kind = 'tip' and p.amount = 30),
    'direction', 'minus', 'amount', '30', 'reason', 'Tip was entered twice', 'request_key', pg_temp.k())), 'ok',
  'a manager takes the 30 tip back with a reason');
select is(pg_temp.due('PD-970001'), 300.00::numeric, 'the correction of a tip does not touch the bill either');
select is((select sum(c.calculated_amount) from public.driver_payouts c where c.corrects_payout_id = :l1 and c.calculation ->> 'kind' = 'tip'),
  -20.00::numeric, 'the driver''s tip corrections now add up to the 10 net tip');

-- Corrections of an approved or settled line (section 8.3, DL-771).
select is(pg_temp.dp(:a_manager, 'correct', jsonb_build_object('payout_id', (pg_temp.line('LS-970003', :a_field2)).id,
  'direction', 'plus', 'amount', '5', 'reason', 'x', 'request_key', pg_temp.k())), 'use_override',
  'a Calculated line is changed with the override, not a correction');
select is(pg_temp.dp(:a_manager, 'correct', jsonb_build_object('payout_id', :l1, 'direction', 'minus', 'amount', '999',
  'reason', 'Too much', 'request_key', pg_temp.k())), 'correction_too_large', 'a correction cannot take back more than the line pays');
select is(pg_temp.dp(:a_manager, 'correct', jsonb_build_object('payout_id', :l1, 'direction', 'plus', 'amount', '25',
  'request_key', pg_temp.k())), 'reason_required', 'a correction needs a reason');
select is(pg_temp.dp(:a_manager, 'correct', jsonb_build_object('payout_id', :l1, 'direction', 'plus', 'amount', '25',
  'reason', 'Waiting time at the customer', 'request_key', pg_temp.k())), 'ok', 'the manager adds 25 for waiting time');
select is((select status from public.driver_payouts where corrects_payout_id = :l1 and reason = 'Waiting time at the customer'),
  'calculated', 'the correction starts Calculated and is approved and settled like any other line');
select is(pg_temp.dp(:b_owner, 'approve', jsonb_build_object('payout_ids', jsonb_build_array(:l1))), 'not_found',
  'another company''s Owner cannot reach the line');

-- Nobody approves or settles their own pay (DL-770).
insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select :tenant_a, sp.role_id, 'earnings.settle_driver_payouts', 'full' from public.staff_profiles sp where sp.id = :a_field2
on conflict do nothing;
select is(pg_temp.dp(:a_field2, 'approve', jsonb_build_object('payout_ids', jsonb_build_array((pg_temp.line('LS-970004', :a_field2)).id))),
  'own_payout', 'a driver with the permission still cannot approve their own line');

-- Review B2: the desk changes only external drivers' pay; nobody changes or corrects their own.
select is(pg_temp.dp(:a_reception, 'override', jsonb_build_object('payout_id', (pg_temp.line('LS-970004', :a_field2)).id,
  'amount', '0', 'reason', 'x')), 'not_allowed', 'the desk cannot change a staff driver''s pay (DL-769)');
select is(pg_temp.dp(:a_field2, 'override', jsonb_build_object('payout_id', (pg_temp.line('LS-970004', :a_field2)).id,
  'amount', '999', 'reason', 'x')), 'own_payout', 'a driver who may settle still cannot change their own line');
select is(pg_temp.dp(:a_field2, 'correct', jsonb_build_object('payout_id', (pg_temp.line('LS-970004', :a_field2)).id,
  'direction', 'plus', 'amount', '5', 'reason', 'x', 'request_key', pg_temp.k())), 'own_payout',
  'nor correct it');
select is((select (l ->> 'can_override')::boolean
           from jsonb_array_elements(pg_temp.read_as(:a_reception, format('select public.driver_pay_job(%L)',
                                                     pg_temp.job('PD-970001'))) -> 'lines') l limit 1), true,
  'the job card offers the desk the change on an external driver''s line');

-- Review S1: a line whose driver changed is approved only after someone confirms its amount.
select is(pg_temp.dp(:a_cashier, 'approve', jsonb_build_object('payout_ids',
  jsonb_build_array((pg_temp.line('LS-970003', :a_field2)).id))), 'driver_changed_confirm',
  'the first driver''s line after a driver change is not approved as it stands');
select is(pg_temp.dp(:a_manager, 'override', jsonb_build_object('payout_id', (pg_temp.line('LS-970003', :a_field2)).id,
  'amount', '0', 'reason', 'Did not go: handed to the auto')), 'ok', 'the manager sets it to 0 with a reason');
select is(pg_temp.dp(:a_cashier, 'approve', jsonb_build_object('payout_ids',
  jsonb_build_array((pg_temp.line('LS-970003', :a_field2)).id))), 'ok', 'then it can be approved');

-- Review B1: a tip is on one line only; a driver change moves it, never copies it.
select pg_temp.new_job('LS-970005', :ws_ls, null, pg_temp.address_at(4), '100');
select pg_temp.to_external(pg_temp.job('LS-970005'), :auto);
select pg_temp.dispatched(pg_temp.job('LS-970005'));
select is(pg_temp.dp(:a_reception, 'record_tip', jsonb_build_object('job_id', pg_temp.job('LS-970005'), 'amount', '50',
  'payment_mode_id', pg_temp.mode('upi'), 'request_key', pg_temp.k())), 'ok', 'a 50 tip on the auto''s delivery');
select is((pg_temp.line('LS-970005', :auto)).payout_amount, 150.00::numeric(14,2), 'the auto''s line pays 100 + 50');
select pg_temp.set_dispatch(pg_temp.job('LS-970005'), jsonb_build_object('assigned_staff_id', :a_field2,
  'transport_option_id', (select id from public.transport_options where tenant_id = :tenant_a and name = 'Own bike')));
select is((pg_temp.line('LS-970005', :a_field2)).tip_amount, 50.00::numeric(14,2), 'the tip moves to the driver now on it');
select is((pg_temp.line('LS-970005', :auto)).tip_amount, 0.00::numeric(14,2), 'and leaves the first driver''s line');
select is((select sum(d.tip_amount) from public.driver_payouts d where coalesce(d.trip_id, d.job_id) = pg_temp.job('LS-970005')),
  50.00::numeric, 'a 50 tip is owed once, not twice');
select is(pg_temp.dp(:a_reception, 'override', jsonb_build_object('payout_id', (pg_temp.line('LS-970005', :auto)).id,
  'amount', '0', 'reason', 'Did not go')), 'ok', 'the desk sets the auto''s line to 0');
select is((pg_temp.line('LS-970005', :auto)).payout_amount, 0.00::numeric(14,2), 'which then pays nothing at all');

-- The same after approval: the first line gets a minus "tip moved" correction.
insert into public.trips (id, tenant_id, branch_id) values ('d1970000-0000-4000-8000-000000000002', :tenant_a, :a_branch_parent);
select pg_temp.new_job('LS-970006', :ws_ls, 'd1970000-0000-4000-8000-000000000002', pg_temp.address_at(4), '100');
select pg_temp.new_job('LS-970007', :ws_ls, 'd1970000-0000-4000-8000-000000000002', pg_temp.address_at(4), '100');
select pg_temp.to_external(pg_temp.job('LS-970006'), :auto);
select pg_temp.dispatched(pg_temp.job('LS-970006'));
select is(pg_temp.dp(:a_reception, 'record_tip', jsonb_build_object('job_id', pg_temp.job('LS-970006'), 'amount', '40',
  'payment_mode_id', pg_temp.mode('cash'), 'request_key', pg_temp.k())), 'ok', 'a 40 tip on the first stop of a trip');
select is(pg_temp.dp(:a_cashier, 'approve', jsonb_build_object('payout_ids',
  jsonb_build_array((pg_temp.line('LS-970006', :auto)).id))), 'ok', 'the auto''s line is approved with the tip');
select pg_temp.set_dispatch(pg_temp.job('LS-970006'), jsonb_build_object('assigned_staff_id', :a_field2,
  'transport_option_id', (select id from public.transport_options where tenant_id = :tenant_a and name = 'Own bike')));
select is((pg_temp.line('LS-970006', :a_field2)).tip_amount, 40.00::numeric(14,2), 'the new driver''s line takes the tip');
select is((select sum(c.calculated_amount) from public.driver_payouts c
           where c.corrects_payout_id = (pg_temp.line('LS-970006', :auto)).id and c.calculation ->> 'kind' = 'tip'),
  -40.00::numeric, 'the approved line gets a minus tip correction');
select is((select sum(d.tip_amount) + coalesce(sum(c.calculated_amount) filter (where c.id is not null), 0)
           from public.driver_payouts d
           left join public.driver_payouts c on c.corrects_payout_id = d.id and c.calculation ->> 'kind' = 'tip'
           where d.line_kind = 'payout' and d.trip_id = 'd1970000-0000-4000-8000-000000000002'),
  40.00::numeric, 'the trip''s drivers are owed the 40 tip once');

-- ======================================================================== reads
select is(pg_temp.read_as(:a_manager, 'select public.driver_pay_payouts()') -> 'can_assign', 'true'::jsonb,
  'a branch manager is offered the link to give drivers a profile');
select is(pg_temp.read_as(:a_cashier, 'select public.driver_pay_payouts()') -> 'can_assign', 'false'::jsonb,
  'a cashier settles but does not give drivers a profile');
select is(pg_temp.read_as(:a_reception, 'select public.driver_pay_payouts()') -> 'can_settle', 'false'::jsonb,
  'the desk reads the payouts list without approving');
select ok(not exists (select 1 from jsonb_array_elements(pg_temp.read_as(:a_reception, 'select public.driver_pay_payouts()') -> 'lines') l
                      where l ->> 'staff_id' is not null),
  'and sees only external drivers'' lines (the desk sees the pay worked out at dispatch)');
select is(pg_temp.read_as(:a_field1, 'select public.driver_pay_payouts()'), null, 'field staff do not see the payouts list');
select is(pg_temp.read_as(:b_owner, 'select public.driver_pay_payouts()') -> 'lines' -> 0 ->> 'branch_id', :b_branch::text,
  'the other company sees only its own lines');
select ok(jsonb_array_length(pg_temp.read_as(:a_field2, 'select public.driver_pay_mine()') -> 'lines') >= 2,
  'the staff driver sees their own lines on the phone');
select is((pg_temp.read_as(:a_field2, 'select public.driver_pay_mine()') ->> 'owed_amount')::numeric,
  (select sum(payout_amount) from public.driver_payouts where staff_id = :a_field2 and status <> 'settled'),
  'with what is still owed to them');
select is(jsonb_array_length(pg_temp.read_as(:a_reception, format('select public.driver_pay_job(%L)', pg_temp.job('PD-970001'))) -> 'tips'),
  3, 'the job page lists the tips and their correction');
select is((pg_temp.read_as(:a_reception, format('select public.driver_pay_job(%L)', pg_temp.job('PD-970001'))) ->> 'tips_total')::numeric,
  10.00::numeric, 'with the net tip');
select is(jsonb_array_length(pg_temp.read_as(:a_verifier, format('select public.driver_pay_job(%L)', pg_temp.job('LS-970004'))) -> 'lines'),
  0, 'someone without the payout rights sees no pay lines on the job page');
select is(pg_temp.read_as(:b_owner, format('select public.driver_pay_job(%L)', pg_temp.job('PD-970001'))), null,
  'another company sees nothing of the job');

-- ======================================================================== the refusals nothing else asks for (finding 36)
\set nobody '''00000000-0000-4000-8000-0000000000ff'''
select is(pg_temp.dp(:a_owner, 'pay_everyone', '{}'), 'value_invalid', 'an unknown driver pay action is refused');
select is(pg_temp.dp(:a_owner, 'correct', jsonb_build_object('payout_id', 'x', 'request_key', pg_temp.k())), 'value_invalid',
  'an id that is no id is a refusal, not a fault of the server');

-- One rule of a profile, saved in a profile of its own.
create function pg_temp.with_rule(p_rule jsonb) returns text
language sql as $$
  select pg_temp.dp('d1c00000-0000-4000-8000-000000000001', 'save_profile', jsonb_build_object('name', 'Rule test ' || left(gen_random_uuid()::text, 8),
    'is_tips_pass_through', true, 'is_full_time', false, 'rules', jsonb_build_array(p_rule)))
$$;
select is(pg_temp.dp(:a_owner, 'save_profile', jsonb_build_object('name', 'Too many', 'is_tips_pass_through', true, 'is_full_time', false,
    'rules', (select jsonb_agg('{"rule_type": "flat_per_delivery", "amount": "1"}'::jsonb) from generate_series(1, 31)))), 'rules_too_many',
  'a profile has at most 30 rules');
select is(pg_temp.dp(:a_owner, 'save_profile', jsonb_build_object('name', 'X', 'is_tips_pass_through', true, 'is_full_time', false,
    'rules', pg_temp.rules_auto())), 'name_required', 'and a name of two letters or more');
select is(pg_temp.with_rule('"flat"'), 'value_invalid', 'a rule that is no rule');
select is(pg_temp.with_rule('{"rule_type": "per_smile", "amount": "5"}'), 'value_invalid', 'a rule of an unknown kind');
select is(pg_temp.with_rule('{"rule_type": "flat_per_delivery"}'), 'rule_amount_required', 'an amount per delivery needs the amount');
select is(pg_temp.with_rule('{"rule_type": "distance_band", "from_km": "0"}'), 'rule_band_required', 'a distance band needs its amount');
select is(pg_temp.with_rule('{"rule_type": "order_value_band", "from_value": "0"}'), 'rule_band_required', 'an order band needs an amount or a percent');
select is(pg_temp.with_rule('{"rule_type": "order_value_band", "from_value": "0", "amount": "5", "percent": "5"}'), 'rule_band_required', 'and not both');
select is(pg_temp.with_rule('{"rule_type": "order_value_band", "from_value": "100", "to_value": "100", "amount": "5"}'), 'rule_band_order',
  'an order band ends after it starts');
select is(pg_temp.with_rule('{"rule_type": "order_value_band", "from_value": "0", "to_value": "100", "percent": "5"}'), 'ok', 'a good one is kept');
select is(pg_temp.with_rule('{"rule_type": "delivery_fee_share"}'), 'rule_percent_required', 'a share of the delivery fee needs its percent');
select is(pg_temp.with_rule('{"rule_type": "delivery_fee_share", "percent": "50"}'), 'ok', 'and is kept with it');

-- Switching a profile off, and drivers on it.
create temp table prof2 as
select (pg_temp.dp_do(:a_owner, 'save_profile', jsonb_build_object('name', 'Second profile', 'is_tips_pass_through', true, 'is_full_time', false,
  'rules', pg_temp.rules_auto())) ->> 'profile_id')::uuid as id;
select isnt((select id from prof2), null, 'a second profile');
select is(pg_temp.dp(:a_manager, 'set_profile_active', jsonb_build_object('profile_id', (select id from prof2), 'is_active', false)), 'not_allowed',
  'a manager does not switch a profile off');
select is(pg_temp.dp(:a_owner, 'set_profile_active', jsonb_build_object('profile_id', (select id from prof2), 'is_active', 'perhaps')), 'value_invalid',
  'on or off, nothing else');
select is(pg_temp.dp(:a_owner, 'set_profile_active', jsonb_build_object('profile_id', :nobody, 'is_active', false)), 'not_found', 'a profile that is not there');
create function pg_temp.assign(p_profile uuid, p_on boolean default true, p_driver uuid default 'd1f10000-0000-4000-8000-000000000001') returns text
language sql as $$
  select pg_temp.dp('d1c00000-0000-4000-8000-000000000001', 'assign_driver', jsonb_build_object('profile_id', p_profile, 'external_driver_id', p_driver, 'on', p_on))
$$;
create function pg_temp.has(p_driver uuid) returns text
language sql as $$
  select coalesce(string_agg(p.name, ', '), 'none') from public.driver_profile_assignments a join public.payment_profiles p on p.id = a.profile_id
  where a.is_active and a.external_driver_id = p_driver
$$;
select is(pg_temp.dp(:a_owner, 'assign_driver', jsonb_build_object('profile_id', (select id from prof2), 'on', true)), 'value_invalid', 'a driver has to be named');
select is(pg_temp.assign(:nobody), 'not_found', 'no driver on a profile that is not there');
select is(pg_temp.assign((select id from prof2)), 'ok', 'the driver moves to the second profile');
select is(pg_temp.has(:auto), 'Second profile', 'and is on that one only');
select is(pg_temp.assign((select id from prof2), false), 'ok', 'and can be taken off');
select is(pg_temp.has(:auto), 'none', 'then being on none');
select is(pg_temp.dp(:a_owner, 'set_profile_active', jsonb_build_object('profile_id', (select id from prof2), 'is_active', false)), 'ok', 'the profile is switched off');
select is(pg_temp.assign((select id from prof2)), 'profile_paused', 'and takes no driver any more');

-- Corrections of a line that was approved.
select is(pg_temp.dp(:a_owner, 'correct', jsonb_build_object('payout_id', '', 'direction', 'plus', 'amount', '5', 'reason', 'R', 'request_key', pg_temp.k())), 'value_invalid', 'a line is named');
select is(pg_temp.dp(:a_owner, 'correct', jsonb_build_object('payout_id', :nobody, 'direction', 'plus', 'amount', '5', 'reason', 'R', 'request_key', pg_temp.k())), 'not_found',
  'a line that is not there');
create temp table paid as
select id, payout_amount from public.driver_payouts
where tenant_id = :tenant_a and line_kind = 'payout' and status in ('approved', 'settled') and payout_amount >= 20 and external_driver_id is not null
order by created_at limit 1;
select isnt((select id from paid), null, 'a line that was approved');
create function pg_temp.fix(p_id uuid, p_direction text, p_amount text, p_key text default gen_random_uuid()::text) returns jsonb
language sql as $$ select jsonb_build_object('payout_id', p_id, 'direction', p_direction, 'amount', p_amount, 'reason', 'Counted again', 'request_key', p_key) $$;
create function pg_temp.net(p_id uuid) returns numeric
language sql as $$ select sum(payout_amount) from public.driver_payouts where p_id in (id, corrects_payout_id) $$;
create temp table net0 as select pg_temp.net((select id from paid)) as amount, pg_temp.k() as key;
select is(pg_temp.dp(:a_field1, 'correct', pg_temp.fix((select id from paid), 'plus', '5')), 'not_allowed', 'who does not settle does not correct');
select is(pg_temp.dp(:a_owner, 'correct', pg_temp.fix((select id from paid), 'less', '5')), 'value_invalid', 'more or less, nothing else');
select is(pg_temp.dp_do(:a_owner, 'correct', pg_temp.fix((select id from paid), 'minus', '10', (select key from net0))) ->> 'id',
  pg_temp.dp_do(:a_owner, 'correct', pg_temp.fix((select id from paid), 'minus', '10', (select key from net0))) ->> 'id',
  'a correction sent twice answers with the same line');
select is(pg_temp.net((select id from paid)), (select amount - 10 from net0), 'and takes 10 off once');
select is(pg_temp.dp(:a_owner, 'correct', pg_temp.fix((select id from public.driver_payouts where corrects_payout_id = (select id from paid) limit 1), 'plus', '5')),
  'correct_original', 'a correction is not itself corrected');
select is(pg_temp.dp(:a_owner, 'override', jsonb_build_object('payout_id',
    (select id from public.driver_payouts where corrects_payout_id = (select id from paid) limit 1), 'amount', '5', 'reason', 'R')), 'correct_original',
  'nor given another amount');
select is(pg_temp.dp(:a_owner, 'approve', '{"payout_ids": ["x"]}'), 'value_invalid', 'a list of what is no line');
select is(pg_temp.dp(:a_owner, 'approve', '{"payout_ids": []}'), 'payouts_required', 'approving names at least one line');
select throws_ok(format('update public.driver_payouts set job_id = null, trip_id = null, reason = %L where id = %L', 'x', (select id from paid)), '42501',
  'A payout line''s driver, job and calculation never change.', 'what a line is for never changes, not even inside the database');
select throws_ok(format('update public.driver_payouts set approved_at = now() + interval %L where id = %L', '1 hour',
    (select id from public.driver_payouts where status = 'approved' limit 1)), '42501', 'An approval cannot change.', 'nor when it was approved');

-- A tip.
create function pg_temp.tip(p_number text, p_extra jsonb default '{}') returns jsonb
language sql as $$ select jsonb_build_object('job_id', pg_temp.job(p_number), 'amount', '15', 'payment_mode_id', pg_temp.mode('upi'), 'request_key', pg_temp.k()) || p_extra $$;
create temp table tip0 as select count(*) as n, pg_temp.k() as key from public.payments where kind = 'tip';
select is(pg_temp.dp_do(:a_reception, 'record_tip', pg_temp.tip('PD-970001', jsonb_build_object('reference', 'T-9', 'request_key', (select key from tip0)))) ->> 'id',
  pg_temp.dp_do(:a_reception, 'record_tip', pg_temp.tip('PD-970001', jsonb_build_object('reference', 'T-9', 'request_key', (select key from tip0)))) ->> 'id',
  'a tip sent twice answers with the same tip');
select is((select count(*) from public.payments where kind = 'tip'), (select n + 1 from tip0), 'and is kept once');
select is((select reference from public.payments where request_key = (select key::uuid from tip0)), 'T-9', 'with its reference');
select is(pg_temp.dp(:a_reception, 'record_tip', pg_temp.tip('PD-970001', jsonb_build_object('reference', repeat('9', 81)))), 'reference_invalid',
  'a reference that is too long');
update public.jobs set cancelled_at = now(), cancelled_by = :a_owner, cancel_reason = 'customer_cancelled', completed_at = null, completed_by = null
where job_number = 'PD-970001';
select is(pg_temp.dp(:a_reception, 'record_tip', pg_temp.tip('PD-970001')), 'job_ended', 'no tip on a cancelled order');

-- Who sees nothing.
select is(pg_temp.read_as(:super_admin, 'select public.driver_pay_mine()'), null, 'a Product Admin has no driver pay');
select is(pg_temp.read_as(:super_admin, 'select public.driver_pay_payouts(null, null, null, null)'), null, 'and no payout list');

select * from finish();
rollback;
