-- M4B, card TC-P22M4-07 (DL-5934): Record settlement on the Pay Later list. It pays what the list shows for the customer,
-- through the settlement of the customer's page, and is shared over the orders by the rule of the bills (DL-5709).
begin;
\ir _fixtures.psql

select plan(16);

\set cust '''d1d00000-0000-4000-8000-000000000003'''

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

create function pg_temp.unpaid(p_number text) returns numeric language sql as $$
  select n.unpaid from public.jobs j, app.money_pay_later_not_paid(j.tenant_id, app.money_bill_id(j)) n where j.job_number = p_number $$;
create function pg_temp.row_of(p_user uuid) returns jsonb language sql as $$
  select r from jsonb_array_elements(pg_temp.read_as(p_user, 'select public.pay_later_list(null, true)') -> 'rows') r
  where r ->> 'customer_id' = 'd1d00000-0000-4000-8000-000000000003' $$;

select is(pg_temp.pl(:a_owner, 'save_settings', '{"is_on": true, "default_limit": "1000"}'), 'ok', 'Pay Later is on');
select pg_temp.new_job('LS-950001', :cust, '300'), pg_temp.new_job('LS-950002', :cust, '200');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-950001', 'final', 'pay_later', '300')), 'ok', 'one order on Pay Later');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-950002', 'final', 'pay_later', '200')), 'ok', 'and a second');
select is(pg_temp.row_of(:a_reception) ->> 'balance', '500.00', 'the list shows both together');

-- What the button does: read the customer, then pay the whole amount.
create temp table c as select pg_temp.read_as(:a_reception, format('select public.pay_later_customer(%L)', :cust)) as v;
select is((select v ->> 'balance' from c), '500.00', 'the window offers what the list shows');
select is((select v #>> '{can,settle}' from c), 'true', 'to the front desk, who may record payments');
select is(pg_temp.read_as(:a_field1, format('select public.pay_later_customer(%L)', :cust)) #>> '{can,settle}', null, 'not to field staff');
select is(pg_temp.settle(:a_reception, :cust, (select v ->> 'balance' from c)), 'ok', 'paid off');
select is(pg_temp.bal(:cust), 0.00::numeric, 'nothing is owed any more');
select is(pg_temp.row_of(:a_reception), null, 'and the customer leaves the list');
select is(pg_temp.unpaid('LS-950001') + pg_temp.unpaid('LS-950002'), 0.00::numeric, 'the money covers both orders');

-- One of the two is cancelled afterwards.
select pg_temp.login_as(:a_manager);
select public.cancel_job(pg_temp.job('LS-950001'), 'customer_cancelled', 'Customer cancelled');
select is(pg_temp.bal(:cust), 0.00::numeric, 'the balance stays at nothing: that order was paid off, so no debt is taken back');
select is((select count(*) from public.wallet_entries where customer_id = :cust and entry_kind = 'cancel_reversal'), 0::bigint, 'and none is written');
select is(pg_temp.due('LS-950001'), -300.00::numeric, 'its bill says that 300 goes back to the customer');
select is(pg_temp.due('LS-950002'), 0.00::numeric, 'the other order is not touched');
select is(pg_temp.unpaid('LS-950002'), 0.00::numeric, 'and stays paid off');

select * from finish();
rollback;
