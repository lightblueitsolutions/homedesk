-- Phase 3 step 7, re-review 2 B2 of PR 73 (DL-1440): a free-delivery voucher (PR 82) and free
-- delivery (this step) on the same bill. Removing the voucher, or cancelling one job of a trip that
-- carries it, must work while free delivery is active, and the delivery fee stays off.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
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
    execute format('select public.%I($1, $2, $3, $4)', p_door) using v_session, '198.51.100.95'::inet, p_action, p_args;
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
-- The same, returning the door's data (errors are raised).
create function pg_temp.door_do(p_door text, p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v jsonb; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  execute format('select public.%I($1, $2, $3, $4)', p_door) into v using v_session, '198.51.100.95'::inet, p_action, p_args;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return v -> 'data';
end;
$$;
create function pg_temp.vo(p_user uuid, p_action text, p_args jsonb) returns text
language sql as $$ select pg_temp.door('vouchers_action', p_user, p_action, p_args) $$;
create function pg_temp.vo_do(p_user uuid, p_action text, p_args jsonb) returns jsonb
language sql as $$ select pg_temp.door_do('vouchers_action', p_user, p_action, p_args) $$;
create function pg_temp.m(p_user uuid, p_action text, p_args jsonb) returns text
language sql as $$ select pg_temp.door('money_action', p_user, p_action, p_args) $$;
create function pg_temp.o(p_user uuid, p_action text, p_args jsonb) returns text
language sql as $$ select pg_temp.door('offers_action', p_user, p_action, p_args) $$;
create function pg_temp.k() returns text language sql as $$ select gen_random_uuid()::text $$;
create function pg_temp.job(p_number text) returns uuid language sql as $$ select id from public.jobs where job_number = p_number $$;
-- A new open job (New stage) of tenant A in Lab sample, on a trip when given, with an invoice of 1,000.
create function pg_temp.new_job(p_number text, p_customer uuid, p_trip uuid default null) returns uuid
language plpgsql as $$
declare v uuid;
begin
  insert into public.jobs (tenant_id, branch_id, workspace_id, trip_id, job_number, customer_id, requested_on, needs_text,
                           is_pending_lead, stage_id, first_entry_by, created_by)
  values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001',
          'd1a00000-0000-4000-8000-000000000002', p_trip, p_number, p_customer, current_date, 'Voucher and free delivery', false,
          (select id from public.workspace_stages where workspace_id = 'd1a00000-0000-4000-8000-000000000002' and tag = 'new'),
          'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003')
  returning id into v;
  perform pg_temp.m('d1c00000-0000-4000-8000-000000000002', 'add_invoice_row',
                    jsonb_build_object('job_id', v, 'invoice_number', 'INV-' || p_number, 'amount', '1000',
                                       'request_key', pg_temp.k()));
  return v;
end;
$$;
create function pg_temp.fee(p_number text) returns numeric
language sql as $$
  select t.delivery_fee_amount from public.jobs j, app.money_bill_totals(j.tenant_id, coalesce(j.trip_id, j.id)) t
  where j.job_number = p_number
$$;
create function pg_temp.releases(p_number text) returns bigint
language sql as $$ select count(*) from public.voucher_uses where job_id = pg_temp.job(p_number) and entry_kind = 'release' $$;
create function pg_temp.give_free_delivery(p_customer uuid) returns text
language sql as $$
  select pg_temp.o('d1c00000-0000-4000-8000-000000000002', 'add_free_delivery', jsonb_build_object('customer_id', p_customer,
    'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000002'), 'reason', 'Regular customer',
    'request_key', gen_random_uuid()))
$$;

select pg_temp.vo_do(:a_owner, 'save', jsonb_build_object('name', 'Free delivery', 'kind', 'free_delivery', 'value', '',
  'max_discount', '', 'min_invoice', '', 'workspace_ids', jsonb_build_array(:ws_ls),
  'branch_ids', jsonb_build_array('d1b00000-0000-4000-8000-000000000001'), 'audience', 'everyone',
  'named_customer_ids', '[]'::jsonb, 'how_applied', 'staff_picks', 'code', '', 'is_coupon', false,
  'valid_from', now() - interval '1 hour', 'valid_to', now() + interval '30 days', 'weekdays', '[]'::jsonb,
  'time_from', '', 'time_to', '', 'budget', '', 'uses_limit', '', 'per_customer_limit', '', 'apply_role_ids', '[]'::jsonb));
create function pg_temp.apply(p_number text, p_bill text default '1000') returns text
language sql as $$
  select pg_temp.vo('d1c00000-0000-4000-8000-000000000002', 'apply', jsonb_build_object('job_id', pg_temp.job(p_number),
    'voucher_id', (select id from public.vouchers where name = 'Free delivery'), 'bill_amount', p_bill, 'request_key', pg_temp.k()))
$$;
create function pg_temp.set_fee(p_number text) returns text
language sql as $$
  select pg_temp.m('d1c00000-0000-4000-8000-000000000002', 'set_delivery_fee', jsonb_build_object('job_id', pg_temp.job(p_number),
    'is_customer_paying', true, 'amount', '60', 'request_key', pg_temp.k()))
$$;

-- ======================================================================== (a) remove the voucher
select pg_temp.new_job('LS-990801', :cust3);
select is(pg_temp.set_fee('LS-990801'), 'ok', 'a 60 delivery fee');
select is(pg_temp.apply('LS-990801'), 'ok', 'the free delivery voucher takes it off');
select is(pg_temp.give_free_delivery(:cust3), 'ok', 'then the customer is given free delivery');
select is(pg_temp.vo(:a_manager, 'remove', jsonb_build_object('job_id', pg_temp.job('LS-990801'), 'reason', 'Not needed now',
  'request_key', pg_temp.k())), 'ok', 'the manager can still remove the voucher');
select is(pg_temp.releases('LS-990801'), 1::bigint, 'the voucher use is released');
select is(pg_temp.fee('LS-990801'), 0.00::numeric, 'and the fee stays off, because free delivery covers the order');
select is((select count(*) from public.delivery_fees where job_id = pg_temp.job('LS-990801')), 2::bigint,
  'no fee row is put back: 60, then off');

-- ======================================================================== (b) cancel one job of a trip
insert into public.trips (id, tenant_id, branch_id, created_by)
values ('a7100000-0000-4000-8000-000000000801', :tenant_a, 'd1b00000-0000-4000-8000-000000000001', :a_reception);
select pg_temp.new_job('LS-990802', :cust2, 'a7100000-0000-4000-8000-000000000801');
select pg_temp.new_job('LS-990803', :cust2, 'a7100000-0000-4000-8000-000000000801');
select is(pg_temp.set_fee('LS-990802'), 'ok', 'a 60 delivery fee on the trip');
select is(pg_temp.apply('LS-990802', '2000'), 'ok', 'the free delivery voucher on the first job (trip bill 2,000)');
select is(pg_temp.give_free_delivery(:cust2), 'ok', 'then the customer is given free delivery');
select lives_ok($$
  select pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
  select public.cancel_job(pg_temp.job('LS-990802'), 'customer_cancelled', 'Customer cancelled');
$$, 'the first job can be cancelled');
select ok((select cancelled_at is not null from public.jobs where job_number = 'LS-990802'), 'it is cancelled');
select is(pg_temp.releases('LS-990802'), 1::bigint, 'its voucher use is released');
select is(pg_temp.fee('LS-990803'), 0.00::numeric, 'and the live job keeps no delivery fee (free delivery covers it)');

select * from finish();
rollback;
