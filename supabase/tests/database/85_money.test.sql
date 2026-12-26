-- Money module (Phase 1 section 9, step 8): invoice rows, delivery fee, payments, corrections, cash
-- in hand, handover with the shared code, external driver handover, desk statement, cash overview,
-- day-end close, reminders, the external driver cash limit, and who may do what (gate G7 for the
-- money permission keys). Every acceptance line of section 9.8 has a test here, marked [9.8].
-- The two-tenant checks for the money tables run in 10_separation; append-only in 00_catalogue.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set ext_driver '''d1f10000-0000-4000-8000-000000000001'''

-- One money action through the server door, as the server calls it (session and address only, no
-- sign-in claims): 'ok', or the rule key the database gave (HINT), else the error code.
create function pg_temp.mtry(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    perform public.money_action(v_session, '198.51.100.88'::inet, p_action, p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  return 'ok';
end;
$$;

-- The same, returning the door's data (errors are raised).
create function pg_temp.mdo(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v jsonb; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  v := public.money_action(v_session, '198.51.100.88'::inet, p_action, p_args);
  perform set_config('role', 'none', true);
  return v -> 'data';
end;
$$;

-- A read function as a signed-in user.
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

-- A statement as a role: 'ok' or the error code.
create function pg_temp.as_role(p_user uuid, p_role text, p_sql text) returns text
language plpgsql as $$
declare v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', p_role, true);
  begin
    execute p_sql;
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return v_state;
  end;
  perform set_config('role', 'none', true);
  return 'ok';
end;
$$;

create function pg_temp.job(p_number text) returns uuid
language sql as $$ select id from public.jobs where job_number = p_number $$;
create function pg_temp.mode(p_tenant uuid, p_key text) returns uuid
language sql as $$ select id from public.payment_modes where tenant_id = p_tenant and base_key = p_key $$;
create function pg_temp.k() returns text language sql as $$ select gen_random_uuid()::text $$;
create function pg_temp.total(p_number text) returns numeric
language sql as $$
  select t.grand_total_amount from public.jobs j, app.money_bill_totals(j.tenant_id, coalesce(j.trip_id, j.id)) t
  where j.job_number = p_number
$$;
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

-- ======================================================================== the fixtures' bill
-- LS-000001 and PD-000001 are one trip: invoice 1,000 + delivery fee 50, advances 200 cash + 100 UPI.
select is(pg_temp.due('LS-000001'), 750.00::numeric, 'the trip''s balance due is invoice rows + delivery fee - payments');
select is(pg_temp.due('PD-000001'), 750.00::numeric, 'both jobs of a trip share one bill');
select is(pg_temp.in_hand(:a_field2), 50.00::numeric, 'field staff 2 holds the 200 cash advance less the 150 handed over');

-- ======================================================================== the door (Playbook 10.2)
select is(pg_temp.as_role(:a_manager, 'authenticated',
  format($$select public.money_action(%L, '1.2.3.4', 'record_payment', '{}')$$, gen_random_uuid())), '42501',
  'signed-in users cannot call the money door');
select is_empty($$
  select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'app' and p.proname like 'money\_%' and has_function_privilege('authenticated', p.oid, 'execute')
    and p.proname not in ('money_branch_ids', 'money_level2_branch_ids', 'money_close_branch_ids', 'money_dispatch_branch_ids')
$$, 'no money action or calculation can be called directly by a signed-in user (only the read-rule lists)');
select is(pg_temp.as_role(:a_owner, 'authenticated',
  format($$insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
           collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
           values (%L, %L, %L, %L, 'advance', %L, true, 10, %L, true, current_date, gen_random_uuid(), %L)$$,
         :tenant_a, :a_branch_parent, pg_temp.job('LS-000001'), pg_temp.job('LS-000001'), pg_temp.mode(:tenant_a, 'cash'),
         :a_owner, :a_owner)), '42501', 'the Owner cannot write a payment directly');
select is(pg_temp.as_role(:a_owner, 'service_role',
  format($$insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
           collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
           values (%L, %L, %L, %L, 'advance', %L, true, 10, %L, true, current_date, gen_random_uuid(), %L)$$,
         :tenant_a, :a_branch_parent, pg_temp.job('LS-000001'), pg_temp.job('LS-000001'), pg_temp.mode(:tenant_a, 'cash'),
         :a_owner, :a_owner)), '42501', 'nor can the server key: money is written only by the reviewed functions');
select ok(exists (select 1 from public.activity_log a join public.payments p on p.id = a.record_id
                  where a.action = 'money.payment.created' and p.request_key = 'a0000000-0000-4000-8000-0000000000a3'
                    and a.ip_address = '198.18.0.10'),
          'the activity log keeps the visitor address the server verified');

-- ======================================================================== [9.8] never edited or deleted
select is(pg_temp.as_role(:a_owner, 'authenticated', 'update public.payments set amount = 1'), '42501',
  '[9.8] the Owner cannot edit a payment');
select is(pg_temp.as_role(:a_owner, 'authenticated', 'delete from public.payments'), '42501',
  '[9.8] the Owner cannot delete a payment');
select is(pg_temp.as_role(:super_admin, 'authenticated', 'update public.cash_handovers set amount = 1'), '42501',
  '[9.8] the super admin cannot edit a handover');
select is(pg_temp.as_role(:super_admin, 'authenticated', 'delete from public.cash_handovers'), '42501',
  '[9.8] the super admin cannot delete a handover');
select is(pg_temp.as_role(:a_owner, 'service_role', 'update public.payments set amount = 1'), '42501',
  '[9.8] the server key cannot edit a payment');
select is(pg_temp.as_role(:a_owner, 'service_role', 'delete from public.cash_handovers'), '42501',
  '[9.8] the server key cannot delete a handover');
select throws_ok($$update public.invoice_rows set amount = 1 where invoice_number = 'INV-A1'$$, '42501', null,
  'an invoice amount is never overwritten, even by the database owner');
select throws_ok($$update public.cash_handover_attempts set counted_amount = 1$$, '42501', null,
  'a handover attempt''s amount never changes');

-- ======================================================================== invoice rows and the bill [9.8]
select is(pg_temp.mtry(:a_reception, 'add_invoice_row', jsonb_build_object('job_id', pg_temp.job('PD-000001'),
  'invoice_number', 'INV-A2', 'amount', '250', 'request_key', pg_temp.k())), 'ok',
  'one person types the rows of every workspace of the trip');
select is(pg_temp.total('LS-000001'), 1300.00::numeric,
  'grand total 1,000 + 250 + 50');
select is(pg_temp.mtry(:a_reception, 'add_invoice_row', jsonb_build_object('job_id', pg_temp.job('PD-000001'),
  'invoice_number', 'INV-A3', 'amount', '-5', 'request_key', pg_temp.k())), 'amount_invalid', 'no negative amounts');
select is(pg_temp.mtry(:a_reception, 'add_invoice_row', jsonb_build_object('job_id', pg_temp.job('PD-000001'),
  'invoice_number', 'INV-A3', 'amount', '1.234', 'request_key', pg_temp.k())), 'amount_invalid', 'two decimals at most');
select is(pg_temp.mtry(:a_reception, 'add_invoice_row', jsonb_build_object('job_id', pg_temp.job('PD-000001'),
  'invoice_number', '', 'amount', '10', 'request_key', pg_temp.k())), 'invoice_number_required', 'the number is required');
select is(pg_temp.mtry(:a_reception, 'add_invoice_row', jsonb_build_object('job_id', pg_temp.job('PD-000001'),
  'invoice_number', 'X', 'amount', '10', 'request_key', 'not-a-key')), 'request_key_invalid', 'a one-time key is required');
select is(pg_temp.mtry(:a_verifier, 'add_invoice_row', jsonb_build_object('job_id', pg_temp.job('PD-000001'),
  'invoice_number', 'X', 'amount', '10', 'request_key', pg_temp.k())), 'not_allowed', 'a verifier cannot record money');
select is(pg_temp.mtry(:a_field1, 'add_invoice_row', jsonb_build_object('job_id', pg_temp.job('PD-000001'),
  'invoice_number', 'X', 'amount', '10', 'request_key', pg_temp.k())), 'not_found',
  'field staff cannot record money on a job that is not theirs');

-- Invoice number fixed, amount corrected.
select is(pg_temp.mtry(:a_reception, 'set_invoice_number', jsonb_build_object(
  'row_id', (select id from public.invoice_rows where invoice_number = 'INV-A2'), 'invoice_number', 'INV-A2B')), 'ok',
  'the invoice number can be fixed before Completed');
select is(pg_temp.mtry(:a_reception, 'correct_invoice_row', jsonb_build_object(
  'row_id', (select id from public.invoice_rows where invoice_number = 'INV-A2B'), 'direction', 'minus', 'amount', '50',
  'reason', 'Typed wrong', 'request_key', pg_temp.k())), 'not_allowed', 'a receptionist cannot make money corrections');
select is(pg_temp.mtry(:a_cashier, 'correct_invoice_row', jsonb_build_object(
  'row_id', (select id from public.invoice_rows where invoice_number = 'INV-A2B'), 'direction', 'minus', 'amount', '50',
  'request_key', pg_temp.k())), 'reason_required', 'a correction needs a reason');
select is(pg_temp.mtry(:a_cashier, 'correct_invoice_row', jsonb_build_object(
  'row_id', (select id from public.invoice_rows where invoice_number = 'INV-A2B'), 'direction', 'minus', 'amount', '300',
  'reason', 'Typed wrong', 'request_key', pg_temp.k())), 'correction_too_large', 'an invoice row cannot go below zero');
select is(pg_temp.mtry(:a_cashier, 'correct_invoice_row', jsonb_build_object(
  'row_id', (select id from public.invoice_rows where invoice_number = 'INV-A2B'), 'direction', 'minus', 'amount', '50',
  'reason', 'Typed wrong', 'request_key', pg_temp.k())), 'ok', 'the cashier corrects the amount down with a reason');
select is(pg_temp.due('LS-000001'), 950.00::numeric, 'the correction changes the bill; the original row stays');
select is((select amount from public.invoice_rows where invoice_number = 'INV-A2B'), 250.00::numeric,
  'the original amount is never overwritten');

-- ======================================================================== payments
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000001', 'final', 'cash', '960')), 'more_than_due',
  'a final payment cannot be more than the balance due');
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000001', 'final', 'pay_later', '10')), 'pay_later_off',
  'Pay Later is refused while the company has it switched off (Phase 2 step 5)');
update public.payment_modes set is_active = false where tenant_id = :tenant_a and base_key = 'card';
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000001', 'final', 'card', '10')), 'mode_inactive',
  'a switched-off mode cannot take a payment');
update public.payment_modes set is_active = true where tenant_id = :tenant_a and base_key = 'card';
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000001', 'final', 'cash', '10',
  jsonb_build_object('collected_by_staff_id', :a_field1))), 'collector_invalid',
  'money is collected by someone on the job, or the person recording it at the desk');
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000001', 'refund', 'cash', '10')), 'reason_required',
  'a refund needs a reason');
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000001', 'refund', 'cash', '10', '{"reason": "x"}')),
  'more_than_paid', 'nothing was paid above the bill, so nothing can be refunded');

-- One-time key: a double tap saves once.
select is(pg_temp.mdo(:a_reception, 'record_payment', pg_temp.pay('LS-000001', 'final', 'upi', '400') || '{"request_key": "c0000000-0000-4000-8000-000000000001"}') ->> 'repeated',
  null, 'a split payment: 400 by UPI');
select is(pg_temp.mdo(:a_reception, 'record_payment', pg_temp.pay('LS-000001', 'final', 'upi', '400') || '{"request_key": "c0000000-0000-4000-8000-000000000001"}') ->> 'repeated',
  'true', 'the same tap again saves nothing');
select is((select count(*) from public.payments where request_key = 'c0000000-0000-4000-8000-000000000001'), 1::bigint,
  'one payment row for one key');
select is(pg_temp.mtry(:a_cashier, 'record_payment', pg_temp.pay('LS-000001', 'final', 'upi', '1') || '{"request_key": "c0000000-0000-4000-8000-000000000001"}'),
  'request_key_used', 'another person''s key is refused');

-- [9.8] A UPI payment never appears in cash in hand; a custom cash-like mode does.
insert into public.payment_modes (id, tenant_id, name, is_cash_like) values ('c1f00000-0000-4000-8000-000000000001', :tenant_a, 'Cheque', true);
select is(pg_temp.mtry(:a_field2, 'record_payment', pg_temp.pay('LS-000001', 'final', 'upi', '100')), 'ok',
  'the assigned field person records 100 by UPI');
select is(pg_temp.in_hand(:a_field2), 50.00::numeric, '[9.8] a UPI payment never appears in cash in hand');
select is(pg_temp.mtry(:a_field2, 'record_payment', jsonb_build_object('job_id', pg_temp.job('LS-000001'), 'kind', 'final',
  'amount', '200', 'request_key', pg_temp.k(), 'payment_mode_id', 'c1f00000-0000-4000-8000-000000000001')), 'ok',
  'and 200 by cheque');
select is(pg_temp.in_hand(:a_field2), 250.00::numeric, '[9.8] a custom mode marked cash-like does');
select is(pg_temp.due('LS-000001'), 250.00::numeric, 'split final payments add up');
select is((select is_desk_collection from public.payments where kind = 'final' and payment_mode_id = pg_temp.mode(:tenant_a, 'upi')
           and request_key = 'c0000000-0000-4000-8000-000000000001'), true,
  'a payment the desk records for itself is desk cash, not field cash');

-- Completion needs the money (Phase 1 section 7.6).
select is(app.job_money_blockers(pg_temp.job('LS-000001')), array['balance_due'], 'a balance due blocks Completed');
select is(app.job_money_blockers((select id from public.jobs where job_number = 'TD-000001')), array['balance_due'],
  'tenant B''s job too');

-- DL-012: with "Only the assigned field person" on, only that person takes the final payment.
update public.tenant_settings set is_completion_assigned_only = true where tenant_id = :tenant_a;
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000001', 'final', 'cash', '10')), 'assigned_only',
  'DL-012: the desk cannot take the final payment of a job someone is on');
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000001', 'advance', 'cash', '10')), 'assigned_only',
  'DL-098: nor an advance (more cases in 87)');
select is(pg_temp.mtry(:a_field2, 'record_payment', pg_temp.pay('LS-000001', 'final', 'cash', '240')), 'ok',
  'the assigned field person takes cash');
update public.tenant_settings set is_completion_assigned_only = false where tenant_id = :tenant_a;
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000001', 'advance', 'cash', '10')), 'ok',
  'with the switch off, the desk takes the last 10');
select is(pg_temp.due('LS-000001'), 0.00::numeric, '[9.8] the grand total is collected once');
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000001', 'final', 'cash', '1')), 'nothing_due',
  '[9.8] nothing more can be taken as final');
select is(app.job_money_blockers(pg_temp.job('LS-000001')), '{}'::text[], 'nothing blocks Completed any more');
select is(pg_temp.in_hand(:a_field2), 490.00::numeric, 'field staff 2 now holds 50 + 200 cheque + 240 cash');

-- Corrections of payments.
select is(pg_temp.mtry(:a_cashier, 'correct_payment', jsonb_build_object('payment_id',
  (select id from public.payments where request_key = 'c0000000-0000-4000-8000-000000000001'), 'direction', 'minus',
  'amount', '401', 'reason', 'Wrong', 'request_key', pg_temp.k())), 'correction_too_large',
  'a minus correction cannot take back more than the payment');
select is(pg_temp.mtry(:a_reception, 'correct_payment', jsonb_build_object('payment_id',
  (select id from public.payments where request_key = 'c0000000-0000-4000-8000-000000000001'), 'direction', 'minus',
  'amount', '100', 'reason', 'Wrong', 'request_key', pg_temp.k())), 'not_allowed', 'a receptionist cannot correct');
select is(pg_temp.mtry(:a_cashier, 'correct_payment', jsonb_build_object('payment_id',
  (select id from public.payments where request_key = 'c0000000-0000-4000-8000-000000000001'), 'direction', 'minus',
  'amount', '100', 'reason', 'UPI was 300, not 400', 'request_key', pg_temp.k())), 'ok', 'the cashier corrects 100 off the UPI line');
select is(pg_temp.due('LS-000001'), 100.00::numeric, 'the bill shows 100 due again');
select is((select count(*) from public.payments p where p.kind = 'correction_minus'
           and p.payment_mode_id = pg_temp.mode(:tenant_a, 'upi') and p.reason is not null), 1::bigint,
  'the correction is a new line with its reason, in the original mode');

-- ======================================================================== cash in hand and handover [9.8]
select is(pg_temp.mtry(:a_verifier, 'start_handover', jsonb_build_object('branch_id', :a_branch_parent,
  'from_staff_id', :a_field2, 'counted_amount', '100', 'request_key', pg_temp.k())), 'not_allowed',
  'a verifier cannot receive cash (Level 1 needed)');
select is(pg_temp.mtry(:a_field1, 'start_handover', jsonb_build_object('branch_id', :a_branch_parent,
  'from_staff_id', :a_field2, 'counted_amount', '100', 'request_key', pg_temp.k())), 'not_allowed',
  'field staff cannot receive cash');
select is(pg_temp.mtry(:a_reception, 'start_handover', jsonb_build_object('branch_id', :a_branch_parent,
  'from_staff_id', :a_field2, 'counted_amount', '500', 'request_key', pg_temp.k())), 'more_than_in_hand',
  'the desk cannot count more than the person holds');
select is(pg_temp.mtry(:a_reception, 'start_handover', jsonb_build_object('branch_id', :a_branch_parent,
  'from_staff_id', :a_field1, 'counted_amount', '10', 'request_key', pg_temp.k())), 'nothing_in_hand',
  'someone with no cash has nothing to hand over');

create temp table h1 as select pg_temp.mdo(:a_reception, 'start_handover', jsonb_build_object('branch_id', :a_branch_parent,
  'from_staff_id', :a_field2, 'counted_amount', '400', 'request_key', pg_temp.k())) as v;
grant select on h1 to authenticated, service_role;
select ok((select v ->> 'code' from h1) ~ '^[0-9]{6}$', 'the desk gets a 6-digit code');
select ok((select (v ->> 'expires_at')::timestamptz - now() between interval '119 seconds' and interval '121 seconds' from h1),
  'valid for 2 minutes');
select is((select status from public.cash_handover_attempts where request_key = 'a0000000-0000-4000-8000-0000000000a6'), 'cancelled',
  'a new start replaces the attempt still waiting for that person');
select is((select count(*) from app.cash_handover_codes c join h1 on c.attempt_id = (h1.v ->> 'attempt_id')::uuid
           where c.code_hash = (h1.v ->> 'code')), 0::bigint, 'the code itself is never stored, only a salted hash');
select is(pg_temp.as_role(:a_reception, 'authenticated', 'select * from app.cash_handover_codes'), '42501',
  'nobody can read the codes table');
select is((pg_temp.read_as(:a_field2, 'select public.money_my_cash()') -> 'waiting' ->> 'counted_amount')::numeric, 400.00::numeric,
  'the field person''s phone shows the amount the desk counted');
select is(pg_temp.mtry(:a_reception, 'confirm_handover', jsonb_build_object('attempt_id', (select v ->> 'attempt_id' from h1),
  'code', (select v ->> 'code' from h1))), 'not_found', 'the desk cannot type the code for the field person');

-- [9.8] Wrong code 5 times cancels the attempt.
select is(pg_temp.mdo(:a_field2, 'confirm_handover', jsonb_build_object('attempt_id', (select v ->> 'attempt_id' from h1),
  'code', lpad((((select v ->> 'code' from h1)::int + 1) % 1000000)::text, 6, '0'))) ->> 'outcome', 'wrong_code',
  'a wrong code is refused');
select is((select wrong_tries from public.cash_handover_attempts where id = (select (v ->> 'attempt_id')::uuid from h1)), 1,
  'and counted (kept even though the answer was "wrong")');
select pg_temp.mdo(:a_field2, 'confirm_handover', jsonb_build_object('attempt_id', (select v ->> 'attempt_id' from h1), 'code', 'abc'))
from generate_series(1, 3);
select is(pg_temp.mdo(:a_field2, 'confirm_handover', jsonb_build_object('attempt_id', (select v ->> 'attempt_id' from h1),
  'code', 'abcdef')) ->> 'outcome', 'too_many_tries', '[9.8] the fifth wrong code cancels the attempt');
select is(pg_temp.mdo(:a_field2, 'confirm_handover', jsonb_build_object('attempt_id', (select v ->> 'attempt_id' from h1),
  'code', (select v ->> 'code' from h1))) ->> 'outcome', 'too_many_tries', 'after that even the right code does nothing');
select is(pg_temp.in_hand(:a_field2), 490.00::numeric, 'and the cash stays in hand');

-- Expired code.
create temp table h2 as select pg_temp.mdo(:a_reception, 'start_handover', jsonb_build_object('branch_id', :a_branch_parent,
  'from_staff_id', :a_field2, 'counted_amount', '400', 'request_key', pg_temp.k())) as v;
alter table public.cash_handover_attempts disable trigger cash_handover_attempts_guard;
update public.cash_handover_attempts set expires_at = now() - interval '1 second' where id = (select (v ->> 'attempt_id')::uuid from h2);
alter table public.cash_handover_attempts enable trigger cash_handover_attempts_guard;
select is(pg_temp.mdo(:a_field2, 'confirm_handover', jsonb_build_object('attempt_id', (select v ->> 'attempt_id' from h2),
  'code', (select v ->> 'code' from h2))) ->> 'outcome', 'expired', 'a code older than 2 minutes no longer works');

-- [9.8] Correct code confirms and updates both screens; less than expected leaves the rest in hand.
create temp table h3 as select pg_temp.mdo(:a_reception, 'start_handover', jsonb_build_object('branch_id', :a_branch_parent,
  'from_staff_id', :a_field2, 'counted_amount', '400', 'request_key', pg_temp.k())) as v;
select is(pg_temp.mtry(:a_field1, 'confirm_handover', jsonb_build_object('attempt_id', (select v ->> 'attempt_id' from h3),
  'code', (select v ->> 'code' from h3))), 'not_found', 'another field person cannot confirm it');
create temp table c3 as select pg_temp.mdo(:a_field2, 'confirm_handover', jsonb_build_object('attempt_id', (select v ->> 'attempt_id' from h3),
  'code', (select v ->> 'code' from h3))) as v;
select is((select v ->> 'outcome' from c3), 'confirmed', '[9.8] the correct code confirms');
select is((select (v ->> 'amount')::numeric from c3), 400.00::numeric, 'with the amount counted');
select is((pg_temp.read_as(:a_reception, format('select public.money_attempt(%L)', (select v ->> 'attempt_id' from h3))) ->> 'status'),
  'confirmed', '[9.8] the desk screen sees it confirmed');
select is((pg_temp.read_as(:a_field2, format('select public.money_attempt(%L)', (select v ->> 'attempt_id' from h3))) ->> 'to_name'),
  (select full_name from public.staff_profiles where id = :a_reception), 'the phone shows who received it');
select is(pg_temp.in_hand(:a_field2), 90.00::numeric, '[9.8] a handover of less than expected leaves the balance in hand');
select is((select count(*) from public.notifications n where n.event_key = 'money.handover_confirmed'
           and n.record_id = (select (v ->> 'handover_id')::uuid from c3)), 2::bigint, 'both people get "Handover confirmed"');
select is(pg_temp.read_as(:a_owner, format('select public.money_attempt(%L)', (select v ->> 'attempt_id' from h3))), null,
  'only the two people involved read the attempt');

-- A refund or minus correction cannot take more cash out of a hand than it holds.
select is(pg_temp.mtry(:a_cashier, 'correct_payment', jsonb_build_object('payment_id',
  (select id from public.payments where kind = 'final' and payment_mode_id = pg_temp.mode(:tenant_a, 'cash')
     and collected_by_staff_id = :a_field2), 'direction', 'minus', 'amount', '200', 'reason', 'Wrong',
  'request_key', pg_temp.k())), 'more_than_in_hand', 'cash already handed over is reversed first, not corrected out of thin air');

-- Reverse entries (Level 2 with a reason).
select is(pg_temp.mtry(:a_reception, 'reverse_handover', jsonb_build_object('handover_id', (select v ->> 'handover_id' from c3),
  'amount', '50', 'reason', 'Counted wrong', 'request_key', pg_temp.k())), 'not_allowed', 'Level 1 cannot reverse');
select is(pg_temp.mtry(:a_cashier, 'reverse_handover', jsonb_build_object('handover_id', (select v ->> 'handover_id' from c3),
  'amount', '50', 'request_key', pg_temp.k())), 'reason_required', 'a reverse entry needs a reason');
select is(pg_temp.mtry(:a_cashier, 'reverse_handover', jsonb_build_object('handover_id', (select v ->> 'handover_id' from c3),
  'amount', '401', 'reason', 'Counted wrong', 'request_key', pg_temp.k())), 'correction_too_large',
  'not more than the handover');
select is(pg_temp.mtry(:a_cashier, 'reverse_handover', jsonb_build_object('handover_id', (select v ->> 'handover_id' from c3),
  'amount', '50', 'reason', 'Counted wrong', 'request_key', pg_temp.k())), 'ok', 'Level 2 reverses 50 with a reason');
select is(pg_temp.in_hand(:a_field2), 140.00::numeric, 'the 50 is back in the field person''s hand');
select is((select amount from public.cash_handovers where id = (select (v ->> 'handover_id')::uuid from c3)), 400.00::numeric,
  'the original handover is unchanged');

-- ======================================================================== external driver [9.8]
select is(pg_temp.mtry(:a_reception, 'add_invoice_row', jsonb_build_object('job_id', pg_temp.job('PD-000001'),
  'invoice_number', 'INV-A9', 'amount', '600', 'request_key', pg_temp.k())), 'ok', 'more invoice on the trip');
update public.jobs set external_driver_id = :ext_driver where job_number = 'LS-000001';
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000001', 'final', 'cash', '600',
  jsonb_build_object('collected_by_external_driver_id', :ext_driver))), 'ok', 'the external driver collects 600 cash');
select is(app.money_driver_cash(:tenant_a, :ext_driver), 600.00::numeric, 'the driver''s cash not yet handed over');
select is(pg_temp.mtry(:a_reception, 'record_driver_handover', jsonb_build_object('branch_id', :a_branch_parent,
  'external_driver_id', :ext_driver, 'amount', '700', 'request_key', pg_temp.k())), 'more_than_in_hand',
  'not more than the driver holds');
create temp table d1 as select pg_temp.mdo(:a_reception, 'record_driver_handover', jsonb_build_object('branch_id', :a_branch_parent,
  'external_driver_id', :ext_driver, 'amount', '500', 'request_key', pg_temp.k())) as v;
select is((select kind || ':' || coalesce(attempt_id::text, 'no code') from public.cash_handovers where id = (select (v ->> 'id')::uuid from d1)),
  'external_driver:no code', '[9.8] an external driver handover has no code');
select is((select x ->> 'is_driver_unverified' from jsonb_array_elements(pg_temp.read_as(:a_reception,
            format('select public.money_desk_statement(%L)', app.tenant_today(:tenant_a))) -> 'received') x
           where x ->> 'id' = (select v ->> 'id' from d1)), 'true', '[9.8] and shows "Driver not verified in app"');
select ok(exists (select 1 from public.activity_log where action = 'money.handover.created'
                  and record_id = (select (v ->> 'id')::uuid from d1)), 'and is logged');

-- Cash limit (Phase 1 section 9.5).
update public.tenant_settings set external_driver_cash_limit_amount = 105 where tenant_id = :tenant_a;
select is(pg_temp.mtry(:a_reception, 'add_invoice_row', jsonb_build_object('job_id', pg_temp.job('PD-000001'),
  'invoice_number', 'INV-A10', 'amount', '10', 'request_key', pg_temp.k())), 'ok', 'a little more on the bill');
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000001', 'final', 'cash', '10',
  jsonb_build_object('collected_by_external_driver_id', :ext_driver))), 'ok', 'the driver collects 10 more (100 -> 110 held, limit 105)');
select is((select count(*) from public.notifications where event_key = 'money.driver_cash_over_limit' and recipient_staff_id = :a_manager),
  1::bigint, 'the branch manager is alerted once when the driver crosses the limit');
select is(pg_temp.as_role(:a_manager, 'none', format($$update public.jobs set external_driver_id = %L where job_number = 'TD-000001'$$, :ext_driver)),
  '23503', 'a driver of another tenant can never be set');
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, requested_on, needs_text,
                         is_pending_lead, stage_id, first_entry_by, created_by)
select :tenant_a, :a_branch_parent, :ws_ls, 'LS-000777', 'd1d00000-0000-4000-8000-000000000001',
       'd1d10000-0000-4000-8000-000000000001', current_date, 'Limit test', false,
       (select id from public.workspace_stages where workspace_id = :ws_ls and tag = 'new'), :a_reception, :a_reception;
select throws_ok($$update public.jobs set external_driver_id = 'd1f10000-0000-4000-8000-000000000001' where job_number = 'LS-000777'$$,
  '23514', null, 'a job not paid up cannot go to an external driver above the cash limit');
select is(pg_temp.mtry(:a_reception, 'override_driver_limit', jsonb_build_object('job_id', pg_temp.job('LS-000777'),
  'external_driver_id', :ext_driver, 'reason', 'Only driver')), 'not_allowed', 'only the branch manager can override');
select is(pg_temp.mtry(:a_manager, 'override_driver_limit', jsonb_build_object('job_id', pg_temp.job('LS-000777'),
  'external_driver_id', :ext_driver)), 'reason_required', 'with a reason');
select is(pg_temp.mtry(:a_manager, 'override_driver_limit', jsonb_build_object('job_id', pg_temp.job('LS-000777'),
  'external_driver_id', :ext_driver, 'reason', 'Only driver available')), 'ok', 'the manager overrides with a reason');
select lives_ok($$update public.jobs set external_driver_id = 'd1f10000-0000-4000-8000-000000000001' where job_number = 'LS-000777'$$,
  'then the job can go to that driver');
update public.tenant_settings set external_driver_cash_limit_amount = 5000 where tenant_id = :tenant_a;

-- ======================================================================== cancel and refund
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000777', 'advance', 'upi', '120')), 'ok',
  'an advance on a new job');
update public.jobs set cancelled_at = now(), cancelled_by = :a_reception, cancel_reason = 'customer_cancelled',
  stage_id = (select id from public.workspace_stages where workspace_id = :ws_ls and tag = 'cancelled')
where job_number = 'LS-000777';
select is(pg_temp.due('LS-000777'), -120.00::numeric, 'a cancelled job''s advance is owed back');
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000777', 'advance', 'upi', '10')), 'job_ended',
  'no advance on a cancelled job');
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000777', 'refund', 'upi', '130', '{"reason": "Cancelled"}')),
  'more_than_paid', 'the refund cannot be more than the advance');
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000777', 'refund', 'upi', '120', '{"reason": "Cancelled"}')),
  'ok', 'the refund on cancel is recorded');
select is(pg_temp.due('LS-000777'), 0.00::numeric, 'nothing is owed either way');

-- ======================================================================== desk statement and cash overview
select is((pg_temp.read_as(:a_reception, format('select public.money_desk_statement(%L)', app.tenant_today(:tenant_a))) ->> 'name'),
  (select full_name from public.staff_profiles where id = :a_reception), 'Level 1 sees their own desk statement');
select is(pg_temp.read_as(:a_reception, format('select public.money_desk_statement(%L, %L)', app.tenant_today(:tenant_a), :a_manager)),
  null, 'Level 1 cannot see another desk user''s statement');
select isnt(pg_temp.read_as(:a_cashier, format('select public.money_desk_statement(%L, %L)', app.tenant_today(:tenant_a), :a_reception)),
  null, 'Level 2 sees any desk statement of their branches');
select ok((select sum((x ->> 'amount')::numeric) from jsonb_array_elements(pg_temp.read_as(:a_reception,
            format('select public.money_desk_statement(%L)', app.tenant_today(:tenant_a))) -> 'collected') x) is not null,
  'the statement shows money collected at the desk by mode');
select is(pg_temp.read_as(:a_reception, 'select public.money_cash_overview()'), null, 'Level 1 has no cash overview');
select ok(jsonb_array_length(pg_temp.read_as(:a_cashier, 'select public.money_cash_overview()') -> 'staff') >= 1,
  'Level 2 sees all staff cash in hand');
select ok(exists (select 1 from jsonb_array_elements(pg_temp.read_as(:a_cashier, 'select public.money_cash_overview()') -> 'drivers') x
                  where x ->> 'driver_id' = :ext_driver), 'and external driver cash not handed over');
select is(pg_temp.read_as(:b_owner, format('select public.money_job_panel(%L)', pg_temp.job('LS-000001'))), null,
  'another tenant''s Owner cannot read the payment panel');
select is(pg_temp.read_as(:b_owner, format('select public.money_receive_list(%L)', :a_branch_parent)), null,
  'nor another tenant''s receive list');
select is(pg_temp.read_as(:b_owner, format('select public.money_holder_detail(%L, %L)', :a_branch_parent, :a_field2)), null,
  'nor another tenant''s cash in hand');
select is(pg_temp.read_as(:a_field1, format('select public.money_job_panel(%L)', pg_temp.job('LS-000001'))), null,
  'field staff do not read the money of a job that is not theirs');
select ok((pg_temp.read_as(:a_field2, format('select public.money_job_panel(%L)', pg_temp.job('LS-000001'))) -> 'can' ->> 'record')::boolean,
  'the job''s own field person may record money on it');

-- Row level security on the tables themselves.
select is((pg_temp.read_as(:a_field1, 'select to_jsonb(count(*)) from public.payments'))::text, '0',
  'field staff with no jobs see no payments');
select ok((pg_temp.read_as(:a_field2, 'select to_jsonb(count(*)) from public.payments'))::text::int > 0,
  'field staff see the payments of their own jobs');
select is((pg_temp.read_as(:a_reception, format('select to_jsonb(count(*)) from public.cash_handovers where received_by_staff_id <> %L', :a_reception)))::text,
  '0', 'Level 1 reads only handovers they received');
select ok((pg_temp.read_as(:a_cashier, format('select to_jsonb(count(*)) from public.cash_handovers where received_by_staff_id <> %L', :a_cashier)))::text::int > 0,
  'Level 2 reads every handover of their branches');

-- ======================================================================== day-end close [9.8]
select is(pg_temp.mtry(:a_reception, 'close_day', jsonb_build_object('branch_id', :a_branch_parent,
  'business_date', app.tenant_today(:tenant_a), 'counted_amount', '0', 'request_key', pg_temp.k())), 'not_allowed',
  'a receptionist cannot close the day');
create temp table pv as select pg_temp.read_as(:a_cashier, format('select public.money_day_close_preview(%L)', :a_branch_parent)) as v;
select is((select v ->> 'day' from pv), app.tenant_today(:tenant_a)::text, 'the preview is for today');
select ok((select jsonb_array_length(v -> 'checklist' -> 'field_cash') >= 1 from pv), 'field cash not handed over is listed');
select ok((select jsonb_array_length(v -> 'checklist' -> 'corrections') >= 1 from pv), 'corrections made today are listed');
select is((select (v -> 'checklist' ->> 'expected_desk_cash')::numeric from pv),
  app.money_expected_desk_cash(:tenant_a, :a_branch_parent, app.tenant_today(:tenant_a)), 'expected desk cash');
select is(pg_temp.mtry(:a_cashier, 'close_day', jsonb_build_object('branch_id', :a_branch_parent,
  'business_date', app.tenant_today(:tenant_a), 'counted_amount', '1', 'request_key', pg_temp.k()) || pg_temp.close_confirmed(:a_branch_parent, app.tenant_today(:tenant_a))), 'difference_reason_required',
  'a difference needs a reason');
select is(pg_temp.mtry(:a_cashier, 'close_day', jsonb_build_object('branch_id', :a_branch_parent,
  'business_date', app.tenant_today(:tenant_a) + 2, 'counted_amount', '1', 'request_key', pg_temp.k())), 'day_not_started',
  'a day that has not started cannot be closed');
select is(pg_temp.mtry(:a_cashier, 'close_day', jsonb_build_object('branch_id', :a_branch_parent,
  'business_date', app.tenant_today(:tenant_a), 'counted_amount', '1', 'difference_reason', 'Coin short',
  'request_key', pg_temp.k()) || pg_temp.close_confirmed(:a_branch_parent, app.tenant_today(:tenant_a))), 'ok', 'the cashier closes today with the reason for the difference');
select is(pg_temp.mtry(:a_cashier, 'close_day', jsonb_build_object('branch_id', :a_branch_parent,
  'business_date', app.tenant_today(:tenant_a), 'counted_amount', '1', 'difference_reason', 'Again',
  'request_key', pg_temp.k())), 'day_closed', 'a day closes once');
select is(pg_temp.mtry(:a_reception, 'add_invoice_row', jsonb_build_object('job_id', pg_temp.job('PD-000001'),
  'invoice_number', 'INV-A11', 'amount', '5', 'request_key', 'c0000000-0000-4000-8000-000000000011')), 'ok',
  'money can still be recorded after the close');
select is((select business_date from public.invoice_rows where request_key = 'c0000000-0000-4000-8000-000000000011'),
  app.tenant_today(:tenant_a) + 1, '[9.8] after close, nothing can be dated to the closed day: it goes to the next open day');
select is((select count(*) from public.payments where branch_id = :a_branch_parent
           and business_date = app.tenant_today(:tenant_a) and created_at > (select created_at from public.day_closes
                                                                                where branch_id = :a_branch_parent
                                                                                  and business_date = app.tenant_today(:tenant_a))),
  0::bigint, '[9.8] no payment is dated to the closed day');

-- In-charge of a child branch with "Receive cash handover" / "Close the day" switched on.
update public.branches set in_charge_staff_id = :a_field1, is_in_charge_day_closer = true where id = :a_branch_child;
select ok((pg_temp.read_as(:a_field1, format('select public.money_day_close_preview(%L)', :a_branch_child))) is not null,
  'the child branch in-charge can close its day when the Owner switched that on');
update public.branches set is_in_charge_day_closer = false where id = :a_branch_child;
select is(pg_temp.read_as(:a_field1, format('select public.money_day_close_preview(%L)', :a_branch_child)), null,
  'and not when it is off');

-- ======================================================================== reminders
-- Three days on: past 12 hours of the branch's opening time whatever the time of day (Phase 2 section 3.2, DL-517).
select ok(app.run_money_reminders(now() + interval '3 days') > 0, 'the reminder run sends cash overdue reminders after 12 open hours');
select ok(exists (select 1 from public.notifications where event_key = 'money.cash_overdue' and recipient_staff_id = :a_field2),
  'to the staff member holding the cash');
select ok(exists (select 1 from public.notifications where event_key = 'money.cash_overdue' and recipient_staff_id = :a_manager),
  'and to their branch manager');
create temp table n1 as select count(*) as n from public.notifications where event_key = 'money.cash_overdue';
select app.run_money_reminders(now() + interval '3 days');
select is((select count(*) from public.notifications where event_key = 'money.cash_overdue'), (select n from n1),
  'a second run the same day sends nothing again');

-- Day not closed: from 7 AM the next morning, once, to the branch managers and the closers.
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                             collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
values (:tenant_a, :a_branch_parent, pg_temp.job('LS-000001'), pg_temp.job('LS-000001'), 'advance',
        pg_temp.mode(:tenant_a, 'upi'), false, 1, :a_reception, true, app.tenant_today(:tenant_a) - 1,
        gen_random_uuid(), :a_reception);
create temp table morning as
select ((app.tenant_today(:tenant_a))::timestamp + interval '8 hours') at time zone ts.time_zone as at8,
       ((app.tenant_today(:tenant_a))::timestamp + interval '6 hours') at time zone ts.time_zone as at6
from public.tenant_settings ts where ts.tenant_id = :tenant_a;
-- Counted as a difference: the cash overdue run above uses the real clock plus 13 hours, and when the
-- test runs after 6 PM in the tenant's time zone that lands after 7 AM tomorrow and already sends
-- "day not closed" reminders for today's desk payments.
create temp table n0 as select count(*) as n from public.notifications where event_key = 'money.day_not_closed';
select app.run_money_reminders((select at6 from morning));
select is((select count(*) from public.notifications where event_key = 'money.day_not_closed'), (select n from n0),
  'no "day not closed" reminder before 7 AM');
select app.run_money_reminders((select at8 from morning));
select ok(exists (select 1 from public.notifications where event_key = 'money.day_not_closed' and recipient_staff_id = :a_manager),
  'after 7 AM the branch manager is reminded that yesterday is not closed');
select ok(exists (select 1 from public.notifications where event_key = 'money.day_not_closed' and recipient_staff_id = :a_cashier),
  'and so is the cashier who may close it');
select ok(not exists (select 1 from public.notifications where event_key = 'money.day_not_closed' and recipient_staff_id = :a_reception),
  'but not the receptionist');
create temp table n2 as select count(*) as n from public.notifications where event_key = 'money.day_not_closed';
select app.run_money_reminders((select at8 from morning) + interval '2 hours');
select is((select count(*) from public.notifications where event_key = 'money.day_not_closed'), (select n from n2),
  'the reminder is sent once');
select is((select count(*) from public.notifications n join public.staff_profiles s on s.id = n.recipient_staff_id
           where n.event_key = 'money.day_not_closed' and s.tenant_id <> n.tenant_id), 0::bigint,
  'and never to another company');
select is((select count(*) from public.notifications n join public.staff_profiles s on s.id = n.recipient_staff_id
           where n.event_key = 'money.day_not_closed' and n.tenant_id = :tenant_a and s.tenant_id <> :tenant_a), 0::bigint,
  'no company''s reminder reaches the other company''s staff');

-- A handover whose cash changed between the count and the code asks for a new count.
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                             collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
values (:tenant_a, :a_branch_parent, pg_temp.job('LS-000001'), pg_temp.job('LS-000001'), 'advance',
        pg_temp.mode(:tenant_a, 'cash'), true, 100, :a_field2, false, app.tenant_today(:tenant_a) + 1,
        gen_random_uuid(), :a_field2);
create temp table h9 as select pg_temp.mdo(:a_reception, 'start_handover', jsonb_build_object('branch_id', :a_branch_parent,
  'from_staff_id', :a_field2, 'counted_amount', pg_temp.in_hand(:a_field2)::text, 'request_key', pg_temp.k())) as v;
create temp table h9b as select gen_random_uuid() as attempt_id, gen_random_uuid() as handover_id;
insert into public.cash_handover_attempts (id, tenant_id, branch_id, from_staff_id, received_by_staff_id, expected_amount,
                                           counted_amount, status, expires_at, ended_at, handover_id, request_key, created_by)
select attempt_id, :tenant_a, :a_branch_parent, :a_field2, :a_manager, 50, 50, 'confirmed', now(), now(), handover_id,
       gen_random_uuid(), :a_manager from h9b;
insert into public.cash_handovers (id, tenant_id, branch_id, kind, from_staff_id, received_by_staff_id, amount, expected_amount,
                                   attempt_id, business_date, request_key, created_by)
select handover_id, :tenant_a, :a_branch_parent, 'staff', :a_field2, :a_manager, 50, 50, attempt_id,
       app.tenant_today(:tenant_a) + 1, gen_random_uuid(), :a_manager from h9b;
select is(pg_temp.mdo(:a_field2, 'confirm_handover', jsonb_build_object('attempt_id', (select v ->> 'attempt_id' from h9),
  'code', (select v ->> 'code' from h9))) ->> 'outcome', 'amount_changed',
  'the field person''s cash changed after the count: no handover, the desk counts again');
select is((select status from public.cash_handover_attempts where id = (select (v ->> 'attempt_id')::uuid from h9)), 'cancelled',
  'and the attempt is closed');

select * from finish();
rollback;
