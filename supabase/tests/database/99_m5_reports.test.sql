-- M5: the report list and the reports (docs/reports.md sections 1 and 2, DL-5802 to DL-5815).
-- Covers: who sees which report; every report's figures against the test month; the same figures as
-- the dashboard; one location at a time without "Compare all locations", never two location types
-- together; money, customer and phone columns; staff names; totals and true row counts; wrong
-- filters; two-company separation.
begin;
\ir _fixtures.psql
\ir _m5_month.psql
select no_plan();

\set parent '''{"branch_id": "d1b00000-0000-4000-8000-000000000001"}'''
\set child '''{"branch_id": "d1b00000-0000-4000-8000-000000000002"}'''

create function pg_temp.keys(p_user uuid) returns text
language sql as $$ select (select string_agg(x ->> 'key', ' ' order by n) from jsonb_array_elements(pg_temp.read_as(p_user, 'select public.report_list()') -> 'reports') with ordinality e(x, n)) $$;

-- ======================================================================== the list
select is(pg_temp.keys(:a_owner),
  'job_sheet jobs_by_stage jobs_by_workspace jobs_cancelled jobs_late redo_complaints busiest_hours recurring day_end cash_handover collections pay_later refunds_corrections month_statement customers_new_returning customer_360 points vouchers win_back ratings incentives incentive_disputes driver_payouts driver_cash scorecard leads campaigns',
  'the Owner sees every report that works, in the order of the document');
select is(pg_temp.keys(:a_cashier), 'job_sheet day_end cash_handover collections pay_later refunds_corrections month_statement incentives incentive_disputes driver_payouts driver_cash',
  'the cashier has the money reports and the daily order list they can already open, and no other');
select ok(pg_temp.read_as(:a_reception, 'select public.report_list()') is null, 'no report permission: no page');
select ok(pg_temp.read_as(:a_field1, 'select public.report_list()') is null, 'nor for field staff');
select ok((pg_temp.read_as(:a_owner, 'select public.report_list()') ->> 'can_export')::boolean, 'the Owner may download');
select ok(not (pg_temp.read_as(:a_manager, 'select public.report_list()') ->> 'can_export')::boolean, 'a branch manager may not, until the Owner gives it');
select is(pg_temp.run(:a_cashier, 'jobs_by_stage', :parent), null, 'a report the person may not open answers nothing');
select is(pg_temp.run(:a_reception, 'collections', :parent), null, 'nor does a money report for reception');
select isnt(pg_temp.run(:a_reception, 'job_sheet', :parent), null, 'the daily order list still opens for the order desk');
select is(pg_temp.run(:a_owner, 'no_such_report', :parent), null, 'an unknown report answers nothing');
select is(pg_temp.run(:a_owner, 'base_jobs', :parent), null, 'the base of own reports is not a report');

-- ======================================================================== orders
create temp table w as select pg_temp.run(:a_owner, 'jobs_by_workspace', :parent) as v;
select is(pg_temp.cell(v, 'workspace', (select display_name from public.workspaces where id = :ws_pd), 'entered'), '4', 'by workspace: orders entered, without leads') from w;
select is(pg_temp.cell(v, 'workspace', (select display_name from public.workspaces where id = :ws_pd), 'completed'), '2', 'completed') from w;
select is(pg_temp.cell(v, 'workspace', (select display_name from public.workspaces where id = :ws_pd), 'cancelled'), '1', 'cancelled') from w;
select is(pg_temp.cell(v, 'workspace', (select display_name from public.workspaces where id = :ws_pd), 'sales')::numeric, 1600.00, 'recorded sales') from w;
select is(pg_temp.total(v, 'sales'), 1850.50, 'the total row adds every workspace') from w;
select is(pg_temp.total(v, 'sales'),
  (select sum((pg_temp.read_as(:a_owner, format('select public.dashboard_day(%L, %L)', :today - d, :a_branch_parent)) -> 'groups' -> 0 -> 'totals' ->> 'sales')::numeric)
   from generate_series(1, 20) d), 'the same recorded sales as the dashboard, day by day') from w;
select is((v ->> 'count')::int, 2, 'the row count is the number of rows') from w;

create temp table st as select pg_temp.run(:a_owner, 'jobs_by_stage', :parent) as v;
select is(pg_temp.total(v, 'orders'), 5::numeric, 'by stage: every order entered in the period once') from st;
select is((select sum((r ->> pg_temp.col(v, 'orders'))::int) from st, jsonb_array_elements(v -> 'rows') r), 5::bigint, 'and the rows add up to it');

create temp table ca as select pg_temp.run(:a_owner, 'jobs_cancelled', :parent) as v;
select is((v ->> 'count')::int, 1, 'cancelled orders: not the dropped lead') from ca;
select is(pg_temp.cell(v, 'order', 'PD-950003', 'reason'), 'customer_cancelled', 'with the reason') from ca;
select is(pg_temp.cell(v, 'order', 'PD-950003', 'cancelled_by'), (select full_name from public.staff_profiles where id = :a_manager), 'and who cancelled') from ca;

create temp table la as select pg_temp.run(:a_owner, 'jobs_late', :parent) as v;
select is((v ->> 'count')::int, 1, 'late orders: one row per order, also when two limits passed') from la;
select is(pg_temp.cell(v, 'order', 'PD-950004', 'late_seconds')::numeric,
  (app.branch_open_seconds(:a_branch_parent, pg_temp.noon(5), now()) - 3600)::numeric, 'the open time over the limit, until now for an order still waiting') from la;

create temp table bh as select pg_temp.run(:a_owner, 'busiest_hours', :parent) as v;
select is((v ->> 'count')::int, 7, 'busiest hours: one row for each weekday') from bh;
select is(pg_temp.total(v, 'h12'), 5::numeric, 'every order of the month was entered at noon') from bh;
select is(pg_temp.total(v, 'orders'), 5::numeric, 'and the day totals add up') from bh;

create temp table js as select pg_temp.run(:a_owner, 'job_sheet', :parent || jsonb_build_object('day', :today - 5)) as v;
select is((select string_agg(r ->> pg_temp.col(v, 'order'), ' ' order by 1) from js, jsonb_array_elements(v -> 'rows') r), 'PD-950004',
  'daily order list: the day''s orders, without cancelled ones and leads');
create temp table jt as select pg_temp.run(:a_owner, 'job_sheet', :parent || jsonb_build_object('day', :today)) as v;
select is((select (v ->> 'count')::int from jt),
  jsonb_array_length(pg_temp.read_as(:a_owner, format('select public.today_job_sheet(%L, %L)', :a_branch_parent, :today)) -> 'jobs'),
  'today: the same orders as Today, Order list, with open ones left from earlier days');

-- ======================================================================== money
create temp table co as select pg_temp.run(:a_cashier, 'collections', :parent) as v;
select is(pg_temp.total(v, 'money_in'), pg_temp.total(v, 'net'), 'collections: money in, the same as received when nothing was Pay Later, points or prepaid') from co;
select is(pg_temp.cell(v, 'mode', 'UPI', 'net')::numeric, 400.00, 'by payment mode: after the correction') from co;
select is(pg_temp.cell(v, 'mode', 'Card', 'net')::numeric, 500.00, 'after the refund') from co;
select is(pg_temp.cell(v, 'mode', 'Card', 'collected')::numeric, 700.00, 'with what was collected first') from co;
select is(pg_temp.cell(v, 'mode', 'Cash', 'tips')::numeric, 30.00, 'tips on their own') from co;
select is(pg_temp.total(v, 'net'),
  (select sum(received) from app.money_day_figures(:tenant_a, array[:a_branch_parent::uuid], :today - 20, :today - 1)),
  'the total equals Received of the same days, the figure the day close uses') from co;
select is(pg_temp.total(v, 'net') + pg_temp.total(v, 'tips'),
  (select sum(signed_amount) from public.payments where branch_id = :a_branch_parent and business_date between :today - 20 and :today - 1),
  'and with tips every payment row') from co;

create temp table de as select pg_temp.run(:a_cashier, 'day_end', :parent) as v;
select ok(pg_temp.col(v, 'delivery_fees') is not null and pg_temp.total(v, 'delivery_fees') = 0, 'day end: delivery fees billed stand apart from the bills') from de;
select ok(pg_temp.col(v, 'surcharges') is not null and pg_temp.col(v, 'money_in') is not null, 'and so do surcharges and the money that really came in') from de;
select is(pg_temp.cell(v, 'day', (:today - 9)::text, 'billed')::numeric, 1600.00, 'day end: billed that day') from de;
select is(pg_temp.cell(v, 'day', (:today - 9)::text, 'received')::numeric, 900.00, 'received that day') from de;
select is(pg_temp.cell(v, 'day', (:today - 9)::text, 'closed'), 'open', 'and whether the day was closed') from de;
select is(pg_temp.total(v, 'received'), pg_temp.total((select v from co), 'net'), 'day end and by payment mode agree') from de;

create temp table rc as select pg_temp.run(:a_cashier, 'refunds_corrections', :parent) as v;
select is((v ->> 'count')::int, 5, 'refunds and corrections: two refunds, two payment corrections, one bill correction') from rc;
select is(pg_temp.total(v, 'refund'), -1199.00, 'refunds in total') from rc;
select is(pg_temp.total(v, 'refund'), pg_temp.total((select v from co), 'refunds'), 'the same as by payment mode') from rc;

create temp table ch as select pg_temp.run(:a_cashier, 'cash_handover', :parent) as v;
select is(pg_temp.cell(v, 'person', (select full_name from public.staff_profiles where id = :a_field1), 'held')::numeric,
  (select cash_in_hand_amount from app.money_staff_cash(:tenant_a, :a_field1)), 'cash held: the same figure as Money, Cash in hand') from ch;
select is(pg_temp.cell(v, 'person', (select full_name from public.staff_profiles where id = :a_field1), 'collected')::numeric, 530.00,
  'cash the person collected in the period, tips of the driver included') from ch;

create temp table dc as select pg_temp.run(:a_cashier, 'driver_cash', :parent) as v;
select is(pg_temp.cell(v, 'driver', 'Demo Auto Driver', 'held')::numeric, app.money_driver_cash(:tenant_a, (select id from public.external_drivers where tenant_id = :tenant_a order by id limit 1)),
  'outside driver cash: the same figure as Money') from dc;

create temp table pl as select pg_temp.run(:a_owner, 'pay_later') as v;
select is(pg_temp.total(v, 'balance'), (pg_temp.read_as(:a_owner, 'select public.pay_later_list()') ->> 'total_owed')::numeric, 'Pay Later: the same total as Money, Pay Later') from pl;
select is(v -> 'rows' -> 0 ->> pg_temp.col(v, 'oldest_unpaid'),
  (pg_temp.read_as(:a_owner, 'select public.pay_later_list()') -> 'rows' -> 0 ->> 'oldest_unpaid_at'), 'and the same oldest unpaid date') from pl;

-- ======================================================================== customers, leads, ratings, earnings
create temp table nr as select pg_temp.run(:a_owner, 'customers_new_returning', :parent) as v;
select is(pg_temp.total(v, 'customers'), 2::numeric, 'customers with an order in the period, each once') from nr;
select is(pg_temp.total(v, 'new_customers') + pg_temp.total(v, 'returning_customers'), 2::numeric, 'new and returning add up') from nr;

create temp table le as select pg_temp.run(:a_owner, 'leads', :parent) as v;
select is(pg_temp.cell(v, 'source', 'import', 'new_leads'), '2', 'leads by source: entered in the period') from le;
select is(pg_temp.cell(v, 'source', 'import', 'rate')::numeric, 50.0, 'conversion: of the leads entered, how many became an order') from le;
select is(pg_temp.cell(v, 'source', 'campaign', 'became_orders'), '1', 'an old lead that became an order in the period is counted there') from le;
select is(pg_temp.total(v, 'new_leads'), 3::numeric, 'total new leads') from le;
select is(pg_temp.total(v, 'rate'), 33.3, 'the rate of the total row is worked out from the totals, not added up') from le;
select is(pg_temp.total(pg_temp.run(:a_owner, 'leads_by_person', :parent), 'new_leads'), 3::numeric, 'the same total by person');
select is(pg_temp.total(pg_temp.run(:a_owner, 'leads_by_workspace', :parent), 'new_leads'), 3::numeric, 'and by workspace');

create temp table ra as select pg_temp.run(:a_owner, 'ratings', jsonb_build_object('to', :today) || jsonb_build_object('branch_id', (select branch_id from public.ratings where tenant_id = :tenant_a limit 1))) as v;
select is((v ->> 'count')::bigint, (select count(*) from public.ratings r where r.tenant_id = :tenant_a), 'ratings: every rating of the period') from ra;
select is(pg_temp.total(v, 'lowest'), (select round(avg(lowest_stars), 2) from public.ratings where tenant_id = :tenant_a), 'the total row holds the average') from ra;
delete from public.rating_viewers where tenant_id = :tenant_a and staff_id = :a_manager;
update public.tenant_settings set rating_visibility = 'by_named_users' where tenant_id = :tenant_a;
select is(pg_temp.run(:a_manager, 'ratings', :parent), null, 'ratings follow the company''s rule on who sees ratings');
select ok(pg_temp.keys(:a_manager) !~ 'ratings', 'and leave the list');

create temp table inc as select pg_temp.run(:a_owner, 'incentives', jsonb_build_object('to', :today) || :parent) as v;
select is(pg_temp.total(v, 'approved'), (select sum(amount) from public.incentive_lines where tenant_id = :tenant_a and branch_id = :a_branch_parent and status = 'approved' and earned_on between :today - 20 and :today),
  'incentives: approved, not yet paid') from inc;

create temp table dp as select pg_temp.run(:a_owner, 'driver_payouts', jsonb_build_object('to', :today) || jsonb_build_object('branch_id', (select branch_id from public.driver_payouts where tenant_id = :tenant_a limit 1))) as v;
select is(pg_temp.total(v, 'payable'), (select sum(payout_amount) from public.driver_payouts where tenant_id = :tenant_a and business_date between :today - 20 and :today),
  'driver payouts by payment profile: every line') from dp;

-- ======================================================================== the delivery fee shared by the orders of a trip (P1A-210)
do $$
declare v_trip uuid; v_t uuid := 'd1000000-0000-4000-8000-000000000000'; v_b uuid := 'd1b00000-0000-4000-8000-000000000001';
begin
  insert into public.trips (tenant_id, branch_id) values (v_t, v_b) returning id into v_trip;
  update public.jobs set trip_id = v_trip where job_number in ('PD-950001', 'PD-950002', 'PD-950004', 'PD-950003');
  insert into public.delivery_fees (tenant_id, branch_id, job_id, bill_id, is_customer_paying, amount, business_date, request_key, created_by)
  values (v_t, v_b, (select id from public.jobs where job_number = 'PD-950001'), v_trip, true, 100, app.tenant_today(v_t) - 9, gen_random_uuid(), 'd1c00000-0000-4000-8000-000000000003');
  insert into public.driver_payouts (tenant_id, branch_id, external_driver_id, trip_id, calculated_amount, calculation, business_date, request_key, created_by)
  select v_t, v_b, d.id, v_trip, 100, '{}', app.tenant_today(v_t) - 9, gen_random_uuid(), 'd1c00000-0000-4000-8000-000000000003'
  from public.external_drivers d where d.tenant_id = v_t limit 1;
end $$;
create temp table po as select pg_temp.run(:a_owner, 'driver_payouts_by_order', :parent || jsonb_build_object('to', :today - 3)) as v;
select is((v ->> 'count')::int, 3, 'driver cost per order: the three orders of the trip that went, not the cancelled one') from po;
select is(pg_temp.total(v, 'fee_share'), 100.00, 'the shares add up to the whole delivery fee, to the paisa') from po;
select is(pg_temp.total(v, 'pay_share'), 100.00, 'and the driver''s pay the same way') from po;
select is(pg_temp.cell(v, 'order', 'PD-950002', 'fee_share')::numeric, app.money_job_delivery_fee_share(pg_temp.job('PD-950002')), 'the share is the one shared rule') from po;

-- ======================================================================== one customer
create temp table c3 as select pg_temp.run(:a_owner, 'customer_360', jsonb_build_object('customer_id', :c1)) as v;
select is(v ->> 'kind', 'sections', 'one customer: several tables in one report') from c3;
select ok((select bool_or(s ->> 'key' = 'orders' and s::text like '%PD-950001%') from c3, jsonb_array_elements(v -> 'sections') s), 'their orders are in it');
select ok((select not v::text like '%PD-950002%' from c3), 'and nobody else''s');
select is(pg_temp.run(:a_owner, 'customer_360', jsonb_build_object('customer_id', :b_customer)), null, 'another company''s customer answers nothing');

-- ======================================================================== locations
select is(pg_temp.run(:a_owner, 'jobs_by_workspace', :child) -> 'totals' ->> 'sales', '300.00', 'the other location on its own');
create temp table al as select pg_temp.run(:a_owner, 'jobs_by_workspace') as v;
select is((select count(distinct b.type_label) from al, jsonb_array_elements_text(v -> 'branch_ids') x join public.branches b on b.id = x::uuid), 1::bigint,
  'no location chosen: locations of one type only, never two types together');
select is(pg_temp.run(:a_owner, 'jobs_by_workspace', '{"type_label": "Collection centre"}') -> 'totals' ->> 'sales', '300.00', 'all locations of the chosen type');
update public.branches set type_label = 'Clinic' where id = :a_branch_child;
select is(pg_temp.run(:a_owner, 'jobs_by_workspace') -> 'totals' ->> 'sales', '2150.50', 'two locations of one type are added up for someone who may compare');
select is(jsonb_array_length(pg_temp.run(:a_manager, 'jobs_by_workspace') -> 'branch_ids'), 1, 'without "Compare all locations" it is one location at a time');
-- The manager is limited to the child location.
delete from public.staff_branches where staff_id = :a_manager;
delete from public.branch_managers where staff_id = :a_manager;
insert into public.staff_branches (tenant_id, staff_id, branch_id) values (:tenant_a, :a_manager, :a_branch_child);
select is(pg_temp.run(:a_manager, 'jobs_by_workspace', :parent), null, 'a location the person does not have answers nothing');
select is(pg_temp.run(:a_manager, 'jobs_by_workspace') -> 'totals' ->> 'sales', '300.00', 'only their own location''s rows');
select ok((pg_temp.run(:a_manager, 'jobs_list_all') is null), 'a made-up key answers nothing');

-- ======================================================================== columns
select is(pg_temp.col(pg_temp.run(:a_owner, 'jobs_cancelled', :parent), 'customer') is not null, true, 'the Owner sees the customer column');
create temp table vr as select gen_random_uuid() as role_id;
insert into public.roles (id, tenant_id, name) select role_id, :tenant_a, 'Reports only' from vr;
insert into public.role_permissions (tenant_id, role_id, permission_key, scope) select :tenant_a, role_id, 'insights.view_reports', 'full' from vr;
update public.staff_profiles set role_id = (select role_id from vr) where id = :a_verifier;
delete from public.staff_branches where staff_id = :a_verifier;
insert into public.staff_branches (tenant_id, staff_id, branch_id) values (:tenant_a, :a_verifier, :a_branch_parent);
select is(pg_temp.col(pg_temp.run(:a_verifier, 'jobs_cancelled', :parent), 'customer'), null, 'without the customer list the customer column is not sent');
select ok(not (pg_temp.run(:a_verifier, 'jobs_cancelled', :parent)::text like '%' || (select name from public.customers where id = :c2) || '%'), 'nor is the name anywhere in the answer');
select is(pg_temp.col(pg_temp.run(:a_verifier, 'jobs_by_workspace', :parent), 'sales'), null, 'without money reports there is no sales column');
select ok(not (pg_temp.run(:a_verifier, 'jobs_by_workspace', :parent) -> 'totals') ? 'sales', 'nor a sales total');

-- ======================================================================== staff names: own locations only
delete from public.staff_branches where staff_id = :a_manager;
insert into public.staff_branches (tenant_id, staff_id, branch_id) values (:tenant_a, :a_manager, :a_branch_child);
update public.jobs set cancelled_by = :a_manager where job_number = 'PD-950003';
delete from public.role_permissions where tenant_id = :tenant_a and permission_key = 'access.all_branches' and role_id = (select role_id from vr);
select is(pg_temp.cell(pg_temp.run(:a_verifier, 'jobs_cancelled', :parent), 'order', 'PD-950003', 'cancelled_by'), '',
  'a colleague the person may not see is shown without a name');

-- ======================================================================== filters and pages
select is((pg_temp.run(:a_owner, 'jobs_cancelled', :parent || jsonb_build_object('from', :today - 3, 'to', :today - 1)) ->> 'count')::int, 0, 'the date filter');
select is((pg_temp.run(:a_owner, 'jobs_by_workspace', :parent || jsonb_build_object('workspace_ids', jsonb_build_array(:ws_ls))) ->> 'count')::int, 1, 'the workspace filter');
select is((pg_temp.run(:a_owner, 'jobs_by_workspace', :parent || jsonb_build_object('workspace_ids', jsonb_build_array(:ws_b))) ->> 'count')::int, 0, 'another company''s workspace finds nothing');
select is((pg_temp.run(:a_owner, 'jobs_cancelled', :parent || jsonb_build_object('staff_id', :a_field2)) ->> 'count')::int, 0, 'the staff filter');
create temp table p2 as select pg_temp.run(:a_owner, 'refunds_corrections', :parent, 2, 2) as v;
select is(jsonb_array_length(v -> 'rows'), 2, 'a page holds the asked number of rows') from p2;
select is((v ->> 'count')::int, 5, 'and still says how many there are in all') from p2;
select is(pg_temp.total(v, 'refund'), -1199.00, 'the total row is of the whole report, not of the page') from p2;
select is(pg_temp.run(:a_owner, 'jobs_cancelled', '{"branch_id": "not-an-id"}'), null, 'a broken filter answers nothing');
select is(pg_temp.run(:a_owner, 'jobs_cancelled', '{"from": "2026-13-45"}'), null, 'nor does a date that does not exist');

-- ======================================================================== two companies
select ok(not (select string_agg(coalesce(pg_temp.run(:a_owner, k)::text, ''), ' ') from unnest(string_to_array(pg_temp.keys(:a_owner), ' ')) k) ~ '8888|TD-950001', 'no report of company A holds a row of company B');
select is(pg_temp.run(:b_owner, 'jobs_by_workspace', :parent), null, 'company B cannot ask for a location of company A');
select is(pg_temp.total(pg_temp.run(:b_owner, 'jobs_by_workspace'), 'sales'), 8888.00, 'and sees its own');

-- ======================================================================== every report answers, for every role
select ok(bool_and(pg_temp.run(:a_owner, k, jsonb_build_object('customer_id', :c1)) is not null), 'every listed report answers the Owner')
from unnest(string_to_array(pg_temp.keys(:a_owner), ' ')) k;
select ok(bool_and(pg_temp.run(:a_cashier, k) is not null), 'every listed report answers the cashier')
from unnest(string_to_array(pg_temp.keys(:a_cashier), ' ')) k;

-- ======================================================================== the company's plan
-- The daily order list belongs to Orders and is in every plan; the points and offer reports belong to
-- Loyalty; everything else is Insights (DL-5845).
update public.tenant_subscriptions set plan_id = (select id from public.plans where plan_key = 'core') where tenant_id = :tenant_b;
select is(pg_temp.keys(:b_owner), 'job_sheet', 'a plan without Insights and Loyalty keeps the daily order list, and nothing else');
select is(pg_temp.run(:b_owner, 'jobs_by_workspace'), null, 'the other reports do not answer either');
select ok(pg_temp.run(:b_owner, 'job_sheet') is not null, 'the daily order list does');
insert into public.tenant_module_overrides (tenant_id, module_key, override_state, reason) values (:tenant_b, 'loyalty', 'on', 'test')
on conflict (tenant_id, module_key) do update set override_state = 'on';
select is(pg_temp.keys(:b_owner), 'job_sheet points vouchers campaigns', 'with Loyalty switched on, its three reports come back');

-- The catalogue is for the reviewed functions only.
select is_empty($$ select t from (values ('app.reports'), ('app.report_columns')) v(t), (values ('anon'), ('authenticated')) x(r) where has_table_privilege(r, t, 'select') $$,
  'nobody signed in reads or changes the catalogue');

select * from finish();
rollback;
