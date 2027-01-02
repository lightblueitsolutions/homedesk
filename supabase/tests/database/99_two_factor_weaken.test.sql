-- Standard 8.1 §5.7 "Weakening two-factor" (DL-5872, card TC-P22M13-30): whoever makes the two-step sign-in of a
-- role weaker gives a fresh second step first, of the last 5 minutes. An open screen alone cannot do it.
begin;
\ir _fixtures.psql

select plan(89);

create temp table s (k text primary key, id uuid);
create function pg_temp.sid(p_k text) returns uuid language sql as $$ select id from s where k = p_k $$;
create function pg_temp.act(p_k text, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', (select user_id from app_auth.sessions where session_id = pg_temp.sid(p_k)),
    'role', 'authenticated', 'session_id', pg_temp.sid(p_k))::text, true);
  return public.sign_in_action(pg_temp.sid(p_k), '198.51.100.81'::inet, p_action, p_args);
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return jsonb_build_object('refused', case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end);
end;
$$;
-- A new session of this person, signed in some time ago with a password.
create function pg_temp.open(p_k text, p_user uuid, p_by text default 'password') returns void language plpgsql as $$
declare v uuid := gen_random_uuid();
begin
  insert into app_auth.sessions (session_id, user_id, kind, tenant_id, staff_id, needs_code, signed_in_by, created_at)
  select v, p_user, 'staff', sp.tenant_id, sp.id, false, p_by, now() - interval '3 hours' from public.staff_profiles sp where sp.user_id = p_user;
  insert into s values (p_k, v) on conflict (k) do update set id = excluded.id;
end;
$$;
\set rec_role '(select role_id from public.staff_profiles where id = ''d1c00000-0000-4000-8000-000000000003'')'
-- Saves the role with these changes on top of what stands.
create function pg_temp.save(p_k text, p_change jsonb) returns text language sql as $$
  select coalesce(r ->> 'refused', r ->> 'saved') from pg_temp.act(p_k, 'role_two_factor', (
    select jsonb_build_object('role_id', t.role_id, 'mode', t.mode, 'methods', to_jsonb(t.methods), 'remember_days', t.remember_days,
                              'self_off', t.self_off, 'email_ready', true, 'grace_days', 0) || p_change
    from app.two_factor_role((select role_id from public.staff_profiles where id = 'd1c00000-0000-4000-8000-000000000003')) t)) r
$$;
create function pg_temp.set_role(p_mode text, p_methods text[], p_days integer, p_self_off boolean) returns void language sql as $$
  update app_auth.role_two_factor set mode = p_mode, methods = p_methods, remember_days = p_days, self_off = p_self_off, mandatory_from = null
  where role_id = (select role_id from public.staff_profiles where id = 'd1c00000-0000-4000-8000-000000000003') $$;
create function pg_temp.forget(p_k text) returns void language sql as $$
  update app_auth.sessions set fresh_step_at = null where session_id = pg_temp.sid(p_k) $$;

update public.staff_profiles set email = 'owner@test.invalid' where id = :a_owner;
insert into app_auth.totp (user_id, secret_enc, last_step) values (:a_owner, 'v1.aaaaaaaaaaaaaaaa.bbbbbbbbbbbbbbbbbbbbbbbb', 100);
select pg_temp.open('o', :a_owner);

-- ---------------------------------------------------------------- 1. making it stronger asks nothing
select is(pg_temp.save('o', '{"mode":"optional","methods":["app","email"],"remember_days":7,"self_off":true}'), 'true', 'Off to Optional is no weakening');
select is(pg_temp.save('o', '{"self_off":false}'), 'true', 'nor is taking away that people may turn it off');
select is(pg_temp.save('o', '{"methods":["app"]}'), 'true', 'nor taking away the email code');
select is(pg_temp.save('o', '{"remember_days":3}'), 'true', 'nor fewer days to remember a computer');
select is(pg_temp.save('o', '{"mode":"mandatory"}'), 'true', 'nor Mandatory');
-- (The Super Admin role became Mandatory with it, so this open screen owes a step now. That has its own test,
-- 99_m13_two_factor_grace; here it goes on.)
delete from app_auth.role_two_factor where role_id <> :rec_role;
update app_auth.sessions set second_step_due_at = null where user_id = :a_owner;
select is(pg_temp.save('o', '{}'), 'true', 'nor saving the same again');
delete from app_auth.role_two_factor where role_id <> :rec_role;
update app_auth.sessions set second_step_due_at = null where user_id = :a_owner;

-- ---------------------------------------------------------------- 2. each kind of weakening asks
select pg_temp.set_role('mandatory', array['app', 'email'], 7, false);
select is(pg_temp.save('o', '{"mode":"optional"}'), 'fresh_step_needed', 'Mandatory to Optional');
select is(pg_temp.save('o', '{"mode":"off"}'), 'fresh_step_needed', 'Mandatory to Off');
select is(pg_temp.save('o', '{"methods":["email"]}'), 'fresh_step_needed', 'taking away the authenticator app');
select is(pg_temp.save('o', '{"remember_days":8}'), 'fresh_step_needed', 'more days to remember a computer');
select pg_temp.set_role('optional', array['app', 'email'], 7, false);
select is(pg_temp.save('o', '{"self_off":true}'), 'fresh_step_needed', 'letting people turn it off');
select is((select mode || self_off || remember_days from app_auth.role_two_factor where role_id = :rec_role), 'optionalfalse7', 'and nothing was saved');

-- ---------------------------------------------------------------- 3. the fresh step with the app
select is(pg_temp.act('o', 'fresh_step', '{"email_ready":true}') - 'last_step', '{"how":"app","or_email":false,"secret_enc":"v1.aaaaaaaaaaaaaaaa.bbbbbbbbbbbbbbbbbbbbbbbb"}'::jsonb,
  'the server gets the encrypted secret to check the code of the app');
select is(pg_temp.act('o', 'fresh_step_give', '{"step":null}') ->> 'outcome', 'wrong', 'a wrong code');
select is(pg_temp.save('o', '{"self_off":true}'), 'fresh_step_needed', 'opens nothing');
select is((select failed_password_count from app_auth.sign_in_state where user_id = :a_owner), 1, 'and counts as a wrong try');
select is((select count(*)::int from public.activity_log where action = 'access.two_factor.failed' and record_id = :a_owner), 1, 'which the Audit Trail has');
select is(pg_temp.act('o', 'fresh_step_give', '{"step":100}') ->> 'outcome', 'wrong', 'a code that was used already is wrong');
select is(pg_temp.act('o', 'fresh_step_give', '{"step":101}') ->> 'outcome', 'ok', 'a right code');
select is((select failed_password_count from app_auth.sign_in_state where user_id = :a_owner), 0, 'clears the wrong tries');
select ok(exists (select 1 from public.activity_log where action = 'access.two_factor.confirmed' and record_id = :a_owner and new_values ->> 'method' = 'app'),
  'and is in the Audit Trail');
select is(pg_temp.save('o', '{"self_off":true}'), 'true', 'then the weaker setting is saved');
select is(pg_temp.act('o', 'fresh_step_give', '{"step":101}') ->> 'outcome', 'wrong', 'the code works once');
select pg_temp.set_role('optional', array['app', 'email'], 7, false);
update app_auth.sessions set fresh_step_at = now() - interval '5 minutes 1 second' where session_id = pg_temp.sid('o');
select is(pg_temp.save('o', '{"self_off":true}'), 'fresh_step_needed', 'after five minutes it asks again');
-- another device of the same person has not given it
select pg_temp.act('o', 'fresh_step_give', '{"step":103}');
select pg_temp.open('o2', :a_owner);
select is(pg_temp.save('o2', '{"self_off":true}'), 'fresh_step_needed', 'the fresh step counts on the device where it was given only');
-- a second step at sign-in counts for its five minutes
update app_auth.sessions set needs_code = true, second_step = 'app', code_verified_at = now() - interval '4 minutes' where session_id = pg_temp.sid('o2');
select is(pg_temp.save('o2', '{"self_off":true}'), 'true', 'who signed in with a second step just now is not asked twice');
select pg_temp.set_role('optional', array['app', 'email'], 7, false);
update app_auth.sessions set code_verified_at = now() - interval '6 minutes' where session_id = pg_temp.sid('o2');
select is(pg_temp.save('o2', '{"self_off":true}'), 'fresh_step_needed', 'later, they are');

-- ---------------------------------------------------------------- 4. too many wrong codes
select pg_temp.open('o3', :a_owner);
create temp table tries as select n, pg_temp.act('o3', 'fresh_step_give', '{"step":null}') ->> 'outcome' as r from generate_series(1, 5) n;
select is((select r from tries where n = 5), 'too_many', 'the 5th wrong code ends it');
select is((select count(*)::int from app_auth.sessions where session_id = pg_temp.sid('o3') and revoked_at is null), 0, 'and the session');
update public.staff_profiles set status = 'active' where id = :a_owner;
update app_auth.sign_in_state set failed_password_count = 0, locked_until = null where user_id = :a_owner;

-- ---------------------------------------------------------------- 5. the fresh step with an email code
delete from app_auth.totp where user_id = :a_owner;
select pg_temp.open('e', :a_owner);
select is(pg_temp.act('e', 'fresh_step', '{"email_ready":true}') ->> 'how', 'none', 'who has nothing set up cannot give one');
select is(pg_temp.save('e', '{"self_off":true}'), 'two_factor_first', 'and is told to set it up first');
select public.auth_provision_password(:a_owner, 'Some-pass-61');
insert into app_auth.sign_in_codes (user_id, code_hash, expires_at, used_at, created_at) values (:a_owner, 'x', now(), now() - interval '1 day', now() - interval '1 day');
update app_auth.sign_in_state set email_changed_at = now() - interval '2 days' where user_id = :a_owner;
select is(pg_temp.act('e', 'fresh_step', '{"email_ready":false}') ->> 'how', 'none', 'no email code while email cannot be sent');
create temp table c as select pg_temp.act('e', 'fresh_step', '{"email_ready":true}') as v;
select is((select v ->> 'how' from c), 'email', 'who uses email codes gets one');
select is((select v ->> 'email' from c), 'owner@test.invalid', 'at their own address');
select is(pg_temp.act('e', 'fresh_step_give', '{"code":"12"}') ->> 'outcome', 'wrong', 'a wrong email code');
select is(pg_temp.save('e', '{"self_off":true}'), 'fresh_step_needed', 'opens nothing');
select is(pg_temp.act('e', 'fresh_step_give', jsonb_build_object('code', (select v ->> 'code' from c))) ->> 'outcome', 'ok', 'the right one');
select is(pg_temp.save('e', '{"self_off":true}'), 'true', 'does');
select is(pg_temp.act('e', 'fresh_step_give', jsonb_build_object('code', (select v ->> 'code' from c))) ->> 'outcome', 'expired', 'and works once');
-- the code of another session is no answer here
select pg_temp.set_role('optional', array['app', 'email'], 7, false);
select pg_temp.forget('e');
truncate c;
insert into c select pg_temp.act('e', 'fresh_step', '{"email_ready":true}');
select pg_temp.open('e2', :a_owner);
select is(pg_temp.act('e2', 'fresh_step_give', jsonb_build_object('code', (select v ->> 'code' from c))) ->> 'outcome', 'expired', 'a code belongs to the device that asked for it');
-- never an email code after an email code
select pg_temp.open('m', :a_owner, 'code');
select is(pg_temp.act('m', 'fresh_step', '{"email_ready":true}') ->> 'how', 'none', 'who came in with an email code cannot give another one');
-- an authenticator app comes before the email code, and the person may ask for the email instead
insert into app_auth.totp (user_id, secret_enc, last_step) values (:a_owner, 'v1.aaaaaaaaaaaaaaaa.bbbbbbbbbbbbbbbbbbbbbbbb', 100);
select is(pg_temp.act('e', 'fresh_step', '{"email_ready":true}') ->> 'how', 'app', 'the app comes first');

-- ---------------------------------------------------------------- 6. who, and what the browser can reach
select pg_temp.open('r', :a_reception);
select is(pg_temp.save('r', '{"self_off":true}'), 'not_allowed', 'nobody but the Super Admin');
select pg_temp.open('b', :b_owner);
select is(pg_temp.save('b', '{"self_off":true}'), 'role_invalid', 'of this company');
select ok(not has_function_privilege('authenticated', 'public.sign_in_action(uuid, inet, text, jsonb)', 'execute'), 'the door is the server''s alone');
update app_auth.sessions set is_ai_connector = true where session_id = pg_temp.sid('e2');
select isnt(pg_temp.act('e2', 'fresh_step', '{"email_ready":true}') ->> 'how', 'app', 'an AI app gets no secret');
select isnt(pg_temp.act('e2', 'fresh_step_give', '{"step":200}') ->> 'outcome', 'ok', 'and gives no step');

-- ---------------------------------------------------------------- 7. no way round it: a new app or new backup codes
-- An open session that gave no second step just now does not put another app in the place of what the Super Admin
-- has, because the new app would then give the "fresh" step.
create function pg_temp.app(p_k text, p_step bigint) returns text language sql as $$
  select coalesce(r ->> 'refused', r ->> 'saved') from pg_temp.act(p_k, 'my_authenticator',
    jsonb_build_object('email_ready', true, 'secret_enc', 'v1.cccccccccccccccc.dddddddddddddddddddddddd', 'step', p_step)) r $$;
create function pg_temp.codes(p_k text) returns text language sql as $$
  select coalesce(r ->> 'refused', r ->> 'saved') from pg_temp.act(p_k, 'my_backup_codes',
    jsonb_build_object('email_ready', true, 'hashes', (select jsonb_agg(lpad(to_hex(n), 64, '0')) from generate_series(1, 10) n))) r $$;
delete from app_auth.role_two_factor where tenant_id = :tenant_a;
insert into app_auth.role_two_factor (role_id, tenant_id, mode, methods, remember_days, self_off, backup_codes)
values (:rec_role, :tenant_a, 'mandatory', array['app', 'email'], 7, false, false),
       ((select role_id from public.staff_profiles where id = :a_owner), :tenant_a, 'mandatory', array['app', 'email'], 7, false, true);
-- with email codes only, the second step three hours ago
delete from app_auth.totp where user_id = :a_owner;
select pg_temp.open('w1', :a_owner);
update app_auth.sessions set needs_code = true, second_step = 'email', code_verified_at = now() - interval '3 hours' where session_id = pg_temp.sid('w1');
select is(pg_temp.app('w1', 300), 'fresh_step_needed', 'who uses email codes gives one before a first app');
select is(pg_temp.codes('w1'), 'fresh_step_needed', 'and before new backup codes');
select is((select count(*)::int from app_auth.totp where user_id = :a_owner), 0, 'nothing was stored');
update app_auth.sessions set fresh_step_at = now() where session_id = pg_temp.sid('w1');
select is(pg_temp.act('w1', 'my_authenticator', '{"email_ready":true,"check":true}') ->> 'saved', 'false', 'the page can ask first whether it may');
select is(pg_temp.app('w1', 300), 'true', 'after it the app is set up');
select is(pg_temp.codes('w1'), 'true', 'and the codes are made');
-- with an app, the second step three hours ago
select pg_temp.open('w2', :a_owner);
update app_auth.sessions set needs_code = true, second_step = 'app', code_verified_at = now() - interval '3 hours' where session_id = pg_temp.sid('w2');
select is(pg_temp.app('w2', 301), 'fresh_step_needed', 'who has an app gives its code before another one');
select is(pg_temp.act('w2', 'my_authenticator', '{"email_ready":true,"check":true}') ->> 'refused', 'fresh_step_needed', 'which the page learns before it shows a new key');
select is(pg_temp.save('w2', '{"mode":"off"}'), 'fresh_step_needed', 'so the role stays as it is');
-- on a remembered computer
select pg_temp.open('w3', :a_owner);
insert into app_auth.trusted_devices (user_id, token_hash, expires_at, session_id) values (:a_owner, repeat('e', 64), now() + interval '7 days', pg_temp.sid('w3'));
select is(pg_temp.app('w3', 302), 'fresh_step_needed', 'a remembered computer is no fresh step either');
select is(pg_temp.save('w3', '{"mode":"off"}'), 'fresh_step_needed', 'nor for the role');
-- just signed in, while no two-step sign-in applies to the Super Admin
update app_auth.role_two_factor set mode = 'off' where role_id <> :rec_role;
update app_auth.role_two_factor set mode = 'optional' where role_id = :rec_role;
select pg_temp.open('w4', :a_owner);
update app_auth.sessions set created_at = now() - interval '5 minutes' where session_id = pg_temp.sid('w4');
select is(pg_temp.app('w4', 303), 'fresh_step_needed', 'nor is a password of five minutes ago');
-- the first way of somebody who has none stays free
delete from app_auth.totp where user_id = :a_owner;
delete from app_auth.sign_in_codes where user_id = :a_owner;
select is(pg_temp.app('w4', 304), 'true', 'who has nothing yet sets up the first app at once');

-- ---------------------------------------------------------------- 8. nor in two saves
select pg_temp.set_role('optional', array['app'], 0, false);
select pg_temp.open('w5', :a_owner);
select is(pg_temp.save('w5', '{"mode":"off"}'), 'fresh_step_needed', 'Optional to Off asks too, or the others could be saved from there');
select is((select mode from app_auth.role_two_factor where role_id = :rec_role), 'optional', 'and it stays Optional');
select pg_temp.set_role('off', array['app'], 0, false);
select is(pg_temp.save('w5', '{"mode":"optional","methods":["email"],"remember_days":30,"self_off":true}'), 'true', 'a role that is Off has nothing to lower');

-- ---------------------------------------------------------------- 9. nor by making it stronger first (email codes only)
-- Mandatory from today sends an open screen of the Super Admin to the second step. Setting up an app there would be the
-- holder's own app, so who uses email codes gives the email code first.
delete from app_auth.role_two_factor where tenant_id = :tenant_a;
delete from app_auth.totp where user_id = :a_owner;
insert into app_auth.sign_in_codes (user_id, code_hash, expires_at, used_at, created_at) values (:a_owner, 'x', now(), now() - interval '1 day', now() - interval '1 day');
select pg_temp.open('g1', :a_owner);
select is(pg_temp.save('g1', '{"mode":"mandatory","methods":["app","email"],"grace_days":0}'), 'true', 'Mandatory asks nothing');
select is(public.auth_two_factor_owe(pg_temp.sid('g1'), true) ->> 'outcome', 'waiting', 'and the open screen owes a second step');
select is((select second_step from app_auth.sessions where session_id = pg_temp.sid('g1')), 'email', 'the email code, not a new app');
select is(public.auth_two_factor_step(pg_temp.sid('g1'), true) ->> 'can_use_app', 'false', 'the page offers no app');
select is(public.auth_two_factor_use_app(pg_temp.sid('g1')) ->> 'outcome', 'not_waiting', 'and asking for it does not help');
select pg_temp.open('g2', :a_owner, 'code');
update app_auth.sessions set second_step_due_at = now() where session_id = pg_temp.sid('g2');
select is(public.auth_two_factor_owe(pg_temp.sid('g2'), true) ->> 'outcome', 'use_password', 'who came in with an email code signs in with the password');
-- who never used an email code still sets up the app there
delete from app_auth.sign_in_codes where user_id = :a_owner;
select pg_temp.open('g3', :a_owner);
update app_auth.sessions set second_step_due_at = now() where session_id = pg_temp.sid('g3');
select public.auth_two_factor_owe(pg_temp.sid('g3'), true);
select is((select second_step from app_auth.sessions where session_id = pg_temp.sid('g3')), 'app_setup', 'who has nothing yet sets up the app');
-- taking the email code away from the own role does not make the first app free
insert into app_auth.sign_in_codes (user_id, code_hash, expires_at, used_at, created_at) values (:a_owner, 'x', now(), now() - interval '1 day', now() - interval '1 day');
update app_auth.role_two_factor set mode = 'off', methods = array['app'], mandatory_from = null where role_id <> :rec_role;
select pg_temp.open('g4', :a_owner);
select is(pg_temp.app('g4', 400), 'fresh_step_needed', 'with only the app allowed, the email code still comes before a first app');
select is(pg_temp.act('g4', 'fresh_step', '{"email_ready":true}') ->> 'how', 'email', 'and is how it is given');

-- ---------------------------------------------------------------- 10. the phone is lost while no two-step sign-in applies
insert into app_auth.totp (user_id, secret_enc, last_step) values (:a_owner, 'v1.aaaaaaaaaaaaaaaa.bbbbbbbbbbbbbbbbbbbbbbbb', 100);
select is(pg_temp.act('g4', 'fresh_step', '{"email_ready":true}') ->> 'or_email', 'true', 'the email code can be asked for instead of the app');
truncate c;
insert into c select pg_temp.act('g4', 'fresh_step', '{"email_ready":true,"by":"email"}');
select is(pg_temp.act('g4', 'fresh_step_give', jsonb_build_object('code', (select v ->> 'code' from c))) ->> 'outcome', 'ok', 'and counts');
-- not where the role allows the app alone
update app_auth.role_two_factor set mode = 'mandatory' where role_id <> :rec_role;
select is(pg_temp.act('g4', 'fresh_step', '{"email_ready":true,"by":"email"}') ->> 'how', 'app', 'not where sign-in itself takes the app alone');
-- nor to an address that this same session put there
update app_auth.role_two_factor set mode = 'off' where role_id <> :rec_role;
update app_auth.sign_in_state set email_changed_at = now() - interval '1 hour' where user_id = :a_owner;
insert into app_auth.sign_in_codes (user_id, code_hash, expires_at, used_at, created_at) values (:a_owner, 'x', now(), now(), now());
select is(pg_temp.act('g4', 'fresh_step', '{"email_ready":true,"by":"email"}') ->> 'how', 'app', 'nor to an address that changed after this sign-in');

-- ---------------------------------------------------------------- 11. nor by letting the email code in first
-- With the app alone an email code is no way. Whoever holds the screen and the mailbox does not make it one.
delete from app_auth.role_two_factor where tenant_id = :tenant_a;
insert into app_auth.role_two_factor (role_id, tenant_id, mode, methods, remember_days, self_off, backup_codes)
values (:rec_role, :tenant_a, 'mandatory', array['app'], 7, false, false),
       ((select role_id from public.staff_profiles where id = :a_owner), :tenant_a, 'mandatory', array['app'], 7, false, true);
update app_auth.sign_in_state set email_changed_at = now() - interval '9 days' where user_id = :a_owner;
update app_auth.totp set confirmed_at = now() - interval '2 days' where user_id = :a_owner;
create function pg_temp.own(p_k text, p_change jsonb) returns text language sql as $$
  select pg_temp.save(p_k, p_change || jsonb_build_object('role_id', (select sp.role_id from public.staff_profiles sp
    join app_auth.sessions x on x.staff_id = sp.id where x.session_id = pg_temp.sid(p_k)))) $$;
select pg_temp.open('k1', :a_owner);
select is(pg_temp.act('k1', 'fresh_step', '{"email_ready":true,"by":"email"}') ->> 'how', 'app', 'with the app alone there is no email code');
select is(pg_temp.own('k1', '{"methods":["app","email"]}'), 'fresh_step_needed', 'and to allow it for the Super Admin asks for the app first');
select is(pg_temp.save('k1', '{"methods":["app","email"]}'), 'true', 'for another role it asks nothing');
update app_auth.role_two_factor set mode = 'optional', self_off = true where role_id <> :rec_role;
insert into app_auth.staff_two_factor (staff_id, tenant_id, is_on, is_locked) values (:a_owner, :tenant_a, true, false)
on conflict (staff_id) do update set is_on = true, is_locked = false;
select is(pg_temp.act('k1', 'my_two_factor', '{"on":false,"email_ready":true}') ->> 'refused', 'fresh_step_needed', 'nor does a Super Admin turn their own off without it');
select ok((select is_on from app_auth.staff_two_factor where staff_id = :a_owner), 'it stays on');
update app_auth.sessions set fresh_step_at = now() where session_id = pg_temp.sid('k1');
select is(pg_temp.act('k1', 'my_two_factor', '{"on":false,"email_ready":true}') ->> 'saved', 'true', 'after a fresh step they do');
select is(pg_temp.act('k1', 'my_two_factor', '{"on":true,"email_ready":true}') ->> 'saved', 'true', 'and on again');
select pg_temp.forget('k1');
select is(pg_temp.act('k1', 'my_two_factor', '{"on":true,"email_ready":true}') ->> 'saved', 'true', 'which asks nothing');

-- An address given after the app was set up does not stand in for it, whichever session gave it.
update app_auth.role_two_factor set mode = 'off' where role_id <> :rec_role;
update app_auth.role_two_factor set mode = 'optional' where role_id = :rec_role;
select pg_temp.open('k2', :a_owner);
select is(pg_temp.act('k2', 'fresh_step', '{"email_ready":true}') ->> 'or_email', 'true', 'an address from before the app stands in');
update app_auth.sign_in_state set email_changed_at = now() - interval '1 day' where user_id = :a_owner;
insert into app_auth.sign_in_codes (user_id, code_hash, expires_at, used_at, created_at) values (:a_owner, 'x', now(), now() - interval '20 hours', now() - interval '20 hours');
select is(pg_temp.act('k2', 'fresh_step', '{"email_ready":true}') ->> 'or_email', 'false', 'a later one does not');
select is(pg_temp.act('k2', 'fresh_step', '{"email_ready":true,"by":"email"}') ->> 'how', 'app', 'also when asked for');

-- A code that was emailed for something else is not this one, and does not stand in its way.
update app_auth.sign_in_state set email_changed_at = now() - interval '9 days' where user_id = :a_owner;
truncate c;
insert into c select pg_temp.act('k2', 'fresh_step', '{"email_ready":true,"by":"email"}');
insert into app_auth.sign_in_codes (user_id, session_id, code_hash, expires_at, purpose, created_at)
values (:a_owner, pg_temp.sid('k2'), extensions.crypt('246802', extensions.gen_salt('bf', 4)), now() + interval '10 minutes', 'company_download', now() + interval '1 second');
select isnt(pg_temp.act('k2', 'fresh_step_give', '{"code":"246802"}') ->> 'outcome', 'ok', 'the code of a download is no fresh step');
select is(pg_temp.act('k2', 'fresh_step_give', jsonb_build_object('code', (select v ->> 'code' from c))) ->> 'outcome', 'ok', 'and the right code still counts');

select * from finish();
rollback;
