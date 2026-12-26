-- Standard 6.4 (per-location module exclusions): one person can lose an area of their role at one
-- location. Only removes access, never adds. Enforced by the location helpers every area uses.
-- Thread B of the standard 6.1 build, DL-3220..3229, cards TC-P10M4-01..03.
begin;
\ir _fixtures.psql

select plan(31);

\set r_two '''d1e00000-0000-4000-8000-0000000004b1'''
\set u_two '''d1c00000-0000-4000-8000-0000000004c1'''

create function pg_temp.door(p_session uuid, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform public.admin_action(p_session, '198.51.100.43'::inet, 'save_module_exclusions', p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
end;
$$;
create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;
create function pg_temp.read_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

-- A desk person at both locations of tenant A, with the queue and the cash views.
insert into public.roles (id, tenant_id, name) values (:r_two, :tenant_a, 'Two-site desk');
insert into public.role_permissions (tenant_id, role_id, permission_key, scope) values
  (:tenant_a, :r_two, 'jobs.view_queue', 'full'),
  (:tenant_a, :r_two, 'money.view_all_cash', 'full');
insert into public.staff_profiles (id, tenant_id, full_name, username, mobile, role_id) values
  (:u_two, :tenant_a, 'Two Site Desk', 'demo.twosite', '9000000491', :r_two);
insert into public.staff_branches (tenant_id, staff_id, branch_id) values
  (:tenant_a, :u_two, :a_branch_parent), (:tenant_a, :u_two, :a_branch_child);
insert into auth.users (id, email) values (:u_two, 'twosite@test.invalid');
update public.staff_profiles set user_id = id where id = :u_two;

create temp table s as
select pg_temp.session_of(:a_owner) as owner, pg_temp.session_of(:a_manager) as manager,
       pg_temp.session_of(:a_reception) as reception, pg_temp.session_of(:b_owner) as b_owner;
select set_config('request.jwt.claims', '', true);

create temp table jobs_before as
select count(*) as n from public.jobs where tenant_id = :tenant_a and branch_id = :a_branch_parent;

-- ======================================================================== catalogue areas
select is(app.permission_area('jobs.view_queue'), 'jobs', 'each permission belongs to an area (Jobs)');
select is(app.permission_area('reports.points.view'), 'insights', 'report keys belong to Insights');
select is(app.permission_area('access.manage_staff'), null, 'company-wide keys (staff, settings) have no area: never excluded');

-- ======================================================================== before
select is(pg_temp.read_as(:u_two, 'select cardinality(app.queue_branch_ids())'), '2',
  'with no exclusion the desk person sees the queue at both locations');
select is(pg_temp.read_as(:u_two, format('select count(*) from public.jobs where branch_id = %L', :a_branch_parent)),
  (select n::text from jobs_before), 'and every job at the clinic');

-- ======================================================================== exclude Jobs at the clinic
select is(pg_temp.door((select owner from s), jsonb_build_object('staff_id', :u_two,
  'exclusions', jsonb_build_array(jsonb_build_object('branch_id', :a_branch_parent, 'area', 'jobs')))), 'ok',
  'the Owner switches Jobs off for this person at the clinic');
select is(pg_temp.read_as(:u_two, 'select app.queue_branch_ids()::text'), format('{%s}', :a_branch_child),
  'the queue now covers only the other location');
select is(pg_temp.read_as(:u_two, format('select count(*) from public.jobs where branch_id = %L', :a_branch_parent)), '0',
  'the database hides every clinic job from them (row rule)');
select is(pg_temp.read_as(:u_two, format('select app.can_see_branch_for(%L, ''jobs'')', :a_branch_parent)), 'false',
  'the Jobs check at the clinic says no');
select is(pg_temp.read_as(:u_two, 'select cardinality(app.money_branch_ids())'), '2',
  'other areas are untouched: cash is still seen at both locations');
select is(pg_temp.read_as(:u_two, format('select app.can_see_branch(%L)', :a_branch_parent)), 'true',
  'and the person still belongs to the clinic');
select is(pg_temp.read_as(:u_two, format('select app.has_permission(%L)', 'jobs.view_queue')), 'true',
  'the role itself is unchanged: exclusions never edit the role');
select is(pg_temp.read_as(:u_two, 'select count(*) from public.staff_module_exclusions'), '1',
  'the person can read their own exclusion (not other people''s: only staff managers see those)');
select is(pg_temp.read_as(:b_owner, 'select count(*) from public.staff_module_exclusions'), '1',
  'the other company sees only its own row (its fixture), never this one');
select ok(exists (select 1 from public.activity_log where tenant_id = :tenant_a and record_type = 'staff_module_exclusions'),
  'the change is in the activity log');

-- ======================================================================== the Owner is never restricted
select is(pg_temp.door((select owner from s), jsonb_build_object('staff_id', :a_owner,
  'exclusions', jsonb_build_array(jsonb_build_object('branch_id', :a_branch_parent, 'area', 'jobs')))), 'ok',
  'a row for the Owner can be stored');
select is(pg_temp.read_as(:a_owner, format('select app.can_see_branch_for(%L, ''jobs'')', :a_branch_parent)), 'true',
  'but the Owner still sees everything (an exclusion never applies to the Owner)');

-- ======================================================================== refusals
select is(pg_temp.door((select owner from s), jsonb_build_object('staff_id', :u_two,
  'exclusions', jsonb_build_array(jsonb_build_object('branch_id', :a_branch_parent, 'area', 'staff')))), 'exclusion_invalid',
  'company-wide areas cannot be excluded');
select is(pg_temp.door((select owner from s), jsonb_build_object('staff_id', :a_reception,
  'exclusions', jsonb_build_array(jsonb_build_object('branch_id', :a_branch_child, 'area', 'jobs')))), 'exclusion_invalid',
  'only at the person''s own locations');
select is(pg_temp.door((select reception from s), jsonb_build_object('staff_id', :u_two, 'exclusions', '[]'::jsonb)),
  'not_allowed', 'someone without Manage staff may not change it');
select is(pg_temp.door((select manager from s), jsonb_build_object('staff_id', :a_manager, 'exclusions', '[]'::jsonb)),
  'own_profile', 'a manager may not change their own access');
select is(pg_temp.door((select b_owner from s), jsonb_build_object('staff_id', :u_two, 'exclusions', '[]'::jsonb)),
  'staff_invalid', 'another company''s Owner cannot reach this person');
select throws_ok(format($$ select pg_temp.read_as(%L, 'insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area) select tenant_id, staff_id, branch_id, ''money'' from public.staff_branches where staff_id = app.current_staff_id() limit 1 returning 1') $$,
  :u_two), '42501', null,
  'nobody writes the table directly: only the staff save does');
select set_config('role', 'none', true);

-- ======================================================================== manager within their locations
select is(pg_temp.door((select manager from s), jsonb_build_object('staff_id', :u_two,
  'exclusions', jsonb_build_array(jsonb_build_object('branch_id', :a_branch_parent, 'area', 'jobs'),
                                  jsonb_build_object('branch_id', :a_branch_child, 'area', 'money')))), 'ok',
  'the Branch Manager may set exclusions at locations they manage');
select is(pg_temp.read_as(:u_two, 'select cardinality(app.money_branch_ids())'), '1', 'cash is now hidden at the other location');

-- ======================================================================== switching back on
select is(pg_temp.door((select owner from s), jsonb_build_object('staff_id', :u_two, 'exclusions', '[]'::jsonb)), 'ok',
  'an empty list switches every area back on');
select is(pg_temp.read_as(:u_two, format('select count(*) from public.jobs where branch_id = %L', :a_branch_parent)),
  (select n::text from jobs_before), 'the clinic jobs are back');
select is((select count(*)::int from public.staff_module_exclusions where staff_id = :u_two and not is_active), 2,
  'switched-off rows are kept for history, never deleted');

-- ======================================================================== guards for later changes
-- home_branch_ids_for is the same rule without the single front desk (M4B, DL-5923); checked just below.
select ok((select bool_and(p.prosrc ~ '(visible|home)_branch_ids_for') from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'app' and p.proname in ('queue_branch_ids', 'money_branch_ids', 'money_close_branch_ids',
             'money_level2_branch_ids', 'money_dispatch_branch_ids', 'field_dispatch_branch_ids', 'field_manager_branch_ids',
             'earnings_branch_ids', 'dashboard_branch_ids', 'branch_ids_with')),
  'every area''s location helper still honours exclusions (keep visible_branch_ids_for in any redefinition)');
select ok((select bool_and(p.prosrc ~ 'excluded_branch_ids') from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'app' and p.proname in ('visible_branch_ids_for', 'home_branch_ids_for')),
  'and both of those rules leave out what is switched off for the person');
select ok((select p.prosrc like '%save_module_exclusions%' from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname = 'admin_action'),
  'the admin door still routes save_module_exclusions (keep it in any redefinition)');

select * from finish();
rollback;
