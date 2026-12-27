-- Phase 3 step 9: booking link and Appointments add-on (Phase 3 section 9, Tier C list item 8).
-- Decisions DL-1440 to DL-1469; cards TC-P3M9-01 to TC-P3M9-06.
-- Covers: the public page (no personal data, off states, wrong codes counted and locked out), the
-- one-time code (through the SMS credit ledger, refused with "call the branch" without credits or a
-- registered text, limits per address, per mobile and per link), the two-call check then use, the
-- session (hash only, 30 minutes, one session per code, new link code ends it), the customer's own
-- details only after the code, the request (job made with source Booking link and no first-entry
-- person, pin code serviceability, requests per mobile per day, repeat key, another company's
-- address refused), slots (required when on, full slots hidden and refused, cancel frees the slot),
-- the staff door (who may change what, two companies), reads as staff, and rights.
begin;
\ir _fixtures.psql

select plan(113);

create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;

-- The staff door as the server calls it: 'ok' or the refusal key.
create function pg_temp.door(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform public.booking_action(pg_temp.session_of(p_user), '198.51.100.90'::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state || ' ' || sqlerrm end;
end;
$$;

create function pg_temp.door_data(p_user uuid, p_action text, p_args jsonb) returns jsonb
language sql as $$
  select public.booking_action(pg_temp.session_of(p_user), '198.51.100.90'::inet, p_action, p_args) -> 'data'
$$;

-- A value as a signed-in user.
create function pg_temp.val_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

create function pg_temp.err_as(p_role text, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  perform set_config('role', p_role, true);
  begin
    execute p_sql;
    v := 'ok';
  exception when others then
    v := sqlstate;
  end;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

-- Each server call is its own transaction in real life (PR 57's check-then-use rule).
create function pg_temp.new_tx() returns void language sql as $$ select set_config('app.otp_verified_in_tx', '', true) $$;

-- Sends a code and returns {otp_id, code} (the code read from the text the server would send).
create function pg_temp.code_for(p_code text, p_mobile text, p_ip text) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  v := public.booking_send_code(p_code, p_ip::inet, p_mobile, gen_random_uuid());
  return jsonb_build_object('state', v ->> 'state', 'otp_id', v ->> 'otp_id', 'code', substring(v ->> 'text' from '([0-9]{6})'));
end;
$$;

-- A whole sign-in by code: returns the session token.
create function pg_temp.sign_in(p_code text, p_mobile text, p_ip text) returns text
language plpgsql as $$
declare v jsonb; v_state text;
begin
  v := pg_temp.code_for(p_code, p_mobile, p_ip);
  v_state := public.booking_verify(p_code, p_ip::inet, (v ->> 'otp_id')::uuid, v ->> 'code') ->> 'state';
  perform pg_temp.new_tx();
  if v_state <> 'ok' then
    return null;
  end if;
  return public.booking_open_session(p_code, p_ip::inet, (v ->> 'otp_id')::uuid) ->> 'token';
end;
$$;

-- Setup: tenant A's fixture branch link (off) and workspace; an SMS text for booking codes.
create temp table k as
select l.id as link_id, 'fixture-link-' || substr(md5(l.tenant_id::text), 1, 12) as code, l.branch_id, l.workspace_ids[1] as ws_id, l.tenant_id
from public.booking_links l where l.tenant_id = :tenant_a;
create temp table kb as
select l.id as link_id, 'fixture-link-' || substr(md5(l.tenant_id::text), 1, 12) as code, l.branch_id, l.workspace_ids[1] as ws_id
from public.booking_links l
where l.tenant_id = :tenant_b;
insert into public.sms_templates (event_key, language, dlt_template_id, body)
values ('otp_booking', 'en', '1107000000000000009', 'Your code to book is {#var#}. Valid 10 minutes. -HomeDesk');
update public.workspaces set is_pending_leads_on = false where id = (select ws_id from k);
grant select on k, kb to authenticated;

-- ---------------------------------------------------------------------------
-- The public page
-- ---------------------------------------------------------------------------

select is(public.booking_page('no-such-link-code-0000', '203.0.113.1') ->> 'state', 'not_found', 'an unknown code is not found');
select is(public.booking_page('<script>', '203.0.113.1') ->> 'state', 'not_found', 'a malformed code is not found');
select is(public.booking_page((select code from k), '203.0.113.1') ->> 'state', 'off', 'a link that is off says so');
select is(pg_temp.door(:a_owner, 'save_link', jsonb_build_object('branch_id', (select branch_id from k), 'is_on', true,
          'workspace_ids', '[]'::jsonb, 'booking_ahead_days', 14, 'daily_limit_per_mobile', 3)), 'ok', 'the Owner switches the branch link on');
select is(public.booking_page((select code from k), '203.0.113.1') ->> 'state', 'off', 'still off while the company switch is off');
select is(pg_temp.door(:a_manager, 'save_company', '{"booking_link_on": true, "appointments_on": false}'), 'not_allowed',
          'a branch manager cannot change the company switches');
select is(pg_temp.door(:a_owner, 'save_company', '{"booking_link_on": true, "appointments_on": false}'), 'ok',
          'the Owner switches the booking link on for the company');
create temp table p1 as select public.booking_page((select code from k), '203.0.113.1') as d;
select is((select d ->> 'state' from p1), 'open', 'now the page is open');
select ok((select d ->> 'trade_name' from p1) is not null and (select jsonb_array_length(d -> 'workspaces') from p1) >= 1,
          'it shows the trade name and the workspaces');
select is((select array_agg(x order by x) from p1, jsonb_object_keys(d) x),
          array['booking_ahead_days', 'branch_phone', 'needs_pin', 'phone_code', 'photos', 'sms_ready', 'state', 'time_zone', 'trade_name', 'workspaces'],
          'the open page carries no personal data');
select is((select d ->> 'needs_pin' from p1), 'true', 'a branch that lists pin codes asks for one');

-- Wrong codes are counted per internet address: 20 an hour, then even the right code is not found.
select is((select count(*)::int from generate_series(1, 20) g
           where public.booking_page('wrong-code-guess-' || lpad(g::text, 6, '0'), '203.0.113.66') ->> 'state' = 'not_found'), 20,
          'twenty wrong codes from one address');
select is(public.booking_page((select code from k), '203.0.113.66') ->> 'state', 'not_found', 'then that address is locked out');
select is(public.booking_page((select code from k), '203.0.113.67') ->> 'state', 'open', 'other addresses are not affected');

-- ---------------------------------------------------------------------------
-- The one-time code
-- ---------------------------------------------------------------------------

update public.sms_templates set is_active = false where event_key = 'otp_booking';
select is(public.booking_send_code((select code from k), '203.0.113.2', '9811111111', gen_random_uuid()) ->> 'state', 'call_branch',
          'no registered text: call the branch, no code');
update public.sms_templates set is_active = true where event_key = 'otp_booking';
create temp table bal0 as select balance_credits b from public.sms_settings where tenant_id = :tenant_a;
create temp table c1 as select pg_temp.code_for((select code from k), '9811111111', '203.0.113.2') as d;
select is((select d ->> 'state' from c1), 'sent', 'a code is sent');
select is((select balance_credits from public.sms_settings where tenant_id = :tenant_a), (select b - 1 from bal0),
          'it took one SMS credit from the company''s ledger');
select is((select count(*)::int from public.sms_otps where id = (select (d ->> 'otp_id')::uuid from c1) and code_hash <> (select d ->> 'code' from c1)),
          1, 'only a hash of the code is kept');
select is(public.booking_send_code((select code from k), '203.0.113.2', '98111', gen_random_uuid()) ->> 'state', 'mobile_invalid',
          'a bad mobile is refused');
select is(public.booking_send_code((select code from k), '203.0.113.2', '9811111111', gen_random_uuid()) ->> 'state', 'wait',
          'a second code within 30 seconds waits');
select is((select count(*)::int from generate_series(1, 4) g
           where public.booking_send_code((select code from k), '203.0.113.3', '98222222' || lpad(g::text, 2, '0'), gen_random_uuid()) ->> 'state' = 'sent'),
          4, 'four more numbers from another address');
select is(public.booking_send_code((select code from k), '203.0.113.3', '9822222299', gen_random_uuid()) ->> 'state', 'sent',
          'the fifth in the hour from that address is sent');
select is(public.booking_send_code((select code from k), '203.0.113.3', '9822222298', gen_random_uuid()) ->> 'state', 'busy',
          'the sixth is refused: 5 codes an hour per address');
-- No credits: call the branch.
create temp table bal1 as select balance_credits b from public.sms_settings where tenant_id = :tenant_a;
insert into public.sms_credit_entries (tenant_id, entry_kind, credits, note, platform_user_id, request_key, corrects_entry_id)
select :tenant_a, 'correction_minus', (select b from bal1), 'Test: empty', :super_admin, gen_random_uuid(),
       (select id from public.sms_credit_entries where tenant_id = :tenant_a and entry_kind = 'top_up' limit 1);
select is(public.booking_send_code((select code from k), '203.0.113.4', '9833333333', gen_random_uuid()) ->> 'state', 'call_branch',
          'at zero credits the page says call the branch');
insert into public.sms_credit_entries (tenant_id, entry_kind, credits, note, platform_user_id, request_key)
select :tenant_a, 'top_up', 100, 'Test: top up', :super_admin, gen_random_uuid();

-- Check, then use (two calls).
select is(public.booking_verify((select code from k), '203.0.113.2', (select (d ->> 'otp_id')::uuid from c1), '000000') ->> 'state',
          case when (select d ->> 'code' from c1) = '000000' then 'ok' else 'wrong' end, 'a wrong code is wrong');
select pg_temp.new_tx();
select is((select tries from public.sms_otps where id = (select (d ->> 'otp_id')::uuid from c1)),
          (case when (select d ->> 'code' from c1) = '000000' then 0 else 1 end)::smallint, 'and the try is counted');
select is(public.booking_open_session((select code from k), '203.0.113.2', (select (d ->> 'otp_id')::uuid from c1)) ->> 'state', 'expired',
          'a session cannot open before the code is right');
select is(public.booking_verify((select code from k), '203.0.113.2', (select (d ->> 'otp_id')::uuid from c1), (select d ->> 'code' from c1)) ->> 'state',
          'ok', 'the right code is ok');
select is(public.booking_open_session((select code from k), '203.0.113.2', (select (d ->> 'otp_id')::uuid from c1)) ->> 'state', 'expired',
          'checking and using in one transaction is refused (PR 57)');
select pg_temp.new_tx();
create temp table s1 as select public.booking_open_session((select code from k), '203.0.113.2', (select (d ->> 'otp_id')::uuid from c1)) as d;
select is((select d ->> 'state' from s1), 'ok', 'then a session opens');
select ok((select d ->> 'token' from s1) ~ '^[A-Za-z0-9_-]{43}$', 'the token is 32 random bytes');
select is(public.booking_open_session((select code from k), '203.0.113.2', (select (d ->> 'otp_id')::uuid from c1)) ->> 'state', 'expired',
          'a code opens one session only');
select is((select count(*)::int from booking_private.sessions
           where token_hash = extensions.digest((select d ->> 'token' from s1), 'sha256')
             and expires_at between now() + interval '29 minutes' and now() + interval '31 minutes'), 1,
          'only the token''s SHA-256 is kept, for 30 minutes');
select is(public.booking_session_info('A' || repeat('b', 42)) ->> 'state', 'expired', 'an unknown token has no session');
-- A code of another company cannot be checked through this link.
create temp table cb as select pg_temp.code_for((select code from kb), '9844444444', '203.0.113.5') as d;
select is(public.booking_verify((select code from kb), '203.0.113.5', (select (d ->> 'otp_id')::uuid from cb), '111111') ->> 'state', 'off',
          'company B''s link is off');
select is(public.booking_verify((select code from k), '203.0.113.5', (select (d ->> 'otp_id')::uuid from c1), (select d ->> 'code' from c1)) ->> 'state',
          'used', 'a used code stays used');

-- ---------------------------------------------------------------------------
-- The request
-- ---------------------------------------------------------------------------

create temp table i1 as select public.booking_session_info((select d ->> 'token' from s1)) as d;
select is((select d ->> 'state' from i1), 'open', 'the session shows the form');
select ok((select d ->> 'name' from i1) is null and (select jsonb_array_length(d -> 'addresses') from i1) = 0,
          'a new number has no name and no saved addresses');
select is((select (d ->> 'requests_left')::int from i1), 3, 'three requests left today');

-- A number known only from a Quick Entry without a name (DL-5940) is asked for the name too.
savepoint unnamed;
insert into public.customers (tenant_id, mobile, name, is_name_pending, source)
select s.tenant_id, s.mobile, 'New Customer', true, 'other' from booking_private.sessions s
where s.token_hash = extensions.digest((select d ->> 'token' from s1), 'sha256');
select ok(public.booking_session_info((select d ->> 'token' from s1)) ->> 'name' is null,
          'the page does not greet somebody by the stand-in');
select is(public.booking_submit((select d ->> 'token' from s1), '203.0.113.2'::inet, jsonb_build_object(
          'workspace_id', (select ws_id from k), 'requested_on', (app.tenant_today(:tenant_a) + 1)::text,
          'request_key', gen_random_uuid(),
          'new_address', jsonb_build_object('address_text', '12 Rose Street', 'pin_code', '682001'))) ->> 'state',
          'name_required', 'the name is asked');
select is(public.booking_submit((select d ->> 'token' from s1), '203.0.113.2'::inet, jsonb_build_object(
          'workspace_id', (select ws_id from k), 'requested_on', (app.tenant_today(:tenant_a) + 1)::text,
          'request_key', gen_random_uuid(), 'name', 'Asha Booking',
          'new_address', jsonb_build_object('address_text', '12 Rose Street', 'pin_code', '682001'))) ->> 'state',
          'thanks', 'and with it the request is made');
select is(public.booking_session_info((select d ->> 'token' from s1)) ->> 'name', 'Asha Booking', 'the name is kept');
rollback to unnamed;

create function pg_temp.submit(p_token text, p_req jsonb) returns jsonb
language sql as $$ select public.booking_submit(p_token, '203.0.113.2'::inet, p_req) $$;
create temp table base as select jsonb_build_object('workspace_id', (select ws_id from k),
  'requested_on', (app.tenant_today(:tenant_a) + 1)::text, 'notes', 'Fever since yesterday') as r;

select is(pg_temp.submit((select d ->> 'token' from s1), (select r from base) || jsonb_build_object('request_key', gen_random_uuid(),
          'new_address', jsonb_build_object('address_text', '12 Rose Street', 'pin_code', '682001'))) ->> 'state', 'name_required',
          'a new customer gives a name');
select is(pg_temp.submit((select d ->> 'token' from s1), (select r from base) || jsonb_build_object('request_key', gen_random_uuid(),
          'name', 'Asha Booking', 'new_address', jsonb_build_object('address_text', '12 Rose Street', 'pin_code', '999999'))) ->> 'state',
          'area_not_served', 'a pin code the branch does not serve is refused');
select is(pg_temp.submit((select d ->> 'token' from s1), (select r from base) || jsonb_build_object('request_key', gen_random_uuid(),
          'name', 'Asha Booking', 'new_address', jsonb_build_object('address_text', '12 Rose Street'))) ->> 'state',
          'pin_required', 'the pin code is needed where the branch lists pin codes');
select is(pg_temp.submit((select d ->> 'token' from s1), (select r from base) || jsonb_build_object('request_key', gen_random_uuid(),
          'requested_on', (app.tenant_today(:tenant_a) + 15)::text, 'name', 'Asha Booking',
          'new_address', jsonb_build_object('address_text', '12 Rose Street', 'pin_code', '682001'))) ->> 'state',
          'date_invalid', 'a date beyond the booking window is refused');
select is(pg_temp.submit((select d ->> 'token' from s1), (select r from base) || jsonb_build_object('request_key', gen_random_uuid(),
          'name', 'Asha Booking', 'new_address', jsonb_build_object('address_text', '12 Rose Street', 'pin_code', '682001',
          'latitude', 95, 'longitude', 76))) ->> 'state', 'location_invalid', 'a point off the map is refused');
select is(pg_temp.submit((select d ->> 'token' from s1), (select r from base) || jsonb_build_object('request_key', gen_random_uuid(),
          'workspace_id', (select ws_id from kb), 'name', 'Asha Booking',
          'new_address', jsonb_build_object('address_text', '12 Rose Street', 'pin_code', '682001'))) ->> 'state',
          'workspace_invalid', 'another company''s workspace is refused');

create temp table key1 as select gen_random_uuid() as id;
create temp table r1 as select pg_temp.submit((select d ->> 'token' from s1), (select r from base) || jsonb_build_object(
  'request_key', (select id from key1), 'name', 'Asha Booking',
  'new_address', jsonb_build_object('address_text', '12 Rose Street', 'landmark', 'Near the park', 'pin_code', '682 001',
                                    'latitude', 9.981636, 'longitude', 76.299884))) as d;
select is((select d ->> 'state' from r1), 'thanks', 'the request makes a job');
create temp table j1 as select j.* from public.jobs j where j.tenant_id = :tenant_a and j.job_number = (select d ->> 'job_number' from r1);
select is((select order_source from j1), 'booking_link', 'with source Booking link');
select ok((select first_entry_by is null and created_by is null from j1), 'and no first-entry person');
select is((select s.tag from j1 join public.workspace_stages s on s.id = j1.stage_id), 'new', 'in stage New');
select is((select needs_text from j1), 'Fever since yesterday', 'with the customer''s notes');
select is((select location_kind || ' ' || location_link from j1), 'map_link https://www.google.com/maps?q=9.981636,76.299884',
          'the phone''s location is kept as a map link');
select is((select a.latitude::text || ',' || a.pin_code from j1 join public.customer_addresses a on a.id = j1.address_id), '9.981636,682001',
          'the address has the point and the pin code');
select is((select c.name || ' ' || c.mobile from j1 join public.customers c on c.id = j1.customer_id), 'Asha Booking +919811111111',
          'a new customer under the proved mobile');
select is((select count(*)::int from public.booking_requests where tenant_id = :tenant_a and job_id = (select id from j1)
           and status = 'job_created' and mobile = '+919811111111' and ip_address = '203.0.113.2'), 1, 'the request is recorded');
select is((select count(*)::int from public.notifications n where n.tenant_id = :tenant_a and n.event_key = 'jobs.booking_request'
           and n.record_id = (select id from j1)) > 0, true, 'the branch''s queue is told');
select is(pg_temp.submit((select d ->> 'token' from s1), (select r from base) || jsonb_build_object('request_key', (select id from key1),
          'name', 'Asha Booking', 'new_address', jsonb_build_object('address_text', '12 Rose Street', 'pin_code', '682001'))) ->> 'repeat',
          'true', 'the same request again makes nothing new');

create temp table i2 as select public.booking_session_info((select d ->> 'token' from s1)) as d;
select ok((select d ->> 'name' from i2) = 'Asha Booking' and (select jsonb_array_length(d -> 'addresses') from i2) = 1
          and (select jsonb_array_length(d -> 'recent') from i2) = 1, 'now the name, the address and Book again show');
select is((select (d ->> 'requests_left')::int from i2), 2, 'two requests left');
select is(pg_temp.submit((select d ->> 'token' from s1), (select r from base) || jsonb_build_object('request_key', gen_random_uuid(),
          'address_id', (select c.id from public.customer_addresses c where c.tenant_id = :tenant_b limit 1))) ->> 'state',
          'address_invalid', 'another company''s address is refused');
select is(pg_temp.submit((select d ->> 'token' from s1), (select r from base) || jsonb_build_object('request_key', gen_random_uuid(),
          'address_id', (select address_id from j1))) ->> 'state', 'thanks', 'a saved address books again');
select is(pg_temp.submit((select d ->> 'token' from s1), (select r from base) || jsonb_build_object('request_key', gen_random_uuid(),
          'address_id', (select address_id from j1))) ->> 'state', 'thanks', 'the third request of the day');
select is(pg_temp.submit((select d ->> 'token' from s1), (select r from base) || jsonb_build_object('request_key', gen_random_uuid(),
          'address_id', (select address_id from j1))) ->> 'state', 'limit_reached', 'the fourth is refused: 3 per mobile per day');
select is(public.booking_send_code((select code from k), '203.0.113.7', '9811111111', gen_random_uuid()) ->> 'state', 'limit_reached',
          'and no further code is sent for that mobile today');

-- ---------------------------------------------------------------------------
-- Appointments
-- ---------------------------------------------------------------------------

update public.branch_hours set is_open = true, opens_at = '09:00', closes_at = '12:00'
where tenant_id = :tenant_a and branch_id = (select branch_id from k);
delete from public.branch_holidays where tenant_id = :tenant_a and branch_id = (select branch_id from k);
-- The shared fixtures book a slot at this hour tomorrow; when the suite runs between about 03:30
-- and 06:30 UTC that slot falls inside 09:00 to 12:00 here, so free it to keep the checks below
-- the same at any hour of the day.
update public.appointment_slots set released_at = now()
where tenant_id = :tenant_a and released_at is null;
select is(pg_temp.door(:a_manager, 'save_appointments', jsonb_build_object('branch_id', (select branch_id from k),
          'workspace_id', (select ws_id from k), 'is_slots_on', true, 'slot_minutes', 60, 'jobs_per_slot', 1, 'booking_ahead_days', 7)),
          'not_allowed', 'without "Manage settings" (a branch manager by default) slot settings cannot change');
select is(pg_temp.door(:a_owner, 'save_appointments', jsonb_build_object('branch_id', (select branch_id from k),
          'workspace_id', (select ws_id from k), 'is_slots_on', true, 'slot_minutes', 60, 'jobs_per_slot', 1, 'booking_ahead_days', 7)),
          'ok', 'the Owner sets 60-minute slots, one job each');
select is(pg_temp.door(:a_owner, 'save_company', '{"booking_link_on": true, "appointments_on": true}'), 'ok',
          'the Owner switches the Appointments add-on on');
select is(pg_temp.door(:b_owner, 'save_appointments', jsonb_build_object('branch_id', (select branch_id from k),
          'workspace_id', (select ws_id from k), 'is_slots_on', false, 'slot_minutes', 60, 'jobs_per_slot', 1, 'booking_ahead_days', 7)),
          'branch_invalid', 'company B cannot change company A''s slots');

create temp table s2 as select pg_temp.sign_in((select code from k), '9855555555', '203.0.113.8') as t;
select ok((select t from s2) is not null, 'a second customer signs in');
create temp table sl as select public.booking_slots((select t from s2), (select ws_id from k), app.tenant_today(:tenant_a) + 1) as d;
select is((select jsonb_array_length(d -> 'slots') from sl), 3, 'three free slots tomorrow (09:00 to 12:00)');
select is(pg_temp.submit((select t from s2), (select r from base) || jsonb_build_object('request_key', gen_random_uuid(),
          'name', 'Ravi Slot', 'new_address', jsonb_build_object('address_text', '4 Lake Road', 'pin_code', '682001'))) ->> 'state',
          'slot_required', 'with slots on, a slot is needed');
create temp table r2 as select pg_temp.submit((select t from s2), (select r from base) || jsonb_build_object('request_key', gen_random_uuid(),
  'name', 'Ravi Slot', 'slot_starts_at', (select d -> 'slots' -> 0 ->> 'starts_at' from sl),
  'new_address', jsonb_build_object('address_text', '4 Lake Road', 'pin_code', '682001'))) as d;
select is((select d ->> 'slot' from r2), '9:00 AM to 10:00 AM', 'the slot is booked');
select is((select jsonb_array_length(public.booking_slots((select t from s2), (select ws_id from k), app.tenant_today(:tenant_a) + 1) -> 'slots')), 2,
          'a full slot is hidden');
select is(pg_temp.submit((select t from s2), (select r from base) || jsonb_build_object('request_key', gen_random_uuid(),
          'name', 'Ravi Slot', 'slot_starts_at', (select d -> 'slots' -> 0 ->> 'starts_at' from sl),
          'new_address', jsonb_build_object('address_text', '4 Lake Road', 'pin_code', '682001'))) ->> 'state', 'slot_full',
          'and refused if sent anyway');
select is((select count(*)::int from public.jobs where tenant_id = :tenant_a and customer_id =
           (select id from public.customers where tenant_id = :tenant_a and mobile = '+919855555555')), 1,
          'the refused request left no job behind');
select is((select requested_window from public.jobs where tenant_id = :tenant_a and job_number = (select d ->> 'job_number' from r2)),
          '9:00 AM to 10:00 AM', 'the job carries the slot as its time window');
create temp table j2 as select id, branch_id from public.jobs where tenant_id = :tenant_a and job_number = (select d ->> 'job_number' from r2);
select is(pg_temp.val_as(:a_manager, format('select public.appointments_calendar(%L, %L, %L, 2) -> 1 -> ''slots'' -> 0 ->> ''booked''',
          (select branch_id from k), (select ws_id from k), app.tenant_today(:tenant_a))), '1', 'the calendar shows the booked slot');
select is(pg_temp.val_as(:b_owner, format('select public.appointments_calendar(%L, %L, %L, 2)::text',
          (select branch_id from k), (select ws_id from k), app.tenant_today(:tenant_a))), '[]', 'company B sees nothing of it');
select is(pg_temp.door(:a_manager, 'book_slot', jsonb_build_object('job_id', (select id from j2),
          'slot_starts_at', (select d -> 'slots' -> 1 ->> 'starts_at' from sl))), 'ok', 'staff move the job to another slot');
select is((select count(*)::int from public.appointment_slots where job_id = (select id from j2) and released_at is null), 1,
          'one live slot per job');
select is(pg_temp.door(:b_owner, 'book_slot', jsonb_build_object('job_id', (select id from j2),
          'slot_starts_at', (select d -> 'slots' -> 2 ->> 'starts_at' from sl))), 'job_not_found', 'company B cannot touch it');
update public.jobs set cancelled_at = now(), cancel_reason = 'customer_cancelled' where id = (select id from j2);
select is((select count(*)::int from public.appointment_slots where job_id = (select id from j2) and released_at is null), 0,
          'cancelling the job frees its slot');
select is(pg_temp.err_as('postgres', format('update public.appointment_slots set released_at = null where job_id = %L', (select id from j2))),
          '42501', 'a freed slot stays freed');

-- Review fixes of PR 71.
-- B1: the slot must be on the requested day, and slots are listed only inside the booking window.
select is(pg_temp.submit((select t from s2), (select r from base) || jsonb_build_object('request_key', gen_random_uuid(),
          'requested_on', (app.tenant_today(:tenant_a) + 2)::text, 'slot_starts_at', (select d -> 'slots' -> 2 ->> 'starts_at' from sl),
          'new_address', jsonb_build_object('address_text', '4 Lake Road', 'pin_code', '682001'))) ->> 'state', 'slot_invalid',
          'a slot on another day than the requested one is refused');
select is((select count(*)::int from public.jobs where tenant_id = :tenant_a and customer_id =
           (select id from public.customers where tenant_id = :tenant_a and mobile = '+919855555555')), 1,
          'and leaves no job behind');
select is(jsonb_array_length(public.booking_slots((select t from s2), (select ws_id from k), app.tenant_today(:tenant_a) + 30) -> 'slots'), 0,
          'no slots are listed beyond the booking window (7 days)');
select is(jsonb_array_length(public.booking_slots((select t from s2), (select ws_id from k), app.tenant_today(:tenant_a) + 7) -> 'slots'), 3,
          'the last day of the window still lists its slots');

-- S5: after the slot length changes, a booking still counts against every slot it overlaps.
select is(pg_temp.submit((select t from s2), (select r from base) || jsonb_build_object('request_key', gen_random_uuid(),
          'slot_starts_at', (select d -> 'slots' -> 2 ->> 'starts_at' from sl),
          'new_address', jsonb_build_object('address_text', '4 Lake Road', 'pin_code', '682001'))) ->> 'state', 'thanks',
          'the 11:00 slot is booked');
select is(pg_temp.door(:a_owner, 'save_appointments', jsonb_build_object('branch_id', (select branch_id from k),
          'workspace_id', (select ws_id from k), 'is_slots_on', true, 'slot_minutes', 30, 'jobs_per_slot', 1, 'booking_ahead_days', 7)),
          'ok', 'the Owner changes to 30-minute slots');
select is((select array_agg(split_part(x ->> 'label', ' to ', 1) order by x ->> 'starts_at')
           from jsonb_array_elements(public.booking_slots((select t from s2), (select ws_id from k), app.tenant_today(:tenant_a) + 1) -> 'slots') x),
          array['9:00 AM', '9:30 AM', '10:00 AM', '10:30 AM'], 'both 30-minute halves of the booked hour are full');

-- S3: the slot-settings helper gives a signed-in user nothing of another company.
select is(pg_temp.val_as(:b_owner, format('select (app.booking_slot_settings(%L, %L, %L)).id::text',
          (select tenant_id from k), (select branch_id from k), (select ws_id from k))), null, 'company B reads nothing of company A''s slot settings');
select isnt(pg_temp.val_as(:a_owner, format('select (app.booking_slot_settings(%L, %L, %L)).id::text',
          (select tenant_id from k), (select branch_id from k), (select ws_id from k))), null, 'company A reads its own');

-- S6: staff screens do not get customers' internet addresses.
select ok(not has_column_privilege('authenticated', 'public.booking_requests', 'ip_address', 'select')
          and has_column_privilege('authenticated', 'public.booking_requests', 'mobile', 'select'),
          'the address column of booking requests is withheld from signed-in users');

-- B2: IPv6 addresses count by their /64 block.
select is((select count(*)::int from generate_series(1, 5) g
           where public.booking_send_code((select code from k), ('2001:db8:5:5::' || g)::inet, '98770000' || (10 + g), gen_random_uuid())
                 ->> 'state' = 'sent'), 5, 'five codes from five addresses of one IPv6 /64');
select is(public.booking_send_code((select code from k), '2001:db8:5:5:ffff::9', '9877000099', gen_random_uuid()) ->> 'state', 'busy',
          'a sixth address of the same /64 is held to the same 5 an hour');
select is(public.booking_send_code((select code from k), '2001:db8:5:6::1', '9877000098', gen_random_uuid()) ->> 'state', 'sent',
          'another /64 is counted on its own');
select is(public.booking_send_code((select code from k), null, '9877000097', gen_random_uuid()) ->> 'state', 'sent',
          'an unknown address is counted in its own bucket, not with everyone (S4)');

-- B3: a number that cannot get an SMS, and a company in a country SMS does not serve.
select is(public.booking_send_code((select code from k), '198.51.100.61', '0484 234 5678', gen_random_uuid()) ->> 'state', 'mobile_invalid',
          'a landline number is answered as not a valid mobile');
select is((select phone_country_code from public.tenant_settings where tenant_id = :tenant_a), '+91', 'company A is in India');
update public.tenant_settings set phone_country_code = '+971' where tenant_id = :tenant_a;
select is(public.booking_send_code((select code from k), '198.51.100.62', '501234567', gen_random_uuid()) ->> 'state', 'call_branch',
          'a company in a country SMS does not serve gets "Please call", not a failure');
update public.tenant_settings set phone_country_code = '+91' where tenant_id = :tenant_a;

-- B2: at most 6 booking codes a day to one number, from any address.
-- (The test ages each code by 20 minutes so PR 57's own 15-minute and 30-second limits do not answer first.)
alter table public.sms_otps disable trigger sms_otps_guard, disable trigger sms_otps_row_defaults;
create function pg_temp.send_aged(p_code text, p_i integer) returns text
language plpgsql as $$
declare v text;
begin
  v := public.booking_send_code(p_code, ('198.51.100.' || (100 + p_i))::inet, '9866666666', gen_random_uuid()) ->> 'state';
  update public.sms_otps set created_at = created_at - interval '20 minutes'
  where purpose = 'booking' and mobile like '%9866666666';
  return v;
end;
$$;
select is((select string_agg(pg_temp.send_aged((select code from k), g), ',' order by g) from generate_series(1, 7) g),
          'sent,sent,sent,sent,sent,sent,call_branch', 'the seventh code of the day to one number is refused, from fresh addresses');
alter table public.sms_otps enable trigger sms_otps_guard, enable trigger sms_otps_row_defaults;

-- ---------------------------------------------------------------------------
-- Link code, reads and rights
-- ---------------------------------------------------------------------------

select is(pg_temp.val_as(:b_owner, 'select jsonb_array_length(public.booking_settings() -> ''branches'')::text')::int,
          (select count(*)::int from public.branches where tenant_id = :tenant_b and is_active), 'company B''s settings list only its branches');
select is(pg_temp.val_as(:a_field1, 'select public.booking_settings()::text'), null, 'field staff do not get the settings');
select is(pg_temp.door(:a_owner, 'new_code', jsonb_build_object('branch_id', (select branch_id from k))), 'ok', 'a new link code');
select is(public.booking_page((select code from k), '203.0.113.9') ->> 'state', 'not_found', 'the old link stops working');
select is(public.booking_session_info((select t from s2)) ->> 'state', 'expired', 'and its sessions end');
select is(pg_temp.err_as('authenticated', 'select public.booking_page(''x'', null)'), '42501', 'signed-in users cannot call the public doors');
select is(pg_temp.err_as('anon', format('select public.booking_submit(%L, null, ''{}'')', (select t from s2))), '42501',
          'nor can signed-out visitors (only the server)');
select is(pg_temp.err_as('authenticated', 'select count(*) from booking_private.sessions'), '42501', 'sessions are not readable');
select is(pg_temp.err_as('authenticated', 'select public.booking_action(gen_random_uuid(), null, ''save_company'', ''{}'')'), '42501',
          'the staff door is server only');

select * from finish();
rollback;
