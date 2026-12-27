-- M5: 100,000 orders with bills and payments in one company (DL-5828). Every report's first page
-- answers inside the 8 seconds a signed-in request may take, with room to spare; a file of all
-- 100,000 orders is read completely, in pieces, with its row count, inside its own time limit.
begin;
\ir _fixtures.psql
select no_plan();

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
create function pg_temp.stage(p_ws uuid, p_tag text) returns uuid
language sql as $$ select id from public.workspace_stages where workspace_id = p_ws and tag = p_tag $$;

-- The load itself is not under test: row checks and counters of the tables are paused while it goes in.
alter table public.jobs disable trigger user;
alter table public.invoice_rows disable trigger user;
alter table public.payments disable trigger user;
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, order_source, requested_on, needs_text,
                         stage_id, stage_changed_at, completed_at, completed_by, first_entry_by, created_by, created_at)
select :tenant_a, :a_branch_parent, w.ws, w.prefix || (1000000 + g), 'd1d00000-0000-4000-8000-000000000001', 'd1d10000-0000-4000-8000-000000000001', 'phone',
       current_date - g / 300, 'M5 load', case when g <= 300 then w.new_stage else w.done_stage end, now() - g * interval '5 minutes',
       case when g > 300 then now() - g * interval '5 minutes' end, case when g > 300 then :a_owner::uuid end, :a_reception, :a_reception,
       now() - g * interval '5 minutes' - interval '1 hour'
from generate_series(1, 100000) g
join (select 0 as k, :ws_pd::uuid as ws, 'PD-' as prefix, pg_temp.stage(:ws_pd, 'new') as new_stage, pg_temp.stage(:ws_pd, 'completed') as done_stage
      union all select 1, :ws_ls, 'LS-', pg_temp.stage(:ws_ls, 'new'), pg_temp.stage(:ws_ls, 'completed')) w on w.k = g % 2;
-- Table sizes are counted again after each part. Without that the next part is planned as if the tables were
-- still small, and the corrections below took many minutes in some runs.
analyze public.jobs;
create temp table load_jobs as select j.id, j.created_at, row_number() over (order by j.job_number) as n from public.jobs j where j.needs_text = 'M5 load';
insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount, business_date, request_key, created_by, created_at)
select :tenant_a, :a_branch_parent, l.id, l.id, 'invoice', 'L-' || l.n, 100 + l.n % 900, (l.created_at at time zone 'Asia/Kolkata')::date, gen_random_uuid(), :a_reception, l.created_at from load_jobs l;
analyze public.invoice_rows;
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, collected_by_staff_id, is_desk_collection, business_date, request_key, created_by, created_at)
select :tenant_a, :a_branch_parent, l.id, l.id, 'final', m.id, true, 100 + l.n % 900, :a_reception, true, (l.created_at at time zone 'Asia/Kolkata')::date, gen_random_uuid(), :a_reception, l.created_at
from load_jobs l cross join (select id from public.payment_modes where tenant_id = :tenant_a and base_key = 'cash') m;
analyze load_jobs; analyze public.payments;
-- 6,000 bills were corrected: half are still 10 short (rows of "Balance due"), half are even again, and are
-- worked out all the same.
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, collected_by_staff_id, is_desk_collection, corrects_payment_id, reason, business_date, request_key, created_by, created_at)
select p.tenant_id, p.branch_id, p.job_id, p.bill_id, k.kind, p.payment_mode_id, true, 10, p.collected_by_staff_id, true, p.id, 'Typed wrong', p.business_date, gen_random_uuid(), p.created_by, p.created_at
from load_jobs l join public.payments p on p.job_id = l.id and p.kind = 'final' join (values ('correction_minus', 1), ('correction_plus', 3001)) k(kind, first) on l.n >= k.first
where l.n between 1 and 6000;
alter table public.jobs enable trigger user;
alter table public.invoice_rows enable trigger user;
alter table public.payments enable trigger user;
analyze public.jobs; analyze public.invoice_rows; analyze public.payments;

create temp table took (what text, ms numeric, n bigint);
create function pg_temp.timed(p_user uuid, p_what text, p_sql text) returns void
language plpgsql as $$
declare t0 timestamptz; v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  t0 := clock_timestamp();
  execute p_sql into v;
  perform set_config('role', 'none', true);
  insert into took values (p_what, round(extract(epoch from clock_timestamp() - t0) * 1000), (v ->> 'count')::bigint);
end;
$$;
select pg_temp.timed(:a_owner, r.report_key, format('select public.report_run(%L, %L)', r.report_key,
  jsonb_build_object('from', current_date - 400, 'to', current_date + 1, 'branch_id', :a_branch_parent, 'customer_id', 'd1d00000-0000-4000-8000-000000000002')))
from app.reports r where not r.is_base;
select pg_temp.timed(:a_owner, r.report_key, format('select public.own_report_preview(%L, array(select column_key from (select %L::text) b(k), lateral (select unnest(%L::text[])) c(column_key)), %L)',
  substr(r.report_key, 6), '', (select array_agg(c.column_key) from app.report_columns c where c.report_key = r.report_key), '{"period": "all"}'))
from app.reports r where r.is_base;
select pg_temp.timed(:a_owner, 'dashboard_more', format('select public.dashboard_more(%L, %L, %L)', current_date - 400, current_date, :a_branch_parent));
select pg_temp.timed(:a_owner, 'dashboard_range', format('select public.dashboard_range(%L, %L, %L)', current_date - 400, current_date, :a_branch_parent));
select diag(what || ': ' || ms || ' ms, ' || coalesce(n, 0) || ' rows') from took order by ms desc;
select ok((select n from took where what = 'balance_due') between 2700 and 3000, '"Balance due" really lists the bills paid short');
select ok(ms < 4000, what || ' answers in under 4 seconds with 100,000 orders') from took;

-- The file: an own report on orders with every column.
create temp table f as
with s as (insert into public.saved_reports (tenant_id, owner_staff_id, name, base, columns, filters, created_by)
           select :tenant_a, :a_owner, 'Everything', 'jobs', (select jsonb_agg(c.column_key order by c.sort_order) from app.report_columns c where c.report_key = 'base_jobs'),
                  jsonb_build_object('period', 'all', 'branch_id', :a_branch_parent), :a_owner returning id)
select id from s;
select pg_temp.login_as(:a_owner);
create temp table q as select public.reports_action((current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid, null, 'download',
  jsonb_build_object('key', 'own_report', 'format', 'xlsx', 'filters', jsonb_build_object('saved_report_id', f.id))) as v from f;
select set_config('request.jwt.claims', '', true);
create temp table t0 as select clock_timestamp() as at;
create temp table s as select public.report_file_start((v ->> 'id')::uuid) as v from q;
select diag('file of all orders read in ' || round(extract(epoch from clock_timestamp() - at) * 1000) || ' ms') from t0;
select ok(clock_timestamp() - at < interval '60 seconds', 'the file is read in under a minute; its limit is four') from t0;
select cmp_ok((v -> 'sections' -> 0 ->> 'count')::int, '>=', 100000, 'every order is counted') from s;
select is((select sum(jsonb_array_length(r.rows)) from app.report_file_rows r), (v -> 'sections' -> 0 ->> 'count')::bigint, 'and every one of them is in the pieces') from s;
select is((select count(*) from app.report_file_rows), ceil((v -> 'sections' -> 0 ->> 'count')::numeric / 1000)::bigint, 'of a thousand rows each') from s;

-- The full company download: every list copied at one moment (docs/reports.md section 6).
select pg_temp.login_as(:a_owner);
insert into app_auth.credentials (user_id, login_email, password_hash) select p.user_id, 'speed@example.com', extensions.crypt('speed test words', extensions.gen_salt('bf', 6)) from public.staff_profiles p where p.id = :a_owner on conflict (user_id) do update set password_hash = excluded.password_hash;
create temp table w as select public.company_download_action((current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid, null, 'ask', '{"password": "speed test words"}') as v;
select set_config('request.jwt.claims', '', true);
create temp table t1 as select clock_timestamp() as at;
create temp table d as select public.report_file_start((v ->> 'id')::uuid) as v from w;
select diag('everything of the company copied in ' || round(extract(epoch from clock_timestamp() - at) * 1000) || ' ms') from t1;
select ok(clock_timestamp() - at < interval '90 seconds', 'the whole company is copied in a minute and a half; its limit is four') from t1;
select is((select (l ->> 'count')::bigint from d, jsonb_array_elements(v -> 'lists') l where l ->> 'table' = 'jobs'),
  (select count(*) from public.jobs where tenant_id = :tenant_a), 'with every order');
select is((select sum(jsonb_array_length(r.rows))::numeric from app.report_file_rows r join w on r.export_id = (w.v ->> 'id')::uuid where r.section_no > 0),
  (select sum((l ->> 'count')::bigint) from d, jsonb_array_elements(v -> 'lists') l)::numeric, 'and every row of every list is in the pieces');

select * from finish();
rollback;
