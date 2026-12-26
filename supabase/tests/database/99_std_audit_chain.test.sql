-- Standard 6.1 section 10 (thread E): sign-out and failed sign-in in the activity log (10.1), the
-- hash chain and its daily check (10.2). DL-3500..DL-3509, cards TC-P10M10-01..03.
-- Covers: a wrong password, a wrong code, too many code tries and a sign-out each write one row
-- about the person; a sign-in itself still writes its row; nothing for platform sessions or AI
-- links; the chain seals old rows in time order, links each to the one before and never touches
-- the log rows; recent rows wait 15 minutes; the check passes on an untouched chain and names the
-- first bad link when a row was changed behind the guard; chain and check tables are append-only
-- and unreadable by users; the status function shows only my company's result and only to people
-- who may read the log.
begin;
\ir _fixtures.psql

select plan(50);

select app.auth_store_password(sp.user_id, 'Right-pass-1') from public.staff_profiles sp where sp.user_id is not null;

create function pg_temp.rows_of(p_staff uuid, p_action text) returns bigint
language sql as $$
  select count(*) from public.activity_log l
  where l.record_type = 'staff_profiles' and l.record_id = p_staff and l.action = p_action $$;

create temp table u as
select (select username from public.staff_profiles where id = :a_reception) as reception,
       (select username from public.staff_profiles where id = :a_cashier) as cashier;

-- ===========================================================================
-- 1. Sign-in events (10.1)
-- ===========================================================================

select is(public.auth_password_sign_in('staff', (select reception from u), 'Wrong-pass-1', '10.9.9.1') ->> 'outcome',
          'refused', 'a wrong password is refused');
select is(pg_temp.rows_of(:a_reception, 'access.sign_in.failed'), 1::bigint, 'a wrong password writes one failed sign-in row');
select is((select new_values ->> 'failures_in_a_row' from public.activity_log
           where record_id = :a_reception and action = 'access.sign_in.failed' order by created_at desc limit 1),
          '1', 'the row says how many failures in a row');
select is((select tenant_id from public.activity_log
           where record_id = :a_reception and action = 'access.sign_in.failed' limit 1),
          :tenant_a::uuid, 'the row is in the person''s company');
select is((select created_by from public.activity_log
           where record_id = :a_reception and action = 'access.sign_in.failed' limit 1),
          :a_reception::uuid, 'signed out, the actor is the person the row is about');
select is((select actor_display_name from public.activity_log
           where record_id = :a_reception and action = 'access.sign_in.failed' limit 1),
          (select full_name from public.staff_profiles where id = :a_reception), 'with their name kept');

select is(public.auth_password_sign_in('staff', (select reception from u), 'Wrong-pass-2', '10.9.9.1') ->> 'outcome',
          'refused', 'a second wrong password');
select is(pg_temp.rows_of(:a_reception, 'access.sign_in.failed'), 2::bigint, 'one row per failure');

select is(public.auth_password_sign_in('staff', (select reception from u), 'Right-pass-1', '10.9.9.1') ->> 'outcome',
          'ok', 'the right password signs in');
select public.auth_start_session('staff', :a_reception, gen_random_uuid(), '10.9.9.1', 'Chrome on Mac', false);
select is(pg_temp.rows_of(:a_reception, 'access.sign_in.succeeded'), 1::bigint, 'a sign-in still writes its row');
select is(pg_temp.rows_of(:a_reception, 'access.sign_in.failed'), 2::bigint,
          'clearing the failure count after a good sign-in writes no failed row');

-- Sign out (the person presses Sign out).
select pg_temp.login_as(:a_cashier);
update app_auth.sessions set device_label = 'Safari on iPhone'
where session_id = (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
select public.my_session_end('signed_out');
select is(pg_temp.rows_of(:a_cashier, 'access.sign_in.signed_out'), 1::bigint, 'a sign-out writes one row');
select is((select new_values from public.activity_log where record_id = :a_cashier and action = 'access.sign_in.signed_out'),
          '{"reason": "signed_out", "device": "Safari on iPhone"}'::jsonb, 'with the reason and the device');

-- An Owner ends someone's sessions: the Owner is the actor.
select pg_temp.login_as(:a_cashier);
select pg_temp.login_as(:a_owner);
select app.auth_revoke_sessions(:a_cashier, 'signed_out_everywhere', null);
select is((select created_by from public.activity_log
           where record_id = :a_cashier and action = 'access.sign_in.signed_out'
             and new_values ->> 'reason' = 'signed_out_everywhere' limit 1),
          :a_owner::uuid, 'when the Owner ends someone''s sessions, the Owner is the actor');

-- A session still waiting for its email code that ends for too many wrong codes = failed sign-in.
insert into app_auth.sessions (session_id, user_id, kind, tenant_id, staff_id, needs_code)
values ('aa000000-0000-4000-8000-0000000000e1', :a_manager, 'staff', :tenant_a, :a_manager, true);
update app_auth.sessions set revoked_at = now(), revoked_reason = 'too_many_code_tries'
where session_id = 'aa000000-0000-4000-8000-0000000000e1';
select is((select new_values ->> 'reason' from public.activity_log where record_id = :a_manager and action = 'access.sign_in.failed'),
          'too_many_code_tries', 'an unfinished sign-in ended by wrong codes is a failed sign-in');
select is(pg_temp.rows_of(:a_manager, 'access.sign_in.signed_out'), 0::bigint, '...and not a sign-out');

-- A wrong first-sign-in code for an invited person with no account yet.
insert into app_auth.sign_in_codes (id, staff_id, code_hash, expires_at, login_email)
values ('aa000000-0000-4000-8000-0000000000c1', :a_field1, 'x', now() + interval '5 minutes', 'field1@test.invalid');
update app_auth.sign_in_codes set tries = tries + 1 where id = 'aa000000-0000-4000-8000-0000000000c1';
select is((select new_values ->> 'reason' from public.activity_log where record_id = :a_field1 and action = 'access.sign_in.failed'),
          'wrong_code', 'a wrong first-sign-in code is a failed sign-in');

-- Platform sessions and AI links write nothing here.
select pg_temp.login_as(:super_admin);
reset role;
select is((select count(*) from public.activity_log where action like 'access.sign_in.%' and actor_user_id = :super_admin),
          0::bigint, 'no rows for the platform team''s own sign-ins');

-- ===========================================================================
-- 2. Hash chain (10.2)
-- ===========================================================================

select app.run_activity_chain_seal(100000, now() + interval '1 hour');
select is((select count(*) from public.activity_log_chain), (select count(*) from public.activity_log),
          'every row older than 15 minutes is in the chain');
select is((select count(*) from public.activity_log_chain c where c.tenant_id = :tenant_a),
          (select max(seq) from public.activity_log_chain c where c.tenant_id = :tenant_a),
          'links are numbered 1, 2, 3 ... per company');
select is((select prev_hash from public.activity_log_chain where tenant_id = :tenant_a and seq = 1), repeat('0', 64),
          'the first link starts from zeros');
select ok((select bool_and(c.prev_hash = p.chain_hash) from public.activity_log_chain c
           join public.activity_log_chain p on p.tenant_id = c.tenant_id and p.seq = c.seq - 1),
          'every link carries the one before');
select ok((select bool_and(l1.created_at <= l2.created_at)
           from public.activity_log_chain c1
           join public.activity_log_chain c2 on c2.tenant_id = c1.tenant_id and c2.seq = c1.seq + 1
           join public.activity_log l1 on l1.id = c1.log_id join public.activity_log l2 on l2.id = c2.log_id),
          'links follow time order');

-- New rows wait 15 minutes.
insert into public.activity_log (tenant_id, created_at, actor_kind, action, record_type)
values (:tenant_a, now() + interval '2 hours', 'system', 'access.test_entry.created', 'staff_profiles');
select is(app.run_activity_chain_seal(100000, now() + interval '2 hours 10 minutes'), 0,
          'a row younger than 15 minutes is not sealed yet');
select is(app.run_activity_chain_seal(100000, now() + interval '2 hours 16 minutes'), 1, 'it is sealed on a later run');

select ok((app.activity_chain_check_tenant(:tenant_a)).is_ok, 'the check passes on an untouched chain');

-- A slow save: its row carries an earlier time than the newest sealed one. It is sealed at the next
-- run and never counts as tampering (DL-5242).
insert into public.activity_log (tenant_id, created_at, actor_kind, action, record_type)
values (:tenant_a, now() + interval '1 hour', 'system', 'access.test_entry.finished_late', 'staff_profiles');
select ok((app.activity_chain_check_tenant(:tenant_a)).is_ok, 'a row that a slow save finished late is not taken for tampering');
select is(app.run_activity_chain_seal(100000, now() + interval '2 hours 20 minutes'), 1, 'and it is sealed at the next run');
select is((select l.action from public.activity_log_chain c join public.activity_log l on l.id = c.log_id
           where c.tenant_id = :tenant_a order by c.seq desc limit 1), 'access.test_entry.finished_late',
          'as the newest link, after the rows sealed before it');

-- A row put in days late is reported once, written down, then sealed.
insert into public.activity_log (tenant_id, created_at, actor_kind, action, record_type)
values (:tenant_a, now() - interval '30 days', 'system', 'access.test_entry.back_dated', 'staff_profiles');
select is(app.run_activity_chain_seal(100000, now() + interval '2 hours 20 minutes'), 0,
          'a row dated days back is not sealed quietly');
select is(app.run_activity_chain_check(), 1, 'the daily run reports it');
select is((select k.problem from public.activity_log_chain_checks k where k.tenant_id = :tenant_a order by k.created_at desc limit 1),
          'row_not_in_chain', 'as a row outside the chain');
select is(app.run_activity_chain_check(), 0, 'once: from then on it is in the chain and guarded like the rest');

-- The fingerprint covers every stored column, so no part of a row can be changed unseen (DL-5242).
select is((select string_agg(a.attname, ', ' order by a.attnum) from pg_attribute a
           where a.attrelid = 'public.activity_log'::regclass and a.attnum > 0 and not a.attisdropped and a.attgenerated = ''
             and (select p.prosrc from pg_proc p where p.oid = 'app.activity_row_hash(public.activity_log)'::regprocedure)
                 !~ ('\ml\.' || a.attname || '\M')),
          null, 'every column of the log is in the fingerprint: add a new column AFTER the list in app.activity_row_hash, only when it is not empty (its comment shows how), so sealed rows keep theirs');
-- The fingerprint of a sealed row must never change by itself: a fixed row, a fixed answer.
select is(app.activity_row_hash(jsonb_populate_record(null::public.activity_log, jsonb_build_object(
            'id', '0a000000-0000-4000-8000-0000000000aa', 'tenant_id', '0a000000-0000-4000-8000-0000000000bb',
            'created_at', '2026-12-26T00:00:00+00:00', 'actor_kind', 'system', 'action', 'access.test_entry.fixed',
            'record_type', 'staff_profiles', 'new_values', jsonb_build_object('x', 1)))),
          'dfb40aae0caa85d0db70957a80f4a31b8bdf6d685d2431d70927e2ccfac539f3', 'the fingerprint of a row that is already sealed stays the same: never change the list itself');
select isnt((select app.activity_row_hash(jsonb_populate_record(l, '{"ai_app": "Changed"}')) from public.activity_log l where l.tenant_id = :tenant_a limit 1),
            (select app.activity_row_hash(l) from public.activity_log l where l.tenant_id = :tenant_a limit 1),
            'changing which AI app acted changes the fingerprint');
select ok(not has_table_privilege('service_role', 'public.activity_log_chain', 'insert, update, delete, truncate')
          and not has_table_privilege('service_role', 'public.activity_log_chain_checks', 'insert, update, delete, truncate'),
          'the server key cannot write the chain or its results');

-- Append-only and unreadable.
select throws_ok($$ update public.activity_log_chain set row_hash = repeat('a', 64) where seq = 1 $$, '42501',
                 null, 'a link cannot be changed');
select throws_ok($$ delete from public.activity_log_chain where seq = 1 $$, '42501', null, 'a link cannot be removed');
select throws_ok($$ delete from public.activity_log_chain_checks $$, '42501', null, 'a check result cannot be removed');
select pg_temp.login_as(:a_field1);
set local role authenticated;
select is((select count(*) from public.activity_log_chain), 0::bigint, 'people without the log right read no links');
reset role;

-- Tampering behind the guard (as someone with full database access) is found.
create temp table saved_row as select l.id, l.new_values from public.activity_log l
where l.id = (select log_id from public.activity_log_chain where tenant_id = :tenant_a and seq = 3);
alter table public.activity_log disable trigger activity_log_refuse_update;
update public.activity_log set new_values = '{"x": 2}'
where id = (select log_id from public.activity_log_chain where tenant_id = :tenant_a and seq = 3);
-- (row 3, not the fixture's first row)
alter table public.activity_log enable trigger activity_log_refuse_update;
select is((select row(k.is_ok, k.first_bad_seq, k.problem)::text from app.activity_chain_check_tenant(:tenant_a) k),
          '(f,3,row_changed)', 'a changed row is found, with the first bad link');
select is(app.run_activity_chain_check(), 1, 'the daily run reports one company with a broken chain');
select is((select row(f.part, f.error_code)::text from app.job_failures f where f.job = 'homedesk-activity-chain-check' and f.about_company = :tenant_a
             and f.error_code = 'row_changed'),
  '(tampered,row_changed)', 'and it is written down for the owner''s alert (DL-5220)');
select is((select count(*) from public.activity_log where tenant_id = :tenant_a and action = 'access.activity_log.chain_check_failed'
             and new_values ->> 'problem' = 'row_changed'),
          1::bigint, 'and writes it into that company''s activity log');

-- Links cut off the end are noticed, also when they were made again from changed rows (DL-5242).
alter table public.activity_log disable trigger activity_log_refuse_update;
update public.activity_log l set new_values = o.new_values from saved_row o where l.id = o.id;
alter table public.activity_log enable trigger activity_log_refuse_update;
select ok((app.activity_chain_check_tenant(:tenant_a)).is_ok, 'with the row put back as it was, the check passes');
create temp table head as select max(seq) as seq from public.activity_log_chain where tenant_id = :tenant_a;
alter table public.activity_log_chain disable trigger activity_log_chain_refuse_update;
delete from public.activity_log_chain c using head h where c.tenant_id = :tenant_a and c.seq > h.seq - 2;
alter table public.activity_log_chain enable trigger activity_log_chain_refuse_update;
select is((select row(k.is_ok, k.first_bad_seq, k.problem)::text from app.activity_chain_check_tenant(:tenant_a) k),
          format('(f,%s,links_removed)', (select seq from head)), 'the newest links removed: found');
alter table public.activity_log disable trigger activity_log_refuse_update;
update public.activity_log set new_values = '{"x": 3}' where id = (
  select l.id from public.activity_log l where l.tenant_id = :tenant_a
    and not exists (select 1 from public.activity_log_chain c where c.log_id = l.id) order by l.created_at limit 1);
alter table public.activity_log enable trigger activity_log_refuse_update;
select ok(app.run_activity_chain_seal(100000, now() + interval '3 hours', null) >= 2, 'the links are made again, over a changed row');
select is((select row(k.is_ok, k.problem)::text from app.activity_chain_check_tenant(:tenant_a) k), '(f,links_removed)',
          'and the check still tells, every night from then on');

-- Status: my company only, only with the log right.
select pg_temp.login_as(:a_owner);
set local role authenticated;
select is((select is_ok from public.activity_chain_status()), false, 'the Owner sees the latest check of their company');
reset role;

select * from finish();
rollback;
