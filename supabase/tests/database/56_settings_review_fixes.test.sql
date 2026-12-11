-- Fixes from the independent review of PR 6 (P6-B1, P6-B2, P6-S1, P6-S2, P6-N2). Each test here
-- failed before its fix.
begin;
\ir _fixtures.psql

select plan(13);

-- A branch the Branch Manager cannot see, with a vehicle and a driver only in that branch.
insert into public.branches (id, tenant_id, name, trade_name, address, pin_code, phone)
values ('d1b00000-0000-4000-8000-0000000000f1', :tenant_a, 'Far branch', 'Far branch trade', '9 Far Road, Kochi', '682009', '4840000099');
insert into public.vehicles (id, tenant_id, name, vehicle_number)
values ('d1f00000-0000-4000-8000-0000000000f1', :tenant_a, 'Far van', 'KL 99 FA 0001');
insert into public.vehicle_branches (tenant_id, vehicle_id, branch_id)
values (:tenant_a, 'd1f00000-0000-4000-8000-0000000000f1', 'd1b00000-0000-4000-8000-0000000000f1');
insert into public.external_drivers (id, tenant_id, name, phone, vehicle_number)
values ('d1f10000-0000-4000-8000-0000000000f1', :tenant_a, 'Far driver', '9000000999', 'KL 99 FB 0002');
insert into public.external_driver_branches (tenant_id, driver_id, branch_id)
values (:tenant_a, 'd1f10000-0000-4000-8000-0000000000f1', 'd1b00000-0000-4000-8000-0000000000f1');

-- P6-B2: a Branch Manager's update with no WHERE touches only rows they can see.
select pg_temp.login_as(:a_manager);
set local role authenticated;
select is(pg_temp.rows_changed($$ select 1 from public.vehicles where id = 'd1f00000-0000-4000-8000-0000000000f1' $$), 0::bigint,
  'the manager cannot see the far van');
select lives_ok($$ update public.vehicles set is_active = false $$, 'manager switches off vehicles with no WHERE');
select lives_ok($$ update public.external_drivers set phone = '+919111111111' $$, 'manager changes drivers with no WHERE');
reset role;
select is((select is_active from public.vehicles where id = 'd1f00000-0000-4000-8000-0000000000f1'), true,
  'the far van was not switched off');
select is((select phone from public.external_drivers where id = 'd1f10000-0000-4000-8000-0000000000f1'), '+919000000999',
  'the far driver''s phone was not rewritten');

-- P6-B1: an own stage cannot be called Verification, and switching Verification on always gives
-- the Verification stage, even if such a name already exists from before.
select pg_temp.login_as(:a_owner);
set local role authenticated;
select throws_ok($$ insert into public.workspace_stages (tenant_id, workspace_id, name, tag, sort_order)
  values ('d1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000002', 'verification', 'on_hold', 40) $$,
  '23514', null, 'an own stage cannot take the name Verification');
select throws_ok($$ update public.workspace_stages set name = 'Verification' where workspace_id = 'd1a00000-0000-4000-8000-000000000002' and tag = 'ready' $$,
  '23514', null, 'an own stage cannot be renamed to Verification');
reset role;
insert into public.workspace_stages (tenant_id, workspace_id, name, tag, sort_order)
values (:tenant_a, 'd1a00000-0000-4000-8000-000000000003', 'Verification', 'on_hold', 40);
update public.workspaces set is_verification_required = true where id = 'd1a00000-0000-4000-8000-000000000003';
select is((select count(*)::int from public.workspace_stages
           where workspace_id = 'd1a00000-0000-4000-8000-000000000003' and tag = 'verification' and not is_hidden), 1,
  'switching Verification on creates the stage even when a stage of that name already existed');

-- P6-S1: own stages cannot sit before Verification (places 1 to 9 are reserved).
select pg_temp.login_as(:a_owner);
set local role authenticated;
select throws_ok($$ insert into public.workspace_stages (tenant_id, workspace_id, name, tag, sort_order)
  values ('d1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000002', 'Too early', 'on_hold', 3) $$,
  '23514', null, 'an own stage cannot take a place before Verification');

-- P6-S2: a custom field cannot be required before New, Cancelled or a hidden stage.
select throws_ok($$ insert into public.workspace_custom_fields (tenant_id, workspace_id, label, required_before_stage_id)
  select 'd1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000002', 'Before cancel', s.id
  from public.workspace_stages s where s.workspace_id = 'd1a00000-0000-4000-8000-000000000002' and s.tag = 'cancelled' $$,
  '23514', null, 'a field cannot be required before Cancelled');
select throws_ok($$ insert into public.workspace_custom_fields (tenant_id, workspace_id, label, required_before_stage_id)
  select 'd1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000002', 'Before new', s.id
  from public.workspace_stages s where s.workspace_id = 'd1a00000-0000-4000-8000-000000000002' and s.tag = 'new' $$,
  '23514', null, 'a field cannot be required before New');
update public.workspace_stages set is_hidden = true where workspace_id = 'd1a00000-0000-4000-8000-000000000002' and tag = 'dispatched';
select throws_ok($$ insert into public.workspace_custom_fields (tenant_id, workspace_id, label, required_before_stage_id)
  select 'd1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000002', 'Before hidden', s.id
  from public.workspace_stages s where s.workspace_id = 'd1a00000-0000-4000-8000-000000000002' and s.tag = 'dispatched' $$,
  '23514', null, 'a field cannot be required before a hidden stage');

-- P6-N2: no industry words in the icon list.
select throws_ok($$ insert into public.quick_entry_buttons (tenant_id, workspace_id, label, icon)
  values ('d1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000002', 'Odd', 'syringe') $$,
  '23514', null, 'an industry-specific icon is no longer in the list');
reset role;

select * from finish();
rollback;
