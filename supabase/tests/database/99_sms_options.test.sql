-- Phase 3 step 14: SMS options (section 14, Tier C list item 10). Decisions DL-1550 to DL-1569.
-- Covers: link texts ({#url#}, link hidden in the stored copy), the third cancellation choice
-- (without a code: waits for a manager; with the customer's code: cancelled at once; the code is
-- for that job only, used once), change of mobile with a code to the NEW number (needed only while
-- the switch is on and SMS can be sent; cannot be skipped by calling the old function), rating and
-- tracking link by SMS (switches, same people as WhatsApp, repeats, 2-minute guard, credits), the
-- Owner's switches, what staff may read, rights, and two-company separation.
begin;
\ir _fixtures.psql

select plan(76);

\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set ws_iv '''d1a00000-0000-4000-8000-000000000003'''
\set van '''d1f00000-0000-4000-8000-000000000001'''

-- Registered texts for the four events (the fixture has the points code text only).
insert into public.sms_templates (event_key, language, dlt_template_id, body) values
  ('otp_cancel', 'en', '1107000000000000011', 'Your code to cancel your order is {#var#}. Valid 10 minutes. -HomeDesk'),
  ('otp_mobile_change', 'en', '1107000000000000012', 'Your code to confirm this number is {#var#}. -HomeDesk'),
  ('rating_link', 'en', '1107000000000000013', 'Rate your visit by {#var#}: {#url#} -HomeDesk'),
  ('tracking_link', 'en', '1107000000000000014', 'Track your order: {#url#} -HomeDesk');

-- The SMS options door as the server calls it: a live session of the user, the service role.
-- Returns 'ok <data>' or the rule key (HINT), else the error code.
create function pg_temp.opt(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare
  v_session uuid := gen_random_uuid();
  v_out jsonb; v_hint text; v_state text;
begin
  insert into app_auth.sessions (session_id, user_id, kind, tenant_id, staff_id, needs_code)
  select v_session, sp.user_id, 'staff', sp.tenant_id, sp.id, false from public.staff_profiles sp where sp.id = p_user;
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform set_config('role', 'service_role', true);
  begin
    v_out := public.sms_options_action(v_session, '198.18.0.14', p_action, p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    perform app.set_visitor_ip(null);
    return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return 'ok ' || coalesce((v_out -> 'data')::text, 'null');
end;
$$;

create function pg_temp.data(p text) returns jsonb
language sql as $$ select case when p like 'ok %' then substr(p, 4)::jsonb end $$;

-- 'ok', or the rule key (HINT), else the error code.
create function pg_temp.try(p_sql text) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  execute p_sql;
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
end;
$$;

-- The server's own check of a typed code (its own call, as PR 57 requires).
create function pg_temp.verify(p_otp uuid, p_purpose text, p_code text, p_customer uuid, p_job uuid default null) returns text
language plpgsql as $$
declare v text;
begin
  v := public.sms_otp_verify((select tenant_id from public.sms_otps where id = p_otp), p_otp, p_purpose, p_code, p_customer, p_job);
  -- The server's check is its own transaction; this test runs in one, so end that mark here.
  perform set_config('app.otp_verified_in_tx', 'off', true);
  return v;
end;
$$;

create function pg_temp.code_of(p jsonb) returns text
language sql as $$ select (regexp_match(p ->> 'text', '([0-9]{6})'))[1] $$;

-- A first entry made as reception through the jobs door: one Lab sample collection job (service, no
-- pending leads) for a new customer.
create function pg_temp.new_job(p_ws uuid, p_mobile text) returns uuid
language plpgsql as $$
declare v jsonb; v_session uuid := gen_random_uuid();
begin
  insert into app_auth.sessions (session_id, user_id, kind, tenant_id, staff_id, needs_code)
  select v_session, sp.user_id, 'staff', sp.tenant_id, sp.id, false
  from public.staff_profiles sp where sp.id = 'd1c00000-0000-4000-8000-000000000003';
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform set_config('role', 'service_role', true);
  v := public.jobs_action(v_session, '198.51.100.80'::inet, 'create_first_entry', jsonb_build_object('entry',
    jsonb_build_object(
      'branch_id', 'd1b00000-0000-4000-8000-000000000001', 'workspace_ids', jsonb_build_array(p_ws),
      'mobile', p_mobile, 'customer_name', 'Option Test', 'order_source', 'phone', 'needs_text', 'SMS options test',
      'new_address', jsonb_build_object('address_text', '14 Option Road', 'pin_code', '682020'))));
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return (v -> 'data' -> 'jobs' -> 0 ->> 'id')::uuid;
end;
$$;

-- A plain cancel through the jobs door (what the jobs screen does).
create function pg_temp.plain_cancel(p_user uuid, p_job uuid) returns text
language plpgsql as $$
declare v jsonb; v_session uuid := gen_random_uuid(); v_hint text; v_state text;
begin
  insert into app_auth.sessions (session_id, user_id, kind, tenant_id, staff_id, needs_code)
  select v_session, sp.user_id, 'staff', sp.tenant_id, sp.id, false from public.staff_profiles sp where sp.id = p_user;
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform set_config('role', 'service_role', true);
  begin
    v := public.jobs_action(v_session, '198.51.100.81'::inet, 'cancel_job',
                            jsonb_build_object('job_id', p_job, 'reason', 'customer_cancelled'));
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return coalesce(nullif(v_hint, ''), v_state);
  end;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return v ->> 'data';
end;
$$;

create function pg_temp.balance(p_tenant uuid) returns integer
language sql as $$ select balance_credits from public.sms_settings where tenant_id = p_tenant $$;

create temp table t (k text primary key, v text);
insert into t values
  ('j1', pg_temp.new_job(:ws_ls, '9811101401')),
  ('j2', pg_temp.new_job(:ws_ls, '9811101402')),
  ('j3', pg_temp.new_job(:ws_ls, '9811101403')),
  ('j4', pg_temp.new_job(:ws_ls, '9811101404'));
\set j1 '(select v::uuid from t where k = ''j1'')'
\set j2 '(select v::uuid from t where k = ''j2'')'
\set j3 '(select v::uuid from t where k = ''j3'')'
\set j4 '(select v::uuid from t where k = ''j4'')'
\set c1 '(select customer_id from public.jobs where id = (select v::uuid from t where k = ''j1''))'

-- ---------------------------------------------------------------------------
-- Link texts
-- ---------------------------------------------------------------------------

select is((select body_real from app.sms_fill('Rate {#var#}: {#url#}', array['Kochi', 'https://a.example/r/' || repeat('x', 32)])),
          'Rate Kochi: https://a.example/r/' || repeat('x', 32), 'a {#url#} place takes a link longer than 30 characters');
select is((select body_shown from app.sms_fill('Rate {#var#}: {#url#}', array['Kochi', 'https://a.example/r/abc'], 2)),
          'Rate Kochi: ' || repeat('•', 23), 'the stored copy hides the link');
select is(pg_temp.try($$ select app.sms_fill('Go {#url#}', array['http://a.example/r/abc']) $$), 'sms_values_invalid',
          'a link must be https');
select is(pg_temp.try($$ select app.sms_fill('Go {#var#}', array['https://a.example/r/' || repeat('x', 32)]) $$),
          'sms_values_invalid', 'a {#var#} place still takes at most 30 characters');
select is((select vals from app.smsopt_link_values('By {#var#}: {#url#}', repeat('Long trade name ', 4), 'https://a.example/r/x')),
          array[left(repeat('Long trade name ', 4), 30), 'https://a.example/r/x'], 'the trade name is cut to 30 characters');
select is(pg_temp.try($$ select app.platform_sms_add_template('{"event_key":"rating_link","dlt_template_id":"1107000000000000099","body":"Rate us {#var#} now"}') $$),
          'body_link_value', 'a link text needs a {#url#}');
select is(pg_temp.try($$ select app.platform_sms_add_template('{"event_key":"otp_cancel","dlt_template_id":"1107000000000000098","body":"Code {#var#} at {#url#}"}') $$),
          'body_one_value', 'a code text cannot carry a link');

-- ---------------------------------------------------------------------------
-- Cancellation control: "Needs customer code"
-- ---------------------------------------------------------------------------

select is(pg_temp.try($$ update public.tenant_settings set cancellation_control = 'needs_customer_code'
                         where tenant_id = 'd1000000-0000-4000-8000-000000000000' $$), 'ok',
          'the company setting takes the third choice');
select is(pg_temp.try($$ update public.tenant_settings set cancellation_control = 'by_magic'
                         where tenant_id = 'd1000000-0000-4000-8000-000000000000' $$), '23514', 'and nothing else');
select pg_temp.login_as(:a_owner);
select is(pg_temp.try($$ select app.admin_save_company_settings(
            (select to_jsonb(ts) from public.tenant_settings ts where ts.tenant_id = 'd1000000-0000-4000-8000-000000000000')
            || jsonb_build_object('display_name', 'Test Company A', 'cancellation_control', 'needs_customer_code',
                                  'support_name', 'Help', 'support_email', 'help@a.test', 'support_phone', '+919800000002')) $$),
          'ok', 'the Owner can choose it on the company settings');
select is((select cancellation_control from public.tenant_settings where tenant_id = :tenant_a), 'needs_customer_code', 'and it is saved');
select set_config('request.jwt.claims', '', true);

-- Without a code: like "Needs approval".
select is(pg_temp.plain_cancel(:a_reception, :j1), 'requested', 'without a code, reception''s cancellation waits for a manager');
select is(pg_temp.plain_cancel(:a_manager, :j2), 'cancelled', 'a manager who approves cancellations still cancels at once');

-- With the customer's code.
create temp table c1 as select pg_temp.data(pg_temp.opt(:a_reception, 'cancel_send_code',
  jsonb_build_object('job_id', :j1, 'request_key', 'c1000000-0000-4000-8000-000000000001'))) as d;
select ok((select d ->> 'otp_id' from c1) is not null, 'reception sends the customer a code for the waiting job');
select is((select d ->> 'to' from c1), '+919811101401', 'to the job''s customer mobile');
select is((select body_shown from public.sms_log where id = (select (d ->> 'sms_log_id')::uuid from c1)),
          'Your code to cancel your order is ••••••. Valid 10 minutes. -HomeDesk', 'the stored copy hides the code');
select is((select purpose || ' ' || (job_id = :j1) from public.sms_otps where id = (select (d ->> 'otp_id')::uuid from c1)),
          'cancel true', 'the code is made for this job');
select is(pg_temp.data(pg_temp.opt(:a_reception, 'cancel_send_code',
  jsonb_build_object('job_id', :j1, 'request_key', 'c1000000-0000-4000-8000-000000000001'))) ->> 'repeat', 'true',
  'the same request again sends nothing new');
select is(pg_temp.opt(:a_reception, 'cancel_with_code', jsonb_build_object('job_id', :j1, 'otp_id', (select d ->> 'otp_id' from c1),
          'reason', 'customer_cancelled')), 'otp_not_verified', 'a code the server has not checked is refused');
select is(pg_temp.verify((select (d ->> 'otp_id')::uuid from c1), 'cancel',
          case when pg_temp.code_of((select d from c1)) = '111111' then '222222' else '111111' end, :c1, :j1),
          'wrong', 'a wrong code is wrong');
select is(pg_temp.verify((select (d ->> 'otp_id')::uuid from c1), 'cancel', pg_temp.code_of((select d from c1)), :c1, :j3),
          'not_found', 'the right code checked for another job is not found');
select is(pg_temp.verify((select (d ->> 'otp_id')::uuid from c1), 'cancel', pg_temp.code_of((select d from c1)), :c1, :j1),
          'ok', 'the right code for this job is right');
select is(pg_temp.opt(:a_reception, 'cancel_with_code', jsonb_build_object('job_id', :j3, 'otp_id', (select d ->> 'otp_id' from c1),
          'reason', 'customer_cancelled')), 'otp_not_found', 'a checked code cannot cancel another job');
select is(pg_temp.opt(:a_reception, 'cancel_with_code', jsonb_build_object('job_id', :j1, 'otp_id', (select d ->> 'otp_id' from c1))),
          'reason_required', 'a reason is still needed');
select is(pg_temp.data(pg_temp.opt(:a_reception, 'cancel_with_code', jsonb_build_object('job_id', :j1,
          'otp_id', (select d ->> 'otp_id' from c1), 'reason', 'customer_cancelled'))) ->> 'outcome', 'cancelled',
          'with the customer''s code reception cancels at once, even with a request waiting');
select ok((select cancelled_at is not null from public.jobs where id = :j1), 'the job is cancelled');
select is((select count(*) from public.activity_log where record_id = :j1 and action = 'jobs.job.cancel_customer_code'),
          1::bigint, 'the activity log says the customer''s code was used');
select is(pg_temp.opt(:a_reception, 'cancel_with_code', jsonb_build_object('job_id', :j3,
          'otp_id', (select d ->> 'otp_id' from c1), 'reason', 'customer_cancelled')), 'otp_not_found',
          'a used code is not accepted again');
select is(pg_temp.opt(:a_field1, 'cancel_send_code', jsonb_build_object('job_id', :j3, 'request_key', gen_random_uuid())),
          'not_found', 'someone who cannot see the job cannot send a code');
select is(pg_temp.opt(:b_owner, 'cancel_send_code', jsonb_build_object('job_id', :j3, 'request_key', gen_random_uuid())),
          'not_found', 'another company cannot send a code for this job');
select is(pg_temp.opt(:a_reception, 'cancel_send_code', jsonb_build_object('job_id', (select id from public.jobs where job_number = 'PD-000001'),
          'request_key', gen_random_uuid())), 'cancel_code_not_needed', 'a pending lead is cancelled without a code');
update public.tenant_settings set cancellation_control = 'any_staff_with_reason' where tenant_id = :tenant_a;
select is(pg_temp.opt(:a_reception, 'cancel_send_code', jsonb_build_object('job_id', :j3, 'request_key', gen_random_uuid())),
          'cancel_code_not_needed', 'no code is sent when the company does not ask for one');
update public.tenant_settings set cancellation_control = 'needs_customer_code' where tenant_id = :tenant_a;
select ok(not has_function_privilege('authenticated', 'app.jobs_cancel_core(uuid, text, text, uuid, boolean)', 'execute'),
          'signed-in users cannot reach the cancel rules with "code checked" themselves');

-- ---------------------------------------------------------------------------
-- Change of mobile with a code to the new number
-- ---------------------------------------------------------------------------

select ok(app.smsopt_mobile_code_needed(:tenant_a), 'switch on (default), credits and a registered text: a code is needed');
select pg_temp.login_as(:a_manager);
select is(pg_temp.try(format($$ select public.change_customer_mobile(%L, '9811101499', 'Customer has a new phone') $$, :c1)),
          'mobile_code_required', 'the direct change is refused while a code is needed');
select set_config('request.jwt.claims', '', true);
select is(pg_temp.opt(:a_manager, 'change_mobile', jsonb_build_object('customer_id', :c1, 'new_mobile', '9811101499',
          'reason', 'Customer has a new phone')), 'mobile_code_required', 'so is the door without a code');
select is(pg_temp.opt(:a_manager, 'mobile_send_code', jsonb_build_object('customer_id', :c1, 'new_mobile', '9811101402',
          'request_key', gen_random_uuid())), '23505', 'no code is sent to a number another customer has');
select is(pg_temp.opt(:a_reception, 'mobile_send_code', jsonb_build_object('customer_id', :c1, 'new_mobile', '9811101499',
          'request_key', gen_random_uuid())), '42501', 'someone without "Change customer mobile" cannot send a code');
create temp table m1 as select pg_temp.data(pg_temp.opt(:a_manager, 'mobile_send_code', jsonb_build_object(
  'customer_id', :c1, 'new_mobile', '9811101499', 'request_key', 'c1000000-0000-4000-8000-000000000002'))) as d;
select is((select d ->> 'to' from m1), '+919811101499', 'the code goes to the NEW number');
select is(pg_temp.verify((select (d ->> 'otp_id')::uuid from m1), 'mobile_change', pg_temp.code_of((select d from m1)), :c1),
          'ok', 'the server checks the typed code');
select is(pg_temp.opt(:a_manager, 'change_mobile', jsonb_build_object('customer_id', :c1, 'new_mobile', '9811101498',
          'reason', 'Customer has a new phone', 'otp_id', (select d ->> 'otp_id' from m1))), 'otp_not_found',
          'a code sent to one number cannot confirm another');
select is(pg_temp.opt(:b_owner, 'change_mobile', jsonb_build_object('customer_id', :c1, 'new_mobile', '9811101499',
          'reason', 'Customer has a new phone', 'otp_id', (select d ->> 'otp_id' from m1))), 'P0002',
          'another company cannot use it');
select is(pg_temp.data(pg_temp.opt(:a_manager, 'change_mobile', jsonb_build_object('customer_id', :c1, 'new_mobile', '9811101499',
          'reason', 'Customer has a new phone', 'otp_id', (select d ->> 'otp_id' from m1)))) ->> 'with_code', 'true',
          'with the code the mobile is changed');
select is((select mobile from public.customers where id = :c1), '+919811101499', 'the new number is saved');
select is((select count(*) from public.activity_log where record_id = :c1 and action = 'customers.customer.mobile_changed'),
          1::bigint, 'and logged as before');
select is(pg_temp.data(pg_temp.opt(:a_manager, 'change_mobile', jsonb_build_object('customer_id', :c1, 'new_mobile', '9811101497',
          'reason', 'Gateway not set up yet', 'no_sms', true))) ->> 'with_code', 'false',
          'when the server says no SMS can be sent, the change goes ahead as before');
select is((select new_values ->> 'why' from public.activity_log where record_id = :c1
            and action = 'customers.customer.mobile_changed_without_code' order by created_at desc, id desc limit 1),
          'sms_not_set_up', 'and the change without a code is logged with why (DL-1561)');
-- Review S2 (DL-1560): a number that cannot get an SMS can never need a code. Since standard 12.4
-- (DL-2641) a number from another country is a valid customer mobile ("Change country"), but it
-- cannot get an SMS, so the door changes it without a code and logs why (DL-1561).
select ok(not app.smsopt_can_text(:tenant_a, '+44 7700 900123') and app.smsopt_can_text(:tenant_a, '9811101495'),
          'a foreign number cannot get an SMS; an Indian mobile can');
select is(pg_temp.opt(:a_manager, 'change_mobile', jsonb_build_object('customer_id', :c1,
          'new_mobile', '+44 7700 900123', 'reason', 'Customer moved abroad')),
          'ok {"changed": true, "with_code": false}',
          'a number from another country is changed without a code (it cannot get an SMS), not stuck waiting');
update public.sms_templates set is_active = false where event_key = 'otp_mobile_change';
select ok(not app.smsopt_mobile_code_needed(:tenant_a), 'no registered text (or no credits): no code is needed');
select is(pg_temp.opt(:a_manager, 'mobile_send_code', jsonb_build_object('customer_id', :c1, 'new_mobile', '9811101496',
          'request_key', gen_random_uuid())), 'mobile_code_not_needed', 'and none is sent');
update public.sms_templates set is_active = true where event_key = 'otp_mobile_change';

-- ---------------------------------------------------------------------------
-- The Owner's switches and what staff may read
-- ---------------------------------------------------------------------------

select is(pg_temp.opt(:a_manager, 'save_settings', '{"is_rating_link_by_sms":true,"is_tracking_link_by_sms":true,"is_mobile_change_otp":false}'),
          'not_allowed', 'only the Owner changes the SMS switches');
select is(pg_temp.opt(:a_owner, 'save_settings', '{"is_rating_link_by_sms":"yes","is_tracking_link_by_sms":true,"is_mobile_change_otp":false}'),
          'value_invalid', 'a switch is on or off, nothing else');
select is(pg_temp.opt(:a_owner, 'save_settings', '{"is_rating_link_by_sms":true,"is_tracking_link_by_sms":true,"is_mobile_change_otp":false}'),
          'ok {"saved": true}', 'the Owner switches link SMS on and the mobile code off');
select ok(not app.smsopt_mobile_code_needed(:tenant_a), 'mobile code switched off: not needed');
select pg_temp.login_as(:a_reception);
select is((select public.sms_options() - 'mobile_code_needed'),
          '{"cancel_by_code": true, "mobile_change_code": false, "rating_link_by_sms": true, "tracking_link_by_sms": true}'::jsonb,
          'any staff member reads the switches (no numbers)');
select pg_temp.login_as(:b_owner);
select is((select public.sms_options() ->> 'rating_link_by_sms') || ' ' || (select public.sms_options() ->> 'cancel_by_code'),
          'false false', 'another company reads only its own');
select set_config('role', 'authenticated', true);
select is((select count(*) from public.sms_settings where tenant_id = :tenant_a), 0::bigint, 'and cannot read company A''s SMS row');
select set_config('role', 'none', true);
select set_config('request.jwt.claims', '', true);

-- ---------------------------------------------------------------------------
-- Rating link by SMS
-- ---------------------------------------------------------------------------

update public.jobs j set stage_id = (select s.id from public.workspace_stages s where s.workspace_id = j.workspace_id and s.tag = 'completed'),
                         completed_at = now(), is_pending_lead = false
where j.id = :j3;
select is(pg_temp.opt(:a_reception, 'rating_sms', jsonb_build_object('job_id', :j4, 'request_key', gen_random_uuid(),
          'link_base', 'https://homedesk.example')), 'rating_not_ready', 'a job that is not Completed gets no rating link');
select is(pg_temp.opt(:a_reception, 'rating_sms', jsonb_build_object('job_id', :j3, 'request_key', gen_random_uuid(),
          'link_base', 'http://evil.example')), 'sms_link_unavailable', 'links start only with the configured https address');
create temp table balance_before as select pg_temp.balance(:tenant_a) as b;
create temp table r1 as select pg_temp.data(pg_temp.opt(:a_reception, 'rating_sms', jsonb_build_object('job_id', :j3,
  'request_key', 'c1000000-0000-4000-8000-000000000003', 'link_base', 'https://homedesk.example'))) as d;
select ok((select d ->> 'text' from r1) ~ '^Rate your visit by [^:]+: https://homedesk\.example/r/[A-Za-z0-9_-]{43} -HomeDesk$',
          'the SMS carries the branch trade name and the rating link');
select is((select count(*) from public.rating_links where job_id = :j3 and revoked_at is null
           and token_hash = extensions.digest(substring((select d ->> 'text' from r1) from '/r/([A-Za-z0-9_-]{43})'), 'sha256')),
          1::bigint, 'the texted link is the live rating link');
select ok((select position('/r/' in body_shown) = 0 from public.sms_log where id = (select (d ->> 'sms_log_id')::uuid from r1)),
          'the stored copy does not hold the link');
select is(pg_temp.balance(:tenant_a), (select b from balance_before) - 1, 'one credit taken');
select is((select channel || ' ' || kind from public.message_log where job_id = :j3 order by created_at desc limit 1),
          'sms rating_link', 'the Messages log shows it was sent by SMS');
select is(pg_temp.data(pg_temp.opt(:a_reception, 'rating_sms', jsonb_build_object('job_id', :j3,
          'request_key', 'c1000000-0000-4000-8000-000000000003', 'link_base', 'https://homedesk.example'))) ->> 'repeat', 'true',
          'the same request again is a repeat');
select is((select count(*) from public.rating_links where job_id = :j3 and revoked_at is null
           and token_hash = extensions.digest(substring((select d ->> 'text' from r1) from '/r/([A-Za-z0-9_-]{43})'), 'sha256')),
          1::bigint, 'and the texted link still works');
select is(pg_temp.opt(:a_reception, 'rating_sms', jsonb_build_object('job_id', :j3, 'request_key', gen_random_uuid(),
          'link_base', 'https://homedesk.example')), 'sms_just_sent', 'a second SMS within 2 minutes is refused');
select is(pg_temp.opt(:b_owner, 'rating_sms', jsonb_build_object('job_id', :j3, 'request_key', gen_random_uuid(),
          'link_base', 'https://homedesk.example')), 'sms_option_off', 'another company (switch off) cannot send it');

-- ---------------------------------------------------------------------------
-- Tracking link by SMS
-- ---------------------------------------------------------------------------

select is(pg_temp.opt(:a_reception, 'tracking_sms', jsonb_build_object('job_id', :j4, 'request_key', gen_random_uuid(),
          'link_base', 'https://homedesk.example')), 'link_not_ready', 'no tracking link before the order goes out');
do $$
declare
  v_session uuid := gen_random_uuid(); v_job uuid := (select v::uuid from t where k = 'j4');
  v_way uuid := (select id from public.transport_options where tenant_id = 'd1000000-0000-4000-8000-000000000000'
                 and needs_driver order by sort_order limit 1);
begin
  insert into app_auth.sessions (session_id, user_id, kind, tenant_id, staff_id, needs_code)
  select v_session, sp.user_id, 'staff', sp.tenant_id, sp.id, false from public.staff_profiles sp
  where sp.id = 'd1c00000-0000-4000-8000-000000000003';
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform set_config('role', 'service_role', true);
  perform public.field_action(v_session, '198.18.0.15', 'dispatch', jsonb_build_object('job_id', v_job,
    'dispatch', jsonb_build_object('assigned_staff_id', 'd1c00000-0000-4000-8000-000000000006',
      'transport_option_id', v_way,
      'vehicle_id', 'd1f00000-0000-4000-8000-000000000001', 'driver_staff_id', 'd1c00000-0000-4000-8000-000000000007')));
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
end;
$$;
create temp table tr1 as select pg_temp.data(pg_temp.opt(:a_reception, 'tracking_sms', jsonb_build_object('job_id', :j4,
  'request_key', gen_random_uuid(), 'link_base', 'https://homedesk.example'))) as d;
select ok((select d ->> 'text' from tr1) ~ '^Track your order: https://homedesk\.example/t/[A-Za-z0-9_-]{43} -HomeDesk$',
          'once dispatched, the tracking link goes by SMS');
select is((select count(*) from public.tracking_links where job_id = :j4 and revoked_at is null
           and token_hash = extensions.digest(substring((select d ->> 'text' from tr1) from '/t/([A-Za-z0-9_-]{43})'), 'sha256')),
          1::bigint, 'the texted link is the live tracking link');
select is((select channel || ' ' || kind from public.message_log where job_id = :j4 order by created_at desc limit 1),
          'sms tracking_link', 'logged as sent by SMS');
select is(pg_temp.opt(:a_cashier, 'tracking_sms', jsonb_build_object('job_id', :j4, 'request_key', gen_random_uuid(),
          'link_base', 'https://homedesk.example')), 'sms_just_sent', 'not twice within 2 minutes');

-- ---------------------------------------------------------------------------
-- Rights
-- ---------------------------------------------------------------------------

select ok(not has_function_privilege('authenticated', 'public.sms_options_action(uuid, inet, text, jsonb)', 'execute'),
          'signed-in users cannot call the SMS options door themselves');
select ok(not has_function_privilege('anon', 'public.sms_options()', 'execute'), 'visitors cannot read the switches');

select * from finish();
rollback;
