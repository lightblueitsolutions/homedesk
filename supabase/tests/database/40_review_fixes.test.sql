-- Review findings on PR 3 (reviewer thread, 22 Nov 2026). Each test failed before its fix.
--   B1 a manager could rewrite the Owner's or a peer manager's email and mobile
--   S1 a manager could hand out a copy of the Branch Manager role
--   S2 a manager could switch off incentive approval when adding staff
--   S5 the activity log trusted the client-supplied first internet address
--   S6 organisation ID, email and mobile were written to the activity log in full
--   N3 link tables let their links be repointed
--   N4 the staff directory showed account status to everyone
begin;
\ir _fixtures.psql

select plan(23);

-- The Owner makes "Senior Manager", a copy of Branch Manager, and "Desk Lead", a copy of
-- Receptionist that also has "Manage settings".
select pg_temp.login_as(:a_owner);
set local role authenticated;
insert into public.roles (id, tenant_id, name, copied_from_role_id)
select 'd1e00000-0000-4000-8000-0000000000a1', :tenant_a, 'Senior Manager', r.id
from public.roles r where r.tenant_id = :tenant_a and r.base_key = 'branch_manager';
insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select :tenant_a, 'd1e00000-0000-4000-8000-0000000000a1', rp.permission_key, rp.scope
from public.role_permissions rp join public.roles r on r.id = rp.role_id
where r.tenant_id = :tenant_a and r.base_key = 'branch_manager';
insert into public.roles (id, tenant_id, name, copied_from_role_id)
select 'd1e00000-0000-4000-8000-0000000000a2', :tenant_a, 'Desk Lead', r.id
from public.roles r where r.tenant_id = :tenant_a and r.base_key = 'receptionist';
insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select :tenant_a, 'd1e00000-0000-4000-8000-0000000000a2', rp.permission_key, rp.scope
from public.role_permissions rp join public.roles r on r.id = rp.role_id
where r.tenant_id = :tenant_a and r.base_key = 'receptionist'
union all select :tenant_a::uuid, 'd1e00000-0000-4000-8000-0000000000a2'::uuid, 'access.manage_settings', 'full';
-- A second branch manager at the same branch.
reset role;
insert into auth.users (id, email) values ('d1c00000-0000-4000-8000-0000000000b2', 'peer@test.invalid');
insert into public.staff_profiles (id, tenant_id, user_id, full_name, username, mobile, email, role_id)
select 'd1c00000-0000-4000-8000-0000000000b2', :tenant_a, 'd1c00000-0000-4000-8000-0000000000b2',
       'Peer Manager', 'demo.peer', '9000000060', 'peer@example.com', r.id
from public.roles r where r.tenant_id = :tenant_a and r.base_key = 'branch_manager';
insert into public.staff_branches (tenant_id, staff_id, branch_id)
values (:tenant_a, 'd1c00000-0000-4000-8000-0000000000b2', :a_branch_parent);
update public.staff_profiles set email = 'owner@example.com' where id = :a_owner;

-- ---------------------------------------------------------------- B1
select pg_temp.login_as(:a_manager);
set local role authenticated;
select throws_ok($$ update public.staff_profiles set email = 'attacker@example.com' where id = 'd1c00000-0000-4000-8000-000000000001' $$,
  '42501', null, 'B1: a manager cannot change the Owner''s email');
select throws_ok($$ update public.staff_profiles set mobile = '+919999999999' where id = 'd1c00000-0000-4000-8000-000000000001' $$,
  '42501', null, 'B1: a manager cannot change the Owner''s mobile');
select throws_ok($$ update public.staff_profiles set email = 'attacker@example.com' where id = 'd1c00000-0000-4000-8000-0000000000b2' $$,
  '42501', null, 'B1: a manager cannot change a peer manager''s email');
select throws_ok($$ update public.staff_profiles set full_name = 'Renamed Peer' where id = 'd1c00000-0000-4000-8000-0000000000b2' $$,
  '42501', null, 'B1: a manager cannot edit a peer manager at all');
select lives_ok($$ update public.staff_profiles set mobile = '+919000000033' where id = 'd1c00000-0000-4000-8000-000000000003' $$,
  'B1: a manager still edits a receptionist''s mobile in their branch');
reset role;
select is((select count(*) from public.notifications where recipient_staff_id = :a_reception
           and event_key = 'access.contact_changed'), 1::bigint,
  'B1: the staff member is told when someone else changes their email or mobile');
select pg_temp.login_as(:a_owner);
set local role authenticated;
-- Standard step 8 (review B1 of PR 157): the email is a sign-in key, so it changes only through the
-- staff form's door, which checks password-link rights (tested in 99_std_sign_in); a direct write is
-- refused even for the Owner.
select throws_ok($$ update public.staff_profiles set email = 'peer2@example.com' where id = 'd1c00000-0000-4000-8000-0000000000b2' $$,
  '42501', null, 'B1: even the Owner changes an email only through the staff form');
reset role;

-- ---------------------------------------------------------------- S1
select pg_temp.login_as(:a_manager);
set local role authenticated;
select throws_ok($$ update public.staff_profiles set role_id = 'd1e00000-0000-4000-8000-0000000000a1' where id = 'd1c00000-0000-4000-8000-000000000003' $$,
  '42501', null, 'S1: a manager cannot give a copy of the Branch Manager role');
select throws_ok($$ update public.staff_profiles set role_id = 'd1e00000-0000-4000-8000-0000000000a2' where id = 'd1c00000-0000-4000-8000-000000000003' $$,
  '42501', null, 'S1: a manager cannot give a role that can manage settings');
select throws_ok($$ insert into public.staff_profiles (tenant_id, full_name, username, mobile, role_id)
                    values ('d1000000-0000-4000-8000-000000000000', 'Sneaky Senior', 'demo.sneaky', '9000000061',
                            'd1e00000-0000-4000-8000-0000000000a1') $$,
  '42501', null, 'S1: a manager cannot create staff with a copy of the Branch Manager role');
select lives_ok($$ update public.staff_profiles set role_id = (select id from public.roles where base_key = 'cashier')
                   where id = 'd1c00000-0000-4000-8000-000000000003' $$,
  'S1: a manager still gives an ordinary role');
reset role;

-- ---------------------------------------------------------------- S2
select pg_temp.login_as(:a_manager);
set local role authenticated;
insert into public.staff_profiles (id, tenant_id, full_name, username, mobile, role_id, is_incentive_approval_needed)
select 'd1c00000-0000-4000-8000-0000000000b3', :tenant_a, 'New Field', 'demo.newfield', '9000000062', r.id, false
from public.roles r where r.base_key = 'field_staff';
reset role;
select is((select is_incentive_approval_needed from public.staff_profiles where id = 'd1c00000-0000-4000-8000-0000000000b3'), true,
  'S2: a manager adding staff cannot switch off incentive approval');
select pg_temp.login_as(:a_manager);
set local role authenticated;
select throws_ok($$ insert into public.staff_profiles (tenant_id, full_name, username, mobile, role_id, incentive_approver_staff_id)
                    select 'd1000000-0000-4000-8000-000000000000', 'New Field Two', 'demo.newfield2', '9000000063', r.id,
                           'd1c00000-0000-4000-8000-000000000002'
                    from public.roles r where r.base_key = 'field_staff' $$,
  '42501', null, 'S2: a manager adding staff cannot pick the incentive approver');
reset role;

-- ---------------------------------------------------------------- S5
select set_config('request.headers', '{"x-forwarded-for": "6.6.6.6, 10.0.0.1"}', true);
select is(app.request_ip(), '10.0.0.1'::inet, 'S5: the address added by the platform is used, not the one the client sent');
select set_config('request.headers', '{"cf-connecting-ip": "203.0.113.7", "x-forwarded-for": "6.6.6.6, 10.0.0.1"}', true);
select is(app.request_ip(), '203.0.113.7'::inet, 'S5: the edge network''s client address is preferred');
select set_config('request.headers', '{}', true);
select is(app.request_ip(), null, 'S5: no address when none is given');

-- ---------------------------------------------------------------- S6
select is_empty($$ select id from public.activity_log
                   where coalesce(new_values, '{}') ? 'organisation_id' and new_values ->> 'organisation_id' <> '[hidden]' $$,
  'S6: the organisation ID is never written to the activity log');
select is_empty($$ select id from public.activity_log
                   where (new_values ->> 'email') is not null and new_values ->> 'email' <> '[hidden]'
                      or (old_values ->> 'email') is not null and old_values ->> 'email' <> '[hidden]' $$,
  'S6: staff email is never written to the activity log');
select is_empty($$ select id from public.activity_log
                   where (new_values ->> 'mobile') is not null and new_values ->> 'mobile' <> '[hidden]'
                      or (old_values ->> 'mobile') is not null and old_values ->> 'mobile' <> '[hidden]' $$,
  'S6: staff mobile is never written to the activity log');
select ok(exists (select 1 from public.activity_log where record_id = :a_reception
                  and action = 'access.staff.updated' and new_values ->> 'mobile' = '[hidden]'),
  'S6: a mobile change is still logged as a change, with the value hidden');

-- ---------------------------------------------------------------- N3
select pg_temp.login_as(:a_manager);
set local role authenticated;
select throws_ok($$ update public.staff_branches set staff_id = 'd1c00000-0000-4000-8000-000000000001'
                    where staff_id = 'd1c00000-0000-4000-8000-000000000006' and branch_id = 'd1b00000-0000-4000-8000-000000000001' $$,
  '42501', null, 'N3: a link cannot be repointed to someone else');
reset role;
select throws_ok($$ update public.role_permissions set permission_key = 'access.all_branches'
                    where role_id = 'd1e00000-0000-4000-8000-000000000001' and permission_key = 'earnings.view_own' $$,
  '42501', null, 'N3: a role permission cannot be turned into a different permission');

-- ---------------------------------------------------------------- N4
select is((select count(*) from information_schema.routines r
           join information_schema.parameters p on p.specific_name = r.specific_name
           where r.routine_schema = 'public' and r.routine_name = 'staff_directory'
             and p.parameter_mode = 'OUT' and p.parameter_name = 'status'), 0::bigint,
  'N4: the staff directory does not show account status');

select * from finish();
rollback;
