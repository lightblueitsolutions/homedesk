-- Phase 3 step 5: membership packages and prepaid balance (Phase 3 section 6). Packages, the job-free
-- sale paid now (and counted in the desk's cash), the Prepaid Balance payment mode (spent on the
-- final payment, given back by a correction, a cancel, an invoice correction; never refunded as
-- money), visits on completed jobs, the Owner's extension, nightly expiry, the shared wallet page,
-- reads per role and two companies. Separation of the tables runs in 10_separation.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''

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
create function pg_temp.ms(p_user uuid, p_action text, p_args jsonb) returns text
language sql as $$ select pg_temp.door('memberships_action', p_user, p_action, p_args) $$;
create function pg_temp.ms_do(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v jsonb; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  v := public.memberships_action(v_session, '198.51.100.98'::inet, p_action, p_args);
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return v -> 'data';
end;
$$;
create function pg_temp.done(p_job uuid) returns void
language sql as $$
  update public.jobs j set stage_id = (select s.id from public.workspace_stages s where s.workspace_id = j.workspace_id and s.tag = 'completed'),
                           stage_changed_at = now(), completed_at = now(), completed_by = 'd1c00000-0000-4000-8000-000000000002'
  where j.id = p_job
$$;
create function pg_temp.prepaid(p_customer uuid) returns numeric
language sql as $$ select coalesce((select prepaid_balance_amount from public.wallets where customer_id = p_customer), 0) $$;
create function pg_temp.pkg(p_name text) returns uuid language sql as $$ select id from public.membership_packages where name = p_name $$;
create function pg_temp.sale(p_customer uuid, p_pkg text, p_lines jsonb, p_key text default null) returns jsonb
language sql as $$
  select jsonb_build_object('customer_id', p_customer, 'package_id', pg_temp.pkg(p_pkg),
                            'branch_id', 'd1b00000-0000-4000-8000-000000000001', 'lines', p_lines,
                            'request_key', coalesce(p_key, pg_temp.k()))
$$;
create function pg_temp.line(p_mode text, p_amount text) returns jsonb
language sql as $$
  select jsonb_build_object('payment_mode_id', pg_temp.mode('d1000000-0000-4000-8000-000000000000', p_mode), 'amount', p_amount)
$$;
create function pg_temp.pkgargs(p_name text, p_extra jsonb) returns jsonb
language sql as $$
  select jsonb_build_object('name', p_name, 'kind', 'visit_bundle', 'visit_workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000002'),
                            'visits', '3', 'price', '500', 'valid_days', '365', 'is_active', true) || p_extra
$$;
create temp table mc as
  with a as (insert into public.customers (tenant_id, mobile, name, source)
             values (:tenant_a, '9811100071', 'Meera Member', 'phone') returning id),
       b as (insert into public.customers (tenant_id, mobile, name, source)
             values (:tenant_a, '9811100072', 'Second Member', 'phone') returning id)
  select a.id as c1, b.id as c2 from a, b;

-- ======================================================================== the door
select is(pg_temp.as_role(:a_owner, 'authenticated',
  format($$select public.memberships_action(%L, '1.2.3.4', 'save_package', '{}')$$, gen_random_uuid())), '42501',
  'signed-in users cannot call the memberships door');
select is(pg_temp.as_role(:a_owner, 'authenticated', $$select public.wallet_shared('x')$$), '42501',
  'nor read a shared wallet directly');
select is(pg_temp.as_role(:a_owner, 'authenticated',
  format($$insert into public.customer_memberships (tenant_id, branch_id, customer_id, package_id, price_amount, starts_on,
           ends_on, request_key) select %L, %L, %L, id, 0, current_date, current_date, gen_random_uuid()
           from public.membership_packages limit 1$$, :tenant_a, :a_branch_parent, (select c1 from mc))), '42501',
  'the Owner cannot write a membership directly');

-- A statement run as written: 'saved', or the rule key (HINT), else the error code.
create function pg_temp.raw(p_sql text) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  execute p_sql;
  return 'saved';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return coalesce(nullif(v_hint, ''), v_state);
end;
$$;

-- ======================================================================== the mode (DL-987)
select is((select row(is_active, is_locked, is_cash_like, is_built_in) from public.payment_modes
           where tenant_id = :tenant_a and base_key = 'prepaid_balance'),
  row(false, false, false, true), 'every company has a built-in Prepaid Balance mode, off and not cash-like');
select is(pg_temp.raw($$update public.payment_modes set is_cash_like = true where base_key = 'prepaid_balance'$$),
  '42501', 'it can never be made cash-like, whoever writes (a built-in mode''s setting is fixed)');

-- ======================================================================== packages
select is(pg_temp.ms(:a_manager, 'save_package', pg_temp.pkgargs('Five visits', '{}')), 'not_allowed',
  'a branch manager cannot make packages (Manage loyalty settings: Owner)');
select is(pg_temp.ms(:a_owner, 'save_package', pg_temp.pkgargs('Bad', '{"visits": "0"}')), 'membership_visits_invalid',
  'visits are 1 to 1,000');
select is(pg_temp.ms(:a_owner, 'save_package', pg_temp.pkgargs('Bad', '{"visit_workspace_ids": []}')), 'membership_workspaces_required',
  'a visit bundle covers at least one workspace');
select is(pg_temp.ms(:a_owner, 'save_package', pg_temp.pkgargs('Bad', jsonb_build_object('visit_workspace_ids',
  jsonb_build_array('e2a00000-0000-4000-8000-000000000001')))), 'value_invalid', 'another company''s workspace cannot be covered');
select is(pg_temp.ms(:a_owner, 'save_package', pg_temp.pkgargs('Bad', '{"kind": "prepaid_balance"}')), 'membership_prepaid_invalid',
  'a prepaid package needs its amount');
select is(pg_temp.ms(:a_owner, 'save_package', pg_temp.pkgargs('Bad', '{"valid_days": "0"}')), 'membership_days_invalid',
  'valid for 1 to 3,650 days');
select is(pg_temp.ms(:a_owner, 'save_package', pg_temp.pkgargs('Three visits', '{}')), 'ok', 'the Owner makes a visit bundle');
select is((select is_active from public.payment_modes where tenant_id = :tenant_a and base_key = 'prepaid_balance'), false,
  'the Prepaid Balance mode stays off for a visit bundle');
select is(pg_temp.ms(:a_owner, 'save_package', pg_temp.pkgargs('Wallet 1000', '{"kind": "prepaid_balance", "prepaid_amount": "1000", "price": "900"}')),
  'ok', 'and a prepaid package: pay 900, get 1,000 to spend');
select is((select is_active from public.payment_modes where tenant_id = :tenant_a and base_key = 'prepaid_balance'), true,
  'DL-987: the first prepaid package switches the Prepaid Balance mode on');
select is(pg_temp.ms(:a_owner, 'save_package', pg_temp.pkgargs('Both 200', '{"kind": "both", "prepaid_amount": "200", "price": "0", "valid_days": "30"}')),
  'ok', 'and a free package with visits and 200 to spend');
select is(pg_temp.ms(:a_owner, 'save_package', pg_temp.pkgargs('Old offer', '{"is_active": false}')), 'ok', 'a package switched off');

-- ======================================================================== selling (DL-988)
select is(pg_temp.ms(:a_field1, 'sell', pg_temp.sale((select c1 from mc), 'Wallet 1000', jsonb_build_array(pg_temp.line('cash', '900')))),
  'not_allowed', 'field staff cannot sell memberships');
select is(pg_temp.ms(:a_reception, 'sell', pg_temp.sale((select c1 from mc), 'Old offer', jsonb_build_array(pg_temp.line('cash', '500')))),
  'membership_package_off', 'a switched-off package cannot be sold');
select is(pg_temp.ms(:a_reception, 'sell', pg_temp.sale((select c1 from mc), 'Wallet 1000', jsonb_build_array(pg_temp.line('cash', '800')))),
  'membership_lines_total', 'the payment lines add up to the price');
select pg_temp.pl(:a_owner, 'save_settings', '{"is_on": true, "default_limit": "5000"}');
select is(pg_temp.ms(:a_reception, 'sell', pg_temp.sale((select c1 from mc), 'Wallet 1000', jsonb_build_array(pg_temp.line('pay_later', '900')))),
  'membership_mode_invalid', 'a membership is paid now, never on Pay Later');
select is(pg_temp.ms(:a_reception, 'sell', pg_temp.sale((select c1 from mc), 'Wallet 1000', jsonb_build_array(pg_temp.line('prepaid_balance', '900')))),
  'membership_mode_invalid', 'nor from a prepaid balance');
create temp table cash0 as select app.money_expected_desk_cash(:tenant_a, :a_branch_parent, app.money_open_date(:tenant_a, :a_branch_parent)) as c;
create temp table sk as select gen_random_uuid()::text as k;
select is(pg_temp.ms(:a_reception, 'sell', pg_temp.sale((select c1 from mc), 'Wallet 1000',
  jsonb_build_array(pg_temp.line('cash', '600'), pg_temp.line('upi', '300')), (select k from sk))), 'ok',
  'reception sells the prepaid package: 600 cash and 300 UPI');
select is((select count(*)::int from public.payments where kind = 'membership_sale' and job_id is null and bill_id is null
           and is_desk_collection and collected_by_staff_id = :a_reception), 2,
  'two sale lines with no job, taken at the desk by the seller');
select is(app.money_expected_desk_cash(:tenant_a, :a_branch_parent, app.money_open_date(:tenant_a, :a_branch_parent)),
  (select c + 600 from cash0), '[6.2] the cash line counts in the desk''s cash for the day close');
select is(pg_temp.prepaid((select c1 from mc)), 1000.00::numeric, 'the customer has 1,000 to spend');
select is((pg_temp.ms_do(:a_reception, 'sell', pg_temp.sale((select c1 from mc), 'Wallet 1000',
  jsonb_build_array(pg_temp.line('cash', '600'), pg_temp.line('upi', '300')), (select k from sk))) ->> 'repeated')::boolean, true,
  'the same sale sent again is answered as a repeat');
select is((select count(*)::int from public.customer_memberships where customer_id = (select c1 from mc)), 1, 'and sells once');
select is((select ends_on - starts_on from public.customer_memberships where customer_id = (select c1 from mc)), 364,
  'valid for 365 days, the start day included');
select is(pg_temp.ms(:a_reception, 'sell', pg_temp.sale((select c2 from mc), 'Both 200', '[]'::jsonb)), 'ok',
  'a free package needs no payment line');
select is(pg_temp.ms(:a_reception, 'sell', pg_temp.sale((select c1 from mc), 'Three visits', jsonb_build_array(pg_temp.line('card', '500')))),
  'ok', 'the visit bundle is sold too');
select ok(exists (select 1 from public.activity_log a where a.tenant_id = :tenant_a and a.record_type = 'customer_memberships'
                  and a.ip_address = '198.51.100.94'), 'a sale is in the activity log with the visitor address');

-- A sale line is never corrected, and nothing else may write one.
select is(pg_temp.raw(format($$insert into public.payments (tenant_id, branch_id, kind, payment_mode_id, is_cash_like, amount,
  collected_by_staff_id, is_desk_collection, corrects_payment_id, reason, business_date, request_key, created_by,
  customer_membership_id)
  select tenant_id, branch_id, 'correction_minus', payment_mode_id, is_cash_like, 10, collected_by_staff_id, true, id, 'x',
         business_date, gen_random_uuid(), created_by, customer_membership_id
  from public.payments where kind = 'membership_sale' and amount = 600$$)), 'membership_sale_fixed',
  'DL-988: a membership sale line is never corrected');
select is(pg_temp.raw(format($$insert into public.payments (tenant_id, branch_id, kind, payment_mode_id, is_cash_like, amount,
  collected_by_staff_id, is_desk_collection, business_date, request_key, created_by, customer_membership_id)
  select tenant_id, branch_id, 'membership_sale', payment_mode_id, is_cash_like, 10, collected_by_staff_id, true,
         business_date, gen_random_uuid(), created_by, customer_membership_id
  from public.payments where kind = 'membership_sale' and amount = 600$$)), 'membership_sell_here',
  'nor written outside "Sell membership"');
select is(pg_temp.raw($$insert into public.payments (tenant_id, branch_id, kind, payment_mode_id, is_cash_like, amount,
  collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
  select tenant_id, branch_id, 'final', payment_mode_id, is_cash_like, 10, collected_by_staff_id, true,
         business_date, gen_random_uuid(), created_by
  from public.payments where kind = 'membership_sale' and amount = 600$$), '23514',
  'a payment with no job is only ever a membership sale');

-- ======================================================================== spending (DL-991)
select pg_temp.new_job('LS-975001', (select c1 from mc), '300');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-975001', 'advance', 'prepaid_balance', '100')),
  'prepaid_final_only', 'the prepaid balance pays the final payment only');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-975001', 'final', 'prepaid_balance', '300')), 'ok',
  '[6.2] the customer pays 300 from the prepaid balance');
select is(pg_temp.prepaid((select c1 from mc)), 700.00::numeric, 'spending reduces the balance to 700');
select is((select row(entry_kind, amount) from public.wallet_entries where bucket = 'prepaid'
           and payment_id = (select id from public.payments where job_id = pg_temp.job('LS-975001') and kind = 'final')),
  row('prepaid_spend'::text, 300.00::numeric(14,2)), 'as an append-only wallet entry');
select pg_temp.new_job('LS-975002', (select c1 from mc), '800');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-975002', 'final', 'prepaid_balance', '800')),
  'prepaid_not_enough', 'not more than the balance');
select is(pg_temp.raw(format($$insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id,
  is_cash_like, amount, collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
  select j.tenant_id, j.branch_id, j.id, j.id, 'tip', m.id, false, 10, j.created_by, true, current_date, gen_random_uuid(),
         j.created_by
  from public.jobs j join public.payment_modes m on m.tenant_id = j.tenant_id and m.base_key = 'prepaid_balance'
  where j.id = %L$$, pg_temp.job('LS-975002'))),
  'tip_mode_invalid', 'a tip is never paid from a prepaid balance');
select is(pg_temp.m(:a_manager, 'correct_payment', jsonb_build_object(
  'payment_id', (select id from public.payments where job_id = pg_temp.job('LS-975001') and kind = 'final'),
  'direction', 'minus', 'amount', '100', 'reason', 'Wrong amount', 'request_key', pg_temp.k())), 'ok',
  'a minus correction of the prepaid line ...');
select is(pg_temp.prepaid((select c1 from mc)), 800.00::numeric, '... puts the 100 back on the balance');
select pg_temp.login_as(:a_owner);
select public.cancel_job(pg_temp.job('LS-975001'), 'customer_cancelled', 'Customer cancelled');
select is(pg_temp.prepaid((select c1 from mc)), 1000.00::numeric, 'cancelling the job gives the rest back');
select is(pg_temp.due('LS-975001'), 0.00::numeric, 'and nothing is left to refund');

-- An invoice cut gives prepaid money back first; a refund can never take it as cash.
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-975002', 'final', 'prepaid_balance', '800')), 'ok',
  '800 from the balance');
select is(pg_temp.m(:a_manager, 'correct_invoice_row', jsonb_build_object(
  'row_id', (select id from public.invoice_rows where job_id = pg_temp.job('LS-975002') and row_kind = 'invoice'),
  'direction', 'minus', 'amount', '200', 'reason', 'Wrong price', 'request_key', pg_temp.k())), 'ok', 'the invoice is cut by 200');
select is(pg_temp.prepaid((select c1 from mc)), 400.00::numeric, 'the 200 go back to the balance at once');
-- Pay Later that was written off was never paid: the balance does not come back for it (DL-5708).
savepoint written_off;
select pg_temp.new_job('LS-975009', (select c1 from mc), '300');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-975009', 'final', 'prepaid_balance', '200')), 'ok', '200 from the balance');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-975009', 'final', 'pay_later', '100')), 'ok', '100 on Pay Later');
insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, entry_kind, amount, reason, business_date, request_key, created_by)
select w.tenant_id, :a_branch_parent, w.id, w.customer_id, 'write_off', 100, 'Will not pay', current_date, gen_random_uuid(), :a_owner
from public.wallets w where w.customer_id = (select c1 from mc);
select is(pg_temp.m(:a_manager, 'correct_invoice_row', jsonb_build_object(
  'row_id', (select id from public.invoice_rows where job_id = pg_temp.job('LS-975009') and row_kind = 'invoice'),
  'direction', 'minus', 'amount', '60', 'reason', 'Wrong price', 'request_key', pg_temp.k())), 'ok', 'the bill comes down to 240');
select is(pg_temp.prepaid((select c1 from mc)), 200.00::numeric, 'the customer gave 200 for 240: nothing goes back to the balance');
rollback to savepoint written_off;
savepoint guard;
alter table public.invoice_rows disable trigger invoice_rows_prepaid;
select pg_temp.m(:a_manager, 'correct_invoice_row', jsonb_build_object(
  'row_id', (select id from public.invoice_rows where job_id = pg_temp.job('LS-975002') and row_kind = 'invoice'),
  'direction', 'minus', 'amount', '100', 'reason', 'Wrong price', 'request_key', pg_temp.k()));
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-975002', 'refund', 'cash', '100', '{"reason": "x"}')),
  'prepaid_refund_first', 'a prepaid balance is never refunded as cash');
select is((select row(g.money, g.other) from app.money_give_back_split(:tenant_a, pg_temp.job('LS-975002'), 100) g), row(0::numeric, 100::numeric),
  'nor counted as money to give back');
rollback to savepoint guard;

-- Spread over two packages, the one ending first first.
select pg_temp.new_job('LS-975003', (select c2 from mc), '150');
select pg_temp.ms(:a_reception, 'sell', pg_temp.sale((select c2 from mc), 'Wallet 1000', jsonb_build_array(pg_temp.line('cash', '900'))));
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-975003', 'final', 'prepaid_balance', '150')), 'ok', '150 spent');
select is((select jsonb_object_agg(p.name, e.amount) from public.wallet_entries e
           join public.customer_memberships cm on cm.id = e.customer_membership_id
           join public.membership_packages p on p.id = cm.package_id
           where e.entry_kind = 'prepaid_spend' and e.customer_id = (select c2 from mc)),
  '{"Both 200": 150.00}'::jsonb, 'all from the package ending first (30 days)');
select pg_temp.new_job('LS-975004', (select c2 from mc), '100');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-975004', 'final', 'prepaid_balance', '100')), 'ok', '100 more');
select is((select jsonb_object_agg(p.name, e.amount) from public.wallet_entries e
           join public.customer_memberships cm on cm.id = e.customer_membership_id
           join public.membership_packages p on p.id = cm.package_id
           where e.entry_kind = 'prepaid_spend' and e.customer_id = (select c2 from mc)
             and e.payment_id = (select id from public.payments where job_id = pg_temp.job('LS-975004') and kind = 'final')),
  '{"Both 200": 50.00, "Wallet 1000": 50.00}'::jsonb, 'the last 50 of the first package, then 50 of the next');

-- ======================================================================== visits (DL-992)
select pg_temp.new_job('LS-975010', (select c1 from mc), '100');
select is(pg_temp.ms(:a_reception, 'use_visit', jsonb_build_object('job_id', pg_temp.job('LS-975010'), 'request_key', pg_temp.k())),
  'visit_job_not_completed', 'a visit is used when the job is completed');
select pg_temp.done(pg_temp.job('LS-975010'));
select is(pg_temp.ms(:a_reception, 'use_visit', jsonb_build_object('job_id', pg_temp.job('LS-975010'), 'request_key', pg_temp.k())),
  'ok', '[6.2] staff turn on "Use membership visit" on the completed job');
select is((select (x ->> 'visits_left')::int from jsonb_array_elements(
           pg_temp.read_as(:a_reception, format('select public.customer_memberships_read(%L)', (select c1 from mc))) -> 'memberships') x
           where x ->> 'name' = 'Three visits'), 2, 'one of the three visits is used');
select is(pg_temp.ms(:a_reception, 'use_visit', jsonb_build_object('job_id', pg_temp.job('LS-975010'), 'request_key', pg_temp.k())),
  'visit_already_used', 'a job uses one visit at most');
select ok((select count(*) from public.invoice_rows where job_id = pg_temp.job('LS-975010')) = 1,
  '[6.2] the invoice row is still recorded');
select is(pg_temp.ms(:a_reception, 'return_visit', jsonb_build_object('job_id', pg_temp.job('LS-975010'), 'request_key', pg_temp.k())),
  'ok', 'turning it off gives the visit back');
select is(pg_temp.ms(:a_reception, 'return_visit', jsonb_build_object('job_id', pg_temp.job('LS-975010'), 'request_key', pg_temp.k())),
  'visit_not_used', 'once');
select is(pg_temp.ms(:a_field1, 'use_visit', jsonb_build_object('job_id', pg_temp.job('LS-975010'), 'request_key', pg_temp.k())),
  'not_found', 'field staff cannot use a visit on a job that is not theirs');
-- A job in a workspace the package does not cover.
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, requested_on, needs_text,
                         is_pending_lead, stage_id, first_entry_by, created_by)
values (:tenant_a, :a_branch_parent, :ws_pd, 'PD-975011', (select c1 from mc), current_date, 'Not covered', false,
        (select id from public.workspace_stages where workspace_id = :ws_pd and tag = 'new'), :a_reception, :a_reception);
select pg_temp.done(pg_temp.job('PD-975011'));
select is(pg_temp.ms(:a_reception, 'use_visit', jsonb_build_object('job_id', pg_temp.job('PD-975011'), 'request_key', pg_temp.k())),
  'visit_not_covered', 'a package covers only its own workspaces');
-- All three visits.
select pg_temp.new_job(n, (select c1 from mc), '50') from unnest(array['LS-975012', 'LS-975013', 'LS-975014', 'LS-975015']) n;
select pg_temp.done(pg_temp.job(n)) from unnest(array['LS-975012', 'LS-975013', 'LS-975014', 'LS-975015']) n;
select is((select array_agg(pg_temp.ms(:a_reception, 'use_visit', jsonb_build_object('job_id', pg_temp.job(n), 'request_key', pg_temp.k()))
                            order by n) from unnest(array['LS-975012', 'LS-975013', 'LS-975014', 'LS-975015']) n),
  array['ok', 'ok', 'ok', 'visit_not_covered'], 'three visits, and the fourth job finds no visit left');
select is(pg_temp.raw(format($$select set_config('app.membership_writer', 'on', true);
  insert into public.membership_entries (tenant_id, branch_id, membership_id, entry_kind, visits, job_id, request_key)
  select tenant_id, branch_id, id, 'visit_used', 1, %L, gen_random_uuid() from public.customer_memberships
  where package_id = pg_temp.pkg('Three visits')$$, pg_temp.job('LS-975015'))), 'visit_none_left',
  'the rule itself refuses a visit beyond the bundle');
select set_config('app.membership_writer', '', true);

-- ======================================================================== extension (DL-993)
create temp table m3 as select id, ends_on from public.customer_memberships where package_id = pg_temp.pkg('Three visits');
select is(pg_temp.ms(:a_manager, 'extend', jsonb_build_object('membership_id', (select id from m3),
  'new_ends_on', (select ends_on + 30 from m3), 'reason', 'Goodwill', 'request_key', pg_temp.k())), 'not_allowed',
  'only the Owner extends a membership');
select is(pg_temp.ms(:a_owner, 'extend', jsonb_build_object('membership_id', (select id from m3),
  'new_ends_on', (select ends_on + 30 from m3), 'request_key', pg_temp.k())), 'reason_required', 'with a reason');
select is(pg_temp.ms(:a_owner, 'extend', jsonb_build_object('membership_id', (select id from m3),
  'new_ends_on', (select ends_on - 1 from m3), 'reason', 'Goodwill', 'request_key', pg_temp.k())), 'extend_date_invalid',
  'to a later date');
select is(pg_temp.ms(:a_owner, 'extend', jsonb_build_object('membership_id', (select id from m3),
  'new_ends_on', (select ends_on + 30 from m3), 'reason', 'Goodwill', 'request_key', pg_temp.k())), 'ok',
  '[6.2] the Owner extends it by 30 days, with a reason');
select is((select ends_on from public.customer_memberships where id = (select id from m3)), (select ends_on + 30 from m3),
  'the end date moves');
select is(pg_temp.as_role(:a_owner, 'none', format($$update public.customer_memberships set ends_on = ends_on + 1 where id = %L$$,
  (select id from m3))), '42501', 'the end date moves only by an extension, even for the database owner');
select is(pg_temp.as_role(:a_owner, 'none', format($$update public.customer_memberships set price_amount = 1 where id = %L$$,
  (select id from m3))), '42501', 'a sold package keeps its terms');

-- ======================================================================== expiry (DL-994)
-- A package that ended yesterday (test setup: sold in the past).
select set_config('app.membership_writer', 'on', true);
create temp table mold as
  with m as (insert into public.customer_memberships (tenant_id, branch_id, customer_id, package_id, visit_workspace_ids, visits,
                                                      prepaid_amount, price_amount, starts_on, ends_on, request_key, created_by)
             select :tenant_a, :a_branch_parent, (select c2 from mc), id, visit_workspace_ids, visits, prepaid_amount, 0,
                    current_date - 40, current_date - 1, gen_random_uuid(), :a_reception
             from public.membership_packages where name = 'Both 200' returning id)
  select id from m;
select set_config('app.membership_writer', '', true);
select pg_temp.raw(format($$insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, bucket, entry_kind,
  amount, customer_membership_id, business_date, request_key, created_by)
  select %L, %L, w.id, w.customer_id, 'prepaid', 'prepaid_credit', 200, %L, current_date, gen_random_uuid(), %L
  from public.wallets w where w.customer_id = %L$$, :tenant_a, :a_branch_parent, (select id from mold), :a_reception,
  (select c2 from mc)));
create temp table pre0 as select pg_temp.prepaid((select c2 from mc)) as p;
select is(pg_temp.ms(:a_owner, 'extend', jsonb_build_object('membership_id', (select id from mold),
  'new_ends_on', current_date + 10, 'reason', 'Late', 'request_key', pg_temp.k())), 'membership_expired',
  'DL-993: an ended package cannot be extended');
select ok(app.run_membership_expiry() >= 1, 'the nightly run finds the package that ended yesterday');
select is((select row(entry_kind, visits) from public.membership_entries where membership_id = (select id from mold)),
  row('expired'::text, 3), '[6.2] its 3 unused visits expire');
select is(pg_temp.prepaid((select c2 from mc)), (select p - 200 from pre0), 'and its 200 prepaid balance expires');
select lives_ok('select app.run_membership_expiry()', 'running it again ...');
select is((select count(*)::int from public.membership_entries where membership_id = (select id from mold)), 1,
  '... writes nothing twice');

-- ======================================================================== given back after the end (DL-1730)
-- Prepaid money given back after its package has ended is never put back on that package (it could
-- not be spent and would expire): the bill stays over-paid and is refunded as money.
create temp table mc3 as
  with a as (insert into public.customers (tenant_id, mobile, name, source)
             values (:tenant_a, '9811100073', 'Third Member', 'phone') returning id)
  select id from a;
select is(pg_temp.ms(:a_reception, 'sell', pg_temp.sale((select id from mc3), 'Wallet 1000', jsonb_build_array(pg_temp.line('cash', '900')))),
  'ok', 'a third customer buys 1,000 prepaid');
select pg_temp.new_job('LS-975020', (select id from mc3), '300');
select pg_temp.new_job('LS-975021', (select id from mc3), '200');
select pg_temp.new_job('LS-975022', (select id from mc3), '100');
select pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-975020', 'final', 'prepaid_balance', '300'));
select pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-975021', 'final', 'prepaid_balance', '200'));
select pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-975022', 'final', 'prepaid_balance', '100'));
select is(pg_temp.prepaid((select id from mc3)), 400.00::numeric, '600 paid from the balance on three bills');
-- Test setup: the package's dates moved into the past, as if it was sold 40 days ago and ended yesterday.
set constraints all immediate;
alter table public.customer_memberships disable trigger customer_memberships_frozen;
alter table public.customer_memberships disable trigger customer_memberships_writer;
update public.customer_memberships set starts_on = current_date - 40, ends_on = current_date - 1
where customer_id = (select id from mc3);
alter table public.customer_memberships enable trigger customer_memberships_frozen;
alter table public.customer_memberships enable trigger customer_memberships_writer;
select pg_temp.login_as(:a_owner);
select public.cancel_job(pg_temp.job('LS-975020'), 'customer_cancelled', 'Customer cancelled');
select is((select count(*)::int from public.wallet_entries where customer_id = (select id from mc3) and entry_kind = 'prepaid_return'),
  0, 'a job cancelled after the end date puts nothing back on the ended package');
select is(pg_temp.due('LS-975020'), -300.00::numeric, 'the bill stays over-paid by 300');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-975020', 'refund', 'cash', '300', '{"reason": "Cancelled"}')),
  'ok', 'so the customer gets the 300 back as money');
select is(pg_temp.m(:a_manager, 'correct_invoice_row', jsonb_build_object(
  'row_id', (select id from public.invoice_rows where job_id = pg_temp.job('LS-975021') and row_kind = 'invoice'),
  'direction', 'minus', 'amount', '50', 'reason', 'Wrong price', 'request_key', pg_temp.k())), 'ok',
  'an invoice cut after the end date');
select is(pg_temp.due('LS-975021'), -50.00::numeric, 'leaves 50 over-paid, not on the ended package');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-975021', 'refund', 'cash', '50', '{"reason": "Price cut"}')),
  'ok', 'and it is refunded as money');
select is(pg_temp.m(:a_manager, 'correct_payment', jsonb_build_object(
  'payment_id', (select id from public.payments where job_id = pg_temp.job('LS-975022') and kind = 'final'),
  'direction', 'minus', 'amount', '100', 'reason', 'Wrong amount', 'request_key', pg_temp.k())), 'prepaid_package_ended',
  'a minus correction of a line from an ended package is refused: refund the money instead');
select is(pg_temp.prepaid((select id from mc3)), 400.00::numeric, 'the ended package''s balance is unchanged throughout');

-- ======================================================================== the shared wallet (DL-995)
create temp table share as select pg_temp.ms_do(:a_reception, 'share_wallet',
  jsonb_build_object('customer_id', (select c1 from mc), 'request_key', pg_temp.k())) as s;
select ok((select s ->> 'token' from share) ~ '^[A-Za-z0-9_-]{43}$', 'Share wallet makes a random code');
select is((select count(*)::int from public.wallet_share_links where token_hash = app.auth_hash_token((select s ->> 'token' from share))), 1,
  'only its fingerprint is kept');
select is((select s ->> 'mobile' from share), '+919811100071', 'the server gets the number for the WhatsApp link');
-- Free delivery: one with no end, one until tomorrow, and two that count no more (DL-6416).
insert into public.free_delivery_entitlements (tenant_id, customer_id, workspace_ids, ends_at, reason, request_key, created_by, created_at, removed_at, removed_by, removed_reason)
select :tenant_a, (select c1 from mc), array[w::uuid], e, 'Test', gen_random_uuid(), :a_owner, now() - interval '3 days', r,
       case when r is not null then :a_owner::uuid end, case when r is not null then 'Test' end
from (values ('d1a00000-0000-4000-8000-000000000001', null::timestamptz, null::timestamptz),
             ('d1a00000-0000-4000-8000-000000000002', now() + interval '1 day', null),
             ('d1a00000-0000-4000-8000-000000000002', now() - interval '1 day', null),
             ('d1a00000-0000-4000-8000-000000000001', null, now())) f(w, e, r);
create temp table page as select public.wallet_shared((select s ->> 'token' from share)) as p;
select is((select p ->> 'state' from page), 'ok', 'the link opens the page');
select is((select p ->> 'name' from page), 'Meera', 'with the customer''s first name only');
select is((select (p ->> 'prepaid_balance')::numeric from page), 400.00::numeric, 'the prepaid balance');
select is((select jsonb_array_length(p -> 'memberships') from page), 2, 'the live memberships');
select is((select array(select jsonb_object_keys(p) order by 1) from page),
  array['company', 'currency', 'expires_at', 'free_delivery', 'free_delivery_until', 'memberships', 'name', 'pay_later', 'points',
        'prepaid_balance', 'state'], '[6.3] and nothing else');
select is((select jsonb_agg(jsonb_build_object('w', f -> 'workspaces' ->> 0, 'n', f ->> 'ends_at' is null) order by f ->> 'ends_at' nulls first)
           from page, jsonb_array_elements(p -> 'free_delivery') f),
  (select jsonb_agg(jsonb_build_object('w', w.display_name, 'n', w.id = :ws_pd) order by w.id)
   from public.workspaces w where w.id in (:ws_pd, :ws_ls)),
  'free delivery with its workspaces, also the one with no end; ended and removed ones are not there');
select is(public.wallet_shared((case when left((select s ->> 'token' from share), 1) = 'x' then 'y' else 'x' end)
  || substr((select s ->> 'token' from share), 2)) ->> 'state', 'not_found', 'a wrong code finds nothing');
select is(public.wallet_shared('short') ->> 'state', 'not_found', 'nor a malformed one');
insert into public.wallet_share_links (tenant_id, customer_id, token_hash, expires_at, request_key, created_by)
values (:tenant_a, (select c1 from mc), app.auth_hash_token(repeat('e', 43)), now() - interval '1 minute', gen_random_uuid(), :a_owner);
select is(public.wallet_shared(repeat('e', 43)) ->> 'state', 'expired', 'a link past its 7 days says expired and shows nothing');
select is(pg_temp.ms(:a_field1, 'share_wallet', jsonb_build_object('customer_id', (select c1 from mc), 'request_key', pg_temp.k())),
  'not_allowed', 'field staff cannot share a wallet');

-- ======================================================================== Loyalty switched off, company paused (DL-1740)
-- Test setup: the platform's override row changed directly, as the Super admin's switch would.
update public.tenant_module_overrides set override_state = 'off' where tenant_id = :tenant_a and module_key = 'loyalty';
select is(public.wallet_shared((select s ->> 'token' from share)) ->> 'state', 'not_found',
  'with Loyalty off the shared wallet page shows nothing');
select is(pg_temp.ms(:a_reception, 'share_wallet', jsonb_build_object('customer_id', (select c1 from mc), 'request_key', pg_temp.k())),
  'module_off', 'and no new wallet link can be made');
select pg_temp.new_job('LS-975030', (select c1 from mc), '100');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-975030', 'final', 'prepaid_balance', '100')), 'ok',
  'DL-1741: prepaid money the customer already paid can still be spent while Loyalty is off');
select is(pg_temp.prepaid((select c1 from mc)), 300.00::numeric, 'the balance goes down');
select pg_temp.login_as(:a_owner);
select public.cancel_job(pg_temp.job('LS-975030'), 'customer_cancelled', 'Customer cancelled');
select is(pg_temp.prepaid((select c1 from mc)), 400.00::numeric, 'and a cancel gives it back, Loyalty still off');
select ok(app.p4_table_module('wallet_share_links') = 'loyalty' and app.p4_table_module('customer_memberships') = 'loyalty'
          and app.p4_table_module('membership_entries') = 'loyalty' and app.p4_table_module('promoter_pay_lines') = 'loyalty',
  'wallet links and memberships follow the Loyalty switch');
select ok(app.p4_table_module('wallets') is null and app.p4_table_module('wallet_entries') is null,
  'the wallet itself belongs to Money (Pay Later), never switched off (DL-1844)');
select ok(position('app.module_on(cm.tenant_id, ''loyalty'')' in pg_get_functiondef('app.run_membership_expiry()'::regprocedure)) > 0
          and position('app.tenant_status(cm.tenant_id) = ''active''' in pg_get_functiondef('app.run_membership_expiry()'::regprocedure)) > 0,
  'the nightly expiry skips companies with Loyalty off or not active');
update public.tenant_module_overrides set override_state = 'from_plan' where tenant_id = :tenant_a and module_key = 'loyalty';
select is(public.wallet_shared((select s ->> 'token' from share)) ->> 'state', 'ok', 'switched back on, the page opens again');
update public.tenant_subscriptions set status = 'suspended' where tenant_id = :tenant_a;
select is(public.wallet_shared((select s ->> 'token' from share)) ->> 'state', 'not_found', 'a paused company''s wallet page shows nothing');
update public.tenant_subscriptions set status = 'active' where tenant_id = :tenant_a;
select ok(not has_function_privilege('service_role', 'app.p4_wallet_shared_inner(text)', 'execute'),
  'the page''s inner read is reached only through the wrapper');

-- ======================================================================== never edited, reads
select is(pg_temp.as_role(:a_owner, 'service_role', $$update public.membership_entries set visits = 2$$), '42501',
  'membership movements are never edited');
select is(pg_temp.as_role(:a_owner, 'service_role', $$update public.wallet_entries set amount = 1 where bucket = 'prepaid'$$), '42501',
  'nor prepaid entries');
select is(pg_temp.as_role(:a_owner, 'none', $$update public.wallet_share_links set expires_at = now() + interval '1 year'$$), '42501',
  'a share link cannot be made to last longer');
select is((pg_temp.read_as(:a_reception, format('select public.customer_memberships_read(%L)', (select c1 from mc))) ->> 'prepaid_balance')::numeric,
  400.00::numeric, 'the desk reads the customer''s memberships and balance');
select is(pg_temp.read_as(:a_field1, format('select public.customer_memberships_read(%L)', (select c1 from mc))), null,
  'field staff do not');
select is(pg_temp.read_as(:b_owner, format('select public.customer_memberships_read(%L)', (select c1 from mc))), null,
  'nor does another company');
select is(jsonb_array_length(pg_temp.read_as(:a_reception, 'select public.membership_packages_list()') -> 'packages'), 4,
  'sellers see the active packages (three here and the fixture''s)');
select is(jsonb_array_length(pg_temp.read_as(:a_owner, 'select public.membership_packages_list()') -> 'packages'), 5,
  'the Owner sees every package');
select is(pg_temp.read_as(:a_field1, 'select public.membership_packages_list()'), null, 'field staff see none');
select is((pg_temp.read_as(:a_reception, format('select public.memberships_for_job(%L)', pg_temp.job('LS-975012'))) -> 'on_job' ->> 'name'),
  'Three visits', 'the job sheet shows the visit used on it');
select is(pg_temp.read_as(:b_owner, format('select public.memberships_for_job(%L)', pg_temp.job('LS-975012'))), null,
  'another company learns nothing about the job');

-- ======================================================================== a sale cancelled (DL-6040)
set constraints all deferred;
create temp table cc as
  with a as (insert into public.customers (tenant_id, mobile, name, source)
             values (:tenant_a, '9811100078', 'Third Member', 'phone') returning id)
  select a.id as c3 from a;
create function pg_temp.sold(p_name text) returns uuid
language sql as $$
  select cm.id from public.customer_memberships cm join public.membership_packages p on p.id = cm.package_id
  where cm.customer_id = (select c3 from cc) and p.name = p_name
$$;
create function pg_temp.undo(p_membership uuid, p_extra jsonb default '{}') returns jsonb
language sql as $$
  select jsonb_build_object('membership_id', p_membership, 'reason', 'Sold to the wrong person', 'request_key', pg_temp.k()) || p_extra
$$;
create function pg_temp.desk() returns numeric
language sql as $$
  select app.money_expected_desk_cash('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001',
           app.money_open_date('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001'))
$$;
select is(pg_temp.ms(:a_owner, 'save_package', pg_temp.pkgargs('Visits and 1000', '{"kind": "both", "prepaid_amount": "1000", "price": "900"}')),
  'ok', 'a package with three visits and 1,000 to spend, for 900');
create temp table desk0 as select pg_temp.desk() as c,
  app.money_open_date(:tenant_a, :a_branch_parent) as d;
select is(pg_temp.ms(:a_reception, 'sell', pg_temp.sale((select c3 from cc), 'Visits and 1000',
  jsonb_build_array(pg_temp.line('cash', '600'), pg_temp.line('upi', '300')))), 'ok', 'reception sells it: 600 cash and 300 UPI');

select is(pg_temp.ms(:a_reception, 'cancel_sale', pg_temp.undo(pg_temp.sold('Visits and 1000'))), 'not_allowed',
  'the person who sold it cannot cancel the sale');
select is(pg_temp.ms(:a_manager, 'cancel_sale', pg_temp.undo(pg_temp.sold('Visits and 1000'))), 'not_allowed', 'nor can a branch manager');
select is(pg_temp.ms(:b_owner, 'cancel_sale', pg_temp.undo(pg_temp.sold('Visits and 1000'))), 'not_found',
  'for another company''s Owner it does not exist');
select is(pg_temp.ms(:a_owner, 'cancel_sale', pg_temp.undo(pg_temp.sold('Visits and 1000'), '{"reason": " "}')), 'reason_required',
  'a reason is needed');

-- Something of it is used: the balance, then a visit.
select pg_temp.new_job('LS-975040', (select c3 from cc), '100');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-975040', 'final', 'prepaid_balance', '100')), 'ok', '100 is spent from it');
select is(pg_temp.ms(:a_owner, 'cancel_sale', pg_temp.undo(pg_temp.sold('Visits and 1000'))), 'membership_used',
  'a package that is partly spent cannot be cancelled');
select is((pg_temp.read_as(:a_owner, format('select public.customer_memberships_read(%L)', (select c3 from cc)))
           -> 'memberships' -> 0 ->> 'is_unused')::boolean, false, 'and the page knows it');
select pg_temp.login_as(:a_owner);
select public.cancel_job(pg_temp.job('LS-975040'), 'customer_cancelled', 'Customer cancelled');
select pg_temp.new_job('LS-975041', (select c3 from cc), '100');
select pg_temp.done(pg_temp.job('LS-975041'));
select is(pg_temp.ms(:a_reception, 'use_visit', jsonb_build_object('job_id', pg_temp.job('LS-975041'), 'request_key', pg_temp.k())), 'ok',
  'the 100 came back; now a visit is used');
select is(pg_temp.ms(:a_owner, 'cancel_sale', pg_temp.undo(pg_temp.sold('Visits and 1000'))), 'membership_used', 'which also stands in the way');
select is(pg_temp.ms(:a_reception, 'return_visit', jsonb_build_object('job_id', pg_temp.job('LS-975041'), 'reason', 'Wrong job',
  'request_key', pg_temp.k())), 'ok', 'the visit is given back, so nothing is used');

-- A payment mode of the sale is switched off: said plainly, and nothing is written.
select is((pg_temp.read_as(:a_owner, format('select public.customer_list_extras(array[%L]::uuid[])', (select c3 from cc))) -> 'rows' -> 0 ->> 'is_member')::boolean,
  true, 'until then the customer is a member');
create temp table sold0 as select (x ->> 'sold')::int as n from jsonb_array_elements(pg_temp.read_as(:a_owner, 'select public.membership_packages_list()') -> 'packages') x
  where x ->> 'name' = 'Visits and 1000';
update public.payment_modes set is_active = false where tenant_id = :tenant_a and base_key = 'upi';
select is(pg_temp.ms(:a_owner, 'cancel_sale', pg_temp.undo(pg_temp.sold('Visits and 1000'))), 'membership_mode_off',
  'a way it was paid is switched off: the Owner is told so');
update public.payment_modes set is_active = true where tenant_id = :tenant_a and base_key = 'upi';
select is((pg_temp.read_as(:a_owner, format('select public.customer_memberships_read(%L)', (select c3 from cc))) -> 'memberships' -> 0 -> 'paid')::jsonb,
  (select jsonb_agg(jsonb_build_object('mode', m.name, 'amount', p.amount) order by p.created_at, p.id) from public.payments p
   join public.payment_modes m on m.id = p.payment_mode_id where p.customer_membership_id = pg_temp.sold('Visits and 1000')),
  'the Owner sees how it was paid');
select is(pg_temp.read_as(:a_reception, format('select public.customer_memberships_read(%L)', (select c3 from cc))) -> 'memberships' -> 0 -> 'paid', null,
  'and nobody else does');

create temp table uk as select gen_random_uuid()::text as k;
select is(pg_temp.ms_do(:a_owner, 'cancel_sale', pg_temp.undo(pg_temp.sold('Visits and 1000'), jsonb_build_object('request_key', (select k from uk))))
  ->> 'given_back', '900.00', 'the Owner cancels the sale: 900 goes back');
select is((select array_agg(row(c.kind, m.base_key, c.amount, c.is_desk_collection, c.reason, c.business_date = (select d from desk0))::text order by c.amount)
           from public.payments c join public.payments o on o.id = c.corrects_payment_id
           join public.payment_modes m on m.id = c.payment_mode_id
           where o.customer_membership_id = pg_temp.sold('Visits and 1000')),
  array[row('correction_minus', 'upi', 300.00, true, 'Sold to the wrong person', true)::text,
        row('correction_minus', 'cash', 600.00, true, 'Sold to the wrong person', true)::text],
  'each line that was paid has its own correction in the same mode; the sale lines stay as they were');
select is((select count(*)::int from public.payments where customer_membership_id = pg_temp.sold('Visits and 1000') and kind = 'membership_sale'), 2,
  'both sale lines are still there');
select is(pg_temp.desk(), (select c from desk0), 'the desk is expected to hold 600 less, as before the sale');
select is(pg_temp.prepaid((select c3 from cc)), 0.00::numeric, 'nothing is left to spend');
select is((select row(signed_amount, reason)::text from public.wallet_entries
           where customer_membership_id = pg_temp.sold('Visits and 1000') and entry_kind = 'prepaid_cancel'),
  row(-1000.00::numeric(14,2), 'Sold to the wrong person')::text, 'the balance goes out with an entry of its own, with the reason');
select is((select row(sum(received_amount), sum(correction_amount))::text from app.fig_payments
           where customer_id = (select c3 from cc) and counts_as = 'membership_sale'),
  row(0.00, -900.00)::text, 'in the reports the sale and its correction come to nothing');
select is((select count(*)::int from jsonb_array_elements(app.money_day_checklist(:tenant_a, :a_branch_parent, (select d from desk0)) -> 'corrections') x
           where x ->> 'type' = 'payment' and x ->> 'job_number' is null and x ->> 'package' = 'Visits and 1000' and (x ->> 'amount')::numeric in (600, 300)), 2,
  'the day-end page lists both corrections, though they have no order');
select is((pg_temp.read_as(:a_owner, format('select public.report_month_statement(%L, %L, %L, null)',
            date_trunc('month', (select d from desk0))::date, (select d from desk0), :a_branch_parent)) -> 'received' ->> 'sold')::numeric,
  (select coalesce(sum(received_amount), 0) from app.fig_payments p where p.tenant_id = :tenant_a and p.branch_id = :a_branch_parent
     and p.counts_as = 'membership_sale' and p.business_date between date_trunc('month', (select d from desk0))::date and (select d from desk0)),
  'the month-end statement counts it off what was sold');

select is(pg_temp.ms_do(:a_owner, 'cancel_sale', pg_temp.undo(pg_temp.sold('Visits and 1000'), jsonb_build_object('request_key', (select k from uk))))
  ->> 'repeated', 'true', 'the same request again is answered as a repeat');
select is(pg_temp.ms(:a_owner, 'cancel_sale', pg_temp.undo(pg_temp.sold('Visits and 1000'))), 'membership_cancelled', 'a new one is refused');
select is(pg_temp.ms(:a_owner, 'extend', jsonb_build_object('membership_id', pg_temp.sold('Visits and 1000'), 'new_ends_on', current_date + 900,
  'reason', 'x', 'request_key', pg_temp.k())), 'membership_expired', 'a cancelled package is not extended');
select is(pg_temp.ms(:a_reception, 'use_visit', jsonb_build_object('job_id', pg_temp.job('LS-975041'), 'membership_id', pg_temp.sold('Visits and 1000'),
  'request_key', pg_temp.k())), 'membership_expired', 'gives no visit');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-975041', 'final', 'prepaid_balance', '10')), 'prepaid_not_enough',
  'and pays nothing');
select is((select row(x ->> 'is_live', x ->> 'cancel_reason', x ->> 'visits_left', x ->> 'prepaid_left', x ->> 'cancelled_at' is not null)::text
           from (select pg_temp.read_as(:a_owner, format('select public.customer_memberships_read(%L)', (select c3 from cc))) -> 'memberships' -> 0 as x) s),
  row('false', 'Sold to the wrong person', '0', '0.00', true)::text, 'the customer''s page says that it is cancelled, and why');
select is((pg_temp.read_as(:a_reception, format('select public.customer_memberships_read(%L)', (select c3 from cc))) ->> 'may_cancel')::boolean,
  false, 'reception is not offered the step');

select is((pg_temp.read_as(:a_owner, format('select public.customer_list_extras(array[%L]::uuid[])', (select c3 from cc))) -> 'rows' -> 0 ->> 'is_member')::boolean,
  false, 'in the customer list the member mark is gone');
select is((select (x ->> 'sold')::int from jsonb_array_elements(pg_temp.read_as(:a_owner, 'select public.membership_packages_list()') -> 'packages') x
           where x ->> 'name' = 'Visits and 1000'), (select n - 1 from sold0), 'and one less is counted as sold');

-- The same doors stay shut for everything else.
select is(pg_temp.raw(format($$insert into public.payments (tenant_id, branch_id, kind, payment_mode_id, is_cash_like, amount,
  collected_by_staff_id, is_desk_collection, corrects_payment_id, reason, business_date, request_key, created_by, customer_membership_id)
  select tenant_id, branch_id, 'correction_minus', payment_mode_id, is_cash_like, amount, collected_by_staff_id, is_desk_collection, id, 'x',
         business_date, gen_random_uuid(), created_by, %L
  from public.payments where tenant_id = 'd1000000-0000-4000-8000-000000000000' and kind = 'final' and not is_desk_collection is null limit 1$$,
  pg_temp.sold('Visits and 1000'))), 'membership_sale_fixed', 'a package is never named to correct the payment of an order');
select is(pg_temp.raw(format($$insert into public.payments (tenant_id, branch_id, kind, payment_mode_id, is_cash_like, amount,
  collected_by_staff_id, is_desk_collection, corrects_payment_id, reason, business_date, request_key, created_by, customer_membership_id)
  select tenant_id, branch_id, 'correction_minus', payment_mode_id, is_cash_like, amount, collected_by_staff_id, true, id, 'x',
         business_date, gen_random_uuid(), created_by, customer_membership_id
  from public.payments where kind = 'membership_sale' and amount = 600 and customer_membership_id = %L$$, pg_temp.sold('Visits and 1000'))),
  'membership_sale_fixed', 'nobody writes a second correction beside it');
select is(pg_temp.raw(format($$update public.customer_memberships set cancelled_at = null where id = %L$$, pg_temp.sold('Visits and 1000'))), '42501',
  'a cancelled sale is never taken back');
select is(pg_temp.raw(format($$update public.customer_memberships set cancelled_at = now() where customer_id = %L$$, (select c2 from mc))), '42501',
  'and no package is marked cancelled by hand');

-- A free package, and a package that has ended.
select is(pg_temp.ms(:a_reception, 'sell', pg_temp.sale((select c3 from cc), 'Both 200', '[]'::jsonb)), 'ok', 'a free package is given');
select is(pg_temp.ms_do(:a_owner, 'cancel_sale', pg_temp.undo(pg_temp.sold('Both 200'))) ->> 'given_back', '0', 'cancelling it gives back no money');
select is(pg_temp.prepaid((select c3 from cc)), 0.00::numeric, 'and takes its balance away');
select is(pg_temp.ms(:a_reception, 'sell', pg_temp.sale((select c3 from cc), 'Three visits', jsonb_build_array(pg_temp.line('card', '500')))),
  'ok', 'a visit bundle without a balance');
-- Test setup: the packages' dates moved into the past, as above.
set constraints all immediate;
alter table public.customer_memberships disable trigger customer_memberships_frozen;
alter table public.customer_memberships disable trigger customer_memberships_writer;
update public.customer_memberships set starts_on = current_date - 40, ends_on = current_date - 2 where customer_id = (select c3 from cc);
alter table public.customer_memberships enable trigger customer_memberships_frozen;
alter table public.customer_memberships enable trigger customer_memberships_writer;
select is(pg_temp.ms(:a_owner, 'cancel_sale', pg_temp.undo(pg_temp.sold('Three visits'))), 'membership_expired',
  'a package that has ended is not cancelled');
create temp table entries0 as select count(*)::int as n from public.membership_entries where membership_id = pg_temp.sold('Visits and 1000');
select app.run_membership_expiry();
select is((select count(*)::int from public.membership_entries where membership_id = pg_temp.sold('Visits and 1000')), (select n from entries0),
  'the nightly expiry leaves a cancelled package alone');
set constraints all deferred;
select is(pg_temp.ms(:a_owner, 'save_package', pg_temp.pkgargs('Half a cancel', '{"kind": "both", "prepaid_amount": "100", "price": "100"}')), 'ok', 'one more package');
select is(pg_temp.ms(:a_reception, 'sell', pg_temp.sale((select c3 from cc), 'Half a cancel', jsonb_build_array(pg_temp.line('cash', '100')))), 'ok', 'and one more sale');
select is(pg_temp.raw(format($$select set_config('app.membership_writer', 'on', true);
  insert into public.membership_entries (tenant_id, branch_id, membership_id, entry_kind, visits, reason, request_key, created_by)
  select tenant_id, branch_id, id, 'cancelled', visits, 'x', gen_random_uuid(), created_by from public.customer_memberships where id = %L;
  set constraints all immediate$$, pg_temp.sold('Half a cancel'))), 'membership_lines_total', 'half a cancel is never saved');
select is((select string_agg(entry_kind, ',') from public.membership_entries where membership_id = pg_temp.sold('Three visits')), 'expired',
  'and ends the one that ran out');
-- ======================================================================== the paths nothing else runs (finding 36)
\set nobody '''00000000-0000-4000-8000-0000000000ff'''
select is(pg_temp.ms(:a_owner, 'give_away', '{}'), 'value_invalid', 'an unknown membership action is refused');
select is(pg_temp.ms(:a_owner, 'save_package', pg_temp.pkgargs('Bad', '{"id": "x"}')), 'value_invalid', 'an id that is no id is a refusal, not a fault of the server');

-- A package saved again; what was sold keeps its terms.
select is(pg_temp.ms(:a_owner, 'save_package', pg_temp.pkgargs(' ', '{}')), 'name_required', 'a package has a name');
select is(pg_temp.ms(:a_owner, 'save_package', pg_temp.pkgargs('Bad', '{"kind": "gift"}')), 'value_invalid', 'and a kind that exists');
select is(pg_temp.ms(:a_owner, 'save_package', pg_temp.pkgargs('Bad', jsonb_build_object('id', :nobody))), 'not_found', 'a package that is not there is not changed');
create temp table sold as select id, visits, price_amount from public.customer_memberships where package_id = pg_temp.pkg('Three visits') limit 1;
create temp table p3 as select pg_temp.pkg('Three visits') as id;
select is(pg_temp.ms(:a_owner, 'save_package', pg_temp.pkgargs('Nine visits', jsonb_build_object('id', (select id from p3), 'visits', '9', 'price', '1200'))), 'ok',
  'the Owner changes a package');
select is((select row(name, visits::int, price_amount) from public.membership_packages where id = (select id from p3)), row('Nine visits'::text, 9, 1200.00::numeric(14,2)),
  'it is kept');
select is((select row(m.visits, m.price_amount) from public.customer_memberships m join sold s on s.id = m.id), (select row(visits, price_amount) from sold),
  'and the one sold before keeps its visits and price');

-- Selling. (The rules above were checked line by line; a sale is checked as a whole, as in real use.)
set constraints all deferred;
create temp table wal as select pg_temp.line('cash', '900') as l;
create function pg_temp.sell(p_change jsonb, p_user uuid default 'd1c00000-0000-4000-8000-000000000003') returns text
language sql as $$
  select pg_temp.ms(p_user, 'sell', pg_temp.sale((select c1 from mc), 'Wallet 1000', jsonb_build_array((select l from wal))) || p_change)
$$;
create temp table sales0 as select count(*) as n, (select count(*) from public.payments) as p from public.customer_memberships;
select is(pg_temp.sell(jsonb_build_object('customer_id', :nobody)), 'not_found', 'a customer who is not there');
select is(pg_temp.sell(jsonb_build_object('package_id', :nobody)), 'not_found', 'a package that is not there');
select is(pg_temp.sell('{"branch_id": null}'), 'branch_invalid', 'a branch is chosen');
select is(pg_temp.sell('{"lines": "cash"}'), 'value_invalid', 'payment lines are a list');
select is(pg_temp.sell(jsonb_build_object('lines', jsonb_build_array(jsonb_build_object('payment_mode_id', :nobody, 'amount', '900')))), 'mode_invalid',
  'a way to pay that is not there');
update public.payment_modes set is_active = false where tenant_id = :tenant_a and base_key = 'card';
select is(pg_temp.sell(jsonb_build_object('lines', jsonb_build_array(pg_temp.line('card', '900')))), 'mode_inactive', 'or is switched off');
update public.customers set status = 'merged', merged_into_customer_id = (select c1 from mc) where id = (select id from mc3);
select is(pg_temp.sell(jsonb_build_object('customer_id', (select id from mc3))), 'customer_not_active', 'nothing is sold to a merged record');
select is((select row(count(*), (select count(*) from public.payments)) from public.customer_memberships), (select row(n, p) from sales0),
  'and none of these left a sale or a payment behind');
create temp table salekey as select pg_temp.k() as k;
select is(pg_temp.sell(jsonb_build_object('request_key', (select k from salekey))), 'ok', 'a good sale');
select is(pg_temp.sell(jsonb_build_object('request_key', (select k from salekey))), 'ok', 'the same sale sent twice answers');
select is((select count(*) from public.customer_memberships), (select n + 1 from sales0), 'and is one sale');
select is(pg_temp.sell(jsonb_build_object('request_key', (select k from salekey)), :a_owner), 'request_key_used', 'someone else''s key is refused');

-- A visit used, and an extension, sent twice.
select is(pg_temp.ms(:a_owner, 'extend', jsonb_build_object('membership_id', :nobody, 'new_ends_on', current_date + 900, 'reason', 'R', 'request_key', pg_temp.k())),
  'not_found', 'a membership that is not there is not extended');
create temp table ext as select id, ends_on, pg_temp.k() as k from public.customer_memberships where request_key = (select k::uuid from salekey);
select is((select count(distinct pg_temp.ms_do(:a_owner, 'extend', jsonb_build_object('membership_id', e.id, 'new_ends_on', e.ends_on + 10,
    'reason', 'Goodwill', 'request_key', e.k)) ->> 'id') from ext e, generate_series(1, 2)), 1::bigint, 'an extension sent twice is one extension');
select is((select ends_on from public.customer_memberships where id = (select id from ext)), (select ends_on + 10 from ext), 'of ten days');
select is(pg_temp.ms(:a_verifier, 'use_visit', jsonb_build_object('job_id', pg_temp.job('LS-975012'), 'request_key', pg_temp.k())), 'not_allowed',
  'who records no money uses no visit');
select is(pg_temp.ms(:a_reception, 'use_visit', jsonb_build_object('job_id', pg_temp.job('LS-975012'), 'membership_id', :nobody, 'request_key', pg_temp.k())),
  'not_found', 'a membership that is not there is not used');
select is(pg_temp.ms(:a_reception, 'share_wallet', jsonb_build_object('customer_id', :nobody, 'request_key', pg_temp.k())), 'not_found',
  'no link for a customer who is not there');

-- A sale without its payment never stands, whoever writes it.
select set_config('app.membership_writer', 'on', true);
select throws_ok(format($$with s as (insert into public.customer_memberships (tenant_id, branch_id, customer_id, package_id, visit_workspace_ids, visits,
    prepaid_amount, price_amount, starts_on, ends_on, request_key, created_by)
  select tenant_id, branch_id, customer_id, package_id, visit_workspace_ids, visits, prepaid_amount, 900, current_date, current_date + 9, gen_random_uuid(), created_by
  from public.customer_memberships where id = %L returning id) select id from s; set constraints all immediate$$, (select id from ext)), '23514',
  'The payment lines must add up to the package price.', 'a sale without its payment is refused');
set constraints all deferred;

-- The guards inside the database, for any code that would write past the screens.
select set_config('app.membership_writer', 'on', true);
create function pg_temp.entry(p_membership uuid, p_kind text, p_visits integer, p_job uuid default null, p_ends date default null) returns text
language plpgsql as $$
declare v_text text;
begin
  insert into public.membership_entries (tenant_id, branch_id, membership_id, entry_kind, visits, job_id, new_ends_on, reason, request_key, created_by)
  values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', p_membership, p_kind, p_visits, p_job, p_ends, 'Guard test',
          gen_random_uuid(), 'd1c00000-0000-4000-8000-000000000001');
  return 'saved';
exception when others then
  get stacked diagnostics v_text = message_text;
  return v_text;
end;
$$;
select pg_temp.new_job('LS-975090', (select c1 from mc), '100');
select pg_temp.done(pg_temp.job('LS-975090'));
select pg_temp.new_job('LS-975091', (select c2 from mc), '100');
select pg_temp.done(pg_temp.job('LS-975091'));
select is(pg_temp.entry((select id from m3), 'visit_used', 2, pg_temp.job('LS-975090')), 'One visit at a time.', 'never two visits in one line');
select is(pg_temp.entry((select id from ext), 'visit_used', 1, pg_temp.job('LS-975090')), 'This package has no visits.', 'no visit from a prepaid package');
select is(pg_temp.entry((select id from mold), 'visit_used', 1, pg_temp.job('LS-975091')), 'This package has ended.', 'none from a package that ended');
select is(pg_temp.entry((select id from mold), 'visit_used', 1, pg_temp.job('LS-975090')), 'This package does not cover this job.', 'none for another customer''s order');
select is(pg_temp.entry((select id from m3), 'visit_returned', 1, pg_temp.job('LS-975090')), 'No visit of this package is used on this job.',
  'nothing comes back that was not used');
select is(pg_temp.entry((select id from ext), 'extended', null, null, (select ends_on from ext)), 'The new end date must be later than the current one.', 'an extension is later');
select is(pg_temp.entry((select id from mold), 'extended', null, null, current_date + 5), 'This package has ended.', 'an ended package is not extended');
select is(pg_temp.entry((select id from ext), 'expired', 0), 'This package has not ended yet.', 'nothing expires before its day');
select set_config('app.membership_writer', '', true);

create function pg_temp.wallet_line(p_membership uuid, p_customer uuid, p_kind text, p_amount numeric, p_payment uuid default null) returns text
language plpgsql as $$
declare v_text text;
begin
  insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, bucket, entry_kind, amount, payment_id, customer_membership_id, reason,
                                     business_date, request_key, created_by)
  select w.tenant_id, 'd1b00000-0000-4000-8000-000000000001', w.id, w.customer_id, 'prepaid', p_kind, p_amount, p_payment, p_membership, 'Guard test',
         current_date, gen_random_uuid(), 'd1c00000-0000-4000-8000-000000000001'
  from public.wallets w where w.customer_id = p_customer;
  return 'saved';
exception when others then
  get stacked diagnostics v_text = message_text;
  return v_text;
end;
$$;
create temp table left0 as select pg_temp.prepaid((select c1 from mc)) as c1, pg_temp.prepaid((select c2 from mc)) as c2;
select set_config('app.membership_writer', 'on', true);
create temp table gift as
  with g as (insert into public.customer_memberships (tenant_id, branch_id, customer_id, package_id, visit_workspace_ids, visits, prepaid_amount, price_amount,
                                                      starts_on, ends_on, request_key, created_by)
             select tenant_id, branch_id, customer_id, package_id, visit_workspace_ids, visits, 1000, 0, current_date, current_date + 9, gen_random_uuid(), created_by
             from public.customer_memberships where id = (select id from ext) returning id)
  select id from g;
select set_config('app.membership_writer', '', true);
select is(pg_temp.wallet_line((select id from gift), (select c2 from mc), 'prepaid_credit', 1000), 'A prepaid entry must be for a prepaid package of the wallet''s own customer.',
  'prepaid money stays with the customer who has the package');
select is(pg_temp.wallet_line((select id from gift), (select c1 from mc), 'prepaid_credit', 5000), 'A package is credited with its prepaid amount.', 'never more than was sold');
select matches(pg_temp.wallet_line((select id from ext), (select c1 from mc), 'prepaid_credit', 1000), 'wallet_entries_prepaid_credit_uq', 'and once only');
select is(pg_temp.wallet_line((select id from ext), (select c1 from mc), 'prepaid_expire', 5), 'This package has not ended yet.', 'nothing expires before its day');
select is(pg_temp.wallet_line((select id from ext), (select c1 from mc), 'prepaid_spend', 5,
    (select id from public.payments where customer_membership_id = (select id from ext))), 'A prepaid entry must match a prepaid payment line.', 'money is spent by a payment');
select is((select row(c1, c2) from left0), row(pg_temp.prepaid((select c1 from mc)), pg_temp.prepaid((select c2 from mc))), 'no balance moved');
select throws_ok(format('update public.wallets set customer_id = %L where customer_id = %L', (select c2 from mc), (select id from mc3)), null, null,
  'a wallet stays with its customer') where exists (select 1 from public.wallets where customer_id = (select id from mc3));

select * from finish();
rollback;
