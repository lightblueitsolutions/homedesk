-- Money module: fixes from the independent review of PR 15 (B1, S1 to S5, N1 to N3). Each block
-- names the finding it covers. The main money rules are in 85_money.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set ext_driver '''d1f10000-0000-4000-8000-000000000001'''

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

create function pg_temp.job(p_number text) returns uuid
language sql as $$ select id from public.jobs where job_number = p_number $$;
create function pg_temp.k() returns text language sql as $$ select gen_random_uuid()::text $$;
create function pg_temp.due(p_number text) returns numeric
language sql as $$
  select t.balance_due_amount from public.jobs j, app.money_bill_totals(j.tenant_id, coalesce(j.trip_id, j.id)) t
  where j.job_number = p_number
$$;
create function pg_temp.pay(p_number text, p_kind text, p_mode text, p_amount text, p_extra jsonb default '{}') returns jsonb
language sql as $$
  select jsonb_build_object('job_id', pg_temp.job(p_number), 'kind', p_kind, 'amount', p_amount, 'request_key', pg_temp.k(),
                            'payment_mode_id', (select m.id from public.payment_modes m join public.jobs j on j.tenant_id = m.tenant_id
                                                where j.job_number = p_number and m.base_key = p_mode)) || p_extra
$$;

-- A job nobody is on yet, with no invoice rows (bill not known).
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, requested_on, needs_text,
                         is_pending_lead, stage_id, first_entry_by, created_by)
select :tenant_a, :a_branch_parent, :ws_ls, 'LS-000888', 'd1d00000-0000-4000-8000-000000000001',
       'd1d10000-0000-4000-8000-000000000001', current_date, 'Review fixes', false,
       (select id from public.workspace_stages where workspace_id = :ws_ls and tag = 'new'), :a_reception, :a_reception;

-- ======================================================================== B1: no future day
select is(pg_temp.mtry(:a_cashier, 'close_day', jsonb_build_object('branch_id', :a_branch_parent,
  'business_date', app.tenant_today(:tenant_a), 'counted_amount', '0', 'difference_reason', 'Review test',
  'request_key', pg_temp.k()) || pg_temp.close_confirmed(:a_branch_parent, app.tenant_today(:tenant_a))), 'ok', 'B1: today can be closed (evening money then counts for tomorrow)');
select is(app.money_open_date(:tenant_a, :a_branch_parent), app.tenant_today(:tenant_a) + 1,
  'B1: the open day is now tomorrow');
select is(pg_temp.mtry(:a_cashier, 'close_day', jsonb_build_object('branch_id', :a_branch_parent,
  'business_date', app.tenant_today(:tenant_a) + 1, 'counted_amount', '0', 'request_key', pg_temp.k())), 'day_not_started',
  'B1: tomorrow cannot be closed today, even though it is the open day');
select is((select count(*) from public.day_closes where branch_id = :a_branch_parent
           and business_date > app.tenant_today(:tenant_a)), 0::bigint, 'B1: no close is ever dated in the future');

-- ======================================================================== S1: advance under DL-012
update public.tenant_settings set is_completion_assigned_only = true where tenant_id = :tenant_a;
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000001', 'advance', 'cash', '10')), 'assigned_only',
  'S1: with the switch on, the desk cannot take an advance on a job someone is on');
select is(pg_temp.mtry(:a_field2, 'record_payment', pg_temp.pay('LS-000001', 'advance', 'upi', '10')), 'ok',
  'S1: the assigned field person still can');
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000888', 'advance', 'upi', '10')), 'ok',
  'S1: an advance on a job nobody is on stays open at the desk');
select is(pg_temp.read_as(:a_reception, format('select public.money_job_panel(%L)', pg_temp.job('LS-000001'))) -> 'can' ->> 'advance',
  'false', 'S1: the panel hides "Take advance" from the desk');
select is(pg_temp.read_as(:a_field2, format('select public.money_job_panel(%L)', pg_temp.job('LS-000001'))) -> 'can' ->> 'advance',
  'true', 'S1: and shows it to the assigned person');
update public.tenant_settings set is_completion_assigned_only = false where tenant_id = :tenant_a;

-- ======================================================================== S2: advance capped at the bill
select is(pg_temp.due('LS-000001'), 740.00::numeric, 'the trip owes 740');
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000001', 'advance', 'upi', '999999')), 'more_than_due',
  'S2: once the bill has invoice rows, an advance cannot be more than the balance due');
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000001', 'advance', 'upi', '740')), 'ok',
  'S2: the whole balance is fine');
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000001', 'advance', 'upi', '1')), 'nothing_due',
  'S2: nothing more once it is paid');
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000888', 'advance', 'upi', '5000')), 'ok',
  'S2: before any invoice row the bill is not known, so the advance stays open');
select is(pg_temp.mtry(:a_reception, 'mark_no_invoice', jsonb_build_object('job_id', pg_temp.job('LS-000888'),
  'reason', 'Nothing to bill', 'request_key', pg_temp.k())), 'ok', 'a job marked "No invoice"');
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000888', 'advance', 'upi', '1')), 'nothing_due',
  'S2: "No invoice" makes the bill known too');

-- ======================================================================== S3: the collector is told
select is(pg_temp.mtry(:a_reception, 'add_invoice_row', jsonb_build_object('job_id', pg_temp.job('LS-000001'),
  'invoice_number', 'INV-R1', 'amount', '5000', 'request_key', pg_temp.k())), 'ok', 'more on the bill');
delete from public.notifications where recipient_staff_id = :a_field2;
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000001', 'advance', 'cash', '4000',
  jsonb_build_object('collected_by_staff_id', :a_field2))), 'ok', 'the desk books 4,000 cash as collected by field staff 2');
select is((select count(*) from public.notifications n where n.recipient_staff_id = :a_field2
           and n.event_key = 'money.cash_recorded_for_you' and (n.params ->> 'amount')::numeric = 4000
           and n.params ->> 'job_number' = 'LS-000001' and n.params ->> 'by' = 'Demo Receptionist'
           and n.link_path = '/field/cash'), 1::bigint,
  'S3: field staff 2 is told 4,000 was recorded as collected by them, and by whom');
select is(pg_temp.mtry(:a_field2, 'record_payment', pg_temp.pay('LS-000001', 'advance', 'cash', '100')), 'ok',
  'field staff 2 records their own cash');
select is((select count(*) from public.notifications n where n.recipient_staff_id = :a_field2
           and n.event_key = 'money.cash_recorded_for_you'), 1::bigint, 'S3: nobody is told about their own entry');
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000001', 'advance', 'cash', '100')), 'ok',
  'desk cash at the desk');
select is((select count(*) from public.notifications n where n.event_key = 'money.cash_recorded_for_you'
           and n.recipient_staff_id = :a_reception), 0::bigint, 'S3: nor about cash taken at the desk');
select ok((select bool_or(x ->> 'recorded_by' = 'Demo Receptionist')
           from jsonb_array_elements(pg_temp.read_as(:a_field2, 'select public.money_my_cash()') -> 'held') x),
  'S3: the field person''s cash screen shows who recorded it');

-- ======================================================================== S4: one override covers the trip
update public.jobs set external_driver_id = :ext_driver where job_number = 'LS-000001';
select is(pg_temp.mtry(:a_reception, 'record_payment', pg_temp.pay('LS-000001', 'advance', 'cash', '100',
  jsonb_build_object('collected_by_external_driver_id', :ext_driver))), 'ok', 'the driver collects 100');
update public.tenant_settings set external_driver_cash_limit_amount = 50 where tenant_id = :tenant_a;
update public.jobs set external_driver_id = null where job_number = 'LS-000001';
select lives_ok($$update public.jobs set external_driver_id = 'd1f10000-0000-4000-8000-000000000001'
                  where job_number in ('LS-000001', 'PD-000001')$$,
  'S4: the override recorded on one job of a trip covers every job of that trip');
select is(pg_temp.mtry(:a_manager, 'override_driver_limit', jsonb_build_object('job_id', pg_temp.job('PD-000001'),
  'external_driver_id', :ext_driver, 'reason', 'Trip')), 'ok', 'an override from any job of the trip is fine');
select is(pg_temp.read_as(:a_reception, format('select public.money_job_panel(%L)', pg_temp.job('LS-000001'))) -> 'driver_limit',
  'null'::jsonb, 'S4: the desk is not offered the override');
select is(pg_temp.read_as(:a_manager, format('select public.money_job_panel(%L)', pg_temp.job('LS-000001'))) -> 'can' ->> 'override_driver_limit',
  'true', 'S4: the branch manager is');
select ok((select bool_or((x ->> 'is_over_limit')::boolean) from jsonb_array_elements(
           pg_temp.read_as(:a_manager, format('select public.money_job_panel(%L)', pg_temp.job('LS-000001'))) -> 'driver_limit' -> 'drivers') x),
  'S4: with the branch''s drivers and who is above the limit');
select is(jsonb_array_length(pg_temp.read_as(:a_manager, format('select public.money_job_panel(%L)', pg_temp.job('PD-000001')))
          -> 'driver_limit' -> 'overrides'), 2, 'S4: and the overrides already given for the trip');
update public.tenant_settings set external_driver_cash_limit_amount = 5000 where tenant_id = :tenant_a;

-- ======================================================================== N1, N2: other branches' staff
insert into public.staff_profiles (id, tenant_id, full_name, username, mobile, role_id)
select 'd1c00000-0000-4000-8000-0000000000c9', :tenant_a, 'Child Only', 'demo.childonly', '9000000099', r.id
from public.roles r where r.tenant_id = :tenant_a and r.is_built_in and r.base_key = 'field_staff';
insert into public.staff_branches (tenant_id, staff_id, branch_id)
values (:tenant_a, 'd1c00000-0000-4000-8000-0000000000c9', :a_branch_child);
select is(pg_temp.read_as(:a_reception, format('select public.money_holder_detail(%L, %L)', :a_branch_parent,
  'd1c00000-0000-4000-8000-0000000000c9')), null::jsonb,
  'N1: the desk cannot read the cash of someone who neither works at nor holds cash for the branch');
select isnt(pg_temp.read_as(:a_reception, format('select public.money_holder_detail(%L, %L)', :a_branch_parent, :a_field2)),
  null::jsonb, 'N1: but can for their own branch''s staff');
select ok(pg_temp.read_as(:a_reception, format('select public.money_holder_detail(%L, null, %L)', :a_branch_parent, :ext_driver))
          is not null, 'N1: and for a driver who holds cash for the branch');
select is(pg_temp.read_as(:a_cashier, format('select public.money_desk_statement(%L, %L)', app.tenant_today(:tenant_a),
  :b_owner)), null::jsonb, 'N2: a Level 2 user gets nothing for a person of another company');

-- ======================================================================== N3: one driver limit rule
select is(app.money_driver_limit(:tenant_a), 5000.00::numeric, 'N3: the company limit');
select is(app.money_driver_limit('00000000-0000-4000-8000-000000000000'), 5000.00::numeric,
  'N3: the default when a company has no setting row');

select * from finish();
rollback;
