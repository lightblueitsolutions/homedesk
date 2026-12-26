-- M9: 100,000 orders of 20,000 customers in one company, 12,000 of them lapsed (DL-6311). The daily run
-- works in short pieces, a quiet minute costs almost nothing, and the lists and cards open quickly.
begin;
\ir _fixtures.psql
select no_plan();
\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
create function pg_temp.stage(p_ws uuid, p_tag text) returns uuid
language sql as $$ select id from public.workspace_stages where workspace_id = p_ws and tag = p_tag $$;

alter table public.customers disable trigger user;
alter table public.jobs disable trigger user;
alter table public.invoice_rows disable trigger user;
alter table public.ratings disable trigger user;
insert into public.customers (id, tenant_id, name, mobile, created_by)
select ('d9000000-0000-4000-8000-' || lpad(g::text, 12, '0'))::uuid, :tenant_a, 'Load ' || g, '+9197' || lpad(g::text, 8, '0'), :a_owner from generate_series(1, 20000) g;
-- Customer g: five orders, the last of them g / 100 days ago; so the ones above 6,000 have lapsed.
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text, stage_id, stage_changed_at,
                         completed_at, completed_by, first_entry_by, created_by, created_at, driver_staff_id, dispatched_by, dispatched_at)
select :tenant_a, :a_branch_parent, :ws_pd, 'PD-' || (1000000 + g * 5 + k), ('d9000000-0000-4000-8000-' || lpad(g::text, 12, '0'))::uuid, 'phone', current_date, 'M9 load',
       pg_temp.stage(:ws_pd, 'completed'), x.at, x.at, :a_owner, :a_reception, :a_reception, x.at - interval '1 hour', case g % 2 when 0 then :a_field1::uuid else :a_field2::uuid end, :a_manager, x.at - interval '30 minutes'
from generate_series(1, 20000) g, generate_series(0, 4) k cross join lateral (select now() - (g / 100 + k * 10) * interval '1 day' - g % 100 * interval '1 minute' as at) x;
-- So that the rows below find their orders by the index.
analyze public.jobs; analyze public.customers;
create temp table l as select j.id, j.completed_at, row_number() over (order by j.job_number) as n from public.jobs j where j.needs_text = 'M9 load';
insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount, business_date, request_key, created_by, created_at)
select :tenant_a, :a_branch_parent, l.id, l.id, 'invoice', 'L-' || l.n, 100 + l.n % 900, (l.completed_at at time zone 'Asia/Kolkata')::date, gen_random_uuid(), :a_reception, l.completed_at from l;
create temp table rl as select l.id as job_id, l.completed_at, gen_random_uuid() as link from l where l.n % 5 = 0;
insert into public.rating_links (id, tenant_id, job_id, branch_id, token_hash, expires_at)
select link, :tenant_a, job_id, :a_branch_parent, extensions.digest('load-' || job_id, 'sha256'), now() + interval '7 days' from rl;
insert into public.ratings (tenant_id, job_id, branch_id, rating_link_id, workspace_type, product_stars, driver_stars, created_at)
select :tenant_a, job_id, :a_branch_parent, link, 'product_delivery', 5, 4, completed_at from rl;
alter table public.customers enable trigger user;
alter table public.jobs enable trigger user;
alter table public.invoice_rows enable trigger user;
alter table public.ratings enable trigger user;
analyze public.customers; analyze public.jobs; analyze public.invoice_rows; analyze public.ratings;

-- Two people who each collected 10,000 times and were then told of overdue cash every day of a year.
alter table public.payments disable trigger user;
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, amount, is_cash_like, is_desk_collection, collected_by_staff_id, business_date, request_key, created_by, created_at)
select :tenant_a, :a_branch_parent, l.id, l.id, 'final', (select m.id from public.payment_modes m where m.tenant_id = :tenant_a and m.is_cash_like order by m.id limit 1), 100, true, false, case when l.n % 2 = 0 then :a_field1::uuid else :a_field2::uuid end, (l.completed_at at time zone 'Asia/Kolkata')::date, gen_random_uuid(), :a_reception, now() - interval '365 days' - l.n * interval '1 minute'
from l where l.n <= 20000;
alter table public.payments enable trigger user;
insert into app.money_reminders_sent (tenant_id, kind, subject_id, recipient_id, sent_on) select :tenant_a, 'cash_overdue', s, :a_owner, current_date - g from generate_series(1, 360) g, unnest(array[:a_field1, :a_field2]::uuid[]) s on conflict do nothing;
analyze public.payments;

create temp table took (what text, ms numeric, most numeric);
create function pg_temp.timed(p_user uuid, p_what text, p_most numeric, p_sql text) returns jsonb language plpgsql as $$
declare t0 timestamptz; v jsonb;
begin
  if p_user is not null then
    perform pg_temp.login_as(p_user);
    perform set_config('role', 'authenticated', true);
  else
    perform set_config('request.jwt.claims', '', true);
  end if;
  t0 := clock_timestamp();
  execute p_sql into v;
  insert into pg_temp.took values (p_what, round(extract(epoch from clock_timestamp() - t0) * 1000), p_most);
  perform set_config('role', 'none', true);
  return v;
end;
$$;
grant all on took to authenticated;
delete from app.win_back_runs;
select is(pg_temp.timed(null, 'one piece of 500 calls', 3000, 'select to_jsonb(app.run_win_back(now()))'), '500', 'the first minute makes 500 calls');
analyze public.follow_up_items;
select pg_temp.timed(null, 'all the others at once', 60000, 'select to_jsonb(app.run_win_back(now(), 100000))') \g /dev/null
select cmp_ok((select count(*) from public.follow_up_items where tenant_id = :tenant_a and kind = 'win_back' and created_by is null), '>=', 13900::bigint, 'until every lapsed customer is there');
analyze public.follow_up_items;
select is(pg_temp.timed(null, 'a quiet minute', 50, 'select to_jsonb(app.run_win_back(now()))'), '0', 'a quiet minute makes none');
select cmp_ok((pg_temp.timed(:a_owner, 'the win-back list', 2500, 'select public.win_back_list(''{}'')') ->> 'total')::int, '>=', 13900, 'the list counts them all');
select ok(pg_temp.timed(:a_reception, 'the win-back list for the desk', 2500, format('select public.win_back_list(%L)', jsonb_build_object('branch_id', :a_branch_parent, 'offset', 5000))) is not null, 'the desk too');
select ok(pg_temp.timed(:a_reception, 'the follow-up list', 1500, 'select public.follow_up_list(''{}'')') is not null, 'the follow-up list');
select ok(pg_temp.timed(:a_owner, 'the win-back report', 4000, format('select public.report_run(''win_back'', %L)', jsonb_build_object('branch_id', :a_branch_parent))) is not null, 'the report');
-- Half of them closed because of an order: the reason is worked out for each row, and most find none.
update public.follow_up_items set status = 'cancelled', outcome = 'closed', done_at = now()
where id in (select f.id from public.follow_up_items f where f.tenant_id = :tenant_a and f.kind = 'win_back' and f.status = 'open' order by f.id limit 7000);
analyze public.follow_up_items;
select ok(pg_temp.timed(:a_owner, 'the win-back report with 7,000 closed calls', 4000, format('select public.report_run(''win_back'', %L)', jsonb_build_object('branch_id', :a_branch_parent))) is not null, 'the report with many closed calls');
select ok(pg_temp.timed(:a_field1, 'the own card of a month', 1500, 'select public.scorecard(''{}'')') is not null, 'a card');
select ok(pg_temp.timed(:a_owner, 'the cards of a location for a month', 1500, format('select public.scorecard_team(%L)', jsonb_build_object('branch_id', :a_branch_parent))) is not null, 'the team');
select ok(pg_temp.timed(:a_owner, 'the orders behind a number', 1500, format('select public.scorecard_orders(%L)', jsonb_build_object('branch_id', :a_branch_parent, 'measure', 'delivery', 'staff_id', :a_field1))) is not null, 'the orders behind');
select ok(pg_temp.timed(:a_owner, 'the scorecard report over a year', 5000, format('select public.report_run(''scorecard'', %L)', jsonb_build_object('branch_id', :a_branch_parent, 'from', current_date - 364))) is not null, 'the report');
select diag(what || ': ' || ms || ' ms') from took order by ms desc;
do $$
declare t0 timestamptz := clock_timestamp(); v bigint;
begin
  select count(*) into v from app.scorecard_cash((select tenant_id from l join public.jobs j using (id) limit 1), current_date - 364, current_date);
  insert into took values ('a year of overdue cash (' || v || ' days)', extract(epoch from clock_timestamp() - t0) * 1000, 400);
end;
$$;
select ok(ms < most, what || ' takes less than ' || most || ' ms') from took;
select * from finish();
rollback;
