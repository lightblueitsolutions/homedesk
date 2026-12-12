-- Standard v4.1 step 12a: roles grid (6.1, 6.3) and strict no-escalation (6.5).
-- DL-2950..DL-2969, cards TC-P9M12-01..05.
-- Covers: role description, New role saved in one step, one right per report and verb (master
-- switch still covers every report), "Redeem points" own-jobs limit, Branch Managers may mark pay
-- settled, the strict rule (no exceptions for built-in staff roles), two-company separation.
begin;
\ir _fixtures.psql

select plan(49);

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

create function pg_temp.door_out(p_session uuid, p_action text, p_args jsonb) returns jsonb
language sql as $$ select public.admin_action(p_session, '198.51.100.40'::inet, p_action, p_args) $$;

create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;

create function pg_temp.role_id(p_tenant uuid, p_key text) returns uuid
language sql as $$ select id from public.roles where tenant_id = p_tenant and is_built_in and base_key = p_key $$;

create function pg_temp.named_role(p_tenant uuid, p_name text) returns uuid
language sql as $$ select id from public.roles where tenant_id = p_tenant and name = p_name $$;

create function pg_temp.staff_args(p_username text, p_role uuid, p_branches uuid[])
returns jsonb language sql as $$
  select jsonb_build_object('full_name', 'Test ' || p_username, 'username', p_username, 'mobile', '9811122233',
                            'email', p_username || '@test.invalid',
                            'role_id', p_role, 'branch_ids', to_jsonb(p_branches))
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

create function pg_temp.read_as_session(p_session uuid, p_sql text) returns jsonb
language plpgsql as $$
declare v text;
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', (select user_id from app_auth.sessions where session_id = p_session),
                      'role', 'authenticated', 'session_id', p_session)::text, true);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return to_jsonb(v);
end;
$$;

create function pg_temp.export(p_user uuid, p_key text) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  perform public.report_export_log(v_session, '198.51.100.80'::inet, p_key, '{}'::jsonb);
  perform set_config('role', 'none', true);
  return 'ok';
exception when others then
  perform set_config('role', 'none', true);
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
end;
$$;

create temp table s as
select pg_temp.session_of(:a_owner) as owner, pg_temp.session_of(:a_manager) as manager,
       pg_temp.session_of(:b_owner) as b_owner;
select set_config('request.jwt.claims', '', true);
grant select on s to authenticated;

-- ===========================================================================
-- 1. Schema and defaults
-- ===========================================================================
select has_column('public', 'roles', 'description', 'roles have an optional description (6.3)');
select is((select count(*) from public.permission_keys where key in (
  'insights.report_points', 'insights.report_points_export', 'insights.report_vouchers',
  'insights.report_vouchers_export', 'insights.report_campaigns', 'insights.report_campaigns_export')),
  6::bigint, 'one right per report and verb (6.1)');
select is(app.permission_scopes('loyalty.redeem_points'), array['full', 'own'],
  'Redeem points may be limited to own jobs (the Field Staff default holds it that way)');
select ok(exists (select 1 from app.default_role_grants() where base_key = 'branch_manager' and permission_key = 'earnings.mark_settled'),
  'new companies: Branch Manager may mark staff pay settled (DL-2953)');
select is((select count(*) from public.roles r join public.role_permissions rp on rp.role_id = r.id
           where r.is_built_in and r.base_key = 'branch_manager' and rp.permission_key = 'earnings.mark_settled' and rp.is_granted),
          (select count(*) from public.roles r where r.is_built_in and r.base_key = 'branch_manager'),
  'existing companies: every built-in Branch Manager role got it too');
select is((select count(*) from public.role_permissions rp join public.roles r on r.id = rp.role_id
           where r.tenant_id = :tenant_a and r.base_key = 'owner' and rp.permission_key like 'insights.report\_%'),
  6::bigint, 'the Owner role lists the new report rights');
select is((select count(*) from public.role_permissions rp join public.roles r on r.id = rp.role_id
           where r.base_key in ('branch_manager', 'receptionist', 'cashier', 'verifier', 'field_staff')
             and rp.permission_key like 'insights.report\_%'),
  0::bigint, 'no other role gets them: "View reports" already covers every report for those who hold it');
select ok(not has_function_privilege('anon', 'app.report_scope_for(text, uuid)', 'execute'), 'report check closed to visitors');
select ok(not has_function_privilege('anon', 'app.report_may_export(text)', 'execute'), 'download check closed to visitors');

-- ===========================================================================
-- 2. New role and description (6.3)
-- ===========================================================================
select is(pg_temp.door((select owner from s), 'save_role', jsonb_build_object(
  'name', 'Points clerk', 'description', 'Sees the points report only',
  'permissions', jsonb_build_object('insights.report_points', 'full', 'customers.view', 'full'))),
  'ok', 'the Owner creates a role in one save (no role id)');
select is((select description from public.roles where tenant_id = :tenant_a and name = 'Points clerk'),
  'Sees the points report only', 'its description is kept');
select is((select string_agg(permission_key || ':' || scope, ',' order by permission_key) from public.role_permissions
           where role_id = pg_temp.named_role(:tenant_a, 'Points clerk') and is_granted),
  'customers.view:full,insights.report_points:full', 'with exactly the rights given');
select ok((select not is_built_in and is_active and base_key is null from public.roles
           where tenant_id = :tenant_a and name = 'Points clerk'), 'a new role is a custom, active role');
select is(pg_temp.door((select owner from s), 'save_role', jsonb_build_object('name', 'points CLERK', 'permissions', '{}'::jsonb)),
  'name_taken', 'role names stay unique, ignoring capitals');
select is(pg_temp.door((select owner from s), 'save_role', jsonb_build_object('name', 'Long words', 'description', repeat('x', 301), 'permissions', '{}'::jsonb)),
  'value_invalid', 'a description longer than 300 characters is refused');
select is(pg_temp.door((select owner from s), 'save_role', jsonb_build_object('name', 'Bad key', 'permissions', '{"insights.report_nothing":"full"}'::jsonb)),
  'permission_invalid', 'a right that is not in the list is refused');
select is(pg_temp.door((select manager from s), 'save_role', jsonb_build_object('name', 'Manager made', 'permissions', '{}'::jsonb)),
  'not_allowed', 'only the Owner creates roles');
select is(pg_temp.door((select b_owner from s), 'save_role', jsonb_build_object(
  'role_id', pg_temp.named_role(:tenant_a, 'Points clerk'), 'name', 'Hijack', 'permissions', '{}'::jsonb)),
  'role_invalid', 'another company''s Owner cannot change this role');
select is(pg_temp.door((select owner from s), 'save_role', jsonb_build_object(
  'role_id', pg_temp.named_role(:tenant_a, 'Points clerk'), 'name', 'Points clerk', 'description', null,
  'permissions', '{"insights.report_points":"full"}'::jsonb)),
  'ok', 'the Owner edits the role');
select ok((select description is null and updated_at is not null from public.roles where id = pg_temp.named_role(:tenant_a, 'Points clerk')),
  'the description can be cleared, and the save stamps the role (clears "New" badges)');
select is(pg_temp.door((select owner from s), 'save_role', jsonb_build_object(
  'role_id', pg_temp.role_id(:tenant_a, 'cashier'), 'name', 'Cashier', 'permissions', '{}'::jsonb)),
  'role_built_in', 'built-in roles still cannot be changed');

-- A copy of Field Staff can now be saved (its "Redeem points" is limited to own jobs).
select is(pg_temp.door((select owner from s), 'copy_role', jsonb_build_object(
  'source_role_id', pg_temp.role_id(:tenant_a, 'field_staff'), 'name', 'Field copy')), 'ok', 'the Owner copies Field Staff');
select is(pg_temp.door((select owner from s), 'save_role', jsonb_build_object(
  'role_id', pg_temp.named_role(:tenant_a, 'Field copy'), 'name', 'Field copy',
  'permissions', (select jsonb_object_agg(permission_key, scope) from public.role_permissions
                  where role_id = pg_temp.named_role(:tenant_a, 'Field copy') and is_granted))),
  'ok', 'and saves the copy unchanged (it failed before: own-jobs redeem was not allowed)');

-- ===========================================================================
-- 3. Strict no-escalation (6.5)
-- ===========================================================================
-- Custom roles: one inside the manager's rights, one with a right the manager lacks.
select is(pg_temp.door((select owner from s), 'save_role', jsonb_build_object('name', 'Front desk lite',
  'permissions', '{"jobs.view_queue":"full","customers.view":"full","loyalty.redeem_points":"own"}'::jsonb)), 'ok', 'setup: a small role');
select is(pg_temp.door((select owner from s), 'save_role', jsonb_build_object('name', 'Pay rules clerk',
  'permissions', '{"jobs.view_queue":"full","earnings.manage_rules":"full"}'::jsonb)), 'ok', 'setup: a role with a right managers lack');

select is(pg_temp.door((select manager from s), 'save_staff',
  pg_temp.staff_args('grid.lite', pg_temp.named_role(:tenant_a, 'Front desk lite'), array[:a_branch_parent::uuid])),
  'ok', 'a manager gives a role made only of rights they hold (an own-jobs limit is inside their full right)');
select is(pg_temp.door((select manager from s), 'save_staff',
  pg_temp.staff_args('grid.rules', pg_temp.named_role(:tenant_a, 'Pay rules clerk'), array[:a_branch_parent::uuid])),
  'role_not_assignable', 'a manager cannot give a role with a right they do not hold');
select is(pg_temp.door((select manager from s), 'save_staff',
  pg_temp.staff_args('grid.points', pg_temp.named_role(:tenant_a, 'Points clerk'), array[:a_branch_parent::uuid])),
  'role_not_assignable', 'nor a role with a single-report right they do not hold themselves');
select is(pg_temp.door((select manager from s), 'save_staff',
  pg_temp.staff_args('grid.cashier', pg_temp.role_id(:tenant_a, 'cashier'), array[:a_branch_parent::uuid])),
  'ok', 'a manager still gives the Cashier role (they now hold every Cashier right, DL-2953)');
select is(pg_temp.door((select manager from s), 'save_staff',
  pg_temp.staff_args('grid.field', pg_temp.role_id(:tenant_a, 'field_staff'), array[:a_branch_parent::uuid])),
  'ok', 'and Field Staff');

-- The built-in staff role exception is gone: a manager without "Mark settled" cannot give Cashier.
update public.role_permissions set is_granted = false
where role_id = pg_temp.role_id(:tenant_a, 'branch_manager') and permission_key = 'earnings.mark_settled';
select is(pg_temp.door((select manager from s), 'save_staff',
  pg_temp.staff_args('grid.cashier2', pg_temp.role_id(:tenant_a, 'cashier'), array[:a_branch_parent::uuid])),
  'role_not_assignable', 'without a right the Cashier role holds, a manager cannot give it, built-in or not');
select is(pg_temp.door((select manager from s), 'save_staff', jsonb_build_object('staff_id', :a_cashier,
  'full_name', 'Changed', 'role_id', pg_temp.role_id(:tenant_a, 'cashier'), 'branch_ids', jsonb_build_array(:a_branch_parent::uuid))),
  'not_allowed', 'nor manage someone who has it');
update public.role_permissions set is_granted = true
where role_id = pg_temp.role_id(:tenant_a, 'branch_manager') and permission_key = 'earnings.mark_settled';

select pg_temp.login_as(:a_manager);
select ok(not app.role_assignable_by_caller(pg_temp.role_id(:tenant_a, 'branch_manager')), 'elevated roles stay Owner-only');
select ok(not app.role_assignable_by_caller(pg_temp.role_id(:tenant_b, 'field_staff')), 'another company''s role is never assignable');
select ok(not app.role_assignable_by_caller(null), 'no role, no answer');
select pg_temp.login_as(:a_owner);
select ok(app.role_assignable_by_caller(pg_temp.named_role(:tenant_a, 'Pay rules clerk')), 'the Owner gives any role of the company');
select set_config('request.jwt.claims', '', true);

-- ===========================================================================
-- 4. One right per report (6.1, 6.3 reports section)
-- ===========================================================================
-- The receptionist becomes a Points clerk.
update public.staff_profiles set role_id = pg_temp.named_role(:tenant_a, 'Points clerk') where id = :a_reception;
select isnt(pg_temp.read_as(:a_reception, 'select public.report_points(null, null, null)'), null,
  'the points report opens with its own right');
select is(pg_temp.read_as(:a_reception, 'select public.report_vouchers(null, null, null)'), null,
  'the offers report does not');
select is((pg_temp.read_as(:a_reception, 'select public.report_points(null, null, null)') ->> 'can_export')::boolean, false,
  'viewing a report is not downloading it');
select is(pg_temp.export(:a_reception, 'points'), 'not_allowed', 'so the download door refuses');
insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
values (:tenant_a, pg_temp.named_role(:tenant_a, 'Points clerk'), 'insights.report_points_export', 'full');
select is(pg_temp.export(:a_reception, 'points'), 'ok', 'with the report''s download right it downloads');
select is(pg_temp.export(:a_reception, 'vouchers'), 'not_allowed', 'but only that report');
select is(pg_temp.export(:a_manager, 'campaigns'), 'not_allowed',
  'the master switch is two parts: "View reports" alone (the manager) does not download');

-- A download right without the view right does not download (the report must be viewable too).
update public.role_permissions set is_granted = false
where role_id = pg_temp.named_role(:tenant_a, 'Points clerk') and permission_key = 'insights.report_points';
select is(pg_temp.export(:a_reception, 'points'), 'not_allowed', 'downloading needs the view right as well');
select is(pg_temp.export(:a_owner, null), 'value_invalid', 'the download log refuses a missing report name');
select is(pg_temp.export(:a_owner, 'payroll'), 'value_invalid', 'and an unknown one');

-- ===========================================================================
-- 5. AI connector sessions (they never act as the Owner for roles or reports)
-- ===========================================================================
select pg_temp.login_as(:a_owner);
update app_auth.sessions set is_ai_connector = true
where session_id = (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
create temp table ai as select (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid as sid;
select set_config('request.jwt.claims', '', true);
select is(pg_temp.door((select sid from ai), 'save_role', jsonb_build_object('name', 'Made by AI', 'permissions', '{}'::jsonb)),
  'not_allowed', 'an AI connector session cannot create roles');
select ok(not exists (select 1 from public.roles where name = 'Made by AI'), 'and no role was made');
select is((select pg_temp.read_as_session((select sid from ai), 'select app.report_scope_for(''points'', null)::text')), null,
  'nor open a report through a single-report right');

select * from finish();
rollback;
