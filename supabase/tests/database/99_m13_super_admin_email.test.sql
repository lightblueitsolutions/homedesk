-- Standard 8.1 §5.6: nobody in the company changes a Super Admin's email in the app. A new email is
-- a new person and a handover, or the Product Admin moves it in the console on a support request.
-- Decision DL-5941, card TC-P22M4-29. And: nobody may be locked out by this.
begin;
\ir _fixtures.psql
select plan(55);

create function pg_temp.sid() returns uuid language sql as $$
  select (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid $$;
create function pg_temp.door(p_user uuid, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform public.admin_action(pg_temp.sid(), '198.51.100.55'::inet, 'save_staff', p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
end;
$$;
-- The staff form's save for a person as they are, with one thing changed.
create function pg_temp.edit(p_staff uuid, p_change jsonb) returns jsonb
language sql as $$
  select jsonb_build_object('staff_id', sp.id, 'full_name', sp.full_name, 'username', sp.username, 'mobile', sp.mobile,
           'email', sp.email, 'employee_id', sp.employee_id, 'role_id', sp.role_id,
           'branch_ids', (select jsonb_agg(sb.branch_id) from public.staff_branches sb where sb.staff_id = sp.id and sb.is_active)) || p_change
  from public.staff_profiles sp where sp.id = p_staff
$$;
create function pg_temp.email(p_staff uuid) returns text language sql as $$ select email from public.staff_profiles where id = p_staff $$;

update public.staff_profiles set email = 'owner@test.invalid' where id = :a_owner;
update public.staff_profiles set email = 'manager@test.invalid' where id = :a_manager;
update public.staff_profiles set email = 'reception@test.invalid' where id = :a_reception;

-- ===========================================================================
-- 1. In the app: not by themselves, not by another Super Admin, not by a manager
-- ===========================================================================
select is(pg_temp.door(:a_owner, pg_temp.edit(:a_owner, '{"email": "owner.new@test.invalid"}')), 'email_owner_only', 'a Super Admin does not change their own email');
select is(pg_temp.email(:a_owner), 'owner@test.invalid', 'and it stays as it was');
select is(pg_temp.door(:a_owner, pg_temp.edit(:a_owner, '{"full_name": "Owner Renamed"}')), 'ok', 'the rest of their page still saves');
select is(pg_temp.door(:a_owner, pg_temp.edit(:a_owner, '{"email": " OWNER@test.invalid "}')), 'ok', 'the same email in other letters is no change');
select is(pg_temp.door(:a_owner, pg_temp.edit(:a_owner, '{"email": null}')), 'email_required', 'nor can it be emptied');
insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select :tenant_a, id, 'access.issue_reset_links', 'full' from public.roles where tenant_id = :tenant_a and base_key = 'branch_manager' on conflict do nothing;
select is(pg_temp.door(:a_manager, pg_temp.edit(:a_owner, '{"email": "taken@test.invalid"}')), 'not_allowed', 'a manager who may send password links saves nothing at all on a Super Admin''s page');
select is(pg_temp.door(:a_owner, pg_temp.edit(:a_reception, '{"email": "reception.new@test.invalid"}')), 'ok', 'everybody else''s email changes as before');
-- A second Super Admin.
alter table public.staff_profiles disable trigger user;
update public.staff_profiles set role_id = (select id from public.roles where tenant_id = :tenant_a and base_key = 'owner') where id = :a_manager;
alter table public.staff_profiles enable trigger user;
select is(pg_temp.door(:a_owner, pg_temp.edit(:a_manager, '{"email": "taken@test.invalid"}')), 'email_owner_only', 'one Super Admin does not change another''s');
select is(pg_temp.door(:a_manager, pg_temp.edit(:a_manager, '{"email": "manager.new@test.invalid"}')), 'email_owner_only', 'nor the second one their own');
-- An old account without an email: they give the first one themselves, or nobody could ever send them a code.
update public.staff_profiles set email = null where id in (:a_owner, :a_manager);
select is(pg_temp.door(:a_owner, pg_temp.edit(:a_manager, '{"email": "taken@test.invalid"}')), 'email_owner_only', 'a missing email is not filled in by another Super Admin');
select is(pg_temp.door(:a_owner, pg_temp.edit(:a_owner, '{"email": "owner@test.invalid"}')), 'ok', 'a Super Admin without an email gives their first one');
select is(pg_temp.door(:a_owner, pg_temp.edit(:a_owner, '{"email": "owner.new@test.invalid"}')), 'email_owner_only', 'and from then on it stays');
update public.staff_profiles set email = 'manager@test.invalid' where id = :a_manager;

-- ===========================================================================
-- 2. The Product Admin moves it in the console, on a support request
-- ===========================================================================
create function pg_temp.h(p text) returns text language sql as $$ select encode(extensions.digest(p, 'sha256'), 'hex') $$;
select app.console_add_product_admin('First Admin', 'admin.one@test.invalid');
update app_auth.console_accounts set password_hash = 'x', totp_secret_enc = repeat('x', 30), set_up_at = now();
do $$
declare v_u uuid := (select user_id from app_auth.console_accounts where email = 'admin.one@test.invalid'); v_s uuid := gen_random_uuid();
begin
  insert into app_auth.sessions (session_id, user_id, kind, needs_code, code_verified_at) values (v_s, v_u, 'platform', true, now());
  insert into app_auth.console_sessions (user_id, token_hash, step, opened_at, second_step_at, session_id) values (v_u, pg_temp.h('tok'), 'open', now(), now(), v_s);
end $$;
create function pg_temp.move(p_staff uuid, p_email text, p_reason text default 'Letterhead checked, ticket 31', p_org_of uuid default null) returns jsonb language sql as $$
  select public.console_action(pg_temp.h('tok'), '10.0.0.1', 'x', 'support',
    (select t.organisation_id from public.tenants t where t.id = coalesce(p_org_of, (select sp.tenant_id from public.staff_profiles sp where sp.id = p_staff))),
    jsonb_build_object('do', 'change_email', 'user_number', (select sp.user_number from public.staff_profiles sp where sp.id = p_staff), 'new_email', p_email, 'reason', p_reason)) $$;

select is(pg_temp.move(:a_owner, 'moved@test.invalid', '') ->> 'outcome', 'reason_needed', 'the support request is written down');
select is(pg_temp.move(:a_owner, 'moved@test.invalid', p_org_of => :tenant_b) ->> 'outcome', 'person_not_found', 'the User ID must belong to that company');
select is(pg_temp.move(:a_reception, 'moved@test.invalid') ->> 'outcome', 'not_super_admin', 'other people''s emails are the company''s own work');
select is(pg_temp.move(:a_owner, x) ->> 'outcome', 'email_invalid', 'not an email: ' || coalesce(x, 'nothing')) from unnest(array[null, '', 'nobody', 'a b@test.invalid', repeat('a', 250) || '@test.invalid']) x;
select is(pg_temp.move(:a_owner, 'MANAGER@test.invalid') ->> 'outcome', 'email_in_use', 'an email that belongs to somebody else');
select is(pg_temp.move(:a_owner, 'Owner@test.invalid') ->> 'outcome', 'email_same', 'the email they have already');
select is(pg_temp.email(:a_owner), 'owner@test.invalid', 'and nothing has changed so far');

select is(pg_temp.move(:a_owner, 'moved@test.invalid', 'Asked from old@test.invalid') ->> 'outcome', 'reason_no_email', 'the reason holds no email address: both logs keep it');

-- What the old mailbox could still open. A handover, too: started and confirmed with a code to it.
create function pg_temp.handover(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v_hint text;
begin
  perform pg_temp.login_as(p_user);
  return public.owner_handover_action(pg_temp.sid(), '198.51.100.66'::inet, p_action, p_args);
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint;
  return jsonb_build_object('refused', v_hint);
end;
$$;
create temp table hold (k text primary key, v jsonb);
-- The other Super Admin is a manager again, and reception receives.
alter table public.staff_profiles disable trigger user;
update public.staff_profiles set role_id = (select id from public.roles where tenant_id = :tenant_a and base_key = 'branch_manager') where id = :a_manager;
alter table public.staff_profiles enable trigger user;
create function pg_temp.start_handover(p_key text, p_to uuid) returns text language plpgsql as $$
declare v jsonb;
begin
  v := pg_temp.handover('d1c00000-0000-4000-8000-000000000001', 'start', jsonb_build_object('to_staff_id', p_to, 'kind', 'grant'));
  insert into hold values (p_key, v);
  return pg_temp.handover('d1c00000-0000-4000-8000-000000000001', 'confirm_from', jsonb_build_object('handover_id', v ->> 'handover_id', 'code', v ->> 'code')) ->> 'outcome';
end $$;
create function pg_temp.h_state(p_key text) returns text language sql as $$
  select h.status from public.owner_handovers h, hold where hold.k = p_key and h.id = (hold.v ->> 'handover_id')::uuid $$;
select is(pg_temp.start_handover('own', :a_reception), 'ok', 'a handover waits for the receiver');
select pg_temp.login_as(:a_owner);
insert into app_auth.sign_in_codes (user_id, code_hash, expires_at) values (:a_owner, repeat('c', 64), now() + interval '10 minutes');
insert into app_auth.one_time_links (tenant_id, staff_id, purpose, token_hash, issued_by_kind, expires_at) values (:tenant_a, :a_owner, 'password_reset', repeat('d', 64), 'super_admin', now() + interval '1 day');
insert into app_auth.trusted_devices (user_id, token_hash, expires_at) values (:a_owner, repeat('e', 64), now() + interval '7 days');
select isnt((select count(*)::int from app_auth.sessions where user_id = :a_owner and revoked_at is null), 0, 'the Super Admin is signed in');
delete from public.notifications where event_key = 'access.contact_changed';
create temp table moved as select pg_temp.move(:a_owner, ' Moved@Test.invalid ') as r;
select is((select r from moved), '{"outcome": "ok"}'::jsonb, 'moved, and nothing about the person comes back');
select is(pg_temp.email(:a_owner), 'moved@test.invalid', 'in small letters, without spaces');
select is((select count(*)::int from app_auth.sessions where user_id = :a_owner and revoked_at is null), 0, 'every open session ends');
select is((select count(*)::int from app_auth.sign_in_codes where user_id = :a_owner and used_at is null and cancelled_at is null), 0, 'a code sent to the old email stops');
select is((select count(*)::int from app_auth.one_time_links where staff_id = :a_owner and used_at is null and cancelled_at is null), 0, 'and so does a link');
select is((select count(*)::int from app_auth.trusted_devices where user_id = :a_owner), 0, 'and remembered computers');
select is(pg_temp.h_state('own'), 'cancelled', 'a handover that waits is ended');
select is(pg_temp.handover(:a_reception, 'send_to', (select jsonb_build_object('handover_id', v ->> 'handover_id') from hold where k = 'own')) ->> 'refused', 'handover_gone', 'so nobody finishes it');
select is((select new_values from public.activity_log where tenant_id = :tenant_a and action = 'access.owner_handover.ended' order by id desc limit 1), '{"by": "email_changed"}'::jsonb, 'and the trail says why');
select is((select count(*)::int from public.notifications where event_key = 'access.owner_handover_cancelled' and recipient_staff_id = :a_reception), 1, 'the receiver is told');
select ok((select bool_or(new_values ->> 'action' = 'change_email' and new_values ->> 'reason' = 'Letterhead checked, ticket 31' and actor_kind = 'super_admin') from public.activity_log
           where tenant_id = :tenant_a and action = 'access.staff.helped' and record_id = :a_owner), 'the company''s own trail says who, what and why');
select is((select array_agg(new_values order by id desc) from public.activity_log
           where tenant_id = :tenant_a and record_id = :a_owner and action = 'access.staff.updated' and actor_kind = 'super_admin'), array['{"email": "[hidden]"}'::jsonb],
          'and that the email changed, without the address itself');
select is((select count(*)::int from public.platform_activity_log where action = 'console.support.used' and new_values ->> 'do' = 'change_email' and about_tenant_id = :tenant_a), 1, 'the console''s log has it once');
select is((select count(*)::int from public.platform_activity_log where new_values::text ilike '%moved@test%'), 0, 'without the email itself');
select is((select count(*)::int from public.notifications where event_key = 'access.contact_changed' and recipient_staff_id = :a_owner), 1, 'the person is told in HomeDesk');

-- ===========================================================================
-- 3. Nobody is locked out
-- ===========================================================================
create temp table c as select public.auth_begin_code_sign_in('moved@test.invalid', '10.3.3.3') as v;
select is((select v ->> 'email' from c), 'moved@test.invalid', 'the next sign-in code goes to the new email');
select is(public.auth_verify_code_sign_in((select (v ->> 'challenge_id')::uuid from c), (select v ->> 'code' from c), '10.3.3.3') ->> 'outcome', 'ok', 'and it signs them in');
select ok(not (public.auth_begin_code_sign_in('owner@test.invalid', '10.3.3.4') ? 'code'), 'the old email gets no code any more');
-- A Super Admin who never had an email, or whose company cannot reach them, is helped the same way.
update public.staff_profiles set email = null where id = :a_owner;
select is(pg_temp.move(:a_owner, 'first@test.invalid') ->> 'outcome', 'ok', 'the console also gives a first email');
select is(pg_temp.email(:a_owner), 'first@test.invalid', 'and it is there');


-- ===========================================================================
-- 4. A handover ends when the receiver's email changes: their code would go to somebody else
-- ===========================================================================
select is(pg_temp.start_handover('to', :a_reception), 'ok', 'another handover waits');
select is(pg_temp.door(:a_owner, pg_temp.edit(:a_reception, '{"full_name": "Reception Renamed"}')), 'ok', 'another change of the receiver');
select is(pg_temp.h_state('to'), 'waiting_receiver', 'leaves it open');
select is(pg_temp.door(:a_manager, pg_temp.edit(:a_reception, '{"email": "someone.else@test.invalid"}')), 'ok', 'a manager changes the receiver''s email');
select is(pg_temp.h_state('to'), 'cancelled', 'and the handover is ended');
select is((select count(*)::int from app_auth.sign_in_codes c, hold where hold.k = 'to' and c.handover_id = (hold.v ->> 'handover_id')::uuid and c.used_at is null and c.cancelled_at is null), 0, 'with its codes');
select is((select count(*)::int from public.notifications where event_key = 'access.owner_handover_cancelled' and recipient_staff_id = :a_owner), 1, 'the Super Admin is told');

-- An AI connection ends even when nobody is signed in.
update app_auth.sessions set revoked_at = now(), revoked_reason = 'idle' where user_id = :a_owner and revoked_at is null;
insert into app_auth.ai_connections (tenant_id, staff_id, user_id, client_id, client_name) values (:tenant_a, :a_owner, :a_owner, gen_random_uuid(), 'Test AI');
select is(pg_temp.move(:a_owner, 'again@test.invalid') ->> 'outcome', 'ok', 'moved again, with nobody signed in');
select is((select count(*)::int from app_auth.ai_connections where user_id = :a_owner and ended_at is null), 0, 'their AI connection ends too');

select * from finish();
rollback;
