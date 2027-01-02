-- The same figure everywhere (DL-6044, card TC-P22M13-12): where an unpaid order is counted, since when Pay Later is
-- owed, what the Pay Later page of a customer lists, and what points are earned on.
begin;
\ir _fixtures.psql

select plan(24);

-- One action of one of the money doors, as this person: 'ok', or the rule that refused it.
create function pg_temp.act(p_user uuid, p_door text, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    execute format('select public.%I(%L, %L, %L, %L)', p_door, v_session, '198.51.100.96'::inet, p_action,
                   jsonb_build_object('request_key', gen_random_uuid()) || p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    perform app.set_visitor_ip(null);
    return coalesce(nullif(v_hint, ''), v_state || ' ' || sqlerrm);
  end;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return 'ok';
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
create function pg_temp.job(p_number text) returns uuid language sql security definer as $$ select id from public.jobs where job_number = p_number $$;
create function pg_temp.mode(p_key text) returns uuid
language sql security definer as $$ select id from public.payment_modes where tenant_id = 'd1000000-0000-4000-8000-000000000000' and base_key = p_key $$;
-- An order of a customer of its own at the first location, with its bill.
create function pg_temp.order_for(p_number text, p_customer uuid, p_bill numeric, p_trip uuid default null) returns void
language sql as $$
  with j as (
    insert into public.jobs (tenant_id, branch_id, workspace_id, trip_id, job_number, customer_id, requested_on, needs_text, is_pending_lead, stage_id, first_entry_by, created_by)
    values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', 'd1a00000-0000-4000-8000-000000000001', p_trip, p_number, p_customer,
            app.tenant_today('d1000000-0000-4000-8000-000000000000'), 'Figures test', false,
            (select id from public.workspace_stages where workspace_id = 'd1a00000-0000-4000-8000-000000000001' and tag = 'new'),
            'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003') returning *)
  insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount, business_date, request_key, created_by)
  select tenant_id, branch_id, id, coalesce(trip_id, id), 'invoice', 'F-' || job_number, p_bill, app.tenant_today(tenant_id), gen_random_uuid(), created_by from j $$;
create function pg_temp.finish_order(p_number text) returns void
language sql as $$
  update public.jobs j set completed_at = now(), completed_by = 'd1c00000-0000-4000-8000-000000000001',
    stage_id = (select id from public.workspace_stages where workspace_id = j.workspace_id and tag = 'completed' limit 1) where job_number = p_number $$;
create function pg_temp.pay(p_number text, p_kind text, p_mode text, p_amount text) returns text
language sql as $$ select pg_temp.act('d1c00000-0000-4000-8000-000000000001', 'money_action', 'record_payment', jsonb_build_object(
  'job_id', pg_temp.job(p_number), 'kind', p_kind, 'amount', p_amount, 'payment_mode_id', pg_temp.mode(p_mode), 'reason', 'Test')) $$;
create function pg_temp.line(p_number text, p_kind text) returns uuid
language sql security definer as $$ select id from public.payments where job_id = pg_temp.job(p_number) and kind = p_kind order by created_at, id limit 1 $$;
create function pg_temp.less(p_line uuid, p_amount text) returns text
language sql as $$ select pg_temp.act('d1c00000-0000-4000-8000-000000000001', 'money_action', 'correct_payment', jsonb_build_object(
  'payment_id', p_line, 'direction', 'minus', 'amount', p_amount, 'reason', 'Typed wrong')) $$;
-- What stands in Balance due of a location for one order.
create function pg_temp.due_at(p_branch uuid, p_number text) returns numeric
language sql as $$ select sum(balance) from app.money_open_balances('d1000000-0000-4000-8000-000000000000', p_branch) where job_id = pg_temp.job(p_number) $$;

insert into public.customers (id, tenant_id, mobile, name, source) values
  ('d1d00000-0000-4000-8000-0000000000f1', :tenant_a, '+919700000001', 'Figures one', 'import'),
  ('d1d00000-0000-4000-8000-0000000000f2', :tenant_a, '+919700000002', 'Figures two', 'import'),
  ('d1d00000-0000-4000-8000-0000000000f3', :tenant_a, '+919700000003', 'Figures three', 'import');
select is(pg_temp.act(:a_owner, 'pay_later_action', 'save_settings', '{"is_on": true, "default_limit": "100000"}'), 'ok', 'Pay Later is on');

-- ------------------------------------------------------------------ an unpaid order is counted at its own location
select pg_temp.order_for('PD-995001', 'd1d00000-0000-4000-8000-0000000000f1', 100);
select is(pg_temp.pay('PD-995001', 'final', 'pay_later', '60'), 'ok', '60 of 100 goes on Pay Later');
insert into public.short_payments (tenant_id, branch_id, job_id, bill_id, amount, reason, business_date, request_key, created_by)
select tenant_id, branch_id, id, id, 40, 'will_pay_later', current_date, gen_random_uuid(), created_by from public.jobs where job_number = 'PD-995001';
select pg_temp.finish_order('PD-995001');
select is(pg_temp.act(:a_owner, 'pay_later_action', 'record_settlement', jsonb_build_object('branch_id', :a_branch_child,
  'customer_id', 'd1d00000-0000-4000-8000-0000000000f1', 'amount', '60', 'payment_mode_id', pg_temp.mode('upi'))), 'ok', 'the 60 is paid off at another location');
select is(pg_temp.less(pg_temp.line('PD-995001', 'pay_later_settlement'), '10'), 'ok', 'and corrected there');
select is(pg_temp.due_at(:a_branch_parent, 'PD-995001'), 40.00, 'the order''s own location still counts the 40 that nobody paid');
select is(pg_temp.due_at(:a_branch_child, 'PD-995001'), null, 'the other location does not');
select is((select sum(l.unpaid) from app.money_pay_later_lines(:tenant_a, 'd1d00000-0000-4000-8000-0000000000f1') l), 10.00, 'the 10 is owed on Pay Later again');
-- A correction of the order's own payment is still looked at.
select pg_temp.order_for('PD-995002', 'd1d00000-0000-4000-8000-0000000000f1', 100);
select is(pg_temp.pay('PD-995002', 'final', 'upi', '100'), 'ok', 'another order is paid');
select pg_temp.finish_order('PD-995002');
select is(pg_temp.less(pg_temp.line('PD-995002', 'final'), '30'), 'ok', 'and corrected afterwards');
select is(pg_temp.due_at(:a_branch_parent, 'PD-995002'), 30.00, 'what is missing then stands in Balance due');

-- ------------------------------------------------------------------ since when Pay Later is owed
select pg_temp.order_for('PD-995003', 'd1d00000-0000-4000-8000-0000000000f2', 100);
select pg_temp.order_for('PD-995004', 'd1d00000-0000-4000-8000-0000000000f2', 100);
select is(pg_temp.pay('PD-995003', 'final', 'pay_later', '100'), 'ok', 'an old order on Pay Later');
set local session_replication_role = replica;
update public.wallet_entries set created_at = now() - interval '40 days' where payment_id = pg_temp.line('PD-995003', 'final');
set local session_replication_role = origin;
select is(pg_temp.pay('PD-995004', 'final', 'pay_later', '100'), 'ok', 'a new one');
select is(pg_temp.less(pg_temp.line('PD-995004', 'final'), '100'), 'ok', 'which was a mistake and is taken off');
create temp table since as
select (select oldest_unpaid from app.fig_pay_later(:tenant_a) where customer_id = 'd1d00000-0000-4000-8000-0000000000f2') as report,
       (select (r ->> 'oldest_unpaid_at')::timestamptz from jsonb_array_elements(pg_temp.read_as(:a_owner, 'select public.pay_later_list()') -> 'rows') r
        where r ->> 'customer_id' = 'd1d00000-0000-4000-8000-0000000000f2') as list,
       (select min(l.charged_at) from app.money_pay_later_lines(:tenant_a, 'd1d00000-0000-4000-8000-0000000000f2') l where l.unpaid > 0) as account;
select is((select report::date from since), (now() - interval '40 days')::date, 'the reports still name the old order''s day');
select ok((select report = list and list = account from since), 'as the Pay Later list and the account do');
select is((select count(*) from app.fig_pay_later(:tenant_a) f where f.oldest_unpaid is distinct from
            (select min(l.charged_at) from app.money_pay_later_lines(:tenant_a, f.customer_id) l where l.unpaid > 0)), 0::bigint, 'the same for every customer who owes');

-- ------------------------------------------------------------------ the Pay Later page shows Pay Later
set local session_replication_role = replica;
insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, bucket, entry_kind, amount, customer_membership_id, business_date, request_key, created_by)
select w.tenant_id, :a_branch_parent, w.id, w.customer_id, 'prepaid', 'prepaid_credit', 1000, gen_random_uuid(), current_date, gen_random_uuid(), :a_owner
from public.wallets w where w.customer_id = 'd1d00000-0000-4000-8000-0000000000f2';
update public.payment_modes set is_active = true where tenant_id = :tenant_a and base_key = 'prepaid_balance';
set local session_replication_role = origin;
create temp table page as select pg_temp.read_as(:a_owner, $$select public.pay_later_customer('d1d00000-0000-4000-8000-0000000000f2')$$) as v;
select is((select string_agg(e ->> 'kind', ' ' order by e ->> 'kind') from page, jsonb_array_elements(v -> 'entries') e), 'charge charge correction_minus',
  'a prepaid amount is not listed as a debt');
select is((select sum((e ->> 'signed_amount')::numeric) from page, jsonb_array_elements(v -> 'entries') e), (select (v ->> 'balance')::numeric from page), 'what is listed adds up to what is owed');
select ok((select not v -> 'modes' @> jsonb_build_array(jsonb_build_object('id', pg_temp.mode('prepaid_balance'))) and v -> 'modes' @> jsonb_build_array(jsonb_build_object('id', pg_temp.mode('upi'))) from page),
  'and a prepaid balance is not offered to pay it off, because it is always refused');

-- ------------------------------------------------------------------ what points are earned on
select is(pg_temp.act(:a_owner, 'points_action', 'save_settings', '{"is_loyalty_on": true, "earn_percent": "10", "no_earn_workspace_ids": [], "is_earn_on_pay_later": true, "expiry_months": 12, "is_voucher_with_points": true, "min_redeem_points": "0"}'), 'ok', 'points are on');
insert into public.trips (id, tenant_id, branch_id, created_by) values ('d1970000-0000-4000-8000-0000000000f1', :tenant_a, :a_branch_parent, :a_owner);
select pg_temp.order_for('PD-995005', 'd1d00000-0000-4000-8000-0000000000f3', 200, 'd1970000-0000-4000-8000-0000000000f1');
select pg_temp.order_for('PD-995006', 'd1d00000-0000-4000-8000-0000000000f3', 300, 'd1970000-0000-4000-8000-0000000000f1');
select is(pg_temp.pay('PD-995005', 'advance', 'upi', '500'), 'ok', 'two orders of one trip are paid in advance');
update public.jobs set cancelled_at = now(), cancelled_by = :a_owner, cancel_reason = 'customer_cancelled',
  stage_id = (select id from public.workspace_stages where workspace_id = jobs.workspace_id and tag = 'cancelled' limit 1) where job_number = 'PD-995005';
select is(pg_temp.act(:a_owner, 'points_action', 'advance_to_points', jsonb_build_object('job_id', pg_temp.job('PD-995005'), 'points', '200', 'reason', 'To points')), 'ok',
  'one is cancelled, and its 200 become points');
select is((select app.points_earn_base(j) from public.jobs j where j.job_number = 'PD-995006'), 300.00, 'the other earns points on its own 300');
select pg_temp.finish_order('PD-995006');
select is((select sum(points) from public.point_entries where job_id = pg_temp.job('PD-995006') and entry_kind = 'earn'), 30.00, 'that is 30 points at 10%');

select * from finish();
rollback;
