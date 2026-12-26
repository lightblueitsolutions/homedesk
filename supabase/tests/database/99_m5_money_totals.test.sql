-- M5, the four totals of the Money overview (docs/reports.md section 1, DL-5250, DL-5853): money received, tips,
-- taken on delivery and advances of this month and the month before, from the shared figures. The same cases as the
-- page had when it added the payments up by itself. The days are fixed ones, so the test reads the same on every day.
begin;
\ir _fixtures.psql
select no_plan();
\ir _m5_month.psql
\ir _m5_make.psql

create temp table j as select g as n, pg_temp.mkjob('MT-' || lpad(g::text, 6, '0'), :a_branch_child, (select id from public.customers where tenant_id = :tenant_a order by id limit 1), 0, 'new') as id
from generate_series(1, 9) g;
set constraints all immediate;
alter table public.payments disable trigger user;
-- One payment on a fixed day; p_corrects names the payment it corrects.
create temp table made (name text primary key, id uuid);
create function pg_temp.paid(p_name text, p_day date, p_kind text, p_amount numeric, p_job int, p_mode text default 'cash', p_corrects text default null) returns void language sql as $$
  with x as (
    insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, collected_by_staff_id, is_desk_collection,
                                 corrects_payment_id, reason, business_date, request_key, created_by, created_at)
    select o.tenant_id, o.branch_id, o.id, o.id, p_kind, m.id, m.is_cash_like, p_amount, o.created_by, true, (select id from made where name = p_corrects),
           case when p_corrects is not null or p_kind = 'refund' then 'made up' end, p_day, gen_random_uuid(), o.created_by, p_day + time '12:00'
    from j join public.jobs o on o.id = j.id join public.payment_modes m on m.tenant_id = o.tenant_id and m.base_key = p_mode where j.n = p_job returning id)
  insert into made select p_name, id from x $$;
create function pg_temp.month(p_today date, p_branches uuid[] default null) returns jsonb language sql as $$
  select app.money_month_figures('d1000000-0000-4000-8000-000000000000', coalesce(p_branches, array(select branch_id from public.jobs where id = (select id from j where n = 1))), p_today) $$;
create function pg_temp.of_day(p jsonb, p_day date, p_key text) returns numeric language sql as $$
  select (x ->> p_key)::numeric from jsonb_array_elements(p -> 'days') x where (x ->> 'business_date')::date = p_day $$;
create function pg_temp.total(p jsonb, p_from date, p_key text) returns numeric language sql as $$
  select coalesce(sum((x ->> p_key)::numeric), 0) from jsonb_array_elements(p -> 'days') x where (x ->> 'business_date')::date >= p_from $$;

-- ---------------------------------------------------------------- 1. received, on delivery and advance, with corrections
savepoint one;
select pg_temp.paid('a1', '2031-12-01', 'advance', 500, 1), pg_temp.paid('f1', '2031-12-02', 'final', 1000, 1), pg_temp.paid('f2', '2031-12-04', 'final', 300, 2),
  pg_temp.paid('r1', '2031-12-04', 'refund', 200, 3), pg_temp.paid('a2', '2031-12-03', 'advance', 400, 4), pg_temp.paid('p1', '2031-11-02', 'final', 1000, 9),
  pg_temp.paid('p2', '2031-11-20', 'final', 9999, 9), pg_temp.paid('p3', '2031-10-31', 'final', 5555, 9), pg_temp.paid('n1', '2031-12-05', 'final', 7777, 8) \g /dev/null
select pg_temp.paid('c1', '2031-12-04', 'correction_minus', 100, 2, 'cash', 'f2'), pg_temp.paid('c2', '2031-12-03', 'correction_plus', 50, 1, 'cash', 'a1') \g /dev/null
create temp table m as select pg_temp.month('2031-12-04') as v;
select is((select string_agg((x ->> 'received')::numeric::text, ' ' order by x ->> 'business_date') from m, jsonb_array_elements(v -> 'days') x where x ->> 'business_date' >= '2031-12-01'), '500.00 1000.00 450.00 0.00', 'received, day by day, refunds and corrections taken off');
select is(pg_temp.total(v, '2031-12-01', 'delivery'), 1200.00, 'on delivery: with the correction of such a payment') from m;
select is(pg_temp.of_day(v, '2031-12-04', 'delivery'), 200.00, 'on its own day') from m;
select is(pg_temp.total(v, '2031-12-01', 'advance'), 950.00, 'advances: a corrected one stays an advance') from m;
select is((select row(v ->> 'delivery_orders', v ->> 'advance_orders', v ->> 'paid_orders')::text from m), '(2,2,3)', 'orders: two on delivery, two with an advance, three in all');
select is(pg_temp.of_day(v, '2031-11-02', 'received'), 1000.00, 'the month before is there to compare with') from m;
select is((select min(x ->> 'business_date') from m, jsonb_array_elements(v -> 'days') x), '2031-11-02', 'and nothing older') ;
select is((select max(x ->> 'business_date') from m, jsonb_array_elements(v -> 'days') x), '2031-12-04', 'nor anything of a later day');
rollback to one;

-- ---------------------------------------------------------------- 2. a correction counts as what it corrects, however old
savepoint two;
select pg_temp.paid('tip', '2031-06-02', 'tip', 300, 2), pg_temp.paid('adv', '2031-06-02', 'advance', 90, 3), pg_temp.paid('fin', '2031-06-02', 'final', 60, 4), pg_temp.paid('f', '2031-12-02', 'final', 1000, 1) \g /dev/null
select pg_temp.paid('c1', '2031-12-02', 'correction_minus', 200, 2, 'cash', 'tip'), pg_temp.paid('c2', '2031-12-03', 'correction_minus', 50, 3, 'cash', 'adv'),
  pg_temp.paid('c3', '2031-12-03', 'correction_plus', 30, 4, 'cash', 'fin'), pg_temp.paid('c4', '2031-11-02', 'correction_minus', 70, 2, 'cash', 'tip') \g /dev/null
create temp table m as select pg_temp.month('2031-12-04') as v;
select is((select row(pg_temp.total(v, '2031-12-01', 'tips'), pg_temp.total(v, '2031-12-01', 'received'), pg_temp.total(v, '2031-12-01', 'advance'), pg_temp.total(v, '2031-12-01', 'delivery'))::text from m),
  '(-200.00,980.00,-50.00,1030.00)', 'an old tip, advance and final payment put right today');
select is(pg_temp.of_day(v, '2031-11-02', 'received'), 0.00, 'the correction of a tip never changes what was received') from m;
rollback to two;

-- ---------------------------------------------------------------- 3. only money that came in (DL-5245)
savepoint three;
select pg_temp.paid('f1', '2031-12-02', 'final', 1000, 1, 'pay_later'), pg_temp.paid('s1', '2031-12-10', 'pay_later_settlement', 1000, 1),
  pg_temp.paid('f2', '2031-12-02', 'final', 300, 2, 'prepaid_balance'), pg_temp.paid('f3', '2031-12-02', 'final', 45, 3, 'loyalty_points') \g /dev/null
create temp table m as select pg_temp.month('2031-12-10') as v;
select is((select row(pg_temp.of_day(v, '2031-12-02', 'received'), pg_temp.of_day(v, '2031-12-10', 'received'), pg_temp.total(v, '2031-12-01', 'delivery'), v ->> 'delivery_orders', v ->> 'paid_orders')::text from m),
  '(0,1000.00,0,0,0)', 'an order on Pay Later counts once, on the day it is paid, and never as taken on delivery; points and prepaid balance not at all');
rollback to three;
savepoint four;
select pg_temp.paid('f1', '2031-12-02', 'final', 700, 1, 'pay_later') \g /dev/null
select pg_temp.paid('c1', '2031-12-03', 'correction_minus', 700, 1, 'pay_later', 'f1'), pg_temp.paid('c2', '2031-12-03', 'correction_plus', 700, 1, 'cash', 'f1') \g /dev/null
create temp table m as select pg_temp.month('2031-12-10') as v;
select is((select row(pg_temp.total(v, '2031-12-01', 'received'), pg_temp.total(v, '2031-12-01', 'delivery'), v ->> 'delivery_orders')::text from m), '(700.00,700.00,1)', 'moved from Pay Later to cash by a correction: cash on delivery');
rollback to four;
savepoint five;
select pg_temp.paid('f1', '2031-12-02', 'final', 700, 1), pg_temp.paid('a1', '2031-12-03', 'advance', 100, 2) \g /dev/null
select pg_temp.paid('c1', '2031-12-03', 'correction_minus', 700, 1, 'cash', 'f1') \g /dev/null
create temp table m as select pg_temp.month('2031-12-10') as v;
select is((select row(v ->> 'delivery_orders', v ->> 'paid_orders')::text from m), '(0,1)', 'an order whose payment was corrected away is not counted');
select is(pg_temp.month('2031-12-10', array[]::uuid[]), '{"days": [], "advance_orders": 0, "delivery_orders": 0, "paid_orders": 0}'::jsonb, 'no location, no figures');
rollback to five;
savepoint six;
select pg_temp.paid('f1', '2031-12-02', 'final', 500, 1), pg_temp.paid('t1', '2031-12-02', 'tip', 30, 1), pg_temp.paid('t0', '2031-11-02', 'tip', 40, 9) \g /dev/null
set local session_replication_role = replica; -- a package sold belongs to no order; which one it is does not matter here
insert into public.payments (tenant_id, branch_id, kind, customer_membership_id, payment_mode_id, is_cash_like, amount, collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
select tenant_id, branch_id, 'membership_sale', gen_random_uuid(), payment_mode_id, is_cash_like, 900, collected_by_staff_id, true, '2031-12-03', gen_random_uuid(), created_by from public.payments where id = (select id from made where name = 'f1');
set local session_replication_role = origin;
create temp table m as select pg_temp.month('2031-12-10') as v;
select is((select row(pg_temp.of_day(v, '2031-12-02', 'tips'), pg_temp.of_day(v, '2031-11-02', 'tips'), pg_temp.of_day(v, '2031-12-02', 'received'), pg_temp.of_day(v, '2031-11-02', 'received'))::text from m),
  '(30.00,40.00,500.00,0)', 'a tip of this month and of the month before: on their own, never in what was received');
select is((select row(pg_temp.of_day(v, '2031-12-03', 'received'), pg_temp.total(v, '2031-12-01', 'delivery'), pg_temp.total(v, '2031-12-01', 'advance'), v ->> 'paid_orders')::text from m),
  '(900.00,500.00,0,1)', 'a package that was sold is money received, neither on delivery nor an advance, and no order');
rollback to six;

-- ---------------------------------------------------------------- 4. the page gets them, for its own locations
select is(pg_temp.read_as(:a_owner, format('select public.money_overview_days(%L)', :a_branch_parent)) -> 'month',
  app.money_month_figures(:tenant_a, array[:a_branch_parent]::uuid[], app.tenant_today(:tenant_a)), 'the Money overview shows the totals of the chosen location');
select is(pg_temp.read_as(:a_owner, 'select public.money_overview_days(null)') -> 'month',
  app.money_month_figures(:tenant_a, array(select id from public.branches where tenant_id = :tenant_a), app.tenant_today(:tenant_a)), 'and of all of them when none is chosen');
select ok(not has_function_privilege('authenticated', 'app.money_month_figures(uuid, uuid[], date)', 'execute'), 'signed-in people cannot ask for another company''s totals');

select * from finish();
rollback;
