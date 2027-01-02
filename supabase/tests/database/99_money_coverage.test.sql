-- Money and Pay Later: the paths no other test ran (finding 36, measured with a line counter on 27 Dec 2026). The same
-- save sent twice, a handover called off, a bill changed after Completed, and each refusal by its own reason.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set cust1 '''d1d00000-0000-4000-8000-000000000001'''

-- One save through a server-only door, as the server calls it: its answer, or {"refused": the rule's own reason}.
create function pg_temp.act(p_door text, p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v_hint text; v_state text; v_text text; v_session uuid; v jsonb;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    execute format('select public.%I($1, $2, $3, $4)', p_door) into v
    using v_session, '198.51.100.98'::inet, p_action, jsonb_build_object('request_key', gen_random_uuid()) || p_args;
    v := coalesce(v -> 'data', '{}');
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate, v_text = message_text;
    v := jsonb_build_object('refused', coalesce(nullif(v_hint, ''), v_state || ' ' || v_text));
  end;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return v;
end;
$$;
create function pg_temp.m(p_user uuid, p_action text, p_args jsonb) returns text
language sql as $$ select coalesce(pg_temp.act('money_action', p_user, p_action, p_args) ->> 'refused', 'ok') $$;
create function pg_temp.pl(p_user uuid, p_action text, p_args jsonb) returns text
language sql as $$ select coalesce(pg_temp.act('pay_later_action', p_user, p_action, p_args) ->> 'refused', 'ok') $$;
-- The same tap sent twice (a slow line, a second press): one row more, and both get the same answer.
create function pg_temp.twice(p_door text, p_user uuid, p_action text, p_args jsonb, p_table text) returns text
language plpgsql as $$
declare v_args jsonb := p_args || jsonb_build_object('request_key', gen_random_uuid()); a jsonb; b jsonb; n0 bigint; n1 bigint;
begin
  execute format('select count(*) from public.%I', p_table) into n0;
  a := pg_temp.act(p_door, p_user, p_action, v_args);
  b := pg_temp.act(p_door, p_user, p_action, v_args);
  execute format('select count(*) from public.%I', p_table) into n1;
  if a ? 'refused' or b ? 'refused' then return coalesce(a ->> 'refused', 'second: ' || (b ->> 'refused')); end if;
  return case when a ->> 'id' = b ->> 'id' and n1 = n0 + 1 then 'saved once' else format('%s / %s, %s rows', a, b, n1 - n0) end;
end;
$$;
create function pg_temp.job(p_number text) returns uuid language sql as $$ select id from public.jobs where job_number = p_number $$;
create function pg_temp.mode(p_key text) returns uuid
language sql as $$ select id from public.payment_modes where tenant_id = 'd1000000-0000-4000-8000-000000000000' and base_key = p_key $$;
create function pg_temp.due(p_number text) returns numeric
language sql as $$
  select t.balance_due_amount from public.jobs j, app.money_bill_totals(j.tenant_id, coalesce(j.trip_id, j.id)) t where j.job_number = p_number
$$;
create function pg_temp.in_hand(p_staff uuid) returns numeric
language sql as $$ select c.cash_in_hand_amount from public.staff_profiles s, app.money_staff_cash(s.tenant_id, s.id) c where s.id = p_staff $$;
create function pg_temp.new_job(p_number text, p_ws uuid default 'd1a00000-0000-4000-8000-000000000002', p_tag text default 'new',
                                p_field uuid default null) returns uuid
language plpgsql as $$
declare v uuid;
begin
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, requested_on, needs_text, is_pending_lead,
                           stage_id, first_entry_by, created_by)
  values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', p_ws, p_number,
          'd1d00000-0000-4000-8000-000000000001', current_date, 'Money test', false,
          (select id from public.workspace_stages where workspace_id = p_ws and tag = p_tag order by sort_order limit 1),
          'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003')
  returning id into v;
  if p_field is not null then
    insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
    values ('d1000000-0000-4000-8000-000000000000', v, p_field, 'assigned', 'd1c00000-0000-4000-8000-000000000003');
  end if;
  return v;
end;
$$;
create function pg_temp.bill(p_number text, p_amount text) returns jsonb
language sql as $$ select jsonb_build_object('job_id', pg_temp.job(p_number), 'invoice_number', 'INV-' || p_number, 'amount', p_amount) $$;
create function pg_temp.pay(p_number text, p_kind text, p_amount text, p_mode text default 'cash') returns jsonb
language sql as $$
  select jsonb_build_object('job_id', pg_temp.job(p_number), 'kind', p_kind, 'amount', p_amount, 'payment_mode_id', pg_temp.mode(p_mode))
$$;
create function pg_temp.fix(p_id uuid, p_direction text, p_amount text, p_extra jsonb default '{}') returns jsonb
language sql as $$ select jsonb_build_object('payment_id', p_id, 'direction', p_direction, 'amount', p_amount, 'reason', 'Counted again') || p_extra $$;
create function pg_temp.last_payment(p_number text) returns uuid
language sql as $$ select id from public.payments where job_id = pg_temp.job(p_number) and corrects_payment_id is null order by created_at desc, id desc limit 1 $$;
create function pg_temp.row_of(p_number text) returns uuid
language sql as $$ select id from public.invoice_rows where job_id = pg_temp.job(p_number) and row_kind = 'invoice' order by created_at limit 1 $$;
create function pg_temp.ended(p_number text, p_how text) returns void
language sql as $$
  update public.jobs j
  set stage_id = (select s.id from public.workspace_stages s where s.workspace_id = j.workspace_id and s.tag = p_how limit 1),
      completed_at = case when p_how = 'completed' then now() end,
      cancelled_at = case when p_how = 'cancelled' then now() end,
      cancelled_by = case when p_how = 'cancelled' then 'd1c00000-0000-4000-8000-000000000001'::uuid end,
      cancel_reason = case when p_how = 'cancelled' then 'customer_cancelled' end
  where j.job_number = p_number
$$;
\set nobody '''00000000-0000-4000-8000-0000000000ff'''

-- ======================================================================== the door itself
select is(pg_temp.m(:a_owner, 'print_money', '{}'), 'value_invalid', 'an unknown money action is refused');
select is(pg_temp.pl(:a_owner, 'forget_it', '{}'), 'value_invalid', 'and an unknown Pay Later action');
select is(pg_temp.m(:a_owner, 'add_invoice_row', '{"job_id": "not an id", "invoice_number": "1", "amount": "5"}'), 'value_invalid',
  'an id that is no id is a refusal, not a fault of the server');
select is(pg_temp.pl(:a_owner, 'write_off', '{"customer_id": "x", "amount": "5", "reason": "R"}'), 'value_invalid', 'in Pay Later too');

-- ======================================================================== the bill
select pg_temp.new_job('LS-997001');
select is(pg_temp.twice('money_action', :a_reception, 'add_invoice_row', pg_temp.bill('LS-997001', '1000'), 'invoice_rows'), 'saved once',
  'the bill sent twice is one bill');
select is(pg_temp.due('LS-997001'), 1000::numeric, 'and the customer owes it once');
select is(pg_temp.twice('money_action', :a_owner, 'correct_invoice_row',
    jsonb_build_object('row_id', pg_temp.row_of('LS-997001'), 'direction', 'minus', 'amount', '100', 'reason', 'Typed wrong'), 'invoice_rows'),
  'saved once', 'a correction of the bill sent twice takes off once');
select is(pg_temp.due('LS-997001'), 900::numeric, 'so 900 is due');
select is(pg_temp.m(:a_owner, 'correct_invoice_row', jsonb_build_object('row_id', :nobody, 'direction', 'minus', 'amount', '1', 'reason', 'R')),
  'not_found', 'a bill line that is not there');
select is(pg_temp.m(:a_owner, 'correct_invoice_row',
    jsonb_build_object('row_id', pg_temp.row_of('LS-997001'), 'direction', 'sideways', 'amount', '1', 'reason', 'R')),
  'value_invalid', 'a correction is more or less, nothing else');
select is(pg_temp.m(:a_reception, 'set_invoice_number', jsonb_build_object('row_id', :nobody, 'invoice_number', 'X')), 'not_found',
  'the number of a bill that is not there');
select is(pg_temp.m(:a_reception, 'set_invoice_number', jsonb_build_object('row_id', pg_temp.row_of('LS-997001'), 'invoice_number', ' ')),
  'invoice_number_required', 'a bill keeps a number');
select is(pg_temp.act('money_action', :a_reception, 'set_invoice_number',
    jsonb_build_object('row_id', pg_temp.row_of('LS-997001'), 'invoice_number', 'INV-LS-997001')) ->> 'id',
  pg_temp.row_of('LS-997001')::text, 'the same number again changes nothing');

select pg_temp.new_job('LS-997002');
select is(pg_temp.m(:a_reception, 'mark_no_invoice', jsonb_build_object('job_id', pg_temp.job('LS-997002'))), 'reason_required',
  '"No invoice" needs a reason');
select is(pg_temp.twice('money_action', :a_reception, 'mark_no_invoice',
    jsonb_build_object('job_id', pg_temp.job('LS-997002'), 'reason', 'Free visit'), 'invoice_rows'), 'saved once', '"No invoice" sent twice is one mark');
select is(pg_temp.act('money_action', :a_reception, 'mark_no_invoice', jsonb_build_object('job_id', pg_temp.job('LS-997002'), 'reason', 'Again')),
  '{"id": null}'::jsonb, 'marked by someone else a moment ago: nothing is added');
select is((select count(*) from public.invoice_rows where job_id = pg_temp.job('LS-997002')), 1::bigint, 'one mark in all');

select is(pg_temp.twice('money_action', :a_reception, 'set_delivery_fee',
    jsonb_build_object('job_id', pg_temp.job('LS-997001'), 'is_customer_paying', true, 'amount', '60'), 'delivery_fees'), 'saved once',
  'the delivery fee sent twice is one fee');
select is(pg_temp.due('LS-997001'), 960::numeric, 'and is due once');
select is(pg_temp.act('money_action', :a_reception, 'set_delivery_fee',
    jsonb_build_object('job_id', pg_temp.job('LS-997001'), 'is_customer_paying', true, 'amount', '60')) ->> 'id',
  (select id::text from public.delivery_fees where job_id = pg_temp.job('LS-997001')), 'the same fee typed again changes nothing');
select is(pg_temp.m(:a_reception, 'set_delivery_fee', jsonb_build_object('job_id', pg_temp.job('LS-997001'), 'is_customer_paying', true, 'amount', '70')),
  'reason_required', 'another fee needs a reason');
-- A save that arrives a second time late, after somebody changed the fee: it is answered as before and changes nothing back.
create temp table late as select gen_random_uuid() as k, null::text as first_id;
update late set first_id = pg_temp.act('money_action', :a_reception, 'set_delivery_fee', jsonb_build_object(
  'job_id', pg_temp.job('LS-997001'), 'is_customer_paying', true, 'amount', '65', 'reason', 'Far away', 'request_key', k)) ->> 'id';
select is(pg_temp.m(:a_reception, 'set_delivery_fee', jsonb_build_object('job_id', pg_temp.job('LS-997001'), 'is_customer_paying', true,
  'amount', '60', 'reason', 'As agreed')), 'ok', 'the fee is changed again');
select is(pg_temp.act('money_action', :a_reception, 'set_delivery_fee', jsonb_build_object('job_id', pg_temp.job('LS-997001'),
  'is_customer_paying', true, 'amount', '65', 'reason', 'Far away', 'request_key', (select k from late))) ->> 'id', (select first_id from late),
  'the older save sent again late gets its own answer');
select is(pg_temp.due('LS-997001'), 960::numeric, 'and the newer fee stays');

-- After Completed a bill changes only by the people who may correct money, and with a reason.
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-997001', 'final', '960')), 'ok', 'the bill is paid');
select pg_temp.ended('LS-997001', 'completed');
select isnt((select completed_at from public.jobs where job_number = 'LS-997001'), null, 'and the order completed');
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('LS-997001', '5')), 'not_allowed', 'the front desk adds nothing to it now');
select is(pg_temp.m(:a_owner, 'add_invoice_row', pg_temp.bill('LS-997001', '5')), 'reason_required', 'the Super Admin gives a reason');
select is(pg_temp.m(:a_owner, 'add_invoice_row', pg_temp.bill('LS-997001', '5') || '{"reason": "Part forgotten", "invoice_number": "INV-LS-997001-2"}'), 'ok', 'and then may');
select is(pg_temp.m(:a_reception, 'set_delivery_fee',
    jsonb_build_object('job_id', pg_temp.job('LS-997001'), 'is_customer_paying', true, 'amount', '70', 'reason', 'Far away')), 'not_allowed',
  'the front desk does not change its delivery fee either');
select is(pg_temp.m(:a_owner, 'mark_no_invoice', jsonb_build_object('job_id', pg_temp.job('LS-997001'), 'reason', 'R')), 'job_ended',
  'a completed order is not marked "No invoice"');
select is(pg_temp.m(:a_owner, 'complete_and_collect',
    jsonb_build_object('job_id', pg_temp.job('LS-997001'), 'payments', '[]'::jsonb, 'expected_balance', '0', 'invoice_number', 'X')), 'job_ended',
  'nor completed a second time by someone else');

select pg_temp.new_job('LS-997003');
select pg_temp.ended('LS-997003', 'cancelled');
select is(pg_temp.m(:a_owner, 'add_invoice_row', pg_temp.bill('LS-997003', '5') || '{"reason": "R"}'), 'job_ended', 'a cancelled order gets no bill');
select is(pg_temp.m(:a_owner, 'set_delivery_fee', jsonb_build_object('job_id', pg_temp.job('LS-997003'), 'is_customer_paying', true, 'amount', '5')),
  'job_ended', 'no delivery fee');
select is(pg_temp.m(:a_owner, 'complete_and_collect',
    jsonb_build_object('job_id', pg_temp.job('LS-997003'), 'payments', '[]'::jsonb, 'expected_balance', '0')), 'job_ended', 'and is not completed');
select is(pg_temp.m(:a_owner, 'add_bill_photo', jsonb_build_object('job_id', pg_temp.job('LS-997003'), 'mime_type', 'image/png', 'size_bytes', 9)),
  'job_ended', 'and gets no photo of a bill');

-- ======================================================================== payments
select pg_temp.new_job('LS-997004');
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('LS-997004', '500')), 'ok', 'an order of 500');
select is(pg_temp.twice('money_action', :a_reception, 'record_payment', pg_temp.pay('LS-997004', 'final', '200'), 'payments'), 'saved once',
  'a payment sent twice is taken once');
select is(pg_temp.due('LS-997004'), 300::numeric, 'so 300 is still due');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-997004', 'gift', '5')), 'value_invalid', 'an advance, a payment or a refund');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-997004', 'final', '5') || jsonb_build_object('reference', repeat('9', 81))),
  'reference_invalid', 'a reference that is too long');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-997004', 'final', '5') || jsonb_build_object('payment_mode_id', :nobody)),
  'mode_invalid', 'a way to pay that is not there');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-997004', 'final', '5') || jsonb_build_object('collected_by_external_driver_id', :nobody)),
  'collector_invalid', 'money held by a driver who is not on this order');
select is(pg_temp.twice('money_action', :a_owner, 'correct_payment', pg_temp.fix(pg_temp.last_payment('LS-997004'), 'minus', '50'), 'payments'), 'saved once',
  'a correction sent twice takes back once');
select is(pg_temp.due('LS-997004'), 350::numeric, 'so 350 is due');
select is(pg_temp.m(:a_owner, 'correct_payment', pg_temp.fix(:nobody, 'minus', '5')), 'not_found', 'a payment that is not there');
select is(pg_temp.m(:a_owner, 'correct_payment',
    pg_temp.fix((select id from public.payments where job_id = pg_temp.job('LS-997004') and kind = 'correction_minus'), 'minus', '5')), 'correct_original',
  'a correction is not itself corrected');
select is(pg_temp.m(:a_owner, 'correct_payment', pg_temp.fix(pg_temp.last_payment('LS-997004'), 'minus', '5', '{"reason": ""}')), 'reason_required',
  'a correction gives its reason');
select is(pg_temp.m(:a_owner, 'correct_payment', pg_temp.fix(pg_temp.last_payment('LS-997004'), 'back', '5')), 'value_invalid', 'and is more or less');
select is(pg_temp.m(:a_owner, 'correct_payment',
    pg_temp.fix(pg_temp.last_payment('LS-997004'), 'plus', '10', jsonb_build_object('collected_by_staff_id', :a_owner))), 'ok',
  'money added by a correction can be with someone else');
select is((select collected_by_staff_id from public.payments where job_id = pg_temp.job('LS-997004') and kind = 'correction_plus'), :a_owner::uuid,
  'and is kept as theirs');

select pg_temp.new_job('LS-997005');
update public.jobs set is_pending_lead = true, stage_id = null where job_number = 'LS-997005';
select is(pg_temp.m(:a_owner, 'record_payment', pg_temp.pay('LS-997005', 'final', '5')), 'pending_lead', 'a lead is confirmed before it is paid');
select is(pg_temp.m(:a_owner, 'complete_and_collect',
    jsonb_build_object('job_id', pg_temp.job('LS-997005'), 'payments', '[]'::jsonb, 'expected_balance', '0')), 'pending_lead', 'and before it is completed');

-- Completed and paid in one step.
select pg_temp.new_job('LS-997006', p_field => :a_field1);
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('LS-997006', '100')), 'ok', 'an order of 100 with a field person on it');
select is(pg_temp.m(:a_owner, 'complete_and_collect', jsonb_build_object('job_id', pg_temp.job('LS-997006'), 'payments', '["cash"]'::jsonb,
                                                                       'expected_balance', '100')), 'value_invalid', 'a payment line has a mode and an amount');
select is(pg_temp.due('LS-997006'), 100::numeric, 'and nothing of a refused save stays');

select pg_temp.new_job('LS-997010', p_field => :a_field2);
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('LS-997010', '100')), 'ok', 'an order of 100');
select is(pg_temp.m(:a_owner, 'complete_and_collect', jsonb_build_object('job_id', pg_temp.job('LS-997010'), 'expected_balance', '100', 'collected_by_staff_id', :a_field2,
    'payments', jsonb_build_array(jsonb_build_object('payment_mode_id', pg_temp.mode('cash'), 'amount', '100')))), 'ok', 'completed and paid, the cash being with the field person');
select is((select collected_by_staff_id from public.payments where job_id = pg_temp.job('LS-997010')), :a_field2::uuid, 'who is named on the payment');
select is(pg_temp.due('LS-997010'), 0::numeric, 'and nothing is due');
select pg_temp.new_job('LS-997011');
select is(pg_temp.m(:a_reception, 'mark_no_invoice', jsonb_build_object('job_id', pg_temp.job('LS-997011'), 'reason', 'Free visit')), 'ok', 'a free order');
select is(pg_temp.m(:a_owner, 'complete_and_collect', jsonb_build_object('job_id', pg_temp.job('LS-997011'), 'expected_balance', '0')), 'ok',
  'is completed without any payment');

-- ======================================================================== cash from hand to hand
select is(pg_temp.m(:a_field1, 'record_payment', pg_temp.pay('LS-997006', 'final', '100')), 'ok', 'the field person takes 100 in cash');
create temp table hands as select pg_temp.in_hand(:a_field1) as before;
create function pg_temp.start(p_amount text) returns jsonb
language sql as $$
  select pg_temp.act('money_action', 'd1c00000-0000-4000-8000-000000000004', 'start_handover',
    jsonb_build_object('branch_id', 'd1b00000-0000-4000-8000-000000000001', 'from_staff_id', 'd1c00000-0000-4000-8000-000000000006', 'counted_amount', p_amount))
$$;
create temp table attempt as select (pg_temp.start('100') ->> 'attempt_id')::uuid as id;
select isnt((select id from attempt), null, 'the desk starts to receive it');
select is(pg_temp.m(:a_reception, 'cancel_handover', jsonb_build_object('attempt_id', (select id from attempt))), 'not_found',
  'someone who is not part of it cannot call it off');
select is(pg_temp.act('money_action', :a_cashier, 'cancel_handover', jsonb_build_object('attempt_id', (select id from attempt))),
  '{"outcome": "cancelled"}'::jsonb, 'the desk calls it off');
select is((select status || ' ' || (ended_at is not null) from public.cash_handover_attempts where id = (select id from attempt)), 'cancelled true',
  'it is kept as cancelled, with its time');
select is(pg_temp.in_hand(:a_field1), (select before from hands), 'and the cash is still with the field person');
select is(pg_temp.act('money_action', :a_cashier, 'cancel_handover', jsonb_build_object('attempt_id', (select id from attempt))),
  '{"outcome": "cancelled"}'::jsonb, 'called off a second time it stays as it is');
update attempt set id = (pg_temp.start('100') ->> 'attempt_id')::uuid;
select is(pg_temp.act('money_action', :a_field1, 'cancel_handover', jsonb_build_object('attempt_id', (select id from attempt))),
  '{"outcome": "cancelled"}'::jsonb, 'the field person can call the next one off too');
select is(pg_temp.m(:a_cashier, 'cancel_handover', jsonb_build_object('attempt_id', :nobody)), 'not_found', 'one that is not there');
select throws_ok(format('delete from public.cash_handover_attempts where id = %L', (select id from attempt)), '42501',
  'Handover records can never be deleted.', 'a handover that was started is never deleted');

create temp table startkey as select gen_random_uuid() as k;
create function pg_temp.start_again() returns text
language sql as $$
  select pg_temp.m('d1c00000-0000-4000-8000-000000000004', 'start_handover', jsonb_build_object('branch_id', 'd1b00000-0000-4000-8000-000000000001',
    'from_staff_id', 'd1c00000-0000-4000-8000-000000000006', 'counted_amount', '100', 'request_key', (select k from startkey)))
$$;
select is(pg_temp.start_again(), 'ok', 'a third one is started');
select is(pg_temp.start_again(), 'start_again', 'the same start sent twice cannot show its code again: a new one is started');
select is(pg_temp.in_hand(:a_field1), (select before from hands), 'and no cash moved');

select is(pg_temp.m(:a_owner, 'reverse_handover', jsonb_build_object('handover_id', :nobody, 'amount', '5', 'reason', 'R')), 'not_found',
  'a handover that is not there is not taken back');

-- Cash of an outside driver.
create temp table driver as
select (select id from public.external_drivers where tenant_id = :tenant_a order by created_at, id limit 1) as id;
select isnt((select id from driver), null, 'the test company has an outside driver');
select pg_temp.new_job('LS-997007');
update public.jobs set external_driver_id = (select id from driver) where job_number = 'LS-997007';
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('LS-997007', '80')), 'ok', 'an order of 80 with that driver');
select is(pg_temp.m(:a_owner, 'record_payment',
    pg_temp.pay('LS-997007', 'final', '80') || jsonb_build_object('collected_by_external_driver_id', (select id from driver))), 'ok', 'who takes the cash');
create function pg_temp.from_driver(p_amount text) returns jsonb
language sql as $$ select jsonb_build_object('branch_id', 'd1b00000-0000-4000-8000-000000000001', 'external_driver_id', (select id from driver), 'amount', p_amount) $$;
select is(pg_temp.m(:a_field1, 'record_driver_handover', pg_temp.from_driver('80')), 'not_allowed', 'a field person does not receive it');
select is(pg_temp.m(:a_cashier, 'record_driver_handover', pg_temp.from_driver('80') || jsonb_build_object('external_driver_id', :nobody)), 'driver_invalid',
  'a driver who is not there');
select is(pg_temp.twice('money_action', :a_cashier, 'record_driver_handover', pg_temp.from_driver('80'), 'cash_handovers'), 'saved once',
  'cash received from the driver, sent twice, is received once');
select is(pg_temp.m(:a_owner, 'correct_payment', pg_temp.fix(pg_temp.last_payment('LS-997007'), 'minus', '80')), 'more_than_in_hand',
  'cash the driver has handed over is not taken back from the driver');
create temp table received as
select id from public.cash_handovers where from_external_driver_id = (select id from driver) order by created_at desc limit 1;
select is(pg_temp.twice('money_action', :a_owner, 'reverse_handover',
    jsonb_build_object('handover_id', (select id from received), 'amount', '30', 'reason', 'Counted again'), 'cash_handovers'), 'saved once',
  'a handover taken back, sent twice, is taken back once');
select is(app.money_driver_cash(:tenant_a, (select id from driver)), 30::numeric, 'so the driver holds 30 again');

select is(pg_temp.m(:a_owner, 'override_driver_limit', jsonb_build_object('job_id', pg_temp.job('LS-997004'), 'external_driver_id', :nobody, 'reason', 'R')),
  'driver_invalid', 'only a driver of the company is let over the limit');
select is(pg_temp.m(:a_owner, 'override_driver_limit',
    jsonb_build_object('job_id', pg_temp.job('LS-997003'), 'external_driver_id', (select id from driver), 'reason', 'R')), 'job_ended',
  'and not for an order that is over');

-- ======================================================================== the day-end close
select is(pg_temp.m(:a_owner, 'close_day', jsonb_build_object('branch_id', :a_branch_parent, 'business_date', 'today', 'counted_amount', '0')), 'date_invalid',
  'a day to close is a date');

-- ======================================================================== who sees nothing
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
select is(pg_temp.read_as(:super_admin, 'select public.money_my_cash()'), null, 'a Product Admin has no cash in hand');
select is(pg_temp.read_as(:a_owner, 'select public.money_desk_statement(null, null)'), null, 'a desk statement is of one day');
select is(pg_temp.read_as(:a_owner, format('select public.money_desk_statement(current_date, %L)', :nobody)), null, 'and of a person of the company');
select is(pg_temp.read_as(:a_owner, format('select public.money_holder_detail(%L, %L, null)', :a_branch_parent, :b_field)), null,
  'the cash of a person of another company is not shown');

-- ======================================================================== photos of the bill
create function pg_temp.photo(p_number text, p_name uuid) returns jsonb
language sql as $$
  select jsonb_build_object('job_id', j.id, 'mime_type', 'image/png', 'size_bytes', 9, 'storage_path',
    format('%s/customers/%s/jobs/%s/%s.png', j.tenant_id, j.customer_id, j.id, p_name)) from public.jobs j where j.job_number = p_number
$$;
select is(pg_temp.twice('money_action', :a_reception, 'add_bill_photo', pg_temp.photo('LS-997004', :nobody), 'attachments'), 'saved once',
  'the same photo sent twice is one photo');
select is(pg_temp.m(:a_verifier, 'add_bill_photo', pg_temp.photo('LS-997004', gen_random_uuid())), 'not_allowed', 'who records no money adds no photo');
select is(pg_temp.m(:a_reception, 'bill_photo_looked_at', jsonb_build_object('attachment_id', :nobody)), 'not_found', 'a photo that is not there');
select is(pg_temp.m(:a_verifier, 'bill_photo_looked_at',
    jsonb_build_object('attachment_id', (select id from public.attachments where job_id = pg_temp.job('LS-997004')))), 'not_allowed',
  'only the office marks a photo as looked at');

-- ======================================================================== Pay Later
update public.tenant_settings set is_pay_later_on = true, pay_later_default_limit_amount = 100000 where tenant_id = :tenant_a;
-- A customer with a clean account.
\set cust9 '''d1d00000-0000-4000-8000-000000000997'''
insert into public.customers (id, tenant_id, mobile, name, source) values (:cust9, :tenant_a, '+919600099701', 'Account customer', 'phone');
create function pg_temp.settle(p_amount text, p_extra jsonb default '{}') returns jsonb
language sql as $$
  select jsonb_build_object('customer_id', 'd1d00000-0000-4000-8000-000000000997', 'branch_id', 'd1b00000-0000-4000-8000-000000000001',
                            'payment_mode_id', pg_temp.mode('cash'), 'amount', p_amount) || p_extra
$$;
create function pg_temp.owes() returns numeric
language sql as $$ select coalesce((select pay_later_balance_amount from public.wallets where customer_id = 'd1d00000-0000-4000-8000-000000000997'), 0) $$;
select is(pg_temp.owes(), 0::numeric, 'the customer owes nothing yet');
select is(pg_temp.pl(:a_owner, 'record_settlement', pg_temp.settle('5')), 'nothing_owed', 'so there is nothing to pay off');
select is(pg_temp.pl(:a_owner, 'write_off', jsonb_build_object('customer_id', :cust9, 'amount', '5', 'reason', 'R')), 'nothing_owed', 'nor to let off');

select pg_temp.new_job('LS-997008');
update public.jobs set customer_id = :cust9 where job_number = 'LS-997008';
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('LS-997008', '700')), 'ok', 'an order of 700');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-997008', 'final', '700', 'pay_later')), 'ok', 'on Pay Later');
select is(pg_temp.pl(:a_owner, 'record_settlement', pg_temp.settle('5', jsonb_build_object('reference', repeat('9', 81)))), 'reference_invalid',
  'a reference that is too long');
select is(pg_temp.twice('pay_later_action', :a_owner, 'record_settlement', pg_temp.settle('300', '{"reference": "R-1"}'), 'payments'), 'saved once',
  'money towards it, sent twice, counts once');
select is(pg_temp.owes(), 400::numeric, 'so 400 is owed');
create temp table settled as select id from public.payments where kind = 'pay_later_settlement' and reference = 'R-1';
select is(pg_temp.m(:a_reception, 'correct_payment', pg_temp.fix((select id from settled), 'minus', '5')), 'not_allowed', 'the front desk does not correct it');
select is(pg_temp.m(:a_owner, 'correct_payment', pg_temp.fix((select id from settled), 'minus', '5', '{"reason": " "}')), 'reason_required', 'a reason is given');
select is(pg_temp.m(:a_owner, 'correct_payment', pg_temp.fix((select id from settled), 'minus', '301')), 'correction_too_large', 'not more than was paid');
select is(pg_temp.m(:a_owner, 'correct_payment', pg_temp.fix((select id from settled), 'even', '5')), 'value_invalid', 'more or less');
select is(pg_temp.m(:a_owner, 'correct_payment',
    pg_temp.fix((select id from settled), 'plus', '5', jsonb_build_object('payment_mode_id', pg_temp.mode('pay_later')))), 'mode_invalid',
  'Pay Later is not paid off with Pay Later');
select is(pg_temp.owes(), 400::numeric, 'none of these changed what is owed');
select is(pg_temp.twice('pay_later_action', :a_owner, 'write_off', jsonb_build_object('customer_id', :cust9, 'amount', '100', 'reason', 'Moved away'),
    'wallet_entries'), 'saved once', 'an amount let off, sent twice, is let off once');
select is(pg_temp.owes(), 300::numeric, 'so 300 is owed');
select is(pg_temp.owes(), (select sum(l.unpaid) from app.money_pay_later_lines(:tenant_a, :cust9) l), 'order by order it adds up to the same');
-- Paid off in full: the charge itself is not taken back any more, the settlement is corrected first.
select is(pg_temp.pl(:a_owner, 'record_settlement', pg_temp.settle('300')), 'ok', 'the rest is paid');
select is(pg_temp.owes(), 0::numeric, 'nothing is owed');
select is(pg_temp.m(:a_owner, 'correct_payment', pg_temp.fix((select id from public.payments where job_id = pg_temp.job('LS-997008') and kind = 'final'), 'minus', '5')), 'pay_later_already_paid',
  'the order''s Pay Later line is not taken back once it is paid off');
select is(pg_temp.pl(:a_owner, 'record_settlement', pg_temp.settle('5')), 'nothing_owed', 'and nobody pays off nothing');

-- An order cancelled with money to give back, where nobody handles money at the branch: the Super Admin is told.
select pg_temp.new_job('LS-997012');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-997012', 'advance', '40')), 'ok', 'an advance of 40');
create temp table told as select app.money_owner_ids(:tenant_a) as owner limit 1;
update public.staff_profiles s set status = 'suspended', suspended_at = now() where s.tenant_id = :tenant_a and s.id <> all (select app.money_owner_ids(:tenant_a));
select pg_temp.ended('LS-997012', 'cancelled');
select ok(exists (select 1 from public.notifications n where n.recipient_staff_id = (select owner from told) and n.event_key = 'money.give_back'
    and n.record_id = pg_temp.job('LS-997012')), 'the Super Admin hears of the 40 to give back');
update public.staff_profiles s set status = 'active', suspended_at = null where s.tenant_id = :tenant_a and s.status = 'suspended';

-- An account never moves to somebody else, not even by the functions that may change its balance.
select throws_ok(format('update public.wallets set customer_id = %L where customer_id = %L', :cust1, :cust9), '42501',
  'A wallet belongs to one customer for good.', 'a wallet stays with its customer');

update public.customers set mobile = null where id = :cust9;
select is(pg_temp.pl(:a_owner, 'open_reminder', jsonb_build_object('customer_id', :cust9)), 'no_mobile', 'no reminder without a mobile number');

select * from finish();
rollback;
