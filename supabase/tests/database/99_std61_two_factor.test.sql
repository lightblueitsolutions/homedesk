-- Standard 6.1 §5.7 two-factor sign-in (DL-3120 to DL-3149, cards TC-P61M13-01..08): per role
-- Off/Optional/Mandatory with methods and remember days; per person on and locked; the
-- authenticator app (secret kept encrypted, a code works once); the three paths, never email then
-- email; remember this computer; backup codes for Super Admins; resets; nobody locked out while
-- email sending is not set up; separation between companies.
begin;
\ir _fixtures.psql

select plan(70);

create function pg_temp.sid() returns uuid language sql as $$
  select (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid $$;
-- The sign-in door as the server runs it: the answer, or {"refused": key}.
create function pg_temp.act(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  -- Making a role weaker asks for a fresh second step (DL-5872); 99_two_factor_weaken tests that rule. Here it was given.
  if p_action = 'role_two_factor' then
    update app_auth.sessions set fresh_step_at = now() where session_id = pg_temp.sid();
  end if;
  return public.sign_in_action(pg_temp.sid(), '198.51.100.81'::inet, p_action, p_args);
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return jsonb_build_object('refused', case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end);
end;
$$;
-- A password sign-in as the server finishes it: the answer plus the new session id.
create function pg_temp.start(p_user uuid, p_trust text default null, p_ready boolean default true,
                              p_code boolean default false) returns jsonb
language plpgsql as $$
declare v_s uuid := gen_random_uuid();
begin
  return public.auth_start_session('staff', p_user, v_s, '10.61.0.1', 'Test', p_code, null, p_trust, p_ready)
         || jsonb_build_object('session_id', v_s);
end;
$$;
-- A read as a signed-in person, in the given session.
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
create temp table hold (k text primary key, v jsonb);
create function pg_temp.s(p_k text) returns uuid language sql as $$ select (v ->> 'session_id')::uuid from hold where k = p_k $$;

\set rec_role '(select role_id from public.staff_profiles where id = ''d1c00000-0000-4000-8000-000000000003'')'
\set owner_role '(select role_id from public.staff_profiles where id = ''d1c00000-0000-4000-8000-000000000001'')'
\set secret '''v1.aaaaaaaaaaaaaaaa.bbbbbbbbbbbbbbbbbbbbbbbb'''
\set trust1 '''1111111111111111111111111111111111111111111111111111111111111111'''
update public.staff_profiles set email = 'reception@test.invalid' where id = :a_reception;
update public.staff_profiles set email = 'owner@test.invalid' where id = :a_owner;
select public.auth_provision_password(:a_reception, 'Old-pass-61');
-- Whoever makes two-factor Mandatory has it set up first, and "grace_days": 0 means from now on
-- (standard 8.1 §5.7, DL-5943; the grace period has its own test, 99_m13_two_factor_grace).
insert into app_auth.totp (user_id, secret_enc, last_step) values (:a_owner, :secret, 1);

-- ---------------------------------------------------------------- 1. role settings
select is(app.two_factor_state(:a_reception, true) ->> 'mode', 'off', 'a role without settings has two-factor off');
select is(pg_temp.start(:a_reception) ->> 'needs_code', 'false', 'and its people sign in with the password alone');
select is(pg_temp.act(:a_manager, 'role_two_factor',
  jsonb_build_object('role_id', :rec_role, 'grace_days', 0, 'mode', 'mandatory', 'methods', '["app"]'::jsonb, 'remember_days', 7)) ->> 'refused',
  'not_allowed', 'only the Super Admin sets two-factor for a role');
select is(pg_temp.act(:a_owner, 'role_two_factor',
  jsonb_build_object('role_id', :rec_role, 'grace_days', 0, 'mode', 'mandatory', 'methods', '["email"]'::jsonb, 'remember_days', 7)) ->> 'refused',
  'email_not_ready', 'email-code-only two-factor is refused while email sending is not set up');
select is(pg_temp.act(:a_owner, 'role_two_factor',
  jsonb_build_object('role_id', :rec_role, 'grace_days', 0, 'mode', 'mandatory', 'methods', '["email"]'::jsonb, 'remember_days', 7, 'email_ready', true)) ->> 'saved',
  'true', 'and allowed once it is');
select is(pg_temp.act(:a_owner, 'role_two_factor',
  jsonb_build_object('role_id', :rec_role, 'grace_days', 0, 'mode', 'mandatory', 'methods', '["app"]'::jsonb, 'remember_days', 31)) ->> 'refused',
  'value_invalid', 'remember for more than 30 days is refused');
select is(pg_temp.act(:a_owner, 'role_two_factor',
  jsonb_build_object('role_id', :rec_role, 'mode', 'sometimes', 'methods', '["app"]'::jsonb, 'remember_days', 7)) ->> 'refused',
  'value_invalid', 'an unknown mode is refused');
select is(pg_temp.act(:a_owner, 'role_two_factor',
  jsonb_build_object('role_id', :rec_role, 'grace_days', 0, 'mode', 'mandatory', 'methods', '["app"]'::jsonb, 'remember_days', 7, 'self_off', true)) ->> 'saved',
  'true', 'the Super Admin makes the authenticator app mandatory for a role');
select is((select self_off from app_auth.role_two_factor where role_id = :rec_role), false,
  'people can never turn off Mandatory two-factor themselves');
select is(pg_temp.act(:b_owner, 'role_two_factor',
  jsonb_build_object('role_id', :rec_role, 'mode', 'off', 'methods', '["app"]'::jsonb, 'remember_days', 7)) ->> 'refused',
  'role_invalid', 'another company''s Super Admin cannot change it');
select ok(exists (select 1 from public.activity_log where tenant_id = :tenant_a and action = 'access.role.two_factor_changed'
                  and new_values ->> 'mode' = 'mandatory'), 'every role change is in the activity log');
select is((app.two_factor_role(:owner_role)).remember_days, 0, 'the Super Admin role remembers no computer by default');

-- ---------------------------------------------------------------- 2. set up the app during sign-in
insert into hold select 'p1', pg_temp.start(:a_reception);
select is((select v ->> 'second_step' from hold where k = 'p1'), 'app_setup',
  'Mandatory app without an authenticator: the person sets it up before going in');
select is(pg_temp.read_in(:a_reception, pg_temp.s('p1'), $$select to_jsonb(count(*)) from public.staff_profiles$$), '0'::jsonb,
  'until then the session reads nothing');
select is(public.auth_two_factor_step(pg_temp.s('p1'), true) ->> 'step', 'app_setup', 'the second-step screen knows what to show');
select is(public.auth_two_factor_app_setup(pg_temp.s('p1'), '10.61.0.1', :secret, 1000, null) ->> 'outcome', 'ok',
  'after one right code the authenticator is kept');
select ok(pg_temp.read_in(:a_reception, pg_temp.s('p1'), $$select to_jsonb(count(*)) from public.staff_profiles$$)::text::int > 0,
  'and the session reads data');
select is(public.auth_two_factor_app_setup(pg_temp.s('p1'), '10.61.0.1', :secret, 1001, null) ->> 'outcome', 'expired',
  'set-up happens once');
select ok(exists (select 1 from public.activity_log where action = 'access.two_factor.app_set_up' and record_id = :a_reception),
  'the set-up is logged');

-- ---------------------------------------------------------------- 3. password then app code
insert into hold select 'p2', pg_temp.start(:a_reception);
select is((select v ->> 'second_step' from hold where k = 'p2'), 'app', 'the next sign-in asks for the app code');
select is(public.auth_two_factor_app_secret(pg_temp.s('p2'), '10.61.0.1') ->> 'secret_enc', 'v1.aaaaaaaaaaaaaaaa.bbbbbbbbbbbbbbbbbbbbbbbb',
  'the server gets the encrypted secret to check the code');
select is(public.auth_two_factor_app_result(pg_temp.s('p2'), '10.61.0.1', null, null) ->> 'outcome', 'wrong', 'a wrong code is refused');
select is(public.auth_two_factor_app_result(pg_temp.s('p2'), '10.61.0.1', 1000, null) ->> 'outcome', 'wrong',
  'a code already used is refused (a code works once)');
select is(public.auth_two_factor_app_result(pg_temp.s('p2'), '10.61.0.1', 1002, :trust1) ->> 'remembered', 'true',
  'a right code lets the person in and remembers the computer');
select is((select expires_at::date from app_auth.trusted_devices where user_id = :a_reception), (now() + interval '7 days')::date,
  'for the role''s 7 days');
select is((select failed_password_count from app_auth.sign_in_state where user_id = :a_reception), 0,
  'a pass clears the wrong tries');

-- ---------------------------------------------------------------- 4. remember this computer
select is(pg_temp.start(:a_reception, :trust1) ->> 'trusted', 'true', 'a remembered computer skips the second step');
select is(pg_temp.start(:a_reception, '2222222222222222222222222222222222222222222222222222222222222222') ->> 'second_step', 'app',
  'another computer does not');
update app_auth.sessions set revoked_at = now(), revoked_reason = 'idle'
where user_id = :a_reception and revoked_at is null;
select is((select count(*)::int from app_auth.trusted_devices where user_id = :a_reception), 1, 'an idle sign-out keeps the computer remembered');
insert into hold select 'p3', pg_temp.start(:a_reception, :trust1);
update app_auth.sessions set revoked_at = now(), revoked_reason = 'signed_out' where session_id = pg_temp.s('p3');
select is((select count(*)::int from app_auth.trusted_devices where user_id = :a_reception), 0, 'signing out forgets the computer');
insert into hold select 'p4', pg_temp.start(:a_reception);
select public.auth_two_factor_app_result(pg_temp.s('p4'), '10.61.0.1', 1003, :trust1);
update app_auth.credentials set password_hash = extensions.crypt('New-pass-61', extensions.gen_salt('bf', 6))
where user_id = :a_reception;
select is((select count(*)::int from app_auth.trusted_devices where user_id = :a_reception), 0, 'a password change forgets every computer');

-- ---------------------------------------------------------------- 5. password then email code
select pg_temp.act(:a_owner, 'role_two_factor',
  jsonb_build_object('role_id', :rec_role, 'grace_days', 0, 'mode', 'mandatory', 'methods', '["app","email"]'::jsonb, 'remember_days', 0, 'email_ready', true));
insert into hold select 'p5', pg_temp.start(:a_reception);
select is(public.auth_two_factor_step(pg_temp.s('p5'), true) ->> 'can_use_email', 'true',
  'after a password, the person may ask for an email code instead');
select is(public.auth_two_factor_step(pg_temp.s('p5'), false) ->> 'can_use_email', 'false', 'but not while email sending is not set up');
insert into hold select 'p5c', public.auth_two_factor_use_email(pg_temp.s('p5'), '10.61.0.1', true);
select ok((select v ->> 'code' from hold where k = 'p5c') ~ '^[0-9]{6}$', 'an email code is made');
select is(public.auth_verify_session_code(pg_temp.s('p5'), (select v ->> 'code' from hold where k = 'p5c'), '10.61.0.1'), 'ok',
  'and lets the person in');
select is(public.auth_two_factor_after_email(pg_temp.s('p5'), :trust1), false, 'with 0 remember days no computer is remembered');

-- ---------------------------------------------------------------- 6. email code then app code; never email then email
update app_auth.sign_in_codes set created_at = now() - interval '6 minutes' where user_id = :a_reception;
insert into hold select 'c1', public.auth_begin_code_sign_in('reception@test.invalid', '10.61.0.2');
select ok((select v ? 'code' from hold where k = 'c1'), 'with an authenticator set up, an email code may be the first step');
select is(pg_temp.start(:a_reception, null, true, true) ->> 'second_step', 'app', 'and the app code follows it');
select pg_temp.act(:a_owner, 'role_two_factor',
  jsonb_build_object('role_id', :rec_role, 'grace_days', 0, 'mode', 'mandatory', 'methods', '["email"]'::jsonb, 'remember_days', 0, 'email_ready', true));
update app_auth.sign_in_codes set created_at = now() - interval '6 minutes' where user_id = :a_reception;
select ok(not (public.auth_begin_code_sign_in('reception@test.invalid', '10.61.0.3') ? 'code'),
  'where the second step could only be an email code, no code is sent for an email-code sign-in');
select is(public.auth_verify_code_sign_in((select (v ->> 'challenge_id')::uuid from hold where k = 'c1'),
                                          (select v ->> 'code' from hold where k = 'c1'), '10.61.0.3') ->> 'outcome',
  'expired', 'and a code sent before the change no longer signs in');
select throws_ok(format($$select pg_temp.start(%L::uuid, null, true, true)$$, :a_reception), '42501', null,
  'a session never starts on an email code followed by another email code');
select is(pg_temp.start(:a_reception) ->> 'second_step', 'email', 'password then email code still works');

-- ---------------------------------------------------------------- 7. nobody locked out while email is not set up
insert into hold select 'p7', pg_temp.start(:a_reception, null, false);
select is((select v ->> 'needs_code' from hold where k = 'p7'), 'false',
  'email-code-only two-factor with email sending not set up: the person still signs in');
select ok(exists (select 1 from public.activity_log where action = 'access.two_factor.skipped' and record_id = :a_reception
                  and new_values ->> 'reason' = 'email_not_ready'), 'and the log says why no second step was asked');
select is(app.auth_session_is_recovery(pg_temp.s('p7')), false, 'two-factor people get no self-service password reset');

-- ---------------------------------------------------------------- 8. wrong app codes lock the account
select pg_temp.act(:a_owner, 'role_two_factor',
  jsonb_build_object('role_id', :rec_role, 'grace_days', 0, 'mode', 'mandatory', 'methods', '["app"]'::jsonb, 'remember_days', 0));
update app_auth.sign_in_state set failed_password_count = 0 where user_id = :a_reception;
insert into hold select 'p8', pg_temp.start(:a_reception);
create temp table tries as
  select n, public.auth_two_factor_app_result(pg_temp.s('p8'), ('10.61.1.' || n)::inet, null, null) ->> 'outcome' as r
  from generate_series(1, 5) n;
select is((select r from tries where n = 5), 'too_many', 'the 5th wrong app code ends the session');
select is((select status from public.staff_profiles where id = :a_reception), 'locked', 'and locks the account (standard 1.4)');
update public.staff_profiles set status = 'active' where id = :a_reception;
update app_auth.sign_in_state set failed_password_count = 0, locked_until = null where user_id = :a_reception;

-- ---------------------------------------------------------------- 9. per person, and my own switch
select pg_temp.act(:a_owner, 'role_two_factor',
  jsonb_build_object('role_id', :rec_role, 'mode', 'optional', 'methods', '["app"]'::jsonb, 'remember_days', 7, 'self_off', true));
select is(pg_temp.start(:a_reception) ->> 'needs_code', 'false', 'Optional: off until the person''s switch is on');
select is(pg_temp.act(:a_manager, 'staff_two_factor', jsonb_build_object('staff_id', :a_reception, 'is_on', true, 'is_locked', true)) ->> 'saved',
  'true', 'a manager of that person turns it on and locks it');
select is(pg_temp.start(:a_reception) ->> 'second_step', 'app', 'then the person needs the app code');
select is(pg_temp.act(:a_reception, 'my_two_factor', '{"on": false}') ->> 'refused', 'not_allowed', 'locked on: the person cannot turn it off');
select pg_temp.act(:a_manager, 'staff_two_factor', jsonb_build_object('staff_id', :a_reception, 'is_on', true, 'is_locked', false));
select is(pg_temp.act(:a_reception, 'my_two_factor', '{"on": false}') ->> 'saved', 'true', 'unlocked and allowed: the person turns it off');
select is(pg_temp.act(:a_cashier, 'my_two_factor', '{"on": true}') ->> 'refused', 'not_allowed', 'a role with two-factor off has no switch');
select is(pg_temp.act(:a_reception, 'my_backup_codes',
  jsonb_build_object('hashes', (select jsonb_agg(repeat('a', 64)) from generate_series(1, 10)))) ->> 'refused', 'not_allowed',
  'backup codes are for Super Admins only');

-- ---------------------------------------------------------------- 10. Super Admin: backup codes and resets
select pg_temp.act(:a_owner, 'role_two_factor',
  jsonb_build_object('role_id', :owner_role, 'grace_days', 0, 'mode', 'mandatory', 'methods', '["app"]'::jsonb, 'remember_days', 0, 'backup_codes', true));
-- From a session that gave its second step: a backup code opens one, so an open session alone does not make
-- them (DL-5943; 99_m13_two_factor_grace tests the refusal).
insert into hold select 'codes', pg_temp.start(:a_owner);
select public.auth_two_factor_app_result(pg_temp.s('codes'), '10.61.0.5', 900, null);
select set_config('request.jwt.claims', json_build_object('sub', :a_owner, 'role', 'authenticated', 'session_id', pg_temp.s('codes'))::text, true);
select is(public.sign_in_action(pg_temp.s('codes'), '198.51.100.81', 'my_backup_codes',
  jsonb_build_object('hashes', (select jsonb_agg(lpad(to_hex(n), 64, '0')) from generate_series(1, 10) n))) ->> 'saved', 'true',
  'a Super Admin makes 10 backup codes (only their hashes are kept)');
delete from app_auth.totp where user_id = :a_owner; -- their phone is lost
insert into hold select 'p10', pg_temp.start(:a_owner);
select is((select v ->> 'second_step' from hold where k = 'p10'), 'app_setup', 'the Super Admin without an app would have to set it up');
select is(public.auth_two_factor_backup(pg_temp.s('p10'), '10.61.0.5', lpad(to_hex(3), 64, '0'), null) ->> 'outcome', 'ok',
  'or uses a backup code');
insert into hold select 'p11', pg_temp.start(:a_owner);
select is(public.auth_two_factor_backup(pg_temp.s('p11'), '10.61.0.5', lpad(to_hex(3), 64, '0'), null) ->> 'outcome', 'wrong',
  'a backup code works once');
select is(pg_temp.act(:a_owner, 'reset_two_factor', jsonb_build_object('staff_id', :a_reception, 'identity_checked', true)) ->> 'reset', 'true',
  'the Super Admin resets a person''s two-factor');
select is((select count(*)::int from app_auth.totp where user_id = :a_reception), 0, 'their authenticator is removed');
select ok(exists (select 1 from public.notifications where recipient_staff_id = :a_reception and event_key = 'access.two_factor_reset'),
  'and the person is told');
select is(pg_temp.act(:a_owner, 'reset_two_factor', jsonb_build_object('staff_id', :a_owner, 'identity_checked', true)) ->> 'refused', 'staff_invalid',
  'a Super Admin cannot reset their own (another Super Admin or the Product Admin does)');
select is(pg_temp.act(:a_manager, 'reset_two_factor', jsonb_build_object('staff_id', :a_reception, 'identity_checked', true)) ->> 'refused', 'not_allowed',
  'a manager cannot reset two-factor');
select pg_temp.login_as(:super_admin);
select throws_ok(format($$select public.platform_two_factor_reset(%L::uuid, '10.61.0.9', %L::uuid, '')$$, pg_temp.sid(), :a_owner),
  '22023', null, 'the Product Admin resets a Super Admin only with the support request as the reason');
select lives_ok(format($$select public.platform_two_factor_reset(%L::uuid, '10.61.0.9', %L::uuid, 'Ticket 61: lost phone, identity checked')$$,
                       pg_temp.sid(), :a_owner), 'with it, the reset goes through');
select is((select count(*)::int from app_auth.backup_codes where user_id = :a_owner), 0, 'and removes the backup codes too');

-- ---------------------------------------------------------------- 11. separation and server-only doors
select pg_temp.login_as(:b_owner);
set local role authenticated;
select is(public.access_two_factor(:a_reception), null, 'another company''s Super Admin reads nothing of a person here');
select is(public.access_role_two_factor(:rec_role), null, 'nor of a role here');
select throws_ok($$select count(*) from app_auth.role_two_factor$$, '42501', null, 'the two-factor tables are server-only');
select throws_ok(format($$select public.auth_two_factor_app_secret(%L::uuid, '10.0.0.1')$$, gen_random_uuid()), '42501', null,
  'a browser cannot ask for an authenticator secret');
reset role;

select * from finish();
rollback;
