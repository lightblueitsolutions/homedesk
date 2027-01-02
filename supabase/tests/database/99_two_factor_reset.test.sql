-- Standard 8.1 §5.7 "Recovery", §6.1 and §22.6 (DL-5870, card TC-P22M13-28): who resets the two-step
-- sign-in of somebody who lost their phone, what is asked first, and what ends with it.
begin;
\ir _fixtures.psql

select plan(25);

create function pg_temp.act(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  return public.sign_in_action((current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid,
                               '198.51.100.81'::inet, p_action, p_args);
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return jsonb_build_object('refused', case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end);
end;
$$;
create function pg_temp.reset(p_by uuid, p_whom uuid, p_checked boolean default true) returns text
language sql as $$
  select coalesce(r ->> 'refused', r ->> 'reset')
  from pg_temp.act(p_by, 'reset_two_factor', jsonb_build_object('staff_id', p_whom, 'identity_checked', p_checked)) r
$$;
-- The state of somebody who has everything, and an AI app connected while no browser is signed in.
create function pg_temp.set_up(p_user uuid) returns void language sql as $$
  insert into app_auth.totp (user_id, secret_enc, last_step) values (p_user, 'v1.aaaaaaaaaaaaaaaa.bbbbbbbbbbbbbbbbbbbbbbbb', 1)
  on conflict (user_id) do nothing;
  update app_auth.sessions set revoked_at = now(), revoked_reason = 'idle' where user_id = p_user and revoked_at is null;
  insert into app_auth.ai_connections (tenant_id, staff_id, user_id, client_id, client_name)
  select sp.tenant_id, sp.id, p_user, gen_random_uuid(), 'Test AI' from public.staff_profiles sp where sp.user_id = p_user;
$$;
create function pg_temp.has_app(p_user uuid) returns boolean language sql as $$
  select exists (select 1 from app_auth.totp where user_id = p_user) $$;
\set manager_role '(select role_id from public.staff_profiles where id = ''d1c00000-0000-4000-8000-000000000002'')'

-- ---------------------------------------------------------------- 1. the question about who the person is
select pg_temp.set_up(:a_reception);
select is(pg_temp.act(:a_owner, 'reset_two_factor', jsonb_build_object('staff_id', :a_reception)) ->> 'refused', 'identity_first',
  'no reset before the Super Admin says that they checked who is asking');
select is(pg_temp.reset(:a_owner, :a_reception, false), 'identity_first', 'nor when they say that they did not');
select is(pg_temp.act(:a_owner, 'reset_two_factor', jsonb_build_object('staff_id', :a_reception, 'identity_checked', 'perhaps')) ->> 'refused',
  'identity_first', 'nor with an answer that is neither');
select ok(pg_temp.has_app(:a_reception), 'and the authenticator app is still there');
select is(pg_temp.reset(:a_owner, :a_reception), 'true', 'with it, the reset goes through');
select ok(not pg_temp.has_app(:a_reception), 'and the app is removed');
select is((select new_values ->> 'identity_checked' from public.activity_log
           where action = 'access.two_factor.reset' and record_id = :a_reception), 'true',
  'the Audit Trail says that it was confirmed');

-- ---------------------------------------------------------------- 2. what ends with it
select is((select array_agg(distinct ended_reason) from app_auth.ai_connections where user_id = :a_reception), array['two_factor_reset'],
  'their connected AI app ends, also when no browser is signed in, and says why');
select is((select ended_by from app_auth.ai_connections where user_id = :a_reception), :a_owner::uuid, 'by whom is kept');
select pg_temp.set_up(:a_reception);
select pg_temp.login_as(:a_reception);
select pg_temp.reset(:a_owner, :a_reception);
select is((select count(*)::int from app_auth.sessions where user_id = :a_reception and revoked_at is null), 0, 'every device is signed out');
select is((select array_agg(distinct ended_reason) from app_auth.ai_connections where user_id = :a_reception), array['two_factor_reset'],
  'and the reason of the AI app stays the reset');

-- ---------------------------------------------------------------- 3. the right "Reset two-step sign-in"
select pg_temp.set_up(:a_reception);
select is(pg_temp.reset(:a_manager, :a_reception), 'not_allowed', 'a manager without the right cannot');
insert into public.role_permissions (tenant_id, role_id, permission_key, is_granted, scope)
select :tenant_a, :manager_role, 'access.reset_two_factor', true, 'full'
on conflict (role_id, permission_key) do update set is_granted = true, scope = 'full';
select is(pg_temp.reset(:a_manager, :a_reception, false), 'identity_first', 'with the right they are asked the same question');
select is(pg_temp.reset(:a_manager, :a_reception), 'true', 'and reset a person whom they manage');
select is((select count(*)::int from public.activity_log
           where action = 'access.two_factor.reset' and record_id = :a_reception and new_values ->> 'by' = 'staff'), 1,
  'the Audit Trail does not call them a Super Admin');
select is(pg_temp.reset(:a_manager, :a_manager), 'staff_invalid', 'never their own');
select pg_temp.set_up(:a_owner);
select is(pg_temp.reset(:a_manager, :a_owner), 'not_allowed', 'never a Super Admin''s');
select ok(pg_temp.has_app(:a_owner), 'whose app stays');
select is(pg_temp.reset(:a_manager, :b_owner), 'staff_invalid', 'nor anybody of another company');
update public.staff_branches set is_active = false where staff_id = :a_reception;
update public.staff_profiles set created_by = null where id = :a_reception;
select is(pg_temp.reset(:a_manager, :a_reception), 'not_allowed', 'nor a person of a location that they do not see');

-- An AI app that works for the Super Admin is not the Super Admin (standard 8.1 §22).
select pg_temp.set_up(:a_cashier);
create function pg_temp.ai_reset(p_whom uuid) returns text language plpgsql as $$
declare v_hint text;
begin
  perform public.sign_in_action((current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid, '198.51.100.81', 'reset_two_factor',
    jsonb_build_object('staff_id', p_whom, 'identity_checked', true));
  return 'true';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint;
  return v_hint;
end;
$$;
select pg_temp.login_as(:a_owner);
update app_auth.sessions set is_ai_connector = true where session_id = (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
select is(pg_temp.ai_reset(:a_cashier), 'not_allowed', 'an AI app resets nobody');
select ok(pg_temp.has_app(:a_cashier), 'the app of the person stays');

-- ---------------------------------------------------------------- 4. the Product Admin's door is as before
select pg_temp.login_as(:super_admin);
select lives_ok(format($$select public.platform_two_factor_reset(%L::uuid, '10.61.0.9', %L::uuid, 'Ticket 61: lost phone, identity checked')$$,
                       current_setting('request.jwt.claims')::jsonb ->> 'session_id', :a_owner), 'the Product Admin resets with a reason');
select is((select ended_reason from app_auth.ai_connections where user_id = :a_owner), 'two_factor_reset', 'which ends the AI app too');

select is((select new_values -> 'identity_checked' from public.activity_log
           where action = 'access.two_factor.reset' and record_id = :a_owner and new_values ->> 'by' = 'product_admin'), 'null'::jsonb,
  'the log does not say that a question was answered which the console never asks');

select * from finish();
rollback;
