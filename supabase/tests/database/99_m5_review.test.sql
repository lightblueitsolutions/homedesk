-- M5: what the reviews of the reports found, each one a rule with its own proof (docs/reports.md).
-- Figures: driver pay shared by order, cash held, Pay Later at a closed location, sales in the offer
-- and campaign reports, payments without an order, corrections, late orders, new and returning.
-- Rights: an area switched off at a location, complaints, leads on the dashboard, colleagues who may
-- not be seen, own reports whose base changed, files of a removed customer, files left in the store.
begin;
\ir _fixtures.psql
\ir _m5_month.psql
\ir _m5_make.psql
select no_plan();

\set parent '''{"branch_id": "d1b00000-0000-4000-8000-000000000001"}'''
\set child '''{"branch_id": "d1b00000-0000-4000-8000-000000000002"}'''

-- A report over the last twenty days and today, up to 200 rows.
create function pg_temp.k(p_user uuid, p_key text, p_f jsonb default '{}') returns jsonb language sql as
$$ select pg_temp.run(p_user, p_key, jsonb_build_object('to', pg_temp.d(0)) || p_f, 1, 200) $$;
create function pg_temp.own(p_user uuid, p_base text, p_cols text[], p_f jsonb default '{}') returns jsonb language sql as
$$ select pg_temp.read_as(p_user, format('select public.own_report_preview(%L, %L, %L, 1, 200)', p_base, p_cols,
     jsonb_build_object('from', pg_temp.d(20), 'to', pg_temp.d(0)) || p_f)) $$;
create function pg_temp.more(p_user uuid, p_branch uuid default null) returns jsonb language sql as
$$ select pg_temp.read_as(p_user, format('select public.dashboard_more(%L, %L, %L)', pg_temp.d(20), pg_temp.d(0), p_branch)) $$;
create function pg_temp.section(p_run jsonb, p_key text) returns jsonb language sql as
$$ select s from jsonb_array_elements(p_run -> 'sections') s where s ->> 'key' = p_key $$;
\set driver '''d1f10000-0000-4000-8000-000000000001'''

-- ======================================================================== driver pay, by order
savepoint s;
insert into public.trips (tenant_id, branch_id) values (:tenant_a, :a_branch_parent) returning id as t1 \gset
select pg_temp.mkjob('PD-961001', :a_branch_parent, :c1, 6, 'completed', :'t1') as j1 \gset
select pg_temp.mkjob('PD-961002', :a_branch_parent, :c1, 6, 'completed', :'t1') as j2 \gset
select pg_temp.mkjob('PD-961003', :a_branch_parent, :c1, 5, 'cancelled') as j3 \gset
insert into public.delivery_fees (tenant_id, branch_id, job_id, bill_id, is_customer_paying, amount, business_date, request_key, created_by, created_at)
values (:tenant_a, :a_branch_parent, :'j1', :'t1', true, 60, pg_temp.d(6), gen_random_uuid(), :a_reception, pg_temp.noon(6));
select pg_temp.payout('payout', :driver, null, :'t1', null, 100, 6) as p1 \gset
update public.driver_payouts set status = 'approved', approved_at = now(), approved_by = :a_manager where id = :'p1';
select pg_temp.payout('correction', :driver, null, :'t1', null, -10, 3, '{"kind": "correction"}', :'p1') is not null as x \gset
select pg_temp.payout('correction', :driver, null, :'t1', null, 30, 3, '{"kind": "tip"}', :'p1') is not null as x \gset
select pg_temp.payout('payout', :driver, null, null, :'j3', 80, 5) is not null as x \gset

create temp table dp as
select x.n, pg_temp.run(:a_owner, x.k, jsonb_build_object('branch_id', :a_branch_parent, 'from', pg_temp.d(x.f), 'to', pg_temp.d(x.t))) as v
from (values ('person', 'driver_payouts', 6, 1), ('order', 'driver_payouts_by_order', 6, 1), ('first day', 'driver_payouts_by_order', 6, 6),
             ('later days', 'driver_payouts_by_order', 5, 1)) x(n, k, f, t);
select is(pg_temp.total((select v from dp where n = 'first day'), 'fee_share'), 60.00, 'the delivery fee counts on the day of the trip''s pay');
select is(pg_temp.total((select v from dp where n = 'later days'), 'fee_share'), 0.00, 'a later correction or late tip does not count the fee again');
select is(pg_temp.total((select v from dp where n = 'later days'), 'fee_share') + pg_temp.total((select v from dp where n = 'first day'), 'fee_share'),
          pg_temp.total((select v from dp where n = 'order'), 'fee_share'), 'two halves of a period add up to the whole');
select is(pg_temp.total((select v from dp where n = 'order'), 'payable'), pg_temp.total((select v from dp where n = 'person'), 'payable'),
          'pay by order adds up to pay by person, the pay for a cancelled order too');
select is(pg_temp.cell((select v from dp where n = 'later days'), 'order', 'PD-961003', 'pay_share')::numeric, 80.00, 'pay for a trip whose order was cancelled stays in the report');
select is(pg_temp.total((select v from dp where n = 'person'), 'calculated') - (select coalesce(sum(calculated_amount), 0) from public.driver_payouts
            where tenant_id = :tenant_a and branch_id = :a_branch_parent and business_date between pg_temp.d(6) and pg_temp.d(1)), -30.00,
          'a tip that came after approval is not calculated pay');
select is(pg_temp.total((select v from dp where n = 'person'), 'calculated') + pg_temp.total((select v from dp where n = 'person'), 'tips'),
          pg_temp.total((select v from dp where n = 'person'), 'payable'), 'calculated pay and tips add up to what is payable');
select is(pg_temp.total((select v from dp where n = 'order'), 'net_cost'),
          pg_temp.total((select v from dp where n = 'order'), 'pay_share') - pg_temp.total((select v from dp where n = 'order'), 'fee_share'),
          'the net cost leaves out tips: they are the customer''s money');
-- Two drivers on one order.
select pg_temp.mkjob('PD-965001', :a_branch_parent, :c1, 2, 'completed') as j4 \gset
select pg_temp.payout('payout', :driver, null, null, :'j4', 50, 2) is not null as x \gset
select pg_temp.payout('payout', null, :a_field2, null, :'j4', 70, 2) is not null as x \gset
select is(pg_temp.total(pg_temp.k(:a_owner, 'driver_payouts_by_order', jsonb_build_object('branch_id', :a_branch_parent, 'staff_id', :a_field2)), 'payable'),
          pg_temp.total(pg_temp.k(:a_owner, 'driver_payouts', jsonb_build_object('branch_id', :a_branch_parent, 'staff_id', :a_field2)), 'payable'),
          'one person chosen: only their pay, not the other driver''s on the same order');
rollback to s;

-- ======================================================================== cash
savepoint s;
create temp table held as select (app.money_staff_cash(:tenant_a, :a_manager)).cash_in_hand_amount as before;
select pg_temp.mkjob('PD-960001', :a_branch_parent, :c1, 6, 'new') as j1 \gset
select pg_temp.mkjob('PD-960002', :a_branch_child, :c1, 5, 'new') as j2 \gset
select pg_temp.pay(:'j1', 'advance', 'cash', 500, 0, :a_manager) is not null as x \gset
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, collected_by_staff_id, is_desk_collection, business_date, request_key, created_by, created_at)
select tenant_id, branch_id, id, id, 'advance', pg_temp.mode(:tenant_a, 'cash'), true, 200, :a_manager, false, pg_temp.d(0), gen_random_uuid(), :a_manager, pg_temp.noon(0) + interval '9 hours'
from public.jobs where id = :'j2';
create temp table ch as select pg_temp.k(:a_owner, 'cash_handover', :parent) as par, pg_temp.k(:a_owner, 'cash_handover', :child) as chi;
select is(pg_temp.cell(chi, 'person', (select full_name from public.staff_profiles where id = :a_manager), 'held')::numeric, (select before + 700 from held),
  'cash held stands at the location where the person last collected') from ch;
select is(pg_temp.cell(par, 'person', (select full_name from public.staff_profiles where id = :a_manager), 'held'), null, 'and not at the other one as well') from ch;
select ok(pg_temp.cell(par, 'person', (select full_name from public.staff_profiles where id = :a_manager), 'collected')::numeric >= 500, 'what was collected there is still shown') from ch;
select is((select sum((g -> 'cash' ->> 'held')::numeric) from jsonb_array_elements(pg_temp.more(:a_owner) -> 'groups') g),
          pg_temp.total(par, 'held') + pg_temp.total(chi, 'held'), 'the dashboard''s blocks together are the two locations together') from ch;
select is((pg_temp.more(:a_owner, :a_branch_parent) -> 'groups' -> 0 -> 'cash' ->> 'held')::numeric, pg_temp.total(par, 'held'), 'and one location is the same in both') from ch;
-- Cash handed over where the person never collected.
insert into public.cash_handovers (tenant_id, branch_id, kind, from_external_driver_id, received_by_staff_id, amount, business_date, request_key, created_by, created_at)
values (:tenant_a, :a_branch_child, 'external_driver', :driver, :a_manager, 70, pg_temp.d(3), gen_random_uuid(), :a_manager, pg_temp.noon(3));
select is(pg_temp.total(pg_temp.k(:a_owner, 'driver_cash', :child), 'handed_over') + pg_temp.total(pg_temp.k(:a_owner, 'cash_handover', :child), 'handed_over'),
          pg_temp.total(pg_temp.k(:a_owner, 'day_end', :child), 'handed_over'), 'cash handed over is the same in the cash reports and the day end, also where nothing was collected');
rollback to s;

-- ======================================================================== Pay Later at a closed location
savepoint s;
insert into public.branches (id, tenant_id, name, trade_name, type_label, address, address_line1, phone, country_code, pin_code, state_code, city, branch_code)
select 'd1b00000-0000-4000-8000-0000000000f1', tenant_id, 'Old Place', 'Old Place', type_label, address, address_line1, '+914842000099', country_code, pin_code, state_code, city, '091'
from public.branches where id = :a_branch_parent;
update public.tenant_settings set is_pay_later_on = true, pay_later_default_limit_amount = 5000 where tenant_id = :tenant_a;
insert into public.customers (tenant_id, mobile, name, source) values (:tenant_a, '+919722200201', 'Owes Old', 'phone') returning id as x \gset
select pg_temp.mkjob('PD-962001', 'd1b00000-0000-4000-8000-0000000000f1', :'x', 19, 'completed') as j1 \gset
select pg_temp.bill(:'j1', 500, 19) as b1 \gset
select pg_temp.pay(:'j1', 'final', 'pay_later', 500, 19, :a_reception, null, true) as pl \gset
insert into public.wallets (tenant_id, customer_id) values (:tenant_a, :'x');
insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, bucket, entry_kind, amount, job_id, payment_id, business_date, request_key, created_by, created_at)
select p.tenant_id, p.branch_id, w.id, w.customer_id, 'pay_later', 'charge', p.amount, p.job_id, p.id, p.business_date, gen_random_uuid(), p.created_by, p.created_at
from public.payments p, public.wallets w where p.id = :'pl' and w.customer_id = :'x';
select pg_temp.mkjob('PD-962002', 'd1b00000-0000-4000-8000-0000000000f1', :'x', 1, 'new') as j2 \gset
select pg_temp.pay(:'j2', 'advance', 'cash', 40, 1, null, :driver) is not null as ok \gset
create temp table owed as select pg_temp.more(:a_owner) as v;
update public.branches set is_active = false where id = 'd1b00000-0000-4000-8000-0000000000f1';
select is(pg_temp.more(:a_owner) -> 'pay_later', (select v -> 'pay_later' from owed), 'closing a location does not make what customers owe smaller on the dashboard');
select is((pg_temp.more(:a_owner) -> 'pay_later' ->> 'owed')::numeric, pg_temp.total(pg_temp.k(:a_owner, 'pay_later'), 'balance'), 'and it is the Pay Later report''s total');
select is((select jsonb_agg(g -> 'cash' order by g ->> 'type_label') from jsonb_array_elements(pg_temp.more(:a_owner) -> 'groups') g),
          (select jsonb_agg(g -> 'cash' order by g ->> 'type_label') from owed, jsonb_array_elements(v -> 'groups') g), 'nor the cash still held from there');
rollback to s;

-- ======================================================================== offers and campaigns
savepoint s;
select pg_temp.mkjob('PD-963001', :a_branch_parent, :c1, 6, 'cancelled') as j1 \gset
select pg_temp.mkjob('PD-963002', :a_branch_parent, :c1, 6, 'new') as j2 \gset
select pg_temp.mkjob('PD-963003', :a_branch_parent, :c1, 6, 'completed') as j3 \gset
select pg_temp.bill(:'j1', 5000, 6) as b, pg_temp.bill(:'j2', 700, 6) as b2, pg_temp.bill(:'j3', 90, 6) as b3 \gset
insert into public.leads (tenant_id, branch_id, owner_staff_id, mobile, name, source, campaign_name, status, converted_job_id, converted_at, created_by, created_at)
select :tenant_a, :a_branch_parent, :a_manager, m, 'x', 'campaign', 'Review week', 'converted', j::uuid, pg_temp.noon(6), :a_manager, pg_temp.noon(7)
from (values ('+919700007001', :'j1'), ('+919700007002', :'j2'), ('+919700007003', :'j3')) v(m, j);
create function pg_temp.offer(p_name text) returns uuid language sql as $$
  insert into public.vouchers (tenant_id, name, kind, value_amount, workspace_ids, branch_ids, how_applied, valid_from, valid_to, apply_role_ids, created_by)
  select 'd1000000-0000-4000-8000-000000000000', p_name, 'flat_off', 10, array(select id from public.workspaces where tenant_id = 'd1000000-0000-4000-8000-000000000000'),
         array['d1b00000-0000-4000-8000-000000000001'::uuid], 'staff_picks', now() - interval '20 days', now() + interval '20 days',
         array[(select role_id from public.staff_profiles where id = 'd1c00000-0000-4000-8000-000000000001')], 'd1c00000-0000-4000-8000-000000000001' returning id $$;
select pg_temp.offer('Review offer') as offer \gset
select set_config('app.voucher_writer', 'on', true) as x \gset
insert into public.voucher_uses (tenant_id, branch_id, voucher_id, job_id, customer_id, entry_kind, discount_amount, request_key, created_by, created_at)
select :tenant_a, :a_branch_parent, :'offer', j::uuid, :c1, 'use', 10, gen_random_uuid(), :a_manager, pg_temp.noon(6)
from (values (:'j1'), (:'j2'), (:'j3')) v(j);
create temp table cp as select pg_temp.k(:a_owner, 'campaigns', :parent) -> 'payload' as c, pg_temp.k(:a_owner, 'vouchers', :parent) -> 'payload' as v;
select is((select (x ->> 'sales')::numeric from cp, jsonb_array_elements(c -> 'lead_campaigns' -> 'rows') x where x ->> 'name' = 'Review week'), 90.00,
  'sales of a lead campaign: completed orders only, as everywhere');
select is((select (x ->> 'sales')::numeric from cp, jsonb_array_elements(c -> 'offers' -> 'rows') x where x ->> 'name' = 'Review offer'), 90.00, 'and of an offer');
select is((select (x ->> 'sales')::numeric from cp, jsonb_array_elements(v -> 'rows') x where x ->> 'name' = 'Review offer'), 90.00, 'and in the offers report');
insert into public.leads (tenant_id, branch_id, owner_staff_id, mobile, name, source, campaign_name, status, created_by, created_at)
select :tenant_a, :a_branch_parent, :a_manager, '+91970001' || lpad(i::text, 4, '0'), 'x', 'campaign', 'C ' || i, 'new', :a_manager, pg_temp.noon(7) from generate_series(1, 230) i;
select count(pg_temp.offer('O ' || i)) as x, count(pg_temp.mkjob('PD-' || (970000 + i), :a_branch_parent, :c1, 6, 'completed')) as y from generate_series(1, 510) i \gset
insert into public.voucher_uses (tenant_id, branch_id, voucher_id, job_id, customer_id, entry_kind, discount_amount, request_key, created_by, created_at)
select :tenant_a, :a_branch_parent, v.id, pg_temp.job('PD-' || (970000 + substr(v.name, 3)::int)), :c1, 'use', 1, gen_random_uuid(), :a_manager, pg_temp.noon(6) from public.vouchers v where v.tenant_id = :tenant_a and v.name like 'O %';
truncate cp;
insert into cp select pg_temp.k(:a_owner, 'campaigns', :parent) -> 'payload', pg_temp.k(:a_owner, 'vouchers', :parent) -> 'payload';
select ok((select count(*) from cp, jsonb_array_elements(c -> 'lead_campaigns' -> 'rows') x where x ->> 'name' like 'C %') = 230, 'no lead campaign is left out, however many there are');
select ok((select count(*) from cp, jsonb_array_elements(c -> 'offers' -> 'rows') x where x ->> 'name' like 'O %') = 510, 'nor an offer');
select ok((select count(*) from cp, jsonb_array_elements(v -> 'rows') x where x ->> 'name' like 'O %') = 510, 'nor in the offers report');
select is((select (c -> 'lead_campaigns' -> 'totals' ->> 'leads')::int from cp),
  (select count(*)::int from public.leads where tenant_id = :tenant_a and branch_id = :a_branch_parent and campaign_name is not null
     and created_at >= pg_temp.d(20)::timestamp at time zone 'Asia/Kolkata' and created_at < (pg_temp.d(0) + 1)::timestamp at time zone 'Asia/Kolkata'), 'and the total is every lead');
rollback to s;

-- ======================================================================== payments without an order
savepoint s;
select m.customer_id as mc, c.name as mname from public.customer_memberships m join public.customers c on c.id = m.customer_id
join public.payments p on p.customer_membership_id = m.id where m.tenant_id = :tenant_a limit 1 \gset
select is((pg_temp.section(pg_temp.k(:a_owner, 'customer_360', jsonb_build_object('customer_id', :'mc')), 'payments') -> 'totals' ->> 'amount')::numeric,
  (select sum(p.signed_amount) from public.payments p left join public.jobs j on j.id = p.job_id left join public.customer_memberships m on m.id = p.customer_membership_id
   where coalesce(j.customer_id, m.customer_id) = :'mc'), 'one customer''s payments include the membership they bought');
select is((select count(*)::int from jsonb_array_elements(pg_temp.own(:a_owner, 'payments', '{what,customer,received}',
    jsonb_build_object('branch_id', :a_branch_parent, 'from', pg_temp.d(400), 'to', pg_temp.d(0))) -> 'rows') r where r ->> 0 = 'membership_sale' and r ->> 1 is null), 0,
  'an own report over payments names the customer who bought a membership');
insert into public.customers (tenant_id, mobile, name, source, created_at) values (:tenant_a, '+919722200123', 'Night Customer', 'phone', '2026-12-10 01:30+05:30') returning id as nc \gset
select is(pg_temp.section(pg_temp.k(:a_owner, 'customer_360', jsonb_build_object('customer_id', :'nc')), 'details') -> 'rows' -> 0 ->> 6, '2026-12-10',
  '"since" is the day in the company''s time zone');
rollback to s;

-- ======================================================================== corrections, late orders, new and returning
savepoint s;
select pg_temp.mkjob('PD-966001', :a_branch_parent, :c1, 4, 'completed') as j1 \gset
select pg_temp.pay(:'j1', 'tip', 'cash', 20, 4, :a_field1) as tip \gset
select pg_temp.pay(:'j1', 'correction_minus', 'cash', 5, 4, :a_field1, null, false, :'tip') is not null as x \gset
select is(pg_temp.total(pg_temp.k(:a_owner, 'refunds_corrections', :parent), 'payment_correction'), pg_temp.total(pg_temp.k(:a_owner, 'collections', :parent), 'corrections'),
  'corrections of payments are the same amount in both reports');
select is(pg_temp.total(pg_temp.k(:a_owner, 'refunds_corrections', :parent), 'tip_correction'), (select sum(p.tip_amount) from app.fig_payments p where p.tenant_id = :tenant_a
  and p.branch_id = :a_branch_parent and p.kind like 'correction%' and p.business_date between pg_temp.d(20) and pg_temp.d(0)), 'and a corrected tip has its own column');
insert into public.customers (tenant_id, mobile, name, source) values (:tenant_a, '+919722200301', 'New One', 'phone') returning id as nc \gset
select pg_temp.mkjob('PD-964001', :a_branch_child, :'nc', 40, 'new') is not null as a, pg_temp.mkjob('PD-964002', :a_branch_child, :'nc', 9, 'new') is not null as b,
       pg_temp.mkjob('PD-964003', :a_branch_child, :'nc', 8, 'new') is not null as c \gset
create temp table nr as select pg_temp.k(:a_owner, 'customers_new_returning', :child::jsonb || jsonb_build_object('from', pg_temp.d(60))) as v;
select is((select sum((r ->> pg_temp.col(v, k))::numeric) from nr, jsonb_array_elements(v -> 'rows') r), (select pg_temp.total(v, k) from nr), 'the total row is the rows added up: ' || k)
from unnest(array['new_customers', 'new_orders', 'returning_orders', 'orders']) k;
insert into app.delay_alerts_sent (tenant_id, job_id, kind, started_at, branch_id, stage_id, limit_minutes, counted_until, open_seconds, recipients)
select j.tenant_id, j.id, v.kind, pg_temp.noon(9), j.branch_id, j.stage_id, v.lim, pg_temp.noon(9) + interval '3 hours', 10800, 1
from (values ('not_dispatched', 30), ('not_completed', 1440)) v(kind, lim), public.jobs j where j.job_number = 'PD-964002';
create temp table lt as select pg_temp.k(:a_owner, 'jobs_late', :child) as v;
select is(pg_temp.cell(v, 'order', 'PD-964002', 'limit')::int, 1800, 'a late order: the limit of its longest delay') from lt;
select is(pg_temp.cell(v, 'order', 'PD-964002', 'late_seconds')::bigint,
  greatest(0, app.branch_open_seconds(:a_branch_child, pg_temp.noon(9), now()) - 1800)::bigint, 'and how late by that same limit') from lt;
rollback to s;

-- ======================================================================== large amounts, a file asked without a day
savepoint s;
select pg_temp.bill(pg_temp.mkjob('PD-965004', :a_branch_parent, :c1, 3, 'completed'), 600000000000.55, 3) as a, pg_temp.bill(pg_temp.mkjob('PD-965005', :a_branch_parent, :c1, 3, 'completed'), 600000000000.55, 3) as b \gset
select ok((select sum((g -> 'totals' ->> 'sales')::numeric) from jsonb_array_elements(pg_temp.read_as(:a_owner, format('select public.dashboard_range(%L, %L)', pg_temp.d(3), pg_temp.d(3))) -> 'groups') g)
  >= 1200000000001.10, 'very large sales do not stop the dashboard');
rollback to s;

-- ======================================================================== types of location in the loyalty reports
savepoint s;
create temp table ty as select b.type_label, count(*) as n from public.branches b where b.tenant_id = :tenant_a and b.is_active group by 1;
select is((select count(*) > 1 from ty), true, 'the made-up company has two types of location');
select is((select jsonb_agg(distinct r ->> 'type_label') from jsonb_array_elements(pg_temp.k(:a_owner, 'points', jsonb_build_object('type_label', t.type_label)) -> 'payload' -> 'rows') r),
  jsonb_build_array(t.type_label), 'points: only the type asked for: ' || t.type_label) from ty t order by 1;
select is((select count(distinct r ->> 'type_label')::int from jsonb_array_elements(pg_temp.k(:a_owner, k) -> 'payload' -> l) r), 1, k || ': two types are never added up when none is asked for')
from (values ('points', 'rows'), ('vouchers', 'by_branch')) x(k, l);
rollback to s;

-- ======================================================================== an area switched off at a location
savepoint s;
select pg_temp.grant_key(:a_manager, k, true) from unnest(array['insights.view_reports', 'insights.view_money_reports', 'insights.export_data', 'insights.compare_branches', 'customers.view', 'jobs.manage_complaints',
  'jobs.view_queue', 'money.view_all_cash', 'leads.import_assign']) k;
insert into public.complaints (tenant_id, branch_id, complaint_number, job_id, customer_id, category_id, description, assigned_staff_id, status, created_by)
select :tenant_a, j.branch_id, 'CP-990001', j.id, j.customer_id, (select id from public.choice_lists where tenant_id = :tenant_a and list_key = 'complaint_category' limit 1), 'Made-up words', :a_manager, 'open', :a_manager
from public.jobs j where j.job_number = 'PD-950001';
select customer_id as cc, branch_id as cb from public.jobs where job_number = 'PD-950001' \gset
select ok(pg_temp.total(pg_temp.k(:a_manager, 'jobs_by_workspace', :parent), 'sales') > 0, 'with money on: sales are shown');
select ok((select count(*) = 3 from unnest(array['bills', 'payments', 'complaints']) k where (pg_temp.section(pg_temp.k(:a_manager, 'customer_360', jsonb_build_object('customer_id', :'cc')), k) ->> 'count')::int > 0),
  'and one customer''s bills, payments and complaints');
select pg_temp.off(:a_manager, :a_branch_parent, 'money');
select is(pg_temp.k(:a_manager, 'collections', :parent), null, 'money off there: no money report of that location');
select is(pg_temp.total(pg_temp.k(:a_manager, 'jobs_by_workspace', :parent), 'sales'), null, 'and no sales in the orders report');
select is((select count(*)::int from jsonb_array_elements(pg_temp.k(:a_manager, 'jobs_by_workspace', :parent) -> 'rows') r
  where r ->> pg_temp.col(pg_temp.k(:a_manager, 'jobs_by_workspace', :parent), 'sales') is not null), 0, 'not on a row either');
select ok((pg_temp.k(:a_manager, 'jobs_by_workspace', :parent) ->> 'count')::int > 0, 'the orders stay');
select is(jsonb_agg(distinct r - 0) , '[[null, null]]', 'nor in an own report over orders')
from jsonb_array_elements(pg_temp.own(:a_manager, 'jobs', '{job_number,sales,fee}', :parent) -> 'rows') r;
select ok(coalesce(pg_temp.total(pg_temp.own(:a_manager, 'customers', '{customer,sales}', :parent::jsonb || '{"from": "2000-01-01"}'), 'sales'), 0) = 0, 'nor over customers');
select is((select sum((pg_temp.section(pg_temp.k(:a_manager, 'customer_360', jsonb_build_object('customer_id', :'cc')), k) ->> 'count')::int)
  from unnest(array['bills', 'payments', 'wallet']) k)::int,
  (select count(*)::int from public.jobs j join public.payments p on p.job_id = j.id where j.customer_id = :'cc' and j.branch_id <> :a_branch_parent)
  + (select count(*)::int from public.jobs j join public.invoice_rows p on p.job_id = j.id where j.customer_id = :'cc' and j.branch_id <> :a_branch_parent), 'nor in one customer''s report');
select is(pg_temp.more(:a_manager, :a_branch_parent) -> 'groups' -> 0 -> 'cash' ->> 'held', null, 'nor as cash on the dashboard');
select pg_temp.off(:a_manager, :a_branch_parent, 'jobs');
select is(pg_temp.k(:a_manager, 'customers_new_returning', :parent), null, 'orders off there: new and returning customers are counted from orders, so not there');
select is((pg_temp.section(pg_temp.k(:a_manager, 'customer_360', jsonb_build_object('customer_id', :'cc')), k) ->> 'count')::int, 0, 'orders off: none of that location''s ' || k)
from unnest(array['orders', 'complaints']) k where :'cb' = :a_branch_parent;
select pg_temp.off(:a_manager, :a_branch_parent, 'loyalty');
select is(pg_temp.k(:a_manager, k, :parent), null, 'loyalty off there: no ' || k || ' of that location') from unnest(array['points', 'vouchers', 'campaigns']) k;
select is(pg_temp.read_as(:a_manager, format('select public.%I(null, null, %L, null)', 'report_' || k, :a_branch_parent)), null, 'nor from the older reader of ' || k)
from unnest(array['points', 'vouchers', 'campaigns']) k;
select pg_temp.off(:a_manager, :a_branch_parent, 'leads');
select is(pg_temp.more(:a_manager, :a_branch_parent) -> 'groups' -> 0 -> 'leads' ->> 'entered', null, 'leads off: none on the dashboard');
rollback to s;

-- ======================================================================== each report's own View and Download
savepoint s;
select pg_temp.grant_key(:a_reception, 'reports.points.view', true);
select is((select jsonb_agg(x ->> 'key') from jsonb_array_elements(pg_temp.read_as(:a_reception, 'select public.report_list()') -> 'reports') x), '["job_sheet", "points"]',
  'a person given one report finds it on the Reports page');
select is((pg_temp.read_as(:a_reception, 'select public.report_options(''points'')') ->> 'can_export')::boolean, false, 'to read, not to download');
select pg_temp.grant_key(:a_reception, 'reports.points.export', true);
select is((pg_temp.read_as(:a_reception, 'select public.report_options(''points'')') ->> 'can_export')::boolean, true, 'with its Download right: also as a file');
select is((pg_temp.read_as(:a_reception, 'select public.report_options(''job_sheet'')') ->> 'can_export')::boolean, false, 'and only that one');
select is((pg_temp.read_as(:a_reception, 'select public.report_list()') ->> 'can_export')::boolean, true, 'so "My files" is there for them');
select pg_temp.grant_key(:a_reception, 'reports.points.view', false);
select is(pg_temp.read_as(:a_reception, 'select public.report_list()'), null, 'taken away: no Reports page');
rollback to s;

-- ======================================================================== complaints, leads, hidden colleagues, own report over customers
savepoint s;
insert into public.complaints (tenant_id, branch_id, complaint_number, job_id, customer_id, category_id, description, assigned_staff_id, status, created_by)
select :tenant_a, j.branch_id, 'CP-990001', j.id, j.customer_id, (select id from public.choice_lists where tenant_id = :tenant_a and list_key = 'complaint_category' limit 1), 'Made-up words', :a_manager, 'open', :a_manager
from public.jobs j where j.job_number = 'PD-950001';
select customer_id as cc from public.jobs where job_number = 'PD-950001' \gset
select pg_temp.grant_key(:a_verifier, 'insights.view_reports', true);
select pg_temp.grant_key(:a_verifier, 'customers.view', true);
select is(coalesce((pg_temp.section(pg_temp.k(:a_verifier, 'customer_360', jsonb_build_object('customer_id', :'cc')), 'complaints') ->> 'count')::int, 0), 0,
  'complaints of a customer: only for people who handle complaints');
select is((select count(*)::int from jsonb_array_elements(pg_temp.k(:a_verifier, 'redo_complaints', :parent) -> 'rows') r where r ->> 1 = 'complaint'), 0, 'nor in the list of complaints and redos');
select ok((select count(*) from jsonb_array_elements(pg_temp.k(:a_owner, 'redo_complaints', :parent) -> 'rows') r where r ->> 1 = 'complaint') > 0, 'the Owner sees them');
select pg_temp.grant_key(:a_cashier, 'insights.view_dashboard', true);
select ok(pg_temp.more(:a_cashier) -> 'groups' -> 0 ? 'sales', 'the dashboard opens for the cashier');
select ok(not pg_temp.more(:a_cashier) -> 'groups' -> 0 ? 'leads', 'without lead figures: they may not open leads');
select ok(pg_temp.more(:a_owner) -> 'groups' -> 0 ? 'leads', 'the Owner has them');
-- A colleague of another location, helping on this order.
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
select :tenant_a, pg_temp.job('PD-950004'), s, 'accompanying', :a_manager from unnest(array[:a_field1, :a_field2]::uuid[]) s;
delete from public.staff_branches where staff_id in (:a_verifier, :a_field2);
insert into public.staff_branches (tenant_id, staff_id, branch_id) values (:tenant_a, :a_verifier, :a_branch_parent), (:tenant_a, :a_field2, :a_branch_child);
select ok(pg_temp.cell(pg_temp.run(:a_verifier, 'job_sheet', jsonb_build_object('branch_id', :a_branch_parent, 'day', pg_temp.d(5))), 'order', 'PD-950004', 'staff')::jsonb ? '',
  'a colleague this person may not see is marked, not left out');
select ok(not pg_temp.cell(pg_temp.run(:a_owner, 'job_sheet', jsonb_build_object('branch_id', :a_branch_parent, 'day', pg_temp.d(5))), 'order', 'PD-950004', 'staff')::jsonb ? '',
  'the Owner reads every name');
rollback to s;

savepoint s;
select pg_temp.grant_key(:a_manager, k, true) from unnest(array['insights.view_reports', 'insights.view_money_reports', 'customers.view']) k;
select pg_temp.grant_key(:a_manager, 'insights.compare_branches', false);
update public.branch_managers set may_see_comparisons = false where staff_id = :a_manager;
insert into public.staff_branches (tenant_id, staff_id, branch_id) values (:tenant_a, :a_manager, :a_branch_child) on conflict do nothing;
select is(pg_temp.read_as(:a_manager, 'select to_jsonb(app.can_compare_branches())'), 'false', 'a manager of two locations who may not compare them');
select is(pg_temp.total(pg_temp.own(:a_manager, 'customers', '{customer,orders}', '{"from": "2000-01-01"}'), 'orders'),
  (select count(*)::numeric from app.fig_orders o join public.customers c on c.id = o.customer_id where o.tenant_id = :tenant_a and c.status = 'active'
    and o.branch_id = ((pg_temp.own(:a_manager, 'customers', '{customer}', '{"from": "2000-01-01"}') -> 'branch_ids' ->> 0)::uuid)), 'an own report over customers counts one location, not both together');
rollback to s;

-- ======================================================================== the second review
-- Cash of a person who works at two locations, for a reader who sees one of them.
savepoint s;
insert into public.staff_branches (tenant_id, staff_id, branch_id) values (:tenant_a, :a_field1, :a_branch_child) on conflict do nothing;
select pg_temp.mkjob('PD-966001', :a_branch_parent, :c1, 3, 'new') as j1 \gset
select pg_temp.mkjob('PD-966002', :a_branch_child, :c1, 0, 'new') as j2 \gset
select pg_temp.mkjob('PD-966003', :a_branch_parent, :c1, 3, 'new') as j3 \gset
select pg_temp.mkjob('PD-966004', :a_branch_child, :c1, 0, 'new') as j4 \gset
select pg_temp.pay(:'j1', 'advance', 'cash', 5000, 3, :a_field1) is not null as x \gset
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, collected_by_staff_id, is_desk_collection, business_date, request_key, created_by, created_at)
select tenant_id, branch_id, id, id, 'advance', pg_temp.mode(:tenant_a, 'cash'), true, 200, :a_field1, false, pg_temp.d(0), gen_random_uuid(), :a_field1, pg_temp.noon(0) + interval '9 hours'
from public.jobs where id = :'j2';
select pg_temp.pay(:'j3', 'advance', 'cash', 900, 3, null, :driver) is not null as x \gset
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, collected_by_external_driver_id, is_desk_collection, business_date, request_key, created_by, created_at)
select tenant_id, branch_id, id, id, 'advance', pg_temp.mode(:tenant_a, 'cash'), true, 30, :driver, false, pg_temp.d(0), gen_random_uuid(), :a_manager, pg_temp.noon(0) + interval '9 hours'
from public.jobs where id = :'j4';
select pg_temp.grant_key(:a_cashier, k, true) from unnest(array['insights.view_dashboard', 'insights.view_money_reports', 'money.view_all_cash']) k;
select is(pg_temp.read_as(:a_cashier, 'select to_jsonb(app.visible_branch_ids())'), jsonb_build_array(:a_branch_parent), 'a cashier who sees one location');
select is(pg_temp.cell(pg_temp.k(:a_cashier, 'cash_handover'), 'person', (select full_name from public.staff_profiles where id = :a_field1), 'held')::numeric,
  (app.money_staff_cash(:tenant_a, :a_field1)).cash_in_hand_amount, 'cash of someone who last collected at an unseen location is not lost: it stands where this reader sees them');
select ok(pg_temp.total(pg_temp.k(:a_cashier, 'cash_handover'), 'overdue') >= 5000, 'nor what is overdue');
select is((pg_temp.more(:a_cashier) -> 'groups' -> 0 -> 'cash' ->> 'held')::numeric, pg_temp.total(pg_temp.k(:a_cashier, 'cash_handover'), 'held'), 'the dashboard says the same');
select is((pg_temp.more(:a_cashier) -> 'groups' -> 0 -> 'cash' ->> 'overdue')::numeric, pg_temp.total(pg_temp.k(:a_cashier, 'cash_handover'), 'overdue'), 'overdue too');
select is(pg_temp.total(pg_temp.k(:a_cashier, 'driver_cash'), 'held'), app.money_driver_cash(:tenant_a, :driver), 'and an outside driver the same way');
select is((pg_temp.more(:a_cashier) -> 'groups' -> 0 -> 'cash' ->> 'drivers')::numeric, app.money_driver_cash(:tenant_a, :driver), 'on the dashboard as well');
select is(pg_temp.total(pg_temp.k(:a_owner, 'cash_handover', :parent), 'held') + pg_temp.total(pg_temp.k(:a_owner, 'cash_handover', :child), 'held'),
  (select sum((app.money_staff_cash(:tenant_a, sp.id)).cash_in_hand_amount) from public.staff_profiles sp where sp.tenant_id = :tenant_a),
  'for a reader who sees both, the two locations are together all the cash there is');
rollback to s;

-- An own report over customers does not name a location the reader may not see.
savepoint s;
select pg_temp.grant_key(:a_reception, 'insights.view_reports', true);
update public.customers set preferred_branch_id = :a_branch_child where id = :c1;
select is(pg_temp.read_as(:a_reception, 'select to_jsonb(app.visible_branch_ids())'), jsonb_build_array(:a_branch_parent), 'a receptionist who sees one location');
select ok(pg_temp.own(:a_reception, 'customers', '{customer,branch,orders}', '{"from": "2000-01-01"}')::text not like '%' || (select name from public.branches where id = :a_branch_child) || '%',
  'the other location''s name is not in the answer');
select ok(pg_temp.own(:a_owner, 'customers', '{customer,branch,orders}', '{"from": "2000-01-01"}')::text like '%' || (select name from public.branches where id = :a_branch_child) || '%', 'the Owner reads it');
rollback to s;

-- Customer names through the order board only where the order board is open.
savepoint s;
select pg_temp.grant_key(:a_cashier, k, true) from unnest(array['insights.view_money_reports', 'insights.view_reports', 'insights.export_data', 'jobs.view_queue']) k;
select pg_temp.grant_key(:a_cashier, 'customers.view', false);
select ok(pg_temp.own(:a_cashier, 'payments', '{job_number,customer}') -> 'columns' @> '[{"key": "customer"}]', 'with the order board: customer names beside the payments');
select pg_temp.login_as(:a_cashier);
select app.report_file_rights('base_payments') as before \gset
select pg_temp.off(:a_cashier, :a_branch_parent, 'jobs');
select ok(not pg_temp.own(:a_cashier, 'payments', '{job_number,customer}') -> 'columns' @> '[{"key": "customer"}]', 'orders off there and no customer list: no names');
select pg_temp.login_as(:a_cashier);
select ok(app.report_rights_hold(:'before'::jsonb, :'before'::jsonb) and not app.report_rights_hold(:'before'::jsonb, app.report_file_rights('base_payments')), 'and a file made before does not open any more');
rollback to s;

-- A right gained, or one the file does not use, does not end a file.
savepoint s;
select pg_temp.grant_key(:a_cashier, k, true) from unnest(array['insights.view_money_reports', 'insights.view_reports', 'insights.export_data', 'jobs.view_queue']) k;
select pg_temp.grant_key(:a_cashier, 'customers.view', false);
select pg_temp.login_as(:a_cashier);
select app.report_file_rights('cash_handover') as cash, app.report_file_rights('pay_later') as names \gset
select pg_temp.off(:a_cashier, :a_branch_parent, 'jobs');
select pg_temp.login_as(:a_cashier);
select ok(app.report_rights_hold(:'cash'::jsonb, app.report_file_rights('cash_handover')), 'orders off: a cash file has no customers in it and still opens');
select ok(not app.report_rights_hold(:'names'::jsonb, app.report_file_rights('pay_later')), 'a file with customers does not');
reset role;
delete from public.staff_module_exclusions where staff_id = :a_cashier;
select pg_temp.grant_key(:a_cashier, 'customers.view', true);
select pg_temp.login_as(:a_cashier);
select ok(app.permission_scope('customers.view') = 'full' and app.report_rights_hold(:'names'::jsonb, app.report_file_rights('pay_later')), 'the full customer list gained: it opens');
rollback to s;

-- A file over customers names only locations the person can still see.
savepoint s;
select pg_temp.grant_key(:a_manager, k, true) from unnest(array['insights.view_reports', 'insights.export_data', 'customers.view']) k;
select pg_temp.off(:a_manager, :a_branch_parent, 'jobs');
select pg_temp.login_as(:a_manager);
select app.report_file_rights('base_customers') as before, app.visible_branch_ids() @> array[:a_branch_parent]::uuid[] as sees \gset
reset role;
delete from public.staff_branches where staff_id = :a_manager;
delete from public.branch_managers where staff_id = :a_manager;
insert into public.staff_branches (tenant_id, staff_id, branch_id) values (:tenant_a, :a_manager, :a_branch_child);
select pg_temp.login_as(:a_manager);
select ok(:'sees'::boolean and :'before'::jsonb -> 'areas' ? 'names_of_places' and not app.visible_branch_ids() @> array[:a_branch_parent]::uuid[] and not app.report_rights_hold(jsonb_build_object('may', '{}'::jsonb, 'branch_ids', '[]'::jsonb, 'staff_ids', '[]'::jsonb,
    'areas', jsonb_build_object('names_of_places', :'before'::jsonb -> 'areas' -> 'names_of_places')), app.report_file_rights('base_customers')),
  'a location taken away: the file that may name it does not open, for that reason alone');
rollback to s;

-- Support reads a removed own report as the Super admin does.
savepoint s;
insert into public.saved_reports (tenant_id, owner_staff_id, name, base, columns, archived_at, created_by) values (:tenant_a, :a_owner, 'Gone', 'jobs', '["job_number"]', now(), :a_owner);
create function pg_temp.gone(p_user uuid) returns bigint language sql as $$ select (pg_temp.read_as(p_user, 'select to_jsonb(count(*)) from public.saved_reports where archived_at is not null'))::bigint $$;
select ok(pg_temp.gone(:super_admin) > 0, 'the Super admin reads a removed own report');
select is(pg_temp.gone(:support_user), pg_temp.gone(:super_admin), 'Support reads the same');
select is(pg_temp.gone(:a_manager), 0::bigint, 'nobody else in the company but its owner');
rollback to s;

-- The delivery fee is money of the location.
savepoint s;
select pg_temp.grant_key(:a_manager, k, true) from unnest(array['insights.view_reports', 'insights.view_money_reports']) k;
select pg_temp.mkjob('PD-966005', :a_branch_parent, :c1, 6, 'completed') as j1 \gset
insert into public.delivery_fees (tenant_id, branch_id, job_id, bill_id, is_customer_paying, amount, business_date, request_key, created_by, created_at)
values (:tenant_a, :a_branch_parent, :'j1', :'j1', true, 60, pg_temp.d(6), gen_random_uuid(), :a_reception, pg_temp.noon(6));
select pg_temp.payout('payout', :driver, null, null, :'j1', 100, 6) is not null as x \gset
select is(pg_temp.cell(pg_temp.k(:a_manager, 'driver_payouts_by_order', :parent), 'order', 'PD-966005', 'net_cost')::numeric, 40.00, 'money on: the fee is taken off the driver''s pay');
select pg_temp.login_as(:a_manager);
select app.report_file_rights('driver_payouts_by_order') as before \gset
select pg_temp.off(:a_manager, :a_branch_parent, 'money');
select pg_temp.login_as(:a_manager);
select ok(app.report_rights_hold(:'before'::jsonb, :'before'::jsonb) and not app.report_rights_hold(:'before'::jsonb, app.report_file_rights('driver_payouts_by_order')),
  'a file made with the fee in it does not open any more once money is off there');
select is(pg_temp.cell(pg_temp.k(:a_manager, 'driver_payouts_by_order', :parent), 'order', 'PD-966005', 'pay_share')::numeric, 100.00, 'money off there: the driver''s pay stays, it is staff pay');
select is(pg_temp.cell(pg_temp.k(:a_manager, 'driver_payouts_by_order', :parent), 'order', 'PD-966005', x), null, 'but no ' || x) from unnest(array['fee_share', 'net_cost']) x;
select is(pg_temp.total(pg_temp.k(:a_manager, 'driver_payouts_by_order', :parent), x), null, 'nor its total: ' || x) from unnest(array['fee_share', 'net_cost']) x;
rollback to s;

-- An offer's budget is the company's, so what it gave so far is counted over every location.
savepoint s;
select pg_temp.mkjob('PD-970101', :a_branch_parent, :c1, 1, 'new') as j1 \gset
select pg_temp.mkjob('PD-970102', :a_branch_child, :c1, 1, 'new') as j2 \gset
select set_config('app.voucher_writer', 'on', true) is not null as x \gset
insert into public.vouchers (tenant_id, name, kind, value_amount, workspace_ids, branch_ids, how_applied, valid_from, valid_to, apply_role_ids, budget_amount, created_by)
select :tenant_a, 'Budget offer', 'flat_off', 10, array(select id from public.workspaces where tenant_id = :tenant_a), array[:a_branch_parent, :a_branch_child]::uuid[], 'staff_picks',
  now() - interval '20 days', now() + interval '20 days', array[(select role_id from public.staff_profiles where id = :a_owner)], 1000, :a_owner returning id as vo \gset
insert into public.voucher_uses (tenant_id, branch_id, voucher_id, customer_id, job_id, entry_kind, discount_amount, request_key, created_by, created_at)
select j.tenant_id, j.branch_id, :'vo', j.customer_id, j.id, 'use', case when j.branch_id = :a_branch_parent then 100 else 850 end, gen_random_uuid(), :a_manager, now()
from public.jobs j where j.id in (:'j1', :'j2');
create temp table bo as select r from jsonb_array_elements(pg_temp.k(:a_owner, 'vouchers', :parent) -> 'payload' -> 'rows') r where r ->> 'name' = 'Budget offer';
select is((r ->> 'discount')::numeric, 100.00, 'the discount of the chosen location') from bo;
select is((r ->> 'discount_to_date')::numeric, 950.00, 'beside the budget: what every location gave so far') from bo;
create function pg_temp.offer(p_user uuid, p_f jsonb default '{}') returns jsonb language sql as
$$ select r from jsonb_array_elements(pg_temp.k(p_user, 'vouchers', p_f) -> 'payload' -> 'rows') r where r ->> 'name' = 'Budget offer' $$;
update public.branches set is_active = false where id = :a_branch_child;
select is(pg_temp.offer(:a_owner, :parent) ->> 'budget_amount' || ' ' || (pg_temp.offer(:a_owner, :parent) ->> 'discount_to_date'), '1000.00 950.00', 'also when one of them is closed now');
update public.branches set is_active = true where id = :a_branch_child;
select pg_temp.grant_key(:a_manager, k, true) from unnest(array['insights.view_reports', 'access.all_branches']) k;
select is(pg_temp.offer(:a_manager, :parent) ->> 'budget_amount', '1000.00', 'a manager who sees every location reads the budget');
select pg_temp.off(:a_manager, :a_branch_child, 'insights');
select is(pg_temp.offer(:a_manager, :parent) ->> 'budget_amount', null, 'reports off at one location: no whole budget beside a part of the discount');
select is((pg_temp.offer(:a_manager, :parent) ->> 'discount_to_date')::numeric, 100.00, 'only the part of the location they read') ;
rollback to s;

-- ======================================================================== a correction is not a collection
savepoint s;
select pg_temp.mkjob('RC-000001', :a_branch_parent, (select id from public.customers where tenant_id = :tenant_a and status = 'active' order by id limit 1), 9, 'completed') as jp, pg_temp.mkjob('RC-000002', :a_branch_child, (select id from public.customers where tenant_id = :tenant_a and status = 'active' order by id limit 1), 5, 'completed') as jc \gset
select pg_temp.pay(:'jp', 'final', 'cash', 100, 9, :a_verifier) as old_pay \gset
select pg_temp.pay(:'jc', 'final', 'cash', 200, 1, :a_verifier) \g /dev/null
select is((select branch_id from app.fig_cash_places(:tenant_a, array[:a_branch_parent, :a_branch_child]::uuid[]) where staff_id = :a_verifier), :a_branch_child::uuid, 'the cash of a person stands where they last collected');
select pg_temp.pay(:'jp', 'correction_minus', 'cash', 10, 0, :a_verifier, p_corrects => :'old_pay') \g /dev/null
select is((select branch_id from app.fig_cash_places(:tenant_a, array[:a_branch_parent, :a_branch_child]::uuid[]) where staff_id = :a_verifier), :a_branch_child::uuid, 'a correction of an old payment does not move it back');
rollback to s;

-- ======================================================================== the shared pieces stay inside
select is_empty($$ select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace, (values ('anon'), ('authenticated')) r(role)
  where n.nspname = 'app' and p.proname in ('fig_cash_places', 'fig_driver_line_is_tip', 'report_payload_ids', 'report_customer_payment_ids', 'report_area_ids', 'report_file_ended', 'report_page_opens', 'report_may_download')
    and has_function_privilege(r.role, p.oid, 'execute') $$, 'no signed-in person can call the pieces the reports are made of');
select is(pg_temp.read_as(:b_owner, format('select public.report_points(null, null, %L, null)', :a_branch_parent)), null, 'another company''s location answers nothing');

-- The form of before, without a type, is gone, and a star for the type counts nothing more than any unknown word (DL-5860).
savepoint s;
insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, reason, business_date, request_key, created_by)
select e.tenant_id, :a_branch_child, e.customer_id, 'correction_plus', 11, 'made up', e.business_date, gen_random_uuid(), e.created_by
from public.point_entries e where e.tenant_id = :tenant_a and e.branch_id = :a_branch_parent and e.signed_points > 0 limit 1;
create function pg_temp.balance(p_type text) returns numeric language sql as $$
  select (pg_temp.read_as('d1c00000-0000-4000-8000-000000000001', format('select public.report_points(null, null, null, %L)', p_type)) -> 'totals' ->> 'balance')::numeric $$;
select is((select sum(pg_temp.balance(t)) from (select distinct type_label as t from public.branches where tenant_id = :tenant_a) x), (select sum(signed_points) from public.point_entries where tenant_id = :tenant_a),
  'one type at a time, the points of every location are there once');
select is(pg_temp.balance('*'), pg_temp.balance('a word no location has'), 'a star for the type is a word like any other');
rollback to s;
select is_empty($$ select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in ('report_points', 'report_vouchers', 'report_campaigns') and p.pronargs <> 4 $$,
  'each of the three reports has one form, asked for with its type');
select is_empty($$ select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in ('report_points', 'report_vouchers', 'report_campaigns') and p.pronargdefaults > 0 $$,
  'and never without saying the type');

select * from finish();
rollback;
