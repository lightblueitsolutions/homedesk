-- Login and access (Phase 1 step 3): lockout, internet-address limit, sessions, email codes,
-- idle sign-out, sign out everywhere, one-time links, unblock / disable / re-enable, and the
-- separation and permission rules of every account action. Gates G5, G6, G7.
begin;
\ir _fixtures.psql

select plan(128);

-- Helpers -------------------------------------------------------------------

-- Every test sign-in has the password 'Right-pass-1' (HomeDesk keeps only its bcrypt hash).
select app.auth_store_password(sp.user_id, 'Right-pass-1') from public.staff_profiles sp where sp.user_id is not null;

-- One sign-in attempt: the database checks the password itself (review of PR 5, B2).
create function pg_temp.sign_in(p_username text, p_password text default 'Right-pass-1', p_ip text default '10.1.1.1',
                                 p_portal text default 'staff') returns jsonb
language sql as $$ select public.auth_password_sign_in(p_portal, p_username, p_password, p_ip::inet) $$;

create function pg_temp.wrong_password(p_username text, p_ip text default '10.1.1.1') returns text
language sql as $$ select pg_temp.sign_in(p_username, 'Wrong-pass-9', p_ip) ->> 'outcome' $$;

-- Runs an account action the way the server does: one server-only call as the caller's live
-- session (review of PR 5, S2). Returns 'ok' or the error code.
create function pg_temp.act(p_user uuid, p_action text, p_staff uuid, p_reason text default null) returns text
language plpgsql as $$
declare v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  begin
    perform public.access_action(v_session, '10.8.8.8', p_action, p_staff, p_reason);
    return 'ok';
  exception when others then
    return sqlstate;
  end;
end;
$$;

-- Same, returning the answer (for links).
create function pg_temp.act_json(p_user uuid, p_action text, p_staff uuid) returns jsonb
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return public.access_action((current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid,
                              '10.8.8.8', p_action, p_staff, null);
end;
$$;

create function pg_temp.status_of(p_staff uuid) returns text
language sql as $$ select status from public.staff_profiles where id = p_staff $$;

-- Starts a session through the real sign-in step and makes it this test's signed-in user.
create function pg_temp.start(p_portal text, p_user uuid) returns jsonb
language plpgsql as $$
declare
  v_session uuid := gen_random_uuid();
  v jsonb;
begin
  v := public.auth_start_session(p_portal, p_user, v_session, '10.9.9.9', 'Test browser', false, null, null, true);
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_user, 'role', 'authenticated', 'session_id', v_session)::text, true);
  return v || jsonb_build_object('session_id', v_session);
end;
$$;

-- Counts staff rows the current claims can read, as a signed-in user.
create function pg_temp.visible_staff() returns bigint
language plpgsql as $$
declare v bigint;
begin
  perform set_config('role', 'authenticated', true);
  select count(*) into v from public.staff_profiles;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

-- Runs a statement as the given signed-in user; returns 'ok' or the error code.
create function pg_temp.as_user(p_user uuid, p_sql text) returns text
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
    perform set_config('role', 'none', true);
    return 'ok';
  exception when others then
    perform set_config('role', 'none', true);
    return sqlstate;
  end;
end;
$$;

create function pg_temp.verify(p_code text) returns text
language sql as $$ select public.auth_verify_session_code(app.auth_my_session_id(), p_code, '10.9.9.9') $$;

-- 1. Who can sign in ---------------------------------------------------------

select is(pg_temp.sign_in('nobody.here', 'Right-pass-1', '10.1.1.2') ->> 'outcome', 'refused',
          'an unknown username is refused');
select is(pg_temp.sign_in(' Demo.Field1 ', 'Right-pass-1', '10.1.1.2') ->> 'outcome', 'ok',
          'usernames are matched without case and spaces, and the right password signs in');
select is(pg_temp.sign_in('demo.field1', 'Right-pass-1', '10.1.1.2') ->> 'login_email',
          'demo.field1@test.invalid', 'a sign-in returns the hidden login address');
select is(pg_temp.sign_in('demo.field1', 'Right-pass-1', '10.1.1.2', 'platform') ->> 'outcome', 'refused',
          'a staff username cannot sign in on the super admin page');
update app_auth.sign_in_state set failed_password_count = 0;

-- 2. Lockout: 5 wrong passwords in a row --------------------------------------

create temp table lock_notes_before as
  select count(*)::int as n from public.notifications where event_key = 'access.account_locked' and record_id = :a_field1;

select is(pg_temp.wrong_password('demo.field1'), 'refused', 'wrong password 1 is refused');
select pg_temp.wrong_password('demo.field1');
select pg_temp.wrong_password('demo.field1');
select pg_temp.wrong_password('demo.field1');
select is(pg_temp.status_of(:a_field1), 'active', 'still active after 4 wrong passwords');
select is(pg_temp.wrong_password('demo.field1'), 'refused', 'wrong password 5 is refused');
select is(pg_temp.status_of(:a_field1), 'locked', '5 wrong passwords lock the account');
select is(pg_temp.sign_in('demo.field1', 'Right-pass-1', '10.1.1.3') ->> 'outcome', 'refused',
          'once locked, even the right password fails');
select is((select count(*)::int from public.notifications
           where event_key = 'access.account_locked' and record_id = :a_field1)
          - (select n from lock_notes_before), 2, 'two people are told about the lock');
select is((select count(distinct recipient_staff_id)::int from public.notifications
           where event_key = 'access.account_locked' and record_id = :a_field1 and recipient_staff_id in (:a_owner, :a_manager)
             and created_by is null),
          2, 'they are the Owner and the branch manager (sent by the system)');
select is((select count(*)::int from public.notifications
           where event_key = 'access.account_locked' and record_id = :a_field1 and recipient_staff_id = :a_reception),
          0, 'other staff are not told');
select is((select count(*)::int from public.activity_log where action = 'access.staff.locked' and record_id = :a_field1),
          1, 'the lock is in the activity log');

-- Unblock by the branch manager; sign-in works again and the counter starts from zero.
select is(pg_temp.act(:a_reception, 'unblock', :a_field1), '42501',
          'a receptionist cannot unblock');
select is(pg_temp.act(:a_manager, 'unblock', :a_field1), 'ok',
          'the branch manager unblocks');
select is(pg_temp.status_of(:a_field1), 'active', 'unblocked account is active');
select is((select failed_password_count from app_auth.sign_in_state where user_id = :a_field1), 0,
          'unblock resets the wrong-password count');
select is(pg_temp.wrong_password('demo.field1', '10.1.1.4'), 'refused', 'after unblock, a wrong password is still refused');
select is(pg_temp.sign_in('demo.field1', 'Right-pass-1', '10.1.1.4') ->> 'outcome', 'ok',
          'after unblock, the right password signs in');
select is((select count(*)::int from public.activity_log where action = 'access.staff.unblocked' and record_id = :a_field1),
          1, 'the unblock is in the activity log');

-- A correct password resets the run: 4 wrong, 1 right, 4 wrong is not a lock.
select pg_temp.wrong_password('demo.cashier');
select pg_temp.wrong_password('demo.cashier');
select pg_temp.wrong_password('demo.cashier');
select pg_temp.wrong_password('demo.cashier');
select pg_temp.sign_in('demo.cashier', 'Right-pass-1', '10.1.1.5');
select pg_temp.wrong_password('demo.cashier');
select pg_temp.wrong_password('demo.cashier');
select pg_temp.wrong_password('demo.cashier');
select pg_temp.wrong_password('demo.cashier');
select is(pg_temp.status_of(:a_cashier), 'active', 'the count resets after a correct sign-in ("in a row")');
update app_auth.sign_in_state set failed_password_count = 0 where user_id = :a_cashier;

-- 8 wrong passwords in one go: the count stops at 5 and the account is locked. (Attempts at the
-- same moment wait for the person's locked row, so they are checked one after another; the
-- browser tests send them in parallel.)
select pg_temp.wrong_password('demo.verifier', '10.1.1.6') from generate_series(1, 8);
select is((select failed_password_count from app_auth.sign_in_state where user_id = :a_verifier), 5,
          '8 wrong passwords: only 5 are ever checked');
select is(pg_temp.status_of(:a_verifier), 'locked', 'and the account is locked');
update public.staff_profiles set status = 'active' where id = :a_verifier;
update app_auth.sign_in_state set failed_password_count = 0 where user_id = :a_verifier;

-- 3. Internet-address limit: 20 failures in 15 minutes block the address ------

select pg_temp.wrong_password('no.such.user', '10.2.2.2') from generate_series(1, 19);
select is(pg_temp.wrong_password('demo.reception', '10.2.2.2'), 'refused', 'attempt 20 from one address is still checked');
select is(pg_temp.sign_in('demo.reception', 'Right-pass-1', '10.2.2.2') ->> 'outcome', 'address_blocked',
          'after 20 failures in 15 minutes the address is blocked, even for the right password');
select is(pg_temp.sign_in('demo.reception', 'Right-pass-1', '10.2.2.3') ->> 'outcome', 'ok',
          'another address is not blocked');
update app_auth.address_blocks set blocked_until = now() - interval '1 second' where ip_address = '10.2.2.2';
select is(pg_temp.sign_in('demo.reception', 'Right-pass-1', '10.2.2.2') ->> 'outcome', 'ok',
          'the block ends after 15 minutes');
select is(pg_temp.status_of(:a_reception), 'active', 'failures from an address alone do not lock an account');
update app_auth.sign_in_state set failed_password_count = 0;

-- 4. Sessions and email codes -------------------------------------------------

select is(pg_temp.start('staff', :a_field1) ->> 'needs_code', 'false', 'password-only tenant: no code needed');
select is(pg_temp.visible_staff() > 0, true, 'a live session reads its own data');
select is((select host(ip_address) from public.activity_log where action = 'access.sign_in.succeeded' and record_id = :a_field1
           order by created_at desc limit 1), '10.9.9.9', 'the sign-in is logged with the visitor''s verified address');
select is(pg_temp.start('staff', :a_field1) ->> 'landing', 'field', 'field staff land on the phone screens');
select is(pg_temp.start('staff', :a_reception) ->> 'landing', 'staff', 'desk staff land on the staff screens');
select is(pg_temp.start('staff', :a_field2) ->> 'landing', 'field', 'a driver role lands on the phone screens');

-- A sign-in Supabase Auth issued outside HomeDesk (no HomeDesk session) reads nothing.
select set_config('request.jwt.claims',
  json_build_object('sub', :a_owner, 'role', 'authenticated', 'session_id', gen_random_uuid())::text, true);
select is(pg_temp.visible_staff(), 0::bigint, 'a session HomeDesk did not start reads nothing');
select set_config('request.jwt.claims', json_build_object('sub', :a_owner, 'role', 'authenticated')::text, true);
select is(pg_temp.visible_staff(), 0::bigint, 'a token without a session reads nothing');

-- Password + email code. Staff with an email need the code; staff without one stay on password.
insert into app_auth.role_two_factor (role_id, tenant_id, mode, methods, remember_days) select r.id, r.tenant_id, 'mandatory', array['email'], 0 from public.roles r where r.tenant_id = :tenant_a on conflict (role_id) do update set mode = 'mandatory', methods = array['email'], remember_days = 0; -- every role: password then email code (DL-3120)
update public.staff_profiles set email = 'owner@example.com' where id = :a_owner;
create temp table s1 as select pg_temp.start('staff', :a_owner) as v;
select is((select v ->> 'needs_code' from s1), 'true', 'with "Password + email OTP", staff with an email need a code');
select ok((select v ->> 'code' from s1) ~ '^[0-9]{6}$', 'the code is 6 digits');
select is((select v ->> 'email' from s1), 'owner@example.com', 'the code goes to the staff member''s real email');
select is((select count(*)::int from app_auth.sign_in_codes c join s1 on c.session_id = (s1.v ->> 'session_id')::uuid
           where c.code_hash = (s1.v ->> 'code')), 0, 'only a hash of the code is stored');
select is(pg_temp.visible_staff(), 0::bigint, 'before the code is entered, the session reads nothing');
select is(public.my_session() ->> 'status', 'needs_code', 'my_session says a code is needed');
select is(pg_temp.verify(case when (select v ->> 'code' from s1) = '000000' then '111111' else '000000' end),
          'wrong', 'a wrong code is refused');
select is(pg_temp.verify((select v ->> 'code' from s1)), 'ok', 'the right code is accepted');
select is(pg_temp.visible_staff() > 0, true, 'after the code, the session reads data');
select is(pg_temp.verify((select v ->> 'code' from s1)), 'expired', 'a code works only once');
select is(pg_temp.start('staff', :a_field1) ->> 'needs_code', 'false', 'staff without an email stay on password');

-- Three wrong codes end the code and the session (standard 5.4).
update app_auth.sign_in_codes set created_at = now() - interval '6 minutes' where user_id = :a_owner;
create temp table s2 as select pg_temp.start('staff', :a_owner) as v;
select set_config('request.jwt.claims',
  json_build_object('sub', :a_owner, 'role', 'authenticated', 'session_id', (select v ->> 'session_id' from s2))::text, true);
create temp table tries as
  select n, pg_temp.verify(case when (select v ->> 'code' from s2) = '000000' then '111111' else '000000' end) as r
  from generate_series(1, 3) n;
select is((select r from tries where n = 3), 'too_many', 'the 3rd wrong code uses up the tries');
select is(public.my_session() ->> 'status', 'ended', 'after 3 wrong codes the session is ended');
select is(pg_temp.verify((select v ->> 'code' from s2)), 'expired', 'even the right code no longer works');
-- Two more wrong codes on a new sign-in: 5 wrong in a row (password or code) lock the account.
update app_auth.sign_in_codes set created_at = now() - interval '6 minutes' where user_id = :a_owner;
create temp table s2b as select pg_temp.start('staff', :a_owner) as v;
create temp table tries2 as
  select n, pg_temp.verify(case when (select v ->> 'code' from s2b) = '000000' then '111111' else '000000' end) as r
  from generate_series(1, 2) n;
select is(pg_temp.status_of(:a_owner), 'locked', '5 wrong codes in a row also lock the account (review N1)');
update public.staff_profiles set status = 'active' where id = :a_owner;
update app_auth.sign_in_state set failed_password_count = 0 where user_id = :a_owner;
update app_auth.sign_in_codes set created_at = now() - interval '6 minutes' where user_id = :a_owner;

-- An expired code (10 minutes) is refused.
create temp table s3 as select pg_temp.start('staff', :a_owner) as v;
update app_auth.sign_in_codes set expires_at = now() - interval '1 second'
where session_id = (select (v ->> 'session_id')::uuid from s3);
select is(pg_temp.verify((select v ->> 'code' from s3)), 'expired', 'a code older than 10 minutes is refused');
select is((public.auth_resend_session_code((select (v ->> 'session_id')::uuid from s3), '10.9.9.9') ->> 'outcome'), 'wait',
          'a new code can be asked for only 30 seconds after the last one');
update app_auth.sign_in_codes set created_at = now() - interval '1 minute'
where session_id = (select (v ->> 'session_id')::uuid from s3);
create temp table s3b as select public.auth_resend_session_code((select (v ->> 'session_id')::uuid from s3), '10.9.9.9') as v;
select is((select v ->> 'outcome' from s3b), 'sent', 'a fresh code is sent');
select is(pg_temp.verify((select v ->> 'code' from s3b)), 'ok', 'the fresh code works');
delete from app_auth.role_two_factor where tenant_id = :tenant_a; -- two-factor off again

-- Super admins always need a code.
select public.auth_provision_platform_admin(:super_admin, 'Test Super Admin', 'sa.test', 'sa@example.com');
select public.auth_provision_password(:super_admin, 'Right-pass-1');
select is(pg_temp.sign_in('SA.Test', 'Right-pass-1', '10.1.1.7', 'platform') ->> 'outcome', 'ok',
          'a super admin signs in on the super admin page');
select is(pg_temp.sign_in('sa.test', 'Right-pass-1', '10.1.1.7') ->> 'outcome', 'refused',
          'a super admin username does not work on the staff page');
update app_auth.sign_in_state set failed_password_count = 0;
create temp table sa as select pg_temp.start('platform', :super_admin) as v;
select is((select v ->> 'needs_code' from sa), 'true', 'a super admin always needs the email code');
select is(pg_temp.visible_staff(), 0::bigint, 'a super admin without the code sees nothing');
select pg_temp.verify((select v ->> 'code' from sa));
select ok(pg_temp.visible_staff() >= 10, 'with the code, the super admin sees staff of both tenants');

-- Code-only sign-in ("Email OTP only").
-- (code-only sign-in needs no company setting since DL-3120)
update public.staff_profiles set email = 'field1@example.com' where id = :a_field1;
create temp table c1 as select public.auth_begin_code_sign_in('demo.field1', '10.3.3.3') as v;
select ok((select v ->> 'code' from c1) ~ '^[0-9]{6}$', 'code-only: a code is made for an eligible username');
create temp table c2 as select public.auth_begin_code_sign_in('nobody.here', '10.3.3.3') as v;
select ok((select v ? 'challenge_id' and not v ? 'code' from c2),
          'code-only: an unknown username gets the same answer, without a code');
select is(public.auth_verify_code_sign_in((select (v ->> 'challenge_id')::uuid from c2), '123456', '10.3.3.3') ->> 'outcome',
          'wrong', 'code-only: no code ever works for an unknown username');
select is(public.auth_verify_code_sign_in((select (v ->> 'challenge_id')::uuid from c1), (select v ->> 'code' from c1), '10.3.3.3') ->> 'login_email',
          'demo.field1@test.invalid', 'code-only: the right code returns the login address');
delete from app_auth.role_two_factor where tenant_id = :tenant_a; -- two-factor off again
update public.staff_profiles set email = null where id in (:a_field1, :a_owner);

-- 5. Idle sign-out, sign out, sign out everywhere ------------------------------

-- New companies start with 8 hours (standard 5.5); this company chose 30 minutes.
update public.tenant_settings set idle_sign_out_minutes = 30 where tenant_id = :tenant_a;
create temp table s4 as select pg_temp.start('staff', :a_cashier) as v;
select is(pg_temp.visible_staff() > 0, true, 'a fresh session reads data');
update app_auth.sessions set last_seen_at = now() - interval '33 minutes'
where session_id = (select (v ->> 'session_id')::uuid from s4);
select is(pg_temp.visible_staff(), 0::bigint, 'after the tenant''s idle minutes (30) plus grace, the session reads nothing');
select is(public.my_session() ->> 'status', 'idle', 'my_session says idle');
select is(public.my_session_touch() ->> 'status', 'idle', 'a heartbeat cannot bring an idle session back');
update public.tenant_settings set idle_sign_out_minutes = 60 where tenant_id = :tenant_a;
select is(pg_temp.visible_staff() > 0, true, 'the idle limit follows the tenant setting (60 minutes)');
update public.tenant_settings set idle_sign_out_minutes = 30 where tenant_id = :tenant_a;

create temp table s5 as select pg_temp.start('staff', :a_cashier) as v;
select public.my_session_end('signed_out');
select is(pg_temp.visible_staff(), 0::bigint, 'after Sign out the session reads nothing');

-- Sign out everywhere: two sessions of field staff 1, ended by the Owner.
create temp table s6 as select pg_temp.start('staff', :a_field1) as v;
create temp table s7 as select pg_temp.start('staff', :a_field1) as v;
select is(pg_temp.act(:a_manager, 'sign_out_everywhere', :a_field1), '42501',
          'a branch manager cannot sign someone out everywhere');
select is(pg_temp.act(:a_owner, 'sign_out_everywhere', :a_field1), 'ok',
          'the Owner signs field staff 1 out everywhere');
select set_config('request.jwt.claims',
  json_build_object('sub', :a_field1, 'role', 'authenticated', 'session_id', (select v ->> 'session_id' from s6))::text, true);
select is(pg_temp.visible_staff(), 0::bigint, 'the first device reads nothing at once');
select set_config('request.jwt.claims',
  json_build_object('sub', :a_field1, 'role', 'authenticated', 'session_id', (select v ->> 'session_id' from s7))::text, true);
select is(pg_temp.visible_staff(), 0::bigint, 'the second device reads nothing at once');
select is(public.my_session() ->> 'ended_reason', 'signed_out_everywhere', 'the device is told why');

-- 6. Disable and re-enable ----------------------------------------------------

create temp table s8 as select pg_temp.start('staff', :a_field2) as v;
select is(pg_temp.act(:a_reception, 'disable', :a_field2, 'Left the company'), '42501',
          'a receptionist cannot disable');
select is(pg_temp.act(:a_manager, 'disable', :a_owner, 'Test'), '42501',
          'a branch manager cannot disable the Owner');
select is(pg_temp.act(:a_manager, 'disable', :a_field2, ''), '22023',
          'disabling needs a reason');
select is(pg_temp.act(:a_manager, 'disable', :a_field2, 'Left the company'), 'ok',
          'the branch manager disables a driver who left');
select is((select revoked_reason from app_auth.sessions where session_id = (select (v ->> 'session_id')::uuid from s8)),
          'disabled', 'disabling ends the person''s sessions at once');
select is(pg_temp.sign_in('demo.field2', 'Right-pass-1', '10.1.1.8') ->> 'outcome', 'refused',
          'a disabled person cannot sign in');
select is(pg_temp.act(:a_manager, 'unblock', :a_field2), '42501',
          'a disabled account cannot be unblocked');
select is(pg_temp.act(:a_manager, 'reenable', :a_field2, 'Came back'), '42501',
          'a branch manager cannot re-enable');
select is(pg_temp.act(:a_owner, 'reenable', :a_field2, 'Came back'), 'ok',
          'the Owner re-enables with a reason');
select is(pg_temp.status_of(:a_field2), 'active', 're-enabled account is active');

-- 7. Set-up and reset links ---------------------------------------------------

create temp table l1 as select pg_temp.act_json(:a_manager, 'link', :a_field1) as v;
select ok((select v ? 'token' from l1), 'the branch manager issues a reset link');
select is((select v ->> 'purpose' from l1), 'password_reset', 'a person with a sign-in gets a reset link');
select is(pg_temp.act(:a_manager, 'link', :a_owner), '42501',
          'a branch manager cannot issue a link for the Owner');
select is(pg_temp.act(:a_owner, 'link', :a_owner), '42501',
          'the Owner cannot issue a link for themselves (only the super admin can)');
select is(pg_temp.act(:a_field2, 'link', :a_field1), '42501',
          'field staff cannot issue links');
select is((public.auth_check_link((select v ->> 'token' from l1)) ->> 'valid')::boolean, true, 'the link is valid');
select is((select count(*)::int from app_auth.one_time_links where token_hash = (select v ->> 'token' from l1)), 0,
          'only a hash of the link is stored');
select is(public.auth_redeem_link((select v ->> 'token' from l1), :a_field1, 'New-pass-12', null, '10.4.4.4') ->> 'outcome',
          'ok', 'the link works once');
select is(public.auth_redeem_link((select v ->> 'token' from l1), :a_field1, 'New-pass-13', null, '10.4.4.4') ->> 'outcome', 'invalid',
          'the link does not work a second time');

-- 24 hours.
create temp table l2 as select pg_temp.act_json(:a_owner, 'link', :a_field1) as v;
update app_auth.one_time_links set expires_at = now() - interval '1 second'
where token_hash = app.auth_hash_token((select v ->> 'token' from l2));
select is((public.auth_check_link((select v ->> 'token' from l2)) ->> 'valid')::boolean, false,
          'a link older than 24 hours does not work');
select ok((select (v ->> 'expires_at')::timestamptz between now() + interval '23 hours 59 minutes' and now() + interval '24 hours 1 minute' from l2),
          'links are issued for 24 hours');

-- Issuing a new link stops the old one.
create temp table l3 as select pg_temp.act_json(:a_owner, 'link', :a_cashier) as v;
create temp table l4 as select pg_temp.act_json(:a_owner, 'link', :a_cashier) as v;
select is((public.auth_check_link((select v ->> 'token' from l3)) ->> 'valid')::boolean, false, 'a newer link stops the older one');

-- Owner set-up link from the super admin: the Owner chooses a username.
select app.create_tenant('c3000000-0000-4000-8000-000000000000', 'Setup Test Private Limited', 'Setup Test');
insert into public.staff_profiles (id, tenant_id, full_name, username, mobile, role_id)
select 'c3c00000-0000-4000-8000-000000000001', 'c3000000-0000-4000-8000-000000000000', 'New Owner', 'setup.owner', '9200000001', r.id
from public.roles r where r.tenant_id = 'c3000000-0000-4000-8000-000000000000' and r.base_key = 'owner';
create temp table l5 as select pg_temp.act_json(:super_admin, 'link', 'c3c00000-0000-4000-8000-000000000001') as v;
select ok((select v ? 'token' from l5), 'the super admin issues the Owner set-up link');
select is((select v ->> 'purpose' from l5), 'owner_setup', 'an Owner without a sign-in gets a set-up link');
select is((public.auth_check_link((select v ->> 'token' from l5), 'demo.field1') ->> 'username_ok')::boolean, false,
          'the Owner cannot take a username another tenant already uses');
insert into auth.users (id, email) values ('c3c00000-0000-4000-8000-0000000000aa',
  public.auth_check_link((select v ->> 'token' from l5)) ->> 'login_email');
select is(public.auth_redeem_link((select v ->> 'token' from l5), 'c3c00000-0000-4000-8000-0000000000aa', 'Owner-pass-1', 'My.Owner', '10.4.4.4') ->> 'outcome',
          'ok', 'the Owner sets up with a chosen username');
select is((select username from public.staff_profiles where id = 'c3c00000-0000-4000-8000-000000000001'), 'my.owner',
          'the chosen username is saved, in lower case');
select is((select user_id from public.staff_profiles where id = 'c3c00000-0000-4000-8000-000000000001'),
          'c3c00000-0000-4000-8000-0000000000aa'::uuid, 'the sign-in is linked to the Owner');

-- 8. Separation and branch scope of account actions ---------------------------

select is(pg_temp.act(:a_owner, 'unblock', :b_field), '42501',
          'tenant A''s Owner cannot unblock tenant B''s staff');
select is(pg_temp.act(:a_owner, 'link', :b_field), '42501',
          'tenant A''s Owner cannot issue a link for tenant B''s staff');
select is(pg_temp.act(:a_owner, 'disable', :b_field, 'Test'), '42501',
          'tenant A''s Owner cannot disable tenant B''s staff');
select is(pg_temp.act(:a_owner, 'sign_out_everywhere', :b_field), '42501',
          'tenant A''s Owner cannot sign tenant B''s staff out');
select is(pg_temp.act(:b_owner, 'reenable', :a_field1, 'Test'), '42501',
          'tenant B''s Owner cannot re-enable tenant A''s staff');

-- A staff member of tenant A who works in no branch the manager can see.
insert into public.branches (id, tenant_id, name, trade_name, type_label, address, pin_code, phone)
values ('d1b00000-0000-4000-8000-000000000099', :tenant_a, 'Far Branch', 'Demo Healthcare', 'Clinic', '9 Far Road, Kochi', '682009', '4840000099');
insert into public.staff_profiles (id, tenant_id, full_name, username, mobile, role_id, status)
select 'd1c00000-0000-4000-8000-000000000099', :tenant_a, 'Far Staff', 'demo.far', '9000000099', r.id, 'active'
from public.roles r where r.tenant_id = :tenant_a and r.base_key = 'field_staff';
insert into public.staff_branches (tenant_id, staff_id, branch_id)
values (:tenant_a, 'd1c00000-0000-4000-8000-000000000099', 'd1b00000-0000-4000-8000-000000000099');
update public.staff_profiles set status = 'locked' where id = 'd1c00000-0000-4000-8000-000000000099';
select is(pg_temp.act(:a_manager, 'unblock', 'd1c00000-0000-4000-8000-000000000099'), '42501',
          'a branch manager cannot unblock staff of a branch they do not manage');
select is(pg_temp.act(:a_owner, 'unblock', 'd1c00000-0000-4000-8000-000000000099'), 'ok',
          'the Owner can unblock staff of any branch');
select is(pg_temp.act(:super_admin, 'unblock', :a_field1), '22023',
          'the super admin reaches any tenant''s staff (this one is simply not locked)');

-- Only the Owner acts on an Owner or Branch Manager account (PR 3 review rule).
insert into public.staff_profiles (id, tenant_id, full_name, username, mobile, role_id)
select 'd1c00000-0000-4000-8000-000000000098', :tenant_a, 'Second Manager', 'demo.manager2', '9000000098', r.id
from public.roles r where r.tenant_id = :tenant_a and r.base_key = 'branch_manager';
insert into public.staff_branches (tenant_id, staff_id, branch_id)
values (:tenant_a, 'd1c00000-0000-4000-8000-000000000098', :a_branch_parent);
update public.staff_profiles set status = 'locked' where id = 'd1c00000-0000-4000-8000-000000000098';
select is(pg_temp.act(:a_manager, 'unblock', 'd1c00000-0000-4000-8000-000000000098'), '42501',
          'a branch manager cannot unblock another branch manager');
select is(pg_temp.act(:a_manager, 'link', 'd1c00000-0000-4000-8000-000000000098'), '42501',
          'a branch manager cannot issue a link for another branch manager');
select is(pg_temp.act(:a_manager, 'disable', 'd1c00000-0000-4000-8000-000000000098', 'Test'), '42501',
          'a branch manager cannot disable another branch manager');
select is(pg_temp.act(:a_owner, 'unblock', 'd1c00000-0000-4000-8000-000000000098'), 'ok',
          'the Owner unblocks a branch manager');
select is(pg_temp.act(:a_owner, 'disable', :a_owner, 'Test'), '42501',
          'nobody disables their own account');

-- Overview shows only what the caller may see.
select pg_temp.login_as(:a_manager);
set local role authenticated;
select is((select count(*)::int from public.access_sign_in_overview()
           where staff_id in (select id from public.staff_profiles where tenant_id <> :tenant_a)), 0,
          'the sign-in overview never lists another tenant''s staff');
select is((select count(*)::int from public.access_sign_in_overview()
           where staff_id = 'd1c00000-0000-4000-8000-000000000099'), 0,
          'the sign-in overview lists only staff of the manager''s branches');
reset role;
select pg_temp.login_as(:a_reception);
set local role authenticated;
select is((select count(*)::int from public.access_sign_in_overview()), 0, 'staff without "Manage staff" see no overview');
select is(public.my_access() -> 'permissions' ->> 'jobs.dispatch', 'full', 'my_access lists the receptionist''s permissions');
select is(public.my_access() -> 'permissions' ->> 'money.close_day', null, 'my_access leaves out what the role cannot do');
reset role;

-- 9. Catalogue: the sign-in tables and server-only steps are out of reach ---------

select ok(not has_schema_privilege('authenticated', 'app_auth', 'usage')
          and not has_schema_privilege('anon', 'app_auth', 'usage'),
          'signed-in users and visitors cannot reach the sign-in security tables');
select is_empty($$
  select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'app_auth' and c.relkind = 'r' and not c.relrowsecurity
$$, 'row level security is on for every sign-in security table');
select is_empty($$
  select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname like 'auth\_%'
    and (has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute'))
$$, 'the server-only sign-in steps cannot be called from a browser');
select is_empty($$
  select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and (p.proname like 'my\_%' or p.proname like 'access\_%')
    and has_function_privilege('anon', p.oid, 'execute')
$$, 'signed-out visitors cannot call any session or account function');
select is_empty($$
  select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'app' and p.proname like 'auth\_%' and has_function_privilege('authenticated', p.oid, 'execute')
$$, 'signed-in users cannot call the internal sign-in building blocks');
select is_empty($$
  select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  -- Any language (DL-2835 rewrote these helpers in plpgsql, so a language filter would check nothing).
  where n.nspname = 'app' and p.proname <> 'session_user_id'
    and p.proname in ('current_staff_id', 'current_tenant_id', 'is_super_admin', 'is_owner', 'permission_scope',
                      'visible_branch_ids', 'manages_branch', 'can_see_staff')
    and p.prosrc like '%auth.uid()%'
$$, 'every row level security helper reads the signed-in user through the live-session check');

select is_empty($$
  select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.proname in ('access_unblock', 'access_disable', 'access_reenable', 'access_sign_out_everywhere',
                      'access_issue_link', 'access_action', 'platform_save_tenant_settings')
    and has_function_privilege('authenticated', p.oid, 'execute')
$$, 'account actions are reached only through the server''s one-call step, never straight from a browser');

select * from finish();
rollback;
