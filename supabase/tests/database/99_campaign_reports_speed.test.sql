-- Campaign reports (points, vouchers, campaigns): speed at realistic counts (review rule: 20,000
-- jobs). Each report answers in under a second for the Owner, a branch manager and a view-only
-- reports person, on the default 30 days and on a full year, with 20,000 jobs, 20,000 invoice rows,
-- 30,000 points entries, 8,000 voucher uses, 4,000 leads and 1,500 referrals in one company.
begin;
\ir _fixtures.psql
-- Locations of different types are never added up (99_m5_review.test.sql). The sums over locations
-- below are over locations of one type.
update public.branches b set type_label = (select min(x.type_label) from public.branches x where x.tenant_id = b.tenant_id)
where b.tenant_id in (:tenant_a, :tenant_b);

select no_plan();

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set ws_iv '''d1a00000-0000-4000-8000-000000000003'''
\set a_viewer '''d1c00000-0000-4000-8000-0000000000c1'''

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
       case when g between 301 and 400 then now() - make_interval(secs => g)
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

-- Points: 30,000 entries over 600 customers (earned at Completed with an expiry, some used or expired).
insert into public.customers (tenant_id, mobile, name)
select :tenant_a, '98' || lpad((20000000 + g)::text, 8, '0'), 'Speed customer ' || g from generate_series(1, 1500) g;
create temp table load_cust as
select c.id, row_number() over (order by c.mobile) as n from public.customers c where c.tenant_id = :tenant_a and c.name like 'Speed customer %';

insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, expires_on, job_id, business_date, request_key, created_by, created_at)
select :tenant_a, l.branch_id, (select id from load_cust where n = 1 + l.n % 600), 'earn', 10 + l.n % 90,
       app.tenant_today(:tenant_a) + 365 - (l.n % 400)::int, l.id, app.tenant_today(:tenant_a) - (l.n % 400)::int, gen_random_uuid(),
       :a_owner, now() - make_interval(days => (l.n % 400)::int)
from load_jobs l where l.n <= 20000;
insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, batch_id, business_date, request_key, created_by)
select :tenant_a, b.branch_id, b.customer_id, 'expire', 1 + b.points / 10, b.id, app.tenant_today(:tenant_a) - (row_number() over () % 30)::int,
       gen_random_uuid(), :a_owner
from public.point_entries b where b.tenant_id = :tenant_a and b.entry_kind = 'earn' and b.batch_id is null
  and b.id in (select id from public.point_entries where tenant_id = :tenant_a and entry_kind = 'earn' limit 10000);

-- Vouchers: 40 offers, 8,000 uses (10 percent released).
insert into public.vouchers (tenant_id, name, kind, value_amount, workspace_ids, branch_ids, how_applied, valid_from, valid_to, apply_role_ids, created_by)
select :tenant_a, 'Speed offer ' || g, 'flat_off', 20, array[:ws_pd::uuid], array[:a_branch_parent::uuid, :a_branch_child::uuid], 'staff_picks',
       now() - interval '400 days', now() + interval '60 days', array[(select role_id from public.staff_profiles where id = :a_owner)], :a_owner
from generate_series(1, 40) g;
create temp table load_v as select id, row_number() over (order by name) as n from public.vouchers where tenant_id = :tenant_a and name like 'Speed offer %';
select set_config('app.voucher_writer', 'on', true);
insert into public.voucher_uses (id, tenant_id, branch_id, voucher_id, job_id, customer_id, entry_kind, discount_amount, request_key, created_by, created_at)
select gen_random_uuid(), :tenant_a, l.branch_id, (select id from load_v where n = 1 + l.n % 40), l.id,
       'd1d00000-0000-4000-8000-000000000001', 'use', 10 + l.n % 40, gen_random_uuid(), :a_owner, now() - make_interval(days => (l.n % 380)::int)
from load_jobs l where l.n <= 8000;
insert into public.voucher_uses (tenant_id, branch_id, voucher_id, job_id, customer_id, entry_kind, discount_amount, releases_use_id, reason, request_key, created_by)
select :tenant_a, u.branch_id, u.voucher_id, u.job_id, u.customer_id, 'release', u.discount_amount, u.id, 'Speed release', gen_random_uuid(), :a_owner
from public.voucher_uses u where u.tenant_id = :tenant_a and u.entry_kind = 'use' and u.discount_amount % 10 = 0
  and u.job_id in (select id from load_jobs where n <= 800) limit 800;

-- Leads: 4,000 in 30 campaigns; 1,500 referrals.
insert into public.leads (tenant_id, branch_id, owner_staff_id, mobile, name, source, campaign_name, status, converted_job_id, converted_at, created_by, created_at)
select :tenant_a, :a_branch_parent, :a_owner, '97' || lpad((30000000 + g)::text, 8, '0'), 'Speed lead ' || g, 'campaign', 'Speed campaign ' || (g % 30),
       case when g % 5 = 0 then 'converted' else 'new' end,
       case when g % 5 = 0 then (select id from load_jobs where n = g) end, case when g % 5 = 0 then now() end, :a_owner,
       now() - make_interval(days => (g % 380)::int)
from generate_series(1, 4000) g;
insert into public.referrals (tenant_id, branch_id, new_customer_id, referrer_customer_id, first_job_id, created_by, created_at)
select :tenant_a, :a_branch_parent, c.id, 'd1d00000-0000-4000-8000-000000000002', (select id from load_jobs where n = 1000 + c.n), :a_owner,
       now() - make_interval(days => (c.n % 380)::int)
from load_cust c where c.n <= 1500;

analyze public.point_entries;
analyze public.voucher_uses;
analyze public.leads;
analyze public.referrals;
analyze public.customers;

select cmp_ok((select count(*) from public.jobs where tenant_id = :tenant_a), '>=', 20000::bigint, 'the load holds 20,000 jobs');
select cmp_ok((select count(*) from public.point_entries where tenant_id = :tenant_a), '>=', 20000::bigint, 'and over 20,000 points entries');

-- A reports person over all locations.
insert into public.roles (id, tenant_id, name) values ('d1e00000-0000-4000-8000-0000000000c1', :tenant_a, 'Speed report viewer');
insert into public.role_permissions (tenant_id, role_id, permission_key, scope) values
  (:tenant_a, 'd1e00000-0000-4000-8000-0000000000c1', 'insights.view_reports', 'full'),
  (:tenant_a, 'd1e00000-0000-4000-8000-0000000000c1', 'access.all_branches', 'full');
insert into public.staff_profiles (id, tenant_id, full_name, username, mobile, role_id)
values (:a_viewer, :tenant_a, 'Speed Report Viewer', 'demo.speedrep', '9000000098', 'd1e00000-0000-4000-8000-0000000000c1');
insert into auth.users (id, email) values (:a_viewer, 'speedrep@test.invalid');
update public.staff_profiles set user_id = id where id = :a_viewer;

-- ======================================================================== the timings
create temp table speed (who text, what text, ms numeric);
insert into speed
select u.who, r.what, pg_temp.ms_as(u.id, format(r.sql, null, null, null))
from (values ('owner', :a_owner::uuid), ('branch manager', :a_manager::uuid), ('report viewer', :a_viewer::uuid)) u(who, id)
cross join (values
  ('points, 30 days', 'select public.report_points(%L, %L, %L, null)'),
  ('vouchers, 30 days', 'select public.report_vouchers(%L, %L, %L, null)'),
  ('campaigns, 30 days', 'select public.report_campaigns(%L, %L, %L, null)')) r(what, sql);
insert into speed
select 'owner', r.what, pg_temp.ms_as(:a_owner, format(r.sql, app.tenant_today(:tenant_a) - 364, app.tenant_today(:tenant_a), null))
from (values
  ('points, a full year', 'select public.report_points(%L, %L, %L, null)'),
  ('vouchers, a full year', 'select public.report_vouchers(%L, %L, %L, null)'),
  ('campaigns, a full year', 'select public.report_campaigns(%L, %L, %L, null)')) r(what, sql);
insert into speed
select 'owner', 'points, one branch, a full year',
  pg_temp.ms_as(:a_owner, format('select public.report_points(%L, %L, %L, null)', app.tenant_today(:tenant_a) - 364, app.tenant_today(:tenant_a), :a_branch_parent));

select diag(who || ', ' || what || ': ' || ms || ' ms') from speed order by who, what;
select is((select string_agg(who || ' ' || what || ' ' || ms || ' ms', '; ') from speed where ms >= 1000), null,
  'with 20,000 jobs every report answers in under a second');

-- The numbers are right at this size, too.
select is((pg_temp.read_as(:a_owner, format('select public.report_points(%L, %L, null, null)', app.tenant_today(:tenant_a) - 364, app.tenant_today(:tenant_a)))
           -> 'totals' ->> 'balance')::numeric,
          (select sum(signed_points) from public.point_entries where tenant_id = :tenant_a and business_date <= app.tenant_today(:tenant_a)),
          'at this size the balance equals the sum of every entry');
select is((pg_temp.read_as(:a_owner, format('select public.report_campaigns(%L, %L, null, null)', app.tenant_today(:tenant_a) - 364, app.tenant_today(:tenant_a)))
           -> 'lead_campaigns' -> 'totals' ->> 'leads')::int,
          (select count(*)::int from public.leads where tenant_id = :tenant_a and campaign_name is not null
             and created_at >= (app.tenant_today(:tenant_a) - 364)::timestamp at time zone 'Asia/Kolkata'),
          'and the lead campaigns count every lead of the year');

select * from finish();
rollback;
