-- Delivery payment modes (Ibrahim's brief of 23 Nov 2026; DL-850 to DL-862; cards TC-P2M6-01 to 05):
-- the workspace default (Pay on delivery unless switched), the choice per order (append-only,
-- latest wins), who may choose, and the last step in one save: invoice + one or more payment modes
-- + Completed, all or nothing. Separation of job_payment_choices runs in 10_separation; its
-- append-only guard in 00_catalogue.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set cust1 '''d1d00000-0000-4000-8000-000000000001'''

create function pg_temp.m(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    perform public.money_action(v_session, '198.51.100.99'::inet, p_action, p_args);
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
create function pg_temp.as_role(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v_state text; v_hint text; v_n bigint;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
    get diagnostics v_n = row_count;
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate, v_hint = pg_exception_hint;
    perform set_config('role', 'none', true);
    return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  return 'rows ' || v_n;
end;
$$;
create function pg_temp.job(p_number text) returns uuid language sql as $$ select id from public.jobs where job_number = p_number $$;
create function pg_temp.mode(p_key text) returns uuid
language sql as $$ select id from public.payment_modes where tenant_id = 'd1000000-0000-4000-8000-000000000000' and base_key = p_key $$;
create function pg_temp.due(p_number text) returns numeric
language sql as $$
  select t.balance_due_amount from public.jobs j, app.money_bill_totals(j.tenant_id, coalesce(j.trip_id, j.id)) t
  where j.job_number = p_number
$$;
create function pg_temp.info(p_user uuid, p_number text) returns jsonb
language sql as $$ select pg_temp.read_as(p_user, format('select public.money_job_payment(%L)', pg_temp.job(p_number))) $$;
-- A new open job of tenant A in a workspace and stage, by the receptionist.
create function pg_temp.new_job(p_number text, p_ws uuid, p_tag text default 'new') returns uuid
language plpgsql as $$
declare v uuid;
begin
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, is_at_customer_home,
                           requested_on, needs_text, is_pending_lead, stage_id, first_entry_by, created_by)
  values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', p_ws, p_number,
          'd1d00000-0000-4000-8000-000000000001',
          (select a.id from public.customer_addresses a where a.customer_id = 'd1d00000-0000-4000-8000-000000000001' limit 1),
          false, current_date, 'Payment timing test', false,
          (select id from public.workspace_stages where workspace_id = p_ws and tag = p_tag),
          'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003')
  returning id into v;
  -- The Pharmacy workspace asks "Prescription received" before Dispatched.
  insert into public.job_custom_values (tenant_id, job_id, field_id, value_bool)
  select f.tenant_id, v, f.id, true from public.workspace_custom_fields f
  where f.workspace_id = p_ws and f.required_before_stage_id is not null;
  return v;
end;
$$;
-- A save from a window opened just now: it carries the balance the window showed (review B1).
create function pg_temp.collect(p_number text, p_key text, p_invoice jsonb, p_pays jsonb, p_extra jsonb default '{}') returns jsonb
language sql as $$
  select jsonb_build_object('job_id', pg_temp.job(p_number), 'request_key', p_key, 'payments', p_pays,
                            'expected_balance', coalesce(pg_temp.due(p_number), 0)::text) || p_invoice || p_extra
$$;

-- ======================================================================== the door
select is_empty($$
  select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'app' and p.proname in ('money_set_payment_choice', 'money_complete_and_collect', 'money_job_is_advance',
                                            'money_may_choose_payment', 'money_part_key')
    and has_function_privilege('authenticated', p.oid, 'execute')
$$, 'no payment timing action can be called directly by a signed-in user');
select is(pg_temp.as_role(:a_owner, format($$insert into public.job_payment_choices (tenant_id, branch_id, job_id, is_advance)
  values (%L, %L, %L, true)$$, :tenant_a, :a_branch_parent, (select id from public.jobs where tenant_id = :tenant_a limit 1))),
  '42501', 'the Owner cannot write a payment choice directly');
select ok(has_function_privilege('authenticated', 'public.money_job_payment(uuid)', 'execute'), 'the read is for signed-in users');
select ok(not has_function_privilege('anon', 'public.money_job_payment(uuid)', 'execute'), 'and not for signed-out visitors');

-- ======================================================================== the workspace default (DL-850)
select is((select bool_or(is_advance_payment_default) from public.workspaces), false,
  'every workspace starts on Pay on delivery (Ibrahim: pay on delivery is the default)');
select is(pg_temp.as_role(:a_reception, format('update public.workspaces set is_advance_payment_default = true where id = %L', :ws_pd)),
  'rows 0', 'a receptionist (no Manage settings) cannot change the default');
select is(pg_temp.as_role(:b_owner, format('update public.workspaces set is_advance_payment_default = true where id = %L', :ws_pd)),
  'rows 0', 'another company''s Owner cannot change it');
select is(pg_temp.as_role(:a_owner, format('update public.workspaces set is_advance_payment_default = true where id = %L', :ws_pd)),
  'rows 1', 'the Owner switches one workspace to Advance payment');
select is(pg_temp.as_role(:a_owner, format('update public.workspaces set is_advance_payment_default = true where tenant_id = %L', :tenant_a)),
  'rows 3', '"Apply to all workspaces" reaches every workspace of the company');
select is((select count(*) from public.workspaces where tenant_id = :tenant_b and is_advance_payment_default), 0::bigint,
  'and none of the other company''s');
select is(pg_temp.as_role(:a_owner, format('update public.workspaces set is_advance_payment_default = false where tenant_id = %L', :tenant_a)),
  'rows 3', 'and back to Pay on delivery for all');

-- ======================================================================== the choice per order (DL-851, DL-852)
select pg_temp.new_job('PD-990001', :ws_pd);
select is(pg_temp.info(:a_reception, 'PD-990001') ->> 'is_advance', 'false', 'a new order follows its workspace: Pay on delivery');
update public.workspaces set is_advance_payment_default = true where id = :ws_pd;
select is(pg_temp.info(:a_reception, 'PD-990001') ->> 'is_advance', 'true',
  'with no choice of its own, the order follows a changed workspace default');
update public.workspaces set is_advance_payment_default = false where id = :ws_pd;
select is(pg_temp.info(:b_owner, 'PD-990001'), null, 'another company cannot read it');
select is(pg_temp.info(:a_verifier, 'PD-990001') ->> 'can_choose', 'false', 'a verifier may not choose');
select is(pg_temp.info(:a_reception, 'PD-990001') ->> 'can_choose', 'true', 'reception may choose');

select is(pg_temp.m(:a_reception, 'set_payment_choice', jsonb_build_object('job_id', pg_temp.job('PD-990001'), 'is_advance', 'yes')),
  'value_invalid', 'the choice is on or off');
select is(pg_temp.m(:a_verifier, 'set_payment_choice', jsonb_build_object('job_id', pg_temp.job('PD-990001'), 'is_advance', true)),
  'not_allowed', 'a verifier cannot change how an order is paid');
select is(pg_temp.m(:b_owner, 'set_payment_choice', jsonb_build_object('job_id', pg_temp.job('PD-990001'), 'is_advance', true)),
  'not_found', 'another company''s Owner cannot reach the order');
select is(pg_temp.m(:a_reception, 'set_payment_choice', jsonb_build_object('job_id', pg_temp.job('PD-990001'), 'is_advance', true)),
  'ok', 'reception marks the order Advance payment');
select is(pg_temp.info(:a_reception, 'PD-990001') ->> 'is_advance', 'true', 'the order is now Advance payment');
select is(pg_temp.m(:a_reception, 'set_payment_choice', jsonb_build_object('job_id', pg_temp.job('PD-990001'), 'is_advance', true)),
  'ok', 'choosing the same again is fine');
select is((select count(*) from public.job_payment_choices where job_id = pg_temp.job('PD-990001')), 1::bigint,
  'and adds no second row');
select is(pg_temp.m(:a_field1, 'set_payment_choice', jsonb_build_object('job_id', pg_temp.job('PD-990001'), 'is_advance', false)),
  'not_found', 'field staff not on the order cannot reach it');
select is(pg_temp.m(:a_manager, 'set_payment_choice', jsonb_build_object('job_id', pg_temp.job('PD-990001'), 'is_advance', false)),
  'ok', 'the branch manager changes it back');
select is((select count(*) from public.job_payment_choices where job_id = pg_temp.job('PD-990001')), 2::bigint,
  'a change adds a row; nothing is edited');
select is(pg_temp.info(:a_reception, 'PD-990001') ->> 'is_advance', 'false', 'the latest choice wins');
update public.workspaces set is_advance_payment_default = true where id = :ws_pd;
select is(pg_temp.info(:a_reception, 'PD-990001') ->> 'is_advance', 'false',
  'an order''s own choice stays when the workspace default changes later');
update public.workspaces set is_advance_payment_default = false where id = :ws_pd;
select ok(exists (select 1 from public.activity_log a where a.record_id in (select id from public.job_payment_choices
                                                                           where job_id = pg_temp.job('PD-990001'))
                  and a.action like 'money.payment_choice%' and a.ip_address = '198.51.100.99'),
  'each choice is in the activity log with the verified visitor address');
select is(pg_temp.as_role(:a_owner, format('update public.job_payment_choices set is_advance = true where job_id = %L',
  pg_temp.job('PD-990001'))), '42501', 'a choice can never be edited');

-- ======================================================================== the last step: service (DL-854, DL-855)
select pg_temp.new_job('LS-990001', :ws_ls);
select is(pg_temp.info(:a_manager, 'LS-990001') ->> 'needs_invoice', 'true', 'the read says the invoice is still needed');
-- Nothing is asked earlier: a job moves through its stages with no invoice and no payment.
select is(pg_temp.m(:a_manager, 'complete_and_collect', pg_temp.collect('LS-990001', gen_random_uuid()::text, '{}', '[]')),
  'invoice_missing', 'Completed without an invoice is refused at the last step (the invoice is mandatory there)');
select is(pg_temp.m(:a_manager, 'complete_and_collect', pg_temp.collect('LS-990001', gen_random_uuid()::text,
  '{"invoice_number": "", "invoice_amount": "500"}', '[]')),
  'invoice_number_required', 'an amount without an invoice number is refused');
select is(pg_temp.m(:a_manager, 'complete_and_collect', pg_temp.collect('LS-990001', gen_random_uuid()::text,
  '{"invoice_number": "INV-9901", "invoice_amount": "500"}',
  jsonb_build_array(jsonb_build_object('payment_mode_id', pg_temp.mode('cash'), 'amount', '200')))),
  'balance_due', 'a part payment refuses Completed (full payment at the last step)');
select is((select count(*) from public.invoice_rows where job_id = pg_temp.job('LS-990001')), 0::bigint,
  'and nothing of that save is kept: no invoice row');
select is((select count(*) from public.payments where job_id = pg_temp.job('LS-990001')), 0::bigint, 'no payment');
select is((select completed_at from public.jobs where job_number = 'LS-990001'), null, 'and the job is still open');
select is(pg_temp.m(:a_manager, 'complete_and_collect', pg_temp.collect('LS-990001', gen_random_uuid()::text,
  '{"invoice_number": "INV-9901", "invoice_amount": "500"}',
  jsonb_build_array(jsonb_build_object('payment_mode_id', pg_temp.mode('cash'), 'amount', '600')))),
  'more_than_due', 'more than the balance is refused');
select is(pg_temp.m(:a_manager, 'complete_and_collect', pg_temp.collect('LS-990001', gen_random_uuid()::text,
  '{"invoice_number": "INV-9901", "invoice_amount": "500"}',
  jsonb_build_array(jsonb_build_object('payment_mode_id', pg_temp.mode('loyalty_points'), 'amount', '500')))),
  'mode_inactive', 'a switched-off or locked payment mode is refused');
select is(pg_temp.m(:a_manager, 'complete_and_collect', pg_temp.collect('LS-990001', gen_random_uuid()::text,
  '{"invoice_number": "INV-9901", "invoice_amount": "500"}', '"cash"')),
  'value_invalid', 'payments must be a list');
select is(pg_temp.m(:a_verifier, 'complete_and_collect', pg_temp.collect('LS-990001', gen_random_uuid()::text,
  '{"invoice_number": "INV-9901", "invoice_amount": "500"}',
  jsonb_build_array(jsonb_build_object('payment_mode_id', pg_temp.mode('cash'), 'amount', '500')))),
  'not_allowed', 'a verifier cannot take the money or complete');
select is(pg_temp.m(:b_owner, 'complete_and_collect', pg_temp.collect('LS-990001', gen_random_uuid()::text, '{}', '[]')),
  'not_found', 'another company''s Owner cannot reach the job');

select is(pg_temp.m(:a_manager, 'complete_and_collect', pg_temp.collect('LS-990001', 'a9900000-0000-4000-8000-000000000001',
  '{"invoice_number": "INV-9901", "invoice_amount": "500"}',
  jsonb_build_array(jsonb_build_object('payment_mode_id', pg_temp.mode('cash'), 'amount', '200'),
                    jsonb_build_object('payment_mode_id', pg_temp.mode('upi'), 'amount', '300', 'reference', 'UTR123')))),
  'ok', 'invoice, two payment modes (cash 200 + UPI 300) and Completed in one save');
select is((select tag from public.workspace_stages s join public.jobs j on j.stage_id = s.id where j.job_number = 'LS-990001'),
  'completed', 'the job is Completed');
select is((select count(*) from public.payments where job_id = pg_temp.job('LS-990001') and kind = 'final'), 2::bigint,
  'two final payment lines');
select is((select sum(amount) from public.payments where job_id = pg_temp.job('LS-990001') and payment_mode_id = pg_temp.mode('upi')
           and reference = 'UTR123'), 300.00::numeric, 'the UPI line keeps its reference');
select is((select invoice_number from public.invoice_rows where job_id = pg_temp.job('LS-990001')), 'INV-9901',
  'the invoice number was taken at the last step');
select is(pg_temp.due('LS-990001'), 0.00::numeric, 'nothing is due');
select is(pg_temp.m(:a_manager, 'complete_and_collect', pg_temp.collect('LS-990001', 'a9900000-0000-4000-8000-000000000001',
  '{"invoice_number": "INV-9901", "invoice_amount": "500"}',
  jsonb_build_array(jsonb_build_object('payment_mode_id', pg_temp.mode('cash'), 'amount', '200'),
                    jsonb_build_object('payment_mode_id', pg_temp.mode('upi'), 'amount', '300')))),
  'ok', 'a repeat of the same save (a double tap or a retry) is answered again');
select is((select count(*) from public.payments where job_id = pg_temp.job('LS-990001')), 2::bigint, 'and takes no money twice');
select is(pg_temp.m(:a_reception, 'complete_and_collect', pg_temp.collect('LS-990001', gen_random_uuid()::text, '{}', '[]')),
  'job_ended', 'someone else''s save on a completed job is refused');
select is(pg_temp.m(:a_manager, 'set_payment_choice', jsonb_build_object('job_id', pg_temp.job('LS-990001'), 'is_advance', true)),
  'job_ended', 'how a closed order is paid cannot change');

-- Invoice entered earlier (any stage, DL-855): the last step then only takes the money.
select pg_temp.new_job('LS-990002', :ws_ls);
select is(pg_temp.m(:a_reception, 'add_invoice_row', jsonb_build_object('job_id', pg_temp.job('LS-990002'), 'invoice_number', 'INV-9902',
  'amount', '250', 'request_key', gen_random_uuid())), 'ok', 'an invoice can be entered at any stage');
select is(pg_temp.info(:a_reception, 'LS-990002') ->> 'needs_invoice', 'false', 'then the last step does not ask for it');
select is(pg_temp.m(:a_reception, 'complete_and_collect', pg_temp.collect('LS-990002', gen_random_uuid()::text, '{}',
  jsonb_build_array(jsonb_build_object('payment_mode_id', pg_temp.mode('card'), 'amount', '250')))),
  'ok', 'one payment mode for the whole balance');

-- ======================================================================== product delivery (DL-856, DL-857)
-- Advance: money before delivery, only the rest at delivery.
select pg_temp.new_job('PD-990002', :ws_pd, 'dispatched');
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role)
values (:tenant_a, pg_temp.job('PD-990002'), :a_field1, 'assigned');
update public.jobs set transport_option_id = (select id from public.transport_options where tenant_id = :tenant_a limit 1)
where job_number = 'PD-990002';
select is(pg_temp.m(:a_reception, 'set_payment_choice', jsonb_build_object('job_id', pg_temp.job('PD-990002'), 'is_advance', true)),
  'ok', 'reception marks the order Advance payment');
select is(pg_temp.m(:a_reception, 'add_invoice_row', jsonb_build_object('job_id', pg_temp.job('PD-990002'), 'invoice_number', 'INV-9903',
  'amount', '1000', 'request_key', gen_random_uuid())), 'ok', 'the pharmacy bill is entered');
select is(pg_temp.m(:a_reception, 'record_payment', jsonb_build_object('job_id', pg_temp.job('PD-990002'), 'kind', 'advance',
  'payment_mode_id', pg_temp.mode('upi'), 'amount', '600', 'request_key', gen_random_uuid())), 'ok',
  'the advance is recorded at the desk');
select is(pg_temp.info(:a_field1, 'PD-990002') ->> 'balance_due', '400.00', 'the delivery person sees 400 left to collect');
select is(pg_temp.m(:a_field1, 'complete_and_collect', pg_temp.collect('PD-990002', gen_random_uuid()::text, '{}',
  jsonb_build_array(jsonb_build_object('payment_mode_id', pg_temp.mode('cash'), 'amount', '400')),
  '{"proof_note": "Handed to the patient''s son"}')), 'ok',
  'at delivery the assigned person collects the rest in cash and completes, with a delivery note');
select is((select proof_note from public.jobs where job_number = 'PD-990002'), 'Handed to the patient''s son',
  'the delivery note is kept');
select is((select collected_by_staff_id from public.payments where job_id = pg_temp.job('PD-990002') and kind = 'final'), :a_field1::uuid,
  'the cash is in the delivery person''s hand (it goes to the cash handover)');
select is((select completed_by from public.jobs where job_number = 'PD-990002'), :a_field1::uuid, 'they completed it');

-- Pay on delivery with "only the assigned person completes" on: the desk cannot complete for them.
select pg_temp.new_job('PD-990003', :ws_pd, 'dispatched');
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role)
values (:tenant_a, pg_temp.job('PD-990003'), :a_field1, 'assigned');
update public.tenant_settings set is_completion_assigned_only = true where tenant_id = :tenant_a;
select is(pg_temp.m(:a_manager, 'complete_and_collect', pg_temp.collect('PD-990003', gen_random_uuid()::text,
  '{"invoice_number": "INV-9904", "invoice_amount": "300"}',
  jsonb_build_array(jsonb_build_object('payment_mode_id', pg_temp.mode('cash'), 'amount', '300')))),
  'assigned_only', 'the company switch "only the assigned person" still applies');
select is((select count(*) from public.invoice_rows where job_id = pg_temp.job('PD-990003')), 0::bigint,
  'and the refused save left nothing behind');
-- DL-5701 replaces DL-855 for products: the office enters the bill, the assigned person only takes the money.
select is(pg_temp.m(:a_field1, 'complete_and_collect', pg_temp.collect('PD-990003', gen_random_uuid()::text,
  '{"invoice_number": "INV-9904", "invoice_amount": "300"}',
  jsonb_build_array(jsonb_build_object('payment_mode_id', pg_temp.mode('cash'), 'amount', '300')))),
  'office_bills', 'the assigned person cannot enter a product''s bill');
select is(pg_temp.m(:a_manager, 'add_invoice_row', jsonb_build_object('job_id', pg_temp.job('PD-990003'), 'invoice_number', 'INV-9904',
  'amount', '300', 'request_key', gen_random_uuid())), 'ok', 'the office enters it');
select is(pg_temp.m(:a_field1, 'complete_and_collect', pg_temp.collect('PD-990003', gen_random_uuid()::text, '{}',
  jsonb_build_array(jsonb_build_object('payment_mode_id', pg_temp.mode('cash'), 'amount', '100'),
                    jsonb_build_object('payment_mode_id', pg_temp.mode('upi'), 'amount', '150'),
                    jsonb_build_object('payment_mode_id', pg_temp.mode('card'), 'amount', '50')))),
  'ok', 'the assigned person takes three modes at the door');
select is((select count(*) from public.payments where job_id = pg_temp.job('PD-990003') and kind = 'final'), 3::bigint,
  'three payment lines');
update public.tenant_settings set is_completion_assigned_only = false where tenant_id = :tenant_a;

select is(pg_temp.m(:a_manager, 'complete_and_collect', pg_temp.collect('PD-990001', gen_random_uuid()::text, '{}',
  (select jsonb_agg(jsonb_build_object('payment_mode_id', pg_temp.mode('cash'), 'amount', '1')) from generate_series(1, 7)))),
  'value_invalid', 'at most six payment lines in one save');

-- ======================================================================== review B1: a window opened earlier
-- The desk enters the invoice and takes the whole advance while the delivery person's window,
-- opened before (invoice missing, nothing due), is still on the phone.
select pg_temp.new_job('PD-990010', :ws_pd);
select is(pg_temp.m(:a_reception, 'complete_and_collect', pg_temp.collect('PD-990010', gen_random_uuid()::text,
  '{"invoice_number": "INV-500", "invoice_amount": "500"}',
  jsonb_build_array(jsonb_build_object('payment_mode_id', pg_temp.mode('cash'), 'amount', '500')),
  '{"expected_balance": "x"}')), 'value_invalid', 'a save must say what balance its window showed');
select is(pg_temp.m(:a_reception, 'add_invoice_row', jsonb_build_object('job_id', pg_temp.job('PD-990010'),
  'invoice_number', 'INV-500', 'amount', '500', 'request_key', gen_random_uuid())), 'ok', 'the desk enters the invoice');
select is(pg_temp.m(:a_reception, 'record_payment', jsonb_build_object('job_id', pg_temp.job('PD-990010'), 'kind', 'advance',
  'payment_mode_id', pg_temp.mode('upi'), 'amount', '500', 'request_key', gen_random_uuid())), 'ok',
  'and takes the whole amount as an advance');
select is(pg_temp.m(:a_manager, 'complete_and_collect', pg_temp.collect('PD-990010', gen_random_uuid()::text,
  '{"invoice_number": "INV-500", "invoice_amount": "500"}',
  jsonb_build_array(jsonb_build_object('payment_mode_id', pg_temp.mode('cash'), 'amount', '500')),
  '{"expected_balance": "500"}')), 'due_changed',
  'the stale window (it showed 500 to collect) is refused: the amount due changed');
select is(pg_temp.m(:a_manager, 'complete_and_collect', pg_temp.collect('PD-990010', gen_random_uuid()::text,
  '{"invoice_number": "INV-500", "invoice_amount": "500"}', '[]')), 'invoice_exists',
  'and even with the right balance it cannot add a second invoice');
select is((select count(*) from public.invoice_rows where job_id = pg_temp.job('PD-990010')), 1::bigint, 'one invoice row');
select is((select count(*) from public.payments where job_id = pg_temp.job('PD-990010')), 1::bigint, 'one payment: nothing twice');
select is(pg_temp.m(:a_manager, 'complete_and_collect', pg_temp.collect('PD-990010', gen_random_uuid()::text, '{}', '[]')),
  'ok', 'a fresh window simply completes it');

-- ======================================================================== review B2: who has the money
-- An external driver cannot sign in: the desk completes and the cash is the driver's, not the desk's.
select pg_temp.new_job('PD-990011', :ws_pd, 'dispatched');
update public.jobs set external_driver_id = (select id from public.external_drivers where tenant_id = :tenant_a
                                              order by created_at limit 1),
                       transport_option_id = (select id from public.transport_options where tenant_id = :tenant_a limit 1)
where job_number = 'PD-990011';
select is(pg_temp.m(:a_manager, 'complete_and_collect', pg_temp.collect('PD-990011', gen_random_uuid()::text,
  '{"invoice_number": "INV-9911", "invoice_amount": "120"}',
  jsonb_build_array(jsonb_build_object('payment_mode_id', pg_temp.mode('cash'), 'amount', '120')),
  jsonb_build_object('collected_by_external_driver_id', (select external_driver_id from public.jobs where job_number = 'PD-990011')))),
  'ok', 'the desk collects with "Who has the money: the external driver"');
select is((select p.collected_by_external_driver_id = j.external_driver_id and not p.is_desk_collection
           from public.payments p join public.jobs j on j.id = p.job_id where j.job_number = 'PD-990011'), true,
  'the cash is booked to the driver (their handover), not to the desk');
select is(pg_temp.m(:a_manager, 'complete_and_collect', pg_temp.collect('PD-990003', gen_random_uuid()::text, '{}', '[]',
  jsonb_build_object('collected_by_external_driver_id', (select external_driver_id from public.jobs where job_number = 'PD-990011')))),
  'job_ended', 'a closed job stays closed');

-- ======================================================================== review N2
select pg_temp.new_job('PD-990012', :ws_pd, 'dispatched');
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role)
values (:tenant_a, pg_temp.job('PD-990012'), :a_field1, 'assigned');
update public.tenant_settings set is_completion_assigned_only = true where tenant_id = :tenant_a;
select is(pg_temp.info(:a_manager, 'PD-990012') ->> 'can_collect', 'false',
  'with "only the assigned person" on, the desk is not offered the collect window');
select is(pg_temp.info(:a_field1, 'PD-990012') ->> 'can_collect', 'true', 'the assigned person is');
update public.tenant_settings set is_completion_assigned_only = false where tenant_id = :tenant_a;

-- ======================================================================== review S1
-- Several orders from one first entry: one call, saved on every order or on none.
select pg_temp.new_job('LS-990013', :ws_ls);
select pg_temp.new_job('LS-990014', :ws_ls);
select is(pg_temp.m(:a_reception, 'set_payment_choice', jsonb_build_object('job_ids',
  jsonb_build_array(pg_temp.job('LS-990013'), pg_temp.job('LS-990014')), 'is_advance', true)),
  'ok', 'first entry saves the choice on both orders in one call');
select is((select count(*) from public.job_payment_choices
           where job_id in (pg_temp.job('LS-990013'), pg_temp.job('LS-990014')) and is_advance), 2::bigint,
  'both orders are now Advance');
select is(pg_temp.m(:a_reception, 'set_payment_choice', jsonb_build_object('job_ids',
  jsonb_build_array(pg_temp.job('LS-990013'), pg_temp.job('LS-990001')), 'is_advance', false)),
  'job_ended', 'one closed order refuses the whole save');
select is((select count(*) from public.job_payment_choices where job_id = pg_temp.job('LS-990013')), 1::bigint,
  'and the open order was not changed either');
select is(pg_temp.m(:a_reception, 'set_payment_choice', jsonb_build_object('job_ids', '[]'::jsonb, 'is_advance', true)),
  'value_invalid', 'an empty list is refused');

-- ======================================================================== re-review B3
-- Advance before the invoice: 600 taken, no invoice yet, so the window shows a balance of -600.
select pg_temp.new_job('LS-990015', :ws_ls);
select is(pg_temp.m(:a_reception, 'record_payment', jsonb_build_object('job_id', pg_temp.job('LS-990015'), 'kind', 'advance',
  'payment_mode_id', pg_temp.mode('upi'), 'amount', '600', 'request_key', gen_random_uuid())), 'ok',
  'an advance of 600 is taken before any invoice');
select is(pg_temp.info(:a_manager, 'LS-990015') ->> 'balance_due', '-600.00', 'the window opens with a balance of -600');
select is(pg_temp.m(:a_manager, 'complete_and_collect', pg_temp.collect('LS-990015', gen_random_uuid()::text,
  '{"invoice_number": "INV-9915", "invoice_amount": "1000"}',
  jsonb_build_array(jsonb_build_object('payment_mode_id', pg_temp.mode('cash'), 'amount', '400')))),
  'ok', 'invoice 1,000 and 400 cash with the window''s -600 complete the job');
select is((select s.tag::text from public.jobs j join public.workspace_stages s on s.id = j.stage_id
           where j.job_number = 'LS-990015'), 'completed'::text, 'the job is completed');
select is(pg_temp.due('LS-990015'), 0::numeric, 'nothing is left to collect');

select * from finish();
rollback;
