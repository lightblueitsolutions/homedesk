-- Rules the database enforces on the core tables: who may change what, append-only activity log,
-- limits, branch structure, staff status, cross-tenant links. Phase 1 sections 3.2, 4.2-4.6, 5.1, 13.
begin;
\ir _fixtures.psql

select plan(57);

-- ---------------------------------------------------------------- tenant settings
select pg_temp.login_as(:a_owner);
set local role authenticated;
select lives_ok($$ update public.tenant_settings set customer_label_singular = 'Client', pending_auto_cancel_at = '02:30',
                    is_completion_assigned_only = true $$,
  'Owner changes labels, auto-cancel time and the completion toggle');
select throws_ok($$ update public.tenant_settings set currency_code = 'USD' $$, '42501', null,
  'Owner cannot change currency');
select throws_ok($$ update public.tenant_settings set time_zone = 'Asia/Dubai' $$, '42501', null,
  'Owner cannot change time zone');
select lives_ok($$ update public.tenants set display_name = 'Demo Health' $$, 'Owner changes the display name');
select throws_ok($$ update public.tenants set legal_name = 'Other Pvt Ltd' $$, '42501', null,
  'Owner cannot change the legal name');
reset role;

select is((select new_values ->> 'customer_label_singular' from public.activity_log
           where action = 'platform.tenant_settings.updated' order by created_at desc limit 1), 'Client',
  'setting change is in the activity log with the new value');
select is((select old_values ->> 'customer_label_singular' from public.activity_log
           where action = 'platform.tenant_settings.updated' order by created_at desc limit 1), 'Patient',
  'setting change is in the activity log with the old value');
select is((select created_by from public.activity_log
           where action = 'platform.tenant_settings.updated' order by created_at desc limit 1), :a_owner::uuid,
  'activity log records who made the change');

select pg_temp.login_as(:a_manager);
set local role authenticated;
select is(pg_temp.rows_changed($$ update public.tenant_settings set front_desk_label = 'Desk' $$), 0::bigint,
  'Branch manager cannot change tenant settings');
reset role;

select pg_temp.login_as(:super_admin);
set local role authenticated;
select lives_ok($$ update public.tenant_settings set currency_code = 'AED', time_zone = 'Asia/Dubai'
                    where tenant_id = 'e2000000-0000-4000-8000-000000000000' $$,
  'super admin changes currency and time zone');
select throws_ok($$ update public.tenant_settings set time_zone = 'Mars/Base' where tenant_id = 'e2000000-0000-4000-8000-000000000000' $$,
  '23514', null, 'an unknown time zone is refused');
reset role;

-- ---------------------------------------------------------------- organisation ID (DL-020)
select is_empty($$ select id from public.tenants where organisation_id !~ '^[1-9][0-9]{9}$' $$,
  'every tenant has a 10-digit organisation ID');
select isnt((select organisation_id from public.tenants where id = 'd1000000-0000-4000-8000-000000000000'),
            (select organisation_id from public.tenants where id = 'e2000000-0000-4000-8000-000000000000'),
  'two tenants never share an organisation ID');
select throws_ok($$ update public.tenants set organisation_id = '1234567890' where id = 'd1000000-0000-4000-8000-000000000000' $$,
  '42501', null, 'an organisation ID cannot change, even from the server');
-- The database draws every number itself (DL-5601), so this rule is seen only with the draw off.
set local session_replication_role = replica;
select throws_ok($$ insert into public.tenants (id, organisation_id, legal_name, display_name)
                    values (gen_random_uuid(), '12345', 'Short Id Pvt Ltd', 'Short') $$,
  '23514', null, 'an organisation ID that is not 10 digits is refused');
set local session_replication_role = origin;
select pg_temp.login_as(:super_admin);
set local role authenticated;
insert into public.tenants (id, organisation_id, legal_name, display_name)
values ('f3000000-0000-4000-8000-000000000000', '1111111111', 'New Tenant Pvt Ltd', 'New Tenant');
reset role;
select matches((select organisation_id from public.tenants where id = 'f3000000-0000-4000-8000-000000000000'),
  '^[1-9][0-9]{9}$', 'a new tenant gets a generated 10-digit organisation ID');
select isnt((select organisation_id from public.tenants where id = 'f3000000-0000-4000-8000-000000000000'), '1111111111',
  'an organisation ID typed in by a user is ignored; the database draws its own');
select is((select count(distinct app.generate_organisation_id()) from generate_series(1, 500)), 500::bigint,
  'generated organisation IDs are random, not repeated');

select pg_temp.login_as(:a_owner);
set local role authenticated;
select is((select count(*) from public.organisation_ids()), 1::bigint, 'Owner sees their own organisation ID only');
select throws_ok($$ select organisation_id from public.tenants $$, '42501', null,
  'the organisation ID cannot be read straight from the tenants table');
reset role;
select pg_temp.login_as(:a_manager);
set local role authenticated;
select is((select count(*) from public.organisation_ids()), 0::bigint, 'a branch manager does not see the organisation ID');
reset role;
select pg_temp.login_as(:super_admin);
set local role authenticated;
select is((select count(*) from public.organisation_ids()), 3::bigint, 'super admin sees every organisation ID');
reset role;

-- ---------------------------------------------------------------- activity log
select pg_temp.login_as(:a_owner);
set local role authenticated;
select throws_ok($$ insert into public.activity_log (tenant_id, actor_kind, action, record_type)
                    values ('d1000000-0000-4000-8000-000000000000', 'staff', 'access.staff.updated', 'staff_profiles') $$,
  '42501', null, 'nobody can write the activity log directly');
select throws_ok($$ update public.activity_log set action = 'access.staff.created' $$, '42501', null,
  'Owner cannot edit the activity log');
select throws_ok($$ delete from public.activity_log $$, '42501', null, 'Owner cannot delete from the activity log');
reset role;
select throws_ok($$ update public.activity_log set old_values = null $$, '42501', null,
  'even the database owner cannot edit the activity log');

select pg_temp.login_as(:a_reception);
set local role authenticated;
select is((select count(*) from public.activity_log), 0::bigint, 'Receptionist cannot view the activity log');
reset role;

-- ---------------------------------------------------------------- roles
select pg_temp.login_as(:a_owner);
set local role authenticated;
select throws_ok($$ update public.roles set name = 'Boss' where base_key = 'owner' $$, '42501', null,
  'built-in roles cannot be edited');
select throws_ok($$ update public.role_permissions set is_granted = false
                    where role_id = (select id from public.roles where base_key = 'receptionist') $$,
  '42501', null, 'permissions of a built-in role cannot be changed');
select throws_ok($$ insert into public.roles (tenant_id, name, base_key, is_built_in)
                    values ('d1000000-0000-4000-8000-000000000000', 'Fake Owner', 'owner', true) $$,
  '42501', null, 'Owner cannot create another built-in role');
reset role;

select pg_temp.login_as(:a_manager);
set local role authenticated;
select throws_ok($$ insert into public.roles (tenant_id, name) values ('d1000000-0000-4000-8000-000000000000', 'Mine') $$,
  '42501', null, 'Branch manager cannot create roles');
reset role;

-- ---------------------------------------------------------------- workspaces
select pg_temp.login_as(:a_owner);
set local role authenticated;
select lives_ok($$ insert into public.workspaces (tenant_id, display_name, job_number_prefix)
                   select 'd1000000-0000-4000-8000-000000000000', 'Extra ' || g, 'X' || chr(64 + g)
                   from generate_series(1, 7) g $$,
  'Owner adds workspaces up to 10');
select throws_ok($$ insert into public.workspaces (tenant_id, display_name, job_number_prefix)
                    values ('d1000000-0000-4000-8000-000000000000', 'Eleventh', 'ELV') $$,
  '23514', null, 'the 11th workspace is refused');
select lives_ok($$ update public.workspaces set is_pending_leads_on = true where job_number_prefix = 'LS' $$,
  'Owner switches pending leads on for a workspace');
reset role;
select pg_temp.login_as(:a_reception);
set local role authenticated;
select throws_ok($$ insert into public.workspaces (tenant_id, display_name, job_number_prefix)
                    values ('d1000000-0000-4000-8000-000000000000', 'Sneaky', 'SN') $$,
  '42501', null, 'Receptionist cannot add workspaces');
reset role;

-- ---------------------------------------------------------------- branches
select throws_ok($$ insert into public.branches (tenant_id, name, trade_name, parent_branch_id, address, pin_code, phone)
                    values ('d1000000-0000-4000-8000-000000000000', 'Grandchild', 'Demo',
                            'd1b00000-0000-4000-8000-000000000002', 'G Road, Kochi', '682010', '4840000010') $$,
  '23514', null, 'a child branch cannot be a parent');
select throws_ok($$ update public.branches set parent_branch_id = 'd1b00000-0000-4000-8000-000000000002'
                    where id = 'd1b00000-0000-4000-8000-000000000001' $$,
  '23514', null, 'a branch with children cannot get a parent');

select pg_temp.login_as(:a_manager);
set local role authenticated;
select lives_ok($$ update public.branches set phone = '+914840000077', in_charge_staff_id = 'd1c00000-0000-4000-8000-000000000006'
                   where id = 'd1b00000-0000-4000-8000-000000000002' $$,
  'parent branch manager edits the child branch phone and in-charge');
select throws_ok($$ update public.branches set name = 'Renamed' where id = 'd1b00000-0000-4000-8000-000000000001' $$,
  '42501', null, 'branch manager cannot rename a branch');
select throws_ok($$ update public.branches set is_in_charge_day_closer = true where id = 'd1b00000-0000-4000-8000-000000000002' $$,
  '42501', null, 'branch manager cannot widen what the in-charge may do');
reset role;

-- ---------------------------------------------------------------- staff
select pg_temp.login_as(:a_owner);
set local role authenticated;
select throws_ok($$ update public.staff_profiles set status = 'disabled' where id = 'd1c00000-0000-4000-8000-000000000006' $$,
  '42501', null, 'status changes only through the login actions');
select lives_ok($$ update public.staff_profiles set username = 'demo.fieldone' where id = 'd1c00000-0000-4000-8000-000000000006' $$,
  'Owner renames a username');
select throws_ok($$ update public.staff_profiles set has_location_history_consent = true where id = 'd1c00000-0000-4000-8000-000000000006' $$,
  '42501', null, 'Owner cannot give consent on behalf of a staff member');
reset role;

select pg_temp.login_as(:a_manager);
set local role authenticated;
select throws_ok($$ update public.staff_profiles set username = 'demo.renamed' where id = 'd1c00000-0000-4000-8000-000000000003' $$,
  '42501', null, 'branch manager cannot rename a username');
select throws_ok($$ insert into public.staff_profiles (tenant_id, full_name, username, mobile, role_id)
                    select 'd1000000-0000-4000-8000-000000000000', 'New Boss', 'demo.newboss', '9000000050', id
                    from public.roles where base_key = 'owner' $$,
  '42501', null, 'branch manager cannot create an Owner');
select lives_ok($$ insert into public.staff_profiles (tenant_id, full_name, username, mobile, role_id)
                   select 'd1000000-0000-4000-8000-000000000000', 'New Reception', 'demo.newdesk', '9000000051', id
                   from public.roles where base_key = 'receptionist' $$,
  'branch manager creates a receptionist');
select throws_ok($$ update public.staff_profiles set role_id = (select id from public.roles where base_key = 'cashier')
                    where id = 'd1c00000-0000-4000-8000-000000000002' $$,
  '42501', null, 'branch manager cannot change their own role');
reset role;

select pg_temp.login_as(:a_field1);
set local role authenticated;
select lives_ok($$ update public.staff_profiles set has_location_history_consent = true
                   where id = 'd1c00000-0000-4000-8000-000000000006' $$,
  'staff member gives their own location-history consent');
select throws_ok($$ update public.staff_profiles set full_name = 'Me Renamed' where id = 'd1c00000-0000-4000-8000-000000000006' $$,
  '42501', null, 'staff member cannot edit the rest of their own profile');
-- The 7 seeded staff share a branch with field 1. The receptionist added above is on no branch, so
-- since DL-5370 (audit SEC-07) field 1 does not see that name; none of tenant B either.
select is((select count(*) from public.staff_directory()), 7::bigint,
  'staff directory lists the names of their own branches only');
select ok(not exists (select 1 from public.staff_directory() d join public.staff_profiles p on p.id = d.id
                      where p.tenant_id = 'e2000000-0000-4000-8000-000000000000'), 'and nobody of tenant B');
reset role;

select throws_ok($$ insert into public.staff_profiles (tenant_id, full_name, username, mobile, role_id)
                    select 'e2000000-0000-4000-8000-000000000000', 'Clash', 'demo.owner', '9100000099', id
                    from public.roles where tenant_id = 'e2000000-0000-4000-8000-000000000000' and base_key = 'field_staff' $$,
  '23505', null, 'a username is unique across all tenants');
select throws_ok($$ insert into public.staff_branches (tenant_id, staff_id, branch_id)
                    values ('d1000000-0000-4000-8000-000000000000', 'd1c00000-0000-4000-8000-000000000003',
                            'e2b00000-0000-4000-8000-000000000001') $$,
  '23503', null, 'a record can never point at another tenant''s record');
select throws_ok($$ update public.branches set tenant_id = 'e2000000-0000-4000-8000-000000000000'
                    where id = 'd1b00000-0000-4000-8000-000000000001' $$,
  '42501', null, 'no record can move to another tenant, even from the server');

-- ---------------------------------------------------------------- notifications and push
select pg_temp.login_as(:a_field1);
set local role authenticated;
select is((select count(*) from public.notifications), 1::bigint, 'staff see only their own notifications');
select is(pg_temp.rows_changed($$ update public.notifications set read_at = now() $$), 1::bigint,
  'staff mark their own notification read');
select throws_ok($$ update public.notifications set event_key = 'jobs.other' $$, '42501', null,
  'nothing but the read time of a notification can change');
reset role;

select * from finish();
rollback;
