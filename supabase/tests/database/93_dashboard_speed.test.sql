-- Dashboard: speed at realistic counts (review rule: 20,000 jobs). The dashboard answers in under
-- half a second for the Owner, a branch manager and a view-only person, on today and on a past day,
-- with 20,000 jobs and 20,000 invoice rows in one company. Same load as 89.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set ws_iv '''d1a00000-0000-4000-8000-000000000003'''

create function pg_temp.stage(p_ws uuid, p_tag text) returns uuid
language sql as $$ select id from public.workspace_stages where workspace_id = p_ws and tag = p_tag $$;

-- Fastest of three runs, in milliseconds, as a signed-in user.
create function pg_temp.ms_as(p_user uuid, p_sql text) returns numeric
language plpgsql as $$
declare t0 timestamptz; v_best numeric := 1e9; i integer;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  for i in 1..3 loop
    t0 := clock_timestamp();
    execute p_sql;
    v_best := least(v_best, extract(epoch from clock_timestamp() - t0) * 1000);
  end loop;
  perform set_config('role', 'none', true);
  return round(v_best, 1);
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

-- ======================================================================== the load
-- 20,000 jobs over three workspaces and two branches: 300 open (new, ready, out now), 100 of the
-- rest completed today, the others completed over the last 200 days.
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, order_source,
                         requested_on, needs_text, stage_id, stage_changed_at, started_at, driver_staff_id,
                         completed_at, completed_by, first_entry_by, created_by, created_at)
select :tenant_a,
       case when g % 5 = 0 and w.id = :ws_ls then :a_branch_child::uuid else :a_branch_parent::uuid end,
       w.id, w.job_number_prefix || '-' || lpad((800000 + g)::text, 6, '0'),
       'd1d00000-0000-4000-8000-000000000001', 'd1d10000-0000-4000-8000-000000000001', 'phone',
       case when g <= 400 then app.tenant_today(:tenant_a) else app.tenant_today(:tenant_a) - (g / 100) end,
       'Speed test job',
       pg_temp.stage(w.id, case when g <= 100 then 'new' when g <= 200 then 'ready' when g <= 300 then 'in_progress'
                                else 'completed' end),
       now() - make_interval(mins => g),
       case when g between 201 and 300 then now() - make_interval(mins => g) end,
       case when g between 201 and 300 then :a_field2::uuid end,
       -- never before today's midnight in the company's time zone, so a run just after midnight
       -- still has 100 jobs completed today
       case when g between 301 and 400 then greatest(now() - make_interval(secs => g),
                                                     app.tenant_today(:tenant_a)::timestamp at time zone 'Asia/Kolkata')
            when g > 400 then now() - make_interval(mins => g * 14) end,
       case when g > 300 then :a_owner::uuid end,
       :a_reception, :a_reception,
       now() - make_interval(mins => g * 14 + 30)
from generate_series(1, 20000) g
join public.workspaces w on w.id = (array[:ws_pd, :ws_ls, :ws_iv]::uuid[])[1 + g % 3];

create temp table load_jobs as
select j.id, j.branch_id, j.created_at, j.started_at, row_number() over (order by j.job_number) as n
from public.jobs j where j.tenant_id = :tenant_a and j.needs_text = 'Speed test job';

insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
select :tenant_a, l.id, :a_field2, 'assigned', :a_manager from load_jobs l where l.n <= 3000;

insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount,
                                 business_date, request_key, created_by, created_at)
select :tenant_a, l.branch_id, l.id, l.id, 'invoice', 'S-' || l.n, 100 + l.n % 900,
       (l.created_at at time zone 'Asia/Kolkata')::date, gen_random_uuid(), :a_reception, l.created_at
from load_jobs l;

insert into public.location_points (tenant_id, job_id, branch_id, staff_id, is_latest, latitude, longitude, recorded_at)
select :tenant_a, l.id, l.branch_id, :a_field2, true, 11.25 + l.n / 10000.0, 75.78, now()
from load_jobs l where l.started_at is not null;

analyze public.jobs;
analyze public.job_assignments;
analyze public.invoice_rows;
analyze public.location_points;

select cmp_ok((select count(*) from public.jobs where tenant_id = :tenant_a), '>=', 20000::bigint, 'the load holds 20,000 jobs');

-- A view-only dashboard person over all locations.
insert into public.roles (id, tenant_id, name) values ('d1e00000-0000-4000-8000-0000000000d9', :tenant_a, 'Speed viewer');
insert into public.role_permissions (tenant_id, role_id, permission_key, scope) values
  (:tenant_a, 'd1e00000-0000-4000-8000-0000000000d9', 'insights.view_dashboard', 'full'),
  (:tenant_a, 'd1e00000-0000-4000-8000-0000000000d9', 'insights.compare_branches', 'full'),
  (:tenant_a, 'd1e00000-0000-4000-8000-0000000000d9', 'access.all_branches', 'full');
insert into public.staff_profiles (id, tenant_id, full_name, username, mobile, role_id)
values ('d1c00000-0000-4000-8000-0000000000d9', :tenant_a, 'Speed Viewer', 'demo.speedviewer', '9000000099',
        'd1e00000-0000-4000-8000-0000000000d9');
insert into auth.users (id, email) values ('d1c00000-0000-4000-8000-0000000000d9', 'speedviewer@test.invalid');
update public.staff_profiles set user_id = id where id = 'd1c00000-0000-4000-8000-0000000000d9';

-- ======================================================================== the timings
create temp table speed (who text, what text, ms numeric);
insert into speed
select 'owner', 'all locations, today', pg_temp.ms_as(:a_owner, 'select public.dashboard_day(null, null)')
union all select 'owner', 'one branch, today', pg_temp.ms_as(:a_owner, format('select public.dashboard_day(null, %L)', :a_branch_parent))
union all select 'owner', 'one branch, 30 days ago',
  pg_temp.ms_as(:a_owner, format('select public.dashboard_day(%L, %L)', app.tenant_today(:tenant_a) - 30, :a_branch_parent))
union all select 'branch manager', 'today', pg_temp.ms_as(:a_manager, 'select public.dashboard_day(null, null)')
union all select 'view-only person', 'all locations, today',
  pg_temp.ms_as('d1c00000-0000-4000-8000-0000000000d9', 'select public.dashboard_day(null, null)')
union all select 'view-only person', 'all locations, 100 days ago',
  pg_temp.ms_as('d1c00000-0000-4000-8000-0000000000d9', format('select public.dashboard_day(%L, null)', app.tenant_today(:tenant_a) - 100));

select diag(who || ', ' || what || ': ' || ms || ' ms') from speed order by who, what;
select is((select string_agg(who || ' ' || what || ' ' || ms || ' ms', '; ') from speed where ms >= 500), null,
  'with 20,000 jobs the dashboard answers in under half a second');

-- The numbers are right at this size, too: today's completed jobs and their sales match the Today board.
create temp table big as
select pg_temp.read_as(:a_owner, format('select public.dashboard_day(null, %L)', :a_branch_parent)) as d,
       pg_temp.read_as(:a_owner, format('select public.today_board(%L)', :a_branch_parent)) as b,
       pg_temp.read_as(:a_owner, 'select public.dashboard_day(null, null)') as a;
select is((select sum((w ->> 'sales')::numeric) from big, jsonb_array_elements(big.d -> 'groups') g,
                                                     jsonb_array_elements(g -> 'workspaces') w),
          (select (b -> 'sales' ->> 'total')::numeric from big), 'at 20,000 jobs the sales equal the Today board''s');
select cmp_ok((select sum((g -> 'totals' ->> 'completed')::numeric) from big, jsonb_array_elements(big.a -> 'groups') g),
  '>=', 100::numeric, 'the 100 jobs completed today are counted over all locations');
select cmp_ok((select jsonb_array_length(d -> 'services') from big), '>=', 100, 'the day''s services are listed');

select * from finish();
rollback;
