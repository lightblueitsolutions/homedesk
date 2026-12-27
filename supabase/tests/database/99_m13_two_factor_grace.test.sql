-- Standard 8.1 §5.7 "When a role becomes Mandatory" (DL-5943, card TC-P22M4-28): the grace period, the
-- open sessions that owe the second step, the Super Admin role always covered, and first of all that
-- nobody is locked out by it.
begin;
\ir _fixtures.psql

select plan(142);

create function pg_temp.sid() returns uuid language sql as $$
  select (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid $$;
create function pg_temp.act_in(p_user uuid, p_session uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v_hint text; v_state text;
begin
  -- Making a role weaker asks for a fresh second step (DL-5872); 99_two_factor_weaken tests that rule. Here it was given.
  if p_action = 'role_two_factor' then
    update app_auth.sessions set fresh_step_at = now() where session_id = p_session;
  end if;
  return public.sign_in_action(p_session, '198.51.100.83'::inet, p_action, p_args);
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return jsonb_build_object('refused', case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end);
end;
$$;
create function pg_temp.act(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return pg_temp.act_in(p_user, pg_temp.sid(), p_action, p_args);
end;
$$;
create temp table hold (k text primary key, v jsonb);
create function pg_temp.s(p_k text) returns uuid language sql as $$ select (v ->> 'session_id')::uuid from hold where k = p_k $$;
-- A sign-in as the server finishes it, kept under a name.
create function pg_temp.start(p_k text, p_user uuid, p_code boolean default false, p_ready boolean default true,
                              p_trust text default null) returns jsonb
language plpgsql as $$
declare v_s uuid := gen_random_uuid(); v jsonb;
begin
  v := public.auth_start_session('staff', p_user, v_s, '10.83.0.1', 'Test', p_code, null, p_trust, p_ready)
       || jsonb_build_object('session_id', v_s);
  insert into hold values (p_k, v) on conflict (k) do update set v = excluded.v;
  return v;
end;
$$;
create function pg_temp.read_in(p_user uuid, p_session uuid, p_sql text) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_user, 'role', 'authenticated', 'session_id', p_session)::text, true);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  reset role;
  return v;
end;
$$;
create function pg_temp.status(p_user uuid, p_k text) returns text language sql as $$
  select pg_temp.read_in(p_user, pg_temp.s(p_k), 'select public.my_session()') ->> 'status' $$;
create function pg_temp.reads(p_user uuid, p_k text) returns boolean language sql as $$
  select pg_temp.read_in(p_user, pg_temp.s(p_k), 'select to_jsonb(count(*)) from public.staff_profiles')::text::int > 0 $$;
-- The days of grace pass: what was "in n days" is now a second ago.
create function pg_temp.grace_over() returns void language sql as $$
  update app_auth.role_two_factor set mandatory_from = now() - interval '1 second' where mandatory_from > now();
  update app_auth.sessions set second_step_due_at = now() - interval '1 second' where second_step_due_at > now(); $$;
create function pg_temp.role(p_role uuid, p_mode text, p_methods jsonb, p_more jsonb default '{}') returns jsonb language sql as $$
  select pg_temp.act('d1c00000-0000-4000-8000-000000000001', 'role_two_factor',
    jsonb_build_object('role_id', p_role, 'mode', p_mode, 'methods', p_methods, 'remember_days', 7, 'email_ready', true) || p_more) $$;

\set rec_role '(select role_id from public.staff_profiles where id = ''d1c00000-0000-4000-8000-000000000003'')'
\set cash_role '(select role_id from public.staff_profiles where id = ''d1c00000-0000-4000-8000-000000000004'')'
\set owner_role '(select role_id from public.staff_profiles where id = ''d1c00000-0000-4000-8000-000000000001'')'
\set secret '''v1.aaaaaaaaaaaaaaaa.bbbbbbbbbbbbbbbbbbbbbbbb'''
\set trust1 '''3333333333333333333333333333333333333333333333333333333333333333'''
update public.staff_profiles set email = 'reception83@test.invalid' where id = :a_reception;
update public.staff_profiles set email = 'owner83@test.invalid' where id = :a_owner;
update public.staff_profiles set email = null where id = :a_cashier;
select public.auth_provision_password(:a_reception, 'Old-pass-83');
-- Not their first sign-in, which has a code of its own (DL-3132).
insert into app_auth.sign_in_state (user_id, last_signed_in_at) values (:a_owner, now() - interval '1 day')
on conflict (user_id) do update set last_signed_in_at = excluded.last_signed_in_at;

-- ---------------------------------------------------------------- 1. the Super Admin first, then the others
select is(pg_temp.role(:rec_role, 'mandatory', '["app"]') ->> 'refused', 'two_factor_first',
  'a Super Admin without two-factor of their own makes no role Mandatory');
select is((select count(*)::int from app_auth.role_two_factor where tenant_id = :tenant_a), 0, 'and nothing is saved');
select is(pg_temp.role(:owner_role, 'mandatory', '["app"]') ->> 'refused', 'two_factor_first', 'nor their own role');
select is(pg_temp.role(:owner_role, 'mandatory', '["email"]') ->> 'refused', 'two_factor_first',
  'nor by email code, while no email code of theirs was ever entered: the address may be wrong');
-- An email code proves the way in only with a password, and only for the address of today.
insert into app_auth.sign_in_codes (user_id, code_hash, expires_at, used_at, created_at)
values (:a_owner, 'x', now(), now() - interval '1 day', now() - interval '1 day');
update app_auth.sign_in_state set email_changed_at = now() - interval '2 days' where user_id = :a_owner;
select is(pg_temp.role(:owner_role, 'mandatory', '["email"]', '{"grace_days": 0}') ->> 'refused', 'two_factor_first',
  'nor with an email code that was entered, but no password: an email code is never followed by a second one');
select public.auth_provision_password(:a_owner, 'Old-pass-84');
select is(app.two_factor_ready('{"methods": ["email"]}', :a_owner), true, 'with a password it counts');
update public.staff_profiles set email = 'owner84@test.invalid' where id = :a_owner;
select is(app.two_factor_ready('{"methods": ["email"]}', :a_owner), false, 'after a new email address it does not');
select is(app.two_factor_ready('{"methods": ["app"], "has_app": false}', :a_owner), false, 'and never for an app that is not set up');
select pg_temp.start('desk', :a_owner);
select is(pg_temp.act_in(:a_owner, pg_temp.s('desk'), 'my_authenticator', jsonb_build_object('secret_enc', :secret, 'step', 100)) ->> 'saved', 'true',
  'they set up the app in My profile, although no role uses two-factor yet');
select is(pg_temp.role(:rec_role, 'mandatory', '["app"]', '{"grace_days": 15}') ->> 'refused', 'value_invalid', 'more than 14 days is refused');
select is(pg_temp.role(:rec_role, 'mandatory', '["app"]', '{"grace_days": -1}') ->> 'refused', 'value_invalid', 'less than none too');
select is(pg_temp.role(:rec_role, 'mandatory', '["app"]', '{"grace_days": "soon"}') ->> 'refused', 'value_invalid', 'and a word');

-- ---------------------------------------------------------------- 2. a grace period: everybody keeps working
select pg_temp.start('pc', :a_reception);
select pg_temp.start('phone', :a_reception, true);
select pg_temp.start('till', :a_cashier);
select pg_temp.start('boss', :a_owner);
select is(pg_temp.role(:rec_role, 'mandatory', '["app","email"]') ->> 'saved', 'true', 'with their own app they make the role Mandatory');
select is((select mandatory_from from app_auth.role_two_factor where role_id = :rec_role), now() + interval '7 days', '7 days when nothing is said');
select is((select mode from app_auth.role_two_factor where role_id = :owner_role), 'mandatory', 'the Super Admin role is Mandatory with it');
select is((select mandatory_from from app_auth.role_two_factor where role_id = :owner_role), now() + interval '7 days', 'from the same moment');
select is((select second_step_due_at from app_auth.sessions where session_id = pg_temp.s('desk')), null,
  'the session in which they set the app up before gave its second step then: it owes nothing');
select is(pg_temp.status(:a_reception, 'pc'), 'live', 'an open session goes on during the grace period');
select ok(pg_temp.reads(:a_reception, 'pc'), 'and reads as before');
select is(pg_temp.read_in(:a_reception, pg_temp.s('pc'), 'select public.my_two_factor(true)') ->> 'starts_at',
  (select to_jsonb(mandatory_from) #>> '{}' from app_auth.role_two_factor where role_id = :rec_role), 'the person can read from when');
select is(pg_temp.read_in(:a_reception, pg_temp.s('pc'), 'select public.my_two_factor(true)') ->> 'applies', 'false', 'it does not apply yet');
select is(pg_temp.read_in(:a_reception, pg_temp.s('pc'), 'select public.my_access()') -> 'two_factor' ->> 'set_up', 'true',
  'every page can tell the person to set it up');
select is(pg_temp.read_in(:a_reception, pg_temp.s('pc'), 'select public.my_access()') -> 'two_factor' ->> 'starts_at',
  (select to_jsonb(mandatory_from) #>> '{}' from app_auth.role_two_factor where role_id = :rec_role), 'and until when');
select is(pg_temp.read_in(:a_cashier, pg_temp.s('till'), 'select public.my_access()') -> 'two_factor', 'null'::jsonb, 'another role sees nothing of it');
select is((select second_step_due_at from app_auth.sessions where session_id = pg_temp.s('till')), null, 'another role''s session owes nothing');
select is((select count(*)::int from public.notifications where recipient_staff_id = :a_reception and event_key = 'access.two_factor_required'), 1,
  'the person is told once');
select ok((select params ->> 'from' from public.notifications where recipient_staff_id = :a_reception and event_key = 'access.two_factor_required') <> '',
  'with the day it starts');
select is((select count(*)::int from public.notifications where recipient_staff_id = :a_cashier and event_key = 'access.two_factor_required'), 0,
  'nobody else is');
select ok(exists (select 1 from public.activity_log where action = 'access.role.two_factor_changed' and record_id = :rec_role
                  and new_values ? 'mandatory_from'), 'the date is in the log');
select ok(exists (select 1 from public.activity_log where action = 'access.role.two_factor_changed' and record_id = :owner_role
                  and new_values ->> 'mode' = 'mandatory'), 'the Super Admin role''s change too');
select is(pg_temp.start('new', :a_reception) ->> 'needs_code', 'false', 'a new sign-in during the grace period asks nothing more');
select is(pg_temp.start('code', :a_reception, true) ->> 'needs_code', 'false', 'nor after an email code');
select is(app.auth_session_is_recovery(pg_temp.s('code')), false, 'but a Mandatory role gets no password reset by email any more');
select is((select second_step_due_at from app_auth.sessions where session_id = pg_temp.s('new')), now() + interval '7 days',
  'a session begun during the grace period owes the second step from the same moment');
-- The date does not move by saving again.
select is(pg_temp.role(:rec_role, 'mandatory', '["app","email"]', '{"grace_days": 14}') ->> 'saved', 'true', 'the role is saved again with 14 days');
select is((select mandatory_from from app_auth.role_two_factor where role_id = :rec_role), now() + interval '7 days', 'and the date stays');
select is((select count(*)::int from public.notifications where recipient_staff_id = :a_reception and event_key = 'access.two_factor_required'), 1,
  'nobody is told again');
select is(pg_temp.role(:owner_role, 'optional', '["app"]') ->> 'refused', 'super_admin_covered',
  'the Super Admin role stays Mandatory while another role is');

-- ---------------------------------------------------------------- 3. set up in the grace period: never asked again in that session
select is(pg_temp.act_in(:a_reception, pg_temp.s('new'), 'my_authenticator', jsonb_build_object('secret_enc', :secret, 'step', 200)) ->> 'saved', 'true',
  'a person sets up the app in My profile');
select is((select second_step_due_at from app_auth.sessions where session_id = pg_temp.s('new')), null,
  'the code they entered there is this session''s second step');
select isnt((select second_step_due_at from app_auth.sessions where session_id = pg_temp.s('pc')), null, 'their other devices give one when it starts');
-- An app that is there already: whoever holds only an open session does not put their own in its place.
select is(pg_temp.act_in(:a_reception, pg_temp.s('pc'), 'my_authenticator', jsonb_build_object('secret_enc', :secret || 'x', 'step', 201)) ->> 'refused',
  'app_in_use', 'a session without a second step does not replace the app');
select is((select secret_enc from app_auth.totp where user_id = :a_reception), :secret, 'the app of the person still works');
select is(pg_temp.act_in(:a_reception, pg_temp.s('new'), 'my_authenticator', jsonb_build_object('secret_enc', :secret, 'step', 202)) ->> 'saved', 'true',
  'the session that gave one does');
select is(pg_temp.act_in(:a_owner, pg_temp.s('boss'), 'my_authenticator', jsonb_build_object('secret_enc', :secret || 'x', 'step', 203)) ->> 'refused',
  'app_in_use', 'the same for a Super Admin');
select is(pg_temp.act_in(:a_owner, pg_temp.s('boss'), 'my_backup_codes',
  jsonb_build_object('hashes', (select jsonb_agg(lpad(to_hex(n), 64, '0')) from generate_series(1, 10) n))) ->> 'refused',
  'app_in_use', 'nor does it make backup codes, which would open the second step later');
select is(pg_temp.act_in(:a_owner, pg_temp.s('desk'), 'my_backup_codes',
  jsonb_build_object('hashes', (select jsonb_agg(lpad(to_hex(n), 64, '0')) from generate_series(1, 10) n))) ->> 'saved',
  'true', 'the session that gave its second step does');
-- Setting up the app is no email code: it gives no new password without the old one.
update app_auth.sessions set created_at = now() - interval '3 days' where session_id = pg_temp.s('code');
insert into app_auth.sessions (session_id, user_id, kind, tenant_id, staff_id, needs_code, code_verified_at, signed_in_by, created_at)
values ('83000000-0000-4000-8000-000000000001', :a_cashier, 'staff', :tenant_a, :a_cashier, true, now() - interval '3 days', 'code', now() - interval '3 days');
insert into hold values ('mailbox', '{"session_id": "83000000-0000-4000-8000-000000000001"}');
select is(app.auth_session_is_recovery(pg_temp.s('mailbox')), false, 'an email-code sign-in of three days ago gives no new password');
select pg_temp.role(:cash_role, 'off', '["app"]');
select is(pg_temp.act_in(:a_cashier, pg_temp.s('mailbox'), 'my_authenticator', jsonb_build_object('secret_enc', :secret, 'step', 210)) ->> 'saved', 'true',
  'the app is set up in it');
select is(app.auth_session_is_recovery(pg_temp.s('mailbox')), false, 'and it still gives none');
-- An app nobody is asked for yet: replaced only right after a sign-in, which took the password.
select pg_temp.start('fresh', :a_cashier);
select is(pg_temp.act_in(:a_cashier, pg_temp.s('fresh'), 'my_authenticator', jsonb_build_object('secret_enc', :secret, 'step', 211)) ->> 'saved', 'true',
  'a person who just signed in replaces an app that no sign-in asks for');
select is((select second_step from app_auth.sessions where session_id = pg_temp.s('fresh')), null, 'which is no second step');
update app_auth.sessions set created_at = now() - interval '16 minutes' where session_id = pg_temp.s('fresh');
select is(pg_temp.act_in(:a_cashier, pg_temp.s('fresh'), 'my_authenticator', jsonb_build_object('secret_enc', :secret, 'step', 212)) ->> 'refused',
  'app_in_use', 'a session that is open for longer does not');
delete from app_auth.sessions where session_id in (pg_temp.s('mailbox'), pg_temp.s('fresh'));
delete from app_auth.role_two_factor where role_id = :cash_role;
delete from app_auth.totp where user_id in (:a_reception, :a_cashier);
update app_auth.sessions set needs_code = false, code_verified_at = null, second_step = null, second_step_due_at = now() + interval '7 days'
where session_id = pg_temp.s('new');

-- ---------------------------------------------------------------- 4. the grace period ends
select pg_temp.grace_over();
select is(pg_temp.status(:a_reception, 'pc'), 'needs_code', 'an open session without a second step is sent to it');
select is(pg_temp.reads(:a_reception, 'pc'), false, 'and reads nothing until then');
select is(pg_temp.act_in(:a_reception, pg_temp.s('pc'), 'my_username', '{"username": "rec.other"}') ->> 'refused', '42501', 'nor saves');
select is((select revoked_at from app_auth.sessions where session_id = pg_temp.s('pc')), null, 'it is not signed out');
select is(pg_temp.status(:a_owner, 'desk'), 'live', 'the session in which the app was set up works on');
select is(pg_temp.status(:a_owner, 'boss'), 'needs_code', 'the Super Admin''s other one is asked too');
select is(pg_temp.status(:a_cashier, 'till'), 'live', 'another role works on');
select is(public.auth_two_factor_step(pg_temp.s('pc'), true) ->> 'waiting', 'false', 'nothing waits before the page asks');
select is(public.auth_two_factor_owe(pg_temp.s('pc'), true) ->> 'outcome', 'waiting', 'the page asks');
select is(public.auth_two_factor_step(pg_temp.s('pc'), true) ->> 'step', 'app_setup', 'no app yet: set it up');
-- The device list keeps it, so that a stolen one can be signed out.
select is((select count(*)::int from jsonb_array_elements(app.auth_session_rows(:tenant_a, :a_reception)) r
           where r ->> 'session_id' = pg_temp.s('pc')::text and (r ->> 'owes_second_step')::boolean), 1, 'the list of devices shows it as waiting');
select is((select count(*)::int from jsonb_array_elements(app.auth_session_rows(:tenant_a, :a_cashier)) r
           where (r ->> 'owes_second_step')::boolean), 0, 'and no other');
-- Setting up an app takes longer than a short idle limit.
update public.tenant_settings set idle_sign_out_minutes = 60 where tenant_id = :tenant_a;
update app_auth.sessions set last_seen_at = now() - interval '61 minutes' where session_id = pg_temp.s('pc');
select is(pg_temp.status(:a_reception, 'pc'), 'needs_code', 'a session at the second step has its half hour, whatever the idle limit');
select is(public.auth_two_factor_owe(pg_temp.s('pc'), true) ->> 'outcome', 'waiting', 'and the page still asks');
update app_auth.sessions set step_started_at = now() - interval '31 minutes' where session_id = pg_temp.s('pc');
select is(pg_temp.status(:a_reception, 'pc'), 'idle', 'after it, the idle limit counts');
select is(public.auth_two_factor_owe(pg_temp.s('pc'), true) ->> 'outcome', 'nothing', 'and no code brings it back');
update app_auth.sessions set last_seen_at = now(), step_started_at = now() where session_id = pg_temp.s('pc');
select is(public.auth_two_factor_step(pg_temp.s('pc'), true) ->> 'can_use_email', 'true', 'or an email code, where the role allows it');
select is(public.auth_two_factor_step(pg_temp.s('pc'), true) ->> 'owed', 'true', 'the page can say why it asks');
select is(public.auth_two_factor_owe(pg_temp.s('pc'), true) ->> 'outcome', 'waiting', 'asking twice changes nothing');
select is(pg_temp.status(:a_reception, 'pc'), 'needs_code', 'and opens nothing');
select ok((public.auth_two_factor_use_email(pg_temp.s('pc'), '10.83.0.2', true) ->> 'code') ~ '^[0-9]{6}$', 'they take the email code');
select is(public.auth_two_factor_step(pg_temp.s('pc'), true) ->> 'can_use_app', 'true', 'a wrong address is no trap: back to the app');
select is(public.auth_two_factor_use_app(pg_temp.s('pc')) ->> 'outcome', 'ok', 'which works');
select is(public.auth_two_factor_step(pg_temp.s('pc'), true) ->> 'step', 'app_setup', 'as set-up');
-- Half an hour later they come back.
update app_auth.sessions set step_started_at = now() - interval '31 minutes' where session_id = pg_temp.s('pc');
select is(public.auth_two_factor_app_setup(pg_temp.s('pc'), '10.83.0.2', :secret, 300, null) ->> 'outcome', 'expired', 'an old screen no longer counts');
select is(public.auth_two_factor_owe(pg_temp.s('pc'), true) ->> 'outcome', 'waiting', 'the page starts it anew');
select is(public.auth_two_factor_app_setup(pg_temp.s('pc'), '10.83.0.2', :secret, 301, null) ->> 'outcome', 'ok', 'and the first right code finishes it');
select is(pg_temp.status(:a_reception, 'pc'), 'live', 'the session goes on where it was');
select ok(pg_temp.reads(:a_reception, 'pc'), 'and reads');
select is(public.auth_two_factor_owe(pg_temp.s('pc'), true) ->> 'outcome', 'nothing', 'it owes nothing any more');
-- The other devices: now with the app. The phone stood at "set up" before the app was set up on the PC.
update app_auth.sessions set needs_code = true, code_verified_at = null, second_step = 'app_setup', step_started_at = now()
where session_id = pg_temp.s('phone');
select is(public.auth_two_factor_owe(pg_temp.s('phone'), true) ->> 'outcome', 'waiting', 'the phone, which came in by email code');
select is(public.auth_two_factor_step(pg_temp.s('phone'), true) ->> 'step', 'app', 'is asked for the app code');
select is(public.auth_two_factor_step(pg_temp.s('phone'), true) ->> 'can_use_email', 'false', 'never for a second email code');
select is(public.auth_two_factor_app_result(pg_temp.s('phone'), '10.83.0.3', null, null) ->> 'outcome', 'wrong', 'a wrong code opens nothing');
select is(pg_temp.status(:a_reception, 'phone'), 'needs_code', 'it still waits');
select is(public.auth_two_factor_app_result(pg_temp.s('phone'), '10.83.0.3', 302, null) ->> 'outcome', 'ok', 'the right one does');
select is(pg_temp.status(:a_reception, 'phone'), 'live', 'and it goes on');
-- An idle or ended session is not brought back by a code.
update app_auth.sessions set last_seen_at = now() - interval '40 days' where session_id = pg_temp.s('new');
select is(pg_temp.status(:a_reception, 'new'), 'idle', 'a session that was left alone is idle, as always');
select is(public.auth_two_factor_owe(pg_temp.s('new'), true) ->> 'outcome', 'nothing', 'and is not asked for a code');
select is(public.auth_two_factor_owe(gen_random_uuid(), true) ->> 'outcome', 'nothing', 'nor is a session nobody knows');
-- Wrong codes are counted for as long as the session lives, however often the page starts anew.
select pg_temp.start('guess', :a_reception);
update app_auth.sessions set needs_code = false, second_step = null, second_step_due_at = now() - interval '1 second' where session_id = pg_temp.s('guess');
create function pg_temp.guess(p_k text, p_n integer) returns text language plpgsql as $$
declare v text;
begin
  for i in 1..p_n loop
    update app_auth.sessions set step_started_at = now() - interval '31 minutes' where session_id = pg_temp.s(p_k);
    update app_auth.sign_in_state set failed_password_count = 0;
    perform public.auth_two_factor_owe(pg_temp.s(p_k), true);
    v := public.auth_two_factor_app_result(pg_temp.s(p_k), null, null, null) ->> 'outcome';
  end loop;
  return v;
end $$;
select is(pg_temp.guess('guess', 9), 'wrong', 'nine wrong codes, each after a new start of the page');
select is(pg_temp.guess('guess', 1), 'too_many', 'the tenth ends the session');
select is(pg_temp.status(:a_reception, 'guess'), 'ended', 'which is then signed out');
-- New sign-ins from now on.
select is(pg_temp.start('after', :a_reception) ->> 'second_step', 'app', 'a new sign-in asks for the second step at once');

-- A reset by an admin: the person may have lost the phone with an open session on it, so every device is signed out.
select pg_temp.start('stolen', :a_reception);
update app_auth.sessions set needs_code = false, second_step = null, second_step_due_at = now() - interval '1 second' where session_id = pg_temp.s('stolen');
select is(public.auth_two_factor_owe(pg_temp.s('stolen'), true) ->> 'outcome', 'waiting', 'a session stands at the app code');
select is(pg_temp.act(:a_owner, 'reset_two_factor', jsonb_build_object('staff_id', :a_reception, 'identity_checked', true)) ->> 'reset', 'true', 'the Super Admin resets the person');
select is(public.auth_two_factor_owe(pg_temp.s('stolen'), true) ->> 'outcome', 'nothing', 'the session is not offered an app of its own');
select is(pg_temp.status(:a_reception, 'stolen'), 'ended', 'it is signed out');
select is((select count(*)::int from app_auth.sessions where user_id = :a_reception and revoked_at is null), 0, 'with every other one of the person');

-- ---------------------------------------------------------------- 5. "Now", and a session that came through it already
select is(pg_temp.role(:cash_role, 'optional', '["app","email"]') ->> 'saved', 'true', 'another role, Optional first');
insert into app_auth.staff_two_factor (staff_id, tenant_id, is_on) values (:a_cashier, :tenant_a, true);
insert into app_auth.totp (user_id, secret_enc, last_step) values (:a_cashier, :secret, 1);
select pg_temp.start('till2', :a_cashier);
select is(public.auth_two_factor_app_result(pg_temp.s('till2'), '10.83.0.4', 50, :trust1) ->> 'outcome', 'ok', 'a person who uses it by choice');
select pg_temp.start('till3', :a_cashier, false, true, :trust1);
select is(pg_temp.role(:cash_role, 'mandatory', '["app","email"]', '{"grace_days": 0}') ->> 'saved', 'true', 'the role becomes Mandatory now');
select is(pg_temp.status(:a_cashier, 'till2'), 'live', 'their session with a second step works on');
select is(pg_temp.status(:a_cashier, 'till3'), 'live', 'the one from their remembered computer too');
select is(pg_temp.status(:a_cashier, 'till'), 'needs_code', 'the old one without it is asked at once');
select is((select count(*)::int from public.notifications where recipient_staff_id = :a_cashier and event_key = 'access.two_factor_required'), 0,
  'and a person who used it already is not told that it starts');

-- ---------------------------------------------------------------- 6. nobody is locked out
-- The role leaves Mandatory while sessions wait.
select is(public.auth_two_factor_owe(pg_temp.s('till'), true) ->> 'outcome', 'waiting', 'a session waits');
select is(pg_temp.role(:cash_role, 'off', '["app","email"]') ->> 'saved', 'true', 'the role is switched off again');
select is(pg_temp.status(:a_cashier, 'till'), 'live', 'the waiting session goes on');
select is((select mandatory_from from app_auth.role_two_factor where role_id = :cash_role), null, 'the date is gone');
-- From Mandatory to Optional: a person who has it switched on goes on owing it.
select pg_temp.start('till7', :a_cashier, false, true, null);
update app_auth.sessions set needs_code = false, second_step = null where session_id = pg_temp.s('till7');
select pg_temp.role(:cash_role, 'mandatory', '["app","email"]', '{"grace_days": 0}');
select is(pg_temp.status(:a_cashier, 'till7'), 'needs_code', 'a session owes it');
select is(pg_temp.role(:cash_role, 'optional', '["app","email"]') ->> 'saved', 'true', 'the role becomes Optional');
select is(pg_temp.status(:a_cashier, 'till7'), 'needs_code', 'and still does while the person''s own switch is on');
select is(pg_temp.role(:cash_role, 'off', '["app","email"]') ->> 'saved', 'true', 'and Off');
select is(pg_temp.status(:a_cashier, 'till7'), 'live', 'which releases it');
-- A role with email codes only, and a person who has no email.
delete from app_auth.totp where user_id = :a_cashier;
delete from app_auth.staff_two_factor where staff_id = :a_cashier;
select is(pg_temp.role(:cash_role, 'mandatory', '["email"]', '{"grace_days": 0}') ->> 'saved', 'true', 'Mandatory by email code only');
select is(pg_temp.status(:a_cashier, 'till'), 'live', 'a person without an email could not finish it, so their session goes on (DL-3125)');
-- The email goes away after the session began to owe it.
select pg_temp.role(:cash_role, 'off', '["email"]');
update public.staff_profiles set email = 'till83@test.invalid' where id = :a_cashier;
select is(pg_temp.role(:cash_role, 'mandatory', '["email"]', '{"grace_days": 0}') ->> 'refused', 'password_missing',
  'Mandatory by email code only: not while a person of the role has no password, because two email codes are never enough');
select is(pg_temp.role(:cash_role, 'mandatory', '["app","email"]', '{"grace_days": 0}') ->> 'saved', 'true', 'with the app beside it it goes');
select is(pg_temp.role(:cash_role, 'mandatory', '["email"]') ->> 'refused', 'password_missing', 'and the app is not taken away later either');
select pg_temp.role(:cash_role, 'off', '["app","email"]');
select public.auth_provision_password(:a_cashier, 'Old-pass-85');
select pg_temp.start('till4', :a_cashier);
select pg_temp.start('till5', :a_cashier, true);
select pg_temp.role(:cash_role, 'mandatory', '["email"]', '{"grace_days": 0}');
select is(public.auth_two_factor_owe(pg_temp.s('till5'), true) ->> 'outcome', 'use_password',
  'email code only, and they came in by an email code: they sign in with the password, never two email codes');
select is(public.auth_two_factor_owe(pg_temp.s('till4'), true) ->> 'outcome', 'waiting', 'after a password');
select is(public.auth_two_factor_step(pg_temp.s('till4'), true) ->> 'step', 'email', 'the email code is asked');
select is(public.auth_two_factor_step(pg_temp.s('till4'), true) ->> 'code_sent', 'false', 'none is sent by opening the page');
insert into hold select 'mail', public.auth_resend_session_code(pg_temp.s('till4'), '10.83.0.5');
select is(public.auth_two_factor_step(pg_temp.s('till4'), true) ->> 'code_sent', 'true', 'they ask for it');
select is(public.auth_verify_session_code(pg_temp.s('till4'), (select v ->> 'code' from hold where k = 'mail'), '10.83.0.5'), 'ok', 'and enter it');
select is(pg_temp.status(:a_cashier, 'till4'), 'live', 'and go on');
select is(public.auth_two_factor_owe(pg_temp.s('till5'), false) ->> 'outcome', 'released', 'when email cannot be sent at all, nobody is kept out');
select is(pg_temp.status(:a_cashier, 'till5'), 'live', 'the session goes on');
-- Moved to a role that does not ask for it.
select pg_temp.role(:cash_role, 'off', '["app"]');
select pg_temp.start('till6', :a_cashier);
select pg_temp.role(:cash_role, 'mandatory', '["app"]', '{"grace_days": 0}');
select is(pg_temp.status(:a_cashier, 'till6'), 'needs_code', 'a session owes it');
update public.staff_profiles set role_id = (select id from public.roles where tenant_id = :tenant_a and base_key = 'verifier') where id = :a_cashier;
select is(pg_temp.status(:a_cashier, 'till6'), 'live', 'the person moves to a role without it and works on');

-- A role that was Mandatory before this rule, and a Super Admin role that is not covered yet.
select pg_temp.role(:cash_role, 'off', '["app"]');
delete from app_auth.role_two_factor where tenant_id = :tenant_a;
insert into app_auth.role_two_factor (role_id, tenant_id, mode, methods) values (:rec_role, :tenant_a, 'mandatory', '{app}');
select is(pg_temp.role(:rec_role, 'mandatory', '["app"]', '{"remember_days": 3}') ->> 'saved', 'true', 'the old role is saved again');
select is((select mandatory_from from app_auth.role_two_factor where role_id = :rec_role), null, 'it stays in force');
select is((select mandatory_from from app_auth.role_two_factor where role_id = :owner_role), now() + interval '7 days',
  'and the Super Admins get a week, not a stop at once');
-- A Super Admin role with email codes only: the way out is the app, so they may always set it up.
delete from app_auth.role_two_factor where tenant_id = :tenant_a;
delete from app_auth.totp where user_id = :a_owner;
insert into app_auth.role_two_factor (role_id, tenant_id, mode, methods, mandatory_from) values (:owner_role, :tenant_a, 'mandatory', '{email}', now() + interval '1 day');
select is(pg_temp.role(:owner_role, 'mandatory', '["email"]', '{"remember_days": 3}') ->> 'refused', 'two_factor_first',
  'a Super Admin already covered, but with nothing set up, saves nothing that leaves them so');
select pg_temp.start('way', :a_owner);
select is(pg_temp.act_in(:a_owner, pg_temp.s('way'), 'my_authenticator', jsonb_build_object('secret_enc', :secret, 'step', 900)) ->> 'saved', 'true',
  'they set up the app, although their role does not name it');
select is(pg_temp.role(:owner_role, 'mandatory', '["app","email"]') ->> 'saved', 'true', 'and allow it for the role');

-- ---------------------------------------------------------------- 7. separation, and doors that are the server's own
select ok(not exists (select 1 from app_auth.sessions where tenant_id = :tenant_b and second_step_due_at is not null)
          and not exists (select 1 from app_auth.role_two_factor where tenant_id = :tenant_b), 'the other company is not touched');
select pg_temp.login_as(:a_reception);
set local role authenticated;
select throws_ok(format($$select public.auth_two_factor_owe(%L::uuid, true)$$, gen_random_uuid()), '42501', null, 'a browser cannot call the new door');
reset role;

select * from finish();
rollback;
