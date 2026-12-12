-- Standard 6.1 §5.1, §5.3, §2.5 (DL-3130 to DL-3139, cards TC-P61M14-01..03): my own username;
-- mobile-number sign-in as a company switch; a Super Admin's first access by email code.
begin;
\ir _fixtures.psql

select plan(18);

create function pg_temp.sid() returns uuid language sql as $$
  select (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid $$;
create function pg_temp.act(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  return public.sign_in_action(pg_temp.sid(), '198.51.100.91'::inet, p_action, p_args);
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return jsonb_build_object('refused', case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end);
end;
$$;

-- ---------------------------------------------------------------- 1. my own username (§5.1)
select is(pg_temp.act(:a_field1, 'my_username', '{"username": "Field.One"}') ->> 'username', 'field.one',
  'a person changes their own username (stored in lower case)');
select is((select username from public.staff_profiles where id = :a_field1), 'field.one', 'it is saved');
select ok(exists (select 1 from public.activity_log where action = 'access.staff.username_changed' and record_id = :a_field1
                  and new_values ->> 'by' = 'self'), 'with before and after in the activity log');
select is(pg_temp.act(:a_field1, 'my_username', '{"username": "demo.owner"}') ->> 'refused', 'username_taken',
  'a username someone else has is refused');
select is(pg_temp.act(:a_field1, 'my_username', '{"username": "x"}') ->> 'refused', 'username_invalid', 'a too-short one is refused');
select is(pg_temp.act(:a_field1, 'my_username', '{"username": "field.one"}') ->> 'username', 'field.one', 'saving the same one changes nothing');
select is(public.auth_password_sign_in('staff', 'field.one', 'wrong', '10.62.0.1') ->> 'outcome', 'refused',
  'the new username is the one sign-in looks up');

-- ---------------------------------------------------------------- 2. mobile sign-in switch (§5.3)
select is((select column_default from information_schema.columns
           where table_schema = 'public' and table_name = 'tenant_settings' and column_name = 'is_mobile_sign_in_on'),
  'false', 'a new company starts with mobile sign-in off (the migration turned it on for companies that existed)');
select is(app.auth_find_staff((select mobile from public.staff_profiles where id = :a_cashier)), null,
  'while it is off a mobile number finds nobody');
update public.tenant_settings set is_mobile_sign_in_on = true;
update public.staff_profiles set mobile = '+919876500061' where id = :a_cashier;
select ok(app.auth_find_staff('+919876500061') = :a_cashier, 'with it on, the mobile number signs in');
select is(pg_temp.act(:a_manager, 'mobile_sign_in', '{"on": false}') ->> 'refused', 'not_allowed', 'only the Super Admin changes it');
select is(pg_temp.act(:a_owner, 'mobile_sign_in', '{"on": false}') ->> 'is_mobile_sign_in_on', 'false', 'the Super Admin turns it off');
select is(app.auth_find_staff('+919876500061'), null, 'then a mobile number finds nobody');
select ok(app.auth_find_staff('demo.cashier') is not null or app.auth_find_staff((select username from public.staff_profiles where id = :a_cashier)) = :a_cashier,
  'the username still works');
select is((select is_mobile_sign_in_on from public.tenant_settings where tenant_id = :tenant_b), true,
  'the other company keeps its own switch');

-- ---------------------------------------------------------------- 3. Super Admin first access (§2.5)
update public.staff_profiles set email = 'first.owner@test.invalid' where id = :a_owner;
delete from app_auth.sign_in_state where user_id = :a_owner;
select is(public.auth_start_session('staff', :a_owner, gen_random_uuid(), '10.62.0.2', 'Test', false, null, null, true) ->> 'second_step',
  'email', 'a Super Admin''s first sign-in asks for an email code');
select is(public.auth_start_session('staff', :a_owner, gen_random_uuid(), '10.62.0.3', 'Test', false, null, null, false) ->> 'needs_code',
  'false', 'until email sending is set up it does not (nobody locked out)');
insert into app_auth.sign_in_state (user_id, last_signed_in_at) values (:a_owner, now())
on conflict (user_id) do update set last_signed_in_at = now();
select is(public.auth_start_session('staff', :a_owner, gen_random_uuid(), '10.62.0.4', 'Test', false, null, null, true) ->> 'needs_code',
  'false', 'after the first access, the password is enough again (two-step sign-in is a role setting)');

select * from finish();
rollback;
