-- Phase 2 step 5: Pay Later (Phase 2 section 7). Settings and the payment mode, limits, the charge
-- at the final payment with the manager's override, settlement and cash in hand, corrections,
-- cancel reversal, write-off (Owner only), customer merge, the Pay-later list and reminder, the
-- bill leaving settlements out, the commit-time line check, and two companies. Every acceptance
-- line of section 7.4 is marked [7.4]. Separation of the wallet tables runs in 10_separation.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set cust1 '''d1d00000-0000-4000-8000-000000000001'''
\set cust2 '''d1d00000-0000-4000-8000-000000000002'''
\set cust3 '''d1d00000-0000-4000-8000-000000000003'''

-- One action through a server-only door, as the server calls it: 'ok', or the rule key (HINT),
-- else the error code.
create function pg_temp.door(p_door text, p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    execute format('select public.%I($1, $2, $3, $4)', p_door) using v_session, '198.51.100.94'::inet, p_action, p_args;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    perform app.set_visitor_ip(null);
    return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return 'ok';
end;
$$;
create function pg_temp.m(p_user uuid, p_action text, p_args jsonb) returns text
language sql as $$ select pg_temp.door('money_action', p_user, p_action, p_args) $$;
create function pg_temp.pl(p_user uuid, p_action text, p_args jsonb) returns text
language sql as $$ select pg_temp.door('pay_later_action', p_user, p_action, p_args) $$;
-- The same, returning the door's data (errors are raised).
create function pg_temp.pl_do(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v jsonb; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  v := public.pay_later_action(v_session, '198.51.100.94'::inet, p_action, p_args);
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return v -> 'data';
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
create function pg_temp.as_role(p_user uuid, p_role text, p_sql text) returns text
language plpgsql as $$
declare v_state text; v_hint text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', p_role, true);
  begin
    execute p_sql;
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate, v_hint = pg_exception_hint;
    perform set_config('role', 'none', true);
    return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  return 'ok';
end;
$$;
create function pg_temp.k() returns text language sql as $$ select gen_random_uuid()::text $$;
create function pg_temp.job(p_number text) returns uuid language sql as $$ select id from public.jobs where job_number = p_number $$;
create function pg_temp.mode(p_tenant uuid, p_key text) returns uuid
language sql as $$ select id from public.payment_modes where tenant_id = p_tenant and base_key = p_key $$;
create function pg_temp.bal(p_customer uuid) returns numeric
language sql as $$ select coalesce((select pay_later_balance_amount from public.wallets where customer_id = p_customer), 0) $$;
create function pg_temp.due(p_number text) returns numeric
language sql as $$
  select t.balance_due_amount from public.jobs j, app.money_bill_totals(j.tenant_id, coalesce(j.trip_id, j.id)) t
  where j.job_number = p_number
$$;
create function pg_temp.in_hand(p_staff uuid) returns numeric
language sql as $$
  select c.cash_in_hand_amount from public.staff_profiles s, app.money_staff_cash(s.tenant_id, s.id) c where s.id = p_staff
$$;
create function pg_temp.pay(p_number text, p_kind text, p_mode text, p_amount text, p_extra jsonb default '{}') returns jsonb
language sql as $$
  select jsonb_build_object('job_id', pg_temp.job(p_number), 'kind', p_kind, 'amount', p_amount, 'request_key', pg_temp.k(),
                            'payment_mode_id', (select m.id from public.payment_modes m join public.jobs j on j.tenant_id = m.tenant_id
                                                where j.job_number = p_number and m.base_key = p_mode)) || p_extra
$$;
-- A new open job (New stage) of tenant A for a customer, with an invoice of the given amount.
create function pg_temp.new_job(p_number text, p_customer uuid, p_amount text) returns uuid
language plpgsql as $$
declare v uuid;
begin
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, requested_on, needs_text,
                           is_pending_lead, stage_id, first_entry_by, created_by)
  values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001',
          'd1a00000-0000-4000-8000-000000000002', p_number, p_customer, current_date, 'Pay Later test', false,
          (select id from public.workspace_stages where workspace_id = 'd1a00000-0000-4000-8000-000000000002' and tag = 'new'),
          'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003')
  returning id into v;
  perform pg_temp.m('d1c00000-0000-4000-8000-000000000002', 'add_invoice_row',
                    jsonb_build_object('job_id', v, 'invoice_number', 'INV-' || p_number, 'amount', p_amount,
                                       'request_key', pg_temp.k()));
  return v;
end;
$$;
create function pg_temp.settle(p_user uuid, p_customer uuid, p_amount text, p_mode text default 'cash', p_extra jsonb default '{}')
returns text
language sql as $$
  select pg_temp.pl(p_user, 'record_settlement',
    jsonb_build_object('customer_id', p_customer, 'branch_id', 'd1b00000-0000-4000-8000-000000000001',
                       'payment_mode_id', pg_temp.mode('d1000000-0000-4000-8000-000000000000', p_mode),
                       'amount', p_amount, 'request_key', pg_temp.k()) || p_extra)
$$;

-- ======================================================================== the door
select is(pg_temp.as_role(:a_owner, 'authenticated',
  format($$select public.pay_later_action(%L, '1.2.3.4', 'save_settings', '{"is_on": true}')$$, gen_random_uuid())), '42501',
  'signed-in users cannot call the Pay Later door');
select is_empty($$
  select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'app' and p.proname like 'pay\_later\_%' and has_function_privilege('authenticated', p.oid, 'execute')
$$, 'no Pay Later action or calculation can be called directly by a signed-in user');
select is(pg_temp.as_role(:a_owner, 'authenticated',
  format($$update public.wallets set pay_later_limit_amount = 99999 where customer_id = %L$$, :cust1)), '42501',
  'the Owner cannot change a limit directly (only through the reviewed action)');
select is(pg_temp.as_role(:a_owner, 'authenticated',
  format($$insert into public.wallets (tenant_id, customer_id, pay_later_limit_amount) values (%L, %L, 5000)$$, :tenant_a, :cust2)),
  '42501', 'the Owner cannot write a wallet directly');

-- ======================================================================== settings and the mode (DL-700)
select is((select is_active from public.payment_modes where tenant_id = :tenant_a and base_key = 'pay_later'), false,
  'the Pay Later mode is unlocked but off until the Owner switches Pay Later on');
select is((select is_locked from public.payment_modes where tenant_id = :tenant_a and base_key = 'pay_later'), false,
  'step 5 unlocked it');
select is((select is_active from public.payment_modes where tenant_id = :tenant_a and base_key = 'loyalty_points'), false,
  'Loyalty Points stays off until loyalty is switched on (Phase 3 step 3 unlocked it)');
select is(pg_temp.pl(:a_manager, 'save_settings', '{"is_on": true, "default_limit": "0"}'), 'not_allowed',
  'a branch manager cannot change the Pay Later settings (Owner only, section 7.1)');
select is(pg_temp.pl(:a_owner, 'save_settings', '{"is_on": "yes", "default_limit": "0"}'), 'value_invalid',
  'the switch must be on or off');
select is(pg_temp.pl(:a_owner, 'save_settings', '{"is_on": true, "default_limit": "-5"}'), 'amount_invalid',
  'a default limit is a plain amount');
select is(pg_temp.pl(:a_owner, 'save_settings', '{"is_on": true, "default_limit": "0"}'), 'ok', 'the Owner switches Pay Later on');
select is((select is_active from public.payment_modes where tenant_id = :tenant_a and base_key = 'pay_later'), true,
  'switching Pay Later on switches the Pay Later payment mode on');
select is((select is_active from public.payment_modes where tenant_id = :tenant_b and base_key = 'pay_later'), false,
  'the other company''s Pay Later mode is untouched');
select is(pg_temp.as_role(:a_owner, 'authenticated',
  $$update public.payment_modes set is_active = false where base_key = 'pay_later'$$), 'pay_later_switch',
  'the payment modes screen cannot switch the Pay Later mode by itself');
select is(pg_temp.read_as(:a_owner, 'select public.pay_later_settings()') ->> 'is_on', 'true', 'the Owner reads the settings');
select is(pg_temp.read_as(:a_manager, 'select public.pay_later_settings()'), null, 'a branch manager does not');

-- ======================================================================== limits (section 7.1)
select is(pg_temp.pl(:a_reception, 'set_limit', jsonb_build_object('customer_id', :cust2, 'limit', '1000')), 'not_allowed',
  'a receptionist cannot set a Pay Later limit');
select is(pg_temp.pl(:b_owner, 'set_limit', jsonb_build_object('customer_id', :cust2, 'limit', '1000')), 'not_found',
  'another company''s Owner cannot reach this customer');
select is(pg_temp.pl(:a_manager, 'set_limit', jsonb_build_object('customer_id', :cust2, 'limit', '1000')), 'ok',
  'a branch manager sets a customer''s limit (Set Pay Later limits: OW, BM)');
select is((select pay_later_limit_amount from public.wallets where customer_id = :cust2), 1000.00::numeric(14,2),
  'the limit is on the customer''s wallet');
select ok(exists (select 1 from public.activity_log a join public.wallets w on w.id = a.record_id
                  where w.customer_id = :cust2 and a.action like 'money.wallet.%' and a.ip_address = '198.51.100.94'),
  'the change is in the activity log with the verified visitor address');

-- ======================================================================== the charge (DL-701) [7.4]
select pg_temp.new_job('LS-940001', :cust2, '600');
select pg_temp.new_job('LS-940002', :cust2, '500');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-940001', 'advance', 'pay_later', '100')), 'pay_later_final_only',
  'Pay Later is not taken as an advance');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-940001', 'final', 'pay_later', '600')), 'ok',
  'a final payment in Pay Later within the limit is recorded');
select is(pg_temp.bal(:cust2), 600.00::numeric, 'the customer now owes 600 on Pay Later');
select is(pg_temp.due('LS-940001'), 0.00::numeric, 'and the bill is paid (the job can be completed)');
select is((select count(*) from public.wallet_entries e join public.payments p on p.id = e.payment_id
           where e.customer_id = :cust2 and e.entry_kind = 'charge' and p.kind = 'final' and e.amount = p.amount), 1::bigint,
  'the charge names its final payment, for the same amount');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-940002', 'final', 'pay_later', '500')), 'pay_later_over_limit',
  '[7.4] Pay Later above the limit is refused without an override (600 + 500 > 1,000)');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-940002', 'final', 'pay_later', '500',
  '{"pay_later_override_reason": "Known customer"}')), 'pay_later_override_not_allowed',
  'a receptionist cannot override the limit, even with a reason');
select is(pg_temp.m(:a_manager, 'record_payment', pg_temp.pay('LS-940002', 'final', 'pay_later', '500')), 'pay_later_over_limit',
  'a manager needs a reason too');
select is(pg_temp.m(:a_manager, 'record_payment', pg_temp.pay('LS-940002', 'final', 'pay_later', '500',
  '{"pay_later_override_reason": "Regular customer, pays monthly"}')), 'ok',
  '[7.4] a branch manager allows it above the limit with a reason');
select is((select row(is_over_limit, override_reason) from public.wallet_entries
           where customer_id = :cust2 and entry_kind = 'charge' and amount = 500),
  row(true, 'Regular customer, pays monthly'::text), 'the over-limit charge keeps the manager''s reason');
select is(pg_temp.bal(:cust2), 1100.00::numeric, 'the customer owes 1,100');
select is(pg_temp.m(:a_manager, 'record_payment', pg_temp.pay('LS-940002', 'refund', 'pay_later', '1',
  '{"reason": "Test"}')), 'pay_later_final_only', 'nothing is refunded in Pay Later');

-- The job panel tells the final payment what is owed and the limit.
select is(pg_temp.read_as(:a_reception, format('select public.money_job_panel(%L)', pg_temp.job('LS-940002'))) -> 'pay_later',
  jsonb_build_object('balance', 1100.00, 'limit', 1000.00, 'available', 0, 'may_override', false),
  'the payment panel shows the receptionist what is owed, the limit and that only a manager may go above');
select is(pg_temp.read_as(:a_manager, format('select public.money_job_panel(%L)', pg_temp.job('LS-940002'))) -> 'pay_later' ->> 'may_override',
  'true', 'and the manager that they may');

-- ======================================================================== settlement (DL-702) [7.4]
select is(pg_temp.settle(:a_field1, :cust2, '100'), 'not_allowed',
  'field staff (own jobs only) do not take settlements at the desk');
select is(pg_temp.settle(:a_reception, :cust2, '100', 'pay_later'), 'mode_invalid', 'a settlement is paid in another mode');
select is(pg_temp.settle(:a_reception, :cust2, '1100.01'), 'more_than_owed', 'not more than is owed');
select is(pg_temp.settle(:a_reception, :cust2, '300'), 'ok', 'the receptionist takes 300 cash at the desk');
select is(pg_temp.bal(:cust2), 800.00::numeric, 'the customer owes 800');
select is(pg_temp.due('LS-940001'), 0.00::numeric, 'the settlement is not counted on any bill (DL-703)');
select is(app.money_expected_desk_cash(:tenant_a, :a_branch_parent, app.money_open_date(:tenant_a, :a_branch_parent))
          - (select coalesce(sum(p.signed_amount), 0) from public.payments p
             where p.tenant_id = :tenant_a and p.branch_id = :a_branch_parent and p.is_cash_like and p.is_desk_collection
               and p.business_date = app.money_open_date(:tenant_a, :a_branch_parent) and p.kind <> 'pay_later_settlement')
          - (select coalesce(sum(case when h.kind = 'reverse' then -h.amount else h.amount end), 0) from public.cash_handovers h
             where h.tenant_id = :tenant_a and h.branch_id = :a_branch_parent
               and h.business_date = app.money_open_date(:tenant_a, :a_branch_parent)),
  300.00::numeric, 'a desk cash settlement counts in the branch''s desk cash for the day-end close');
select is(pg_temp.in_hand(:a_field1), 0.00::numeric, 'field staff 1 holds no cash yet');
select is(pg_temp.settle(:a_reception, :cust2, '200', 'cash', jsonb_build_object('collected_by_staff_id', :a_field1)), 'ok',
  'a settlement field staff 1 collected at the customer''s door is recorded as theirs');
select is(pg_temp.in_hand(:a_field1), 200.00::numeric, '[7.4] a cash settlement appears in cash in hand of the person who collected it');
select ok(exists (select 1 from public.notifications n where n.recipient_staff_id = :a_field1
                  and n.event_key = 'money.cash_recorded_for_you'), 'and they are told it was booked to them');
select is(pg_temp.settle(:a_reception, :cust2, '10', 'cash', jsonb_build_object('collected_by_staff_id', :b_field)),
  'collector_invalid', 'a collector from another company is refused');
select is(pg_temp.bal(:cust2), 600.00::numeric, 'the customer owes 600');
create temp table k1 as select gen_random_uuid() as k;
select is(pg_temp.pl(:a_reception, 'record_settlement', jsonb_build_object('customer_id', :cust2, 'branch_id', :a_branch_parent,
  'payment_mode_id', pg_temp.mode(:tenant_a, 'upi'), 'amount', '50', 'request_key', (select k from k1))), 'ok', 'a UPI settlement');
select is(pg_temp.pl(:a_reception, 'record_settlement', jsonb_build_object('customer_id', :cust2, 'branch_id', :a_branch_parent,
  'payment_mode_id', pg_temp.mode(:tenant_a, 'upi'), 'amount', '50', 'request_key', (select k from k1))), 'ok',
  'the same tap twice ...');
select is(pg_temp.bal(:cust2), 550.00::numeric, '... saves once');
select is(pg_temp.settle(:b_owner, :cust2, '10'), 'not_allowed', 'another company cannot settle at this company''s branch');
select is(jsonb_array_length(pg_temp.read_as(:a_reception, format('select public.money_job_panel(%L)', pg_temp.job('LS-940001'))) -> 'payments'),
  1, 'the job''s payment panel lists only its bill''s own payments, not settlements');

-- ======================================================================== corrections (DL-705)
create temp table s1 as select id from public.payments where kind = 'pay_later_settlement' and amount = 300
  and job_id in (pg_temp.job('LS-940001'), pg_temp.job('LS-940002'));
select is(pg_temp.m(:a_cashier, 'correct_payment', jsonb_build_object('payment_id', (select id from s1), 'direction', 'minus',
  'amount', '100', 'reason', 'Counted wrong, it was 200', 'request_key', pg_temp.k())), 'ok',
  'a cashier corrects a settlement down by 100');
select is(pg_temp.bal(:cust2), 650.00::numeric, 'the customer owes that 100 again');
select is(pg_temp.m(:a_cashier, 'correct_payment', jsonb_build_object('payment_id', (select id from s1), 'direction', 'plus',
  'amount', '651', 'reason', 'Test', 'request_key', pg_temp.k())), 'more_than_owed',
  'a settlement cannot be corrected up beyond what is owed');
select is(pg_temp.due('LS-940001'), 0.00::numeric, 'settlement corrections stay off the bill too');
create temp table f1 as select p.id from public.payments p join public.payment_modes m on m.id = p.payment_mode_id
  where p.job_id = pg_temp.job('LS-940002') and p.kind = 'final' and m.base_key = 'pay_later';
select is(pg_temp.m(:a_manager, 'correct_payment', jsonb_build_object('payment_id', (select id from f1), 'direction', 'plus',
  'amount', '10', 'reason', 'More', 'request_key', pg_temp.k())), 'pay_later_final_only',
  'nothing is added in Pay Later by a correction');
select is(pg_temp.m(:a_manager, 'correct_payment', jsonb_build_object('payment_id', (select id from f1), 'direction', 'minus',
  'amount', '50', 'reason', 'Discount agreed', 'request_key', pg_temp.k())), 'ok',
  'a Pay Later final payment is corrected down');
select is(pg_temp.bal(:cust2), 600.00::numeric, 'and the customer owes 50 less');
select is((select count(*) from public.wallet_entries where customer_id = :cust2 and entry_kind in ('correction_plus', 'correction_minus')
           and corrects_entry_id is not null), 2::bigint, 'each correction points at the entry it corrects');
select is(pg_temp.due('LS-940002'), 50.00::numeric, 'and the bill shows 50 due again, to take in another mode');

-- ======================================================================== write-off (Owner only)
select is(pg_temp.pl(:a_manager, 'write_off', jsonb_build_object('customer_id', :cust2, 'amount', '100',
  'reason', 'Bad debt', 'request_key', pg_temp.k())), 'not_allowed', 'a branch manager cannot write off (OW only, DL-212)');
select is(pg_temp.pl(:a_owner, 'write_off', jsonb_build_object('customer_id', :cust2, 'amount', '100',
  'request_key', pg_temp.k())), 'reason_required', 'a write-off needs a reason');
select is(pg_temp.pl(:a_owner, 'write_off', jsonb_build_object('customer_id', :cust2, 'amount', '600.01',
  'reason', 'Bad debt', 'request_key', pg_temp.k())), 'more_than_owed', 'not more than is owed');
select is(pg_temp.pl(:a_owner, 'write_off', jsonb_build_object('customer_id', :cust2, 'amount', '100',
  'reason', 'Customer moved away', 'request_key', pg_temp.k())), 'ok', 'the Owner writes off 100 with a reason');
select is(pg_temp.bal(:cust2), 500.00::numeric, 'the customer owes 500');
select is(pg_temp.as_role(:a_owner, 'none', format($$update public.wallet_entries set amount = 1 where customer_id = %L$$, :cust2)),
  '42501', 'wallet entries never change, not even for the database owner');
select is(pg_temp.as_role(:a_owner, 'none', format($$delete from public.wallet_entries where customer_id = %L$$, :cust2)),
  '42501', 'nor are they deleted');

-- ======================================================================== cancel reversal (DL-704) [7.4]
select pg_temp.new_job('LS-940003', :cust2, '200');
select is(pg_temp.pl(:a_manager, 'set_limit', jsonb_build_object('customer_id', :cust2, 'limit', '5000')), 'ok', 'limit raised');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-940003', 'final', 'pay_later', '200')), 'ok', 'Pay Later 200');
select is(pg_temp.bal(:cust2), 700.00::numeric, 'owes 700');
select pg_temp.login_as(:a_manager);
select public.cancel_job(pg_temp.job('LS-940003'), 'customer_cancelled', 'Customer cancelled');
select is((select cancelled_at is not null from public.jobs where job_number = 'LS-940003'), true, 'the job is cancelled');
select is(pg_temp.bal(:cust2), 500.00::numeric, '[7.4] cancelling a job reverses its Pay Later amount');
select is((select count(*) from public.wallet_entries where customer_id = :cust2 and entry_kind = 'cancel_reversal'
           and job_id = pg_temp.job('LS-940003') and amount = 200), 1::bigint, 'as a cancel reversal naming the job');
select is(pg_temp.due('LS-940003'), 0.00::numeric, 'the cancelled job''s bill shows nothing to refund');

-- Partly paid off already: only what is still owed is reversed; the rest is refunded in another mode.
select pg_temp.new_job('LS-940004', :cust3, '400');
select is(pg_temp.pl(:a_manager, 'set_limit', jsonb_build_object('customer_id', :cust3, 'limit', '1000')), 'ok', 'customer 3 limit');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-940004', 'final', 'pay_later', '400')), 'ok', 'Pay Later 400');
select is(pg_temp.settle(:a_reception, :cust3, '300'), 'ok', 'customer 3 pays 300 of it off');
select pg_temp.login_as(:a_manager);
select public.cancel_job(pg_temp.job('LS-940004'), 'customer_cancelled', 'Customer cancelled');
select is(pg_temp.bal(:cust3), 0.00::numeric, 'what was still owed (100) is reversed, never below zero');
select is(pg_temp.due('LS-940004'), -300.00::numeric, 'the 300 paid off shows as paid above the bill');
select is(pg_temp.m(:a_cashier, 'record_payment', pg_temp.pay('LS-940004', 'refund', 'pay_later', '300', '{"reason": "Cancelled"}')),
  'pay_later_final_only', 'it is not refunded in Pay Later');
select is(pg_temp.m(:a_cashier, 'record_payment', pg_temp.pay('LS-940004', 'refund', 'cash', '300', '{"reason": "Cancelled"}')),
  'ok', 'it is refunded in cash');
select is(pg_temp.due('LS-940004'), 0.00::numeric, 'and the bill is square');

-- A switched-off Pay Later still lets a Pay Later amount be taken back (DL-705).
select pg_temp.new_job('LS-940005', :cust2, '50');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-940005', 'final', 'pay_later', '50')), 'ok', 'Pay Later 50');
select is(pg_temp.pl(:a_owner, 'save_settings', '{"is_on": false, "default_limit": "0"}'), 'ok', 'the Owner switches Pay Later off');
select is((select is_active from public.payment_modes where tenant_id = :tenant_a and base_key = 'pay_later'), false,
  'the mode goes off with it');
select pg_temp.login_as(:a_manager);
select public.cancel_job(pg_temp.job('LS-940005'), 'customer_cancelled', 'Customer cancelled');
select is(pg_temp.bal(:cust2), 500.00::numeric, 'the cancel still reverses the 50 while Pay Later is off');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-940002', 'final', 'pay_later', '1')), 'pay_later_off',
  'no new Pay Later while it is off');
select is(pg_temp.settle(:a_reception, :cust2, '25'), 'ok', 'what is owed can still be paid off');
select is(pg_temp.pl(:a_owner, 'save_settings', '{"is_on": true, "default_limit": "0"}'), 'ok', 'switched on again');

-- ======================================================================== the database's own checks (DL-709)
-- A Pay Later final line without its wallet entry cannot be saved, whoever writes it.
select throws_ok(format($$insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like,
  amount, collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
  values (%L, %L, %L, %L, 'advance', %L, false, 5, %L, true, current_date, gen_random_uuid(), %L)$$,
  :tenant_a, :a_branch_parent, pg_temp.job('LS-940002'), pg_temp.job('LS-940002'), pg_temp.mode(:tenant_a, 'pay_later'),
  :a_owner, :a_owner), '23514', null, 'even the database owner cannot record a Pay Later advance');
savepoint before_orphan;
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                             collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
values (:tenant_a, :a_branch_parent, pg_temp.job('LS-940002'), pg_temp.job('LS-940002'), 'final',
        pg_temp.mode(:tenant_a, 'pay_later'), false, 5, :a_owner, true, current_date, gen_random_uuid(), :a_owner);
select throws_ok($$set constraints public.payments_pay_later_entry immediate$$, '23514', null,
  'a Pay Later final line with no wallet entry is refused when the change is saved');
rollback to savepoint before_orphan;
savepoint before_orphan2;
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                             collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
values (:tenant_a, :a_branch_parent, pg_temp.job('LS-940002'), pg_temp.job('LS-940002'), 'pay_later_settlement',
        pg_temp.mode(:tenant_a, 'cash'), true, 5, :a_owner, true, current_date, gen_random_uuid(), :a_owner);
select throws_ok($$set constraints public.payments_pay_later_entry immediate$$, '23514', null,
  'so is a settlement line that does not lower the wallet');
rollback to savepoint before_orphan2;
select lives_ok($$set constraints public.payments_pay_later_entry immediate$$,
  'every line written by the actions above has its wallet entry');
set constraints public.payments_pay_later_entry deferred;
select is((select coalesce(sum(signed_amount), 0) from public.wallet_entries e
           where e.customer_id in (:cust2, :cust3)), (select sum(pay_later_balance_amount) from public.wallets
                                                      where customer_id in (:cust2, :cust3)),
  'balances equal the sum of their entries');

-- ======================================================================== merge (DL-707)
insert into public.customers (id, tenant_id, mobile, name, source) values
  ('d1d00000-0000-4000-8000-000000000941', :tenant_a, '9811194101', 'Merge Keep', 'phone'),
  ('d1d00000-0000-4000-8000-000000000942', :tenant_a, '9811194102', 'Merge Away', 'phone');
select pg_temp.new_job('LS-940006', 'd1d00000-0000-4000-8000-000000000942', '120');
select is(pg_temp.pl(:a_manager, 'set_limit', jsonb_build_object('customer_id', 'd1d00000-0000-4000-8000-000000000942', 'limit', '800')),
  'ok', 'the duplicate has a limit of 800');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-940006', 'final', 'pay_later', '120')), 'ok',
  'and owes 120 on Pay Later');
select pg_temp.login_as(:a_manager);
select public.merge_customers('d1d00000-0000-4000-8000-000000000941', 'd1d00000-0000-4000-8000-000000000942', 'Same person');
select is(pg_temp.bal('d1d00000-0000-4000-8000-000000000941'), 120.00::numeric, 'the merge moves what is owed to the kept record');
select is(pg_temp.bal('d1d00000-0000-4000-8000-000000000942'), 0.00::numeric, 'the merged record''s wallet is left at zero');
select is((select pay_later_limit_amount from public.wallets where customer_id = 'd1d00000-0000-4000-8000-000000000941'),
  800.00::numeric(14,2), 'the kept record, with no limit of its own, takes the merged record''s limit');
select is((select count(*) from public.wallet_entries e join public.wallet_entries o on o.wallet_id = e.other_wallet_id
           and o.other_wallet_id = e.wallet_id and o.entry_kind = 'transfer_in'
           where e.entry_kind = 'transfer_out' and e.customer_id = 'd1d00000-0000-4000-8000-000000000942'), 1::bigint,
  'as a moved-out and a moved-in entry naming each other');
select is((select customer_id from public.wallets where customer_id = 'd1d00000-0000-4000-8000-000000000942'),
  'd1d00000-0000-4000-8000-000000000942'::uuid, 'the wallet itself stays with its record');
select is(pg_temp.read_as(:a_reception, $$select public.pay_later_customer('d1d00000-0000-4000-8000-000000000942')$$) ->> 'customer_id',
  'd1d00000-0000-4000-8000-000000000941', 'the merged record''s Pay Later card shows the kept record');
select is((pg_temp.read_as(:a_reception, $$select public.pay_later_customer('d1d00000-0000-4000-8000-000000000941')$$) ->> 'oldest_unpaid_at')::timestamptz,
  (select created_at from public.wallet_entries where job_id = pg_temp.job('LS-940006') and entry_kind = 'charge'),
  'the oldest unpaid date follows the original charge');
select is(pg_temp.settle(:a_reception, 'd1d00000-0000-4000-8000-000000000942', '20'), 'ok',
  'a settlement for the merged record goes to the kept record');
select is(pg_temp.bal('d1d00000-0000-4000-8000-000000000941'), 100.00::numeric, 'which now owes 100');
select pg_temp.login_as(:a_manager);
select public.cancel_job(pg_temp.job('LS-940006'), 'customer_cancelled', 'Customer cancelled');
select is(pg_temp.bal('d1d00000-0000-4000-8000-000000000941'), 0.00::numeric,
  'cancelling the moved job reverses on the kept record (100 still owed of its 120)');

-- ======================================================================== reads and the reminder (section 7.3)
create temp table lst as select pg_temp.read_as(:a_reception, $$select public.pay_later_list()$$) as v;
select ok((select v -> 'rows' from lst) @> jsonb_build_array(jsonb_build_object('customer_id', :cust2, 'balance', 475.00,
  'limit', 5000.00, 'has_own_limit', true)), 'the Pay-later list shows customer, balance and limit');
select ok(not ((select v -> 'rows' from lst) @> jsonb_build_array(jsonb_build_object('customer_id', :cust3))),
  'a customer who owes nothing is not listed');
select is((select (v ->> 'total_owed')::numeric from lst), (select sum(pay_later_balance_amount) from public.wallets where tenant_id = :tenant_a),
  'the total owed is over every customer');
select is(pg_temp.read_as(:a_field1, $$select public.pay_later_list()$$), null, 'field staff do not read the list');
select is(pg_temp.read_as(:a_field1, format('select public.pay_later_customer(%L)', :cust2)), null,
  'nor a customer''s Pay Later card');
select is(pg_temp.read_as(:b_owner, format('select public.pay_later_customer(%L)', :cust2)), null,
  'another company''s Owner reads nothing of this customer');
select ok(not (pg_temp.read_as(:b_owner, $$select public.pay_later_list()$$) -> 'rows' @> jsonb_build_array(jsonb_build_object('customer_id', :cust2))),
  'nor lists them');
select is(pg_temp.read_as(:a_reception, format('select public.pay_later_customer(%L)', :cust2)) -> 'can',
  jsonb_build_object('set_limit', false, 'settle', true, 'write_off', false, 'remind', true),
  'the receptionist may settle and remind, not set limits or write off');
select is(pg_temp.read_as(:a_owner, format('select public.pay_later_customer(%L)', :cust2)) -> 'can',
  jsonb_build_object('set_limit', true, 'settle', true, 'write_off', true, 'remind', true), 'the Owner may do all four');
select ok(jsonb_array_length(pg_temp.read_as(:a_reception, format('select public.pay_later_customer(%L)', :cust2)) -> 'entries') >= 10,
  'the card lists the customer''s Pay Later history');

insert into public.message_templates (tenant_id, workspace_id, name, when_used, message_text)
values (:tenant_a, :ws_ls, 'Pay Later reminder', 'pay_later_reminder', 'Dear {customer name}, {amount due} is pending with {branch trade name}.');
create temp table rem as select pg_temp.pl_do(:a_reception, 'open_reminder', jsonb_build_object('customer_id', :cust2)) as v;
select is((select v ->> 'text' from rem), 'Dear Rahul Menon, ₹475.00 is pending with ' ||
  (select trade_name from public.branches where id = :a_branch_parent) || '.',
  'the reminder fills the template with what is owed on Pay Later');
select is((select v ->> 'number' from rem), '919811100002', 'to the customer''s WhatsApp number');
select ok((select last_reminder_at is not null and last_reminder_by = :a_reception from public.wallets where customer_id = :cust2),
  'the last reminder is kept on the wallet');
select is(pg_temp.pl(:a_reception, 'open_reminder', jsonb_build_object('customer_id', :cust3)), 'nothing_owed',
  'no reminder when nothing is owed');
select is(pg_temp.pl(:a_field1, 'open_reminder', jsonb_build_object('customer_id', :cust2)), 'not_allowed',
  'field staff cannot open a Pay Later reminder');
select is(pg_temp.as_role(:a_owner, 'none', format($$insert into public.message_templates (tenant_id, workspace_id, name, when_used, message_text)
  values (%L, %L, 'Bad', 'pay_later_reminder', 'Owes {balance}')$$, :tenant_a, :ws_pd)), '23514',
  'a reminder template takes only the listed placeholders');

-- ======================================================================== review of PR 46
-- B1: no Pay Later on a walk-in whose number is pending, and a job on Pay Later keeps its customer.
select pg_temp.new_job('LS-940020', :cust2, '100');
update public.jobs set is_number_pending = true where id = pg_temp.job('LS-940020');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-940020', 'final', 'pay_later', '100')),
  'pay_later_number_pending', 'no Pay Later while the walk-in''s number is pending (review B1)');
select is(pg_temp.as_role(:a_owner, 'none', format($$
  insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                               collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
  values (%L, %L, %L, %L, 'final', %L, false, 100, %L, true, current_date, gen_random_uuid(), %L)$$,
  :tenant_a, :a_branch_parent, pg_temp.job('LS-940020'), pg_temp.job('LS-940020'), pg_temp.mode(:tenant_a, 'pay_later'),
  :a_reception, :a_reception)), 'pay_later_number_pending',
  'and the database refuses it whoever writes the line');
select pg_temp.new_job('LS-940021', :cust2, '100');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-940021', 'final', 'pay_later', '100')), 'ok',
  'a Pay Later final of 100');
select is(pg_temp.as_role(:a_owner, 'none', format($$update public.jobs set customer_id = %L where id = %L$$,
  :cust3, pg_temp.job('LS-940021'))), 'pay_later_job_customer',
  'the job''s customer cannot change while its Pay Later amount is on the account (review B1)');
select is(pg_temp.m(:a_manager, 'correct_payment', jsonb_build_object('payment_id',
    (select p.id from public.payments p where p.job_id = pg_temp.job('LS-940021') and p.kind = 'final'),
    'direction', 'minus', 'amount', '100', 'reason', 'Paid in cash instead', 'request_key', pg_temp.k())), 'ok',
  'the Pay Later amount is corrected off');
select is(pg_temp.as_role(:a_owner, 'none', format($$update public.jobs set customer_id = %L where id = %L$$,
  :cust3, pg_temp.job('LS-940021'))), 'ok', 'then the customer can change');

-- S1: the Phase 1 rule stays for every other mode: no minus correction in a switched-off mode.
select pg_temp.new_job('LS-940022', :cust3, '100');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-940022', 'advance', 'upi', '50')), 'ok',
  'a UPI advance of 50');
update public.payment_modes set is_active = false where tenant_id = :tenant_a and base_key = 'upi';
select is(pg_temp.m(:a_manager, 'correct_payment', jsonb_build_object('payment_id',
    (select p.id from public.payments p where p.job_id = pg_temp.job('LS-940022') and p.kind = 'advance'),
    'direction', 'minus', 'amount', '10', 'reason', 'Test', 'request_key', pg_temp.k())), 'mode_inactive',
  'a minus correction in switched-off UPI is still refused (review S1; only Pay Later is exempt, DL-705)');
update public.payment_modes set is_active = true where tenant_id = :tenant_a and base_key = 'upi';

-- S2: the Pay-later list gives the same oldest unpaid date as the card.
select is((select (r ->> 'oldest_unpaid_at')::timestamptz
           from jsonb_array_elements(pg_temp.read_as(:a_owner, $$select public.pay_later_list()$$) -> 'rows') r
           where r ->> 'customer_id' = :cust2::text),
  (pg_temp.read_as(:a_owner, format('select public.pay_later_customer(%L)', :cust2)) ->> 'oldest_unpaid_at')::timestamptz,
  'the list and the card agree on the oldest unpaid date');

select * from finish();
rollback;
