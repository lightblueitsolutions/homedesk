-- Standard 8.1 §7.2 and §5.7 "Set-up counter" (DL-5873, card TC-P22M13-31): the state of each person's two-step
-- sign-in in the staff list, and how many people of a role have set it up.
begin;
\ir _fixtures.psql

select plan(29);

-- What the staff list of this person says about somebody, or null when they are not in it.
create function pg_temp.state(p_reader uuid, p_whom uuid) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_reader);
  perform set_config('role', 'authenticated', true);
  v := public.staff_two_factor_states(true) ->> p_whom::text;
  reset role;
  return v;
end;
$$;
create function pg_temp.role_of(p_user uuid) returns uuid language sql as $$ select role_id from public.staff_profiles where user_id = p_user $$;
create function pg_temp.set_role(p_user uuid, p_mode text, p_from timestamptz default null) returns void language sql as $$
  insert into app_auth.role_two_factor (role_id, tenant_id, mode, methods, remember_days, self_off, mandatory_from)
  select role_id, tenant_id, p_mode, array['app', 'email'], 0, false, p_from from public.staff_profiles where user_id = p_user
  on conflict (role_id) do update set mode = excluded.mode, mandatory_from = excluded.mandatory_from;
$$;
create function pg_temp.app_for(p_user uuid) returns void language sql as $$
  insert into app_auth.totp (user_id, secret_enc, last_step) values (p_user, 'v1.aaaaaaaaaaaaaaaa.bbbbbbbbbbbbbbbbbbbbbbbb', 1) $$;
create function pg_temp.counts(p_reader uuid, p_user uuid, p_email_ready boolean default true) returns text
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_reader);
  perform set_config('role', 'authenticated', true);
  v := public.access_role_two_factor(pg_temp.role_of(p_user), p_email_ready);
  reset role;
  return (v ->> 'people_ready') || ' of ' || (v ->> 'people');
end;
$$;

insert into app_auth.sign_in_state (user_id, last_signed_in_at) values (:a_reception, now() - interval '1 day')
on conflict (user_id) do update set last_signed_in_at = excluded.last_signed_in_at;
select is(pg_temp.state(:a_owner, :a_reception), 'not_required', 'a role with two-step sign-in off: not required');
select pg_temp.set_role(:a_reception, 'optional');
select is(pg_temp.state(:a_owner, :a_reception), 'not_required', 'Optional and not switched on for the person: not required');
select pg_temp.app_for(:a_reception);
select is(pg_temp.state(:a_owner, :a_reception), 'not_required', 'also with an app set up: it is not asked');
insert into app_auth.staff_two_factor (staff_id, tenant_id, is_on, is_locked) values (:a_reception, :tenant_a, true, false);
select is(pg_temp.state(:a_owner, :a_reception), 'set_up', 'switched on and with an app: set up');
delete from app_auth.totp where user_id = :a_reception;
select is(pg_temp.state(:a_owner, :a_reception), 'not_set_up', 'switched on without one: not set up');

select pg_temp.set_role(:a_reception, 'mandatory', now() + interval '3 days');
delete from app_auth.staff_two_factor;
select is(pg_temp.state(:a_owner, :a_reception), 'not_set_up', 'Mandatory in three days: not set up yet');
select pg_temp.set_role(:a_reception, 'mandatory', now() - interval '1 minute');
select is(pg_temp.state(:a_owner, :a_reception), 'overdue', 'the days are over: overdue');
select pg_temp.set_role(:a_reception, 'mandatory');
select is(pg_temp.state(:a_owner, :a_reception), 'overdue', 'also when it was in force from the start');
select pg_temp.app_for(:a_reception);
select is(pg_temp.state(:a_owner, :a_reception), 'set_up', 'with an app it is set up');

-- an email code counts as set up once one was used at the present address
delete from app_auth.totp where user_id = :a_reception;
update public.staff_profiles set email = 'reception@test.invalid' where id = :a_reception;
select public.auth_provision_password(:a_reception, 'Old-pass-61');
select is(pg_temp.state(:a_owner, :a_reception), 'overdue', 'an email address alone is not set up');
update app_auth.sign_in_state set email_changed_at = now() - interval '2 days' where user_id = :a_reception;
insert into app_auth.sign_in_codes (user_id, code_hash, expires_at, used_at) values (:a_reception, 'x', now(), now());
select is(pg_temp.state(:a_owner, :a_reception), 'set_up', 'a code used there is');

-- people who cannot sign in, or have not yet
select pg_temp.set_role(:a_cashier, 'mandatory');
update public.staff_profiles set status = 'disabled', disabled_at = now() where id = :a_cashier;
select is(pg_temp.state(:a_owner, :a_cashier), 'not_required', 'a deactivated person owes nothing');
select pg_temp.set_role(:a_verifier, 'mandatory');
insert into public.staff_profiles (id, tenant_id, full_name, username, mobile, role_id)
values ('d1c00000-0000-4000-8000-0000000000aa', :tenant_a, 'New Person', 'new.person61', '+919000061061', pg_temp.role_of(:a_verifier));
select is(pg_temp.state(:a_owner, 'd1c00000-0000-4000-8000-0000000000aa'), 'not_set_up', 'who has not signed in yet is not late');
select is(pg_temp.state(:a_owner, :a_verifier), 'not_set_up', 'nor is somebody whose sign-in was made for them and never used');
insert into app_auth.sign_in_state (user_id, last_signed_in_at) values (:a_verifier, now())
on conflict (user_id) do update set last_signed_in_at = excluded.last_signed_in_at;
select is(pg_temp.state(:a_owner, :a_verifier), 'overdue', 'after the first sign-in they are');

-- who reads it
select is(pg_temp.state(:a_manager, :a_reception), 'set_up', 'a manager reads it for the people whom they see');
select is(pg_temp.state(:a_manager, :a_owner), null, 'but not for a Super Admin, whom they do not manage');
select isnt(pg_temp.state(:a_owner, :a_owner), null, 'which a Super Admin does');
select is(pg_temp.state(:a_reception, :a_cashier), null, 'nobody without the right to manage staff');
select is(pg_temp.state(:b_owner, :a_reception), null, 'nor another company');
select is(pg_temp.state(:a_owner, :b_owner), null, 'in either direction');
select ok(not has_function_privilege('anon', 'public.staff_two_factor_states(boolean)', 'execute'), 'nor anybody who is not signed in');
update public.staff_branches set is_active = false where staff_id = :a_reception;
update public.staff_profiles set created_by = null where id = :a_reception;
select is(pg_temp.state(:a_manager, :a_reception), null, 'nor a manager for a person of a location that they do not see');

-- the counter of a role
select is(pg_temp.counts(:a_owner, :a_reception), '1 of 1', 'the role page counts who has set it up');
select is(pg_temp.counts(:a_owner, :a_reception, false), '0 of 1', 'an email code counts only while HomeDesk can send one, as in the staff list');
select is(pg_temp.counts(:a_owner, :a_verifier), '0 of 2', 'and all its people, also who has not signed in yet');
select is(pg_temp.counts(:a_owner, :a_cashier), '0 of 0', 'but no deactivated person');
select is(pg_temp.counts(:a_manager, :a_verifier), null, 'for the Super Admin only');
select is(pg_temp.counts(:b_owner, :a_verifier), null, 'of this company');

select * from finish();
rollback;
