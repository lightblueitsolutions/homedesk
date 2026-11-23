-- Phase 3 step 3: loyalty points (Phase 3 section 4). Settings and the payment mode, earning at
-- Completed, spending nearest expiry first with the customer's code, the no-SMS manager route,
-- giving points back, cancel and write-off reversals, corrections, the nightly expiry, the
-- commit-time line check, reads per role and two companies. Acceptance lines of section 4.3 are
-- marked [4.3]. Separation of the points table runs in 10_separation.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set cust1 '''d1d00000-0000-4000-8000-000000000001'''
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
create function pg_temp.pt(p_user uuid, p_action text, p_args jsonb) returns text
language sql as $$ select pg_temp.door('points_action', p_user, p_action, p_args) $$;
create function pg_temp.pt_do(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v jsonb; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  v := public.points_action(v_session, '198.51.100.97'::inet, p_action, p_args);
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return v -> 'data';
end;
$$;
create function pg_temp.avail(p_customer uuid) returns numeric
language sql as $$ select app.points_available(c.tenant_id, c.id) from public.customers c where c.id = p_customer $$;
create function pg_temp.balance(p_customer uuid) returns numeric
language sql as $$ select app.points_balance(c.tenant_id, c.id) from public.customers c where c.id = p_customer $$;
create function pg_temp.done(p_job uuid) returns void
language sql as $$
  update public.jobs j set stage_id = (select s.id from public.workspace_stages s where s.workspace_id = j.workspace_id and s.tag = 'completed'),
                           stage_changed_at = now(), completed_at = now(), completed_by = 'd1c00000-0000-4000-8000-000000000002'
  where j.id = p_job
$$;
create function pg_temp.settings(p_extra jsonb default '{}') returns jsonb
language sql as $$
  select jsonb_build_object('is_loyalty_on', true, 'earn_percent', '1', 'no_earn_workspace_ids', '[]'::jsonb,
                            'is_earn_on_pay_later', true, 'expiry_months', 12, 'is_voucher_with_points', false,
                            'min_redeem_points', '0') || p_extra
$$;
create function pg_temp.redeem(p_job text, p_points text, p_otp jsonb default null, p_code text default null,
                               p_key text default null) returns jsonb
language sql as $$
  select jsonb_build_object('job_id', pg_temp.job(p_job), 'points', p_points, 'request_key', coalesce(p_key, pg_temp.k()))
         || case when p_otp is null then '{}'::jsonb
                 else jsonb_build_object('otp_id', p_otp ->> 'otp_id') end
$$;
-- The server's own check of a typed code (public.sms_otp_verify, DL-973), as its own call: the mark
-- "checked in this transaction" is cleared afterwards, as a new transaction would.
create function pg_temp.verify(p_job text, p_otp jsonb, p_code text default null) returns text
language plpgsql as $$
declare v text;
begin
  select public.sms_otp_verify(j.tenant_id, (p_otp ->> 'otp_id')::uuid, 'points_redeem',
                               coalesce(p_code, substring(p_otp ->> 'text' from '[0-9]{6}')), j.customer_id, j.id)
  into v from public.jobs j where j.id = pg_temp.job(p_job);
  perform set_config('app.otp_verified_in_tx', '', true);
  return v;
end;
$$;
-- A batch written as a rule would write it (test setup only).
create function pg_temp.batch(p_customer uuid, p_points numeric, p_expires date) returns uuid
language sql as $$
  insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, expires_on, reason, business_date,
                                    request_key, created_by)
  values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', p_customer, 'correction_plus',
          p_points, p_expires, 'Test batch', current_date, gen_random_uuid(), 'd1c00000-0000-4000-8000-000000000001')
  returning id
$$;

-- ======================================================================== the door
select is(pg_temp.as_role(:a_owner, 'authenticated',
  format($$select public.points_action(%L, '1.2.3.4', 'save_settings', '{}')$$, gen_random_uuid())), '42501',
  'signed-in users cannot call the points door');
select is_empty($$
  select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'app' and p.proname like 'points\_%' and has_function_privilege('authenticated', p.oid, 'execute')
$$, 'no points action or calculation can be called directly by a signed-in user');
select is(pg_temp.as_role(:a_owner, 'authenticated',
  format($$insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, business_date, request_key)
           values (%L, %L, %L, 'correction_plus', 5, current_date, gen_random_uuid())$$, :tenant_a, :a_branch_parent, :cust3)),
  '42501', 'the Owner cannot write points directly');

-- ======================================================================== settings and the mode (DL-927)
select is((select row(is_active, is_locked) from public.payment_modes where tenant_id = :tenant_a and base_key = 'loyalty_points'),
  row(false, false), 'Loyalty Points is unlocked and off until loyalty is switched on');
select is(pg_temp.pt(:a_manager, 'save_settings', pg_temp.settings()), 'not_allowed',
  'a branch manager cannot change the loyalty settings (Owner only by default)');
select is(pg_temp.pt(:a_owner, 'save_settings', pg_temp.settings('{"earn_percent": "101"}')), 'earn_percent_invalid',
  'the percentage is from 0 to 100');
select is(pg_temp.pt(:a_owner, 'save_settings', pg_temp.settings('{"expiry_months": 0}')), 'expiry_months_invalid',
  'expiry is 1 to 120 months or never');
select is(pg_temp.pt(:a_owner, 'save_settings', pg_temp.settings(jsonb_build_object('no_earn_workspace_ids',
  jsonb_build_array('e2a00000-0000-4000-8000-000000000001')))), 'value_invalid',
  'another company''s workspace cannot be listed');
select is(pg_temp.pt(:a_owner, 'save_settings', pg_temp.settings()), 'ok', 'the Owner switches loyalty on');
select is((select is_active from public.payment_modes where tenant_id = :tenant_a and base_key = 'loyalty_points'), true,
  'and the Loyalty Points mode with it');
select is((select is_active from public.payment_modes where tenant_id = :tenant_b and base_key = 'loyalty_points'), false,
  'the other company''s mode is untouched');
select is(pg_temp.as_role(:a_owner, 'authenticated',
  $$update public.payment_modes set is_active = false where base_key = 'loyalty_points'$$), 'loyalty_switch',
  'the payment modes screen cannot switch the points mode by itself');
select ok(exists (select 1 from public.activity_log a where a.tenant_id = :tenant_a and a.record_type = 'loyalty_settings'
                  and a.ip_address = '198.51.100.94'), 'the change is in the activity log with the visitor address');

-- ======================================================================== earning (DL-928)
select pg_temp.new_job('LS-970101', :cust3, '1000');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-970101', 'final', 'cash', '1000')), 'ok', 'paid in cash');
select pg_temp.done(pg_temp.job('LS-970101'));
select is((select row(points, expires_on) from public.point_entries where job_id = pg_temp.job('LS-970101') and entry_kind = 'earn'),
  row(10.00::numeric(14,2), (app.money_open_date(:tenant_a, :a_branch_parent) + interval '12 months')::date),
  'Completed earns 1% of the recorded sale (10 points), expiring in 12 months');
select pg_temp.done(pg_temp.job('LS-970101'));
select is((select count(*) from public.point_entries where job_id = pg_temp.job('LS-970101') and entry_kind = 'earn'), 1::bigint,
  'one batch per job, however often the rule runs');

-- A workspace switched off for earning earns nothing.
select is(pg_temp.pt(:a_owner, 'save_settings', pg_temp.settings(jsonb_build_object('no_earn_workspace_ids', jsonb_build_array(:ws_ls)))),
  'ok', 'the Owner switches earning off for one workspace');
select pg_temp.new_job('LS-970102', :cust3, '500');
select pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-970102', 'final', 'cash', '500'));
select pg_temp.done(pg_temp.job('LS-970102'));
select is((select count(*) from public.point_entries where job_id = pg_temp.job('LS-970102')), 0::bigint,
  'a job of a workspace switched off earns nothing');
select pg_temp.pt(:a_owner, 'save_settings', pg_temp.settings());

-- ======================================================================== spending order [4.3]
-- Two batches expiring in "March" (soon) and "June" (later), written before the 10 earned points.
create temp table b as select pg_temp.batch(:cust3, 30, current_date + 40) as march, pg_temp.batch(:cust3, 30, current_date + 130) as june;
select is(pg_temp.avail(:cust3), 70.00::numeric, 'the customer can spend 70 points');

select pg_temp.new_job('LS-970103', :cust3, '400');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-970103', 'final', 'loyalty_points', '20')), 'points_use_redeem',
  'points cannot be taken as an ordinary payment (only with the customer''s code)');
select is(pg_temp.pt(:a_reception, 'redeem', pg_temp.redeem('LS-970103', '20')), 'points_code_missing',
  'using points needs a code while SMS can be sent');
create temp table c1 as select pg_temp.pt_do(:a_reception, 'send_code', jsonb_build_object('job_id', pg_temp.job('LS-970103'),
  'request_key', pg_temp.k())) as v;
select ok((select v ->> 'otp_id' from c1) is not null and (select v ->> 'text' from c1) ~ '[0-9]{6}',
  'the receptionist sends the customer a code (the server gets the text to hand to the gateway)');
select is((select mobile from public.sms_otps where id = (select (v ->> 'otp_id')::uuid from c1)),
  '91' || (select mobile from public.customers where id = :cust3), 'to the job''s customer''s own number');
select is(pg_temp.verify('LS-970103', (select v from c1), '000000'), 'wrong', '[4.3] a wrong code is refused');
select is((select tries::int from public.sms_otps where id = (select (v ->> 'otp_id')::uuid from c1)), 1,
  'and the try is counted (in its own call, so kept whatever happens next)');
select is(pg_temp.pt(:a_reception, 'redeem', pg_temp.redeem('LS-970103', '20', (select v from c1))), 'otp_not_verified',
  'points cannot be used with a code that was not checked right');
select is((select count(*) from public.payments p join public.jobs j on j.id = p.job_id where j.job_number = 'LS-970103'), 0::bigint,
  'nothing was paid');
select is(pg_temp.pt(:a_reception, 'redeem', pg_temp.redeem('LS-970103', '80', (select v from c1))), 'points_not_enough',
  'not more than the customer can spend');
select is(pg_temp.pt(:b_owner, 'redeem', pg_temp.redeem('LS-970103', '20', (select v from c1))), 'not_found',
  'another company cannot reach the job');
select is(pg_temp.verify('LS-970103', (select v from c1)), 'ok', 'the right code is checked');
create temp table k2 as select pg_temp.k() as k;
select is(pg_temp.pt(:a_reception, 'redeem', pg_temp.redeem('LS-970103', '40', (select v from c1), null, (select k from k2))), 'ok',
  'with the right code the receptionist uses 40 points');
select is(pg_temp.due('LS-970103'), 360.00::numeric, 'the bill now owes 360');
select is((select string_agg(e.points::text || '@' || case e.batch_id when (select march from b) then 'march'
                                                              when (select june from b) then 'june' else 'other' end, ',' order by e.points desc)
           from public.point_entries e where e.entry_kind = 'redeem' and e.job_id = pg_temp.job('LS-970103')),
  '30.00@march,10.00@june', '[4.3] the March batch is spent first, then June (nearest expiry first)');
select is(pg_temp.pt(:a_reception, 'redeem', pg_temp.redeem('LS-970103', '40', (select v from c1), null, (select k from k2))), 'ok',
  'the same tap again ...');
select is(pg_temp.avail(:cust3), 30.00::numeric, '... spends once (30 left)');
select is(pg_temp.pt(:a_reception, 'redeem', pg_temp.redeem('LS-970103', '5', (select v from c1))), 'otp_used',
  'a code works once');
select is(pg_temp.verify('LS-970103', (select v from c1)), 'used', 'and checking it again says it was used');

-- The no-SMS route (assumption 03-4): a manager uses points without a code.
update public.sms_templates set is_active = false where event_key = 'otp_points_redeem';
select is(pg_temp.pt(:a_reception, 'send_code', jsonb_build_object('job_id', pg_temp.job('LS-970103'), 'request_key', pg_temp.k())),
  'points_sms_unavailable', 'when no SMS can be sent, no code is sent');
select is(pg_temp.pt(:a_reception, 'redeem', pg_temp.redeem('LS-970103', '5')), 'points_need_manager',
  'and a receptionist cannot use points without one');
select is(pg_temp.pt(:a_manager, 'redeem', pg_temp.redeem('LS-970103', '5')), 'ok', 'a branch manager can');
select is((select reason from public.point_entries where entry_kind = 'redeem' and job_id = pg_temp.job('LS-970103')
           and points = 5), 'Used without a code by a manager (no SMS)', 'and the entry says so');
update public.sms_templates set is_active = true where event_key = 'otp_points_redeem';
select is(pg_temp.pt(:a_manager, 'redeem', pg_temp.redeem('LS-970103', '5')), 'points_code_missing',
  'once SMS works again, a code is needed again');
savepoint no_sms;
select is(pg_temp.pt(:a_reception, 'redeem', pg_temp.redeem('LS-970103', '5') || '{"no_sms": true}'), 'points_need_manager',
  'when the server says the SMS gateway is not set up, a receptionist still cannot use points without a code');
select is(pg_temp.pt(:a_manager, 'redeem', pg_temp.redeem('LS-970103', '5') || '{"no_sms": true}'), 'ok',
  'but a branch manager can');
rollback to savepoint no_sms;
select is(pg_temp.pt(:a_owner, 'save_settings', pg_temp.settings('{"min_redeem_points": "10"}')), 'ok', 'a minimum of 10 points');
update public.sms_templates set is_active = false where event_key = 'otp_points_redeem';
select is(pg_temp.pt(:a_manager, 'redeem', pg_temp.redeem('LS-970103', '5')), 'points_below_minimum', 'below it is refused');
update public.sms_templates set is_active = true where event_key = 'otp_points_redeem';
select pg_temp.pt(:a_owner, 'save_settings', pg_temp.settings());

-- ======================================================================== the line check (DL-931)
create function pg_temp.raw_points_line() returns text
language plpgsql as $$
declare v_hint text;
begin
  perform set_config('app.points_writer', 'on', true);
  insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                               collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
  select tenant_id, branch_id, job_id, bill_id, 'final', payment_mode_id, is_cash_like, 7, collected_by_staff_id,
         is_desk_collection, business_date, gen_random_uuid(), created_by
  from public.payments where job_id = (select id from public.jobs where job_number = 'LS-970103') and amount = 40;
  set constraints public.payments_points_entries immediate;
  return 'saved';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint;
  return v_hint;
end;
$$;
select is(pg_temp.raw_points_line(), 'points_entry_missing',
  'even the database owner cannot save a points line without the points leaving the customer');
set constraints public.payments_points_entries deferred;
select set_config('app.points_writer', '', true);

-- ======================================================================== giving back (DL-930)
create temp table l1 as select id from public.payments p where p.job_id = pg_temp.job('LS-970103') and p.amount = 40;
select is(pg_temp.pt(:a_reception, 'give_back', jsonb_build_object('payment_id', (select id from l1), 'points', '10',
  'reason', 'Wrong amount', 'request_key', pg_temp.k())), 'not_allowed', 'a receptionist cannot correct payments');
select is(pg_temp.pt(:a_manager, 'give_back', jsonb_build_object('payment_id', (select id from l1), 'points', '41',
  'reason', 'Wrong amount', 'request_key', pg_temp.k())), 'more_than_paid', 'not more than the line');
select is(pg_temp.pt(:a_manager, 'give_back', jsonb_build_object('payment_id', (select id from l1), 'points', '10',
  'reason', 'Wrong amount', 'request_key', pg_temp.k())), 'ok', 'a branch manager gives 10 points back');
select is(pg_temp.due('LS-970103'), 365.00::numeric, 'the bill owes 10 more (365)');
select is((select row(points, expires_on) from public.point_entries where entry_kind = 'refund' and job_id = pg_temp.job('LS-970103')),
  row(10.00::numeric(14,2), current_date + 130), 'as a refund batch expiring with the latest batch it came from');
select is(pg_temp.m(:a_manager, 'correct_payment', jsonb_build_object('payment_id', (select id from l1), 'direction', 'minus',
  'amount', '5', 'reason', 'Test', 'request_key', pg_temp.k())), 'points_use_redeem',
  'an ordinary correction cannot take points off a bill without giving them back');

-- ======================================================================== cancelling (DL-932) [4.3]
select pg_temp.login_as(:a_owner);
select public.cancel_job(pg_temp.job('LS-970103'), 'customer_cancelled', 'Customer cancelled');
select is((select coalesce(sum(signed_points), 0) from public.point_entries where job_id = pg_temp.job('LS-970103')
           and entry_kind in ('redeem', 'refund')), 0.00::numeric, 'cancelling a job paid with points gives every point back');
select is(pg_temp.due('LS-970103'), 0.00::numeric, 'and the cancelled bill shows nothing to refund');

select is(pg_temp.balance(:cust3), 70.00::numeric, 'the customer has 70 points again');
select is(pg_temp.as_role(:a_owner, 'none', format($$update public.jobs set cancelled_at = now() where id = %L$$,
  pg_temp.job('LS-970101'))), '23514', 'a Completed job can never be cancelled (so its points stay unless corrected, DL-932)');

-- ======================================================================== Pay Later write-off (DL-933)
create temp table cust4 as
  with c as (insert into public.customers (tenant_id, mobile, name, source)
             values (:tenant_a, '9811100044', 'Points Test Customer', 'phone') returning id)
  select id from c;
select pg_temp.pl(:a_owner, 'save_settings', '{"is_on": true, "default_limit": "5000"}');
select pg_temp.new_job('LS-970106', (select id from cust4), '2000');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-970106', 'final', 'pay_later', '2000')), 'ok', 'on Pay Later');
select pg_temp.done(pg_temp.job('LS-970106'));
select is((select points from public.point_entries where job_id = pg_temp.job('LS-970106') and entry_kind = 'earn'),
  20.00::numeric(14,2), 'a Pay Later job earns too (the switch is on)');
select pg_temp.new_job('LS-970105', (select id from cust4), '100');
update public.sms_templates set is_active = false where event_key = 'otp_points_redeem';
select is(pg_temp.pt(:a_manager, 'redeem', pg_temp.redeem('LS-970105', '15')), 'ok', 'the customer spends 15 of them');
update public.sms_templates set is_active = true where event_key = 'otp_points_redeem';
select is(pg_temp.pl(:a_owner, 'write_off', jsonb_build_object('customer_id', (select id from cust4), 'amount', '1000',
  'reason', 'Bad debt', 'request_key', pg_temp.k())), 'ok', 'the Owner writes off 1,000');
select is((select sum(points) from public.point_entries where job_id = pg_temp.job('LS-970106') and entry_kind = 'reverse'),
  10.00::numeric, 'and 1% of it (10 points) is reversed from what that job earned');
select is(pg_temp.pl(:a_owner, 'write_off', jsonb_build_object('customer_id', (select id from cust4), 'amount', '1000',
  'reason', 'Bad debt', 'request_key', pg_temp.k())), 'ok', 'then the other 1,000');
select is(pg_temp.balance((select id from cust4)), -15.00::numeric,
  '[4.2] points reversed after they were spent take the balance below zero by that amount (-15)');
select is(pg_temp.avail((select id from cust4)), 0.00::numeric, 'and nothing can be spent');

-- ======================================================================== advance to points (DL-940) [4.2]
select pg_temp.new_job('LS-970108', (select id from cust4), '300');
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-970108', 'advance', 'cash', '200')), 'ok', 'an advance of 200');
select pg_temp.login_as(:a_owner);
select public.cancel_job(pg_temp.job('LS-970108'), 'customer_cancelled', 'Customer cancelled');
create temp table adv0 as select pg_temp.balance((select id from cust4)) as a;
select is(pg_temp.m(:a_reception, 'record_payment', pg_temp.pay('LS-970108', 'refund', 'loyalty_points', '1',
  '{"reason": "x"}')), 'points_use_redeem', 'a points refund is made only from "advance to points"');
select is(pg_temp.pt(:a_reception, 'advance_to_points', jsonb_build_object('job_id', pg_temp.job('LS-970108'), 'points', '250',
  'reason', 'Customer asked for points', 'request_key', pg_temp.k())), 'more_than_paid', 'not more than was paid above the bill');
select is(pg_temp.pt(:a_reception, 'advance_to_points', jsonb_build_object('job_id', pg_temp.job('LS-970108'), 'points', '200',
  'request_key', pg_temp.k())), 'reason_required', 'a reason is needed');
select is(pg_temp.pt(:a_reception, 'advance_to_points', jsonb_build_object('job_id', pg_temp.job('LS-970108'), 'points', '200',
  'reason', 'Customer asked for points', 'request_key', pg_temp.k())), 'ok',
  'the cancelled job''s advance is given back as points instead of cash');
select is((select row(points, expires_on is null) from public.point_entries where entry_kind = 'advance' and job_id = pg_temp.job('LS-970108')),
  row(200.00::numeric(14,2), true), '[4.2] as a batch of 200 points that never expires');
select is(pg_temp.balance((select id from cust4)), (select a + 200 from adv0), 'the customer''s balance grows by 200');
select is(pg_temp.due('LS-970108'), 0.00::numeric, 'and nothing is left to refund on the bill');
select is((select count(*)::int from public.payments p join public.payment_modes m on m.id = p.payment_mode_id
           where p.job_id = pg_temp.job('LS-970108') and p.kind = 'refund' and m.base_key = 'loyalty_points'), 1,
  'the bill shows a refund line in Loyalty Points');

-- ======================================================================== corrections (DL-935)
select is(pg_temp.pt(:a_manager, 'correct', jsonb_build_object('customer_id', :cust3, 'direction', 'plus', 'points', '5',
  'reason', 'Goodwill', 'request_key', pg_temp.k())), 'not_allowed', 'a branch manager cannot correct points');
select is(pg_temp.pt(:a_owner, 'correct', jsonb_build_object('customer_id', :cust3, 'direction', 'plus', 'points', '5',
  'request_key', pg_temp.k())), 'reason_required', 'a correction needs a reason');
select is(pg_temp.pt(:a_owner, 'correct', jsonb_build_object('customer_id', :cust3, 'direction', 'plus', 'points', '5',
  'reason', 'Goodwill', 'request_key', pg_temp.k())), 'ok', 'the Owner adds 5');
select is(pg_temp.pt(:a_owner, 'correct', jsonb_build_object('customer_id', :cust3, 'direction', 'minus', 'points', '500',
  'reason', 'Mistake', 'request_key', pg_temp.k())), 'points_not_enough', 'not more than can be spent');
select is(pg_temp.pt(:a_owner, 'correct', jsonb_build_object('customer_id', :cust3, 'direction', 'minus', 'points', '15',
  'reason', 'Mistake', 'request_key', pg_temp.k())), 'ok', 'the Owner takes 15 away');
select is(pg_temp.balance(:cust3), 60.00::numeric, 'the customer has 60');
select is(pg_temp.pt(:b_owner, 'correct', jsonb_build_object('customer_id', :cust3, 'direction', 'plus', 'points', '5',
  'reason', 'x', 'request_key', pg_temp.k())), 'not_found', 'another company cannot reach the customer');

-- ======================================================================== expiry (DL-934)
create temp table old as select pg_temp.batch(:cust3, 8, current_date - 1) as id;
select ok(app.run_points_expiry() >= 1, 'the nightly run finds the batch that expired yesterday');
select is((select points from public.point_entries where batch_id = (select id from old) and entry_kind = 'expire'),
  8.00::numeric(14,2), 'and writes it off');
select lives_ok('select app.run_points_expiry()', 'running it again ...');
select is((select count(*) from public.point_entries where batch_id = (select id from old) and entry_kind = 'expire'), 1::bigint,
  '... writes nothing twice');
select is(pg_temp.balance(:cust3), 60.00::numeric, 'the balance is unchanged by the expired batch');

-- ======================================================================== never edited [4.3]
select is(pg_temp.as_role(:a_owner, 'authenticated', $$update public.point_entries set points = 1$$), '42501',
  '[4.3] the Owner cannot edit points');
select is(pg_temp.as_role(:a_owner, 'authenticated', $$delete from public.point_entries$$), '42501',
  '[4.3] nor delete them');
select is(pg_temp.as_role(:a_owner, 'service_role', $$update public.point_entries set points = 1$$), '42501',
  'nor can the server key');
select throws_ok($$update public.point_entries set points = 1$$, null, null, 'nor the database owner (append-only rule)');
select throws_ok($$delete from public.point_entries$$, null, null, 'nor delete them');

-- ======================================================================== reads (DL-937)
select is((pg_temp.read_as(:a_reception, format('select public.points_customer(%L)', :cust3)) ->> 'balance')::numeric, 60.00::numeric,
  'the desk reads a customer''s points');
select is(pg_temp.read_as(:a_field1, format('select public.points_customer(%L)', :cust3)), null,
  'field staff do not read the points list');
select is(pg_temp.read_as(:b_owner, format('select public.points_customer(%L)', :cust3)), null,
  'another company reads nothing');
select is(jsonb_array_length(pg_temp.read_as(:a_reception, format('select public.points_customer(%L)', (select id from cust4))) -> 'entries'),
  5, 'the list shows the earned batch, the use, both reversals and the advance batch');
select pg_temp.new_job('LS-970107', :cust3, '300');
select is(pg_temp.read_as(:a_reception, format('select public.points_for_job(%L)', pg_temp.job('LS-970107')))
          - 'mobile_masked' - 'lines',
  jsonb_build_object('is_on', true, 'may_use', true, 'available', 60.00, 'min_redeem', 0.00, 'can_send_code', true,
                     'is_manager', false, 'is_number_pending', false),
  'the payment panel learns what the customer can spend and that a code can be sent');
select ok(pg_temp.read_as(:a_reception, format('select public.points_for_job(%L)', pg_temp.job('LS-970107'))) ->> 'mobile_masked' ~ '•••••',
  'with the number masked');
select is(pg_temp.read_as(:b_owner, format('select public.points_for_job(%L)', pg_temp.job('LS-970107'))), null,
  'another company learns nothing about the job');

select * from finish();
rollback;
