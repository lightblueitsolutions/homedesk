-- Phase 3 step 2: SMS provider building blocks, credit ledger and the super admin door (Phase 3
-- section 3, Tier C list item 2). Decisions DL-920 to DL-939.
-- Covers: segments and credits, filling a registered text, queueing (credits taken, refused at zero,
-- nothing left behind on a refusal, a repeated request saves once), the gateway's answer (credits
-- back when not sent, recorded once), the 20% alert (once per top-up, to the Owner, also as push),
-- one-time codes (hash only, 6 digits, 10 minutes, 5 tries, one use, 3 per 15 minutes, 30 seconds
-- apart), the super admin door (only the super admin; top-up, correction, texts), "can SMS be sent"
-- for staff, rights, and two-company separation of credits.
begin;
\ir _fixtures.psql

select plan(102);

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

create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;

-- The super admin door as the server calls it.
create function pg_temp.platform(p_session uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform public.platform_sms_action(p_session, '198.51.100.60'::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
end;
$$;

create function pg_temp.balance(p_tenant uuid) returns integer
language sql as $$ select balance_credits from public.sms_settings where tenant_id = p_tenant $$;

-- Queues one points code SMS for a tenant, returns the door data.
create function pg_temp.queue(p_tenant uuid, p_key uuid default gen_random_uuid()) returns jsonb
language sql as $$
  select app.sms_queue(p_tenant, 'otp_points_redeem', '9876543210', array['123456'], p_key, 1)
$$;

\set sa_session '(select pg_temp.session_of(''5a000000-0000-4000-8000-000000000001''))'

-- ---------------------------------------------------------------------------
-- Segments and texts
-- ---------------------------------------------------------------------------

select is(app.sms_segments(repeat('a', 160)), 1::smallint, 'plain text: 160 characters is one SMS');
select is(app.sms_segments(repeat('a', 161)), 2::smallint, 'plain text: 161 characters is two');
select is(app.sms_segments(repeat('a', 306)), 2::smallint, 'plain text: 153 characters per part');
select is(app.sms_segments(repeat('a', 307)), 3::smallint, 'plain text: 307 characters is three');
select is(app.sms_segments(repeat('ന', 70)), 1::smallint, 'Malayalam: 70 characters is one SMS');
select is(app.sms_segments(repeat('ന', 71)), 2::smallint, 'Malayalam: 71 characters is two');
select is(pg_temp.try($$ select app.sms_fill('A {#var#} and {#var#}', array['1']) $$), 'sms_values_invalid',
          'a text needs exactly as many values as places');
select is(pg_temp.try($$ select app.sms_fill('A {#var#}', array[repeat('x', 31)]) $$), 'sms_values_invalid',
          'a value is at most 30 characters (DLT)');

-- ---------------------------------------------------------------------------
-- Queueing: credits taken, refusals, repeats
-- ---------------------------------------------------------------------------

select is(pg_temp.balance(:tenant_a), 49, 'tenant A starts with 49 credits (fixture: 50 topped up, 1 used)');
create temp table q1 as select pg_temp.queue(:tenant_a, 'aaaa0000-0000-4000-8000-000000000001') as d;
select is((select d ->> 'to' from q1), '+919876543210', 'a 10-digit Indian mobile is sent as a +country number');
select is((select d ->> 'text' from q1), 'Your code to use points is 123456. Valid 10 minutes. -HomeDesk',
          'the server gets the real text to send');
select is((select body_shown from public.sms_log where id = (select (d ->> 'sms_log_id')::uuid from q1)),
          'Your code to use points is ••••••. Valid 10 minutes. -HomeDesk', 'the stored copy hides the code');
select is(pg_temp.balance(:tenant_a), 48, 'one segment took one credit');
select is((select pg_temp.queue(:tenant_a, 'aaaa0000-0000-4000-8000-000000000001') ->> 'repeat'), 'true',
          'the same request again is recognised');
select is(pg_temp.balance(:tenant_a), 48, 'a repeated request takes no credit again');
select is(pg_temp.try(format($$ select app.sms_queue(%L, 'rating_link', '9876543210', array['x'], gen_random_uuid()) $$, :tenant_a)),
          'sms_no_template', 'no registered text for the event: refused');
select is(pg_temp.try(format($$ select app.sms_queue(%L, 'otp_points_redeem', '12345', array['1'], gen_random_uuid()) $$, :tenant_a)),
          'sms_mobile_invalid', 'a number that cannot get an SMS is refused');

-- ---------------------------------------------------------------------------
-- The gateway's answer
-- ---------------------------------------------------------------------------

select is((public.sms_record_result((select (d ->> 'sms_log_id')::uuid from q1), false, 'msg91', null, 'gateway_refused')) ->> 'status',
          'failed', 'a refused message is recorded as failed');
select is(pg_temp.balance(:tenant_a), 49, 'its credit comes back');
select is((public.sms_record_result((select (d ->> 'sms_log_id')::uuid from q1), true, 'msg91', 'X1', null)) ->> 'repeat',
          'true', 'a second answer for the same message changes nothing');
select is(pg_temp.balance(:tenant_a), 49, 'and gives no second credit back');
create temp table q2 as select pg_temp.queue(:tenant_a) as d;
select is((public.sms_record_result((select (d ->> 'sms_log_id')::uuid from q2), true, 'msg91', 'X2', null)) ->> 'status',
          'sent', 'a delivered message is recorded as sent');
select is((select status || ':' || provider_message_id from public.sms_log where id = (select (d ->> 'sms_log_id')::uuid from q2)),
          'sent:X2', 'with the gateway''s message id');
select is(pg_temp.balance(:tenant_a), 48, 'a sent message keeps its credit');

-- ---------------------------------------------------------------------------
-- 20% alert once per top-up; stop at zero
-- ---------------------------------------------------------------------------

-- Tenant B: a top-up of 10 (alert at 2 or less), then a correction down to 4.
select is(pg_temp.platform(:sa_session, 'top_up', jsonb_build_object('tenant_id', :tenant_b, 'credits', 10, 'note', 'Test top-up',
          'request_key', 'bbbb0000-0000-4000-8000-000000000001')), 'ok', 'the super admin tops up tenant B');
select is(pg_temp.balance(:tenant_b), 59, 'tenant B now has 59 credits');
select is(pg_temp.platform(:sa_session, 'correct', jsonb_build_object('tenant_id', :tenant_b, 'credits', 55, 'note', 'Test correction',
          'direction', 'minus', 'entry_id', (select id from public.sms_credit_entries where request_key = 'bbbb0000-0000-4000-8000-000000000001'),
          'request_key', gen_random_uuid())), 'ok', 'the super admin corrects it down');
select is(pg_temp.balance(:tenant_b), 4, 'tenant B has 4 credits');
select pg_temp.queue(:tenant_b);
select is((select count(*)::int from public.notifications where tenant_id = :tenant_b and event_key = 'messaging.sms_credits_low'), 0,
          'at 3 of 10 (30%) no alert yet');
select pg_temp.queue(:tenant_b);
select is((select count(*)::int from public.notifications n join public.staff_profiles sp on sp.id = n.recipient_staff_id
           where n.tenant_id = :tenant_b and n.event_key = 'messaging.sms_credits_low' and sp.id = :b_owner), 1,
          'at 2 of 10 (20%) the Owner gets the alert');
select is((select count(*)::int from public.notifications where tenant_id = :tenant_b and event_key = 'messaging.sms_credits_low'
           and recipient_staff_id <> :b_owner), 0, 'nobody else gets it');
select ok('messaging.sms_credits_low' = any (app.push_events()), 'the alert also goes out as a push');
select pg_temp.queue(:tenant_b);
select is((select count(*)::int from public.notifications where tenant_id = :tenant_b and event_key = 'messaging.sms_credits_low'), 1,
          'the alert fires once per top-up');
select pg_temp.queue(:tenant_b);
select is(pg_temp.balance(:tenant_b), 0, 'tenant B is at zero');
select is((select count(*)::int from public.sms_log where tenant_id = :tenant_b), 5, 'five messages so far');
select is(pg_temp.try(format('select pg_temp.queue(%L)', :tenant_b)), 'sms_no_credits', 'at zero no SMS is queued');
select is((select count(*)::int from public.sms_log where tenant_id = :tenant_b), 5, 'and nothing is left behind');
select is(pg_temp.balance(:tenant_b), 0, 'the balance never goes below zero');
select is(pg_temp.platform(:sa_session, 'top_up', jsonb_build_object('tenant_id', :tenant_b, 'credits', 100, 'note', 'Second top-up',
          'request_key', gen_random_uuid())), 'ok', 'a new top-up');
select is((select low_alert_sent_at is null and last_top_up_credits = 100 from public.sms_settings where tenant_id = :tenant_b), true,
          'a top-up resets the alert and its 20% mark');

-- ---------------------------------------------------------------------------
-- One-time codes
-- ---------------------------------------------------------------------------

create temp table o1 as select app.sms_otp_start(:tenant_a, 'points_redeem', '9123456789', gen_random_uuid()) as d;
create temp table code1 as select substring((select d ->> 'text' from o1) from '([0-9]{6})') as c;
select ok((select c from code1) ~ '^[0-9]{6}$', 'the code is 6 digits and goes to the gateway in the text');
select ok((select position((select c from code1) in o.code_hash) = 0 and o.code_hash like '$2%' from public.sms_otps o
           where o.id = (select (d ->> 'otp_id')::uuid from o1)), 'only a one-way hash of the code is stored');
select is((select body_shown ~ '[0-9]{6}' from public.sms_log where id = (select (d ->> 'sms_log_id')::uuid from o1)), false,
          'the stored message hides the code');
-- Checking is the server's own call (public.sms_otp_verify); using is the step's door
-- (app.sms_otp_consume). pg_temp.new_tx clears the "verified in this transaction" mark, as a new
-- transaction would.
create function pg_temp.new_tx() returns void language sql as $$ select set_config('app.otp_verified_in_tx', '', true) $$;
\set otp1 '(select (d ->> ''otp_id'')::uuid from o1)'
select is(public.sms_otp_verify(:tenant_a, :otp1, 'points_redeem', '000000x'), 'wrong', 'a wrong code is refused');
select is((select tries::int from public.sms_otps where id = :otp1), 1, 'and the try is counted');
select is(public.sms_otp_verify(:tenant_a, :otp1, 'booking', (select c from code1)), 'not_found',
          'a code works only for its purpose');
select is(public.sms_otp_verify(:tenant_b, :otp1, 'points_redeem', (select c from code1)), 'not_found',
          'a code works only for its company');
select pg_temp.new_tx();
select is(pg_temp.try(format($$ select app.sms_otp_consume(%L, %L, 'points_redeem') $$, :tenant_a, :otp1)), 'otp_not_verified',
          'a code cannot be used before the server checked it');
select is(public.sms_otp_verify(:tenant_a, :otp1, 'points_redeem', (select c from code1)), 'ok', 'the right code is accepted');
select is(public.sms_otp_verify(:tenant_a, :otp1, 'points_redeem', (select c from code1)), 'ok',
          'checking it again before use answers ok again (a retried screen)');
select is(pg_temp.try(format($$ select app.sms_otp_consume(%L, %L, 'points_redeem') $$, :tenant_a, :otp1)), 'otp_verify_separately',
          'checking and using in the same transaction is refused, so a door can never undo a try');
select pg_temp.new_tx();
select is(pg_temp.try(format($$ select app.sms_otp_consume(%L, %L, 'booking') $$, :tenant_a, :otp1)), 'otp_not_found',
          'a checked code is used only for its purpose');
select is(pg_temp.try(format($$ select app.sms_otp_consume(%L, %L, 'points_redeem') $$, :tenant_a, :otp1)), 'ok',
          'a checked code is used by the step''s door');
select is(pg_temp.try(format($$ select app.sms_otp_consume(%L, %L, 'points_redeem') $$, :tenant_a, :otp1)), 'otp_used',
          'a code is used once');
select is(public.sms_otp_verify(:tenant_a, :otp1, 'points_redeem', (select c from code1)), 'used',
          'and checking a used code says so');
select pg_temp.new_tx();
select is(pg_temp.try(format($$ select app.sms_otp_start(%L, 'points_redeem', '9123456789', gen_random_uuid()) $$, :tenant_a)),
          'otp_wait', 'a second code for the same number within 30 seconds is refused');
select is(pg_temp.try(format($$ select app.sms_otp_start(%L, 'points_redeem', '+91 91234 56780', gen_random_uuid()) $$, :tenant_a)),
          'ok', 'a number typed with the country code and spaces is accepted');

-- A code made for one customer or job works only for that customer or job (review S3 of PR 57).
create temp table o3 as
  select app.sms_otp_start(:tenant_a, 'points_redeem', '9444444444', gen_random_uuid(),
                           null, (select id from public.jobs where tenant_id = :tenant_a order by created_at limit 1),
                           (select id from public.customers where tenant_id = :tenant_a order by created_at limit 1)) as d;
create temp table j3 as select (d ->> 'otp_id')::uuid as otp, (select job_id from public.sms_otps where id = (d ->> 'otp_id')::uuid) as job,
  (select customer_id from public.sms_otps where id = (d ->> 'otp_id')::uuid) as cust,
  substring(d ->> 'text' from '([0-9]{6})') as code from o3;
select is(public.sms_otp_verify(:tenant_a, (select otp from j3), 'points_redeem', (select code from j3),
          (select id from public.customers where tenant_id = :tenant_a and id <> (select cust from j3) limit 1), (select job from j3)),
          'not_found', 'the right code for another customer is refused');
select is((select tries::int from public.sms_otps where id = (select otp from j3)), 0, 'without spending a try');
select is(public.sms_otp_verify(:tenant_a, (select otp from j3), 'points_redeem', (select code from j3), (select cust from j3), null),
          'not_found', 'and for no job when it was made for a job');
select is(public.sms_otp_verify(:tenant_a, (select otp from j3), 'points_redeem', (select code from j3), (select cust from j3), (select job from j3)),
          'ok', 'the right customer and job are accepted');
select pg_temp.new_tx();
select is(pg_temp.try(format($$ select app.sms_otp_consume(%L, %L, 'points_redeem', %L, %L) $$, :tenant_a, (select otp from j3),
          (select id from public.customers where tenant_id = :tenant_a and id <> (select cust from j3) limit 1), (select job from j3))),
          'otp_not_found', 'a checked code cannot be used for another customer');
select is(pg_temp.try(format($$ select app.sms_otp_consume(%L, %L, 'points_redeem', %L, %L) $$, :tenant_a, (select otp from j3),
          (select cust from j3), (select job from j3))), 'ok', 'and is used for its own');

-- A failed door does not undo a try: the try is committed by the server's own call before the door
-- runs. Here a door that raises after using the code is rolled back to a savepoint; the try count and
-- the check stay. (The two-connection run in scripts/db-race-test.mjs proves it with real commits.)
create temp table o4 as select app.sms_otp_start(:tenant_a, 'points_redeem', '9555555555', gen_random_uuid()) as d;
select is(public.sms_otp_verify(:tenant_a, (select (d ->> 'otp_id')::uuid from o4), 'points_redeem', '000000'), 'wrong', 'a wrong try');
savepoint door;
select pg_temp.new_tx();
select is(pg_temp.try(format($$ select app.sms_otp_consume(%L, %L, 'points_redeem') $$, :tenant_a, (select (d ->> 'otp_id')::uuid from o4))),
          'otp_not_verified', 'the door is refused');
rollback to savepoint door;
select is((select tries::int from public.sms_otps where id = (select (d ->> 'otp_id')::uuid from o4)), 1,
          'and the try is still counted after the door is undone');

-- Five wrong tries.
create temp table o2 as select app.sms_otp_start(:tenant_a, 'points_redeem', '9111111111', gen_random_uuid()) as d;
select public.sms_otp_verify(:tenant_a, (select (d ->> 'otp_id')::uuid from o2), 'points_redeem', '999999') from generate_series(1, 4);
select is(public.sms_otp_verify(:tenant_a, (select (d ->> 'otp_id')::uuid from o2), 'points_redeem', '999999'), 'too_many_tries',
          'the fifth wrong try ends the code');
select is(public.sms_otp_verify(:tenant_a, (select (d ->> 'otp_id')::uuid from o2), 'points_redeem',
          substring((select d ->> 'text' from o2) from '([0-9]{6})')), 'too_many_tries', 'even the right code is refused after that');
select is((select tries::int from public.sms_otps where id = (select (d ->> 'otp_id')::uuid from o2)), 5, 'tries stop at 5');

-- An expired code (written directly with times in the past).
insert into public.sms_otps (tenant_id, purpose, mobile, code_hash, expires_at, request_key, created_at)
values (:tenant_a, 'points_redeem', '919222222222', extensions.crypt('123456', extensions.gen_salt('bf', 4)), now() - interval '1 minute',
        'cccc0000-0000-4000-8000-000000000001', now() - interval '11 minutes');
select is(public.sms_otp_verify(:tenant_a, (select id from public.sms_otps where request_key = 'cccc0000-0000-4000-8000-000000000001'),
          'points_redeem', '123456'), 'expired', 'a code older than 10 minutes is refused');

-- Three codes in 15 minutes is the limit.
insert into public.sms_otps (tenant_id, purpose, mobile, code_hash, expires_at, request_key, created_at)
select :tenant_a, 'points_redeem', '919333333333', 'x', now() + interval '5 minutes', gen_random_uuid(), now() - interval '5 minutes'
from generate_series(1, 3);
select is(pg_temp.try(format($$ select app.sms_otp_start(%L, 'points_redeem', '9333333333', gen_random_uuid()) $$, :tenant_a)),
          'otp_too_many', 'a fourth code within 15 minutes is refused');

-- ---------------------------------------------------------------------------
-- The super admin door
-- ---------------------------------------------------------------------------

select is(pg_temp.platform(pg_temp.session_of(:a_owner), 'top_up', jsonb_build_object('tenant_id', :tenant_a, 'credits', 10, 'note', 'x',
          'request_key', gen_random_uuid())), 'not_allowed', 'an Owner cannot top up credits');
select is(pg_temp.platform(:sa_session, 'top_up', jsonb_build_object('tenant_id', :tenant_a, 'credits', 0, 'note', 'x',
          'request_key', gen_random_uuid())), 'credits_invalid', 'credits must be at least 1');
select is(pg_temp.platform(:sa_session, 'top_up', jsonb_build_object('tenant_id', :tenant_a, 'credits', 10,
          'request_key', gen_random_uuid())), 'note_required', 'a top-up needs a note');
select is(pg_temp.platform(:sa_session, 'top_up', jsonb_build_object('tenant_id', gen_random_uuid(), 'credits', 10, 'note', 'x',
          'request_key', gen_random_uuid())), 'tenant_not_found', 'an unknown company is refused');
select is(pg_temp.platform(:sa_session, 'top_up', jsonb_build_object('tenant_id', :tenant_a, 'credits', 1000, 'note', 'Paid by bank',
          'request_key', 'dddd0000-0000-4000-8000-000000000001')), 'ok', 'a top-up of tenant A');
select is(pg_temp.platform(:sa_session, 'top_up', jsonb_build_object('tenant_id', :tenant_a, 'credits', 1000, 'note', 'Paid by bank',
          'request_key', 'dddd0000-0000-4000-8000-000000000001')), 'ok', 'a double click is accepted');
select is(pg_temp.balance(:tenant_a), 1043, 'but adds the credits once (43 left after the five codes above, plus 1,000)');
select is((select actor_kind || ':' || host(ip_address) || ':' || (new_values ->> 'note') from public.activity_log
           where tenant_id = :tenant_a and action = 'messaging.sms_credits.created'
             and new_values ->> 'request_key' = 'dddd0000-0000-4000-8000-000000000001'), 'super_admin:198.51.100.60:[hidden]',
          'the top-up is in the company''s activity log: super admin, verified address, note hidden');
select is(pg_temp.balance(:tenant_b), 100, 'tenant A''s top-up did not touch tenant B');
select is(pg_temp.platform(:sa_session, 'add_template', jsonb_build_object('event_key', 'otp_points_redeem', 'dlt_template_id', '1107000000000000002',
          'body', 'Code {#var#} for {#var#}')), 'body_one_value', 'a code text has exactly one value');
select is(pg_temp.platform(:sa_session, 'add_template', jsonb_build_object('event_key', 'otp_points_redeem', 'dlt_template_id', '1107000000000000002',
          'body', 'HomeDesk points code {#var#}. Do not share it.')), 'ok', 'the super admin adds a new registered text');
select is((select count(*)::int from public.sms_templates where event_key = 'otp_points_redeem' and is_active), 1,
          'one active text per event: the old one is switched off');

-- ---------------------------------------------------------------------------
-- A company in a country the gateway does not serve (review S2 of PR 57)
-- ---------------------------------------------------------------------------

update public.tenant_settings set phone_country_code = '+971' where tenant_id = :tenant_b;
select is(app.sms_can_send(:tenant_b, 'otp_points_redeem'), false, 'a company outside India cannot send SMS');
select is(pg_temp.try(format($$ select pg_temp.queue(%L) $$, :tenant_b)), 'sms_country_unsupported',
          'and its messages are refused, never sent to an Indian number');
update public.tenant_settings set phone_country_code = '+91' where tenant_id = :tenant_b;
select is(pg_temp.try(format($$ select app.sms_queue(%L, 'otp_points_redeem', '971501234567', array['1'], gen_random_uuid()) $$, :tenant_b)),
          'sms_mobile_invalid', 'a foreign number is refused for an Indian company');

-- ---------------------------------------------------------------------------
-- A message whose gateway answer never came (review S4 of PR 57)
-- ---------------------------------------------------------------------------

-- In one test transaction the clock does not move, so the sweep is asked for anything queued before
-- now. First the messages the tests above left queued are swept.
select ok(app.sms_sweep_stuck(interval '-1 second') > 0, 'messages left queued by the tests above are swept');
create temp table bal_b as select pg_temp.balance(:tenant_b) as b;
create temp table stuck as select pg_temp.queue(:tenant_b) as d;
select is(pg_temp.balance(:tenant_b), (select b - 1 from bal_b), 'a queued message takes its credit');
select is(app.sms_sweep_stuck(), 0, 'a message queued just now is left alone');
select is(app.sms_sweep_stuck(interval '-1 second'), 1, 'a message with no answer is swept');
select is((select status || ':' || failure_code from public.sms_log where id = (select (d ->> 'sms_log_id')::uuid from stuck)),
          'failed:no_answer', 'it is marked failed, no answer');
select is(pg_temp.balance(:tenant_b), (select b from bal_b), 'and its credit comes back');
select is(app.sms_sweep_stuck(interval '-1 second'), 0, 'a swept message is not swept again');
select ok(exists (select 1 from cron.job where jobname = 'homedesk-sms-sweep'), 'the sweep runs every 10 minutes');

-- ---------------------------------------------------------------------------
-- Staff: "can SMS be sent?" and rights
-- ---------------------------------------------------------------------------

select pg_temp.login_as(:a_field1);
set local role authenticated;
select is(public.sms_status() -> 'events' ->> 'otp_points_redeem', 'true', 'staff see that a points code can be sent');
select is(public.sms_status() -> 'events' ->> 'rating_link', 'false', 'and that a rating SMS cannot (no registered text)');
select ok(public.sms_status() ? 'has_credits' and not (public.sms_status() ? 'balance'), 'without seeing any number');
select is(pg_temp.try($$ select app.sms_queue(app.current_tenant_id(), 'otp_points_redeem', '9876543210', array['1'], gen_random_uuid()) $$),
          '42501', 'staff cannot queue an SMS directly');
select is(pg_temp.try($$ select public.sms_record_result(gen_random_uuid(), true, 'x', 'y', null) $$), '42501',
          'staff cannot record a gateway answer');
select is(pg_temp.try($$ select public.platform_sms_action(gen_random_uuid(), null, 'top_up', '{}') $$), '42501',
          'staff cannot call the super admin door');
select is(pg_temp.try($$ select public.sms_otp_verify(app.current_tenant_id(), gen_random_uuid(), 'points_redeem', '123456') $$), '42501',
          'staff cannot check a code directly');
select is(pg_temp.try($$ select app.sms_otp_consume(app.current_tenant_id(), gen_random_uuid(), 'points_redeem') $$), '42501',
          'or use one');
reset role;

select * from finish();
rollback;
