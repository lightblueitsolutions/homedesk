-- Standard v4.1 steps 8 and 9 (sections 1.4, 5 and 7): sign-in and accounts. Decisions DL-2860 to
-- DL-2895; cards TC-P9M8-01..07 and TC-P9M9-01..07.
-- Covers: the username rule; the live "is this username free?" check and who may use it; usernames
-- freed 12 months after deactivation; sign-in by username, email or mobile number; an invited
-- person's first sign-in by email code; 3 tries per code and 3 codes per 5 minutes; the 7-day
-- session end; "ask for a new password"; changing a forgotten password after a code sign-in;
-- suspend and end suspension; employee ID and unique, required email; the Owner role only by a
-- handover confirmed with codes from both people.
begin;
\ir _fixtures.psql

select plan(96);

select app.auth_store_password(sp.user_id, 'Right-pass-1') from public.staff_profiles sp where sp.user_id is not null;

create function pg_temp.sid() returns uuid language sql as $$
  select (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid $$;

-- A value as a signed-in user, or 'error <state>' when refused.
create function pg_temp.val_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  if p_user is null then
    perform set_config('request.jwt.claims', '', true);
    perform set_config('role', 'anon', true);
  else
    perform pg_temp.login_as(p_user);
    perform set_config('role', 'authenticated', true);
  end if;
  begin
    execute p_sql into v;
  exception when others then
    v := 'error ' || sqlstate;
  end;
  reset role;
  return v;
end;
$$;

-- An account action as the server runs it: 'ok' or the error state.
create function pg_temp.act(p_user uuid, p_action text, p_staff uuid, p_reason text default null) returns text
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  begin
    perform public.access_action(pg_temp.sid(), '10.8.8.8', p_action, p_staff, p_reason);
    return 'ok';
  exception when others then
    return sqlstate;
  end;
end;
$$;

-- A company screen's save as the server runs it: 'ok' or the refusal key.
create function pg_temp.door(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform public.admin_action(pg_temp.sid(), '198.51.100.55'::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
end;
$$;

-- The Owner handover door: the answer, or {"refused": key}.
create function pg_temp.handover(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  return public.owner_handover_action(pg_temp.sid(), '198.51.100.66'::inet, p_action, p_args);
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return jsonb_build_object('refused', case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end);
end;
$$;

create temp table hold (k text primary key, v jsonb);

-- --------------------------------------------------------------- 1. the username rule (5.1)
select ok(app.username_is_valid('abc'), 'three characters are enough');
select ok(not app.username_is_valid('ab'), 'two are not');
select ok(app.username_is_valid('asha_nair-2.k'), 'letters, numbers, dot, dash and underscore');
select ok(not app.username_is_valid('_asha') and not app.username_is_valid('asha.'),
  'it starts and ends with a letter or number');
select ok(not app.username_is_valid(repeat('a', 31)) and app.username_is_valid(repeat('a', 30)), 'at most 30');

-- --------------------------------------------------------------- 2. the live check (5.1)
select is(pg_temp.val_as(:a_owner, $$select public.access_username_check('demo.manager')$$), 'taken',
  'a name already used is taken');
select is(pg_temp.val_as(:a_owner, $$select public.access_username_check('Brand.New')$$), 'available',
  'a free name is available, in any case');
select is(pg_temp.val_as(:a_owner, $$select public.access_username_check('a b')$$), 'invalid',
  'a name breaking the rule is invalid');
select is(pg_temp.val_as(:a_owner, $$select public.access_username_check('sept.owner')$$), 'taken',
  'names are unique across every company');
select is(pg_temp.val_as(:a_owner, $$select public.access_username_check('demo.owner', 'd1c00000-0000-4000-8000-000000000001')$$),
  'available', 'a person''s own name is free for them');
select is(pg_temp.val_as(:a_field1, $$select public.access_username_check('brand.new')$$), 'error 42501',
  'someone who may not manage staff cannot check names');
select is(pg_temp.val_as(:a_manager, $$select public.access_username_check('brand.new', 'd1c00000-0000-4000-8000-000000000006')$$),
  'error 42501', 'only the Owner checks a changed username');
select is(pg_temp.val_as(null, $$select public.access_username_check('brand.new')$$), 'error 42501',
  'signed-out visitors cannot check names');

-- --------------------------------------------------------------- 3. freed after 12 months (5.1)
select is(pg_temp.act(:a_owner, 'disable', :a_field2, 'Left the company'), 'ok', 'a person is deactivated');
update public.staff_profiles set disabled_at = now() - interval '13 months' where id = :a_field2;
select is(app.run_username_release(), 1, 'the daily job frees one username');
select is((select row(username, released_username)::text from public.staff_profiles where id = :a_field2),
  '(,demo.field2)', 'the username is freed and remembered');
select is(pg_temp.val_as(:a_owner, $$select public.access_username_check('demo.field2')$$), 'available',
  'someone else may use it now');
select is(pg_temp.act(:a_owner, 'reenable', :a_field2, 'Came back'), '22023',
  'the person comes back only with a new username');
select is(app.run_username_release(), 0, 'nothing is freed twice');

-- --------------------------------------------------------------- 4. sign in with username, email or mobile (5.4)
-- Mobile sign-in is a company switch since standard 6.1 §5.3 (DL-3131); these companies have it on.
update public.tenant_settings set is_mobile_sign_in_on = true;
update public.staff_profiles set email = 'reception@test.invalid' where id = :a_reception;
select is(app.auth_find_staff('reception@test.invalid'), :a_reception::uuid, 'an email finds the person');
select is(app.auth_find_staff(' RECEPTION@Test.Invalid '), :a_reception::uuid, 'in any case');
select is(app.auth_find_staff('90000 00003'), :a_reception::uuid,
  'a mobile number without a code uses the company''s own code');
select is(app.auth_find_staff('+91 90000 00003'), :a_reception::uuid, 'and with its code');
select is(app.auth_find_staff('nobody@test.invalid'), null, 'nobody is found for an unknown email');
select is(public.auth_password_sign_in('staff', 'reception@test.invalid', 'Right-pass-1', '10.3.3.1') ->> 'outcome', 'ok',
  'the password sign-in takes an email');
select is(public.auth_password_sign_in('staff', '9000000003', 'Right-pass-1', '10.3.3.1') ->> 'outcome', 'ok',
  'and a mobile number');

-- --------------------------------------------------------------- 5. an invited person's first sign-in (7.1)
insert into public.staff_profiles (id, tenant_id, full_name, username, mobile, email, role_id)
select 'd1c00000-0000-4000-8000-0000000000a1', :tenant_a, 'New Person', 'new.person', '+919000000081',
       'new.person@test.invalid', id
from public.roles where tenant_id = :tenant_a and base_key = 'receptionist';
insert into hold select 'invite', public.auth_begin_code_sign_in('new.person@test.invalid', '10.3.3.2');
select ok((select v ? 'code' from hold where k = 'invite'), 'an invited person with an email gets a code');
insert into hold select 'invite_ok', public.auth_verify_code_sign_in((select (v ->> 'challenge_id')::uuid from hold where k = 'invite'),
                                                           (select v ->> 'code' from hold where k = 'invite'), '10.3.3.2');
select is((select v ->> 'outcome' from hold where k = 'invite_ok'), 'needs_account',
  'the right code asks the server to make their sign-in');
insert into auth.users (id, email)
select 'd1c00000-0000-4000-8000-0000000000a1', v ->> 'login_email' from hold where k = 'invite_ok';
select is(public.auth_attach_code_user((select (v ->> 'challenge_id')::uuid from hold where k = 'invite'),
                                       'd1c00000-0000-4000-8000-0000000000a1', '10.3.3.2') ->> 'outcome', 'ok',
  'and links it');
select is((select user_id from public.staff_profiles where id = 'd1c00000-0000-4000-8000-0000000000a1'),
  'd1c00000-0000-4000-8000-0000000000a1'::uuid, 'the person now has a sign-in');
select is(public.auth_attach_code_user((select (v ->> 'challenge_id')::uuid from hold where k = 'invite'),
                                       'd1c00000-0000-4000-8000-0000000000a1', '10.3.3.2') ->> 'outcome', 'expired',
  'a code links only once');

-- --------------------------------------------------------------- 6. 3 tries and 3 codes per 5 minutes (1.4)
insert into hold select 'c1', public.auth_begin_code_sign_in('demo.reception', '10.3.4.1');
select is(public.auth_verify_code_sign_in((select (v ->> 'challenge_id')::uuid from hold where k = 'c1'), '000000', '10.3.4.2') ->> 'outcome',
  'wrong', 'a wrong code');
select is(public.auth_verify_code_sign_in((select (v ->> 'challenge_id')::uuid from hold where k = 'c1'), '000001', '10.3.4.3') ->> 'outcome',
  'wrong', 'a second wrong code');
select is(public.auth_verify_code_sign_in((select (v ->> 'challenge_id')::uuid from hold where k = 'c1'), '000002', '10.3.4.4') ->> 'outcome',
  'too_many', 'the third wrong code ends it');
select isnt(public.auth_verify_code_sign_in((select (v ->> 'challenge_id')::uuid from hold where k = 'c1'),
                                            (select v ->> 'code' from hold where k = 'c1'), '10.3.4.5') ->> 'outcome',
  'ok', 'even the right code no longer works');
select ok(public.auth_begin_code_sign_in('demo.reception', '10.3.4.6') ? 'code'
          and public.auth_begin_code_sign_in('demo.reception', '10.3.4.7') ? 'code', 'two more codes are sent');
select ok(not (public.auth_begin_code_sign_in('demo.reception', '10.3.4.8') ? 'code'),
  'a fourth code in 5 minutes is not sent');
select is(public.auth_begin_code_sign_in('demo.reception', '10.3.4.8') ->> 'outcome', 'sent',
  'and the screen looks the same');
insert into hold values ('over', public.auth_begin_code_sign_in('demo.reception', '10.3.4.9')),
                        ('nobody', public.auth_begin_code_sign_in('nobody@test.invalid', '10.3.4.9'));
select is(public.auth_verify_code_sign_in((select (v ->> 'challenge_id')::uuid from hold where k = 'over'), '123456', '10.3.4.10') ->> 'outcome',
  (select public.auth_verify_code_sign_in((select (v ->> 'challenge_id')::uuid from hold where k = 'nobody'), '123456', '10.3.4.11') ->> 'outcome'),
  'a code typed after the limit answers exactly like one for nobody (review S3)');
-- Standard 6.1 §1.4 (DL-3102, replaces review B2 of DL-2893): 3 codes per person in 5 minutes,
-- every kind together, so a password sign-in right after 3 codes asked for by name waits too.
insert into app_auth.role_two_factor (role_id, tenant_id, mode, methods, remember_days) select r.id, r.tenant_id, 'mandatory', array['email'], 0 from public.roles r where r.tenant_id = :tenant_a on conflict (role_id) do update set mode = 'mandatory', methods = array['email'], remember_days = 0; -- every role: password then email code (DL-3120)
select ok(public.auth_start_session('staff', :a_reception, gen_random_uuid(), '10.3.4.12', 'Test', false, null, null, true) ->> 'too_many_codes' = 'true',
  'after 3 codes asked for by name, the person''s password sign-in waits too (every kind counted together)');
delete from app_auth.role_two_factor where tenant_id = :tenant_a; -- two-factor off again

-- --------------------------------------------------------------- 7. 7 days at most (5.5)
select pg_temp.login_as(:a_cashier);
update app_auth.sessions set created_at = now() - interval '8 days'
where session_id = pg_temp.sid();
set local role authenticated;
select is(app.session_user_id(), null, 'after 7 days a session reads nothing');
select is(public.my_session() ->> 'status', 'ended', 'and the gatekeeper sends the person to sign in');
select is(public.my_session() ->> 'ended_reason', 'expired', 'saying the 7 days are over');
reset role;

-- --------------------------------------------------------------- 8. ask for a new password (5.2)
select is(pg_temp.act(:a_manager, 'force_password', :a_owner), '42501', 'a manager cannot ask the Owner');
select is(pg_temp.act(:a_owner, 'force_password', :a_cashier), 'ok', 'the Owner asks the cashier');
select pg_temp.login_as(:a_cashier);
update app_auth.sessions set needs_password_change = true where session_id = pg_temp.sid();
insert into hold select 'pw_session', to_jsonb(pg_temp.sid());
set local role authenticated;
select is(app.session_user_id(), null, 'a session waiting for a new password reads nothing');
select is(public.my_session() ->> 'status', 'needs_password', 'and is sent to choose one');
reset role;
select is(public.auth_set_new_password((select (v #>> '{}')::uuid from hold where k = 'pw_session'), 'Right-pass-1', '10.4.4.4'),
  'same_as_before', 'the old password is not accepted');
select is(public.auth_set_new_password((select (v #>> '{}')::uuid from hold where k = 'pw_session'), 'Fresh-pass-22', '10.4.4.4'),
  'ok', 'a new one is');
select is((select force_password_reset from public.staff_profiles where id = :a_cashier), false, 'the request is done');
select is(public.auth_password_sign_in('staff', 'demo.cashier', 'Fresh-pass-22', '10.4.4.5') ->> 'outcome', 'ok',
  'the new password signs in');

-- --------------------------------------------------------------- 9. forgotten password after a code sign-in (5.2)
update public.tenant_settings set is_own_password_change_allowed = true where tenant_id = :tenant_a;
insert into hold values ('code_session', jsonb_build_object('session_id', gen_random_uuid())),
                        ('pw_session2', jsonb_build_object('session_id', gen_random_uuid()));
select public.auth_start_session('staff', :a_verifier, (select (v ->> 'session_id')::uuid from hold where k = 'code_session'),
                                 '10.5.5.5', 'Test', true);
select is(public.auth_change_own_password((select (v ->> 'session_id')::uuid from hold where k = 'code_session'), '',
                                          'Other-pass-33', '10.5.5.5'),
  'ok', 'just after an email-code sign-in no current password is needed');
select public.auth_start_session('staff', :a_field1, (select (v ->> 'session_id')::uuid from hold where k = 'pw_session2'),
                                 '10.5.5.6', 'Test', false, null, null, true);
select is(public.auth_change_own_password((select (v ->> 'session_id')::uuid from hold where k = 'pw_session2'), '',
                                          'Other-pass-33', '10.5.5.6'),
  'wrong_current', 'after a password sign-in it is');

-- --------------------------------------------------------------- 9b. password-plus-code companies: no code alone (DL-2895)
-- Ibrahim's card answer (11 Dec 2026): where the company asks for a password AND an email code,
-- an email code alone never signs anyone in, and so can never be used to reset a password.
insert into hold select 'pc_before', public.auth_begin_code_sign_in('new.person@test.invalid', '10.5.6.1');
select ok((select v ? 'code' from hold where k = 'pc_before'), 'before the switch, a person with an email gets a code');
insert into hold values ('pc_session', jsonb_build_object('session_id', gen_random_uuid()));
select public.auth_start_session('staff', :a_manager, (select (v ->> 'session_id')::uuid from hold where k = 'pc_session'),
                                 '10.5.6.1', 'Test', true);
insert into app_auth.role_two_factor (role_id, tenant_id, mode, methods, remember_days) select r.id, r.tenant_id, 'mandatory', array['email'], 0 from public.roles r where r.tenant_id = :tenant_a on conflict (role_id) do update set mode = 'mandatory', methods = array['email'], remember_days = 0; -- every role: password then email code (DL-3120)
insert into hold select 'pc_code', public.auth_begin_code_sign_in('new.person', '10.5.6.2');
select ok(not (select v ? 'code' from hold where k = 'pc_code') and (select v ->> 'outcome' from hold where k = 'pc_code') = 'sent',
  'in a password-plus-code company no code is sent for a code-only sign-in, and the screen looks the same');
insert into hold select 'pc_nobody', public.auth_begin_code_sign_in('nobody.at.all@test.invalid', '10.5.6.3');
select is(public.auth_verify_code_sign_in((select (v ->> 'challenge_id')::uuid from hold where k = 'pc_code'), '123456', '10.5.6.4') ->> 'outcome',
  (select public.auth_verify_code_sign_in((select (v ->> 'challenge_id')::uuid from hold where k = 'pc_nobody'), '123456', '10.5.6.5') ->> 'outcome'),
  'typing a code answers exactly like one for nobody');
insert into public.staff_profiles (id, tenant_id, full_name, username, mobile, email, role_id)
select 'd1c00000-0000-4000-8000-0000000000a2', :tenant_a, 'Invited Two', 'invited.two', '+919000000082',
       'invited.two@test.invalid', id
from public.roles where tenant_id = :tenant_a and base_key = 'receptionist';
select ok(not (public.auth_begin_code_sign_in('invited.two@test.invalid', '10.5.6.6') ? 'code'),
  'an invited person there gets no code either (they use the set-up link)');
select is(public.auth_verify_code_sign_in((select (v ->> 'challenge_id')::uuid from hold where k = 'pc_before'),
                                          (select v ->> 'code' from hold where k = 'pc_before'), '10.5.6.7') ->> 'outcome',
  'expired', 'a code sent before the company switched no longer signs in, even when right');
select throws_ok(format($$select public.auth_start_session('staff', %L::uuid, gen_random_uuid(), '10.5.6.8', 'Test', true)$$, :a_verifier),
  '42501', null, 'a session can never start on a code alone there');
select is(public.auth_change_own_password((select (v ->> 'session_id')::uuid from hold where k = 'pc_session'), '',
                                          'Other-pass-44', '10.5.6.9'),
  'wrong_current', 'a code session from before the switch cannot reset the password without the current one');
reset role;
select is(app.auth_session_is_recovery((select (v ->> 'session_id')::uuid from hold where k = 'pc_session')), false,
  'and it is not treated as a forgot-password session');
delete from app_auth.role_two_factor where tenant_id = :tenant_a; -- two-factor off again

-- --------------------------------------------------------------- 10. suspend (7.1)
select is(pg_temp.act(:a_manager, 'suspend', :a_field1, 'x'), '22023', 'a suspension needs a reason');
select is(pg_temp.act(:a_manager, 'suspend', :a_owner, 'On leave'), '42501', 'a manager cannot suspend the Owner');
select is(pg_temp.act(:a_manager, 'suspend', :a_field1, 'On leave'), 'ok', 'a manager suspends a field person');
select is(public.auth_password_sign_in('staff', 'demo.field1', 'Right-pass-1', '10.6.6.6') ->> 'outcome', 'refused',
  'a suspended person cannot sign in');
select is(pg_temp.act(:a_manager, 'unsuspend', :a_field1, 'Back from leave'), 'ok', 'the suspension ends');
select is(public.auth_password_sign_in('staff', 'demo.field1', 'Right-pass-1', '10.6.6.7') ->> 'outcome', 'ok',
  'and they sign in again');

-- --------------------------------------------------------------- 11. employee ID and email (5.3, 7.2)
create function pg_temp.staff(p_username text, p_email text, p_employee text, p_role text default 'receptionist') returns jsonb
language sql as $$
  select jsonb_build_object('full_name', 'Test ' || p_username, 'username', p_username, 'mobile', '+919000000099',
           'email', p_email, 'employee_id', p_employee,
           'role_id', (select id from public.roles where tenant_id = 'd1000000-0000-4000-8000-000000000000' and base_key = p_role),
           'branch_ids', jsonb_build_array('d1b00000-0000-4000-8000-000000000001'))
$$;
select is(pg_temp.door(:a_owner, 'save_staff', pg_temp.staff('emp.one', 'emp.one@test.invalid', 'E-1')), 'ok',
  'a person is added with an employee ID');
select is(pg_temp.door(:a_owner, 'save_staff', pg_temp.staff('emp.two', 'emp.two@test.invalid', 'e-1')), 'employee_id_taken',
  'an employee ID is used once per company');
select is(pg_temp.door(:a_owner, 'save_staff', pg_temp.staff('emp.three', 'EMP.ONE@test.invalid', null)), 'email_taken',
  'an email belongs to one person');
select is(pg_temp.door(:a_owner, 'save_staff', pg_temp.staff('emp.four', null, null)), 'email_required',
  'an email is required');
select is(pg_temp.door(:a_owner, 'save_staff', pg_temp.staff('emp.five', 'emp.five@test.invalid', null, 'owner')),
  'owner_by_handover', 'the Owner role is not given in the staff form');

-- --------------------------------------------------------------- 11b. changing an email (review B1)
-- The staff form's save for an existing person, with one email changed.
create function pg_temp.edit(p_staff uuid, p_email text) returns jsonb
language sql as $$
  select jsonb_build_object('staff_id', sp.id, 'full_name', sp.full_name, 'username', sp.username, 'mobile', sp.mobile,
           'email', p_email, 'employee_id', sp.employee_id, 'role_id', sp.role_id,
           'branch_ids', (select jsonb_agg(sb.branch_id) from public.staff_branches sb where sb.staff_id = sp.id and sb.is_active))
  from public.staff_profiles sp where sp.id = p_staff
$$;
delete from public.role_permissions
where tenant_id = :tenant_a and permission_key = 'access.issue_reset_links'
  and role_id = (select id from public.roles where tenant_id = :tenant_a and base_key = 'branch_manager');
select is(pg_temp.door(:a_manager, 'save_staff', pg_temp.edit(:a_field1, 'field1@test.invalid')), 'email_not_allowed',
  'managing staff alone does not let someone change an email');
insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select :tenant_a, id, 'access.issue_reset_links', 'full' from public.roles where tenant_id = :tenant_a and base_key = 'branch_manager';
select pg_temp.login_as(:a_field1);
select is(pg_temp.door(:a_manager, 'save_staff', pg_temp.edit(:a_field1, 'field1@test.invalid')), 'ok',
  'with the right to send password links it may');
select is((select count(*)::int from app_auth.sessions where user_id = :a_field1 and revoked_at is null), 0,
  'and the person''s sessions end');
select is(pg_temp.val_as(:a_owner, $$with u as (update public.staff_profiles set email = 'x@test.invalid'
          where id = 'd1c00000-0000-4000-8000-000000000006' returning 1) select count(*)::text from u$$),
  'error 42501', 'an email never changes by a direct write');

-- --------------------------------------------------------------- 12. the Owner handover (5.6)
update public.staff_profiles set email = 'owner@test.invalid' where id = :a_owner;
update public.staff_profiles set email = 'manager@test.invalid' where id = :a_manager;
select is(pg_temp.handover(:a_manager, 'start', jsonb_build_object('to_staff_id', :a_reception, 'kind', 'grant')) ->> 'refused',
  'not_allowed', 'only an Owner starts a handover');
insert into hold select 'h', pg_temp.handover(:a_owner, 'start', jsonb_build_object('to_staff_id', :a_manager, 'kind', 'grant'));
select is((select v ->> 'outcome' from hold where k = 'h'), 'sent', 'the Owner gets a code by email');
select is(pg_temp.handover(:a_owner, 'confirm_from', jsonb_build_object('handover_id', (select v ->> 'handover_id' from hold where k = 'h'),
                                                                       'code', '000000')) ->> 'outcome',
  'wrong', 'a wrong code changes nothing');
select is(pg_temp.handover(:a_owner, 'confirm_from', (select jsonb_build_object('handover_id', v ->> 'handover_id', 'code', v ->> 'code')
                                                      from hold where k = 'h')) ->> 'outcome',
  'ok', 'the Owner confirms');
select is((select app.auth_is_owner_role(role_id) from public.staff_profiles where id = :a_manager), false,
  'nobody is an Owner yet');
insert into hold select 'h2', pg_temp.handover(:a_manager, 'send_to', jsonb_build_object('handover_id', (select v ->> 'handover_id' from hold where k = 'h')));
select is(pg_temp.handover(:a_manager, 'confirm_to', (select jsonb_build_object('handover_id', v ->> 'handover_id', 'code', v ->> 'code')
                                                      from hold where k = 'h2')) ->> 'outcome',
  'ok', 'the receiver confirms with their own code');
select ok((select bool_and(app.auth_is_owner_role(role_id)) from public.staff_profiles where id in (:a_owner, :a_manager)),
  'both are Owners now');
select is(pg_temp.door(:a_owner, 'save_staff', pg_temp.edit(:a_manager, 'taken.over@test.invalid')), 'email_owner_only',
  'one Owner cannot change another Owner''s email (review B1)');
select is(pg_temp.door(:a_manager, 'save_staff', pg_temp.edit(:a_manager, 'manager.new@test.invalid')), 'email_owner_only',
  'nor do they change their own (standard 8.1 §5.6, DL-5941)');
select is(pg_temp.act(:a_owner, 'force_password', :a_manager), '42501',
  'one Owner cannot ask another for a new password');

-- Review S2: another company cannot see or use this company's handover.
update public.staff_profiles set email = 'sept.owner@test.invalid' where id = :b_owner;
insert into hold select 'h3', pg_temp.handover(:a_owner, 'start', jsonb_build_object('to_staff_id', :a_reception, 'kind', 'grant'));
select is((select v ->> 'outcome' from hold where k = 'h3'), 'sent', 'a second handover starts in company A');
select is(pg_temp.handover(:b_owner, 'start', jsonb_build_object('to_staff_id', :a_reception, 'kind', 'grant')) ->> 'refused',
  'target_invalid', 'company B''s Owner cannot pick a person of company A');
select is(pg_temp.handover(:b_owner, 'confirm_from', jsonb_build_object('handover_id', (select v ->> 'handover_id' from hold where k = 'h3'),
                                                                       'code', (select v ->> 'code' from hold where k = 'h3'))) ->> 'refused',
  'handover_gone', 'nor confirm company A''s handover');
select is(pg_temp.handover(:b_owner, 'send_to', jsonb_build_object('handover_id', (select v ->> 'handover_id' from hold where k = 'h3'))) ->> 'refused',
  'handover_gone', 'nor ask for its code');
select is(pg_temp.handover(:b_owner, 'confirm_to', jsonb_build_object('handover_id', (select v ->> 'handover_id' from hold where k = 'h3'),
                                                                     'code', '000000')) ->> 'refused',
  'handover_gone', 'nor accept it');
select is(pg_temp.handover(:b_owner, 'cancel', jsonb_build_object('handover_id', (select v ->> 'handover_id' from hold where k = 'h3'))) ->> 'refused',
  'handover_gone', 'nor cancel it');
select is(pg_temp.val_as(:b_owner, $$select count(*)::text from public.owner_handovers where tenant_id = 'd1000000-0000-4000-8000-000000000000'$$),
  '0', 'nor read it');
select is(pg_temp.val_as(:b_owner, $$select coalesce(public.owner_handover_mine() ->> 'id', 'none')$$), 'none',
  'and has no handover of its own');
select is((select status from public.owner_handovers where id = (select (v ->> 'handover_id')::uuid from hold where k = 'h3')),
  'confirming', 'company A''s handover is untouched');
select is(pg_temp.val_as(:a_owner, $$with u as (update public.staff_profiles set role_id = (select id from public.roles
          where tenant_id = 'd1000000-0000-4000-8000-000000000000' and base_key = 'owner')
          where id = 'd1c00000-0000-4000-8000-000000000003' returning 1) select count(*)::text from u$$),
  'error 42501', 'an Owner cannot give the Owner role by a direct write either');

select * from finish();
rollback;
