-- Standard 6.1 (permission catalogue from code, per-report keys) and 6.5 (no privilege escalation).
-- Thread B of the standard 6.1 build, DL-3200..3209, cards TC-P10M2-01..03.
begin;
\ir _fixtures.psql

select plan(30);

\set r_points '''d1e00000-0000-4000-8000-0000000003b1'''
\set r_pexport '''d1e00000-0000-4000-8000-0000000003b2'''
\set r_both '''d1e00000-0000-4000-8000-0000000003b3'''
\set r_mgr '''d1e00000-0000-4000-8000-0000000003b4'''
\set u_points '''d1c00000-0000-4000-8000-0000000003c1'''
\set u_pexport '''d1c00000-0000-4000-8000-0000000003c2'''
\set u_both '''d1c00000-0000-4000-8000-0000000003c3'''
\set u_mgr '''d1c00000-0000-4000-8000-0000000003c4'''

-- ======================================================================== drift: database = code
create temp table before_keys as select key, module, sort_order, app.permission_scopes(key) as scopes from public.permission_keys;
create temp table before_rp as select count(*) as n from public.role_permissions;
\ir ../../catalogue/permission_keys.sql
select is_empty($$ select key, module, sort_order, app.permission_scopes(key) from public.permission_keys
                   except select * from before_keys $$,
  'loading the code catalogue again adds or changes no key (the database already matches the code)');
select is_empty($$ select * from before_keys
                   except select key, module, sort_order, app.permission_scopes(key) from public.permission_keys $$,
  'and removes none: every key in the database is in the code catalogue');
select is((select count(*) from public.role_permissions), (select n from before_rp), 'and no role loses an assignment');
select is(app.permission_scopes('loyalty.redeem_points'), array['full', 'own'],
  'Redeem points may be given for own jobs, as the built-in Field Staff role has it (DL-3203)');
select throws_ok($$ insert into public.permission_keys (key, module) values ('reports.points', 'jobs') $$, '23514', null,
  'a key must sit in its own module');
select lives_ok($$ insert into public.permission_keys (key, module) values ('reports.zz_test.view', 'reports') $$,
  'report keys have three parts: reports.<report>.<verb>');

-- ======================================================================== per-report access
insert into public.roles (id, tenant_id, name) values
  (:r_points, :tenant_a, 'Points report viewer'),
  (:r_pexport, :tenant_a, 'Points download only'),
  (:r_both, :tenant_a, 'Points report and download'),
  (:r_mgr, :tenant_a, 'Staff admin');
insert into public.role_permissions (tenant_id, role_id, permission_key, scope) values
  (:tenant_a, :r_points, 'reports.points.view', 'full'),
  (:tenant_a, :r_pexport, 'reports.points.export', 'full'),
  (:tenant_a, :r_both, 'reports.points.view', 'full'),
  (:tenant_a, :r_both, 'reports.points.export', 'full'),
  (:tenant_a, :r_mgr, 'access.manage_staff', 'full'),
  (:tenant_a, :r_mgr, 'customers.view', 'full'),
  (:tenant_a, :r_mgr, 'jobs.view_queue', 'full');
insert into public.staff_profiles (id, tenant_id, full_name, username, mobile, role_id) values
  (:u_points, :tenant_a, 'Points Viewer', 'demo.ptsview', '9000000391', :r_points),
  (:u_pexport, :tenant_a, 'Points Exporter', 'demo.ptsexport', '9000000392', :r_pexport),
  (:u_both, :tenant_a, 'Points Both', 'demo.ptsboth', '9000000393', :r_both),
  (:u_mgr, :tenant_a, 'Staff Admin', 'demo.staffadm', '9000000394', :r_mgr);
insert into public.staff_branches (tenant_id, staff_id, branch_id)
select :tenant_a, s, :a_branch_parent from unnest(array[:u_points, :u_pexport, :u_both, :u_mgr]::uuid[]) s;
insert into auth.users (id, email) values (:u_points, 'ptsview@test.invalid'), (:u_pexport, 'ptsexport@test.invalid'),
  (:u_both, 'ptsboth@test.invalid'), (:u_mgr, 'staffadm@test.invalid');
update public.staff_profiles set user_id = id where id in (:u_points, :u_pexport, :u_both, :u_mgr);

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
create function pg_temp.ask(p_user uuid, p_sql text) returns boolean
language plpgsql as $$
declare v boolean;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;
create function pg_temp.door(p_user uuid, p_key text) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  perform public.report_export_log(v_session, '198.51.100.81'::inet, p_key, '{}'::jsonb);
  perform set_config('role', 'none', true);
  return 'ok';
exception when others then
  perform set_config('role', 'none', true);
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
end;
$$;

select isnt(pg_temp.read_as(:u_points, 'select public.report_points(null, null, null, null)'), null,
  'a role with only the points report''s View opens the points report');
select is(pg_temp.read_as(:u_points, 'select public.report_vouchers(null, null, null, null)'), null,
  'but not the voucher report');
select is(pg_temp.read_as(:u_points, 'select public.report_campaigns(null, null, null, null)'), null,
  'nor the campaign report');
select is(pg_temp.read_as(:u_points, 'select public.report_points(null, null, null, null)') -> 'can_export', 'false'::jsonb,
  'it may not download the points report');
select is(pg_temp.door(:u_points, 'points'), 'not_allowed', 'and the download door refuses it');
select is(pg_temp.read_as(:u_pexport, 'select public.report_points(null, null, null, null)'), null,
  'a Download key alone, without View, opens nothing');
select is(pg_temp.door(:u_pexport, 'points'), 'not_allowed', 'and downloads nothing');
select is(pg_temp.read_as(:u_both, 'select public.report_points(null, null, null, null)') -> 'can_export', 'true'::jsonb,
  'View and Download of the points report: the screen offers the download');
select is(pg_temp.door(:u_both, 'points'), 'ok', 'and the door logs it');
select is(pg_temp.door(:u_both, 'vouchers'), 'not_allowed', 'but not the voucher report');
select is(pg_temp.door(:a_owner, null), 'value_invalid', 'a missing report key is refused before anything else');
select is(pg_temp.door(:a_owner, 'salary'), 'value_invalid', 'and an unknown one');
select isnt(pg_temp.read_as(:a_manager, 'select public.report_vouchers(null, null, null, null)'), null,
  'View reports (Full access to all reports) still opens every report for the Branch Manager');
select is(pg_temp.read_as(:a_manager, 'select public.report_points(null, null, null, null)') -> 'can_export', 'false'::jsonb,
  'and the Branch Manager still may not download (no Download data by default)');
select is(pg_temp.door(:a_owner, 'campaigns'), 'ok', 'the Owner downloads any report');
select ok(not has_function_privilege('anon', 'app.report_scope_for(text, uuid)', 'execute')
          and not has_function_privilege('anon', 'app.report_may_export(text)', 'execute'),
  'the new report helpers are closed to signed-out visitors');
-- §22 (main's 20261213100000): an AI app now acts with the person's own permissions, so the old
-- per-key AI filter is gone; the catalogue carries the two AI Assistant keys instead of the old one.
select ok((select count(*) from public.permission_keys where key in ('ai_assistant.view', 'ai_assistant.manage')) = 2
          and not exists (select 1 from public.permission_keys where key = 'access.use_ai_connector'),
  'the catalogue keeps the AI Assistant keys (§22.4) and not the replaced access.use_ai_connector');

-- ======================================================================== standard 6.5
select ok(pg_temp.ask(:a_manager, format('select app.role_assignable_by_caller(%L)',
            (select id from public.roles where tenant_id = :tenant_a and base_key = 'cashier'))),
  'the Branch Manager may give the Cashier role (holds Mark incentives settled now, DL-3206)');
select ok(pg_temp.ask(:a_manager, format('select app.role_assignable_by_caller(%L)',
            (select id from public.roles where tenant_id = :tenant_a and base_key = 'receptionist'))),
  'and the Receptionist role');
select ok(not pg_temp.ask(:u_mgr, format('select app.role_assignable_by_caller(%L)',
            (select id from public.roles where tenant_id = :tenant_a and base_key = 'receptionist'))),
  'a staff admin without the Receptionist''s rights may not give that built-in role (no default-rights exception, DL-3205)');
select ok(not pg_temp.ask(:u_mgr, format('select app.role_assignable_by_caller(%L)',
            (select id from public.roles where tenant_id = :tenant_a and base_key = 'field_staff'))),
  'nor the Field Staff role');
select ok(pg_temp.ask(:u_mgr, format('select app.role_assignable_by_caller(%L)', :r_points)) is false,
  'nor a custom role holding a report key the admin lacks');
select ok(not exists (
  select 1 from app.default_role_grants() g
  where g.base_key in ('receptionist', 'cashier', 'verifier', 'field_staff')
    and not exists (select 1 from app.default_role_grants() m
                    where m.base_key = 'branch_manager' and m.permission_key = g.permission_key
                      and app.scope_covers(m.scope, g.scope))),
  'every built-in role below Branch Manager stays within the Branch Manager''s own rights');
select is((select count(*)::int from public.roles r
           where r.is_built_in and r.base_key = 'branch_manager'
             and not exists (select 1 from public.role_permissions rp where rp.role_id = r.id
                             and rp.permission_key = 'earnings.mark_settled' and rp.is_granted)), 0,
  'every company''s built-in Branch Manager holds Mark incentives settled');

select * from finish();
rollback;
