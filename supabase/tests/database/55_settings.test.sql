-- Rules of the settings tables (P1-M2): stages, custom fields, Quick Entry buttons, transport
-- options, vehicles, external drivers, message templates. Phase 1 sections 5.2 to 5.8.
begin;
\ir _fixtures.psql

select plan(47);

\set a_ws_pharmacy '''d1a00000-0000-4000-8000-000000000001'''
\set a_ws_lab '''d1a00000-0000-4000-8000-000000000002'''
\set b_ws '''e2a00000-0000-4000-8000-000000000001'''

-- ---------------------------------------------------------------- defaults
select is((select count(*)::int from public.workspace_stages where workspace_id = :a_ws_pharmacy), 6,
  'a new workspace starts with 6 stages');
select is((select string_agg(name, ' > ' order by sort_order) from public.workspace_stages where workspace_id = :a_ws_pharmacy),
  'New > Ready > Dispatched > Out for delivery > Completed > Cancelled', 'product delivery default stages');
select is((select name from public.workspace_stages where workspace_id = :a_ws_lab and tag = 'in_progress'), 'Started',
  'service workspaces call the in-progress stage Started');
select is((select count(*)::int from public.transport_options where tenant_id = :tenant_a), 5, 'default transport options exist');
select is((select count(*)::int from public.message_templates where workspace_id = :a_ws_pharmacy and when_used <> 'custom'), 5,
  'default message templates exist for each event');

-- ---------------------------------------------------------------- stages (Owner)
select pg_temp.login_as(:a_owner);
set local role authenticated;
select lives_ok($$ insert into public.workspace_stages (tenant_id, workspace_id, name, tag, colour, sort_order)
  values ('d1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000001', 'At the pharmacy counter', 'on_hold', 'pink', 15) $$,
  'Owner adds an in-between stage');
select lives_ok($$ select public.reorder_workspace_stages('d1a00000-0000-4000-8000-000000000001',
  (select array_agg(id order by sort_order desc) from public.workspace_stages
   where workspace_id = 'd1a00000-0000-4000-8000-000000000001' and tag not in ('new', 'verification', 'completed', 'cancelled'))) $$,
  'Owner re-orders the in-between stages');
select is((select name from public.workspace_stages where workspace_id = :a_ws_pharmacy and tag not in ('new','completed','cancelled') order by sort_order limit 1),
  'Out for delivery', 'the new order is stored');
select throws_ok($$ select public.reorder_workspace_stages('d1a00000-0000-4000-8000-000000000001', array[gen_random_uuid()]) $$,
  '22023', null, 'a re-order that leaves stages out is refused');
select throws_ok($$ insert into public.workspace_stages (tenant_id, workspace_id, name, tag, sort_order)
  values ('d1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000001', 'Second New', 'new', 0) $$,
  '42501', null, 'Owner cannot add a second New stage');
select throws_ok($$ insert into public.workspace_stages (tenant_id, workspace_id, name, tag, sort_order)
  values ('d1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000001', 'Done twice', 'completed', 999999) $$,
  '42501', null, 'Owner cannot add a second Completed stage');
select throws_ok($$ update public.workspace_stages set is_hidden = true where workspace_id = 'd1a00000-0000-4000-8000-000000000001' and tag = 'completed' $$,
  '42501', null, 'the Completed stage cannot be hidden');
select throws_ok($$ update public.workspace_stages set tag = 'ready' where workspace_id = 'd1a00000-0000-4000-8000-000000000001' and tag = 'cancelled' $$,
  '42501', null, 'a stage tag cannot be changed');
select lives_ok($$ update public.workspace_stages set name = 'Finished', colour = 'teal' where workspace_id = 'd1a00000-0000-4000-8000-000000000001' and tag = 'completed' $$,
  'the Completed stage can be renamed and recoloured');
select lives_ok($$ update public.workspace_stages set is_hidden = true where workspace_id = 'd1a00000-0000-4000-8000-000000000001' and tag = 'ready' $$,
  'an in-between stage can be hidden');
select throws_ok($$ delete from public.workspace_stages where tag = 'ready' $$, '42501', null, 'stages cannot be deleted');
select is(pg_temp.rows_changed($$ update public.workspace_stages set name = 'Hacked' where tenant_id = 'e2000000-0000-4000-8000-000000000000' $$), 0::bigint,
  'Owner cannot touch another tenant''s stages');
reset role;

-- Verification stage follows the workspace switch.
update public.workspaces set is_verification_required = true where id = :a_ws_lab;
select is((select is_hidden from public.workspace_stages where workspace_id = :a_ws_lab and tag = 'verification'), false,
  'switching Verification on adds a visible Verification stage');
update public.workspaces set is_verification_required = false where id = :a_ws_lab;
select is((select is_hidden from public.workspace_stages where workspace_id = :a_ws_lab and tag = 'verification'), true,
  'switching Verification off hides it');

-- Receptionist: read yes, write no.
select pg_temp.login_as(:a_reception);
set local role authenticated;
select cmp_ok((select count(*) from public.workspace_stages), '>', 0::bigint, 'receptionist reads the stages');
select cmp_ok((select count(*) from public.quick_entry_buttons), '>', 0::bigint, 'receptionist reads Quick Entry buttons');
select throws_ok($$ insert into public.workspace_stages (tenant_id, workspace_id, name, tag, sort_order)
  values ('d1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000001', 'Sneaky', 'on_hold', 50) $$,
  '42501', null, 'receptionist cannot add a stage');
select throws_ok($$ insert into public.transport_options (tenant_id, name) values ('d1000000-0000-4000-8000-000000000000', 'Rocket') $$,
  '42501', null, 'receptionist cannot add a transport option');
reset role;

select pg_temp.login_as(:a_cashier);
set local role authenticated;
select is((select count(*) from public.external_drivers), 0::bigint, 'a cashier cannot read external driver phone numbers');
select is((select count(*) from public.vehicles), 0::bigint, 'a cashier cannot read vehicles');
reset role;

-- ---------------------------------------------------------------- custom fields
select pg_temp.login_as(:a_owner);
set local role authenticated;
select throws_ok($$ insert into public.workspace_custom_fields (tenant_id, workspace_id, label, field_type)
  values ('d1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000001', 'Pick one', 'dropdown') $$,
  '23514', null, 'a dropdown needs options');
select throws_ok($$ insert into public.workspace_custom_fields (tenant_id, workspace_id, label, field_type, options)
  values ('d1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000001', 'Plain', 'text', array['x']) $$,
  '23514', null, 'only a dropdown has options');
select throws_ok($$ insert into public.workspace_custom_fields (tenant_id, workspace_id, label, field_type, required_before_stage_id)
  select 'd1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000001', 'Wrong stage', 'text', s.id
  from public.workspace_stages s where s.workspace_id = 'd1a00000-0000-4000-8000-000000000002' and s.tag = 'ready' $$,
  '23503', null, 'a field cannot be required before a stage of another workspace');
select throws_ok($$ update public.workspace_custom_fields set field_type = 'number' where label = 'Prescription received' $$,
  '42501', null, 'a field type cannot change after creation');
-- 2 fields exist; add 13 to reach 15, the 16th is refused.
insert into public.workspace_custom_fields (tenant_id, workspace_id, label)
select 'd1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000001', 'Extra ' || g from generate_series(1, 13) g;
select throws_ok($$ insert into public.workspace_custom_fields (tenant_id, workspace_id, label)
  values ('d1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000001', 'Sixteenth') $$,
  '23514', null, 'a 16th custom field is refused');
select lives_ok($$ update public.workspace_custom_fields set is_active = false where label = 'Extra 1' $$, 'a field can be switched off');
select lives_ok($$ insert into public.workspace_custom_fields (tenant_id, workspace_id, label)
  values ('d1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000001', 'Sixteenth') $$,
  'switching one off frees a place');

-- ---------------------------------------------------------------- Quick Entry buttons
select lives_ok($$ insert into public.quick_entry_buttons (tenant_id, workspace_id, label)
  values ('d1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000001', 'Second') $$, 'second button');
select lives_ok($$ insert into public.quick_entry_buttons (tenant_id, workspace_id, label)
  values ('d1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000001', 'Third') $$, 'third button');
select throws_ok($$ insert into public.quick_entry_buttons (tenant_id, workspace_id, label)
  values ('d1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000001', 'Fourth') $$,
  '23514', null, 'a 4th Quick Entry button is refused');
select throws_ok($$ insert into public.quick_entry_buttons (tenant_id, workspace_id, label, icon)
  values ('d1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000002', 'Odd icon', 'not-an-icon') $$,
  '23514', null, 'an unknown icon is refused');
select throws_ok($$ insert into public.quick_entry_buttons (tenant_id, workspace_id, label)
  values ('d1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000002', 'This label is far too long') $$,
  '23514', null, 'a label over 20 characters is refused');
select is((select count(*)::int from public.quick_entry_button_branches b join public.quick_entry_buttons q on q.id = b.button_id
           where q.label = 'Second'), 1, 'a new button is shown in every branch that offers its workspace');
select throws_ok($$ update public.quick_entry_button_branches set branch_id = 'd1b00000-0000-4000-8000-000000000002' $$,
  '42501', null, 'a button branch link cannot be re-pointed');
reset role;

-- ---------------------------------------------------------------- vehicles and drivers
select pg_temp.login_as(:a_manager);
set local role authenticated;
select lives_ok($$ insert into public.vehicles (tenant_id, name, vehicle_number)
  values ('d1000000-0000-4000-8000-000000000000', 'Bike van', 'kl 09 xy 9999') $$, 'Branch manager adds a vehicle');
select is((select vehicle_number from public.vehicles where name = 'Bike van'), 'KL 09 XY 9999', 'vehicle numbers are stored in capitals');
select throws_ok($$ insert into public.vehicles (tenant_id, name, vehicle_number)
  values ('d1000000-0000-4000-8000-000000000000', 'Clone', 'KL07-AB1234') $$, '23505', null,
  'the same vehicle number written another way is refused');
select lives_ok($$ insert into public.external_drivers (tenant_id, name, phone, vehicle_number, vehicle_type)
  values ('d1000000-0000-4000-8000-000000000000', 'Ravi', '9876543210', 'KL 01 AA 1111', 'Auto-rickshaw') $$, 'Branch manager adds an external driver');
select throws_ok($$ insert into public.transport_options (tenant_id, name) values ('d1000000-0000-4000-8000-000000000000', 'Rocket') $$,
  '42501', null, 'Branch manager cannot change transport options (Owner only)');
reset role;

-- ---------------------------------------------------------------- message templates
select pg_temp.login_as(:a_owner);
set local role authenticated;
select throws_ok($$ insert into public.message_templates (tenant_id, workspace_id, name, message_text)
  values ('d1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000001', 'Bad', 'Hi {customer nam}') $$,
  '23514', null, 'an unknown placeholder is refused');
select lives_ok($$ insert into public.message_templates (tenant_id, workspace_id, name, message_text)
  values ('d1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000001', 'Thanks', 'Hi {customer name}, thanks on {date}.') $$,
  'a custom template with valid placeholders is saved');
select throws_ok($$ insert into public.message_templates (tenant_id, workspace_id, name, when_used, message_text)
  values ('d1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000001', 'Another received', 'job_received', 'Hi') $$,
  '23505', null, 'a second active template for the same event is refused');
reset role;

select * from finish();
rollback;
