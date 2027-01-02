-- Day-end close (DL-5720 to DL-5739, card TC-P22M3-04; docs/bills-and-day-close.md): the page's
-- groups and their confirmation, the notice to everyone still holding cash, the managers' one line, orders
-- not finished at the day end, a closed day that never changes, and one set of figures on every page.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set ext_driver '''d1f10000-0000-4000-8000-000000000001'''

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
create function pg_temp.job(p_number text) returns uuid language sql as $$ select id from public.jobs where job_number = p_number $$;
create function pg_temp.mode(p_key text) returns uuid
language sql as $$ select id from public.payment_modes where tenant_id = 'd1000000-0000-4000-8000-000000000000' and base_key = p_key $$;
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

create function pg_temp.preview() returns jsonb
language sql as $$ select pg_temp.read_as('d1c00000-0000-4000-8000-000000000004', 'select public.money_day_close_preview(''d1b00000-0000-4000-8000-000000000001'')') $$;
create function pg_temp.sheet() returns jsonb language sql as $$ select pg_temp.preview() -> 'checklist' $$;
-- Every group confirmed as shown.
create function pg_temp.all_ok() returns jsonb
language sql as $$ select jsonb_object_agg(k, '{"ok": true}'::jsonb)
  from unnest(array['orders', 'billed', 'received', 'tips', 'handed_over', 'held', 'receivables']) k $$;
create function pg_temp.close_args(p_extra jsonb default '{}') returns jsonb
language sql as $$
  select jsonb_build_object('branch_id', 'd1b00000-0000-4000-8000-000000000001', 'business_date', app.tenant_today('d1000000-0000-4000-8000-000000000000'),
                            'counted_amount', pg_temp.sheet() ->> 'expected_desk_cash', 'figures', pg_temp.sheet() ->> 'figures',
                            'groups', pg_temp.all_ok()) || p_extra
$$;

-- ======================================================================== a day with every kind of money
-- A bill of 1,250 the driver collects in cash; a bill of 900 paid 700 by UPI at the desk with 200 left; a tip
-- of 50; an order still out; an order cancelled with an advance of 150.
select pg_temp.new_job('PD-997001', :ws_pd, 'ready', :a_field1);
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('PD-997001', 'INV-1250', '1250')), 'ok', 'a bill of 1,250');
create temp table before_day as select pg_temp.sheet() as v;
update public.jobs set stage_id = (select id from public.workspace_stages where workspace_id = :ws_pd and tag = 'in_progress') where job_number = 'PD-997001';
select is(pg_temp.m(:a_field1, 'complete_and_collect', pg_temp.collect('PD-997001', pg_temp.cash('1250'))), 'ok', 'the driver collects 1,250 and finishes');
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, is_desk_collection,
                             collected_by_staff_id, business_date, request_key, created_by)
select tenant_id, branch_id, id, id, 'tip', pg_temp.mode('upi'), false, 50, true, :a_reception, app.tenant_today(:tenant_a), gen_random_uuid(), :a_reception
from public.jobs where job_number = 'PD-997001';
select pg_temp.new_job('PD-997002', :ws_pd, 'ready', :a_field2);
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('PD-997002', 'INV-900', '900')), 'ok', 'a bill of 900');
update public.jobs set stage_id = (select id from public.workspace_stages where workspace_id = :ws_pd and tag = 'in_progress') where job_number = 'PD-997002';
select is(pg_temp.m(:a_field2, 'complete_and_collect', pg_temp.collect('PD-997002',
  jsonb_build_array(jsonb_build_object('payment_mode_id', pg_temp.mode('upi'), 'amount', '700')), '{"short_reason": "Had only 700"}')), 'ok', 'paid 700 by UPI');
select pg_temp.new_job('PD-997003', :ws_pd, 'dispatched', :a_field2);

-- ======================================================================== what the page shows
create temp table sh as select pg_temp.sheet() as v;
select ok((select v -> 'finished' @> '[{"job_number": "PD-997001"}, {"job_number": "PD-997002"}]' from sh), 'orders finished today are listed');
select ok((select v -> 'unfinished' @> '[{"job_number": "PD-997003"}]' from sh), 'the order still out is on the list "Unfinished at day end"');
select ok((select not v -> 'unfinished' @> '[{"job_number": "PD-997001"}]' from sh), 'a finished order is not');
select is((select (sh.v -> 'billed' ->> 'invoices')::numeric - (b.v -> 'billed' ->> 'invoices')::numeric from sh, before_day b), 900.00, 'billed went up by 900');
select is((select sum((x ->> 'amount')::numeric) from sh, jsonb_array_elements(v -> 'received') x)
  - (select coalesce(sum((x ->> 'amount')::numeric), 0) from before_day, jsonb_array_elements(v -> 'received') x), 1950.00, 'received went up by 1,250 cash and 700 UPI');
select is((select (v ->> 'tips')::numeric from sh) - (select (v ->> 'tips')::numeric from before_day), 50.00, 'the tip of 50 is on its own line');
select is((select (v -> 'receivables' ->> 'amount')::numeric from sh) - (select (v -> 'receivables' ->> 'amount')::numeric from before_day), 200.00,
  'customers owe 200 more, after the finished orders');
select is((select x ->> 'amount' from sh, jsonb_array_elements(v -> 'field_cash') x where x ->> 'staff_id' = :a_field1), '1250.00', 'the driver holds 1,250');
select ok((select bool_and(x ? 'overdue_amount') from sh, jsonb_array_elements(v -> 'field_cash') x), 'and each person''s overdue amount is there');

-- One set of figures, to the rupee: the orders, the money overview, the cash pages and this page.
select is((select sum((x ->> 'amount')::numeric) + (v ->> 'tips')::numeric from sh, jsonb_array_elements(v -> 'received') x group by v),
  (select sum(signed_amount) from public.payments where branch_id = :a_branch_parent and business_date = app.tenant_today(:tenant_a)),
  'received and tips here equal the payments of the day');
select is((select app.money_real_received(v -> 'received') + (v ->> 'tips')::numeric from sh),
  (select sum((x ->> 'money_in')::numeric + (x ->> 'tip_amount')::numeric) from jsonb_array_elements(pg_temp.read_as(:a_manager, format('select public.money_overview_days(%L)', :a_branch_parent)) -> 'rows') x
   where (x ->> 'business_date')::date = app.tenant_today(:tenant_a)), 'and what came in is what the money overview draws');
select is((select (v -> 'billed' ->> 'invoices')::numeric from sh),
  (select sum(amount) from public.invoice_rows where branch_id = :a_branch_parent and business_date = app.tenant_today(:tenant_a)), 'billed equals the bills on the orders');
select is((select x ->> 'amount' from sh, jsonb_array_elements(v -> 'field_cash') x where x ->> 'staff_id' = :a_field1),
  (pg_temp.read_as(:a_field1, 'select public.money_my_cash()') ->> 'cash_in_hand'), 'the driver''s own Cash in hand shows the same');
select is((select x ->> 'amount' from sh, jsonb_array_elements(v -> 'field_cash') x where x ->> 'staff_id' = :a_field1),
  (select x ->> 'cash_in_hand' from jsonb_array_elements(pg_temp.read_as(:a_manager, format('select public.money_cash_overview(%L)', :a_branch_parent)) -> 'staff') x
   where x ->> 'staff_id' = :a_field1), 'and so does the cash overview');
select is((select (v -> 'receivables' ->> 'amount')::numeric from sh),
  (select sum((x ->> 'balance')::numeric) from jsonb_array_elements(pg_temp.read_as(:a_manager, format('select public.money_balance_due(%L)', :a_branch_parent)) -> 'due') x),
  'and Balance due adds up to the same');

-- ======================================================================== closing
select is(pg_temp.m(:a_reception, 'close_day', pg_temp.close_args()), 'not_allowed', 'a person without "Close the day" is refused by the database');
select is(pg_temp.m(:b_owner, 'close_day', pg_temp.close_args()), 'not_allowed', 'and so is another company');
select is(pg_temp.m(:a_cashier, 'close_day', pg_temp.close_args() - 'groups'), 'confirm_groups', 'every group must be confirmed');
select is(pg_temp.m(:a_cashier, 'close_day', pg_temp.close_args(jsonb_build_object('groups', pg_temp.all_ok() - 'held'))), 'confirm_groups', 'one missing group is enough to refuse');
select is(pg_temp.m(:a_cashier, 'close_day', pg_temp.close_args(jsonb_build_object('groups', pg_temp.all_ok() || '{"received": {"ok": false}}'))),
  'difference_reason_required', 'a group that differs needs a reason');
select is(pg_temp.m(:a_cashier, 'close_day', pg_temp.close_args(jsonb_build_object('counted_amount', ((pg_temp.sheet() ->> 'expected_desk_cash')::numeric - 50)::text))),
  'difference_reason_required', 'cash that is short needs a reason');
select is(pg_temp.m(:a_cashier, 'close_day', pg_temp.close_args('{"figures": "old"}')), 'figures_changed', 'figures that changed since the page opened stop the close');
delete from public.notifications where event_key like 'money.day_closed%';
create temp table once as select pg_temp.close_args(jsonb_build_object(
  'counted_amount', ((pg_temp.sheet() ->> 'expected_desk_cash')::numeric - 50)::text, 'difference_reason', 'Short by 50',
  'groups', pg_temp.all_ok() || '{"received": {"ok": false, "reason": "UPI list shows 200 less"}}')) || jsonb_build_object('request_key', gen_random_uuid()) as args;
select is(pg_temp.m(:a_cashier, 'close_day', (select args from once)), 'ok', 'with reasons the day closes');
select is(pg_temp.m(:a_cashier, 'close_day', (select args from once)), 'ok', 'the same close sent twice gets the same answer');

-- ======================================================================== who is told
select is((select count(*) from public.notifications where recipient_staff_id = :a_field1 and event_key = 'money.day_closed_cash_left'), 1::bigint, 'the driver gets one notice');
select is((select params ->> 'amount' from public.notifications where recipient_staff_id = :a_field1 and event_key = 'money.day_closed_cash_left'), '1250.00', 'with the amount');
select is((select params ->> 'branch' from public.notifications where recipient_staff_id = :a_field1 and event_key = 'money.day_closed_cash_left'),
  (select name from public.branches where id = :a_branch_parent), 'and the name of the location');
select is((select count(*) from public.notifications where recipient_staff_id in (:a_reception, :a_verifier) and event_key = 'money.day_closed_cash_left'), 0::bigint,
  'nobody without cash is told');
select is(pg_temp.read_as(:a_field1, 'select public.money_my_cash()') -> 'day_closed' -> 0 ->> 'amount', '1250.00', 'the notice stays on Cash in hand');
select is((select count(*) from public.notifications where recipient_staff_id = :a_manager and event_key = 'money.day_closed'), 1::bigint, 'the branch manager gets one line');
select is((select count(*) from public.notifications where recipient_staff_id = :a_owner and event_key = 'money.day_closed'), 1::bigint, 'and so does the Super Admin');
select ok((select (params ->> 'difference')::numeric = -50 and params ->> 'reason' like '%Short by 50%' and params ->> 'reason' like '%UPI list shows 200 less%'
  from public.notifications where recipient_staff_id = :a_manager and event_key = 'money.day_closed'), 'the line shows the difference and the reasons');

-- ======================================================================== a closed day never changes
create temp table closed as select to_jsonb(d) as v from public.day_closes d where branch_id = :a_branch_parent and business_date = app.tenant_today(:tenant_a);
select ok((select v -> 'checklist' -> 'unfinished' @> '[{"job_number": "PD-997003"}]' from closed), 'the list of unfinished orders is kept with the close');
select is((select v -> 'groups' -> 'received' ->> 'reason' from closed), 'UPI list shows 200 less', 'and so is what was confirmed');
create temp table att (r jsonb);
do $$ declare v jsonb; begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
  v := pg_temp.money('start_handover', jsonb_build_object('branch_id', 'd1b00000-0000-4000-8000-000000000001', 'from_staff_id', 'd1c00000-0000-4000-8000-000000000006',
                     'counted_amount', '1250', 'request_key', gen_random_uuid()));
  insert into att values (v);
end $$;
select is(pg_temp.m(:a_field1, 'confirm_handover', (select jsonb_build_object('attempt_id', r ->> 'attempt_id', 'code', r ->> 'code') from att)), 'ok',
  'the next morning the driver hands over the 1,250');
select is(pg_temp.read_as(:a_field1, 'select public.money_my_cash()') ->> 'cash_in_hand', '0.00', 'and holds nothing');
select is(pg_temp.read_as(:a_field1, 'select public.money_my_cash()') ->> 'day_closed', '[]', 'the notice is gone');
select is((select to_jsonb(d) from public.day_closes d where d.id = (select (v ->> 'id')::uuid from closed)), (select v from closed), 'the closed day is unchanged');
select is(pg_temp.m(:a_field1, 'start_handover', jsonb_build_object('branch_id', :a_branch_parent, 'from_staff_id', :a_field1, 'counted_amount', '1')), 'not_allowed',
  'a field person cannot receive cash');
select is(pg_temp.m(:a_cashier, 'start_handover', jsonb_build_object('branch_id', :a_branch_parent, 'from_staff_id', :a_cashier, 'counted_amount', '1')), 'staff_invalid',
  'and nobody receives their own');

-- ======================================================================== not closed by the set time
delete from public.notifications where event_key = 'money.day_not_closed';
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, is_desk_collection,
                             collected_by_staff_id, business_date, request_key, created_by)
select tenant_id, branch_id, id, id, 'advance', pg_temp.mode('upi'), false, 10, true, :a_reception, app.tenant_today(:tenant_a) - 1, gen_random_uuid(), :a_reception
from public.jobs where job_number = 'PD-997003';
update public.tenant_settings set day_close_alert_at = '09:30' where tenant_id = :tenant_a;
create function pg_temp.at_time(p_time time) returns timestamptz
language sql as $$ select (app.tenant_today('d1000000-0000-4000-8000-000000000000') + p_time) at time zone 'Asia/Kolkata' $$;
select app.run_money_reminders(pg_temp.at_time('09:20'));
select is((select count(*) from public.notifications where event_key = 'money.day_not_closed' and tenant_id = :tenant_a and record_id = :a_branch_parent), 0::bigint, 'before the set time nobody is told');
select app.run_money_reminders(pg_temp.at_time('09:40'));
select is((select count(*) from public.notifications where event_key = 'money.day_not_closed' and recipient_staff_id = :a_owner and record_id = :a_branch_parent), 1::bigint, 'after it the Super Admin is told');
select is((select count(*) from public.notifications where event_key = 'money.day_not_closed' and recipient_staff_id = :a_manager and record_id = :a_branch_parent), 1::bigint, 'and the branch manager');
select app.run_money_reminders(pg_temp.at_time('10:40'));
select is((select count(*) from public.notifications where event_key = 'money.day_not_closed' and recipient_staff_id = :a_owner and record_id = :a_branch_parent), 1::bigint, 'only once');

-- ======================================================================== when the alert goes out (DL-5726)
select is(pg_temp.m(:a_manager, 'set_day_close_alert', '{"at": "09:30"}'), 'not_allowed', 'only the Owner sets the time of the "not closed" alert');
select is(pg_temp.m(:a_owner, 'set_day_close_alert', '{"at": "late"}'), 'value_invalid', 'a time of day is needed');
select is(pg_temp.m(:a_owner, 'set_day_close_alert', '{"at": "09:30"}'), 'ok', 'the Owner sets it');
select is((select string_agg(to_char(day_close_alert_at, 'HH24:MI'), ',' order by tenant_id = :tenant_a desc) from public.tenant_settings where tenant_id in (:tenant_a, :tenant_b)),
  '09:30,07:00', 'for their own company only');

-- ======================================================================== review of 26 Dec 2026
-- A time close to midnight still works: the alert has the whole day after it to go out.
select is(pg_temp.m(:a_owner, 'set_day_close_alert', '{"at": "23:50"}'), 'ok', 'a late time');
delete from public.notifications where event_key = 'money.day_not_closed';
delete from app.money_reminders_sent where kind = 'day_not_closed';
select app.run_money_reminders(pg_temp.at_time('23:45'));
select is((select count(*) from public.notifications where event_key = 'money.day_not_closed' and recipient_staff_id = :a_owner and record_id = :a_branch_parent
  and params ->> 'day' = (app.tenant_today(:tenant_a) - 1)::text), 0::bigint, 'not yet at 23:45');
select app.run_money_reminders(pg_temp.at_time('23:59') + interval '6 minutes');
select is((select count(*) from public.notifications where event_key = 'money.day_not_closed' and recipient_staff_id = :a_owner and record_id = :a_branch_parent
  and params ->> 'day' = (app.tenant_today(:tenant_a) - 1)::text), 1::bigint, 'the run just after midnight tells about that day');

-- A day with a bill and no payment is a day to close.
insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount, business_date, request_key, created_by)
select tenant_id, branch_id, id, id, 'invoice', 'OLD-1', 70, app.tenant_today(:tenant_a) - 4, gen_random_uuid(), :a_reception from public.jobs where job_number = 'PD-997003';
select app.run_money_reminders((app.tenant_today(:tenant_a) - 3 + time '23:55') at time zone 'Asia/Kolkata');
select is((select count(*) from public.notifications where event_key = 'money.day_not_closed' and recipient_staff_id = :a_owner and record_id = :a_branch_parent
  and params ->> 'day' = (app.tenant_today(:tenant_a) - 4)::text), 1::bigint, 'a day with only a bill is reported too');

-- "Billed" is what was written that day. A later cancellation does not rewrite a day (agreed with the reports).
create temp table b0 as select app.money_day_checklist(:tenant_a, :a_branch_parent, app.tenant_today(:tenant_a) + 1) -> 'billed' as v;
select pg_temp.new_job('PD-997010', :ws_pd, 'ready', :a_field2);
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('PD-997010', 'INV-10', '400')), 'ok', 'after the close a bill of 400 belongs to the next day');
insert into public.urgent_surcharges (tenant_id, branch_id, job_id, bill_id, is_urgent, amount, business_date, request_key, created_at, created_by)
select tenant_id, branch_id, id, id, true, 100, app.tenant_today(:tenant_a) + 1, gen_random_uuid(), clock_timestamp(), :a_reception from public.jobs where job_number = 'PD-997010';
create temp table b1 as select app.money_day_checklist(:tenant_a, :a_branch_parent, app.tenant_today(:tenant_a) + 1) -> 'billed' as v;
select is((select (b1.v ->> 'invoices')::numeric - (b0.v ->> 'invoices')::numeric from b0, b1), 400.00, 'billed goes up by 400');
select is((select (b1.v ->> 'surcharges')::numeric - (b0.v ->> 'surcharges')::numeric from b0, b1), 100.00, 'and the surcharge of 100 is a line of its own');
update public.jobs set cancelled_at = now(), cancel_reason = 'customer_cancelled',
  stage_id = (select id from public.workspace_stages where workspace_id = :ws_pd and tag = 'cancelled') where job_number = 'PD-997010';
create temp table b2 as select app.money_day_checklist(:tenant_a, :a_branch_parent, app.tenant_today(:tenant_a) + 1) -> 'billed' as v;
select is((select v ->> 'invoices' from b2), (select v ->> 'invoices' from b1), 'after the cancellation it is still counted');
select is((select (b2.v ->> 'cancelled')::numeric - (b0.v ->> 'cancelled')::numeric from b0, b2), 400.00, 'and the page says that 400 of it was cancelled');

-- The mark of the figures knows its location and day, and the money to give back.
select isnt((select app.money_day_checklist(:tenant_a, :a_branch_child, app.tenant_today(:tenant_a) - 40) ->> 'figures'),
  (select app.money_day_checklist(:tenant_a, :a_branch_child, app.tenant_today(:tenant_a) - 41) ->> 'figures'), 'two quiet days have two marks');
select isnt(app.money_day_stamp('{"give_back": [{"amount": 5}]}'), app.money_day_stamp('{"give_back": []}'), 'money to give back is part of the mark');

-- An order finished in the moment of the close is on one of the two lists.
select pg_temp.new_job('PD-997011', :ws_pd, 'in_progress', :a_field2);
update public.jobs set completed_at = (select created_at - interval '2 seconds' from public.day_closes where branch_id = :a_branch_parent and business_date = app.tenant_today(:tenant_a)),
  completed_by = :a_field2, stage_id = (select id from public.workspace_stages where workspace_id = :ws_pd and tag = 'completed') where job_number = 'PD-997011';
create temp table nx as select app.money_day_checklist(:tenant_a, :a_branch_parent, app.tenant_today(:tenant_a) + 1) -> 'finished' as v;
select ok((select v @> '[{"job_number": "PD-997011"}]' from nx), 'missed by the close, it is on the next day''s list');
select ok((select not v @> '[{"job_number": "PD-997001"}]' from nx), 'and one the close had is not there twice');

-- The managers' line counts money, not credit.
select is(app.money_real_received(jsonb_build_array(jsonb_build_object('mode_id', pg_temp.mode('cash'), 'amount', 100), jsonb_build_object('mode_id', pg_temp.mode('pay_later'), 'amount', 40))),
  100::numeric, 'Pay Later is not money received');

-- ======================================================================== second review of 26 Dec 2026
-- Cash collected after a close and a handover is not what was left at that close. (All of this test happens in
-- one moment, so the close is put an hour back.)
alter table public.day_closes disable trigger user;
update public.day_closes set created_at = created_at - interval '1 hour' where branch_id = :a_branch_parent;
alter table public.day_closes enable trigger user;
select pg_temp.new_job('PD-997020', :ws_pd, 'ready', :a_field1);
select is(pg_temp.m(:a_reception, 'add_invoice_row', pg_temp.bill('PD-997020', 'INV-20', '60')), 'ok', 'a bill of 60');
update public.jobs set stage_id = (select id from public.workspace_stages where workspace_id = :ws_pd and tag = 'in_progress') where job_number = 'PD-997020';
select is(pg_temp.m(:a_field1, 'complete_and_collect', pg_temp.collect('PD-997020', pg_temp.cash('60'))), 'ok', 'the driver collects 60 after handing over');
select is(pg_temp.read_as(:a_field1, 'select public.money_my_cash()') ->> 'cash_in_hand', '60.00', 'and holds 60');
select is(pg_temp.read_as(:a_field1, 'select public.money_my_cash()') ->> 'day_closed', '[]', 'no notice of the old close comes back');

-- Each location lists the people who hold cash from it.
select ok(app.money_day_checklist(:tenant_a, :a_branch_parent, app.tenant_today(:tenant_a) + 1) -> 'field_cash' @> jsonb_build_array(jsonb_build_object('staff_id', :a_field1)),
  'the 60 is listed where it was collected');
select ok(not app.money_day_checklist(:tenant_a, :a_branch_child, app.tenant_today(:tenant_a) + 1) -> 'field_cash' @> jsonb_build_array(jsonb_build_object('staff_id', :a_field1)),
  'and not at another location');
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, is_desk_collection,
                             collected_by_staff_id, business_date, request_key, created_at, created_by)
select tenant_id, :a_branch_child, id, id, 'advance', pg_temp.mode('cash'), true, 10, false, :a_field1, app.tenant_today(:tenant_a) - 9, gen_random_uuid(),
       now() - interval '9 days', :a_reception from public.jobs where job_number = 'PD-997020';
select is(app.money_holds_from_branch(:tenant_a, :a_field1, null, :a_branch_child, 1310), false, 'cash of long ago at the other location is no longer in hand');
select is(app.money_holds_from_branch(:tenant_a, :a_field1, null, :a_branch_child, 1311), true, 'unless they hold more than the 1,250 and 60 they collected since');

select * from finish();
rollback;
