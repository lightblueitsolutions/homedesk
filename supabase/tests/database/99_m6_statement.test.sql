-- M6: the month-end statement (DL-6020 to DL-6023). Every line against the rows written directly and
-- against the report it opens; the closed days and the statement say the same; who sees what; the
-- file; the switch that hides "what is left".
begin;
\ir _fixtures.psql
\ir _m5_month.psql
select no_plan();
\set parent '''{"branch_id": "d1b00000-0000-4000-8000-000000000001"}'''
create function pg_temp.payload(p_user uuid, p_from date, p_to date) returns jsonb
language sql as $$ select pg_temp.read_as(p_user, format('select public.report_month_statement(%L, %L)', p_from, p_to)) $$;
create function pg_temp.save_left(p_user uuid, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform public.keyed_action('month_statement_action', (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid, '198.51.100.62', 'save_left', p_args, gen_random_uuid()::text);
  return 'saved';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return coalesce(nullif(v_hint, ''), v_state);
end;
$$;
create function pg_temp.st(p_user uuid, p_filters jsonb default '{"branch_id": "d1b00000-0000-4000-8000-000000000001"}') returns jsonb
language sql as $$ select pg_temp.run(p_user, 'month_statement', p_filters) -> 'payload' $$;

-- What the month of the other tests does not have: Pay Later, points, a delivery fee, a surcharge, cash
-- handed over, a voucher, incentives, driver pay and what somebody earned by bringing a customer.
insert into public.delivery_fees (tenant_id, branch_id, job_id, bill_id, is_customer_paying, amount, reason, business_date, request_key, created_by, created_at)
select :tenant_a, j.branch_id, j.id, j.id, true, v.amount, v.reason, :today - v.day, gen_random_uuid(), :a_reception, pg_temp.noon(v.day)
from (values (60::numeric, null, 9), (40, 'Nearer than typed', 7)) v(amount, reason, day) join public.jobs j on j.job_number = 'PD-950001';
insert into public.urgent_surcharges (tenant_id, branch_id, job_id, bill_id, is_urgent, amount, business_date, request_key, created_by, created_at)
select :tenant_a, j.branch_id, j.id, j.id, true, 25, :today - 8, gen_random_uuid(), :a_reception, pg_temp.noon(8) from public.jobs j where j.job_number = 'PD-950002';
update public.tenant_settings set is_pay_later_on = true where tenant_id = :tenant_a;
insert into public.wallets (tenant_id, customer_id, pay_later_limit_amount) values (:tenant_a, :c1, 5000) on conflict do nothing;
-- Written directly, as the tests of the figures do: the rules of using points and Pay Later are not what is tested here.
set constraints all immediate;
alter table public.payments disable trigger user;
insert into public.payments (id, tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, collected_by_staff_id, is_desk_collection, business_date, request_key, created_by, created_at)
select v.id::uuid, :tenant_a, j.branch_id, j.id, j.id, v.kind, pg_temp.mode(:tenant_a, v.mode), v.mode = 'cash', v.amount, :a_reception, true, :today - v.day, gen_random_uuid(), :a_reception, pg_temp.noon(v.day)
from (values ('d6fc0000-0000-4000-8000-000000000001', 'final', 'pay_later', 80::numeric, 5), ('d6fc0000-0000-4000-8000-000000000002', 'final', 'loyalty_points', 15, 5),
             ('d6fc0000-0000-4000-8000-000000000003', 'pay_later_settlement', 'cash', 30, 3)) v(id, kind, mode, amount, day)
join public.jobs j on j.job_number = 'PD-950004';
insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, entry_kind, amount, job_id, payment_id, reason, business_date, request_key, created_by)
select :tenant_a, :a_branch_parent, w.id, w.customer_id, v.kind, v.amount, case when v.pay is not null then pg_temp.job('PD-950004') end, v.pay::uuid, v.reason, :today - v.day, gen_random_uuid(), :a_manager
from (values (1, 'charge', 80::numeric, 'd6fc0000-0000-4000-8000-000000000001', null, 5), (2, 'settlement', 30, 'd6fc0000-0000-4000-8000-000000000003', null, 3),
             (3, 'write_off', 10, null, 'Moved away', 2)) v(n, kind, amount, pay, reason, day)
join public.wallets w on w.tenant_id = :tenant_a and w.customer_id = :c1 order by v.n;
-- The same customer owes at another location too, and paid something back here that was added there.
insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, entry_kind, amount, reason, business_date, request_key, created_by)
select :tenant_a, :a_branch_child, w.id, w.customer_id, 'write_off', 7, 'Rounded', :today - 1, gen_random_uuid(), :a_manager
from public.wallets w where w.tenant_id = :tenant_a and w.customer_id = :c1;
alter table public.payments enable trigger user;
insert into public.cash_handovers (tenant_id, branch_id, kind, from_external_driver_id, received_by_staff_id, amount, business_date, request_key, created_by)
values (:tenant_a, :a_branch_parent, 'external_driver', (select id from public.external_drivers where tenant_id = :tenant_a order by id limit 1), :a_reception, 200, :today - 7, gen_random_uuid(), :a_reception);
-- The demo data has incentives of the day it was loaded. Loaded just before midnight in India and read
-- just after it, they are yesterday's and belong in the statement.
select coalesce(sum(l.amount), 0) as demo_incentives from public.incentive_lines l
where l.tenant_id = :tenant_a and l.branch_id = :a_branch_parent and l.earned_on < :today and l.status <> 'rejected' \gset
insert into public.incentive_rules (id, tenant_id, rule_name, workspace_ids, basis, percent, active_from, is_active, created_by)
values ('d6a00000-0000-4000-8000-000000000001', :tenant_a, 'Statement rule', array[:ws_pd]::uuid[], 'percent_of_sales', 10, :today - 60, true, :a_owner);
insert into public.incentive_lines (tenant_id, branch_id, workspace_id, job_id, rule_id, staff_id, line_kind, amount, status, earned_on)
select :tenant_a, j.branch_id, j.workspace_id, j.id, 'd6a00000-0000-4000-8000-000000000001', :a_field1, 'earning', 90, 'approved', :today - 9 from public.jobs j where j.job_number = 'PD-950001';
insert into public.incentive_lines (tenant_id, branch_id, workspace_id, job_id, rule_id, staff_id, line_kind, amount, status, earned_on, decided_by, decided_at, reject_reason)
select :tenant_a, j.branch_id, j.workspace_id, j.id, 'd6a00000-0000-4000-8000-000000000001', :a_field2, 'earning', 70, 'rejected', :today - 8, :a_owner, now(), 'Not earned' from public.jobs j where j.job_number = 'PD-950002';
insert into public.driver_payouts (tenant_id, branch_id, staff_id, job_id, calculated_amount, tip_amount, business_date, request_key)
select :tenant_a, j.branch_id, :a_field2, j.id, 45, 30, :today - 9, gen_random_uuid() from public.jobs j where j.job_number = 'PD-950001';

insert into public.vouchers (id, tenant_id, name, kind, value_amount, workspace_ids, branch_ids, how_applied, valid_from, valid_to, apply_role_ids, created_by)
select 'd6b00000-0000-4000-8000-000000000001', :tenant_a, 'Statement offer', 'flat_off', 60, array[:ws_pd]::uuid[], array[:a_branch_parent]::uuid[], 'staff_picks', now() - interval '30 days', now() + interval '20 days',
       array[(select role_id from public.staff_profiles where id = :a_owner)], :a_owner;
select set_config('app.voucher_writer', 'on', true);
insert into public.voucher_uses (tenant_id, branch_id, voucher_id, job_id, customer_id, entry_kind, discount_amount, request_key, created_by, created_at)
select :tenant_a, :a_branch_parent, 'd6b00000-0000-4000-8000-000000000001', pg_temp.job(v.job), v.cust::uuid, 'use', v.amount, gen_random_uuid(), :a_manager, pg_temp.noon(9)
from (values ('PD-950001', :c1, 60)) v(job, cust, amount);

create temp table s as select pg_temp.st(:a_owner) as v;
select isnt(v, null, 'the statement opens for the Owner') from s;

-- ======================================================================== billed
select is((v #>> '{billed,written}')::numeric, 2949.50, 'bills as they were written') from s;
select is((v #>> '{billed,corrections}')::numeric, -100.00, 'and their corrections') from s;
select is((v #>> '{billed,delivery_fees}')::numeric, 40.00, 'delivery fees, by how much they moved') from s;
select is((v #>> '{billed,surcharges}')::numeric, 25.00, 'urgent surcharges') from s;
select is((v #>> '{billed,total}')::numeric, 2914.50, 'altogether') from s;
select is((v #>> '{billed,cancelled}')::numeric, 999.00, 'how much of it is on orders cancelled by now') from s;
select is((select string_agg((w ->> 'total'), ' ' order by (w ->> 'total')::numeric desc) from s, jsonb_array_elements(v #> '{billed,workspaces}') w), '2599.00 250.50', 'by workspace');
select is((select sum((w ->> 'total')::numeric) from s, jsonb_array_elements(v #> '{billed,workspaces}') w), (v #>> '{billed,written}')::numeric + (v #>> '{billed,corrections}')::numeric, 'the workspaces add up') from s;

-- ======================================================================== received
create temp table c as select pg_temp.run(:a_owner, 'collections', :parent) as v;
select is((s.v #>> '{received,total}')::numeric, pg_temp.total(c.v, 'net'), 'received, the same as the collections report') from s, c;
select is((s.v #>> '{received,money_in}')::numeric, pg_temp.total(c.v, 'money_in'), 'money in, the same as the report') from s, c;
select is((s.v #>> '{received,refunds}')::numeric, -1199.00, 'refunds') from s;
select is((s.v #>> '{received,corrections}')::numeric, -40.00, 'corrections of payments') from s;
select is((s.v ->> 'tips')::numeric, 30.00, 'tips stand on their own') from s;
select is((select string_agg(m ->> 'key' || ' ' || (m ->> 'total'), ', ' order by m ->> 'key') from s, jsonb_array_elements(v #> '{received,modes}') m),
  'card 500.00, cash 880.50, loyalty_points 15.00, pay_later 80.00, upi 400.00', 'by payment mode');
select is((select string_agg(m ->> 'key', ', ' order by m ->> 'key') from s, jsonb_array_elements(v #> '{received,modes}') m where not (m ->> 'is_money')::boolean),
  'loyalty_points, pay_later', 'and which of them bring no money');
select is((s.v #>> '{received,total}')::numeric - 95, (s.v #>> '{received,money_in}')::numeric, 'Pay Later and points are received, but no money') from s;

-- ======================================================================== discounts, cash, owed
select is((v #>> '{discounts,points}')::numeric, 15.00, 'paid with points') from s;
select is((v #>> '{discounts,vouchers}')::numeric, 60.00, 'the offers that were used') from s;
select is((v #>> '{cash,received}')::numeric, 880.50, 'cash received') from s;
select is((v #>> '{cash,handed_over}')::numeric, 200.00, 'cash handed over') from s;
select is(jsonb_build_object('charged', v #> '{pay_later,charged}', 'paid_back', v #> '{pay_later,paid_back}', 'written_off', v #> '{pay_later,written_off}', 'other', v #> '{pay_later,other}'),
  '{"charged": 80.00, "paid_back": 30.00, "written_off": 10.00, "other": 0}'::jsonb, 'Pay Later in the month') from s;
select is((v #>> '{owed,pay_later}')::numeric, 140.00, 'owed on Pay Later now: only what was added and not paid back at this location (100 of it from before)') from s;
select is((select sum((pg_temp.st(:a_owner, jsonb_build_object('branch_id', b)) #>> '{owed,pay_later}')::numeric) from unnest(array[:a_branch_parent, :a_branch_child]::uuid[]) b),
  pg_temp.total(pg_temp.run(:a_owner, 'pay_later', '{}'), 'balance'), 'and all locations together are what the Pay Later report says, nobody counted twice');
select is((v #>> '{owed,orders}')::numeric, (select coalesce(sum(b.balance) filter (where b.balance > 0), 0) from app.money_open_balances(:tenant_a, :a_branch_parent) b), 'owed on finished orders now, the same as Balance due') from s;

-- ======================================================================== staff pay and what is left
select is((v #>> '{incentives,earned}')::numeric, pg_temp.total(pg_temp.run(:a_owner, 'incentives', :parent), 'earned'), 'incentives, the same as their report') from s;
select is((v #>> '{incentives,earned}')::numeric, 90.00 + :demo_incentives, 'without the refused one') from s;
select is((v #>> '{driver_pay,pay}')::numeric, 45.00, 'driver pay, without the tips that are passed on') from s;
select is((v #>> '{driver_pay,tips}')::numeric, 30.00, 'which are named') from s;
select is((v #>> '{left,amount}')::numeric, (v #>> '{received,money_in}')::numeric - 90 - :demo_incentives - 45, 'what is left: money in, less incentives and driver pay') from s;
with r as (
  insert into public.referrals (tenant_id, branch_id, new_customer_id, promoter_id, first_job_id, created_by)
  select :tenant_a, :a_branch_parent, c.id, (select id from public.promoters where tenant_id = :tenant_a order by id limit 1), pg_temp.job('PD-950002'), :a_owner
  from public.customers c where c.tenant_id = :tenant_a and c.id not in (select new_customer_id from public.referrals) order by c.id limit 1
  returning *)
insert into public.promoter_pay_lines (tenant_id, branch_id, referral_id, job_id, promoter_id, staff_id, amount, status, earned_on, created_by)
select r.tenant_id, r.branch_id, r.id, r.first_job_id, r.promoter_id, null, 20, 'approved', :today - 8, :a_owner from r;
select is(jsonb_build_array(y.v #> '{incentives,promoters}', (y.v #>> '{left,amount}')::numeric), jsonb_build_array(20.00, (s.v #>> '{left,amount}')::numeric - 20), 'what people earned by bringing customers is staff pay too')
from s, (select pg_temp.st(:a_owner) as w) x, lateral (select x.w as v) y;

-- ======================================================================== the closed days
select is(jsonb_array_length(v #> '{open_days,0,days}'), 6, 'every day with money that nobody closed is named') from s;
create temp table closed as
select d::date as day, app.money_day_checklist(:tenant_a, :a_branch_parent, d::date) as sheet from generate_series(:today - 20, :today - 1, interval '1 day') d;
select is((v #>> '{billed,total}')::numeric, (select sum((sheet #>> '{billed,invoices}')::numeric + (sheet #>> '{billed,delivery_fees}')::numeric + (sheet #>> '{billed,surcharges}')::numeric) from closed),
  'billed, the same as all day closes of the month together') from s;
select is((v #>> '{received,total}')::numeric, (select sum((m ->> 'amount')::numeric) from closed, jsonb_array_elements(sheet -> 'received') m), 'received too') from s;
select is((v ->> 'tips')::numeric, (select sum((sheet ->> 'tips')::numeric) from closed), 'tips too') from s;
select is((v #>> '{cash,handed_over}')::numeric, (select sum((sheet ->> 'handed_over')::numeric) from closed), 'and what was handed over') from s;
select set_config('request.jwt.claims', '', true);
insert into public.day_closes (tenant_id, branch_id, business_date, expected_desk_cash_amount, counted_desk_cash_amount, difference_reason, checklist, request_key, created_by)
select :tenant_a, :a_branch_parent, day, 100, case when day = :today - 9 then 90 else 100 end, case when day = :today - 9 then 'Ten short' end, sheet, gen_random_uuid(), :a_cashier from closed;
select is(jsonb_array_length(v -> 'open_days'), 0, 'all closed: no day is named') from (select pg_temp.st(:a_owner) as v) x;
select is((v #>> '{cash,difference}')::numeric, -10.00, 'cash that was short at the counts') from (select pg_temp.st(:a_owner) as v) x;

-- ======================================================================== who sees what
select is(pg_temp.st(:a_reception), null, 'not without "View money reports"');
select is(pg_temp.st(:a_field1), null, 'nor for field staff');
select is(pg_temp.st(:b_owner), null, 'another company gets nothing');
select isnt(pg_temp.st(:a_manager), null, 'a branch manager opens it for their location');
select isnt(pg_temp.st(:a_cashier), null, 'and a cashier');
select is((pg_temp.st(:b_owner, '{}') #>> '{billed,written}')::numeric, 8888.00, 'only its own month');
-- The whole month of a person who may compare: all locations of one type together.
select is((pg_temp.st(:a_owner, jsonb_build_object('type_label', (select type_label from public.branches where id = :a_branch_child))) ->> 'branch_id'), (:a_branch_child)::text, 'a type is answered with its own locations, and a type is never added to another');
select is(pg_temp.st(:a_manager, jsonb_build_object('branch_id', :b_branch)), null, 'nor another company''s location by its id');
select is(pg_temp.payload(:a_owner, :today - 1, :today - 5), null, 'turned-around days are refused');
select is(pg_temp.payload(:a_owner, '1900-01-01', '9999-12-31'), null, 'and more than five years');
-- Two locations of one type: added up; staff pay only for who may see it at both.
savepoint two_places;
update public.branches set type_label = (select type_label from public.branches where id = :a_branch_parent) where id = :a_branch_child;
create temp table two as
select pg_temp.st(:a_owner, jsonb_build_object('type_label', (select type_label from public.branches where id = :a_branch_parent))) as v,
       pg_temp.st(:a_owner) as p, pg_temp.st(:a_owner, jsonb_build_object('branch_id', :a_branch_child)) as c;
select is(v -> 'branch_id', 'null'::jsonb, 'two locations together name no single one') from two;
select ok((v #>> path)::numeric = (p #>> path)::numeric + (c #>> path)::numeric, 'both together: ' || path::text)
from two, unnest(array['{billed,total}', '{received,total}', '{received,money_in}', '{tips}', '{cash,received}', '{owed,orders}', '{owed,pay_later}', '{incentives,earned}', '{driver_pay,pay}', '{left,amount}']::text[]) x(t), lateral (select t::text[] as path) y;
rollback to two_places;
savepoint inc;
delete from public.role_permissions where tenant_id = :tenant_a and permission_key like 'earnings.%' and permission_key <> 'earnings.settle_driver_payouts'
  and role_id = (select role_id from public.staff_profiles where id = :a_cashier);
select is(jsonb_build_array(v -> 'incentives', v #> '{left,amount}', v #> '{left,why}'), '[null, null, "staff_pay"]'::jsonb, 'without the right to incentives: no incentives and no "left"')
from (select pg_temp.st(:a_cashier) as v) x;
rollback to inc;
-- Staff pay belongs to who may see it: without that right the lines, and what is left, are not sent.
delete from public.role_permissions where tenant_id = :tenant_a and permission_key in ('earnings.settle_driver_payouts')
  and role_id = (select role_id from public.staff_profiles where id = :a_cashier);
select is(jsonb_build_array(v -> 'driver_pay', v #> '{left,amount}', v #> '{left,why}'), '[null, null, "staff_pay"]'::jsonb, 'without the right to driver pay: no driver pay, and no "left" to work it out from')
from (select pg_temp.st(:a_cashier) as v) x;

-- ======================================================================== hiding what is left
select is(pg_temp.st(:a_owner) #>> '{left,why}', null, 'shown at the start');
select is(pg_temp.save_left(:a_manager, '{"is_shown": false}'), 'not_allowed', 'only the Owner can hide it');
select is(pg_temp.save_left(:a_owner, '{"is_shown": "no"}'), 'value_invalid', 'on or off, nothing else');
select is(pg_temp.save_left(:a_owner, '{"is_shown": false}'), 'saved', 'the Owner hides it');
select ok((select is_month_left_shown from public.tenant_settings where tenant_id = :tenant_b), 'the other company is not touched');
select ok(exists (select 1 from public.activity_log where tenant_id = :tenant_a and record_type = 'tenant_settings' and new_values ? 'is_month_left_shown'), 'and it is in the activity log');
select is(jsonb_build_array(v #> '{left,amount}', v #> '{left,why}'), '[null, "hidden"]'::jsonb, 'switched off: the amount is not even sent') from (select pg_temp.st(:a_owner) as v) x;

select ok(not has_function_privilege('anon', 'public.report_month_statement(date,date,uuid,text)', 'execute'), 'nobody reads it without signing in');
select ok(not has_function_privilege('authenticated', 'public.month_statement_action(uuid,inet,text,jsonb)', 'execute'), 'nor saves around the one-time key');
select ok(not has_function_privilege('authenticated', 'app.money_days_open(uuid,uuid[],date,date)', 'execute'), 'nor calls the inner function');

select * from finish();
rollback;
