-- Product Admin Console sign-in (standard 8.1 §24.3, §24.4, §24.8, §1.4): three steps, one answer for
-- every wrong part, the 30-minute lock, backup codes, session limits, set-up. Cards TC-P24M12-06..-09.
begin;
\ir _fixtures.psql
select plan(165);

-- The server's door, as the server calls it. Tokens and codes are given as their SHA-256.
create function pg_temp.h(p text) returns text language sql as $$ select encode(extensions.digest(p, 'sha256'), 'hex') $$;
create function pg_temp.a(p_action text, p_token text, p_args jsonb default '{}', p_ip inet default '10.0.0.1') returns jsonb language sql as $$
  select public.console_auth(p_action, case when p_token is null then null else pg_temp.h(p_token) end, p_ip, 'Chrome on Windows', p_args) $$;
create function pg_temp.pid() returns text language sql as $$ select pg_temp.h(product_id) from public.product_identity $$;
create function pg_temp.first(p_email text, p_password text, p_pid text, p_token text, p_ip inet default '10.0.0.1') returns text language sql as $$
  select pg_temp.a('sign_in', null, jsonb_build_object('email', p_email, 'password', p_password, 'product_hash', p_pid, 'new_hash', pg_temp.h(p_token)), p_ip) ->> 'outcome' $$;
create function pg_temp.log_count(p_action text) returns int language sql as $$ select count(*)::int from public.platform_activity_log where action = p_action $$;
-- Moves everything the limits look at into the past.
create function pg_temp.pass(p interval) returns void language plpgsql as $$
begin
  update app_auth.console_failures set created_at = created_at - p;
  update app_auth.console_locks set created_at = created_at - p, locked_until = locked_until - p;
  update app_auth.console_codes set created_at = created_at - p, expires_at = expires_at - p;
end $$;
create function pg_temp.try(p_sql text) returns text language plpgsql as $$
begin execute p_sql; return 'ok'; exception when others then return sqlstate; end $$;

-- ===========================================================================
-- 1. A Product Admin is added by a reviewed database change only
-- ===========================================================================
select is_empty($$ select r.rolname || ' ' || p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                   cross join (values ('anon'), ('authenticated'), ('service_role')) r(rolname)
                   where n.nspname = 'app' and p.proname in ('console_add_product_admin', 'console_remove_product_admin', 'console_reset_product_admin')
                     and has_function_privilege(r.rolname, p.oid, 'execute') $$, 'no app role can add, remove or reset a Product Admin directly');
select lives_ok($$ select app.console_add_product_admin('First Admin', 'Admin.One@Test.invalid') $$, 'the reviewed change adds one');
select lives_ok($$ select app.console_add_product_admin('Second Admin', 'admin.two@test.invalid') $$, 'and a second one');
select throws_ok($$ select app.console_add_product_admin('Again', 'admin.one@test.invalid') $$, '23505', null, 'an address is used once');
create temp table who as select a.user_id, a.email, pa.full_name from app_auth.console_accounts a join public.platform_admins pa using (user_id);
select is((select count(*)::int from who where email = lower(email)), 2, 'addresses are kept in small letters');
select is((select count(*)::int from app_auth.platform_logins l join who using (user_id)), 0, 'they have no way into the old /platform sign-in');
select ok((select bool_and(u.banned_until > now() + interval '50 years' and coalesce(u.encrypted_password, '') = '' and u.email like '%@login.homedesk.invalid')
           from auth.users u join who w on w.user_id = u.id), 'nor into any other sign-in');
select is(pg_temp.first('admin.one@test.invalid', '', pg_temp.pid(), 't0'), 'no', 'nobody signs in before set-up');
delete from app_auth.console_failures;

-- ===========================================================================
-- 2. Set-up: one link, once, 24 hours; it never signs in
-- ===========================================================================
create temp table box as select public.console_outbox('take', null, null) as r;
select is((select jsonb_array_length(r) from box), 2, 'two set-up emails wait for the server');
select is((select string_agg(x ->> 'kind', ',') from box, jsonb_array_elements(r) x), 'setup,setup', 'both are set-up emails');
select is(jsonb_array_length(public.console_outbox('take', null, null)), 0, 'an email being sent is not handed out twice');
create function pg_temp.box_id(p_email text) returns uuid language sql as $$
  select (x ->> 'id')::uuid from box, jsonb_array_elements(r) x where x ->> 'to' = p_email $$;
select is(public.console_outbox('link', pg_temp.box_id('admin.one@test.invalid'), pg_temp.h('link-old')) ->> 'outcome', 'ok', 'the server makes a link for it');
select is(public.console_outbox('failed', pg_temp.box_id('admin.one@test.invalid'), null) ->> 'outcome', 'ok', 'the email could not be sent');
update app_auth.console_outbox set taken_at = taken_at - interval '2 minutes';
select is(jsonb_array_length(public.console_outbox('take', null, null)), 2, 'it is tried again');
select is(public.console_outbox('link', pg_temp.box_id('admin.one@test.invalid'), pg_temp.h('link-1')) ->> 'outcome', 'ok', 'with a new link');
select is(public.console_outbox('link', pg_temp.box_id('admin.two@test.invalid'), pg_temp.h('link-2')) ->> 'outcome', 'ok', 'and one for the second');
select public.console_outbox('sent', pg_temp.box_id('admin.one@test.invalid'), null), public.console_outbox('sent', pg_temp.box_id('admin.two@test.invalid'), null);
update app_auth.console_outbox set taken_at = taken_at - interval '2 minutes';
select is(jsonb_array_length(public.console_outbox('take', null, null)), 0, 'a sent email is never sent again');

create function pg_temp.start(p_link text, p_new text, p_secret text default 'v1.aaaaaaaaaaaaaaaaaaaaaaaa') returns text language sql as $$
  select pg_temp.a('setup_start', p_link, jsonb_build_object('new_hash', pg_temp.h(p_new), 'secret_enc', p_secret)) ->> 'outcome' $$;
select is(pg_temp.start('link-old', 'x'), 'no', 'the older link is dead');
select is(pg_temp.start('nothing', 'x'), 'no', 'an unknown link opens nothing');
select is(pg_temp.a('setup_open', 'link-1') ->> 'outcome', 'no', 'the emailed link alone shows no authenticator key');
select is(pg_temp.start('link-1', 'here'), 'ok', 'Start uses the link');
select is(pg_temp.a('setup_open', 'here'), '{"outcome": "ok", "secret_enc": "v1.aaaaaaaaaaaaaaaaaaaaaaaa"}'::jsonb,
          'this browser gets the authenticator key and nothing about whose it is');
select is(pg_temp.log_count('console.setup.refused'), 1, 'a Start on the older link is in the log; one on a link that never was is not');
select is(pg_temp.start('link-1', 'there', 'v1.bbbbbbbbbbbbbbbbbbbbbbbb'), 'no', 'a second Start with the same link gets nothing');
select ok((select count(*) = 2 and bool_and(ip_address = '10.0.0.1' and record_id = (select user_id from who where email like 'admin.one%'))
           from public.platform_activity_log where action = 'console.setup.refused'), 'and is in the log, with whose link it was');
create function pg_temp.start_again(p_link text, p_cookie text) returns text language sql as $$
  select pg_temp.a('setup_start', p_link, jsonb_build_object('new_hash', pg_temp.h('other'), 'secret_enc', 'v1.bbbbbbbbbbbbbbbbbbbbbbbb', 'held_hash', pg_temp.h(p_cookie))) ->> 'outcome' $$;
select is(pg_temp.start_again('link-1', 'here'), 'started', 'the browser that pressed Start before may go on');
select is(pg_temp.start_again('link-old', 'here'), 'no', 'but not with another link');
select is(pg_temp.start_again('link-1', 'there'), 'no', 'nor may another browser');
select is(pg_temp.a('setup_open', 'there') ->> 'outcome', 'no', 'and no key');
select is(pg_temp.a('setup_open', 'link-1') ->> 'outcome', 'no', 'the link itself never opens the set-up again');
select ok((select count(*) = 1 and bool_and(ip_address = '10.0.0.1' and device = 'Chrome on Windows' and record_id = (select user_id from who where email like 'admin.one%'))
           from public.platform_activity_log where action = 'console.setup.started'), 'the start is in the log with address and device');
create temp table codes as select n, 'code-' || n as c, pg_temp.h('code-' || n) as ch from generate_series(1, 10) n;
create function pg_temp.set_up(p_link text, p_pass text, p_step bigint default 100) returns text language sql as $$
  select pg_temp.a('setup_save', p_link, jsonb_build_object('password', p_pass, 'totp_step', p_step, 'codes', (select jsonb_agg(ch) from codes))) ->> 'outcome' $$;
select is(pg_temp.a('setup_save', 'link-1', '{"password": "Correct-Horse-9", "totp_step": 100}') ->> 'outcome', 'no', 'the emailed link cannot save a password');
select is(pg_temp.set_up('here', 'short1'), 'password', 'a short password is refused');
select is(pg_temp.set_up('here', 'onlylettershere'), 'password', 'and one with no number');
select is(pg_temp.set_up('here', 'Correct-Horse-9', null), 'code', 'a wrong authenticator code saves nothing');
select is(pg_temp.set_up('here', 'Correct-Horse-9'), 'ok', 'password and authenticator are taken');
select is(pg_temp.first('admin.one@test.invalid', 'Correct-Horse-9', pg_temp.pid(), 't0'), 'no', 'but nothing works until the backup codes are saved');
delete from app_auth.console_failures;
select is(pg_temp.a('setup_finish', 'here') ->> 'outcome', 'ok', 'the person says they saved the codes');
select is((select count(*)::int from app_auth.console_sessions), 0, 'set-up never makes a session');
select is(pg_temp.a('setup_finish', 'here') ->> 'outcome', 'no', 'the link works once');
select is(pg_temp.start('link-1', 'again') || pg_temp.set_up('here', 'Correct-Horse-8') || (pg_temp.a('setup_open', 'here') ->> 'outcome'), 'nonono', 'and nothing of it works again');
select is(pg_temp.log_count('console.setup.finished'), 1, 'set-up is in the activity log');
-- A person who is switched off cannot start, see, save or finish a set-up.
create temp table off_id as select user_id from who where email like 'admin.two%';
update public.platform_admins set is_active = false where user_id = (select user_id from off_id);
select is(pg_temp.start('link-2', 'two'), 'no', 'switched off: Start does nothing');
update public.platform_admins set is_active = true where user_id = (select user_id from off_id);
select is(pg_temp.start('link-2', 'two') || pg_temp.set_up('two', 'Correct-Horse-7'), 'okok', 'switched on again: started and saved');
update public.platform_admins set is_active = false where user_id = (select user_id from off_id);
select is((pg_temp.a('setup_open', 'two') ->> 'outcome') || pg_temp.set_up('two', 'Correct-Horse-6') || (pg_temp.a('setup_finish', 'two') ->> 'outcome') || pg_temp.start_again('link-2', 'two'), 'nononono', 'switched off halfway: nothing opens, saves, finishes or goes on');
select is((select set_up_at is null and password_hash is null from app_auth.console_accounts where user_id = (select user_id from off_id)), true, 'and no sign-in was made');
update public.platform_admins set is_active = true where user_id = (select user_id from off_id);
-- The set-up email went out, but the server was cut off before it could say so. A second try would make
-- a new link and end the set-up already going on.
update app_auth.console_outbox set sent_at = null, taken_at = null where id = pg_temp.box_id('admin.two@test.invalid');
select is(public.console_outbox('link', pg_temp.box_id('admin.two@test.invalid'), pg_temp.h('link-3')) ->> 'outcome', 'no', 'no new link for a set-up already started');
select is((select sent_at is not null from app_auth.console_outbox where id = pg_temp.box_id('admin.two@test.invalid')), true, 'the email counts as sent');
select is(pg_temp.a('setup_open', 'two') ->> 'outcome', 'ok', 'and the set-up goes on');
select app.console_reset_product_admin('admin.two@test.invalid');
select is(pg_temp.a('setup_open', 'two') ->> 'outcome', 'no', 'a reset ends it');
select is((select public.console_outbox('link', id, pg_temp.h('link-4')) ->> 'outcome' from app_auth.console_outbox where user_id = (select user_id from off_id) and sent_at is null), 'ok', 'and makes a new link');
select public.console_outbox('sent', id, null) from app_auth.console_outbox where user_id = (select user_id from off_id) and sent_at is null;
update app_auth.console_setup_links set expires_at = now() - interval '1 second' where token_hash = pg_temp.h('link-4');
select is(pg_temp.start('link-4', 'x'), 'no', 'a link older than 24 hours is dead');
select ok((select bool_and(expires_at - created_at <= interval '24 hours') from app_auth.console_setup_links), 'no link lives longer than 24 hours');

-- ===========================================================================
-- 3. First screen: email + Product ID + password, one answer
-- ===========================================================================
select is(pg_temp.first('admin.one@test.invalid', 'Correct-Horse-9', pg_temp.pid(), 't1'), 'ok', 'the right three parts pass (address in any case, below)');
select is(pg_temp.first('  ADMIN.One@test.invalid ', 'Correct-Horse-9', pg_temp.pid(), 't1b'), 'ok', 'the address is not case sensitive');
select is(pg_temp.first('admin.one@test.invalid', 'correct-horse-9', pg_temp.pid(), 'x'), 'no', 'a wrong password');
select is(pg_temp.first('admin.one@test.invalid', 'Correct-Horse-9', pg_temp.h('hT7mQz4KpW9xRb2'), 'x', '10.0.0.2'), 'no', 'a wrong Product ID');
select is(pg_temp.first('nobody@test.invalid', 'Correct-Horse-9', pg_temp.pid(), 'x', '10.0.0.3'), 'no', 'an unknown address: the same answer');
select is(pg_temp.first(null, null, null, 'x', '10.0.0.3'), 'no', 'nothing at all: the same answer');
select is((select count(*)::int from app_auth.console_sessions where token_hash = pg_temp.h('x')), 0, 'a wrong part starts nothing');
-- Company people and the old platform people cannot sign in here, with their own correct password.
insert into app_auth.credentials (user_id, login_email, password_hash)
select user_id, 'x.' || id || '@test.invalid', extensions.crypt('Owner-Password-1', extensions.gen_salt('bf', 4)) from public.staff_profiles where id = :a_owner
on conflict (user_id) do update set password_hash = excluded.password_hash;
update public.staff_profiles set email = 'owner.a@test.invalid' where id = :a_owner;
select is(pg_temp.first('owner.a@test.invalid', 'Owner-Password-1', pg_temp.pid(), 'x', '10.0.0.4'), 'no', 'a company''s Super Admin with a correct password cannot sign in');
select is(pg_temp.first('super.admin@test.invalid', 'x', pg_temp.pid(), 'x', '10.0.0.4'), 'no', 'nor can a /platform account');
select is(pg_temp.log_count('console.sign_in.failed'), 8, 'every failed try is in the log');
select ok((select bool_and(new_values = '{"step": "first"}') from public.platform_activity_log where action = 'console.sign_in.failed'), 'with the step and nothing that was typed');
delete from app_auth.console_failures;

-- ===========================================================================
-- 4. Second step: authenticator code; third: email code; only then a session
-- ===========================================================================
create function pg_temp.st(p_token text) returns text language sql as $$ select pg_temp.a('session', p_token) ->> 'status' $$;
select is(pg_temp.st('t1'), 'app', 'after the first screen only the authenticator step is open');
select is(pg_temp.a('email_code', 't1', '{"code": "123456", "new_hash": "x"}') ->> 'outcome', 'no', 'the email step cannot be used before it');
select is(pg_temp.a('secret', 't1') ->> 'secret_enc', 'v1.aaaaaaaaaaaaaaaaaaaaaaaa', 'the server gets the sealed key to check the code');
create function pg_temp.app_step(p_token text, p_step bigint, p_new text, p_code text default null, p_ip inet default '10.0.0.1') returns jsonb language sql as $$
  select pg_temp.a('second_step', p_token, jsonb_build_object('totp_step', p_step, 'code_hash', case when p_code is not null then pg_temp.h(p_code) end, 'new_hash', pg_temp.h(p_new)), p_ip) $$;
select is(pg_temp.app_step('t1', null, 'x') ->> 'outcome', 'no', 'a wrong code');
select is(pg_temp.app_step('t1', 100, 'x') ->> 'outcome', 'no', 'a code used before (at set-up) never works again');
create temp table e1 as select pg_temp.app_step('t1', 101, 't2') as r;
select is((select r ->> 'outcome' from e1), 'ok', 'a right code');
select ok((select r ->> 'code' ~ '^[0-9]{6}$' and r ->> 'email' = 'admin.one@test.invalid' from e1), 'gives the server a 6-digit code to email');
select is(pg_temp.st('t1'), 'none', 'the old token is dead');
select is(pg_temp.st('t2'), 'email', 'only the email step is open');
select is(pg_temp.a('second_step', 't2', '{"totp_step": 105, "new_hash": "x"}') ->> 'outcome', 'no', 'steps cannot be repeated or skipped');
create function pg_temp.mail(p_token text, p_code text, p_new text default 'zz') returns text language sql as $$
  select pg_temp.a('email_code', p_token, jsonb_build_object('code', p_code, 'new_hash', pg_temp.h(p_new))) ->> 'outcome' $$;
delete from app_auth.console_failures;
create function pg_temp.wrong(p text) returns text language sql as $$ select lpad(((p::int + 1) % 1000000)::text, 6, '0') $$;
select is(pg_temp.mail('t2', pg_temp.wrong((select r ->> 'code' from e1))), 'no', 'a wrong email code');
select is(pg_temp.mail('t2', pg_temp.wrong((select r ->> 'code' from e1))), 'no', 'twice');
select is(pg_temp.mail('t2', pg_temp.wrong((select r ->> 'code' from e1))), 'no', 'three times');
select is(pg_temp.mail('t2', (select r ->> 'code' from e1)), 'no', 'then even the right one is dead');
-- Five wrong codes end a sign-in (section 8); this one is needed further on.
update app_auth.console_sessions set wrong_codes = 0;
delete from app_auth.console_failures;
create temp table e2 as select pg_temp.a('resend', 't2') as r;
select is((select r ->> 'outcome' from e2), 'ok', 'a new code can be asked for');
select is((select pg_temp.a('resend', 't2') ->> 'outcome'), 'ok', 'three codes in 5 minutes');
select is((select pg_temp.a('resend', 't2') ->> 'outcome'), 'wait', 'the fourth has to wait');
select is(pg_temp.mail('t2', (select r ->> 'code' from e2)), 'no', 'a newer code kills the one before');
select pg_temp.pass('6 minutes');
create temp table e3 as select pg_temp.a('resend', 't2') as r;
update app_auth.console_codes set expires_at = now() - interval '1 second' where used_at is null;
select is(pg_temp.mail('t2', (select r ->> 'code' from e3)), 'no', 'a code older than 10 minutes is dead');
create temp table e4 as select pg_temp.a('resend', 't2') as r;
select ok((select bool_and(expires_at - created_at = interval '10 minutes') from app_auth.console_codes where used_at is null and expires_at > now()), 'a code lives 10 minutes');
select is((select count(*)::int from app_auth.sessions s join who using (user_id)), 0, 'no session exists before all three steps');
delete from app_auth.console_failures;
select is(pg_temp.mail('t2', (select r ->> 'code' from e4), 't3'), 'ok', 'the right email code opens the console');
select is(pg_temp.st('t3'), 'open', 'and only now is there a session');
select is(pg_temp.st('t2'), 'none', 'under a new token');
select is(pg_temp.mail('t2', (select r ->> 'code' from e4), 't4'), 'no', 'the code works once');
select is(pg_temp.log_count('console.sign_in.succeeded'), 1, 'the sign-in is in the log');
select ok((select ip_address = '10.0.0.1' and device = 'Chrome on Windows' and actor_user_id = (select user_id from who where email like 'admin.one%')
           from public.platform_activity_log where action = 'console.sign_in.succeeded'), 'with who, address and device');

-- ===========================================================================
-- 5. Sessions: 30 minutes idle, 8 hours at most, sign-out, only active Product Admins
-- ===========================================================================
create function pg_temp.open_new(p_token text) returns void language plpgsql as $$
begin
  insert into app_auth.sessions (session_id, user_id, kind, needs_code, code_verified_at)
  select gen_random_uuid(), user_id, 'platform', true, now() from who where email like 'admin.one%';
  insert into app_auth.console_sessions (user_id, token_hash, step, opened_at, second_step_at, session_id)
  select w.user_id, pg_temp.h(p_token), 'open', now(), now(), (select s.session_id from app_auth.sessions s where s.user_id = w.user_id and s.revoked_at is null
           and not exists (select 1 from app_auth.console_sessions c where c.session_id = s.session_id) limit 1)
  from who w where email like 'admin.one%';
end $$;
update app_auth.console_sessions set last_seen_at = now() - interval '29 minutes' where token_hash = pg_temp.h('t3');
select is(pg_temp.st('t3'), 'open', '29 minutes without activity: still in');
update app_auth.console_sessions set last_seen_at = now() - interval '30 minutes' where token_hash = pg_temp.h('t3');
select is(pg_temp.st('t3'), 'ended', '30 minutes: out');
select is(pg_temp.st('t3'), 'none', 'for good');
select is((select count(*)::int from app_auth.sessions s join who using (user_id) where s.revoked_at is null), 0, 'and the session behind it ended too');
select pg_temp.open_new('t5');
update app_auth.console_sessions set opened_at = now() - interval '8 hours' where token_hash = pg_temp.h('t5');
select is(pg_temp.st('t5'), 'ended', '8 hours after sign-in: out, however active');
select pg_temp.open_new('t6');
select is(pg_temp.a('sign_out', 't6') ->> 'outcome', 'ok', 'sign-out');
select is(pg_temp.st('t6'), 'none', 'ends the session');
select is(pg_temp.log_count('console.sign_out.done') + pg_temp.log_count('console.session.ended'), 3, 'sign-outs and automatic ones are in the log');
select pg_temp.open_new('t7');
update public.platform_admins set is_active = false where user_id = (select user_id from who where email like 'admin.one%');
select is(pg_temp.st('t7'), 'none', 'a Product Admin who is switched off is out at once');
select is(pg_temp.first('admin.one@test.invalid', 'Correct-Horse-9', pg_temp.pid(), 'x', '10.0.0.5'), 'no', 'and cannot sign in');
update public.platform_admins set is_active = true where user_id = (select user_id from who where email like 'admin.one%');
insert into app_auth.console_sessions (user_id, token_hash, step, created_at) select user_id, pg_temp.h('t8'), 'app', now() - interval '16 minutes' from who where email like 'admin.one%';
select is(pg_temp.st('t8'), 'none', 'a half-finished sign-in dies after 15 minutes');

-- ===========================================================================
-- 6. Backup codes and the fresh second step
-- ===========================================================================
delete from app_auth.console_failures;
select pg_temp.first('admin.one@test.invalid', 'Correct-Horse-9', pg_temp.pid(), 'b1');
select is(pg_temp.app_step('b1', null, 'b2', 'code-3') ->> 'outcome', 'ok', 'a backup code replaces the authenticator code');
select pg_temp.first('admin.one@test.invalid', 'Correct-Horse-9', pg_temp.pid(), 'b3');
select is(pg_temp.app_step('b3', null, 'b4', 'code-3') ->> 'outcome', 'no', 'each works once');
select is(pg_temp.log_count('console.backup_code.used'), 1, 'its use is in the log');
select is((select count(*)::int from app_auth.console_outbox where kind = 'backup_code'), 1, 'and the person is told by email');
select ok((select count(*) = 10 and bool_and(code_hash ~ '^[0-9a-f]{64}$') from app_auth.console_backup_codes), 'only hashes are kept');
select pg_temp.open_new('s1');
update app_auth.console_sessions set second_step_at = now() - interval '6 minutes' where token_hash = pg_temp.h('s1');
select is(pg_temp.a('session', 's1') ->> 'fresh', 'false', 'after 5 minutes the second step is no longer fresh');
select is(pg_temp.app_step('s1', 102, 'unused') ->> 'outcome', 'ok', 'a new authenticator code');
select is(pg_temp.a('session', 's1') ->> 'fresh', 'true', 'makes it fresh again');

-- ===========================================================================
-- 7. The lock: 5 failures in 10 minutes, per account and per address, 30 minutes, everyone told
-- ===========================================================================
delete from app_auth.console_failures; delete from app_auth.console_outbox;
select pg_temp.first('admin.one@test.invalid', 'wrong', pg_temp.pid(), 'x', ('10.1.0.' || n)::inet) from generate_series(1, 4) n;
select is((select count(*)::int from app_auth.console_locks), 0, '4 failures do not lock');
select pg_temp.first('admin.one@test.invalid', 'wrong', pg_temp.pid(), 'x', '10.1.0.5');
select is((select count(*)::int from app_auth.console_locks where scope = 'account' and locked_until - created_at = interval '30 minutes'), 1, 'the fifth, from any address, locks the account for 30 minutes');
select is(pg_temp.first('admin.one@test.invalid', 'Correct-Horse-9', pg_temp.pid(), 'x', '10.1.0.9'), 'no', 'the right details do not work during a lock');
select is(pg_temp.log_count('console.sign_in.locked'), 1, 'the lock is in the log');
create temp table locked_mail as select x from jsonb_array_elements(public.console_outbox('take', null, null)) x where x ->> 'kind' = 'lock';
select is((select string_agg(x ->> 'to', ',' order by x ->> 'to') from locked_mail), 'admin.one@test.invalid,admin.two@test.invalid', 'the lock email goes to every Product Admin, each their own');
select is((select public.console_outbox('sent', (x ->> 'id')::uuid, null) ->> 'outcome' from locked_mail where x ->> 'to' like 'admin.one%'), 'ok', 'one is sent');
update app_auth.console_outbox set taken_at = taken_at - interval '2 minutes';
select is((select string_agg(x ->> 'to', ',') from jsonb_array_elements(public.console_outbox('take', null, null)) x), 'admin.two@test.invalid', 'only the one that failed is tried again');
select pg_temp.pass('29 minutes');
select is(pg_temp.first('admin.one@test.invalid', 'Correct-Horse-9', pg_temp.pid(), 'x', '10.1.0.9'), 'no', 'still locked after 29 minutes');
select pg_temp.pass('2 minutes');
select is(pg_temp.first('admin.one@test.invalid', 'Correct-Horse-9', pg_temp.pid(), 'L1', '10.1.0.9'), 'ok', 'open again after 30');
-- Wrong Product IDs with unknown addresses lock the internet address.
select pg_temp.first('unknown' || n || '@test.invalid', 'x', pg_temp.h('wrong'), 'x', '10.2.0.1') from generate_series(1, 5) n;
select is((select count(*)::int from app_auth.console_locks where scope = 'ip' and locked_until > now()), 1, 'five wrong Product IDs with five unknown emails lock the internet address');
select is(pg_temp.first('admin.one@test.invalid', 'Correct-Horse-9', pg_temp.pid(), 'x', '10.2.0.1'), 'no', 'nobody signs in from it');
select is(pg_temp.first('admin.one@test.invalid', 'Correct-Horse-9', pg_temp.pid(), 'L2', '10.2.0.2'), 'ok', 'other addresses still work');
-- Failures spread over more than 10 minutes do not add up.
delete from app_auth.console_failures;
select pg_temp.first('admin.one@test.invalid', 'wrong', pg_temp.pid(), 'x', '10.3.0.1') from generate_series(1, 4);
select pg_temp.pass('11 minutes');
select pg_temp.first('admin.one@test.invalid', 'wrong', pg_temp.pid(), 'x', '10.3.0.1');
select is((select count(*)::int from app_auth.console_locks where locked_until > now() and scope = 'account'), 0, 'failures older than 10 minutes do not count');
-- Wrong second and third steps count too.
delete from app_auth.console_failures;
select pg_temp.app_step('L2', null, 'x', null, '10.3.0.2') from generate_series(1, 5);
select is((select count(*)::int from app_auth.console_locks where locked_until > now() and scope = 'account'), 1, 'five wrong authenticator codes lock too');
select is(pg_temp.st('L2'), 'none', 'and end the half-finished sign-in');

-- ===========================================================================
-- 8. Every try counts, and every failed try can be seen
-- ===========================================================================
create function pg_temp.clear() returns void language sql as $$ delete from app_auth.console_failures; delete from app_auth.console_locks; delete from app_auth.console_outbox; $$;
create function pg_temp.failed(p_ip inet) returns text language sql as $$
  select coalesce(string_agg((new_values ->> 'step') || case when new_values ->> 'during_lock' = 'true' then '*' else '' end || coalesce(' x' || (new_values ->> 'tries'), ''), ',' order by created_at), '')
  from public.platform_activity_log where action = 'console.sign_in.failed' and ip_address = p_ip $$;
-- An open session with a lock already standing: 5 wrong codes still end it.
select pg_temp.clear();
select pg_temp.open_new('w1');
insert into app_auth.console_locks (scope, key, locked_until) values ('account', pg_temp.h('admin.one@test.invalid'), now() + interval '30 minutes'), ('ip', '10.4.0.1', now() + interval '30 minutes');
select pg_temp.app_step('w1', null, 'x', null, '10.4.0.1') from generate_series(1, 4);
select is(pg_temp.st('w1'), 'open', 'four wrong codes for a change, with a lock already there: still open');
select is(pg_temp.app_step('w1', null, 'x', null, '10.4.0.1') ->> 'outcome', 'no', 'the fifth');
select is(pg_temp.st('w1'), 'none', 'ends the session, whatever locks exist');
select is(pg_temp.app_step('w1', 9001, 'x', null, '10.4.0.1') ->> 'outcome', 'no', 'and a right code after that opens nothing');
select is(pg_temp.failed('10.4.0.1'), 'second_step*,second_step*,second_step*,second_step*,second_step*', 'all five are in the log');
select is((select new_values ->> 'reason' from public.platform_activity_log where action = 'console.session.ended' order by created_at desc limit 1), 'wrong_codes', 'and so is the end of the session');
select is((select count(*)::int from app_auth.console_failures), 0, 'tries during a lock do not make the next lock longer');
select pg_temp.open_new('w2');
select pg_temp.app_step('w2', null, 'x', null, '10.4.0.1') from generate_series(1, 4);
select is(pg_temp.app_step('w2', 9002, 'x', null, '10.4.0.1') ->> 'outcome', 'ok', 'a right code within five tries is taken');
select pg_temp.app_step('w2', null, 'x', null, '10.4.0.1') from generate_series(1, 4);
select is(pg_temp.st('w2'), 'open', 'and starts the count again');
-- The first screen and half-finished sign-ins during a lock.
select pg_temp.first('admin.one@test.invalid', 'wrong', pg_temp.pid(), 'x', '10.4.0.2');
select pg_temp.first('admin.one@test.invalid', 'Correct-Horse-9', pg_temp.pid(), 'x', '10.4.0.2');
select is(pg_temp.failed('10.4.0.2'), 'first*,first*', 'tries on the first screen during a lock are in the log');
insert into app_auth.console_sessions (user_id, token_hash, step) select user_id, pg_temp.h('w3'), 'email' from who where email like 'admin.one%';
select is(pg_temp.a('email_code', 'w3', '{"code": "123456"}', '10.4.0.3') ->> 'outcome', 'no', 'a sign-in on its way stops at a lock');
select is(pg_temp.failed('10.4.0.3'), 'email_code*', 'and that try is in the log');
-- Tries the server refuses before the database sees them (more than 30 a minute) are counted, one line a minute.
select is(pg_temp.a('refused', null, '{"step": "first"}', '10.4.0.4') ->> 'outcome', 'ok', 'a try over the server''s own limit is counted') from generate_series(1, 3);
select is(pg_temp.a('refused', null, '{"step": "nonsense"}', '10.4.0.4') ->> 'outcome', 'no', 'only for a step that exists');
select public.console_outbox('take', null, null);
select is(pg_temp.failed('10.4.0.4'), '', 'not before the minute is over');
update app_auth.console_refusals set minute = minute - interval '1 minute';
select public.console_outbox('take', null, null);
select public.console_outbox('take', null, null);
select is(pg_temp.failed('10.4.0.4'), 'first x3', 'then once, with the number of tries');
-- One address and one unknown email: two locks, one email each.
select pg_temp.clear();
select pg_temp.first('nobody@test.invalid', 'x', pg_temp.h('wrong'), 'x', '10.4.0.5') from generate_series(1, 5);
select is((select count(*)::int from app_auth.console_locks), 2, 'the address and the email are both locked');
select is((select string_agg(x ->> 'to', ',' order by x ->> 'to') from jsonb_array_elements(public.console_outbox('take', null, null)) x), 'admin.one@test.invalid,admin.two@test.invalid', 'with one email for each Product Admin');
-- Emails that keep failing never hold up a new one.
select pg_temp.clear();
insert into app_auth.console_outbox (kind, user_id, tries, created_at) select 'lock', user_id, 9, now() - interval '1 hour' from who, generate_series(1, 15);
insert into app_auth.console_outbox (kind, user_id) select 'backup_code', user_id from who where email like 'admin.one%';
select is((select string_agg(x ->> 'kind', ',') from jsonb_array_elements(public.console_outbox('take', null, null)) x where x ->> 'kind' = 'backup_code'), 'backup_code', '30 failing emails wait behind the new one');
-- An IPv6 visitor owns a whole /64: it counts as one address. IPv4 written as IPv6 is the IPv4 address.
select pg_temp.clear();
select pg_temp.first('v6-' || n || '@test.invalid', 'x', pg_temp.h('wrong'), 'x', ('2001:db8:1:2:' || n || '::1')::inet) from generate_series(1, 5) n;
select is(pg_temp.first('admin.one@test.invalid', 'Correct-Horse-9', pg_temp.pid(), 'x', '2001:db8:1:2:ffff::9'), 'no', 'five failures from one IPv6 network lock that network');
select is(pg_temp.first('admin.one@test.invalid', 'Correct-Horse-9', pg_temp.pid(), 'v6', '2001:db8:1:3::9'), 'ok', 'and not the next one');
select is(app.console_net('::ffff:10.4.0.6'), '10.4.0.6', 'an IPv4 address written as IPv6 counts as itself');
-- New backup codes are switched on only within the 5 minutes, like every change.
select pg_temp.clear();
select pg_temp.open_new('bc');
select is(pg_temp.a('codes_new', 'bc', jsonb_build_object('codes', (select jsonb_agg(pg_temp.h('new-' || n)) from generate_series(1, 10) n))) ->> 'outcome', 'ok', 'new codes are made');
update app_auth.console_sessions set second_step_at = now() - interval '6 minutes' where token_hash = pg_temp.h('bc');
select is(pg_temp.a('codes_saved', 'bc') ->> 'outcome', 'second_step', 'after 5 minutes they need a fresh second step');
select is((select count(*)::int from app_auth.console_backup_codes where code_hash = pg_temp.h('new-1')), 0, 'and the old ones still work');
update app_auth.console_sessions set second_step_at = now() where token_hash = pg_temp.h('bc');
select is(pg_temp.a('codes_saved', 'bc') ->> 'outcome', 'ok', 'then they replace the old ones');
-- The old /platform page cannot touch a Product Admin.
insert into app_auth.sessions (session_id, user_id, kind, needs_code, code_verified_at) values ('5e000000-0000-4000-8000-0000000000aa', :super_admin, 'platform', true, now());
select is(public.platform_user_action('5e000000-0000-4000-8000-0000000000aa', '10.4.0.7', x.a, (select user_id from who where email like 'admin.two%'), '{"role": "support"}') ->> 'outcome', 'not_found', 'the old page: ' || x.a || ' does nothing to a Product Admin')
from (values ('set_role'), ('deactivate'), ('reactivate'), ('new_link')) x(a);
select is((select pa.is_active and pa.platform_role = 'super_admin' from public.platform_admins pa where user_id = (select user_id from who where email like 'admin.two%')), true, 'who stays as they were');

-- ===========================================================================
-- 9. Reset by the owner's reviewed change; nothing readable from outside
-- ===========================================================================
select pg_temp.open_new('r1');
select lives_ok($$ select app.console_reset_product_admin('admin.one@test.invalid') $$, 'a reviewed change resets a person who lost everything');
select is(pg_temp.st('r1'), 'none', 'all their open sessions end');
select is((select password_hash is null and totp_secret_enc is null from app_auth.console_accounts where email = 'admin.one@test.invalid')
          and not exists (select 1 from app_auth.console_backup_codes), true, 'the old password, authenticator and codes are gone');
select is_empty($$ select table_name from information_schema.role_table_grants where table_schema = 'app_auth' and table_name like 'console%'
                     and grantee in ('anon', 'authenticated', 'service_role', 'PUBLIC') $$, 'no app role reads any sign-in table of the console');
set local role authenticated;
select is(pg_temp.try($$ select public.console_auth('session', 'x', '1.1.1.1', 'x', '{}') $$), '42501', 'a signed-in company person cannot call the console''s door');
reset role;
select throws_ok($$ update public.platform_activity_log set action = 'a.b.c' $$, '42501', null, 'the activity log refuses change');
select throws_ok($$ delete from public.platform_activity_log $$, '42501', null, 'and refuses deletion');
select * from finish();
rollback;
