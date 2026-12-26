-- M4B, card TC-P22M4-02 (DL-5910..5912): a trip goes out as one, or not at all, and has its own page.
begin;
\ir _fixtures.psql

select plan(61);

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set ws_iv '''d1a00000-0000-4000-8000-000000000003'''

create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;

-- As the server would: 'ok', or the rule that refused with the order it names.
create function pg_temp.act(p_door text, p_session uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_detail text;
begin
  execute format('select public.%I($1, $2, $3, $4)', p_door) using p_session, '198.51.100.41'::inet, p_action, p_args;
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate, v_detail = pg_exception_detail;
  return concat_ws(' ', case when v_hint ~ '^[a-z_,]+$' then v_hint else v_state end,
                   case when v_detail like '{"trip_order"%' then v_detail::jsonb #>> '{trip_order,job_number}' end);
end;
$$;

create temp table s as
select pg_temp.session_of(:a_reception) as reception, pg_temp.session_of(:a_manager) as manager, pg_temp.session_of(:a_owner) as owner;
grant select on s to authenticated, service_role;

-- A trip of three orders, one in each workspace, none of them a lead any more.
create temp table o (trip text, ws text, id uuid, num text);
grant select on o to authenticated;
-- The product order gets its "No invoice" mark, as it may not leave without a bill or one (DL-5701).
create function pg_temp.new_trip(p_name text, p_mobile text, p_bill boolean default true) returns void
language plpgsql as $$
declare v jsonb; v_id uuid;
begin
  v := public.jobs_action((select reception from s), '198.51.100.41', 'create_first_entry', jsonb_build_object('entry', jsonb_build_object(
    'branch_id', 'd1b00000-0000-4000-8000-000000000001', 'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000001',
      'd1a00000-0000-4000-8000-000000000002', 'd1a00000-0000-4000-8000-000000000003'),
    'mobile', p_mobile, 'customer_name', 'Asha Example', 'order_source', 'phone', 'needs_text', 'Two boxes', 'is_at_customer_home', true,
    'new_address', jsonb_build_object('address_text', '8 Sample Road', 'pin_code', '682020')))) -> 'data';
  insert into o select p_name, case j.workspace_id when 'd1a00000-0000-4000-8000-000000000001' then 'pd'
                                                   when 'd1a00000-0000-4000-8000-000000000002' then 'ls' else 'iv' end, j.id, j.job_number
  from public.jobs j where j.trip_id = (v ->> 'trip_id')::uuid;
  for v_id in select o.id from o join public.jobs j on j.id = o.id where o.trip = p_name and j.is_pending_lead loop
    perform public.jobs_action((select reception from s), '198.51.100.41', 'confirm_pending_lead', jsonb_build_object('job_id', v_id));
  end loop;
  if p_bill then
    perform public.money_action((select owner from s), '198.51.100.41', 'mark_no_invoice', jsonb_build_object(
      'job_id', (select o.id from o where o.trip = p_name and o.ws = 'pd'), 'reason', 'Sample only', 'request_key', gen_random_uuid()));
  end if;
end;
$$;
create function pg_temp.id_of(p_trip text, p_ws text) returns uuid language sql as $$ select id from o where trip = p_trip and ws = p_ws $$;
-- Which orders of the trip are out.
create function pg_temp.out_of(p_trip text) returns text language sql as $$
  select coalesce(string_agg(o.ws, ',' order by o.ws), '') from o join public.jobs j on j.id = o.id
  join public.workspace_stages st on st.id = j.stage_id where o.trip = p_trip and st.tag = 'dispatched' and j.dispatched_at is not null
$$;
create function pg_temp.crew(p_staff uuid) returns jsonb language sql as $$
  select jsonb_build_object('assigned_staff_id', p_staff, 'transport_option_id',
    (select t.id from public.transport_options t where t.tenant_id = 'd1000000-0000-4000-8000-000000000000'
       and t.is_active and not t.is_external and not t.needs_driver order by t.sort_order limit 1))
$$;
create function pg_temp.dispatch(p_trip text, p_ws text, p_move boolean default true, p_dispatch jsonb default null, p_reason text default null) returns text
language sql as $$
  select pg_temp.act('field_action', (select manager from s), 'dispatch', jsonb_build_object('job_id', pg_temp.id_of(p_trip, p_ws),
    'move', p_move, 'clash_reason', p_reason, 'dispatch', coalesce(p_dispatch, pg_temp.crew('d1c00000-0000-4000-8000-000000000006'))))
$$;
create function pg_temp.sheet(p_user uuid, p_trip text) returns jsonb
language plpgsql as $$
declare v_out jsonb; v_trip uuid := (select j.trip_id from public.jobs j join o on o.id = j.id where o.trip = p_trip limit 1);
begin
  perform pg_temp.login_as(p_user);
  set local role authenticated;
  v_out := public.trip_sheet(v_trip);
  reset role;
  return v_out;
end;
$$;
create function pg_temp.fill_details(p_ws text) returns void language sql as $$
  update public.workspace_custom_fields set is_active = false
  where workspace_id = case p_ws when 'pd' then 'd1a00000-0000-4000-8000-000000000001'::uuid when 'ls' then 'd1a00000-0000-4000-8000-000000000002' else 'd1a00000-0000-4000-8000-000000000003' end
    and required_before_stage_id is not null
$$;

-- ---------------------------------------------------------------- who can call what
select ok(not has_function_privilege('anon', 'public.trip_sheet(uuid)', 'execute'), 'nobody without a sign-in reads a trip');
select ok(not has_function_privilege('authenticated', 'app.trip_send_rest(public.jobs)', 'execute'), 'nor sends one out past the checks');

-- ---------------------------------------------------------------- all or nothing
select pg_temp.fill_details('pd'), pg_temp.fill_details('ls'), pg_temp.fill_details('iv');
select pg_temp.new_trip('one', '9811100091');
select is((select count(*)::int from o where trip = 'one'), 3, 'a trip of three orders');
select is(pg_temp.dispatch('one', 'pd', false), 'ok', 'choosing the crew without sending out');
select is(pg_temp.out_of('one'), '', 'sends nothing out');
select is((select count(*)::int from public.job_assignments a join o on o.id = a.job_id where o.trip = 'one' and a.removed_at is null), 3,
  'and puts the same person on all three');
select is(pg_temp.dispatch('one', 'pd'), 'ok', 'sending out one order');
select is(pg_temp.out_of('one'), 'iv,ls,pd', 'sends out every order of the trip');
select is((select count(distinct dispatched_by)::int from public.jobs j join o on o.id = j.id where o.trip = 'one'), 1, 'by the same person');
select is((select count(*)::int from public.job_stage_history h join o on o.id = h.job_id join public.workspace_stages st on st.id = h.to_stage_id
           where o.trip = 'one' and st.tag = 'dispatched'), 3, 'and each order has it in its history once');

-- One tap on the order page, when the crew is chosen.
select pg_temp.new_trip('two', '9811100092');
select is(pg_temp.dispatch('two', 'pd', false), 'ok', 'a second trip with its crew');
select is(pg_temp.act('jobs_action', (select manager from s), 'move_job_stage', jsonb_build_object('job_id', pg_temp.id_of('two', 'ls'),
  'stage_id', (select id from public.workspace_stages where workspace_id = :ws_ls and tag = 'dispatched' and not is_hidden))), 'ok', 'one tap on Dispatch');
select is(pg_temp.out_of('two'), 'iv,ls,pd', 'sends out the whole trip too');
select is(pg_temp.act('jobs_action', (select manager from s), 'move_job_stage', jsonb_build_object('job_id', pg_temp.id_of('two', 'ls'),
  'stage_id', (select id from public.workspace_stages where workspace_id = :ws_ls and tag = 'ready'))), 'ok', 'one order can still go back');
select is(pg_temp.out_of('two'), 'iv,pd', 'on its own');

-- An order that may not go is named and nothing moves.
select pg_temp.new_trip('three', '9811100093');
insert into public.workspace_custom_fields (tenant_id, workspace_id, label, field_type, required_before_stage_id, sort_order)
select :tenant_a, :ws_iv, 'Consent taken', 'toggle', id, 90 from public.workspace_stages where workspace_id = :ws_iv and tag = 'dispatched' and not is_hidden;
select is(pg_temp.sheet(:a_manager, 'three') #>> '{orders,0,state}', 'details', 'the page says which order misses details')
where (pg_temp.sheet(:a_manager, 'three') #>> '{orders,0,workspace_name}') = 'Injection visit'
union all
select is((select x ->> 'state' from jsonb_array_elements(pg_temp.sheet(:a_manager, 'three') -> 'orders') x where x ->> 'id' = pg_temp.id_of('three', 'iv')::text),
  'details', 'the page says which order misses details')
where (pg_temp.sheet(:a_manager, 'three') #>> '{orders,0,workspace_name}') <> 'Injection visit';
select is(pg_temp.dispatch('three', 'pd'), 'fields_missing ' || (select num from o where trip = 'three' and ws = 'iv'), 'the refusal names the order');
select is(pg_temp.out_of('three'), '', 'and no order went out');
select is((select count(*)::int from public.job_assignments a join o on o.id = a.job_id where o.trip = 'three' and a.removed_at is null), 0, 'nor got a crew');
select is(pg_temp.dispatch('three', 'iv'), 'fields_missing', 'the opened order itself is refused as before, without a number');
update public.workspace_custom_fields set is_active = false where label = 'Consent taken';

-- Orders that are not up for sending out stay where they are.
update public.jobs set cancel_requested_at = now(), cancel_requested_by = :a_reception, cancel_reason = 'customer_cancelled' where id = pg_temp.id_of('three', 'iv');
select is(pg_temp.dispatch('three', 'pd'), 'ok', 'an order waiting for a cancellation answer does not hold up the others');
select is(pg_temp.out_of('three'), 'ls,pd', 'and stays behind');
update public.jobs set cancel_requested_at = null, cancel_requested_by = null, cancel_reason = null where id = pg_temp.id_of('three', 'iv');
select is(pg_temp.dispatch('three', 'pd'), 'ok', 'once it is up again, sending out from an order that is out already');
select is(pg_temp.out_of('three'), 'iv,ls,pd', 'takes the one that was left');

-- A verification that must come first.
select pg_temp.new_trip('four', '9811100094');
insert into public.workspace_stages (tenant_id, workspace_id, name, tag, sort_order, colour)
select :tenant_a, :ws_ls, 'Check first', 'verification', 5, 'amber'
where not exists (select 1 from public.workspace_stages where workspace_id = :ws_ls and tag = 'verification');
select is(pg_temp.dispatch('four', 'pd'), 'verification_required ' || (select num from o where trip = 'four' and ws = 'ls'), 'an order that must be checked first is named');
select is(pg_temp.out_of('four'), '', 'and holds the trip');
delete from public.workspace_stages where workspace_id = :ws_ls and name = 'Check first';

-- A person without the right cannot send a trip out.
select is(pg_temp.act('field_action', pg_temp.session_of(:a_field1), 'dispatch', jsonb_build_object('job_id', pg_temp.id_of('one', 'pd'), 'move', true,
  'dispatch', pg_temp.crew(:a_field1))), 'not_allowed', 'field staff cannot dispatch a trip they are on');

-- A busy vehicle needs its reason once, and it is noted once for each order.
insert into public.vehicles (id, tenant_id, name, vehicle_number) values ('d1990000-0000-4000-8000-000000000009', :tenant_a, 'Test van', 'KL01AA0009');
update public.roles set is_driver = true where id = (select role_id from public.staff_profiles where id = :a_field2);
create temp table van as select pg_temp.crew(:a_field1) || jsonb_build_object('vehicle_id', 'd1990000-0000-4000-8000-000000000009', 'driver_staff_id', :a_field2,
  'transport_option_id', (select id from public.transport_options where tenant_id = :tenant_a and needs_driver and is_active limit 1)) as d;
select is(pg_temp.dispatch('four', 'pd', true, (select d from van)), 'ok', 'the van goes out with one trip');
select pg_temp.new_trip('five', '9811100095');
select is(pg_temp.dispatch('five', 'pd', true, (select d from van)), 'vehicle_clash', 'a second trip in the same van needs a reason');
select is(pg_temp.dispatch('five', 'pd', true, (select d from van), 'Same street'), 'ok', 'with one it goes');
select is(pg_temp.out_of('five'), 'iv,ls,pd', 'all three orders');
select is((select count(*)::int from public.activity_log l join o on o.id = l.record_id where o.trip = 'five' and l.action = 'field.dispatch.vehicle_clash_overridden'),
  3, 'and the reason is noted once for each');

-- ---------------------------------------------------------------- the trip's page
insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount, business_date, request_key, created_by)
select j.tenant_id, j.branch_id, j.id, j.trip_id, 'invoice', 'T-' || o.ws, case o.ws when 'pd' then 100 when 'ls' then 250.50 else 10 end, current_date, gen_random_uuid(), :a_owner
from o join public.jobs j on j.id = o.id where o.trip = 'one';
select is(jsonb_array_length(pg_temp.sheet(:a_manager, 'one') -> 'orders'), 3, 'the page lists the orders');
select is((pg_temp.sheet(:a_manager, 'one') #>> '{bill,grand_total}')::numeric, 360.50, 'with one total');
select is(pg_temp.sheet(:a_manager, 'one') ->> 'can_dispatch', 'true', 'the manager may send it out');
select is(pg_temp.sheet(:a_field1, 'one') ->> 'can_dispatch', 'false', 'the person on it sees it but may not');
select is(pg_temp.sheet(:a_manager, 'one') #>> '{orders,0,people,0}', (select full_name from public.staff_profiles where id = :a_field1), 'the crew is named');
select is(pg_temp.sheet(:a_field2, 'one'), null, 'someone on none of its orders gets nothing');
select is(pg_temp.sheet(:b_owner, 'one'), null, 'another company gets nothing');
insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area, created_by) values (:tenant_a, :a_manager, :a_branch_parent, 'money', :a_owner);
select is(pg_temp.sheet(:a_manager, 'one') -> 'bill', 'null'::jsonb, 'no total for someone whose money rights end at this location');

-- ---------------------------------------------------------------- approved, and only a verifier moves it on
select pg_temp.new_trip('six', '9811100096');
insert into public.workspace_stages (tenant_id, workspace_id, name, tag, sort_order, colour)
select :tenant_a, :ws_ls, 'Check first', 'verification', 5, 'amber';
update public.jobs set stage_id = (select id from public.workspace_stages where workspace_id = :ws_ls and name = 'Check first'), verification_decision = 'approved',
  verified_by = :a_owner, verified_at = now() where id = pg_temp.id_of('six', 'ls');
create function pg_temp.state_for(p_user uuid, p_trip text, p_ws text) returns text language sql as $$
  select x ->> 'state' from jsonb_array_elements(pg_temp.sheet(p_user, p_trip) -> 'orders') x where x ->> 'id' = pg_temp.id_of(p_trip, p_ws)::text $$;
select is(pg_temp.state_for(:a_owner, 'six', 'ls'), 'ready', 'an approved order is ready for someone who may move it past the check');
select is(pg_temp.state_for(:a_reception, 'six', 'ls'), 'verified', 'and waits for a verifier when the front desk looks');
select is(pg_temp.act('field_action', pg_temp.session_of(:a_reception), 'dispatch', jsonb_build_object('job_id', pg_temp.id_of('six', 'pd'), 'move', true, 'dispatch', pg_temp.crew(:a_field1))),
  'verified_waits ' || (select num from o where trip = 'six' and ws = 'ls'), 'which the refusal says, with the order');
select is(pg_temp.out_of('six'), '', 'and nothing went out');
select is(pg_temp.act('field_action', pg_temp.session_of(:a_owner), 'dispatch', jsonb_build_object('job_id', pg_temp.id_of('six', 'pd'), 'move', true, 'dispatch', pg_temp.crew(:a_field1))),
  'ok', 'someone who may, sends the whole trip');
select is(pg_temp.out_of('six'), 'iv,ls,pd', 'at once');

-- ---------------------------------------------------------------- nothing about an order or a customer the person may not see
select pg_temp.new_trip('seven', '9811100097');
update public.workspace_custom_fields set is_active = true where label = 'Consent taken';
insert into public.role_permissions (tenant_id, role_id, permission_key, scope, is_granted)
select sp.tenant_id, sp.role_id, k.key, k.scope, true from public.staff_profiles sp cross join (values ('jobs.dispatch', 'full'), ('jobs.move_stage', 'own')) as k (key, scope)
where sp.id = :a_field2 on conflict (role_id, permission_key) do update set scope = excluded.scope, is_granted = true;
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by) values (:tenant_a, pg_temp.id_of('seven', 'pd'), :a_field2, 'assigned', :a_owner);
update public.jobs set transport_option_id = (pg_temp.crew(:a_field2) ->> 'transport_option_id')::uuid where id = pg_temp.id_of('seven', 'pd');
select is(jsonb_array_length(pg_temp.sheet(:a_field2, 'seven') -> 'orders'), 1, 'a person on one order of a trip sees that one');
select is(pg_temp.act('jobs_action', pg_temp.session_of(:a_field2), 'move_job_stage', jsonb_build_object('job_id', pg_temp.id_of('seven', 'pd'),
  'stage_id', (select id from public.workspace_stages where workspace_id = :ws_pd and tag = 'dispatched' and not is_hidden))), 'trip_other_order', 'another order holds up the trip, and its number is not told');
update public.workspace_custom_fields set is_active = false where label = 'Consent taken';

select is(pg_temp.sheet(:a_cashier, 'seven') #>> '{customer,name}' is not null, true, 'who may see customers reads whose trip it is');
delete from public.role_permissions where permission_key = 'customers.view' and role_id = (select role_id from public.staff_profiles where id = :a_cashier);
select is(jsonb_array_length(pg_temp.sheet(:a_cashier, 'seven') -> 'orders'), 3, 'without that right the orders are still there');
select is(pg_temp.sheet(:a_cashier, 'seven') -> 'customer', 'null'::jsonb, 'but not the customer');
select is(pg_temp.sheet(:a_cashier, 'seven') -> 'address', 'null'::jsonb, 'nor the address');

-- ---------------------------------------------------------------- a product order without its bill (DL-5701)
update public.workspace_stages set is_hidden = true where workspace_id = :ws_ls and tag = 'verification';
select pg_temp.new_trip('eight', '9811100098', false);
select is(pg_temp.state_for(:a_owner, 'eight', 'pd'), 'bill', 'the trip page says that the bill must be entered');
select is(pg_temp.state_for(:a_owner, 'eight', 'ls'), 'ready', 'only for the product order');
select is(pg_temp.dispatch('eight', 'ls', true, null, null), 'bill_missing ' || (select num from o where trip = 'eight' and ws = 'pd'), 'the order without a bill is named');
select is(pg_temp.out_of('eight'), '', 'and nothing moves');
select is(pg_temp.dispatch('eight', 'pd'), 'bill_missing', 'the opened order itself is refused without a number');
select is(pg_temp.act('money_action', (select owner from s), 'mark_no_invoice', jsonb_build_object('job_id', pg_temp.id_of('eight', 'pd'), 'reason', 'Sample only',
  'request_key', gen_random_uuid())), 'ok', 'with the mark "No invoice"');
select is(pg_temp.state_for(:a_owner, 'eight', 'pd'), 'ready', 'it is ready');
select is(pg_temp.dispatch('eight', 'ls'), 'ok', 'and the trip goes');
select is(pg_temp.out_of('eight'), 'iv,ls,pd', 'as one');

select * from finish();
rollback;
