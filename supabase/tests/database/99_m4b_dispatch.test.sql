-- M4B, card TC-P22M4-06 (DL-5926 to DL-5928): the dispatch page adds an outside driver, and the desk enters the
-- pay of an outside driver who has no pay profile.
begin;
\ir _fixtures.psql

select plan(67);

\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''

create function pg_temp.act(p_door text, p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v_hint text; v_state text; v_detail text; v jsonb;
begin
  perform pg_temp.login_as(p_user);
  execute format('select public.%I($1, $2, $3, $4)', p_door) into v
    using (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid, '198.51.100.47'::inet, p_action, p_args;
  return coalesce(v -> 'data', v);
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate, v_detail = pg_exception_detail;
  return jsonb_build_object('no', case when v_hint ~ '^[a-z_]+$' then v_hint else v_state || ' ' || sqlerrm end,
                            'driver', case when v_detail like '{"driver"%' then v_detail::jsonb #>> '{driver,name}' end);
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
create function pg_temp.entry(p_branch uuid, p_mobile text) returns uuid
language plpgsql as $$
declare v jsonb;
begin
  v := pg_temp.act('jobs_action', 'd1c00000-0000-4000-8000-000000000001', 'create_first_entry', jsonb_build_object('entry', jsonb_build_object(
    'branch_id', p_branch, 'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000002'), 'mobile', p_mobile, 'customer_name', 'Asha Example',
    'order_source', 'phone', 'needs_text', 'Two boxes', 'new_address', jsonb_build_object('address_text', '8 Sample Road', 'pin_code', '682020'))));
  if (select is_pending_lead from public.jobs where id = (v #>> '{jobs,0,id}')::uuid) then
    perform pg_temp.act('jobs_action', 'd1c00000-0000-4000-8000-000000000001', 'confirm_pending_lead', jsonb_build_object('job_id', v #>> '{jobs,0,id}'));
  end if;
  return (v #>> '{jobs,0,id}')::uuid;
end;
$$;
update public.workspace_custom_fields set is_active = false where workspace_id = :ws_ls and required_before_stage_id is not null;
create temp table o as select 'one' as what, pg_temp.entry(:a_branch_parent, '9811100201') as id
union all select 'two', pg_temp.entry(:a_branch_parent, '9811100202') union all select 'child', pg_temp.entry(:a_branch_child, '9811100203')
union all select 'done', pg_temp.entry(:a_branch_parent, '9811100204');
grant select on o to authenticated;
create function pg_temp.id_of(p text) returns uuid language sql as $$ select id from o where what = p $$;
update public.jobs set completed_at = now(), completed_by = :a_owner,
  stage_id = (select s.id from public.workspace_stages s where s.workspace_id = :ws_ls and s.tag = 'completed') where id = pg_temp.id_of('done');

-- ---------------------------------------------------------------- adding an outside driver
create function pg_temp.add(p_user uuid, p_job uuid, p_more jsonb default '{}') returns jsonb language sql as $$
  select pg_temp.act('field_action', p_user, 'add_driver', jsonb_build_object('job_id', p_job, 'name', 'Ravi Sample', 'phone', '+919811100291',
    'vehicle_number', 'kl 07  ab 1291') || p_more) $$;
create function pg_temp.drivers() returns integer language sql as $$ select count(*)::int from public.external_drivers $$;
create temp table before as select pg_temp.drivers() as n;

select is(pg_temp.add(:a_field1, pg_temp.id_of('one')) ->> 'no', 'not_found', 'field staff who are not on the order do not reach it');
select is(pg_temp.add(:a_cashier, pg_temp.id_of('one')) ->> 'no', 'not_allowed', 'someone who may not dispatch cannot add a driver');
select is(pg_temp.add(:b_owner, pg_temp.id_of('one')) ->> 'no', 'not_found', 'nor can another company');
select is(pg_temp.add(:a_reception, pg_temp.id_of('done')) ->> 'no', 'job_ended', 'nor from an order that is finished');
select is(pg_temp.add(:a_reception, pg_temp.id_of('one'), '{"name": " "}') ->> 'no', 'driver_name_invalid', 'a driver needs a name');
select is(pg_temp.add(:a_reception, pg_temp.id_of('one'), '{"phone": "12"}') ->> 'no', 'phone_invalid', 'a full mobile number');
select is(pg_temp.add(:a_reception, pg_temp.id_of('one'), '{"phone": null}') ->> 'no', 'phone_invalid', 'which cannot be left out');
select is(pg_temp.add(:a_reception, pg_temp.id_of('one'), '{"vehicle_number": "?"}') ->> 'no', 'vehicle_number_invalid', 'and a vehicle number');
select is(pg_temp.drivers(), (select n from before), 'none of these added anybody');

create temp table added as select pg_temp.add(:a_reception, pg_temp.id_of('one')) as r;
select is((select r #>> '{driver,name}' from added), 'Ravi Sample', 'the front desk adds one while sending out');
select is((select r #>> '{driver,vehicle_number}' from added), 'KL 07 AB 1291', 'the vehicle number is written the usual way');
select is((select array[d.tenant_id::text, d.phone, d.is_active::text, d.created_by::text] from public.external_drivers d where d.id = (select (r #>> '{driver,id}')::uuid from added)),
  array[:tenant_a, '+919811100291', 'true', :a_reception], 'saved for the company with who added it');
select is((select array_agg(b.branch_id::text) from public.external_driver_branches b where b.driver_id = (select (r #>> '{driver,id}')::uuid from added) and b.is_enabled),
  array[:a_branch_parent], 'for the location of the order');
select is((select count(*)::int from public.activity_log l where l.record_id = (select (r #>> '{driver,id}')::uuid from added) and l.created_by = :a_reception), 1, 'and it stands in the activity log');
select is(pg_temp.read_as(:a_reception, format('select public.field_dispatch_options(%L)', pg_temp.id_of('one'))) -> 'external_drivers' @> '[{"name": "Ravi Sample"}]', true, 'the list of the page holds the new driver');
select is(pg_temp.read_as(:a_owner, format('select public.field_dispatch_options(%L)', pg_temp.id_of('child'))) -> 'external_drivers' @> '[{"name": "Ravi Sample"}]', false, 'not that of another location');

-- The same mobile again.
select is(pg_temp.add(:a_reception, pg_temp.id_of('two'), '{"name": "Ravi Again"}'), '{"no": "driver_exists", "driver": "Ravi Sample"}'::jsonb, 'a mobile that is there already is said, with the name');
select is(pg_temp.drivers(), (select n + 1 from before), 'and nobody is added twice by mistake');
select is(pg_temp.add(:a_owner, pg_temp.id_of('child'), '{"name": "Ravi Again"}'), '{"no": "driver_exists", "driver": null}'::jsonb, 'at a location where that driver is not used only the number is said to be known');
update public.external_drivers set is_active = false where phone = '+919811100291';
select is(pg_temp.add(:a_reception, pg_temp.id_of('two'), '{"name": "Ravi Again"}'), '{"no": "driver_exists", "driver": null}'::jsonb, 'the same for a driver who is switched off');
update public.external_drivers set is_active = true where phone = '+919811100291';
-- Not even on purpose: the cash limit counts by driver, so a second record would open it again (DL-5926).
select is(pg_temp.add(:a_reception, pg_temp.id_of('two'), '{"name": "Ravi Again", "confirm": true}') ->> 'no', 'driver_exists', 'the desk cannot add the same mobile a second time');
select is(pg_temp.drivers(), (select n + 1 from before), 'so nobody is there twice');
insert into public.external_drivers (tenant_id, name, phone, vehicle_number) values (:tenant_b, 'Other Company', '+919811100292', 'KL 01 A 1');
select is(pg_temp.add(:a_reception, pg_temp.id_of('two'), '{"name": "Sunil Sample", "phone": "+919811100292"}') #>> '{driver,name}', 'Sunil Sample', 'a driver of another company is never mentioned');

-- ---------------------------------------------------------------- the pay of a driver without a pay profile
create function pg_temp.dispatch(p text, p_driver uuid) returns jsonb language sql as $$
  select pg_temp.act('field_action', 'd1c00000-0000-4000-8000-000000000003', 'dispatch', jsonb_build_object('job_id', pg_temp.id_of(p), 'move', true, 'dispatch',
    jsonb_build_object('external_driver_id', p_driver, 'transport_option_id', (select t.id from public.transport_options t where t.tenant_id = 'd1000000-0000-4000-8000-000000000000' and t.is_external and t.is_active limit 1)))) $$;
create function pg_temp.pay(p_user uuid, p text, p_more jsonb default '{}') returns jsonb language sql as $$
  select pg_temp.act('driver_pay_action', p_user, 'enter', jsonb_build_object('job_id', pg_temp.id_of(p), 'amount', '180', 'reason', 'Agreed on the phone', 'request_key', gen_random_uuid()) || p_more) $$;
create function pg_temp.card(p_user uuid, p text) returns jsonb language sql as $$ select pg_temp.read_as(p_user, format('select public.driver_pay_job(%L)', pg_temp.id_of(p))) $$;
create function pg_temp.lines(p text) returns integer language sql as $$ select count(*)::int from public.driver_payouts where job_id = pg_temp.id_of(p) $$;
create temp table d as select (r #>> '{driver,id}')::uuid as id from added;

select is(pg_temp.pay(:a_reception, 'one') ->> 'no', 'no_outside_driver', 'without an outside driver there is no such pay');
select is(pg_temp.card(:a_reception, 'one') ->> 'can_enter_pay', 'false', 'and no button');
select is(pg_temp.dispatch('one', (select id from d)) ->> 'no', null, 'the order goes out with the new driver');
select is(pg_temp.lines('one'), 0, 'who has no pay profile, so no pay was worked out');
select is(pg_temp.card(:a_reception, 'one') ->> 'can_enter_pay', 'true', 'now the desk may enter it');
savepoint areas;
create function pg_temp.off(p_areas text[]) returns void language sql as $$
  update public.staff_module_exclusions set is_active = false where staff_id = 'd1c00000-0000-4000-8000-000000000003';
  insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area)
  select 'd1000000-0000-4000-8000-000000000000', 'd1c00000-0000-4000-8000-000000000003', 'd1b00000-0000-4000-8000-000000000001', a from unnest(p_areas) a
  on conflict (staff_id, branch_id, area) do update set is_active = true $$;
select pg_temp.off(array['jobs']);
select isnt(pg_temp.pay(:a_reception, 'one') ->> 'no', null, 'the desk with Jobs switched off at that location enters no pay');
select pg_temp.off(array['jobs', 'money', 'earnings', 'field']);
select isnt(pg_temp.pay(:a_reception, 'one') ->> 'no', null, 'nor with everything off');
select pg_temp.off(array['loyalty']);
select is(pg_temp.pay(:a_reception, 'one') ->> 'no', null, 'an area that has nothing to do with it changes nothing');
rollback to savepoint areas;
savepoint managers;
update public.staff_module_exclusions set is_active = false where staff_id = :a_manager;
insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area)
select :tenant_a, :a_manager, :a_branch_parent, a from unnest(array['jobs', 'money', 'earnings', 'field']) a on conflict (staff_id, branch_id, area) do update set is_active = true;
select isnt(pg_temp.pay(:a_manager, 'one') ->> 'no', null, 'the manager neither, with the areas of orders and pay off there');
rollback to savepoint managers;
savepoint cancelled;
update public.jobs set cancelled_at = now(), cancelled_by = :a_owner, cancel_reason = 'customer_cancelled' where id = pg_temp.id_of('one');
select is(pg_temp.card(:a_reception, 'one') ->> 'can_enter_pay', 'false', 'not once the order is cancelled');
select is(pg_temp.pay(:a_reception, 'one') ->> 'no', 'pay_job_cancelled', 'and the database says the same');
rollback to savepoint cancelled;
select is(pg_temp.card('d1c00000-0000-4000-8000-000000000005', 'one') ->> 'can_enter_pay', 'false', 'someone who neither dispatches nor settles driver pay may not');
select is(pg_temp.pay('d1c00000-0000-4000-8000-000000000005', 'one') ->> 'no', 'not_allowed', 'also not past the screen');
select is(pg_temp.pay(:a_field1, 'one') ->> 'no', 'not_found', 'nor field staff');
select is(pg_temp.pay(:b_owner, 'one') ->> 'no', 'not_found', 'nor another company');
select is(pg_temp.pay(:a_reception, 'one', '{"amount": "0"}') ->> 'no', 'amount_invalid', 'the amount is above zero');
select is(pg_temp.pay(:a_reception, 'one', '{"amount": "-5"}') ->> 'no', 'amount_invalid', 'never below');
select is(pg_temp.pay(:a_reception, 'one', '{"reason": "  "}') ->> 'no', 'reason_required', 'a reason is needed');
select is(pg_temp.lines('one'), 0, 'nothing was saved so far');

select is(pg_temp.pay(:a_reception, 'one', '{"request_key": "d1ff0000-0000-4000-8000-000000000001"}') ->> 'no', null, 'the desk enters the pay');
select is((select array[calculated_amount::text, payout_amount::text, status, reason, created_by::text, profile_id::text, external_driver_id::text] from public.driver_payouts where job_id = pg_temp.id_of('one')),
  array['180.00', '180.00', 'calculated', 'Agreed on the phone', :a_reception, null, (select id::text from d)], 'which waits for approval, with the reason and who entered it');
select is(pg_temp.pay(:a_reception, 'one', '{"request_key": "d1ff0000-0000-4000-8000-000000000001"}') ->> 'no', null, 'the same press again');
select is(pg_temp.lines('one'), 1, 'saves it once');
select is(pg_temp.pay(:a_reception, 'one') ->> 'no', 'pay_exists', 'a second pay for the same driver and order is refused');
select is(pg_temp.card(:a_reception, 'one') ->> 'can_enter_pay', 'false', 'and the button is gone');
select is(pg_temp.card(:a_reception, 'one') #>> '{lines,0,is_entered}', 'true', 'the line says that it was entered');
select is(pg_temp.card(:a_reception, 'one') #>> '{lines,0,can_override}', 'true', 'until it is approved the desk can change it, with a reason');
select is(pg_temp.act('driver_pay_action', :a_reception, 'approve', jsonb_build_object('payout_ids', (select jsonb_agg(id) from public.driver_payouts where job_id = pg_temp.id_of('one')))) ->> 'no', 'not_allowed', 'the desk does not approve it');
select is(pg_temp.act('driver_pay_action', :a_owner, 'approve', jsonb_build_object('payout_ids', (select jsonb_agg(id) from public.driver_payouts where job_id = pg_temp.id_of('one')))) ->> 'no', null, 'the Super Admin does');
select is((select count(*)::int from public.activity_log l where l.record_id = (select id from public.driver_payouts where job_id = pg_temp.id_of('one'))) > 1, true, 'both steps are in the activity log');

-- A late bill does not change what was agreed, and a tip follows a pay profile only.
select is(pg_temp.dispatch('two', (select id from public.external_drivers where name = 'Sunil Sample')) ->> 'no', null, 'a second order goes out');
select is(pg_temp.pay(:a_manager, 'two', '{"amount": "95.50"}') ->> 'no', null, 'the manager enters its pay');
select is(pg_temp.act('money_action', :a_owner, 'add_invoice_row', jsonb_build_object('job_id', pg_temp.id_of('two'), 'invoice_number', 'KL/201', 'amount', '900', 'request_key', gen_random_uuid())) ->> 'no', null, 'the bill comes later');
select is((select payout_amount from public.driver_payouts where job_id = pg_temp.id_of('two')), 95.50, 'the pay stays as agreed');

-- A driver with a pay profile gets the calculated pay, as before.
insert into o select 'three', pg_temp.entry(:a_branch_parent, '9811100205');
insert into public.payment_profiles (tenant_id, name, is_tips_pass_through) values (:tenant_a, 'Dispatch test', true);
insert into public.payment_profile_rules (tenant_id, profile_id, rule_type, amount, sort_order)
select tenant_id, id, 'flat_per_delivery', 60, 1 from public.payment_profiles where name = 'Dispatch test';
insert into public.driver_profile_assignments (tenant_id, profile_id, external_driver_id, created_by)
select :tenant_a, p.id, e.id, :a_owner from public.payment_profiles p, public.external_drivers e where p.name = 'Dispatch test' and e.name = 'Sunil Sample';
select is(pg_temp.dispatch('three', (select id from public.external_drivers where name = 'Sunil Sample' and tenant_id = :tenant_a)) ->> 'no', null, 'an order goes out with a driver who has a profile');
select is((select calculated_amount from public.driver_payouts where job_id = pg_temp.id_of('three')), 60.00, 'the pay is worked out');
select is(pg_temp.card(:a_reception, 'three') ->> 'can_enter_pay', 'false', 'so there is nothing to enter');
select is(pg_temp.pay(:a_reception, 'three') ->> 'no', 'pay_exists', 'and nothing can be added beside it');

-- With one front desk for every location, pay stays with the own location.
insert into public.external_driver_branches (tenant_id, driver_id, branch_id, created_by) values (:tenant_a, (select id from d), :a_branch_child, :a_owner);
update public.tenant_settings set is_front_desk_hub_tenant_wide = true where tenant_id = :tenant_a;
select is(pg_temp.dispatch('child', (select id from d)) ->> 'no', null, 'the front desk sends out an order of another location');
select is(pg_temp.card(:a_reception, 'child') ->> 'can_enter_pay', 'false', 'its driver pay is not theirs');
select is(pg_temp.pay(:a_reception, 'child') ->> 'no', 'not_allowed', 'also not past the screen');
select is(pg_temp.pay(:a_owner, 'child') ->> 'no', null, 'the Super Admin enters it');

-- Straight to the tables: closed as before.
create function pg_temp.straight(p_user uuid, p_sql text) returns text language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql;
  perform set_config('role', 'none', true);
  return 'ok';
exception when others then
  perform set_config('role', 'none', true);
  return sqlstate;
end;
$$;
select is(pg_temp.straight(:a_reception, format('insert into public.driver_payouts (tenant_id, branch_id, line_kind, external_driver_id, job_id, calculated_amount, calculation, business_date, request_key) values (%L, %L, ''payout'', %L, %L, 5, ''{}'', current_date, gen_random_uuid())',
  :tenant_a, :a_branch_parent, (select id from d), pg_temp.id_of('two'))), '42501', 'nobody writes a pay line past the door');
select is(pg_temp.straight(:a_reception, format('insert into public.external_drivers (tenant_id, name, phone, vehicle_number) values (%L, ''X Sample'', ''+919811100299'', ''KL 1 A 1'')', :tenant_a)), '42501', 'nor a driver');

select * from finish();
rollback;
