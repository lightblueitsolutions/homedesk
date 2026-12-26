-- M5: one rule per figure (docs/reports.md section 1, DL-5800). Recorded sales, billed, received,
-- tips, refunds, corrections and handed over, against the rows written directly, and the dashboard
-- and Today board against the same rule.
begin;
\ir _fixtures.psql

\ir _m5_month.psql
select no_plan();

create function pg_temp.sales(p_from int, p_to int, p_branches uuid[]) returns numeric
language sql as $$
  select coalesce(sum(o.sales_amount), 0) from app.fig_orders o
  where o.tenant_id = 'd1000000-0000-4000-8000-000000000000' and o.branch_id = any (p_branches)
    and o.is_completed and o.completed_at between pg_temp.noon(p_from) - interval '1 hour' and pg_temp.noon(p_to) + interval '1 hour' $$;
create function pg_temp.day(p_days int, p_branch uuid) returns jsonb
language sql as $$
  select coalesce((select to_jsonb(f) from app.money_day_figures('d1000000-0000-4000-8000-000000000000', array[p_branch],
    app.tenant_today('d1000000-0000-4000-8000-000000000000') - p_days, app.tenant_today('d1000000-0000-4000-8000-000000000000') - p_days) f), '{}'::jsonb) $$;

-- ---------------------------------------------------------------------- orders and recorded sales
select is(pg_temp.sales(10, 9, array[:a_branch_parent::uuid]), 900.00, 'sales: the bill and its correction, on the day the order was completed');
select is(pg_temp.sales(8, 8, array[:a_branch_parent::uuid]), 700.00, 'an order billed the day before is sold on the day it was completed');
select is(pg_temp.sales(5, 4, array[:a_branch_parent::uuid]), 0::numeric, 'an order billed, paid and then cancelled is never a sale');
select is((select count(*) from app.fig_orders where job_number in ('PD-950006', 'PD-950007')), 0::bigint, 'pending and dropped leads are not orders');
select ok((select is_cancelled and not is_completed from app.fig_orders where job_number = 'PD-950003'), 'a cancelled order counts as cancelled only');
select is((select sales_amount from app.fig_orders where job_number = 'PD-950004'), 0::numeric, 'an open order has no sales yet');

-- ---------------------------------------------------------------------- the money of a day
select is((pg_temp.day(9, :a_branch_parent) ->> 'billed')::numeric, 1600.00, 'billed: the bills written that day with their corrections');
select is((pg_temp.day(9, :a_branch_parent) ->> 'received')::numeric, 900.00, 'received: 500 cash and 400 UPI after the correction, no tip');
select is((pg_temp.day(9, :a_branch_parent) ->> 'tips')::numeric, 30.00, 'tips: 50 less the correction of 20');
select is((pg_temp.day(9, :a_branch_parent) ->> 'corrections')::numeric, -40.00, 'corrections: the payment only, not the tip');
select is((pg_temp.day(9, :a_branch_parent) ->> 'received_cash')::numeric, 500.00, 'the cash part of received');
select is((pg_temp.day(7, :a_branch_parent) ->> 'refunds')::numeric, -200.00, 'refunds');
select is((pg_temp.day(7, :a_branch_parent) ->> 'received')::numeric, 50.50, 'received is after refunds');
select is((pg_temp.day(5, :a_branch_parent) ->> 'received')::numeric, 1099.00, 'money really taken counts even when the order is cancelled later');

select is((select sum(received + tips) from app.money_day_figures(:tenant_a, array[:a_branch_parent, :a_branch_child]::uuid[], :today - 29, :today)),
          (select sum(signed_amount) from public.payments where tenant_id = :tenant_a and business_date between :today - 29 and :today),
          'received and tips together are every payment row');
select is((select sum(billed) from app.money_day_figures(:tenant_a, array[:a_branch_parent, :a_branch_child]::uuid[], :today - 29, :today)),
          (select sum(amount) from public.invoice_rows where tenant_id = :tenant_a and business_date between :today - 29 and :today),
          'billed is every bill row');
select is((select sum(handed_over) from app.money_day_figures(:tenant_a, array[:a_branch_parent, :a_branch_child]::uuid[], :today - 29, :today)),
          (select sum(case kind when 'reverse' then -amount else amount end) from public.cash_handovers where tenant_id = :tenant_a and business_date between :today - 29 and :today),
          'handed over is every handover less the ones taken back');

-- The delivery fee is typed once and then replaced: a day counts by how much it moved that day.
insert into public.delivery_fees (tenant_id, branch_id, job_id, bill_id, is_customer_paying, amount, reason, business_date, request_key, created_by, created_at)
select :tenant_a, j.branch_id, j.id, j.id, true, v.amount, v.reason, :today - v.day, gen_random_uuid(), :a_reception, pg_temp.noon(v.day)
from (values ('PD-950001', 60::numeric, null, 9), ('PD-950001', 40, 'Nearer than typed', 7), ('PD-950003', 25, null, 5)) v(job, amount, reason, day)
join public.jobs j on j.job_number = v.job and j.tenant_id = :tenant_a;
select is((pg_temp.day(9, :a_branch_parent) ->> 'delivery_fees')::numeric, 60.00, 'delivery fees billed the day they are typed');
select is((pg_temp.day(9, :a_branch_parent) ->> 'billed')::numeric, 1600.00, 'and never mixed with the bills');
select is((pg_temp.day(7, :a_branch_parent) ->> 'delivery_fees')::numeric, -20.00, 'a fee replaced two days later moves that day, not the first');
select is((pg_temp.day(5, :a_branch_parent) ->> 'delivery_fees')::numeric, 25.00, 'what was billed on a day stays, also when the order is cancelled the day after');

-- The urgent surcharge moves in the same way, per order.
insert into public.urgent_surcharges (tenant_id, branch_id, job_id, bill_id, is_urgent, amount, business_date, request_key, created_by, created_at)
select :tenant_a, j.branch_id, j.id, j.id, v.amount > 0, v.amount, :today - v.day, gen_random_uuid(), :a_reception, pg_temp.noon(v.day)
from (values ('PD-950001', 100::numeric, 9), ('PD-950001', 0, 8)) v(job, amount, day)
join public.jobs j on j.job_number = v.job and j.tenant_id = :tenant_a;
select is((pg_temp.day(9, :a_branch_parent) ->> 'surcharges')::numeric, 100.00, 'urgent surcharges billed the day they are set');
select is((pg_temp.day(8, :a_branch_parent) ->> 'surcharges')::numeric, -100.00, 'and taken off the day they are switched off');

-- Pay Later, points and prepaid balance settle a bill but bring no money in.
set constraints all immediate;
alter table public.payments disable trigger user;
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, collected_by_staff_id, is_desk_collection,
                             business_date, request_key, created_by, created_at)
select :tenant_a, j.branch_id, j.id, j.id, 'final', m.id, false, 77, :a_reception, true, :today - 11, gen_random_uuid(), :a_reception, pg_temp.noon(11)
from public.jobs j, public.payment_modes m
where j.job_number = 'PD-950004' and j.tenant_id = :tenant_a and m.tenant_id = :tenant_a and m.base_key in ('pay_later', 'loyalty_points', 'prepaid_balance', 'upi');
alter table public.payments enable trigger user;
select is((pg_temp.day(11, :a_branch_parent) ->> 'received')::numeric, 308.00, 'received counts every way of paying');
select is((pg_temp.day(11, :a_branch_parent) ->> 'money_in')::numeric, 77.00, 'money in counts only what really came in');
select is((pg_temp.day(9, :a_branch_parent) ->> 'money_in')::numeric, 900.00, 'and is the same as received on a day without those, tips left out');

-- ---------------------------------------------------------------------- the Money overview draws the same figures
create function pg_temp.drawn(p_user uuid, p_branch uuid, p_days int, p_key text) returns numeric
language sql as $$
  select sum((x ->> p_key)::numeric)
  from jsonb_array_elements(pg_temp.read_as(p_user, format('select public.money_overview_days(%L)', p_branch)) -> 'rows') x
  where p_days is null or (x ->> 'business_date')::date = app.tenant_today('d1000000-0000-4000-8000-000000000000') - p_days $$;
select is(pg_temp.drawn(:a_owner, :a_branch_parent, 9, 'money_in'), 900.00, 'money overview: money in that day, tips left out');
select is(pg_temp.drawn(:a_owner, :a_branch_parent, 9, 'tip_amount'), 30.00, 'money overview: tips on their own');
select is(pg_temp.drawn(:a_owner, null, null, 'money_in'),
  (select sum(money_in) from app.money_day_figures(:tenant_a, array(select id from public.branches where tenant_id = :tenant_a), :today - 13, :today)),
  'money overview: all its days equal the shared figures');
select is(pg_temp.drawn(:a_owner, null, null, 'tip_amount'),
  (select sum(tips) from app.money_day_figures(:tenant_a, array(select id from public.branches where tenant_id = :tenant_a), :today - 13, :today)),
  'and so do its tips');
select is(pg_temp.read_as(:a_owner, 'select public.money_overview_days(null)') ->> 'today', (:today)::text, 'it ends on the company''s today');
-- An order put on Pay Later and paid two days later is one sum of money, on the day it is paid.
savepoint later;
create temp table drawn_before as select pg_temp.drawn(:a_owner, :a_branch_parent, d, 'money_in') as v, d from unnest(array[4, 2]) d;
set constraints all immediate;
alter table public.payments disable trigger user;
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, collected_by_staff_id, is_desk_collection,
                             business_date, request_key, created_by, created_at)
select :tenant_a, j.branch_id, j.id, j.id, x.kind, m.id, x.cash, 640, :a_reception, true, :today - x.day, gen_random_uuid(), :a_reception, pg_temp.noon(x.day)
from (values ('final', 'pay_later', false, 4), ('pay_later_settlement', 'cash', true, 2)) x(kind, mode, cash, day)
join public.jobs j on j.job_number = 'PD-950004' and j.tenant_id = :tenant_a
join public.payment_modes m on m.tenant_id = :tenant_a and m.base_key = x.mode;
alter table public.payments enable trigger user;
select is(coalesce(pg_temp.drawn(:a_owner, :a_branch_parent, 4, 'money_in'), 0) - coalesce((select v from drawn_before where d = 4), 0), 0.00, 'money overview: nothing came in on the day an order was put on Pay Later');
select is(coalesce(pg_temp.drawn(:a_owner, :a_branch_parent, 2, 'money_in'), 0) - coalesce((select v from drawn_before where d = 2), 0), 640.00, 'and the whole sum on the day it was paid');
rollback to later;
delete from public.staff_branches where staff_id = :a_manager;
delete from public.branch_managers where staff_id = :a_manager;
insert into public.staff_branches (tenant_id, staff_id, branch_id) values (:tenant_a, :a_manager, :a_branch_child);
select is(pg_temp.read_as(:a_manager, format('select public.money_overview_days(%L)', :a_branch_parent)), null, 'a person limited to one location gets nothing for another');
select is(pg_temp.drawn(:a_manager, null, null, 'money_in'), pg_temp.drawn(:a_owner, :a_branch_child, null, 'money_in'), 'and only that location when asking for all');
select is(pg_temp.read_as(:a_field1, 'select public.money_overview_days(null)'), null, 'without "View all cash" nothing is drawn');
select is(pg_temp.read_as(:a_owner, format('select public.money_overview_days(%L)', :b_branch)), null, 'nor another company');
select ok(not has_function_privilege('anon', 'public.money_overview_days(uuid)', 'execute'), 'and never without signing in');

-- ---------------------------------------------------------------------- the dashboard uses the same rule
select is(((pg_temp.read_as(:a_owner, format('select public.dashboard_day(%L, %L)', :today - 9, :a_branch_parent)) -> 'groups' -> 0 -> 'totals') ->> 'sales')::numeric,
          900.00, 'dashboard: the same recorded sales');
select is(((pg_temp.read_as(:a_owner, format('select public.dashboard_day(%L, %L)', :today - 5, :a_branch_parent)) -> 'groups' -> 0 -> 'totals') ->> 'sales')::numeric,
          0.00, 'dashboard: the cancelled order is not a sale there either');
select is(((pg_temp.read_as(:a_owner, format('select public.dashboard_day(%L, %L)', :today - 5, :a_branch_parent)) -> 'groups' -> 0 -> 'totals') ->> 'completed')::int,
          0, 'dashboard: nor a completed order');

-- ---------------------------------------------------------------------- nobody reads the rules directly
select is_empty($$ select t, r from (values ('app.fig_orders'), ('app.fig_payments'), ('app.fig_money_lines')) v(t), (values ('anon'), ('authenticated')) x(r)
                   where has_table_privilege(r, t, 'select') $$, 'the figure views are for the reviewed functions only');
select ok(not has_function_privilege('authenticated', 'app.money_day_figures(uuid, uuid[], date, date)', 'execute'),
          'signed-in people cannot ask for another company''s figures');

select * from finish();
rollback;
