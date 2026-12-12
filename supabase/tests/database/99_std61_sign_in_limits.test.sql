-- Standard 6.1 §1.4 sign-in limits (DL-3100 to DL-3109, card TC-P61M11-01..03): a lock from wrong
-- tries opens by itself after 15 minutes; 5 wrong tries count only within 10 minutes; 3 codes per
-- person in 5 minutes with every kind of code counted together.
begin;
\ir _fixtures.psql

select plan(16);

select app.auth_store_password(sp.user_id, 'Right-pass-1') from public.staff_profiles sp where sp.user_id is not null;
create temp table hold (k text primary key, v jsonb);
update public.staff_profiles set email = username || '@test.invalid' where tenant_id = :tenant_a;

-- ---------------------------------------------------------------- 5 wrong tries lock for 15 minutes
select public.auth_password_sign_in('staff', 'demo.reception', 'wrong-' || g, ('10.20.0.' || g)::inet) from generate_series(1, 5) g;
select is((select status from public.staff_profiles where id = :a_reception), 'locked', 'five wrong passwords lock the account');
select ok((select locked_until between now() + interval '14 minutes' and now() + interval '16 minutes'
           from app_auth.sign_in_state where user_id = :a_reception), 'the lock opens by itself in 15 minutes');
select is(public.auth_password_sign_in('staff', 'demo.reception', 'Right-pass-1', '10.20.0.9') ->> 'outcome', 'refused',
  'the right password is refused while locked');
-- 15 minutes later
update app_auth.sign_in_state set locked_until = now() - interval '1 second' where user_id = :a_reception;
select is(public.auth_password_sign_in('staff', 'demo.reception', 'Right-pass-1', '10.20.0.10') ->> 'outcome', 'ok',
  'after 15 minutes the right password signs in');
select is((select status from public.staff_profiles where id = :a_reception), 'active', 'and the account is Active again');
select is((select failed_password_count from app_auth.sign_in_state where user_id = :a_reception), 0, 'the run of wrong tries starts again');
select is((select count(*)::int from public.activity_log where tenant_id = :tenant_a and action = 'access.staff.unlocked_automatically'
           and record_id = :a_reception), 1, 'the activity log says it opened by itself');

-- An expired lock also opens for an email-code sign-in.
select public.auth_password_sign_in('staff', 'demo.cashier', 'wrong-' || g, ('10.21.0.' || g)::inet) from generate_series(1, 5) g;
update app_auth.sign_in_state set locked_until = now() - interval '1 second' where user_id = :a_cashier;
select ok(public.auth_begin_code_sign_in('demo.cashier', '10.21.0.9') ? 'code', 'after 15 minutes an email code is sent again');

-- A manager's Unblock clears the timer.
select public.auth_password_sign_in('staff', 'demo.verifier', 'wrong-' || g, ('10.22.0.' || g)::inet) from generate_series(1, 5) g;
select pg_temp.login_as(:a_owner);
select public.access_unblock(:a_verifier);
reset role;
select is((select locked_until from app_auth.sign_in_state where user_id = :a_verifier), null, 'Unblock clears the 15-minute timer');

-- ---------------------------------------------------------------- 5 within 10 minutes
select public.auth_password_sign_in('staff', 'demo.field1', 'wrong-' || g, ('10.23.0.' || g)::inet) from generate_series(1, 4) g;
update app_auth.sign_in_state set last_failed_at = now() - interval '11 minutes' where user_id = :a_field1;
select public.auth_password_sign_in('staff', 'demo.field1', 'wrong-9', '10.23.0.9');
select is((select status from public.staff_profiles where id = :a_field1), 'active',
  'four old wrong tries and one new one do not lock (only 10 minutes count)');
select is((select failed_password_count from app_auth.sign_in_state where user_id = :a_field1), 1, 'the count starts again at one');
select is(public.auth_password_sign_in('staff', 'demo.field1', 'Right-pass-1', '10.23.0.10') ->> 'outcome', 'ok',
  'and the right password still works');

-- ---------------------------------------------------------------- super admins
insert into app_auth.platform_logins (user_id, username, email) values (:super_admin, 'test.admin', 'test.admin@test.invalid');
select app.auth_store_password(:super_admin, 'Right-pass-1');
select public.auth_password_sign_in('platform', 'test.admin', 'wrong-' || g, ('10.24.0.' || g)::inet) from generate_series(1, 5) g;
update app_auth.sign_in_state set locked_until = now() - interval '1 second' where user_id = :super_admin
  and exists (select 1 from app_auth.platform_logins where user_id = :super_admin and locked_at is not null);
select is(public.auth_password_sign_in('platform', 'test.admin', 'Right-pass-1', '10.24.0.9') ->> 'outcome', 'ok',
  'a locked super admin also opens again after 15 minutes');

-- ---------------------------------------------------------------- 3 codes, every kind together
insert into app_auth.role_two_factor (role_id, tenant_id, mode, methods, remember_days) select r.id, r.tenant_id, 'mandatory', array['email'], 0 from public.roles r where r.tenant_id = :tenant_a on conflict (role_id) do update set mode = 'mandatory', methods = array['email'], remember_days = 0; -- every role: password then email code (DL-3120)
select ok(public.auth_start_session('staff', :a_field2, gen_random_uuid(), '10.25.0.1', 'Test', false, null, null, true) ? 'code', 'code 1 after a password');
select ok(public.auth_start_session('staff', :a_field2, gen_random_uuid(), '10.25.0.2', 'Test', false, null, null, true) ? 'code', 'code 2 after a password');
delete from app_auth.role_two_factor where tenant_id = :tenant_a; -- two-factor off again
insert into hold values ('third', public.auth_begin_code_sign_in('demo.field2', '10.25.0.3'));
select ok((select v ? 'code' from hold where k = 'third') and not (public.auth_begin_code_sign_in('demo.field2', '10.25.0.4') ? 'code'),
  'an email-code sign-in counts with the codes after a password: the third goes out, a fourth does not');

select * from finish();
rollback;
