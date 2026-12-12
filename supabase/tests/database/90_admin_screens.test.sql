-- Admin screens (staff, roles, branches, company settings) through the server-only door
-- public.admin_action. Phase 1 sections 3.2, 4.1 to 4.8, 13. Decisions DL-180 to DL-187.
-- Covers: who may manage whom, nobody gives more than they may (no escalation), the last Owner,
-- two-company separation through the door, the activity log (verified address, append-only).
begin;
\ir _fixtures.psql

select plan(95);

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set a_driver_role '''d1e00000-0000-4000-8000-000000000001'''

-- Calls admin_action as the server would: 'ok', or the rule key (HINT), else the error code.
create function pg_temp.door(p_session uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform public.admin_action(p_session, '198.51.100.40'::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
end;
$$;

-- Same for the existing account actions door.
create function pg_temp.acct(p_session uuid, p_action text, p_staff uuid, p_reason text default null) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform public.access_action(p_session, '198.51.100.41'::inet, p_action, p_staff, p_reason);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
end;
$$;

create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;

create function pg_temp.role_id(p_tenant uuid, p_key text) returns uuid
language sql as $$ select id from public.roles where tenant_id = p_tenant and is_built_in and base_key = p_key $$;

create function pg_temp.staff_args(p_username text, p_role uuid, p_branches uuid[], p_extra jsonb default '{}')
returns jsonb language sql as $$
  select jsonb_build_object('full_name', 'Test ' || p_username, 'username', p_username, 'mobile', '9811122233',
                            'email', p_username || '@test.invalid',
                            'role_id', p_role, 'branch_ids', to_jsonb(p_branches)) || p_extra
$$;

create temp table s as
select pg_temp.session_of(:a_owner) as owner, pg_temp.session_of(:a_manager) as manager,
       pg_temp.session_of(:a_reception) as reception, pg_temp.session_of(:b_owner) as b_owner,
       pg_temp.session_of(:super_admin) as super_admin;
select set_config('request.jwt.claims', '', true);
grant select on s to authenticated;

-- A third branch nobody but the Owner sees, and a custom role with a power a manager lacks.
insert into public.branches (id, tenant_id, name, trade_name, type_label, address, pin_code, phone) values
  ('d1b00000-0000-4000-8000-0000000000a3', :tenant_a, 'South Clinic', 'Demo Healthcare', 'Clinic',
   '3 South Road, Kochi', '682003', '4840000003');
insert into public.roles (id, tenant_id, name, copied_from_role_id)
values ('d1e00000-0000-4000-8000-0000000000a1', :tenant_a, 'Records clerk', pg_temp.role_id(:tenant_a, 'receptionist'));
insert into public.role_permissions (tenant_id, role_id, permission_key, scope) values
  (:tenant_a, 'd1e00000-0000-4000-8000-0000000000a1', 'customers.view', 'full'),
  (:tenant_a, 'd1e00000-0000-4000-8000-0000000000a1', 'customers.anonymise', 'full');

-- ---------------------------------------------------------------- the door itself (2)
select ok(not has_function_privilege('authenticated', 'public.admin_action(uuid, inet, text, jsonb)', 'execute'),
  'signed-in users cannot call the admin door themselves');
select ok(has_function_privilege('service_role', 'public.admin_action(uuid, inet, text, jsonb)', 'execute'),
  'the server can');

-- ---------------------------------------------------------------- staff: adding (12)
select is(pg_temp.door((select owner from s), 'save_staff',
  pg_temp.staff_args('new.person', pg_temp.role_id(:tenant_a, 'receptionist'), array[:a_branch_parent::uuid])),
  'ok', 'the Owner adds a staff member without SQL');
select is((select status from public.staff_profiles where username = 'new.person'), 'active',
  'the new person starts Active, without a sign-in');
select is((select count(*)::int from public.staff_branches sb join public.staff_profiles p on p.id = sb.staff_id
           where p.username = 'new.person' and sb.is_active), 1, 'with the branch chosen');
select is((select host(l.ip_address) from public.activity_log l join public.staff_profiles p on p.id = l.record_id
           where p.username = 'new.person' and l.action = 'access.staff.created'),
  '198.51.100.40', 'the activity log records the verified visitor address');
select is((select l.created_by from public.activity_log l join public.staff_profiles p on p.id = l.record_id
           where p.username = 'new.person' and l.action = 'access.staff.created'),
  :a_owner::uuid, 'and who added them');
select is(pg_temp.door((select owner from s), 'save_staff',
  pg_temp.staff_args('sept.owner', pg_temp.role_id(:tenant_a, 'receptionist'), array[:a_branch_parent::uuid])),
  'username_taken', 'a username used in another company is refused (unique across HomeDesk)');
select is(pg_temp.door((select owner from s), 'save_staff',
  pg_temp.staff_args('Bad Name!', pg_temp.role_id(:tenant_a, 'receptionist'), array[:a_branch_parent::uuid])),
  'username_invalid', 'a username with capitals, spaces or symbols is refused');
select is(pg_temp.door((select owner from s), 'save_staff',
  pg_temp.staff_args('no.branch', pg_temp.role_id(:tenant_a, 'receptionist'), array[]::uuid[])),
  'branches_required', 'at least one branch is needed');
select is(pg_temp.door((select owner from s), 'save_staff',
  pg_temp.staff_args('short.mobile', pg_temp.role_id(:tenant_a, 'receptionist'), array[:a_branch_parent::uuid],
                     '{"mobile": "98111"}')),
  'mobile_invalid', 'an Indian mobile needs 10 digits');
select is(pg_temp.door((select owner from s), 'save_staff',
  pg_temp.staff_args('their.branch', pg_temp.role_id(:tenant_a, 'receptionist'), array[:b_branch::uuid])),
  'branch_invalid', 'another company''s branch cannot be given');
select is(pg_temp.door((select reception from s), 'save_staff',
  pg_temp.staff_args('by.reception', pg_temp.role_id(:tenant_a, 'field_staff'), array[:a_branch_parent::uuid])),
  'not_allowed', 'a receptionist (no Manage staff) cannot add staff');
select is(pg_temp.door((select b_owner from s), 'save_staff',
  pg_temp.staff_args('b.adds.a', pg_temp.role_id(:tenant_a, 'field_staff'), array[:b_branch::uuid])),
  'role_invalid', 'another company''s Owner cannot use this company''s roles');

-- ---------------------------------------------------------------- staff: who may give which role (8)
select is(pg_temp.door((select manager from s), 'save_staff',
  pg_temp.staff_args('mgr.field', pg_temp.role_id(:tenant_a, 'field_staff'), array[:a_branch_parent::uuid])),
  'ok', 'a branch manager adds field staff to their branch');
select is(pg_temp.door((select manager from s), 'save_staff',
  pg_temp.staff_args('mgr.cashier', pg_temp.role_id(:tenant_a, 'cashier'), array[:a_branch_parent::uuid])),
  'ok', 'a branch manager may give the Cashier role (section 4.2: any role except Owner and Branch Manager)');
select is(pg_temp.door((select manager from s), 'save_staff',
  pg_temp.staff_args('mgr.bm', pg_temp.role_id(:tenant_a, 'branch_manager'), array[:a_branch_parent::uuid])),
  'role_not_assignable', 'a branch manager cannot make another branch manager');
select is(pg_temp.door((select manager from s), 'save_staff',
  pg_temp.staff_args('mgr.owner', pg_temp.role_id(:tenant_a, 'owner'), array[:a_branch_parent::uuid])),
  'role_not_assignable', 'a branch manager cannot make an Owner');
select is(pg_temp.door((select manager from s), 'save_staff',
  pg_temp.staff_args('mgr.clerk', 'd1e00000-0000-4000-8000-0000000000a1', array[:a_branch_parent::uuid])),
  'role_not_assignable', 'a branch manager cannot give a role with a power they do not have (anonymise)');
select is(pg_temp.door((select manager from s), 'save_staff',
  pg_temp.staff_args('mgr.south', pg_temp.role_id(:tenant_a, 'field_staff'), array['d1b00000-0000-4000-8000-0000000000a3'::uuid])),
  'branch_invalid', 'a branch manager cannot give a branch they do not manage');
select is(pg_temp.door((select manager from s), 'save_staff',
  pg_temp.staff_args('mgr.child', pg_temp.role_id(:tenant_a, 'field_staff'), array[:a_branch_child::uuid])),
  'ok', 'but can give the child branch of their branch');
select is(pg_temp.door((select owner from s), 'save_staff',
  pg_temp.staff_args('owner.clerk', 'd1e00000-0000-4000-8000-0000000000a1', array[:a_branch_parent::uuid])),
  'ok', 'the Owner may give any role');

-- ---------------------------------------------------------------- staff: editing (13)
select is(pg_temp.door((select manager from s), 'save_staff',
  pg_temp.staff_args('demo.owner', pg_temp.role_id(:tenant_a, 'owner'), array[:a_branch_parent::uuid],
                     jsonb_build_object('staff_id', :a_owner, 'full_name', 'Renamed Owner'))),
  'not_allowed', 'a branch manager cannot edit the Owner');
select is(pg_temp.door((select manager from s), 'save_staff',
  pg_temp.staff_args('owner.clerk', 'd1e00000-0000-4000-8000-0000000000a1', array[:a_branch_parent::uuid],
                     jsonb_build_object('staff_id', (select id from public.staff_profiles where username = 'owner.clerk')))),
  'not_allowed', 'nor someone whose role has more than they may give');
select is(pg_temp.door((select manager from s), 'save_staff',
  pg_temp.staff_args('demo.manager', pg_temp.role_id(:tenant_a, 'branch_manager'), array[:a_branch_parent::uuid],
                     jsonb_build_object('staff_id', :a_manager))),
  'own_profile', 'a branch manager cannot edit themselves here (no raising their own role)');
select is(pg_temp.door((select manager from s), 'save_staff',
  pg_temp.staff_args('renamed.field', pg_temp.role_id(:tenant_a, 'field_staff'), array[:a_branch_parent::uuid],
                     jsonb_build_object('staff_id', :a_field1, 'full_name', 'Field One Renamed'))),
  'ok', 'a branch manager edits field staff of their branch');
select is((select username from public.staff_profiles where id = :a_field1), 'demo.field1',
  'but the username stays: only the Owner renames');
select is((select count(*)::int from public.staff_branches where staff_id = :a_field1 and branch_id = :a_branch_child and is_active),
  0, 'the branch switched off is off');
select is((select count(*)::int from public.staff_branches where staff_id = :a_field1 and branch_id = :a_branch_child),
  1, 'and kept as a row (never deleted)');
select is((select event_key from public.notifications where recipient_staff_id = :a_field1
           and event_key = 'access.role_changed' limit 1),
  'access.role_changed', 'the person is told their branches changed (section 4.7)');
select is(pg_temp.door((select owner from s), 'save_staff',
  pg_temp.staff_args('field.one', pg_temp.role_id(:tenant_a, 'field_staff'), array[:a_branch_parent::uuid],
                     jsonb_build_object('staff_id', :a_field1))),
  'ok', 'the Owner renames a username');
select is((select l.old_values ->> 'username' from public.activity_log l where l.record_id = :a_field1
           and l.action = 'access.staff.updated' and l.new_values ? 'username'),
  'demo.field1', 'and the rename is logged with the old value');
select is(pg_temp.door((select b_owner from s), 'save_staff',
  pg_temp.staff_args('field.one', pg_temp.role_id(:tenant_b, 'field_staff'), array[:b_branch::uuid],
                     jsonb_build_object('staff_id', :a_field1))),
  'staff_invalid', 'another company''s Owner cannot edit this company''s staff');
select is(pg_temp.door((select owner from s), 'save_staff',
  pg_temp.staff_args('demo.owner', pg_temp.role_id(:tenant_a, 'branch_manager'), array[:a_branch_parent::uuid],
                     jsonb_build_object('staff_id', :a_owner))),
  'last_owner', 'the only Owner cannot move themselves to another role');
select is((select r.base_key from public.staff_profiles p join public.roles r on r.id = p.role_id where p.id = :a_owner),
  'owner', 'and stays Owner');

-- ---------------------------------------------------------------- direct writes keep the same rules (3)
select pg_temp.login_as(:a_manager);
set local role authenticated;
select throws_ok(
  format('update public.staff_profiles set role_id = %L where id = %L', 'd1e00000-0000-4000-8000-0000000000a1', :a_field2),
  '42501', null, 'a direct write by a branch manager cannot give a role beyond theirs');
select throws_ok(
  format('insert into public.staff_profiles (tenant_id, full_name, username, mobile, role_id) values (%L, %L, %L, %L, %L)',
         :tenant_a, 'Direct Clerk', 'direct.clerk', '9811122299', 'd1e00000-0000-4000-8000-0000000000a1'),
  '42501', null, 'nor add someone with it');
reset role;
select is(pg_temp.acct((select manager from s), 'unblock',
  (select id from public.staff_profiles where username = 'owner.clerk')),
  '42501', 'account actions follow the same rule: a branch manager cannot act on a role beyond theirs');

-- ---------------------------------------------------------------- the last Owner (4)
select is(pg_temp.acct((select super_admin from s), 'disable', :a_owner, 'Leaving the company'),
  'last_owner', 'even the super admin cannot disable the only Owner');
select is(pg_temp.door((select owner from s), 'save_staff',
  pg_temp.staff_args('second.owner', pg_temp.role_id(:tenant_a, 'owner'), array[:a_branch_parent::uuid])),
  'owner_by_handover', 'the staff form never gives the Owner role: only an Owner handover does (standard 5.6)');
-- A second Owner without a sign-in yet, set up directly for the checks below.
select pg_temp.door((select owner from s), 'save_staff',
  pg_temp.staff_args('second.owner', pg_temp.role_id(:tenant_a, 'cashier'), array[:a_branch_parent::uuid]));
update public.staff_profiles set role_id = pg_temp.role_id(:tenant_a, 'owner') where username = 'second.owner';
select is(pg_temp.door((select owner from s), 'save_staff',
  pg_temp.staff_args('demo.owner', pg_temp.role_id(:tenant_a, 'branch_manager'), array[:a_branch_parent::uuid],
                     jsonb_build_object('staff_id', :a_owner))),
  'last_owner', 'an Owner cannot step down while the other Owner has no sign-in yet (review S1)');
select is(pg_temp.acct((select super_admin from s), 'disable', :a_owner, 'Leaving the company'),
  'ok', 'with another Owner, the super admin can disable the first');
select is(pg_temp.acct((select super_admin from s), 'disable',
  (select id from public.staff_profiles where username = 'second.owner'), 'Leaving the company'),
  'last_owner', 'but not the last one left');
-- Undo for the rest of the file: the first Owner is needed signed in.
select is(pg_temp.acct((select super_admin from s), 'reenable', :a_owner, 'Back for tests'), 'ok',
  'the super admin re-enables the first Owner');
-- Disabling ended the first Owner's sessions: sign in again.
update s set owner = pg_temp.session_of(:a_owner);
select set_config('request.jwt.claims', '', true);

-- ---------------------------------------------------------------- roles (15)
select is(pg_temp.door((select owner from s), 'copy_role',
  jsonb_build_object('source_role_id', pg_temp.role_id(:tenant_a, 'receptionist'), 'name', 'Desk no dispatch')),
  'ok', 'the Owner copies the Receptionist role');
select is((select count(*)::int from public.role_permissions rp join public.roles r on r.id = rp.role_id
           where r.name = 'Desk no dispatch' and rp.is_granted),
  (select count(*)::int from public.role_permissions where role_id = pg_temp.role_id(:tenant_a, 'receptionist') and is_granted),
  'with every permission of the role copied');
select is((select copied_from_role_id from public.roles where name = 'Desk no dispatch'),
  pg_temp.role_id(:tenant_a, 'receptionist'), 'and remembers where it came from');
select is(pg_temp.door((select owner from s), 'save_role', jsonb_build_object(
  'role_id', (select id from public.roles where name = 'Desk no dispatch'), 'name', 'Desk no dispatch',
  'is_driver', false, 'is_active', true,
  'permissions', (select jsonb_object_agg(rp.permission_key, rp.scope) from public.role_permissions rp
                  where rp.role_id = pg_temp.role_id(:tenant_a, 'receptionist') and rp.is_granted
                    and rp.permission_key <> 'jobs.dispatch'))),
  'ok', 'the Owner switches Dispatch jobs off in the copy');
select is((select is_granted from public.role_permissions rp join public.roles r on r.id = rp.role_id
           where r.name = 'Desk no dispatch' and rp.permission_key = 'jobs.dispatch'),
  false, 'the permission is switched off, not deleted');
select is(pg_temp.door((select owner from s), 'save_staff', pg_temp.staff_args('desk.nodispatch',
  (select id from public.roles where name = 'Desk no dispatch'), array[:a_branch_parent::uuid])), 'ok',
  'someone gets the copied role');
insert into auth.users (id, email) select id, 'desk.nodispatch@test.invalid' from public.staff_profiles where username = 'desk.nodispatch';
update public.staff_profiles set user_id = id where username = 'desk.nodispatch';
select pg_temp.login_as((select id from public.staff_profiles where username = 'desk.nodispatch'));
select is((select app.has_permission('jobs.dispatch')), false,
  'a role copied from Receptionist with Dispatch jobs off cannot dispatch (section 4.8)');
select is((select app.has_permission('jobs.create_first_entry')), true, 'but keeps the rest');
select set_config('request.jwt.claims', '', true);
select is(pg_temp.door((select owner from s), 'save_role', jsonb_build_object(
  'role_id', pg_temp.role_id(:tenant_a, 'receptionist'), 'name', 'Receptionist', 'permissions', '{}'::jsonb)),
  'role_built_in', 'built-in roles cannot be changed');
select is(pg_temp.door((select manager from s), 'copy_role',
  jsonb_build_object('source_role_id', pg_temp.role_id(:tenant_a, 'receptionist'), 'name', 'Manager copy')),
  'not_allowed', 'a branch manager cannot make roles');
select is(pg_temp.door((select owner from s), 'save_role', jsonb_build_object(
  'role_id', (select id from public.roles where name = 'Desk no dispatch'), 'name', 'Desk no dispatch',
  'permissions', '{"customers.anonymise": "own"}'::jsonb)),
  'permission_invalid', 'a scope the permission does not have is refused');
select is(pg_temp.door((select owner from s), 'save_role', jsonb_build_object(
  'role_id', (select id from public.roles where name = 'Desk no dispatch'), 'name', 'Desk no dispatch',
  'is_active', false, 'permissions', '{}'::jsonb)),
  'role_in_use', 'a role someone still has cannot be switched off');
select is(pg_temp.door((select owner from s), 'save_role', jsonb_build_object(
  'role_id', :a_driver_role, 'name', 'Delivery driver', 'is_driver', true, 'is_active', true,
  'permissions', '{"money.record_payment": "own", "jobs.move_stage": "own", "earnings.view_own": "full"}'::jsonb)),
  'ok', 'the Owner sets a driver role''s Record payments to own jobs');
select is((select scope from public.role_permissions where role_id = :a_driver_role and permission_key = 'money.record_payment' and is_granted),
  'own', 'and the scope is stored');
select is(pg_temp.door((select b_owner from s), 'save_role', jsonb_build_object(
  'role_id', :a_driver_role, 'name', 'Taken over', 'permissions', '{}'::jsonb)),
  'role_invalid', 'another company''s Owner cannot change this company''s roles');

-- ---------------------------------------------------------------- branches (13)
select is(pg_temp.door((select owner from s), 'save_branch', jsonb_build_object(
  'name', 'East Clinic', 'trade_name', 'Demo Healthcare East', 'type_label', 'Clinic',
  'address_line1', '9 East Road, Kochi', 'city', 'Kochi', 'state_code', 'IN-KL', 'country_code', 'IN', 'postal_code', '682009', 'phone', '4840000009',
  'map_link', 'https://www.google.com/maps/place/East/@9.9312,76.2673,15z',
  'workspace_ids', jsonb_build_array(:ws_pd), 'manager_ids', jsonb_build_array(:a_manager),
  'comparison_manager_ids', jsonb_build_array(:a_manager))),
  'ok', 'the Owner adds a branch without SQL');
select is((select latitude::text || ',' || longitude::text from public.branches where name = 'East Clinic'),
  '9.931200,76.267300', 'the location is read from the map link');
select is((select count(*)::int from public.branch_managers bm join public.branches b on b.id = bm.branch_id
           where b.name = 'East Clinic' and bm.is_active and bm.may_see_comparisons), 1,
  'with its manager, who may see comparisons');
select is(pg_temp.door((select owner from s), 'save_branch', jsonb_build_object(
  'name', 'Grandchild', 'trade_name', 'Demo', 'type_label', 'Point', 'parent_branch_id', :a_branch_child,
  'address_line1', '1 Small Lane', 'city', 'Kochi', 'state_code', 'IN-KL', 'country_code', 'IN', 'postal_code', '682010', 'phone', '4840000010', 'workspace_ids', jsonb_build_array(:ws_pd))),
  'parent_invalid', 'a child branch cannot be a parent');
select is(pg_temp.door((select owner from s), 'save_branch', jsonb_build_object(
  'name', 'No Work', 'trade_name', 'Demo', 'type_label', 'Clinic',
  'address_line1', '1 Empty Lane', 'city', 'Kochi', 'state_code', 'IN-KL', 'country_code', 'IN', 'postal_code', '682011', 'phone', '4840000011')),
  'workspaces_required', 'a branch needs at least one workspace');
select is(pg_temp.door((select owner from s), 'save_branch', jsonb_build_object(
  'name', 'Wrong Manager', 'trade_name', 'Demo', 'type_label', 'Clinic',
  'address_line1', '1 Wrong Lane', 'city', 'Kochi', 'state_code', 'IN-KL', 'country_code', 'IN', 'postal_code', '682012', 'phone', '4840000012',
  'workspace_ids', jsonb_build_array(:ws_pd), 'manager_ids', jsonb_build_array(:a_reception))),
  'managers_invalid', 'only people with the Branch Manager role can manage a branch');
select is(pg_temp.door((select manager from s), 'save_branch', jsonb_build_object(
  'branch_id', :a_branch_parent, 'name', 'Taken Over Clinic', 'address_line1', '12 Demo Road, Kochi', 'city', 'Kochi', 'state_code', 'IN-KL',
  'country_code', 'IN', 'postal_code', '682001', 'phone', '4840000099')),
  'ok', 'a branch manager edits their branch''s phone');
select is((select name || ' ' || phone from public.branches where id = :a_branch_parent),
  'Central Clinic +914840000099', 'the phone changes but the name does not (Owner only)');
select is(pg_temp.door((select manager from s), 'save_branch', jsonb_build_object(
  'branch_id', 'd1b00000-0000-4000-8000-0000000000a3', 'address_line1', '3 South Road, Kochi', 'city', 'Kochi', 'state_code', 'IN-KL',
  'country_code', 'IN', 'postal_code', '682003', 'phone', '4840000003')),
  'not_allowed', 'a branch manager cannot edit a branch they do not manage');
select is(pg_temp.door((select manager from s), 'save_branch', jsonb_build_object(
  'name', 'Manager Branch', 'trade_name', 'Demo', 'type_label', 'Clinic',
  'address_line1', '1 Mgr Lane', 'city', 'Kochi', 'state_code', 'IN-KL', 'country_code', 'IN', 'postal_code', '682013', 'phone', '4840000013', 'workspace_ids', jsonb_build_array(:ws_pd))),
  'not_allowed', 'only the Owner adds branches');
select is(pg_temp.door((select owner from s), 'save_branch', jsonb_build_object(
  'branch_id', :a_branch_parent, 'name', 'Central Clinic', 'trade_name', 'Demo Healthcare', 'type_label', 'Clinic',
  'address_line1', '12 Demo Road, Kochi', 'city', 'Kochi', 'state_code', 'IN-KL', 'country_code', 'IN', 'postal_code', '682001', 'phone', '4840000001', 'is_active', false,
  'workspace_ids', jsonb_build_array(:ws_pd))),
  'branch_has_children', 'a branch with active child branches cannot be switched off');
select is(pg_temp.door((select b_owner from s), 'save_branch', jsonb_build_object(
  'branch_id', :a_branch_parent, 'name', 'Taken', 'trade_name', 'Taken', 'type_label', 'Clinic',
  'address_line1', '12 Demo Road, Kochi', 'city', 'Kochi', 'state_code', 'IN-KL', 'country_code', 'IN', 'postal_code', '682001', 'phone', '4840000001',
  'workspace_ids', jsonb_build_array(:ws_pd))),
  'not_allowed', 'another company''s Owner cannot edit this company''s branch');
select is((select count(*)::int from public.branch_workspaces bw join public.branches b on b.id = bw.branch_id
           where b.name = 'East Clinic' and bw.is_enabled), 1, 'workspaces offered are stored as toggles');

-- ---------------------------------------------------------------- company settings (6)
select is(pg_temp.door((select owner from s), 'save_company_settings', jsonb_build_object(
  'display_name', 'Demo Healthcare', 'customer_label_singular', 'Patient', 'customer_label_plural', 'Patients',
  'front_desk_label', 'Front desk', 'sign_in_method', 'password', 'is_own_password_change_allowed', true,
  'idle_sign_out_minutes', 45, 'is_front_desk_hub_tenant_wide', false, 'is_contact_sharing_on', true,
  'cash_overdue_after_hours', 12, 'external_driver_cash_limit_amount', 5000, 'cancellation_control', 'any_staff_with_reason',
  'currency_code', 'USD', 'time_zone', 'UTC',
  'support_name', 'Demo Help Desk', 'support_email', 'help@demo.test', 'support_phone', '+919800000001',
  'country_code', 'IN', 'time_format', '12h', 'date_format', 'DD/MM/YYYY', 'number_format', 'indian')),
  'ok', 'the Owner saves company settings');
select is((select idle_sign_out_minutes || ' ' || currency_code || ' ' || time_zone from public.tenant_settings where tenant_id = :tenant_a),
  '45 INR Asia/Kolkata', 'idle minutes change; currency and time zone stay with the super admin');
select is((select (l.old_values ->> 'idle_sign_out_minutes') || '>' || (l.new_values ->> 'idle_sign_out_minutes')
           from public.activity_log l where l.tenant_id = :tenant_a and l.record_type = 'tenant_settings'
             and l.new_values ? 'idle_sign_out_minutes' order by l.created_at desc limit 1),
  '30>45', 'the change is logged with old and new value (section 3.2)');
select is(pg_temp.door((select owner from s), 'save_company_settings', jsonb_build_object(
  'display_name', 'Demo Healthcare', 'customer_label_singular', 'Patient', 'customer_label_plural', 'Patients',
  'front_desk_label', 'Front desk', 'sign_in_method', 'password', 'idle_sign_out_minutes', 3,
  'cash_overdue_after_hours', 12, 'external_driver_cash_limit_amount', 5000, 'cancellation_control', 'any_staff_with_reason')),
  'idle_invalid', 'idle sign-out under 5 minutes is refused');
select is(pg_temp.door((select manager from s), 'save_company_settings', jsonb_build_object(
  'display_name', 'Mine now', 'customer_label_singular', 'Patient', 'customer_label_plural', 'Patients',
  'front_desk_label', 'Front desk', 'sign_in_method', 'password', 'idle_sign_out_minutes', 30,
  'cash_overdue_after_hours', 12, 'external_driver_cash_limit_amount', 5000, 'cancellation_control', 'any_staff_with_reason')),
  'not_allowed', 'a branch manager cannot change company settings');
select is((select idle_sign_out_minutes from public.tenant_settings where tenant_id = :tenant_b), 30,
  'another company''s settings are untouched');

-- ---------------------------------------------------------------- activity log screen reads (6)
select pg_temp.login_as(:a_owner);
set local role authenticated;
select ok((select count(*) from public.activity_log where record_type = 'staff_profiles') > 0,
  'the Owner reads the activity log');
select is((select count(*)::int from public.activity_log where tenant_id <> :tenant_a), 0,
  'and never another company''s');
select throws_ok('update public.activity_log set action = ''access.staff.created''', '42501', null,
  'a signed-in Owner cannot change log rows');
select throws_ok('delete from public.activity_log', '42501', null, 'or delete them');
reset role;
select pg_temp.login_as(:a_manager);
set local role authenticated;
select is((select count(*)::int from public.activity_log
           where branch_id = 'd1b00000-0000-4000-8000-0000000000a3'), 0,
  'a branch manager does not see entries of a branch they do not manage');
reset role;
select pg_temp.login_as(:a_reception);
set local role authenticated;
select is((select count(*)::int from public.activity_log), 0, 'a receptionist sees no activity log');
reset role;

-- ---------------------------------------------------------------- screen reads (8)
select pg_temp.login_as(:a_owner);
set local role authenticated;
select is((select count(*)::int from public.admin_roles_overview() o
           join public.roles r on r.id = o.id where r.tenant_id <> :tenant_a), 0,
  'the role list shows only the caller''s company roles');
select ok((select o.is_assignable from public.admin_roles_overview() o where o.base_key = 'owner' and o.is_built_in),
  'the Owner may give the Owner role');
select ok((select count(*) from public.activity_log_page()) > 0, 'the activity page reads as the Owner');
select is((select count(*)::int from public.activity_log_page() p where p.tenant_id <> :tenant_a), 0,
  'the activity page never shows another company''s rows');
select is((select count(*)::int from public.activity_log_page(p_limit => 1)), 1, 'the page size is respected');
select is((select count(*)::int
           from (select created_at, id from public.activity_log_page(p_limit => 1)) x,
                public.activity_log_page(p_before => x.created_at, p_before_id => x.id) p
           where p.id = x.id), 0,
  'the next page starts below the last row shown');
reset role;
select pg_temp.login_as(:a_manager);
set local role authenticated;
select ok(not (select o.is_assignable from public.admin_roles_overview() o where o.base_key = 'owner' and o.is_built_in),
  'a branch manager is not offered the Owner role');
reset role;
select pg_temp.login_as(:a_reception);
set local role authenticated;
select is((select count(*)::int from public.admin_roles_overview()), 0,
  'a receptionist without Manage staff gets no role list');
reset role;

-- ---------------------------------------------------------------- review follow-ups (3)
select is(pg_temp.door((select owner from s), 'save_staff',
  pg_temp.staff_args('desk.nodispatch', (select id from public.roles where name = 'Desk no dispatch'),
    array[:a_branch_parent::uuid],
    jsonb_build_object('staff_id', (select id from public.staff_profiles where username = 'desk.nodispatch'),
                       'joined_on', '2026-01-15'))), 'ok', 'a joining date is saved');
select is(pg_temp.door((select owner from s), 'save_staff',
  pg_temp.staff_args('desk.nodispatch', (select id from public.roles where name = 'Desk no dispatch'),
    array[:a_branch_parent::uuid],
    jsonb_build_object('staff_id', (select id from public.staff_profiles where username = 'desk.nodispatch'),
                       'joined_on', ''))) || ' ' ||
  (select joined_on::text from public.staff_profiles where username = 'desk.nodispatch'),
  'ok 2026-01-15', 'an empty joining date on edit keeps the saved date (review S3)');
insert into auth.users (id, email) select id, 'second.owner@test.invalid' from public.staff_profiles where username = 'second.owner';
update public.staff_profiles set user_id = id where username = 'second.owner';
select is(pg_temp.door((select owner from s), 'save_staff',
  pg_temp.staff_args('demo.owner', pg_temp.role_id(:tenant_a, 'branch_manager'), array[:a_branch_parent::uuid],
                     jsonb_build_object('staff_id', :a_owner))),
  'ok', 'once the other Owner can sign in, the Owner may step down');

select * from finish();
rollback;
