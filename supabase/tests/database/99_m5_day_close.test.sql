-- M5 with M3: the day-end close and the reports are one set of figures, to the rupee (docs/reports.md
-- section 1), and the reports know the bills that are not even: "Balance due" and "Money to give back".
begin;
\ir _fixtures.psql
\ir _m5_month.psql
\ir _m5_make.psql
select no_plan();
\set driver '''d1f10000-0000-4000-8000-000000000001'''
\set parent '''{"branch_id": "d1b00000-0000-4000-8000-000000000001"}'''
\set child '''{"branch_id": "d1b00000-0000-4000-8000-000000000002"}'''

-- More of everything that can go into a day: fees and surcharges typed twice, a corrected tip, a refund, Pay Later
-- and its payment, a handover taken back.
select pg_temp.mkjob('PD-980001', :a_branch_parent, :c1, 3, 'completed') as j1 \gset
select pg_temp.mkjob('PD-980002', :a_branch_parent, :c2, 3, 'completed') as j2 \gset
select pg_temp.mkjob('PD-980003', :a_branch_child, :c3, 2, 'completed') as j3 \gset
select pg_temp.mkjob('PD-980004', :a_branch_parent, :c1, 2, 'new') as j4 \gset
select pg_temp.bill(:'j1', 1000, 3) as b1, pg_temp.bill(:'j2', 400, 3) as b2, pg_temp.bill(:'j3', 750.25, 2) as b3 \gset
insert into public.delivery_fees (tenant_id, branch_id, job_id, bill_id, is_customer_paying, amount, reason, business_date, request_key, created_by, created_at)
values (:tenant_a, :a_branch_parent, :'j1', :'j1', true, 60, null, pg_temp.d(3), gen_random_uuid(), :a_reception, pg_temp.noon(3)),
       (:tenant_a, :a_branch_parent, :'j1', :'j1', true, 45, 'Nearer', pg_temp.d(2), gen_random_uuid(), :a_reception, pg_temp.noon(2));
insert into public.urgent_surcharges (tenant_id, branch_id, job_id, bill_id, is_urgent, amount, reason, business_date, request_key, created_by, created_at)
values (:tenant_a, :a_branch_parent, :'j2', :'j2', true, 100, null, pg_temp.d(3), gen_random_uuid(), :a_reception, pg_temp.noon(3)),
       (:tenant_a, :a_branch_parent, :'j2', :'j2', false, 0, 'Not urgent', pg_temp.d(1), gen_random_uuid(), :a_reception, pg_temp.noon(1));
set constraints all immediate;
alter table public.payments disable trigger user;
select pg_temp.pay(:'j1', 'final', 'cash', 845, 3, :a_field1) as p1, pg_temp.pay(:'j1', 'tip', 'cash', 50, 3, :a_field1) as p2,
       pg_temp.pay(:'j2', 'final', 'pay_later', 400, 3, :a_reception, null, true) as p3, pg_temp.pay(:'j2', 'advance', 'upi', 130.50, 3, :a_reception, null, true) as p4,
       pg_temp.pay(:'j3', 'final', 'cash', 750.25, 2, null, :driver) as p5 \gset
select pg_temp.pay(:'j1', 'correction_minus', 'cash', 20, 2, :a_field1, null, false, :'p2') is not null as x, pg_temp.pay(:'j2', 'pay_later_settlement', 'cash', 400, 1, :a_reception, null, true) is not null as y \gset
alter table public.payments enable trigger user;
insert into public.cash_handovers (tenant_id, branch_id, kind, from_external_driver_id, received_by_staff_id, amount, business_date, request_key, created_by, created_at)
values (:tenant_a, :a_branch_child, 'external_driver', :driver, :a_manager, 700, pg_temp.d(1), gen_random_uuid(), :a_manager, pg_temp.noon(1));
-- The same driver's handover was typed too high first, and taken back the same day.
insert into public.cash_handovers (tenant_id, branch_id, kind, from_external_driver_id, received_by_staff_id, amount, business_date, request_key, created_by, created_at)
values (:tenant_a, :a_branch_child, 'external_driver', :driver, :a_manager, 40, pg_temp.d(1), gen_random_uuid(), :a_manager, pg_temp.noon(1)) returning id as h1 \gset
insert into public.cash_handovers (tenant_id, branch_id, kind, from_external_driver_id, received_by_staff_id, amount, reverses_handover_id, reason, business_date, request_key, created_by, created_at)
values (:tenant_a, :a_branch_child, 'reverse', :driver, :a_manager, 40, :'h1', 'Counted twice', pg_temp.d(1), gen_random_uuid(), :a_manager, pg_temp.noon(1));
-- 300 in cash and 100 on Pay Later for a bill of 400 that then comes down by 150: 50 goes back as money, and the
-- 100 nobody ever paid is put right by a correction.
set constraints all deferred;
select pg_temp.act(:a_owner, 'save_settings', '{"is_on": true, "default_limit": "100000"}', 'pay_later_action') as pl_on \gset
select pg_temp.mkjob('PD-980005', :a_branch_parent, :c3, 1, 'new') as j5 \gset
select pg_temp.act(:a_reception, 'add_invoice_row', jsonb_build_object('job_id', :'j5', 'invoice_number', 'R-5', 'amount', '400')) as r1,
       pg_temp.act(:a_reception, 'record_payment', jsonb_build_object('job_id', :'j5', 'kind', 'final', 'amount', '300', 'payment_mode_id', pg_temp.mode(:tenant_a, 'cash'))) as r2,
       pg_temp.act(:a_reception, 'record_payment', jsonb_build_object('job_id', :'j5', 'kind', 'final', 'amount', '100', 'payment_mode_id', pg_temp.mode(:tenant_a, 'pay_later'))) as r3 \gset
update public.jobs set completed_at = pg_temp.noon(1), completed_by = :a_reception, stage_id = pg_temp.stage(workspace_id, 'completed') where id = :'j5';
select pg_temp.act(:a_manager, 'correct_invoice_row', jsonb_build_object('row_id', (select id from public.invoice_rows where job_id = :'j5'), 'direction', 'minus', 'amount', '150', 'reason', 'Wrong price')) as r4 \gset
select is(array[:'pl_on', :'r1', :'r2', :'r3', :'r4'], array['ok', 'ok', 'ok', 'ok', 'ok'], 'a bill paid partly on Pay Later comes down');
insert into public.short_payments (tenant_id, branch_id, job_id, bill_id, amount, reason, business_date, request_key, created_by, created_at)
values (:tenant_a, :a_branch_parent, :'j1', :'j1', 200, 'Had only that much', pg_temp.d(3), gen_random_uuid(), :a_field1, pg_temp.noon(3));

-- ======================================================================== one rule for a tip
select is((select count(*)::int from public.payments p join app.fig_payments f on f.payment_id = p.id where p.tenant_id = :tenant_a and app.money_is_tip(p) is distinct from (f.counts_as = 'tip')), 0,
  'every payment row is a tip to the day-end close exactly when it is one to the reports');
select ok((select count(*) >= 3 from public.payments p where p.tenant_id = :tenant_a and app.money_is_tip(p)), 'tips and a corrected tip are among them');

-- ======================================================================== every day, every location
create temp table days as
select b.id as branch_id, d as day, app.money_day_checklist(:tenant_a, b.id, d) as c, f.*
from public.branches b cross join generate_series(pg_temp.d(20), pg_temp.d(0), interval '1 day') g(x) cross join lateral (select g.x::date as d) q
left join lateral (select to_jsonb(z) as f from app.money_day_figures(:tenant_a, array[b.id], d, d) z) f on true
where b.tenant_id = :tenant_a;
create temp table pairs as
select branch_id, day, x.what, coalesce(x.close, 0) as close, coalesce(x.report, 0) as report
from days cross join lateral (values
  ('billed', (c -> 'billed' ->> 'invoices')::numeric, (f ->> 'billed')::numeric),
  ('delivery_fees', (c -> 'billed' ->> 'delivery_fees')::numeric, (f ->> 'delivery_fees')::numeric),
  ('surcharges', (c -> 'billed' ->> 'surcharges')::numeric, (f ->> 'surcharges')::numeric),
  ('received', (select sum((m ->> 'amount')::numeric) from jsonb_array_elements(c -> 'received') m), (f ->> 'received')::numeric),
  ('money_in', app.money_real_received(c -> 'received'), (f ->> 'money_in')::numeric),
  ('tips', (c ->> 'tips')::numeric, (f ->> 'tips')::numeric),
  ('handed_over', (c ->> 'handed_over')::numeric, (f ->> 'handed_over')::numeric)) x(what, close, report);
select is((select report from pairs where branch_id = :a_branch_child and day = pg_temp.d(1) and what = 'handed_over'), 700.00, 'a handover taken back does not count');
select is((select string_agg(format('%s %s %s: %s / %s', day, branch_id, what, close, report), '; ') from pairs where close <> report), null,
  'day-end close and reports: the same ' || w || ', each day at each location') from unnest(array['billed, fees, surcharges, received, money in, tips and handed over']) w;
select ok((select count(*) filter (where report <> 0) >= 2 from pairs p where p.what = w), 'with something in it: ' || w)
from unnest(array['billed', 'delivery_fees', 'surcharges', 'received', 'money_in', 'tips', 'handed_over']) w;
select ok((select bool_or(p.report <> q.report) from pairs p join pairs q using (branch_id, day) where p.what = 'received' and q.what = 'money_in'), 'and a day where received and money in differ');
select is((select string_agg(day::text || ' ' || (m ->> 'name'), ', ') from days cross join lateral jsonb_array_elements(c -> 'received') m
  where (m ->> 'amount')::numeric is distinct from (select sum(received_amount) from app.fig_payments p where p.tenant_id = :tenant_a and p.branch_id = days.branch_id
    and p.business_date = days.day and p.payment_mode_id = (m ->> 'mode_id')::uuid)), null, 'and the same for each payment mode');

-- As the people see them: the page of the day-end close, the Day-end summary, the Money overview.
create temp table pg as select pg_temp.read_as(:a_owner, format('select public.money_day_close_preview(%L, %L)', :a_branch_parent, pg_temp.d(3))) -> 'checklist' as c,
  pg_temp.run(:a_owner, 'day_end', :parent::jsonb || jsonb_build_object('from', pg_temp.d(3), 'to', pg_temp.d(3))) as r;
select is(pg_temp.total(r, 'billed'), (c -> 'billed' ->> 'invoices')::numeric, 'Day-end summary: billed as on the day-end page') from pg;
select is(pg_temp.total(r, 'received'), (select sum((m ->> 'amount')::numeric) from jsonb_array_elements(c -> 'received') m), 'received too') from pg;
select is(pg_temp.total(r, 'tips'), (c ->> 'tips')::numeric, 'tips too') from pg;
select is((select sum((x ->> 'money_in')::numeric) from jsonb_array_elements(pg_temp.read_as(:a_owner, format('select public.money_overview_days(%L)', :a_branch_parent)) -> 'rows') x
  where (x ->> 'business_date')::date = pg_temp.d(3)), (select app.money_real_received(c -> 'received') from pg), 'and the Money overview draws the same money in');

-- A closed day shows every reason its closer wrote, not only the one about the cash.
insert into public.day_closes (tenant_id, branch_id, business_date, expected_desk_cash_amount, counted_desk_cash_amount, difference_reason, groups, checklist, request_key, created_by)
values (:tenant_a, :a_branch_parent, pg_temp.d(12), 100, 90, 'Ten short', '{"orders": {"ok": true}, "tips": {"ok": false, "reason": "One tip missing"}, "received": {"ok": false, "reason": "Card slip missing"}}', '{}', gen_random_uuid(), :a_owner),
       (:tenant_a, :a_branch_parent, pg_temp.d(13), 100, 100, null, '{"received": {"ok": false, "reason": "Card slip missing"}}', '{}', gen_random_uuid(), :a_owner),
       (:tenant_a, :a_branch_parent, pg_temp.d(14), 100, 100, null, '{}', '{}', gen_random_uuid(), :a_owner);
select is((select jsonb_agg(r -> pg_temp.col(v, 'reason') order by r ->> pg_temp.col(v, 'day') desc) from pg_temp.run(:a_owner, 'day_end', :parent::jsonb || jsonb_build_object('from', pg_temp.d(14), 'to', pg_temp.d(12))) v,
    jsonb_array_elements(v -> 'rows') r), '["Ten short; Card slip missing; One tip missing", "Card slip missing", null]'::jsonb, 'Day-end summary: every reason of the close, in the order of its page');
-- What the closer wrote about a group is for the people who may see that close; the difference of the cash and its
-- reason are part of the report.
savepoint s;
select pg_temp.grant_key(:a_cashier, k, false) from unnest(array['money.close_day', 'money.view_all_cash', 'money.receive_handover']) k;
select is((select jsonb_agg(r -> pg_temp.col(v, 'reason') order by r ->> pg_temp.col(v, 'day') desc) from pg_temp.run(:a_cashier, 'day_end', :parent::jsonb || jsonb_build_object('from', pg_temp.d(14), 'to', pg_temp.d(12))) v,
    jsonb_array_elements(v -> 'rows') r), '["Ten short", null, null]'::jsonb, 'not for a person who may not see the close');
rollback to s;
select is((select jsonb_agg(r -> pg_temp.col(v, 'reason') order by r ->> pg_temp.col(v, 'day') desc) from pg_temp.run(:a_cashier, 'day_end', :parent::jsonb || jsonb_build_object('from', pg_temp.d(14), 'to', pg_temp.d(12))) v,
    jsonb_array_elements(v -> 'rows') r), '["Ten short; Card slip missing; One tip missing", "Card slip missing", null]'::jsonb, 'but for a cashier who may');

-- Each person's cash is one amount everywhere.
create temp table cash as select (x ->> 'name') as name, (x ->> 'amount')::numeric as amount
from (values (:a_branch_parent), (:a_branch_child)) b(id), jsonb_array_elements(app.money_day_checklist(:tenant_a, b.id::uuid, pg_temp.d(0)) -> 'field_cash') x group by 1, 2;
select ok((select count(*) > 0 from cash), 'someone holds cash');
select is((select string_agg(c.name, ', ') from cash c where c.amount is distinct from coalesce(
    pg_temp.cell(pg_temp.run(:a_owner, 'cash_handover', :parent), 'person', c.name, 'held'), pg_temp.cell(pg_temp.run(:a_owner, 'cash_handover', :child), 'person', c.name, 'held'))::numeric), null,
  'what each person holds is the same on the day-end page and in the cash report');

-- ======================================================================== Balance due, Money to give back
create temp table bal as select b.id as branch_id, o.* from public.branches b cross join lateral app.money_open_balances(:tenant_a, b.id) o where b.tenant_id = :tenant_a;
create temp table bd as select pg_temp.run(:a_owner, 'balance_due', :parent) as v, pg_temp.run(:a_owner, 'balance_due', :child) as w;
select is(pg_temp.cell(v, 'order', 'PD-980001', 'balance_due')::numeric, 200.00, 'Balance due: the order that was paid short') from bd;
select is(pg_temp.cell(v, 'order', 'PD-980001', 'reason'), 'Had only that much', 'with the reason') from bd;
select is(pg_temp.total(v, 'balance_due'), (select coalesce(sum(balance), 0) from bal where balance > 0 and branch_id = :a_branch_parent), 'its total is the total of that page') from bd;
select is(pg_temp.total(v, 'balance_due'), (app.money_day_checklist(:tenant_a, :a_branch_parent, pg_temp.d(0)) -> 'receivables' ->> 'amount')::numeric, 'and of the day-end close') from bd;
select is((v ->> 'count')::int, (select count(*)::int from bal where balance > 0 and branch_id = :a_branch_parent), 'every such bill is a row') from bd;
create temp table gb as select pg_temp.run(:a_owner, 'give_back', :parent) as v;
select is(pg_temp.cell(v, 'order', 'PD-980002', 'give_back')::numeric, 130.50, 'Money to give back: the advance above the bill') from gb;
select is(pg_temp.total(v, 'give_back'), (select sum(money_back) from bal where balance < 0 and branch_id = :a_branch_parent), 'its total is what goes back as money') from gb;
select is(pg_temp.total(v, 'to_correct'), (select sum(other_back) from bal where balance < 0 and branch_id = :a_branch_parent), 'beside it what is put right by correcting a payment') from gb;
select is(pg_temp.cell(v, 'order', 'PD-980005', 'give_back')::numeric, 50.00, 'of a bill that came down only what was paid in money goes back') from gb;
select is(pg_temp.cell(v, 'order', 'PD-980005', 'to_correct')::numeric, 100.00, 'and what was never paid is put right by a correction') from gb;
-- What stands beside the amount.
select is(pg_temp.cell(v, 'order', 'PD-980001', 'days'), '3', 'Balance due: how many days it is owed') from bd;
select is(pg_temp.cell(v, 'order', 'PD-980001', 'since')::timestamptz, pg_temp.noon(3), 'since when') from bd;
select is(pg_temp.cell(v, 'order', 'PD-980001', 'by'), (select full_name from public.staff_profiles where id = :a_field1), 'who wrote it down') from bd;
select is(array[pg_temp.cell(v, 'order', 'PD-980001', 'customer'), pg_temp.cell(v, 'order', 'PD-980001', 'phone')],
  (select array[name, mobile] from public.customers where id = :c1), 'who owes it, and the number to call') from bd;
select is(array[pg_temp.cell(v, 'order', 'PD-980002', 'customer'), pg_temp.cell(v, 'order', 'PD-980002', 'phone'), pg_temp.cell(v, 'order', 'PD-980002', 'days')],
  (select array[name, mobile, '3'] from public.customers where id = :c2), 'Money to give back: to whom, the number, and how many days') from gb;
-- Every location of one type together, for a person who may compare them.
savepoint s;
insert into public.short_payments (tenant_id, branch_id, job_id, bill_id, amount, reason, business_date, request_key, created_by, created_at)
values (:tenant_a, :a_branch_child, :'j3', :'j3', 750.25, 'Paid nothing', pg_temp.d(2), gen_random_uuid(), :a_reception, pg_temp.noon(2));
set constraints all immediate;
alter table public.payments disable trigger user;
select pg_temp.pay(:'j3', 'correction_minus', 'cash', 750.25, 1, null, :driver, false, :'p5') as x \gset
alter table public.payments enable trigger user;
update public.branches set type_label = 'Shop' where tenant_id = :tenant_a;
create temp table every as select pg_temp.run(:a_owner, 'balance_due', '{"type_label": "Shop"}') as v;
select is(pg_temp.total(v, 'balance_due'), 1150.25, 'all locations of one type: 200 paid short and 200 given back at one, 750.25 at the other') from every;
select is((select sum((r ->> pg_temp.col(v, 'balance_due'))::numeric) from jsonb_array_elements(v -> 'rows') r), pg_temp.total(v, 'balance_due'), 'each bill once') from every;
rollback to s;
select ok(pg_temp.read_as(:a_owner, 'select public.report_options(''day_end'')') -> 'views' @> '["balance_due", "give_back"]', 'both are ways to look at the Day-end summary');
-- Who may read them.
select ok(pg_temp.run(:a_cashier, 'balance_due') is not null, 'a cashier with "View money reports" reads them');
select is(pg_temp.run(:a_field1, k), null, 'a field person does not: ' || k) from unnest(array['balance_due', 'give_back']) k;
select is(pg_temp.run(:a_cashier, k, :child), null, 'nor the cashier for a location they do not see: ' || k) from unnest(array['balance_due', 'give_back']) k;
select is(pg_temp.run(:a_owner, k, jsonb_build_object('branch_id', :b_branch)), null, 'nor anyone for another company: ' || k) from unnest(array['balance_due', 'give_back']) k;
-- "View reports" alone is not enough for a money report.
savepoint s;
select pg_temp.grant_key(:a_cashier, 'insights.view_reports', true), pg_temp.grant_key(:a_cashier, 'insights.view_money_reports', false);
select is(pg_temp.run(:a_cashier, k), null, 'without "View money reports": nothing: ' || k) from unnest(array['balance_due', 'give_back']) k;
rollback to s;
-- Without the right to see customers the amount is there, and nobody's name or number.
savepoint s;
select pg_temp.grant_key(:a_cashier, k, false) from unnest(array['customers.view', 'jobs.view_queue']) k;
select is((select string_agg(c ->> 'key', ',') from jsonb_array_elements(pg_temp.run(:a_cashier, k) -> 'columns') c where c ->> 'key' in ('customer', 'phone', 'order')), 'order',
  'no customer and no number without the right to see customers: ' || k) from unnest(array['balance_due', 'give_back']) k;
rollback to s;
-- Where the company hides phone numbers they are hidden here too.
savepoint s;
alter table public.tenant_settings add column if not exists mask_phones boolean not null default false;
update public.tenant_settings set mask_phones = true where tenant_id = :tenant_a;
select is(pg_temp.cell(pg_temp.run(:a_owner, k, :parent), 'order', o, 'phone'), '•••• ' || (select right(mobile, 4) from public.customers where id = c::uuid), 'only the last digits: ' || k)
from (values ('balance_due', 'PD-980001', :c1), ('give_back', 'PD-980002', :c2)) x(k, o, c);
rollback to s;
select pg_temp.off(:a_cashier, :a_branch_parent, 'money');
select is(pg_temp.run(:a_cashier, k), null, 'money off there: nothing: ' || k) from unnest(array['balance_due', 'give_back']) k;
select * from finish();
rollback;
