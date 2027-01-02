-- Points and bill numbers are counted once (DL-6051, card TC-P22M13-33).
begin;
\ir _fixtures.psql

select plan(17);

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''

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
create function pg_temp.job(p_number text) returns uuid language sql security definer as $$ select id from public.jobs where job_number = p_number $$;
create function pg_temp.mode(p_key text) returns uuid
language sql security definer as $$ select id from public.payment_modes where tenant_id = 'd1000000-0000-4000-8000-000000000000' and base_key = p_key $$;
create function pg_temp.new_job(p_number text) returns uuid
language sql as $$
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, requested_on, needs_text, is_pending_lead, stage_id, first_entry_by, created_by)
  values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', 'd1a00000-0000-4000-8000-000000000001', p_number,
          'd1d00000-0000-4000-8000-000000000001', app.tenant_today('d1000000-0000-4000-8000-000000000000'), 'Correction test', false,
          (select id from public.workspace_stages where workspace_id = 'd1a00000-0000-4000-8000-000000000001' and tag = 'new'),
          'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003') returning id $$;
-- What the customer has paid for the order, all lines together.
create function pg_temp.paid(p_number text) returns numeric
language sql as $$ select coalesce(sum(signed_amount), 0) from public.payments where job_id = pg_temp.job(p_number) $$;
create function pg_temp.line(p_number text, p_kind text) returns uuid
language sql security definer as $$ select id from public.payments where job_id = pg_temp.job(p_number) and kind = p_kind order by created_at, id limit 1 $$;
create function pg_temp.pay(p_number text, p_kind text, p_mode text, p_amount text) returns text
language sql as $$ select pg_temp.act('d1c00000-0000-4000-8000-000000000001', 'money_action', 'record_payment', jsonb_build_object(
  'job_id', pg_temp.job(p_number), 'kind', p_kind, 'amount', p_amount, 'payment_mode_id', pg_temp.mode(p_mode), 'reason', 'Test')) $$;
create function pg_temp.correct(p_line uuid, p_direction text, p_amount text, p_mode text default null) returns text
language sql as $$ select pg_temp.act('d1c00000-0000-4000-8000-000000000001', 'money_action', 'correct_payment', jsonb_strip_nulls(jsonb_build_object(
  'payment_id', p_line, 'direction', p_direction, 'amount', p_amount, 'payment_mode_id', pg_temp.mode(p_mode), 'reason', 'Typed wrong'))) $$;

create function pg_temp.bill(p_number text, p_bill text, p_amount text) returns text
language sql as $$ select pg_temp.act('d1c00000-0000-4000-8000-000000000001', 'money_action', 'add_invoice_row', jsonb_build_object(
  'job_id', pg_temp.job(p_number), 'invoice_number', p_bill, 'amount', p_amount)) $$;
create function pg_temp.paid_with_points() returns numeric language plpgsql as $$
declare v jsonb; v_today date := app.tenant_today('d1000000-0000-4000-8000-000000000000');
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
  v := public.report_month_statement(date_trunc('month', v_today)::date, v_today, 'd1b00000-0000-4000-8000-000000000001');
  perform set_config('request.jwt.claims', '', true);
  return (v #>> '{discounts,points}')::numeric;
end;
$$;

-- ------------------------------------------------------------------ an invoice number on an order
select pg_temp.new_job('PD-994101');
select pg_temp.new_job('PD-994102');
select is(pg_temp.bill('PD-994101', 'INV-7', '300'), 'ok', 'an invoice is entered');
select is(pg_temp.bill('PD-994101', 'inv-7', '300'), 'invoice_number_used', 'the same number again on that order is refused, however it is typed');
select is((select sum(amount) from public.invoice_rows where job_id = pg_temp.job('PD-994101')), 300.00, 'so the bill is not doubled');
select is(pg_temp.bill('PD-994101', 'INV - 7', '300'), 'invoice_number_used', 'also with spaces in it');
select is(pg_temp.bill('PD-994101', 'INV-8', '50'), 'ok', 'another number is fine');
select is(pg_temp.bill('PD-994102', 'INV-7', '80'), 'ok', 'and so is the same number on another order');
select is(pg_temp.act(:a_owner, 'money_action', 'correct_invoice_row', jsonb_build_object('row_id', (select id from public.invoice_rows where job_id = pg_temp.job('PD-994101') and invoice_number = 'INV-7'),
  'direction', 'minus', 'amount', '300', 'reason', 'Wrong order')), 'ok', 'a line that is taken down to nothing');
select is(pg_temp.bill('PD-994101', 'INV-7', '310'), 'ok', 'does not stand in the way of entering it again');
select is(pg_temp.act(:a_owner, 'money_action', 'correct_invoice_row', jsonb_build_object('row_id', (select corrects_row_id from public.invoice_rows where job_id = pg_temp.job('PD-994101') and corrects_row_id is not null),
  'direction', 'plus', 'amount', '300', 'reason', 'Raised again')), 'invoice_number_used', 'and is not raised again while the number stands on the new line');

create function pg_temp.rename(p_from text, p_to text) returns text
language sql as $$ select pg_temp.act('d1c00000-0000-4000-8000-000000000001', 'money_action', 'set_invoice_number', jsonb_build_object(
  'row_id', (select id from public.invoice_rows where job_id = pg_temp.job('PD-994101') and invoice_number = p_from), 'invoice_number', p_to)) $$;
select is(pg_temp.rename('INV-8', 'inv-7'), 'invoice_number_used', 'nor can another line get that number afterwards');
select is(pg_temp.rename('INV-8', 'inv-8'), 'ok', 'a line may change how its own number is written');

-- ------------------------------------------------------------------ an advance that becomes points
create temp table before as select pg_temp.paid_with_points() as points;
update public.loyalty_settings set is_loyalty_on = true where tenant_id = :tenant_a;
select pg_temp.new_job('PD-994103');
select is(pg_temp.pay('PD-994103', 'advance', 'cash', '500'), 'ok', 'an advance of 500');
select is(pg_temp.act(:a_owner, 'jobs_action', 'cancel_job', jsonb_build_object('job_id', pg_temp.job('PD-994103'), 'reason', 'customer_cancelled')), 'ok', 'the order is cancelled');
select is(pg_temp.act(:a_owner, 'points_action', 'advance_to_points', jsonb_build_object('job_id', pg_temp.job('PD-994103'), 'points', '500', 'reason', 'Kept as points')), 'ok', 'and the advance kept as points');
select is(pg_temp.paid_with_points(), (select points from before), 'the month-end statement does not count that as less paid with points');
select pg_temp.new_job('PD-994104');
select is(pg_temp.bill('PD-994104', 'INV-9', '100'), 'ok', 'another order of the same customer');
set local session_replication_role = replica;
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
values (:tenant_a, :a_branch_parent, pg_temp.job('PD-994104'), pg_temp.job('PD-994104'), 'final', pg_temp.mode('loyalty_points'), false, 40, :a_owner, true, app.tenant_today(:tenant_a), gen_random_uuid(), :a_owner);
set local session_replication_role = origin;
select is(pg_temp.paid_with_points(), (select points + 40 from before), 'of which 40 is paid with points, is counted');

select * from finish();
rollback;
