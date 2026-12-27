-- Bills (DL-5700 to DL-5719, cards TC-P22M3-01 to 03 and 06; docs/bills-and-day-close.md): who may enter the bill,
-- no product leaves without one, paying less leaves a balance with a reason, money to give back after
-- a cancellation, and driver pay that follows the bill while it is still Calculated.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''

create function pg_temp.m(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    perform public.money_action(v_session, '198.51.100.97'::inet, p_action,
                                jsonb_build_object('request_key', gen_random_uuid()) || p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    perform app.set_visitor_ip(null);
    return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state || ' ' || sqlerrm end;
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
  begin
    execute p_sql into v;
  exception when others then
    perform set_config('role', 'none', true);
    return to_jsonb('error: ' || sqlerrm);
  end;
  perform set_config('role', 'none', true);
  return v;
end;
$$;
-- They look things up as the test runner, because the server role opens no table (DL-5945).
create function pg_temp.job(p_number text) returns uuid language sql security definer as $$ select id from public.jobs where job_number = p_number $$;
create function pg_temp.mode(p_key text) returns uuid
language sql security definer as $$ select id from public.payment_modes where tenant_id = 'd1000000-0000-4000-8000-000000000000' and base_key = p_key $$;
create function pg_temp.due(p_number text) returns numeric
language sql as $$
  select t.balance_due_amount from public.jobs j, app.money_bill_totals(j.tenant_id, coalesce(j.trip_id, j.id)) t
  where j.job_number = p_number
$$;
create function pg_temp.billed(p_number text) returns numeric
language sql as $$ select app.money_job_invoice_amount(j.tenant_id, j.id) from public.jobs j where j.job_number = p_number $$;
create function pg_temp.first_row(p_number text) returns uuid
language sql as $$ select id from public.invoice_rows where job_id = pg_temp.job(p_number) and row_kind = 'invoice' order by created_at, id limit 1 $$;
create function pg_temp.new_job(p_number text, p_ws uuid, p_tag text default 'ready', p_field uuid default null) returns uuid
language plpgsql as $$
declare v uuid;
begin
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, is_at_customer_home,
                           requested_on, needs_text, is_pending_lead, stage_id, first_entry_by, created_by)
  values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', p_ws, p_number,
          'd1d00000-0000-4000-8000-000000000001',
          (select a.id from public.customer_addresses a where a.customer_id = 'd1d00000-0000-4000-8000-000000000001' limit 1),
          false, current_date, 'Bill rules test', false,
          (select id from public.workspace_stages where workspace_id = p_ws and tag = p_tag),
          'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003')
  returning id into v;
  insert into public.job_custom_values (tenant_id, job_id, field_id, value_bool)
  select f.tenant_id, v, f.id, true from public.workspace_custom_fields f
  where f.workspace_id = p_ws and f.required_before_stage_id is not null;
  if p_field is not null then
    insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
    values ('d1000000-0000-4000-8000-000000000000', v, p_field, 'assigned', 'd1c00000-0000-4000-8000-000000000003');
  end if;
  return v;
end;
$$;
-- The stage move itself, whatever screen or job makes it: ok, or the reason it is refused.
create function pg_temp.move(p_number text, p_tag text) returns text
language plpgsql as $$
declare v_hint text;
begin
  update public.jobs j set stage_id = (select s.id from public.workspace_stages s where s.workspace_id = j.workspace_id and s.tag = p_tag
                                       order by s.sort_order limit 1)
  where j.job_number = p_number;
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint;
  return coalesce(nullif(v_hint, ''), sqlerrm);
end;
$$;
create function pg_temp.bill(p_number text, p_invoice text, p_amount text) returns jsonb
language sql as $$ select jsonb_build_object('job_id', pg_temp.job(p_number), 'invoice_number', p_invoice, 'amount', p_amount) $$;
create function pg_temp.collect(p_number text, p_pays jsonb, p_extra jsonb default '{}') returns jsonb
language sql as $$
  select jsonb_build_object('job_id', pg_temp.job(p_number), 'payments', p_pays,
                            'expected_balance', coalesce(pg_temp.due(p_number), 0)::text) || p_extra
$$;
create function pg_temp.cash(p_amount text) returns jsonb
language sql as $$ select jsonb_build_array(jsonb_build_object('payment_mode_id', pg_temp.mode('cash'), 'amount', p_amount)) $$;

-- ======================================================================== a product leaves only with its bill
select pg_temp.new_job('PD-996001', :ws_pd, 'ready', :a_field1);
select is(pg_temp.move('PD-996001', 'dispatched'), 'bill_missing', 'a product without a bill is not dispatched');
select is(pg_temp.move('PD-996001', 'in_progress'), 'bill_missing', 'nor started without dispatch');
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('PD-996001', 'INV-900', '900')), 'ok', 'the office enters the bill');
select is(pg_temp.move('PD-996001', 'dispatched'), 'ok', 'then it leaves');

select pg_temp.new_job('PD-996002', :ws_pd);
select is(pg_temp.m(:a_reception, 'mark_no_invoice', jsonb_build_object('job_id', pg_temp.job('PD-996002'), 'reason', 'Free sample')),
  'ok', 'the office marks another order "No invoice"');
select is(pg_temp.move('PD-996002', 'dispatched'), 'ok', 'and it leaves without a bill');

select pg_temp.new_job('PD-996003', :ws_pd, 'dispatched', :a_field1);
select is(pg_temp.move('PD-996003', 'in_progress'), 'ok', 'an order already out when the rule started keeps going');
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('PD-996003', 'INV-901', '100')), 'ok', 'and the office can still bill it');

select pg_temp.new_job('PD-996004', :ws_pd);
select is(pg_temp.move('PD-996004', 'cancelled'), 'ok', 'an order without a bill can still be cancelled');

select pg_temp.new_job('PD-996005', :ws_pd, 'dispatched');
select is(pg_temp.move('PD-996005', 'ready'), 'ok', 'an order comes back to Ready');
select is(pg_temp.move('PD-996005', 'dispatched'), 'bill_missing', 'and is checked again before it leaves again');

select pg_temp.new_job('LS-996001', :ws_ls, 'ready', :a_field1);
select is(pg_temp.move('LS-996001', 'dispatched'), 'ok', 'a service leaves without a bill');

-- ======================================================================== the field person and a product's bill
select is(pg_temp.read_as(:a_field1, format('select public.money_job_panel(%L)', pg_temp.job('PD-996001'))) -> 'totals' ->> 'balance_due',
  '900.00', 'the driver sees 900 to collect');
select is(pg_temp.read_as(:a_field1, format('select public.money_job_panel(%L)', pg_temp.job('PD-996001'))) -> 'can' ->> 'bill',
  'false', 'and is told no box may change it');
select is(pg_temp.read_as(:a_reception, format('select public.money_job_panel(%L)', pg_temp.job('PD-996001'))) -> 'can' ->> 'bill',
  'true', 'the office may');
select is(pg_temp.m(:a_field1, 'add_invoice_row', pg_temp.bill('PD-996001', 'INV-X', '10')), 'office_bills', 'the driver cannot add a bill by a direct request');
select is(pg_temp.m(:a_field1, 'mark_no_invoice', jsonb_build_object('job_id', pg_temp.job('PD-996003'), 'reason', 'x')), 'office_bills', 'nor mark "No invoice"');
select is(pg_temp.m(:a_field1, 'set_delivery_fee', jsonb_build_object('job_id', pg_temp.job('PD-996001'), 'is_customer_paying', true, 'amount', '5')),
  'office_bills', 'nor set a delivery fee');
select is(pg_temp.m(:a_field1, 'set_invoice_number', jsonb_build_object('row_id',
  pg_temp.first_row('PD-996001'), 'invoice_number', 'INV-Y')), 'office_bills', 'nor change the bill number');
select is(pg_temp.m(:a_field1, 'correct_invoice_row', jsonb_build_object('row_id',
  pg_temp.first_row('PD-996001'), 'direction', 'minus', 'amount', '100', 'reason', 'x')),
  'office_bills', 'nor lower the bill');
select is(pg_temp.billed('PD-996001'), 900.00::numeric, 'the bill is still 900');
select is(pg_temp.m(:b_owner, 'add_invoice_row', pg_temp.bill('PD-996001', 'INV-B', '10')), 'not_found', 'another company cannot bill it');
select is(pg_temp.move('PD-996001', 'in_progress'), 'ok', 'the order is on its way');
select is(pg_temp.m(:a_field1, 'complete_and_collect', pg_temp.collect('PD-996001', pg_temp.cash('900'),
  '{"invoice_number": "INV-Z", "invoice_amount": "1"}')), 'invoice_exists', 'the last step takes no second bill');

-- ======================================================================== a service: the person who did it bills it
select is(pg_temp.move('LS-996001', 'in_progress'), 'ok', 'the service has started');
select is(pg_temp.m(:a_field1, 'complete_and_collect', pg_temp.collect('LS-996001', '[]')), 'invoice_missing', 'a service is not completed without a bill');
select is(pg_temp.m(:a_field1, 'add_invoice_row', pg_temp.bill('LS-996001', 'S-1', '500')), 'ok', 'the person who did it enters the bill');
select is(pg_temp.m(:a_field1, 'correct_invoice_row', jsonb_build_object('row_id',
  pg_temp.first_row('LS-996001'), 'direction', 'minus', 'amount', '50', 'reason', 'Typed wrong')),
  'ok', 'and corrects their own bill, with a reason, before the order is completed');
select is(pg_temp.billed('LS-996001'), 450.00::numeric, 'the bill is now 450');
select is((select count(*) from public.invoice_rows where job_id = pg_temp.job('LS-996001')), 2::bigint, 'the first bill is still there, with a new line beside it');
select pg_temp.new_job('LS-996002', :ws_ls, 'in_progress', :a_field1);
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('LS-996002', 'S-2', '300')), 'ok', 'the office bills another service early');
select is(pg_temp.m(:a_field1, 'correct_invoice_row', jsonb_build_object('row_id',
  pg_temp.first_row('LS-996002'), 'direction', 'minus', 'amount', '50', 'reason', 'x')),
  'not_your_bill', 'the field person cannot change a bill the office entered');
select is(pg_temp.m(:a_field1, 'set_invoice_number', jsonb_build_object('row_id',
  pg_temp.first_row('LS-996002'), 'invoice_number', 'S-9')), 'not_your_bill', 'nor its number');
select is(pg_temp.m(:a_field1, 'complete_and_collect', pg_temp.collect('LS-996001', pg_temp.cash('450'))), 'ok', 'the service is paid and completed');
select is(pg_temp.m(:a_field1, 'correct_invoice_row', jsonb_build_object('row_id',
  pg_temp.first_row('LS-996001'), 'direction', 'minus', 'amount', '50', 'reason', 'x')),
  'not_allowed', 'after that the field person cannot change even their own bill');

-- ======================================================================== the customer pays less
select is(pg_temp.m(:a_field1, 'complete_and_collect', pg_temp.collect('PD-996001', pg_temp.cash('700'))), 'balance_due',
  'an order with money still due is not completed without a reason');
select is(pg_temp.m(:a_field1, 'complete_and_collect', pg_temp.collect('PD-996001', pg_temp.cash('700'), '{"short_reason": "  "}')), 'balance_due',
  'a blank reason is no reason');
select is(pg_temp.m(:a_field1, 'complete_and_collect', pg_temp.collect('PD-996001', pg_temp.cash('700'), '{"short_reason": "Had only 700"}')), 'ok',
  'with a reason it is');
select ok((select completed_at is not null from public.jobs where job_number = 'PD-996001'), 'the order is completed');
select is(pg_temp.billed('PD-996001'), 900.00::numeric, 'the bill is still 900');
select is(pg_temp.due('PD-996001'), 200.00::numeric, 'and 200 is still due');
create temp table bd as select pg_temp.read_as(:a_manager, format('select public.money_balance_due(%L)', :a_branch_parent)) as v;
select is((select x ->> 'balance' from bd, jsonb_array_elements(v -> 'due') x where x ->> 'job_number' = 'PD-996001'), '200.00', 'the list Balance due shows 200');
select is((select x ->> 'reason' from bd, jsonb_array_elements(v -> 'due') x where x ->> 'job_number' = 'PD-996001'), 'Had only 700', 'with its reason');
select ok((select v -> 'branches' @> jsonb_build_array(jsonb_build_object('id', (:a_branch_parent)::uuid)) and v ->> 'branch_id' = :a_branch_parent from bd),
  'the page is told which locations this person may choose');
select is(pg_temp.read_as(:a_manager, 'select public.money_balance_due(null)') ->> 'branch_id',
  (select v -> 'branches' -> 0 ->> 'id' from bd), 'with none chosen it opens on the first of them');
select is(pg_temp.read_as(:a_field2, 'select public.money_balance_due(null)'), null, 'a field person has no list at all');
select is(pg_temp.read_as(:a_field2, format('select public.money_balance_due(%L)', :a_branch_parent)), null, 'a field person cannot open the list');
select is(pg_temp.read_as(:b_owner, format('select public.money_balance_due(%L)', :a_branch_parent)), null, 'nor can another company');
select is(pg_temp.m(:a_reception, 'record_payment', jsonb_build_object('job_id', pg_temp.job('PD-996001'), 'kind', 'final', 'amount', '200',
  'payment_mode_id', pg_temp.mode('upi'))), 'ok', 'the office receives the 200 later');
select is((select count(*) from jsonb_array_elements(pg_temp.read_as(:a_manager, format('select public.money_balance_due(%L)', :a_branch_parent)) -> 'due') x
  where x ->> 'job_number' = 'PD-996001'), 0::bigint, 'and it leaves the list');

-- ======================================================================== tips stay apart
select pg_temp.new_job('PD-996006', :ws_pd, 'ready', :a_field1);
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('PD-996006', 'INV-906', '900')), 'ok', 'a bill of 900');
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, is_desk_collection,
                             collected_by_staff_id, business_date, request_key, created_by)
select tenant_id, branch_id, id, id, 'tip', pg_temp.mode('upi'), false, 50, true, :a_reception, current_date, gen_random_uuid(), :a_reception
from public.jobs where job_number = 'PD-996006';
select is(pg_temp.billed('PD-996006'), 900.00::numeric, 'a tip of 50 leaves sales at 900');
select is(pg_temp.due('PD-996006'), 900.00::numeric, 'and pays nothing of the bill');

-- ======================================================================== cancelled with an advance
select pg_temp.new_job('PD-996007', :ws_pd);
select is(pg_temp.m(:a_reception, 'record_payment', jsonb_build_object('job_id', pg_temp.job('PD-996007'), 'kind', 'advance', 'amount', '150',
  'payment_mode_id', pg_temp.mode('cash'))), 'ok', 'an advance of 150 is taken');
update public.jobs set cancelled_at = now(), cancel_reason = 'customer_cancelled', stage_id = (select id from public.workspace_stages where workspace_id = :ws_pd and tag = 'cancelled')
where job_number = 'PD-996007';
select is((select x ->> 'amount' from jsonb_array_elements(pg_temp.read_as(:a_manager, format('select public.money_balance_due(%L)', :a_branch_parent)) -> 'give_back') x
  where x ->> 'job_number' = 'PD-996007'), '150.00', 'Money to give back shows 150');
select is((select count(*) from public.notifications where event_key = 'money.give_back' and recipient_staff_id = :a_manager and record_id = pg_temp.job('PD-996007')),
  1::bigint, 'the branch manager is told once');
select is(pg_temp.m(:a_manager, 'record_payment', jsonb_build_object('job_id', pg_temp.job('PD-996007'), 'kind', 'refund', 'amount', '150',
  'payment_mode_id', pg_temp.mode('cash'), 'reason', 'Order cancelled')), 'ok', 'the refund is recorded');
select is((select count(*) from jsonb_array_elements(pg_temp.read_as(:a_manager, format('select public.money_balance_due(%L)', :a_branch_parent)) -> 'give_back') x
  where x ->> 'job_number' = 'PD-996007'), 0::bigint, 'and it leaves the list');

-- ======================================================================== lowering one's own bill has a floor
select pg_temp.new_job('LS-996003', :ws_ls, 'in_progress', :a_field1);
select is(pg_temp.m(:a_field1, 'add_invoice_row', pg_temp.bill('LS-996003', 'S-3', '500')), 'ok', 'a service is billed at 500');
select is(pg_temp.m(:a_field1, 'record_payment', jsonb_build_object('job_id', pg_temp.job('LS-996003'), 'kind', 'final', 'amount', '400',
  'payment_mode_id', pg_temp.mode('cash'))), 'ok', '400 is taken');
select is(pg_temp.m(:a_field1, 'correct_invoice_row', jsonb_build_object('row_id', pg_temp.first_row('LS-996003'), 'direction', 'minus',
  'amount', '101', 'reason', 'x')), 'below_paid', 'the bill cannot be lowered below what was taken');
select is(pg_temp.m(:a_field1, 'correct_invoice_row', jsonb_build_object('row_id', pg_temp.first_row('LS-996003'), 'direction', 'minus',
  'amount', '100', 'reason', 'Discount agreed')), 'ok', 'down to what was taken it can');
select is(pg_temp.m(:a_field2, 'correct_invoice_row', jsonb_build_object('row_id', pg_temp.first_row('LS-996003'), 'direction', 'minus',
  'amount', '1', 'reason', 'x')), 'not_found', 'a field person who is not on the order does not even see it');
select is(pg_temp.m(:a_reception, 'correct_invoice_row', jsonb_build_object('row_id', pg_temp.first_row('LS-996002'), 'direction', 'minus',
  'amount', '1', 'reason', 'x')), 'not_allowed', 'and the desk still needs the correction permission');
select is(pg_temp.read_as(:a_field1, format('select public.money_job_panel(%L)', pg_temp.job('LS-996003'))) -> 'can' ->> 'correct_own',
  'true', 'the panel offers their own bill');
select is(pg_temp.read_as(:a_field1, format('select public.money_job_panel(%L)', pg_temp.job('LS-996002'))) -> 'invoice_rows' -> 0 ->> 'is_mine',
  'false', 'and says which bill is not theirs');

-- ======================================================================== paying less: who may say so, and later
update public.workspaces set is_field_payment_allowed = false where id = :ws_ls;
select is(pg_temp.m(:a_field1, 'complete_and_collect', pg_temp.collect('LS-996002', '[]', '{"short_reason": "Will pay later"}')), 'not_allowed',
  'where only the desk takes payment, a field person cannot complete with money due');
update public.workspaces set is_field_payment_allowed = true where id = :ws_ls;
select is(pg_temp.m(:a_field1, 'complete_and_collect', pg_temp.collect('LS-996002', '[]', '{"short_reason": "Will pay tomorrow"}')), 'ok',
  'nothing paid at all is also "paid less", with a reason');
select is(pg_temp.m(:a_field1, 'record_payment', jsonb_build_object('job_id', pg_temp.job('LS-996002'), 'kind', 'final', 'amount', '300',
  'payment_mode_id', pg_temp.mode('cash'))), 'job_ended', 'the field person does not take the rest after completion');
select is(pg_temp.m(:a_reception, 'record_payment', jsonb_build_object('job_id', pg_temp.job('LS-996002'), 'kind', 'final', 'amount', '301',
  'payment_mode_id', pg_temp.mode('cash'))), 'more_than_due', 'the office takes no more than is due');
select is(pg_temp.m(:a_reception, 'record_payment', jsonb_build_object('job_id', pg_temp.job('LS-996002'), 'kind', 'final', 'amount', '100',
  'payment_mode_id', pg_temp.mode('cash'))), 'ok', 'a part of it is fine');
select is((select x ->> 'balance' from jsonb_array_elements(pg_temp.read_as(:a_manager, format('select public.money_balance_due(%L)', :a_branch_parent)) -> 'due') x
  where x ->> 'job_number' = 'LS-996002'), '200.00', 'and the list shows what is left');
select is(pg_temp.m(:a_reception, 'record_payment', jsonb_build_object('job_id', pg_temp.job('LS-996001'), 'kind', 'final', 'amount', '1',
  'payment_mode_id', pg_temp.mode('cash'))), 'job_ended', 'a paid order takes nothing more');
select throws_ok($$update public.short_payments set amount = 1$$, null, null, 'the record of a short payment never changes');
select throws_ok($$delete from public.short_payments$$, null, null, 'and is never deleted');

-- A correction after completion opens a balance too, both ways.
select is(pg_temp.m(:a_manager, 'correct_invoice_row', jsonb_build_object('row_id', pg_temp.first_row('LS-996001'), 'direction', 'plus',
  'amount', '30', 'reason', 'Part left out')), 'ok', 'the manager raises a completed bill');
select is((select x ->> 'balance' from jsonb_array_elements(pg_temp.read_as(:a_manager, format('select public.money_balance_due(%L)', :a_branch_parent)) -> 'due') x
  where x ->> 'job_number' = 'LS-996001'), '30.00', 'the 30 is due');
select is(pg_temp.m(:a_manager, 'correct_invoice_row', jsonb_build_object('row_id', pg_temp.first_row('LS-996001'), 'direction', 'minus',
  'amount', '80', 'reason', 'Wrong price')), 'ok', 'then lowers it');
select is((select x ->> 'amount' from jsonb_array_elements(pg_temp.read_as(:a_manager, format('select public.money_balance_due(%L)', :a_branch_parent)) -> 'give_back') x
  where x ->> 'job_number' = 'LS-996001'), '50.00', 'and 50 goes back to the customer');

-- An order cancelled with nothing taken tells nobody.
select pg_temp.new_job('PD-996008', :ws_pd);
update public.jobs set cancelled_at = now(), cancel_reason = 'customer_cancelled',
  stage_id = (select id from public.workspace_stages where workspace_id = :ws_pd and tag = 'cancelled') where job_number = 'PD-996008';
select is((select count(*) from public.notifications where event_key = 'money.give_back' and record_id = pg_temp.job('PD-996008')), 0::bigint,
  'a cancelled order with no money taken sends no notice');

-- ======================================================================== driver pay follows the bill
create function pg_temp.pay_line(p_number text, p_rules jsonb) returns uuid
language sql as $$
  insert into public.driver_payouts (tenant_id, branch_id, line_kind, external_driver_id, job_id, calculated_amount, calculation, business_date, request_key)
  select j.tenant_id, j.branch_id, 'payout', 'd1f10000-0000-4000-8000-000000000001', j.id, (c.v ->> 'amount')::numeric,
         c.v || jsonb_build_object('rules', p_rules, 'profile_name', 'Test'), current_date, gen_random_uuid()
  from public.jobs j, lateral (select app.driver_pay_math(p_rules, 4.2, t.invoice_amount, t.delivery_fee_amount) as v
                               from app.money_bill_totals(j.tenant_id, j.id) t) c
  where j.job_number = p_number
  returning id
$$;
create function pg_temp.line(p_number text) returns public.driver_payouts
language sql as $$ select d.* from public.driver_payouts d where d.job_id = pg_temp.job(p_number) and d.line_kind = 'payout' $$;
\set rules '''[{"rule_type":"order_value_band","from_value":0,"percent":10},{"rule_type":"delivery_fee_share","percent":50}]'''
select pg_temp.new_job('PD-996009', :ws_pd, 'dispatched');
select pg_temp.pay_line('PD-996009', :rules);
select is((pg_temp.line('PD-996009')).payout_amount, 0::numeric, 'an order already out without a bill pays the driver nothing yet');
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('PD-996009', 'INV-909', '1000')), 'ok', 'the office adds the bill of 1,000');
select is((pg_temp.line('PD-996009')).payout_amount, 100.00::numeric, 'the pay is worked out again: 100');
select is(pg_temp.m(:a_reception, 'set_delivery_fee', jsonb_build_object('job_id', pg_temp.job('PD-996009'), 'is_customer_paying', true, 'amount', '60')),
  'ok', 'and a delivery fee of 60');
select is((pg_temp.line('PD-996009')).payout_amount, 130.00::numeric, 'adds half of it: 130');
select is((pg_temp.line('PD-996009')).calculation #>> '{earlier,0,amount}', '100.00', 'the figure before is kept');
select is(jsonb_array_length((pg_temp.line('PD-996009')).calculation -> 'earlier'), 2, 'with the one before that');
select is((pg_temp.line('PD-996009')).calculation ->> 'distance_km', '4.2', 'the distance stays as it was');
select throws_ok(format('update public.driver_payouts set calculated_amount = 5 where id = %L', (pg_temp.line('PD-996009')).id), '42501', null,
  'nobody changes the calculation by hand');
update public.driver_payouts set override_amount = 90, override_reason = 'Agreed' where id = (pg_temp.line('PD-996009')).id;
select is(pg_temp.m(:a_manager, 'correct_invoice_row', jsonb_build_object('row_id', pg_temp.first_row('PD-996009'), 'direction', 'minus',
  'amount', '500', 'reason', 'One item returned')), 'ok', 'the bill is corrected to 500');
select is((pg_temp.line('PD-996009')).payout_amount, 90.00::numeric, 'an amount set by hand stays');
select is((pg_temp.line('PD-996009')).calculated_amount, 80.00::numeric, 'beside the new calculation');
update public.driver_payouts set status = 'approved', approved_at = now(), approved_by = :a_manager where id = (pg_temp.line('PD-996009')).id;
select is(pg_temp.m(:a_manager, 'correct_invoice_row', jsonb_build_object('row_id', pg_temp.first_row('PD-996009'), 'direction', 'plus',
  'amount', '200', 'reason', 'Item kept')), 'ok', 'the bill changes again after the pay is approved');
select is((pg_temp.line('PD-996009')).calculated_amount, 80.00::numeric, 'an approved line does not move');

-- ======================================================================== fees, surcharges and trips (review of 26 Dec 2026)
create function pg_temp.o(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    perform public.offers_action(v_session, '198.51.100.98'::inet, p_action, jsonb_build_object('request_key', gen_random_uuid()) || p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    perform app.set_visitor_ip(null);
    return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state || ' ' || sqlerrm end;
  end;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return 'ok';
end;
$$;
create function pg_temp.fee(p_number text, p_amount text) returns jsonb
language sql as $$ select jsonb_build_object('job_id', pg_temp.job(p_number), 'is_customer_paying', p_amount is not null, 'amount', p_amount, 'reason', 'Changed') $$;
create function pg_temp.surcharge(p_number text, p_amount numeric, p_by uuid) returns void
language sql as $$
  insert into public.urgent_surcharges (tenant_id, branch_id, job_id, bill_id, is_urgent, amount, business_date, request_key, created_at, created_by)
  select j.tenant_id, j.branch_id, j.id, coalesce(j.trip_id, j.id), true, p_amount, app.tenant_today(j.tenant_id), gen_random_uuid(), clock_timestamp(), p_by
  from public.jobs j where j.job_number = p_number
$$;
-- One trip with a product and a service, the same person on both.
select pg_temp.new_job('PD-996020', :ws_pd, 'ready', :a_field1);
select pg_temp.new_job('LS-996020', :ws_ls, 'ready', :a_field1);
insert into public.trips (id, tenant_id, branch_id) select md5('TR-996020')::uuid, tenant_id, branch_id from public.jobs where job_number = 'PD-996020';
update public.jobs set trip_id = md5('TR-996020')::uuid where job_number in ('PD-996020', 'LS-996020');
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('PD-996020', 'INV-920', '500')), 'ok', 'a trip: the office bills the product at 500');
select is(pg_temp.m(:a_reception, 'set_delivery_fee', pg_temp.fee('PD-996020', '80')), 'ok', 'with a delivery fee of 80');
select is(pg_temp.m(:a_field1, 'set_delivery_fee', pg_temp.fee('LS-996020', null)), 'office_bills', 'the driver cannot take the fee off by asking for the service of the trip');
select is(pg_temp.read_as(:a_field1, format('select public.money_job_panel(%L)', pg_temp.job('LS-996020'))) -> 'can' ->> 'fee', 'false', 'and the page does not offer it');
select is(pg_temp.due('PD-996020'), 580.00::numeric, '580 is still due');
select pg_temp.new_job('LS-996021', :ws_ls, 'in_progress', :a_field1);
select is(pg_temp.read_as(:a_field1, format('select public.money_job_panel(%L)', pg_temp.job('LS-996021'))) -> 'can' ->> 'fee', 'true', 'on a service without a fee the person doing it may set one');
select is(pg_temp.m(:a_reception, 'set_delivery_fee', pg_temp.fee('LS-996021', '80')), 'ok', 'the office sets it first');
select is(pg_temp.m(:a_field1, 'set_delivery_fee', pg_temp.fee('LS-996021', '10')), 'not_your_bill', 'then the person doing the service cannot lower it');
select is(pg_temp.read_as(:a_field1, format('select public.money_job_panel(%L)', pg_temp.job('LS-996021'))) -> 'can' ->> 'fee', 'false', 'and is not offered it');
select pg_temp.new_job('LS-996022', :ws_ls, 'in_progress', :a_field1);
select is(pg_temp.m(:a_field1, 'set_delivery_fee', pg_temp.fee('LS-996022', '40')), 'ok', 'a fee they typed themselves');
select is(pg_temp.m(:a_field1, 'set_delivery_fee', pg_temp.fee('LS-996022', '30')), 'ok', 'they may put right');
select is(pg_temp.due('LS-996022'), 30.00::numeric, 'and the bill then carries 30');

select pg_temp.new_job('PD-996023', :ws_pd, 'ready', :a_field1);
select pg_temp.surcharge('PD-996023', 100, :a_reception);
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('PD-996023', 'INV-923', '900')), 'ok', 'an urgent product: 900 and a surcharge of 100');
select is(pg_temp.move('PD-996023', 'dispatched'), 'ok', 'it leaves');
select is(pg_temp.o(:a_field1, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('PD-996023'), 'is_urgent', false, 'reason', 'x')), 'office_bills',
  'the driver cannot take the surcharge off');
select is(pg_temp.due('PD-996023'), 1000.00::numeric, '1,000 is still due');
select is(pg_temp.o(:a_reception, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('PD-996023'), 'is_urgent', false, 'reason', 'Not urgent')), 'ok', 'the office can');
select pg_temp.new_job('LS-996023', :ws_ls, 'in_progress', :a_field1);
select pg_temp.surcharge('LS-996023', 100, :a_reception);
select is(pg_temp.o(:a_field1, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-996023'), 'is_urgent', false, 'reason', 'x')), 'not_your_bill',
  'on a service only the one who added it, or the office');

-- More taken in advance than the bill came to.
select pg_temp.new_job('PD-996024', :ws_pd, 'ready', :a_field1);
select is(pg_temp.m(:a_reception, 'record_payment', jsonb_build_object('job_id', pg_temp.job('PD-996024'), 'kind', 'advance', 'amount', '500',
  'payment_mode_id', pg_temp.mode('cash'))), 'ok', 'an advance of 500 before the bill is known');
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('PD-996024', 'INV-924', '300')), 'ok', 'the bill comes to 300');
select is(pg_temp.m(:a_field1, 'complete_and_collect', pg_temp.collect('PD-996024', '[]')), 'ok', 'the order is completed');
select is((select x ->> 'amount' from jsonb_array_elements(pg_temp.read_as(:a_manager, format('select public.money_balance_due(%L)', :a_branch_parent)) -> 'give_back') x
  where x ->> 'job_number' = 'PD-996024'), '200.00', 'the 200 too much stands on Money to give back');

-- Who hears of money to give back.
select is((select count(*) from public.notifications where event_key = 'money.give_back' and recipient_staff_id = :a_cashier and record_id = pg_temp.job('PD-996007')),
  1::bigint, 'the people who close the day are told of the cancelled order too');
update public.branches set in_charge_staff_id = :a_reception, is_in_charge_day_closer = true where id = :a_branch_child;
select ok(:a_reception::uuid in (select app.money_closing_staff(:tenant_a, :a_branch_child)), 'a person in charge who closes the day of a sub-location is one of them');
select ok(:a_reception::uuid not in (select app.money_closing_staff(:tenant_a, :a_branch_parent)), 'there only');

-- The list is for those who may record payments for the location, or see all its cash (DL-5706).
select is(pg_temp.read_as(:a_verifier, format('select public.money_balance_due(%L)', :a_branch_parent)), null, 'someone who only checks orders has no such list');
select is(pg_temp.read_as(:a_verifier, format('select public.money_bills_to_check(%L)', :a_branch_parent)), null, 'nor "Bills to check"');

-- One order of a trip is cancelled: the driver's pay follows the smaller bill.
select pg_temp.new_job('PD-996026', :ws_pd, 'ready');
select pg_temp.new_job('PD-996027', :ws_pd, 'ready');
insert into public.trips (id, tenant_id, branch_id) select md5('TR-996026')::uuid, tenant_id, branch_id from public.jobs where job_number = 'PD-996026';
update public.jobs set trip_id = md5('TR-996026')::uuid where job_number in ('PD-996026', 'PD-996027');
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('PD-996026', 'INV-926', '1000')), 'ok', 'a trip with 1,000');
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('PD-996027', 'INV-927', '600')), 'ok', 'and 600');
insert into public.driver_payouts (tenant_id, branch_id, line_kind, external_driver_id, trip_id, calculated_amount, calculation, business_date, request_key)
select j.tenant_id, j.branch_id, 'payout', 'd1f10000-0000-4000-8000-000000000001', j.trip_id, (c.v ->> 'amount')::numeric,
       c.v || jsonb_build_object('rules', (:rules)::jsonb, 'profile_name', 'Test'), current_date, gen_random_uuid()
from public.jobs j, lateral (select app.driver_pay_math((:rules)::jsonb, 4.2, 1600, 0) as v) c where j.job_number = 'PD-996026';
update public.jobs set cancelled_at = now(), cancel_reason = 'customer_cancelled',
  stage_id = (select id from public.workspace_stages where workspace_id = :ws_pd and tag = 'cancelled') where job_number = 'PD-996027';
select is((select d.payout_amount from public.driver_payouts d join public.jobs j on j.trip_id = d.trip_id where j.job_number = 'PD-996026'), 100.00::numeric,
  'after the 600 is cancelled the pay is worked out on 1,000');

-- ======================================================================== second review of 26 Dec 2026
create function pg_temp.pay(p_number text, p_kind text, p_amount text, p_mode text default 'cash') returns jsonb
language sql as $$ select jsonb_build_object('job_id', pg_temp.job(p_number), 'kind', p_kind, 'amount', p_amount, 'payment_mode_id', pg_temp.mode(p_mode),
                                             'reason', case when p_kind = 'refund' then 'Given back' end) $$;
create function pg_temp.lower_bill(p_number text, p_amount text) returns jsonb
language sql as $$ select jsonb_build_object('row_id', pg_temp.first_row(p_number), 'direction', 'minus', 'amount', p_amount, 'reason', 'Wrong price') $$;
create function pg_temp.back(p_number text) returns jsonb
language sql as $$ select x from jsonb_array_elements(pg_temp.read_as('d1c00000-0000-4000-8000-000000000002',
  'select public.money_balance_due(''d1b00000-0000-4000-8000-000000000001'')') -> 'give_back') x where x ->> 'job_number' = p_number $$;
create function pg_temp.cancel(p_number text) returns void
language sql as $$ update public.jobs j set cancelled_at = now(), cancel_reason = 'customer_cancelled',
  stage_id = (select s.id from public.workspace_stages s where s.workspace_id = j.workspace_id and s.tag = 'cancelled') where job_number = p_number $$;

-- Money goes back to a customer only through the office.
select pg_temp.new_job('LS-996030', :ws_ls, 'in_progress', :a_field1);
select is(pg_temp.m(:a_field1, 'record_payment', pg_temp.pay('LS-996030', 'advance', '300')), 'ok', 'a field person takes 300 in advance');
select is(pg_temp.m(:a_field1, 'record_payment', pg_temp.pay('LS-996030', 'refund', '300')), 'office_refunds', 'and cannot record that they gave it back');
select is(pg_temp.read_as(:a_field1, format('select public.money_job_panel(%L)', pg_temp.job('LS-996030'))) -> 'can' ->> 'refund', 'false', 'the page does not offer it');
select is(pg_temp.read_as(:a_reception, format('select public.money_job_panel(%L)', pg_temp.job('LS-996030'))) -> 'can' ->> 'refund', 'true', 'the office is offered it');
select is(pg_temp.read_as(:a_reception, format('select public.money_job_panel(%L)', pg_temp.job('LS-996030'))) ->> 'money_back', '300.00', 'with how much may go back');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-996030', 'refund', '300')), 'ok', 'the office records it');

-- A fee or surcharge of their own goes no lower than what is paid.
select pg_temp.new_job('LS-996031', :ws_ls, 'in_progress', :a_field1);
select is(pg_temp.m(:a_field1, 'add_invoice_row', pg_temp.bill('LS-996031', 'S-31', '500')), 'ok', 'a service of 500');
select is(pg_temp.m(:a_field1, 'set_delivery_fee', pg_temp.fee('LS-996031', '80')), 'ok', 'with a fee of 80 they typed');
select is(pg_temp.m(:a_field1, 'record_payment', pg_temp.pay('LS-996031', 'final', '560')), 'ok', '560 is paid');
select is(pg_temp.m(:a_field1, 'set_delivery_fee', pg_temp.fee('LS-996031', '59')), 'below_paid', 'the fee cannot go below what is paid');
select is(pg_temp.m(:a_field1, 'set_delivery_fee', pg_temp.fee('LS-996031', null)), 'below_paid', 'nor come off');
select is(pg_temp.m(:a_field1, 'set_delivery_fee', pg_temp.fee('LS-996031', '60')), 'ok', 'down to what is paid it can');
select is(pg_temp.m(:a_reception, 'set_delivery_fee', pg_temp.fee('LS-996031', '50')), 'ok', 'and the office may go further');
select pg_temp.new_job('LS-996032', :ws_ls, 'in_progress', :a_field1);
select pg_temp.surcharge('LS-996032', 100, :a_field1);
select is(pg_temp.m(:a_field1, 'add_invoice_row', pg_temp.bill('LS-996032', 'S-32', '500')), 'ok', 'a service of 500 with a surcharge of 100 of their own');
select is(pg_temp.m(:a_field1, 'record_payment', pg_temp.pay('LS-996032', 'final', '501')), 'ok', '501 is paid');
select is(pg_temp.o(:a_field1, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-996032'), 'is_urgent', false, 'reason', 'x')), 'below_paid',
  'the surcharge does not come off below what is paid');
select is(pg_temp.o(:a_reception, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-996032'), 'is_urgent', false, 'reason', 'Not urgent')), 'ok', 'the office takes it off');
select is(pg_temp.m(:a_field1, 'complete_and_collect', pg_temp.collect('LS-996032', '[]')), 'ok', 'the service is completed');
select is(pg_temp.back('LS-996032') ->> 'amount', '1.00', 'the 1 paid too much stands on Money to give back');

-- Putting a surcharge on a product is for the office too, once someone is out with it.
update public.compensation_settings set urgent_surcharge_amount = 100 where tenant_id = :tenant_a and workspace_id in (:ws_pd, :ws_ls);
select pg_temp.new_job('PD-996033', :ws_pd, 'dispatched', :a_field1);
select is(pg_temp.o(:a_field1, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('PD-996033'), 'is_urgent', true)), 'office_bills', 'the driver cannot put a surcharge on the customer''s bill');
select is(pg_temp.o(:a_reception, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('PD-996033'), 'is_urgent', true)), 'ok', 'the office can');
select pg_temp.new_job('LS-996033', :ws_ls, 'in_progress', :a_field1);
select is(pg_temp.o(:a_field1, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-996033'), 'is_urgent', true)), 'ok', 'on a service the person doing it can');
update public.compensation_settings set urgent_surcharge_amount = 0 where tenant_id = :tenant_a and workspace_id = :ws_pd;
select pg_temp.new_job('PD-996034', :ws_pd, 'dispatched', :a_field1);
select is(pg_temp.o(:a_field1, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('PD-996034'), 'is_urgent', true)), 'ok', 'where urgent costs nothing the driver may still say it is urgent');

-- What was never paid in money does not go back as money.
do $$ declare v_session uuid; begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  perform public.pay_later_action(v_session, '198.51.100.94'::inet, 'save_settings', '{"is_on": true, "default_limit": "100000"}');
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
end $$;
select pg_temp.new_job('LS-996035', :ws_ls, 'in_progress', :a_field1);
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('LS-996035', 'S-35', '400')), 'ok', 'a service of 400');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-996035', 'final', '300')), 'ok', '300 in cash');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-996035', 'final', '100', 'pay_later')), 'ok', 'and 100 on Pay Later');
select is(pg_temp.m(:a_field1, 'complete_and_collect', pg_temp.collect('LS-996035', '[]')), 'ok', 'it is completed');
select is(pg_temp.m(:a_manager, 'correct_invoice_row', pg_temp.lower_bill('LS-996035', '150')), 'ok', 'the bill comes down by 150');
select is(pg_temp.back('LS-996035') ->> 'amount', '50.00', 'only 50 goes back as money');
select is(pg_temp.back('LS-996035') ->> 'other', '100.00', 'the 100 was never paid in money');
select is((select x - 'id' from jsonb_array_elements(app.money_day_checklist(:tenant_a, :a_branch_parent, app.tenant_today(:tenant_a)) -> 'give_back') x
  where x ->> 'job_number' = 'LS-996035'), '{"job_number": "LS-996035", "amount": 50.00, "other": 100.00}'::jsonb, 'the day-end page says the same');
select is(pg_temp.read_as(:a_reception, format('select public.money_job_panel(%L)', pg_temp.job('LS-996035'))) ->> 'money_back', '50.00', 'and so does the order');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-996035', 'refund', '51')), 'pay_later_refund_first', 'cash is not given back for what is still owed on Pay Later');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-996035', 'refund', '50')), 'ok', 'the 50 is given back');
select is(pg_temp.back('LS-996035') ->> 'amount', '0.00', 'then no money is left to give back');
select is(pg_temp.back('LS-996035') ->> 'other', '100.00', 'but the Pay Later payment still has to be put right');
select is(pg_temp.m(:a_manager, 'correct_payment', jsonb_build_object('payment_id',
  (select p.id from public.payments p where p.job_id = pg_temp.job('LS-996035') and p.payment_mode_id = pg_temp.mode('pay_later')),
  'direction', 'minus', 'amount', '100', 'reason', 'Bill lowered')), 'ok', 'the manager corrects it');
select is(pg_temp.back('LS-996035'), null, 'and the order leaves the list');

-- The list says who left money due.
select pg_temp.new_job('LS-996036', :ws_ls, 'in_progress', :a_field1);
select is(pg_temp.m(:a_field1, 'add_invoice_row', pg_temp.bill('LS-996036', 'S-36', '90')), 'ok', 'a service of 90');
select is(pg_temp.m(:a_field1, 'complete_and_collect', pg_temp.collect('LS-996036', '[]', '{"short_reason": "No change"}')), 'ok', 'nothing is paid');
select is((select x ->> 'by' from jsonb_array_elements(pg_temp.read_as(:a_manager, format('select public.money_balance_due(%L)', :a_branch_parent)) -> 'due') x
  where x ->> 'job_number' = 'LS-996036'), (select full_name from public.staff_profiles where id = :a_field1), 'Balance due names the person who recorded it');

-- On hold and back.
insert into public.workspace_stages (tenant_id, workspace_id, name, tag, sort_order) values (:tenant_a, :ws_pd, 'On hold', 'on_hold', 15);
-- As the stage move of the screens does: the step is written down, then made.
create function pg_temp.hold(p_number text) returns text
language sql as $$
  insert into public.job_stage_history (tenant_id, branch_id, job_id, event, from_stage_id, to_stage_id, created_at)
  select j.tenant_id, j.branch_id, j.id, 'moved', j.stage_id, (select s.id from public.workspace_stages s where s.workspace_id = j.workspace_id and s.tag = 'on_hold'), now()
  from public.jobs j where j.job_number = p_number;
  select pg_temp.move(p_number, 'on_hold')
$$;
select pg_temp.new_job('PD-996037', :ws_pd, 'dispatched', :a_field1);
select is(pg_temp.hold('PD-996037'), 'ok', 'an order already out without a bill is put on hold');
select is(pg_temp.move('PD-996037', 'dispatched'), 'ok', 'and goes on without being stopped');
select pg_temp.new_job('PD-996038', :ws_pd, 'ready', :a_field1);
select is(pg_temp.hold('PD-996038'), 'ok', 'one not out yet is put on hold');
select is(pg_temp.move('PD-996038', 'dispatched'), 'bill_missing', 'and is still stopped without a bill');

-- A trip: nobody is told to give money back while another order of it is still open.
select pg_temp.new_job('PD-996039', :ws_pd, 'ready');
select pg_temp.new_job('PD-996040', :ws_pd, 'ready');
insert into public.trips (id, tenant_id, branch_id) select md5('TR-996039')::uuid, tenant_id, branch_id from public.jobs where job_number = 'PD-996039';
update public.jobs set trip_id = md5('TR-996039')::uuid where job_number in ('PD-996039', 'PD-996040');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('PD-996039', 'advance', '70')), 'ok', 'an advance of 70 on a trip of two orders');
select pg_temp.cancel('PD-996039');
select is((select count(*) from public.notifications where event_key = 'money.give_back' and record_id = pg_temp.job('PD-996039')), 0::bigint, 'the first is cancelled: the other may still use the 70');
select is(pg_temp.back('PD-996039'), null, 'so it is not on the list');
select pg_temp.cancel('PD-996040');
select is((select params ->> 'amount' from public.notifications where event_key = 'money.give_back' and recipient_staff_id = :a_manager and record_id = pg_temp.job('PD-996040')),
  '70.00', 'the second is cancelled: now they are told');

-- Money switched off for a person at a location.
select isnt(pg_temp.read_as(:a_manager, format('select public.money_bills_to_check(%L)', :a_branch_parent)), null, 'a manager opens "Bills to check"');
select pg_temp.login_as(:a_reception);
select ok((select app.money_is_office(j) from public.jobs j where job_number = 'PD-996038'), 'the desk is the office here');
insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area)
values (:tenant_a, :a_manager, :a_branch_parent, 'money'), (:tenant_a, :a_reception, :a_branch_parent, 'money');
select ok((select not app.money_is_office(j) from public.jobs j where job_number = 'PD-996038'), 'with Money off at the location it is not');
select is(pg_temp.read_as(:a_manager, format('select public.money_balance_due(%L)', :a_branch_parent)), null, 'the manager then has no Balance due there');
select is(pg_temp.read_as(:a_manager, format('select public.money_bills_to_check(%L)', :a_branch_parent)), null, 'nor "Bills to check"');
delete from public.staff_module_exclusions where area = 'money' and staff_id in (:a_manager, :a_reception);

-- ======================================================================== third review of 26 Dec 2026
-- A fee the office set stays the office's, also after a voucher took it off and put it back in somebody else's name.
select pg_temp.new_job('LS-996050', :ws_ls, 'in_progress', :a_field1);
select is(pg_temp.m(:a_reception, 'set_delivery_fee', pg_temp.fee('LS-996050', '80')), 'ok', 'the office sets a fee of 80');
insert into public.delivery_fees (tenant_id, branch_id, job_id, bill_id, is_customer_paying, amount, reason, business_date, request_key, created_at, created_by)
select tenant_id, branch_id, id, id, x.amount > 0, x.amount, 'Free delivery voucher', app.tenant_today(tenant_id), gen_random_uuid(), clock_timestamp() + x.after, :a_field1
from public.jobs, (values (0, interval '1 second'), (80, interval '2 seconds')) x(amount, after) where job_number = 'LS-996050';
select is(pg_temp.m(:a_field1, 'set_delivery_fee', pg_temp.fee('LS-996050', '1')), 'not_your_bill', 'after a voucher was used and removed it is still not theirs to lower');
select is(pg_temp.read_as(:a_field1, format('select public.money_job_panel(%L)', pg_temp.job('LS-996050'))) -> 'can' ->> 'fee', 'false', 'nor offered');

-- A person who takes the order, and is not out with it, may still say it is urgent.
update public.role_permissions set scope = 'own' where permission_key = 'money.record_payment'
  and role_id = (select role_id from public.staff_profiles where id = :a_reception);
update public.compensation_settings set urgent_surcharge_amount = 100 where tenant_id = :tenant_a and workspace_id = :ws_pd;
select pg_temp.new_job('PD-996051', :ws_pd, 'ready', :a_field1);
select pg_temp.login_as(:a_reception);
select ok((select not app.money_is_office(j) from public.jobs j where job_number = 'PD-996051'), 'someone who only takes orders is not the office');
select is(pg_temp.o(:a_reception, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('PD-996051'), 'is_urgent', true)), 'ok', 'they can still mark the order urgent');
update public.role_permissions set scope = 'full' where permission_key = 'money.record_payment'
  and role_id = (select role_id from public.staff_profiles where id = :a_reception);

-- Pay Later that was written off was never paid; Pay Later that was paid off is money.
create function pg_temp.pl(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_session uuid; v_hint text;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    perform public.pay_later_action(v_session, '198.51.100.94'::inet, p_action,
      jsonb_build_object('customer_id', 'd1d00000-0000-4000-8000-000000000001', 'branch_id', 'd1b00000-0000-4000-8000-000000000001',
                         'payment_mode_id', pg_temp.mode('cash'), 'request_key', gen_random_uuid()) || p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
    perform set_config('role', 'none', true);
    return coalesce(nullif(v_hint, ''), sqlerrm);
  end;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return 'ok';
end;
$$;
-- All of this happens in one moment: each step is put a second after the one before.
create function pg_temp.later(p_seconds integer) returns void
language plpgsql as $$
begin
  set local session_replication_role = replica;
  update public.wallet_entries set created_at = now() + make_interval(secs => p_seconds) where created_at = now();
  set local session_replication_role = origin;
end;
$$;
select pg_temp.later(-101);
select is(pg_temp.pl(:a_reception, 'record_settlement', '{"amount": "100"}'), 'ok', 'the customer pays what they owed from before');
select pg_temp.later(-100);
select is((select pay_later_balance_amount from public.wallets where customer_id = 'd1d00000-0000-4000-8000-000000000001'), 0.00::numeric, 'the customer owes nothing');
select pg_temp.new_job('LS-996052', :ws_ls, 'in_progress', :a_field1);
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('LS-996052', 'S-52', '200')), 'ok', 'a service of 200');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-996052', 'final', '100')), 'ok', '100 in cash');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-996052', 'final', '100', 'pay_later')), 'ok', '100 on Pay Later');
select is(pg_temp.m(:a_field1, 'complete_and_collect', pg_temp.collect('LS-996052', '[]')), 'ok', 'completed');
select pg_temp.later(1);
select is(pg_temp.pl(:a_owner, 'write_off', '{"amount": "100", "reason": "Will not pay"}'), 'ok', 'the Owner writes the 100 off');
select pg_temp.later(2);
select is(pg_temp.m(:a_manager, 'correct_invoice_row', pg_temp.lower_bill('LS-996052', '50')), 'ok', 'the bill comes down by 50');
select is(pg_temp.back('LS-996052'), null, 'nothing goes back: the customer paid only 100 of the 150');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-996052', 'refund', '50')), 'pay_later_refund_first', 'and no cash can be given back');
select is(pg_temp.m(:a_manager, 'correct_invoice_row', pg_temp.lower_bill('LS-996052', '60')), 'ok', 'down by another 60');
select is(pg_temp.back('LS-996052') ->> 'amount', '10.00', 'now 10 of the cash goes back');
select is(pg_temp.back('LS-996052') ->> 'other', '0.00', 'and there is no payment to correct');

select pg_temp.new_job('LS-996053', :ws_ls, 'in_progress', :a_field1);
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('LS-996053', 'S-53', '100')), 'ok', 'the next service of 100');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-996053', 'final', '100', 'pay_later')), 'ok', 'all on Pay Later');
select is(pg_temp.m(:a_field1, 'complete_and_collect', pg_temp.collect('LS-996053', '[]')), 'ok', 'completed');
select pg_temp.later(3);
select is(pg_temp.pl(:a_reception, 'record_settlement', '{"amount": "60"}'), 'ok', 'the customer pays 60 of it off');
select pg_temp.later(4);
select is(pg_temp.m(:a_manager, 'correct_invoice_row', pg_temp.lower_bill('LS-996053', '70')), 'ok', 'the bill comes down by 70');
select is(pg_temp.back('LS-996053') ->> 'amount', '30.00', '30 was paid too much, whatever was written off before');
select is(pg_temp.back('LS-996053') ->> 'other', '40.00', 'and 40 is still owed on Pay Later, to be corrected');

-- ======================================================================== fourth review of 26 Dec 2026
-- What was written off goes back in no way: not by cancelling, not by a correction, not as points.
create function pg_temp.owes() returns numeric
language sql as $$ select pay_later_balance_amount from public.wallets where customer_id = 'd1d00000-0000-4000-8000-000000000001' $$;
create function pg_temp.fix(p_number text, p_mode text, p_direction text, p_amount text, p_new_mode text default null) returns jsonb
language sql as $$
  select jsonb_strip_nulls(jsonb_build_object('direction', p_direction, 'amount', p_amount, 'reason', 'Wrong amount', 'payment_mode_id', pg_temp.mode(p_new_mode),
    'payment_id', (select id from public.payments where job_id = pg_temp.job(p_number) and kind = 'final' and payment_mode_id = pg_temp.mode(p_mode)
                   order by created_at, id limit 1)))
$$;
select is(pg_temp.pl(:a_reception, 'record_settlement', '{"amount": "40"}'), 'ok', 'the customer pays the last 40');
select pg_temp.later(5);
select is(pg_temp.owes(), 0.00::numeric, 'and owes nothing');

select pg_temp.new_job('LS-996060', :ws_ls, 'in_progress', :a_field1);
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('LS-996060', 'S-60', '100')), 'ok', 'a service of 100');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-996060', 'final', '100', 'pay_later')), 'ok', 'all on Pay Later');
select pg_temp.later(6);
select is(pg_temp.pl(:a_owner, 'write_off', '{"amount": "100", "reason": "Will not pay"}'), 'ok', 'the Owner writes it off');
select pg_temp.later(7);
select pg_temp.new_job('LS-996061', :ws_ls, 'in_progress', :a_field1);
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('LS-996061', 'S-61', '100')), 'ok', 'another service of 100');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-996061', 'final', '100', 'pay_later')), 'ok', 'also on Pay Later');
select pg_temp.later(8);
select is(pg_temp.owes(), 100.00::numeric, 'the customer owes that 100');
select is(pg_temp.m(:a_manager, 'correct_payment', pg_temp.fix('LS-996060', 'pay_later', 'minus', '60')), 'pay_later_written_off', 'a correction cannot take back what was written off');
select pg_temp.cancel('LS-996060');
select is(pg_temp.owes(), 100.00::numeric, 'cancelling the order that was written off does not touch what is owed for the other one');
select is(pg_temp.back('LS-996060'), null, 'and nothing goes back for it');
select pg_temp.cancel('LS-996061');
select is(pg_temp.owes(), 0.00::numeric, 'cancelling the other one takes its own 100 off');

-- Half written off, half owed: the bill comes down by less than what was written off.
select pg_temp.new_job('LS-996062', :ws_ls, 'in_progress', :a_field1);
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('LS-996062', 'S-62', '200')), 'ok', 'a service of 200');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-996062', 'final', '200', 'pay_later')), 'ok', 'all on Pay Later');
select is(pg_temp.m(:a_field1, 'complete_and_collect', pg_temp.collect('LS-996062', '[]')), 'ok', 'completed');
select pg_temp.later(9);
select is(pg_temp.pl(:a_owner, 'write_off', '{"amount": "100", "reason": "Will not pay"}'), 'ok', 'half is written off');
select pg_temp.later(10);
select is(pg_temp.m(:a_manager, 'correct_invoice_row', pg_temp.lower_bill('LS-996062', '50')), 'ok', 'the bill comes down by 50');
select is(pg_temp.back('LS-996062'), null, 'the 100 still owed is within the bill of 150: nothing goes back');
select is(pg_temp.m(:a_manager, 'correct_invoice_row', pg_temp.lower_bill('LS-996062', '70')), 'ok', 'down by another 70');
select is(pg_temp.back('LS-996062') ->> 'other', '20.00', 'now 20 of what is owed is too much, to be corrected');
select is(pg_temp.back('LS-996062') ->> 'amount', '0.00', 'and no money goes back');
select is(pg_temp.m(:a_manager, 'correct_payment', pg_temp.fix('LS-996062', 'pay_later', 'minus', '20')), 'ok', 'the correction is taken');
select is(pg_temp.back('LS-996062'), null, 'and settles it');
select is(pg_temp.owes(), 80.00::numeric, 'the customer owes the 80 of the bill');
select is(pg_temp.pl(:a_reception, 'record_settlement', '{"amount": "80"}'), 'ok', 'which they pay');
select pg_temp.later(11);

-- Points: the customer gave 200 for a bill of 240.
update public.loyalty_settings set is_loyalty_on = true, min_redeem_points = 0 where tenant_id = :tenant_a;
insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, reason, business_date, request_key, created_by)
values (:tenant_a, :a_branch_parent, 'd1d00000-0000-4000-8000-000000000001', 'correction_plus', 500, 'Test points', current_date, gen_random_uuid(), :a_owner);
select pg_temp.new_job('LS-996063', :ws_ls, 'in_progress', :a_field1);
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('LS-996063', 'S-63', '300')), 'ok', 'a service of 300');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-996063', 'final', '150')), 'ok', '150 in cash');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-996063', 'final', '100', 'pay_later')), 'ok', '100 on Pay Later');
create function pg_temp.redeem(p_user uuid, p_number text, p_points text) returns text
language plpgsql as $$
declare v_session uuid; v_hint text;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    perform public.points_action(v_session, '198.51.100.93'::inet, 'redeem',
      jsonb_build_object('job_id', pg_temp.job(p_number), 'points', p_points, 'no_sms', 'true', 'request_key', gen_random_uuid()));
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
    perform set_config('role', 'none', true);
    return coalesce(nullif(v_hint, ''), sqlerrm);
  end;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return 'ok';
end;
$$;
select is(pg_temp.redeem(:a_manager, 'LS-996063', '50'), 'ok', '50 with points');
select is(pg_temp.due('LS-996063'), 0.00::numeric, 'the bill is covered');
select pg_temp.later(12);
select is(pg_temp.pl(:a_owner, 'write_off', '{"amount": "100", "reason": "Will not pay"}'), 'ok', 'the Pay Later part is written off');
select pg_temp.later(13);
create function pg_temp.points_back(p_number text) returns numeric
language sql as $$ select coalesce(sum(c.amount), 0) from public.payments c where c.job_id = pg_temp.job(p_number) and c.kind = 'correction_minus'
                     and c.payment_mode_id = pg_temp.mode('loyalty_points') $$;
select is(pg_temp.m(:a_manager, 'correct_invoice_row', pg_temp.lower_bill('LS-996063', '60')), 'ok', 'the bill comes down to 240');
select is(pg_temp.points_back('LS-996063'), 0::numeric, 'no points go back');
select is(pg_temp.m(:a_manager, 'correct_invoice_row', pg_temp.lower_bill('LS-996063', '70')), 'ok', 'the bill comes down to 170');
select is(pg_temp.points_back('LS-996063'), 30::numeric, 'now 30 points go back: 200 was given for 170');

-- A Pay Later line is never taken below nothing.
select pg_temp.new_job('LS-996064', :ws_ls, 'in_progress', :a_field1);
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('LS-996064', 'S-64', '500')), 'ok', 'a service of 500');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-996064', 'final', '500', 'pay_later')), 'ok', 'owed in full');
select pg_temp.later(14);
select pg_temp.new_job('LS-996065', :ws_ls, 'in_progress', :a_field1);
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('LS-996065', 'S-65', '100')), 'ok', 'a service of 100');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-996065', 'final', '100', 'pay_later')), 'ok', 'put on Pay Later by mistake');
select pg_temp.later(15);
select is(pg_temp.m(:a_manager, 'correct_payment', pg_temp.fix('LS-996065', 'pay_later', 'minus', '100')), 'ok', 'it is taken off Pay Later');
select is(pg_temp.m(:a_manager, 'correct_payment', pg_temp.fix('LS-996065', 'pay_later', 'plus', '100', 'cash')), 'ok', 'and written down as cash');
select is(pg_temp.m(:a_manager, 'correct_payment', pg_temp.fix('LS-996065', 'pay_later', 'minus', '60')), 'correction_too_large', 'there is nothing left on Pay Later to take off');
select is(pg_temp.owes(), 500.00::numeric, 'and the other order stays owed in full');

-- Two customers on one trip bill: each one's Pay Later is their own.
select pg_temp.new_job('LS-996067', :ws_ls, 'in_progress', :a_field1);
select pg_temp.new_job('LS-996068', :ws_ls, 'in_progress', :a_field1);
insert into public.trips (id, tenant_id, branch_id) select md5('TR-996067')::uuid, tenant_id, branch_id from public.jobs where job_number = 'LS-996067';
set local session_replication_role = replica;
update public.jobs set trip_id = md5('TR-996067')::uuid where job_number in ('LS-996067', 'LS-996068');
update public.jobs set customer_id = 'd1d00000-0000-4000-8000-000000000002' where job_number = 'LS-996068';
set local session_replication_role = origin;
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('LS-996067', 'S-67', '100')), 'ok', '100 for the first customer');
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('LS-996068', 'S-68', '70')), 'ok', '70 for the second');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-996067', 'final', '100', 'pay_later')), 'ok', 'the first owes theirs');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-996068', 'final', '70', 'pay_later')), 'ok', 'the second too');
select pg_temp.later(16);
-- The second customer's payment is the newest one: the first a cancellation looks at.
set local session_replication_role = replica;
update public.payments set created_at = created_at + interval '1 minute' where job_id = pg_temp.job('LS-996068');
set local session_replication_role = origin;
create temp table second_owed as select pay_later_balance_amount as v from public.wallets where customer_id = 'd1d00000-0000-4000-8000-000000000002';
select pg_temp.cancel('LS-996067');
select is(pg_temp.owes(), 500.00::numeric, 'the first order is cancelled: the first customer''s 100 comes off');
select is((select pay_later_balance_amount from public.wallets where customer_id = 'd1d00000-0000-4000-8000-000000000002'), (select v from second_owed), 'the second customer''s does not');

select is((select app.points_line_left(p) from public.payments p where p.job_id = pg_temp.job('LS-996068') and p.kind = 'final'), 70.00::numeric,
  'nor is their payment touched');

-- Part cash, part Pay Later, and 60 of that written off: cancelling takes off the 40 still owed, no more.
select is(pg_temp.pl(:a_reception, 'record_settlement', '{"amount": "500"}'), 'ok', 'the first customer pays the 500');
select pg_temp.later(17);
select pg_temp.new_job('LS-996069', :ws_ls, 'in_progress', :a_field1);
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('LS-996069', 'S-69', '200')), 'ok', 'a service of 200');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-996069', 'final', '100')), 'ok', '100 in cash');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-996069', 'final', '100', 'pay_later')), 'ok', '100 on Pay Later');
select pg_temp.later(18);
select is(pg_temp.pl(:a_owner, 'write_off', '{"amount": "60", "reason": "Part let off"}'), 'ok', '60 is written off');
select pg_temp.later(19);
select pg_temp.new_job('LS-996070', :ws_ls, 'in_progress', :a_field1);
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('LS-996070', 'S-70', '100')), 'ok', 'another service of 100');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-996070', 'final', '100', 'pay_later')), 'ok', 'on Pay Later');
select pg_temp.later(20);
select is(pg_temp.owes(), 140.00::numeric, 'the customer owes 140');
select pg_temp.cancel('LS-996069');
select is(pg_temp.owes(), 100.00::numeric, 'after the cancellation they owe the other 100');
select is(pg_temp.back('LS-996069') ->> 'amount', '100.00', 'and the 100 in cash goes back');

-- A surcharge the office took off is not put back by the person out with the order.
update public.compensation_settings set urgent_surcharge_amount = 100 where tenant_id = :tenant_a and workspace_id = :ws_ls;
select pg_temp.new_job('LS-996066', :ws_ls, 'in_progress', :a_field1);
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('LS-996066', 'S-66', '500')), 'ok', 'a service of 500');
select is(pg_temp.o(:a_reception, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-996066'), 'is_urgent', true)), 'ok', 'the office adds the surcharge');
select is(pg_temp.o(:a_reception, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-996066'), 'is_urgent', false, 'reason', 'Promised free')), 'ok', 'and takes it off');
select is(pg_temp.o(:a_field1, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-996066'), 'is_urgent', true)), 'not_your_bill', 'the field person cannot put it back');
select is(pg_temp.due('LS-996066'), 500.00::numeric, 'the bill stays 500');

-- ======================================================================== fifth review of 26 Dec 2026
-- Pay Later is followed order by order: what was paid off, what was written off and what is still owed.
\set cust1 '''d1d00000-0000-4000-8000-000000000001'''
\set cust2 '''d1d00000-0000-4000-8000-000000000002'''
create temp sequence ticks start 30;
create function pg_temp.tick() returns void language sql as $$ select pg_temp.later(nextval('ticks')::integer) $$;
create function pg_temp.owed_by(p_customer uuid) returns numeric
language sql as $$ select coalesce((select pay_later_balance_amount from public.wallets where customer_id = p_customer), 0) $$;
-- A service with one payment, for a customer, on a trip bill or alone.
create function pg_temp.service(p_number text, p_amount text, p_mode text, p_customer uuid default 'd1d00000-0000-4000-8000-000000000001', p_trip text default null) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.new_job(p_number, (select workspace_id from public.jobs where job_number = 'LS-996066'), 'in_progress', 'd1c00000-0000-4000-8000-000000000006');
  set local session_replication_role = replica;
  update public.jobs set customer_id = p_customer, trip_id = md5(p_trip)::uuid where job_number = p_number;
  set local session_replication_role = origin;
  v := pg_temp.m('d1c00000-0000-4000-8000-000000000003', 'add_invoice_row', pg_temp.bill(p_number, 'S' || p_number, p_amount));
  if v = 'ok' then v := pg_temp.m('d1c00000-0000-4000-8000-000000000003', 'record_payment', pg_temp.pay(p_number, 'final', p_amount, p_mode)); end if;
  perform pg_temp.tick();
  return v;
end;
$$;
create function pg_temp.trip(p_name text) returns void language sql as $$
  insert into public.trips (id, tenant_id, branch_id) values (md5(p_name)::uuid, 'd1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001') $$;
create function pg_temp.settle(p_amount numeric, p_customer uuid default 'd1d00000-0000-4000-8000-000000000001') returns text language plpgsql as $$
declare v text := pg_temp.pl('d1c00000-0000-4000-8000-000000000003', 'record_settlement', jsonb_build_object('amount', p_amount::text, 'customer_id', p_customer));
begin perform pg_temp.tick(); return v; end; $$;
create function pg_temp.let_off(p_amount numeric, p_customer uuid default 'd1d00000-0000-4000-8000-000000000001') returns text language plpgsql as $$
declare v text := pg_temp.pl('d1c00000-0000-4000-8000-000000000001', 'write_off', jsonb_build_object('amount', p_amount::text, 'reason', 'Will not pay', 'customer_id', p_customer));
begin perform pg_temp.tick(); return v; end; $$;
select pg_temp.tick();
select is(pg_temp.settle(pg_temp.owed_by(:cust1)), 'ok', 'the first customer starts with nothing owed');
select is(pg_temp.settle(pg_temp.owed_by(:cust2), :cust2), 'ok', 'and the second');

-- The orders of a trip are one bill of one customer: only the entry form makes a trip, for one customer, and no order joins
-- or leaves one later. So its Pay Later is looked at for the whole bill.
select is((select array_agg(n.nspname || '.' || p.proname) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname in ('app', 'public') and p.prosrc ~* 'insert\s+into\s+public\.trips'), array['app.jobs_create_entry'], 'trips are made in one place');
select is((select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname in ('app', 'public') and p.prosrc ~* '\mset\s[^;]*\mtrip_id\s*:?=[^;]*\mwhere\M' and p.prosrc !~* '\mwhere\M[^;]*\mtrip_id\s*='), 0::bigint,
  'and an order never changes its trip');
create function pg_temp.trip_back(p_name text) returns numeric language sql as $$
  select g.money from app.money_bill_totals('d1000000-0000-4000-8000-000000000000', md5(p_name)::uuid) t,
                      app.money_give_back_split('d1000000-0000-4000-8000-000000000000', md5(p_name)::uuid, -t.balance_due_amount) g $$;
select pg_temp.trip('TR-A');
select is(pg_temp.service('LS-996071', '100', 'pay_later', :cust1, 'TR-A'), 'ok', 'a trip: 100 on Pay Later');
select is(pg_temp.service('LS-996072', '70', 'pay_later', :cust1, 'TR-A'), 'ok', 'and 70');
select is(pg_temp.settle(100), 'ok', 'the first is paid off');
select pg_temp.cancel('LS-996071');
select is(pg_temp.owed_by(:cust1), 0.00::numeric, 'and cancelled: what is owed for the same bill comes off first');
select is(pg_temp.trip_back('TR-A'), 30.00::numeric, 'and the rest of the 100 goes back: 70 was paid for an order of 70');
select pg_temp.trip('TR-B');
select is(pg_temp.service('LS-996073', '100', 'cash', :cust1, 'TR-B'), 'ok', 'another trip: 100 in cash');
select is(pg_temp.service('LS-996074', '70', 'pay_later', :cust1, 'TR-B'), 'ok', 'and 70 on Pay Later');
select is(pg_temp.let_off(70), 'ok', 'which is let off');
select pg_temp.cancel('LS-996073');
select is(pg_temp.trip_back('TR-B'), 30.00::numeric, 'the paid one is cancelled: 70 of the cash stays for the order of 70, 30 goes back');

-- Part paid off and part let off by one amount each: the next order is not touched, and money comes back once.
select is(pg_temp.service('LS-996075', '100', 'pay_later'), 'ok', 'a first order of 100');
select is(pg_temp.service('LS-996076', '100', 'pay_later'), 'ok', 'a second of 100');
select is(pg_temp.settle(50), 'ok', '50 is paid');
select is(pg_temp.let_off(100), 'ok', '100 is let off: 50 of the first and 50 of the second');
select pg_temp.cancel('LS-996075');
select is(pg_temp.owed_by(:cust1), 50.00::numeric, 'cancelling the first leaves the 50 of the second owed');
select is(pg_temp.back('LS-996075') ->> 'amount', '50.00', 'the 50 that was paid goes back');
select is(pg_temp.back('LS-996075') ->> 'other', '0.00', 'and there is nothing to correct');
select is(pg_temp.settle(50), 'ok', 'the 50 is paid');

-- Paid off, let off, owed: three orders.
select is(pg_temp.service('LS-996077', '100', 'pay_later'), 'ok', 'one of 100');
select is(pg_temp.settle(100), 'ok', 'paid off');
select is(pg_temp.service('LS-996078', '100', 'pay_later'), 'ok', 'one of 100');
select is(pg_temp.let_off(100), 'ok', 'let off');
select is(pg_temp.service('LS-996079', '100', 'pay_later'), 'ok', 'and one of 100, still owed');
select is(pg_temp.m(:a_manager, 'correct_payment', pg_temp.fix('LS-996077', 'pay_later', 'minus', '100')), 'pay_later_already_paid', 'what was paid off is not taken off what is owed for another order');
select is(pg_temp.m(:a_manager, 'correct_payment', pg_temp.fix('LS-996078', 'pay_later', 'minus', '100')), 'pay_later_written_off', 'nor what was let off');
select pg_temp.cancel('LS-996077'), pg_temp.cancel('LS-996078');
select is(pg_temp.owed_by(:cust1), 100.00::numeric, 'cancelling both leaves the third owed in full');
select is(pg_temp.back('LS-996077') ->> 'amount', '100.00', 'the first is given back in money');
select is(pg_temp.back('LS-996078'), null, 'the one let off is not');
select pg_temp.cancel('LS-996079');
select is(pg_temp.owed_by(:cust1), 0.00::numeric, 'cancelling the third clears it');

-- The customer page, the list and the reminder name the same oldest order as the money rules.
create function pg_temp.oldest(p_customer uuid) returns text
language sql as $$ select job_number from public.jobs where id = (app.pay_later_oldest_unpaid('d1000000-0000-4000-8000-000000000000', p_customer)).job_id $$;
create function pg_temp.listed(p_customer uuid) returns timestamptz
language sql as $$ select (x ->> 'oldest_unpaid_at')::timestamptz from jsonb_array_elements(pg_temp.read_as('d1c00000-0000-4000-8000-000000000001',
  'select public.pay_later_list()') -> 'rows') x where x ->> 'customer_id' = p_customer::text $$;
create function pg_temp.charged_at(p_number text) returns timestamptz
language sql as $$ select created_at from public.wallet_entries where job_id = pg_temp.job(p_number) and entry_kind = 'charge' $$;
select is(pg_temp.service('LS-996083', '100', 'pay_later'), 'ok', 'an order of 100, owed');
select is(pg_temp.service('LS-996084', '100', 'pay_later'), 'ok', 'a newer one');
select is(pg_temp.service('LS-996085', '30', 'pay_later'), 'ok', 'and the newest');
select pg_temp.cancel('LS-996084');
select pg_temp.tick();
select is(pg_temp.oldest(:cust1), 'LS-996083', 'the newer one is cancelled: the oldest is still owed');
select is(pg_temp.listed(:cust1), pg_temp.charged_at('LS-996083'), 'the list says so too');
select is(pg_temp.settle(100), 'ok', 'it is paid');
select is(pg_temp.oldest(:cust1), 'LS-996085', 'then the newest is the oldest one owed, not the cancelled one');
select is(pg_temp.listed(:cust1), pg_temp.charged_at('LS-996085'), 'on the list as well');
select is(pg_temp.settle(30), 'ok', 'all is paid');
select is(pg_temp.oldest(:cust1), null, 'nothing is owed');

-- Two customers are merged after one was let off: each amount stays with its own order.
select is(pg_temp.service('LS-996080', '100', 'pay_later', :cust1), 'ok', 'the first customer owes 100');
select is(pg_temp.service('LS-996081', '100', 'pay_later', :cust2), 'ok', 'the second 100');
select is(pg_temp.let_off(100, :cust2), 'ok', 'the second is let off');
select is(pg_temp.service('LS-996082', '40', 'pay_later', :cust2), 'ok', 'and then owes 40');
select pg_temp.login_as(:a_manager);
select lives_ok(format('select public.merge_customers(%L, %L, %L)', :cust1, :cust2, 'Same person'), 'they turn out to be one person');
select pg_temp.tick();
select is(pg_temp.owed_by(:cust1), 140.00::numeric, 'who owes 140');
select is(pg_temp.m(:a_manager, 'correct_payment', pg_temp.fix('LS-996080', 'pay_later', 'minus', '10')), 'ok', 'the first order can be corrected');
select pg_temp.cancel('LS-996081');
select is(pg_temp.owed_by(:cust1), 130.00::numeric, 'cancelling the one that was let off changes nothing');
select is(pg_temp.oldest(:cust1), 'LS-996080', 'the oldest one owed is the first customer''s');
select is(pg_temp.listed(:cust1), pg_temp.charged_at('LS-996080'), 'on the list as well');
select is(pg_temp.settle(90), 'ok', '90 is paid: the oldest order');
select is(pg_temp.oldest(:cust1), 'LS-996082', 'then the order of 40 that came over with the merge');
select is(pg_temp.listed(:cust1), pg_temp.charged_at('LS-996082'), 'on the list as well');
select pg_temp.cancel('LS-996080');
select is(pg_temp.back('LS-996080') ->> 'amount', '90.00', 'which is then cancelled, and the 90 goes back');
select pg_temp.cancel('LS-996082');
select is(pg_temp.owed_by(:cust1), 0.00::numeric, 'the last one takes its 40 off');

-- ======================================================================== sixth review of 26 Dec 2026
-- A received Pay Later payment is corrected later. The orders keep adding up to what the account owes.
create function pg_temp.adjust(p_settlement uuid, p_direction text, p_amount numeric) returns text language plpgsql as $$
declare v text := pg_temp.m('d1c00000-0000-4000-8000-000000000002', 'correct_payment', jsonb_build_object('payment_id', p_settlement,
  'direction', p_direction, 'amount', p_amount::text, 'reason', 'Typed wrong'));
begin perform pg_temp.tick(); return v; end; $$;
create function pg_temp.last_paid() returns uuid language sql as $$
  select e.payment_id from public.wallet_entries e where e.entry_kind = 'settlement' and e.bucket = 'pay_later' order by e.created_at desc limit 1 $$;
create function pg_temp.adds_up(p_customer uuid) returns boolean language sql as $$
  select pg_temp.owed_by(p_customer) = coalesce(sum(l.unpaid), 0) from app.money_pay_later_lines('d1000000-0000-4000-8000-000000000000', p_customer) l $$;
select pg_temp.settle(pg_temp.owed_by(:cust1)) where pg_temp.owed_by(:cust1) > 0;

-- More was paid than was typed.
select is(pg_temp.service('LS-996090', '100', 'pay_later'), 'ok', 'an order of 100');
select is(pg_temp.settle(100), 'ok', 'paid off');
create temp table first_paid as select pg_temp.last_paid() as id;
select is(pg_temp.service('LS-996091', '100', 'pay_later'), 'ok', 'a later one of 100');
select is(pg_temp.adjust((select id from first_paid), 'plus', 50.50), 'ok', 'it was 150.50 that was paid');
select ok(pg_temp.adds_up(:cust1), 'the 50.50 goes to the later order');
select pg_temp.cancel('LS-996091');
select is(pg_temp.owed_by(:cust1), 0.00::numeric, 'which is cancelled: nothing is owed');
select is(pg_temp.oldest(:cust1), null, 'for any order');
select is(pg_temp.back('LS-996091') ->> 'amount', '50.50', 'and the 50.50 goes back as money');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-996091', 'refund', '50.50')), 'ok', 'which can be recorded');

-- Less was paid than was typed, after a later order was let off and cancelled.
select is(pg_temp.service('LS-996092', '100', 'pay_later'), 'ok', 'an order of 100');
select is(pg_temp.settle(100), 'ok', 'paid off');
create temp table second_paid as select pg_temp.last_paid() as id;
select is(pg_temp.service('LS-996093', '100', 'pay_later'), 'ok', 'a later one of 100');
select is(pg_temp.let_off(100), 'ok', 'let off');
select pg_temp.cancel('LS-996093');
select is(pg_temp.adjust((select id from second_paid), 'minus', 100), 'ok', 'the payment never came');
select is(pg_temp.oldest(:cust1), 'LS-996092', 'then the first order is owed again');
select is(pg_temp.listed(:cust1), pg_temp.charged_at('LS-996092'), 'on the list as well');
select is(pg_temp.m(:a_manager, 'correct_payment', pg_temp.fix('LS-996093', 'pay_later', 'minus', '10')), 'pay_later_written_off', 'and the write-off stays with the order that was let off');
select is(pg_temp.settle(100), 'ok', 'it is paid');

-- One payment for two orders is taken back in part: the newest order it paid is open again.
select is(pg_temp.service('LS-996094', '100', 'pay_later'), 'ok', 'an order of 100');
select is(pg_temp.service('LS-996095', '60', 'pay_later'), 'ok', 'and one of 60');
select is(pg_temp.settle(160), 'ok', 'both paid with 160');
select is(pg_temp.adjust(pg_temp.last_paid(), 'minus', 60), 'ok', 'it was 100');
select is(pg_temp.oldest(:cust1), 'LS-996095', 'the newer one is owed');
select is(pg_temp.settle(60), 'ok', 'and paid');

-- A cancellation that began before the order's payment was saved: the payment still comes first.
select is(pg_temp.service('LS-996096', '80', 'pay_later'), 'ok', 'an order of 80');
select pg_temp.cancel('LS-996096');
set local session_replication_role = replica;
update public.wallet_entries e set created_at = e.created_at - interval '1 hour' where e.entry_kind = 'cancel_reversal' and e.job_id = pg_temp.job('LS-996096');
set local session_replication_role = origin;
select ok(pg_temp.adds_up(:cust1), 'the times of two saves at once do not matter');
select is(pg_temp.oldest(:cust1), null, 'nothing is owed');
-- And a payment that began before the order it paid.
select is(pg_temp.service('LS-996097', '80', 'pay_later'), 'ok', 'an order of 80');
select is(pg_temp.settle(50), 'ok', '50 is paid');
set local session_replication_role = replica;
update public.wallet_entries e set created_at = (select c.created_at from public.wallet_entries c where c.entry_kind = 'charge' and c.job_id = pg_temp.job('LS-996097')) - interval '1 millisecond'
where e.payment_id = pg_temp.last_paid();
set local session_replication_role = origin;
select ok(pg_temp.adds_up(:cust1), 'the same');
select is(pg_temp.settle(30), 'ok', 'the rest is paid');
select is(pg_temp.oldest(:cust1), null, 'nothing is owed');

-- Entries from before this rule: a cancellation took off what was owed for another order.
select is(pg_temp.service('LS-996098', '100', 'pay_later'), 'ok', 'an order of 100');
select is(pg_temp.settle(100), 'ok', 'paid off');
select is(pg_temp.service('LS-996099', '100', 'pay_later'), 'ok', 'a later one of 100');
select pg_temp.cancel('LS-996098');
select is(pg_temp.owed_by(:cust1), 100.00::numeric, 'by today''s rule the later one stays owed');
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, collected_by_staff_id, is_desk_collection,
                             corrects_payment_id, reason, business_date, request_key, created_by)
select p.tenant_id, p.branch_id, p.job_id, p.bill_id, 'correction_minus', p.payment_mode_id, p.is_cash_like, 100, p.collected_by_staff_id, p.is_desk_collection,
       p.id, 'Job cancelled: Pay Later reversed', p.business_date, gen_random_uuid(), p.created_by
from public.payments p where p.job_id = pg_temp.job('LS-996098') and p.kind = 'final';
insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, entry_kind, amount, job_id, payment_id, reason, business_date, request_key, created_by)
select p.tenant_id, p.branch_id, w.id, w.customer_id, 'cancel_reversal', 100, p.job_id, p.id, 'Job cancelled', p.business_date, gen_random_uuid(), p.created_by
from public.payments p join public.wallets w on w.customer_id = :cust1 where p.job_id = pg_temp.job('LS-996098') and p.kind = 'correction_minus';
select pg_temp.tick();
select ok(pg_temp.adds_up(:cust1), 'by the old one it was taken off: the payment of the first then counts for the later one');
select is(pg_temp.oldest(:cust1), null, 'nothing is owed');
select is(pg_temp.service('LS-996100', '40', 'pay_later'), 'ok', 'a new order of 40');
select is(pg_temp.oldest(:cust1), 'LS-996100', 'is the oldest one owed');
select is(pg_temp.listed(:cust1), pg_temp.charged_at('LS-996100'), 'on the list as well');
select is(pg_temp.settle(40), 'ok', 'and is paid');

-- Two records of one person are merged when nothing is owed, and an old payment of the second turns out not to have come.
\set cust3 '''d1d00000-0000-4000-8000-0000000000c3'''
insert into public.customers (id, tenant_id, name, mobile, created_by)
select :cust3, c.tenant_id, 'Test person', '+919800099613', :a_manager from public.customers c where c.id = :cust1;
select is(pg_temp.service('LS-996101', '100', 'pay_later', :cust3), 'ok', 'the second record has an order of 100');
select is(pg_temp.settle(100, :cust3), 'ok', 'paid off');
create temp table third_paid as select pg_temp.last_paid() as id;
select pg_temp.login_as(:a_manager);
select lives_ok(format('select public.merge_customers(%L, %L, %L)', :cust1, :cust3, 'Same person'), 'they are one person');
select pg_temp.tick();
select is(pg_temp.adjust((select id from third_paid), 'minus', 100), 'ok', 'the payment never came');
select is(pg_temp.owed_by(:cust1), 100.00::numeric, '100 is owed');
select ok(pg_temp.adds_up(:cust1), 'for that order');
select is(pg_temp.settle(100), 'ok', 'it is paid now');
select is(pg_temp.oldest(:cust1), null, 'nothing is owed');
select pg_temp.cancel('LS-996101');
select is(pg_temp.back('LS-996101') ->> 'amount', '100.00', 'the order is cancelled: the 100 goes back');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-996101', 'refund', '100')), 'ok', 'and can be recorded');

-- ======================================================================== seventh review of 26 Dec 2026
-- A merge, and a save on one of the two accounts in the same moment: whichever began first, the orders add up.
create function pg_temp.moved_to(p_kind text, p_number text) returns void language plpgsql as $$
begin
  -- The merge gets the time just before that entry of the order (or of the last payment, without an order).
  set local session_replication_role = replica;
  update public.wallet_entries t set created_at = (select e.created_at - interval '1 millisecond' from public.wallet_entries e
    where e.entry_kind = p_kind and (p_number is null or e.job_id = pg_temp.job(p_number)) order by e.created_at desc limit 1)
  where t.entry_kind in ('transfer_out', 'transfer_in') and t.created_at = (select max(x.created_at) from public.wallet_entries x where x.entry_kind = 'transfer_out');
  set local session_replication_role = origin;
end; $$;
create function pg_temp.second_person(p_n integer) returns uuid language sql as $$
  insert into public.customers (id, tenant_id, name, mobile, created_by)
  values (md5('second ' || p_n)::uuid, 'd1000000-0000-4000-8000-000000000000', 'Test person', '+9198001997' || p_n, 'd1c00000-0000-4000-8000-000000000002') returning id $$;
create function pg_temp.join_them(p_from uuid) returns void language plpgsql as $$
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000002');
  perform public.merge_customers('d1d00000-0000-4000-8000-000000000001', p_from, 'Same person');
  perform pg_temp.tick();
end; $$;
select pg_temp.settle(pg_temp.owed_by(:cust1)) where pg_temp.owed_by(:cust1) > 0;
select pg_temp.second_person(11) as p11 \gset
select is(pg_temp.service('LS-996110', '50', 'pay_later'), 'ok', 'the first record owes 50');
select is(pg_temp.service('LS-996111', '100', 'pay_later', :'p11'), 'ok', 'the second 100');
select lives_ok(format('select pg_temp.join_them(%L)', :'p11'), 'they are merged');
select pg_temp.moved_to('charge', 'LS-996111');
select ok(pg_temp.adds_up(:cust1), 'the order of 100 was saved while they were merged: it moved along');
select is(pg_temp.settle(150), 'ok', 'all is paid');
select is(pg_temp.oldest(:cust1), null, 'nothing is owed');
select pg_temp.cancel('LS-996111');
select is(pg_temp.back('LS-996111') ->> 'amount', '100.00', 'that order is cancelled: its 100 goes back');
select pg_temp.second_person(12) as p12 \gset
select is(pg_temp.service('LS-996112', '100', 'pay_later', :'p12'), 'ok', 'another record owes 100');
select is(pg_temp.settle(60, :'p12'), 'ok', '60 is paid');
select lives_ok(format('select pg_temp.join_them(%L)', :'p12'), 'and it is merged');
select pg_temp.moved_to('settlement', null);
select ok(pg_temp.adds_up(:cust1), 'the 60 was saved while they were merged: it still counts');
select is(pg_temp.settle(40), 'ok', 'the rest is paid');
select pg_temp.second_person(13) as p13 \gset
select is(pg_temp.service('LS-996113', '100', 'pay_later', :'p13'), 'ok', 'one more record owes 100');
select lives_ok(format('select pg_temp.join_them(%L)', :'p13'), 'and is merged');
select is(pg_temp.settle(70), 'ok', '70 is paid after it');
set local session_replication_role = replica;
update public.wallet_entries set created_at = (select max(x.created_at) from public.wallet_entries x where x.entry_kind = 'transfer_out') - interval '1 millisecond'
where payment_id = pg_temp.last_paid();
set local session_replication_role = origin;
select ok(pg_temp.adds_up(:cust1), 'by a save that began before the merge: the same');
select is(pg_temp.settle(30), 'ok', 'the rest is paid');
select is(pg_temp.oldest(:cust1), null, 'nothing is owed');

-- An entry from before this rule that took more off an order than the order itself.
select is(pg_temp.service('LS-996114', '100', 'pay_later'), 'ok', 'an order of 100');
select is(pg_temp.service('LS-996115', '500', 'pay_later'), 'ok', 'and one of 500');
select is(pg_temp.m(:a_manager, 'correct_payment', pg_temp.fix('LS-996114', 'pay_later', 'minus', '100')), 'ok', 'the first comes off Pay Later');
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, collected_by_staff_id, is_desk_collection,
                             corrects_payment_id, reason, business_date, request_key, created_by)
select p.tenant_id, p.branch_id, p.job_id, p.bill_id, 'correction_minus', p.payment_mode_id, p.is_cash_like, 60, p.collected_by_staff_id, p.is_desk_collection,
       p.id, 'Before the rule', p.business_date, gen_random_uuid(), p.created_by
from public.payments p where p.job_id = pg_temp.job('LS-996114') and p.kind = 'final';
insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, entry_kind, amount, job_id, payment_id, corrects_entry_id, reason, business_date, request_key, created_by)
select p.tenant_id, p.branch_id, w.id, w.customer_id, 'correction_minus', 60, p.job_id, p.id,
       (select e.id from public.wallet_entries e where e.payment_id = p.corrects_payment_id), 'Before the rule', p.business_date, gen_random_uuid(), p.created_by
from public.payments p join public.wallets w on w.customer_id = :cust1 where p.job_id = pg_temp.job('LS-996114') and p.kind = 'correction_minus' and p.amount = 60;
select pg_temp.tick();
select ok(pg_temp.adds_up(:cust1), 'the 60 too much counts for the other order');
select is(pg_temp.listed(:cust1), pg_temp.charged_at('LS-996115'), 'which is the oldest owed on the list');
select is(pg_temp.oldest(:cust1), 'LS-996115', 'and on the page');
select is(pg_temp.settle(440), 'ok', '440 is paid');
select is(pg_temp.oldest(:cust1), null, 'nothing is owed');

-- A payment corrected three times: less, more, less. The newest order it paid opens first.
select is(pg_temp.service('LS-996116', '100', 'pay_later'), 'ok', 'an order of 100');
select is(pg_temp.settle(100), 'ok', 'paid');
create temp table fourth_paid as select pg_temp.last_paid() as id;
select is(pg_temp.service('LS-996117', '100', 'pay_later'), 'ok', 'a second of 100');
select is(pg_temp.settle(60), 'ok', '60 of it paid');
create temp table fifth_paid as select pg_temp.last_paid() as id;
select is(pg_temp.adjust((select id from fourth_paid), 'minus', 100), 'ok', 'the first payment never came');
select is(pg_temp.adjust((select id from fifth_paid), 'plus', 30), 'ok', 'the second was 90: 30 for the first order');
select is(pg_temp.adjust((select id from fifth_paid), 'minus', 50), 'ok', 'no, 40');
select is((select array_agg(l.settled order by l.place desc) from app.money_pay_later_lines(:tenant_a, :cust1) l where l.job_id in (pg_temp.job('LS-996116'), pg_temp.job('LS-996117'))),
  array[10.00, 30.00]::numeric[], 'the 50 comes off the second order');
select ok(pg_temp.adds_up(:cust1), 'and all adds up');
-- Two corrections at one instant.
set local session_replication_role = replica;
update public.wallet_entries e set created_at = (select max(x.created_at) from public.wallet_entries x where x.corrects_entry_id = e.corrects_entry_id)
where e.payment_id in (select p.id from public.payments p where p.corrects_payment_id = (select id from fifth_paid));
set local session_replication_role = origin;
select ok(pg_temp.adds_up(:cust1), 'also when two corrections carry the same time');
select is(pg_temp.settle(160), 'ok', 'all is paid');

-- Nor does anybody else outside the office put a surcharge back.
update public.role_permissions set scope = 'own' where permission_key = 'money.record_payment'
  and role_id = (select role_id from public.staff_profiles where id = :a_manager);
select pg_temp.login_as(:a_manager);
select ok((select not app.money_is_office(j) from public.jobs j where job_number = 'LS-996066'), 'someone who only takes orders');
select is(pg_temp.o(:a_manager, 'set_urgent', jsonb_build_object('job_id', pg_temp.job('LS-996066'), 'is_urgent', true)), 'not_your_bill', 'cannot put it back either');

-- The page and the day-end close work the bills out all at once. Every bill of this file, one by one, gives the same.
create temp table every_bill as
  select j.tenant_id, coalesce(j.trip_id, j.id) as bill_id from public.jobs j
  union select r.tenant_id, r.bill_id from public.invoice_rows r
  union select p.tenant_id, p.bill_id from public.payments p where p.bill_id is not null
  union select f.tenant_id, f.bill_id from public.delivery_fees f
  union select u.tenant_id, u.bill_id from public.urgent_surcharges u;
create temp table at_once as
  select t.tenant_id, b.* from (select tenant_id, array_agg(bill_id) as ids from every_bill group by tenant_id) t
  cross join lateral app.money_bill_balances(t.tenant_id, t.ids) b;
select ok((select count(*) from at_once where balance <> 0) > 30, 'many bills are not at nothing');
select is((select count(*) from at_once), (select count(*) from every_bill), 'every bill has one balance');
select is_empty($$ select e.bill_id, a.balance, t.balance_due_amount from every_bill e
                   cross join lateral app.money_bill_totals(e.tenant_id, e.bill_id) t
                   left join at_once a on a.tenant_id = e.tenant_id and a.bill_id = e.bill_id
                   where a.balance is distinct from t.balance_due_amount $$, 'and it is the balance of the bill itself');

select * from finish();
rollback;
