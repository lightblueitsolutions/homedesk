-- Review findings on PR 5 (login and access, reviewer thread, 22 Nov 2026). B1 failed before its
-- fix (a manager could reset and disable a person in a copied Branch Manager role); the rest test
-- the new design that closes B2, S2, S3, S5, N1 (in 60_sign_in), N2, N3 and N7.
begin;
\ir _fixtures.psql

select plan(42);

select app.auth_store_password(sp.user_id, 'Right-pass-1') from public.staff_profiles sp where sp.user_id is not null;

create function pg_temp.act(p_user uuid, p_action text, p_staff uuid, p_reason text default null) returns text
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  begin
    perform public.access_action((current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid,
                                 '203.0.113.7', p_action, p_staff, p_reason);
    return 'ok';
  exception when others then
    return sqlstate;
  end;
end;
$$;

create function pg_temp.sign_in(p_username text, p_password text, p_ip text default '10.6.6.6') returns text
language sql as $$ select public.auth_password_sign_in('staff', p_username, p_password, p_ip::inet) ->> 'outcome' $$;

create function pg_temp.status_of(p_staff uuid) returns text
language sql as $$ select status from public.staff_profiles where id = p_staff $$;

-- B1. Copies of Branch Manager, and other high-level roles, count as Branch Manager ------------

-- "Senior Manager" (copy of Branch Manager) for field staff 1; "Area Lead" (a copy of
-- Receptionist with All branches) for field staff 2; "Co-owner" (a copy of Owner) for the cashier.
insert into public.roles (id, tenant_id, name, copied_from_role_id)
select 'd1e00000-0000-4000-8000-0000000000f1', :tenant_a, 'Senior Manager', r.id
from public.roles r where r.tenant_id = :tenant_a and r.base_key = 'branch_manager';
insert into public.roles (id, tenant_id, name, copied_from_role_id)
select 'd1e00000-0000-4000-8000-0000000000f2', :tenant_a, 'Area Lead', r.id
from public.roles r where r.tenant_id = :tenant_a and r.base_key = 'receptionist';
insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
values (:tenant_a, 'd1e00000-0000-4000-8000-0000000000f2', 'access.all_branches', 'full');
insert into public.roles (id, tenant_id, name, copied_from_role_id)
select 'd1e00000-0000-4000-8000-0000000000f3', :tenant_a, 'Co-owner', r.id
from public.roles r where r.tenant_id = :tenant_a and r.base_key = 'owner';
update public.staff_profiles set role_id = 'd1e00000-0000-4000-8000-0000000000f1' where id = :a_field1;
update public.staff_profiles set role_id = 'd1e00000-0000-4000-8000-0000000000f2' where id = :a_field2;
update public.staff_profiles set role_id = 'd1e00000-0000-4000-8000-0000000000f3' where id = :a_cashier;

select is(pg_temp.act(:a_manager, 'link', :a_field1), '42501',
          'a manager cannot issue a reset link for a copied Branch Manager role');
select is(pg_temp.act(:a_manager, 'disable', :a_field1, 'Take over'), '42501',
          'a manager cannot disable a copied Branch Manager role');
update public.staff_profiles set status = 'locked' where id = :a_field1;
select is(pg_temp.act(:a_manager, 'unblock', :a_field1), '42501',
          'a manager cannot unblock a copied Branch Manager role');
select is(pg_temp.act(:a_manager, 'link', :a_field2), '42501',
          'a manager cannot issue a link for a role with All branches');
select is(pg_temp.act(:a_manager, 'disable', :a_field2, 'Take over'), '42501',
          'a manager cannot disable a role with All branches');
select is(pg_temp.act(:a_owner, 'unblock', :a_field1), 'ok', 'the Owner can unblock them');
select is(pg_temp.act(:a_owner, 'link', :a_cashier), '42501',
          'a copy of the Owner role counts as an Owner: only the super admin issues its link');
select is(pg_temp.act(:a_owner, 'disable', :a_cashier, 'Testing'), '42501',
          'and only the super admin disables it');
select is(pg_temp.act(:super_admin, 'link', :a_cashier), 'ok', 'the super admin can');

-- B2. HomeDesk checks passwords itself; hidden addresses are random ---------------------------

select ok((select password_hash like '$2a$10$%' from app_auth.credentials where user_id = :a_reception),
          'passwords are stored only as bcrypt hashes');
select is((select count(*)::int from app_auth.credentials where password_hash = 'Right-pass-1'), 0,
          'no password is stored in plain text');
select is(pg_temp.sign_in('demo.reception', 'Right-pass-1'), 'ok', 'the right password signs in');
select is(pg_temp.sign_in('demo.reception', 'right-pass-1'), 'refused', 'passwords are case sensitive');
delete from app_auth.credentials where user_id = :a_verifier;
select is(pg_temp.sign_in('demo.verifier', 'Right-pass-1'), 'refused', 'a person with no HomeDesk password cannot sign in');
select ok(app.auth_new_login_email('staff') ~ '^s\.[0-9a-f]{32}@login\.homedesk\.invalid$',
          'a new hidden address is 128 random bits, not a staff id');
select isnt(app.auth_new_login_email('staff'), app.auth_new_login_email('staff'), 'and never the same twice');
select ok(not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                      where n.nspname = 'app' and p.proname = 'auth_internal_login_email'),
          'the address built from the staff id is gone');

-- S2. Account actions: one server-only call, logged with the visitor's address ----------------

select is((select host(ip_address) from public.activity_log where action = 'access.staff.unblocked' and record_id = :a_field1
           order by created_at desc limit 1), '203.0.113.7', 'an account action is logged with the visitor''s address');
select pg_temp.login_as(:a_owner);
update app_auth.sessions set revoked_at = now(), revoked_reason = 'signed_out'
where session_id = (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
select throws_ok(format('select public.access_action(%L, null, %L, %L)',
                        current_setting('request.jwt.claims')::jsonb ->> 'session_id', 'unblock', :a_field1),
                 '42501', null, 'an ended session cannot act');
select throws_ok(format('select public.access_action(%L, null, %L, %L)', gen_random_uuid(), 'unblock', :a_field1),
                 '42501', null, 'an unknown session cannot act');

-- S3. Own password change ---------------------------------------------------------------------

create temp table own as select gen_random_uuid() as keep, gen_random_uuid() as other;
insert into app_auth.sessions (session_id, user_id, kind, tenant_id, staff_id, needs_code)
select own.keep, :a_reception::uuid, 'staff', :tenant_a::uuid, :a_reception::uuid, false from own
union all select own.other, :a_reception, 'staff', :tenant_a, :a_reception, false from own;
update public.tenant_settings set is_own_password_change_allowed = false where tenant_id = :tenant_a;
select is(public.auth_change_own_password((select keep from own), 'Right-pass-1', 'Mine-pass-22', '10.7.7.7'), 'forbidden',
          'with the company setting off, staff cannot change their own password');
update public.tenant_settings set is_own_password_change_allowed = true where tenant_id = :tenant_a;
select is(public.auth_change_own_password((select keep from own), 'Right-pass-1', 'short1', '10.7.7.7'), 'too_short',
          'the password rules apply');
select is(public.auth_change_own_password((select keep from own), 'Right-pass-1', 'no-numbers-here', '10.7.7.7'), 'needs_number',
          'a letter and a number are needed');
update app_auth.sign_in_state set failed_password_count = 0 where user_id = :a_reception;
select is(public.auth_change_own_password((select keep from own), 'Not-mine-77', 'Mine-pass-22', '10.7.7.7'), 'wrong_current',
          'the current password is needed (re-review R3)');
select is((select failed_password_count from app_auth.sign_in_state where user_id = :a_reception), 1,
          'a wrong current password counts towards the 5-in-a-row lock');
select is(pg_temp.sign_in('demo.reception', 'Mine-pass-22'), 'refused', 'and it changed nothing');
select is(public.auth_change_own_password((select keep from own), 'Right-pass-1', 'Mine-pass-22', '10.7.7.7'), 'ok',
          'with the setting on, the change works');
select is(pg_temp.sign_in('demo.reception', 'Right-pass-1'), 'refused', 'the old password no longer works');
select is(pg_temp.sign_in('demo.reception', 'Mine-pass-22'), 'ok', 'the new one does');
select ok((select revoked_at is not null from app_auth.sessions where session_id = (select other from own))
          and (select revoked_at is null from app_auth.sessions where session_id = (select keep from own)),
          'other devices are signed out, this one stays');
select is((select host(ip_address) from public.activity_log where action = 'access.staff.password_changed'
           and record_id = :a_reception order by created_at desc limit 1), '10.7.7.7',
          'the change is logged with the visitor''s address');

-- S5. A link is used up in the same step that stores the password ----------------------------

create temp table lk as select public.access_action(
  (select s.session_id from app_auth.sessions s where s.user_id = :a_owner and s.revoked_at is null limit 1),
  null, 'link', :a_reception) as v;
select is(public.auth_redeem_link((select v ->> 'token' from lk), :a_reception, 'abc', null, '10.5.5.5') ->> 'outcome',
          'too_short', 'a password that breaks the rules is refused');
select is((public.auth_check_link((select v ->> 'token' from lk)) ->> 'valid')::boolean, true,
          'and the link is not used up by it');
update app_auth.one_time_links set cancelled_at = now() where token_hash = app.auth_hash_token((select v ->> 'token' from lk));
select is(public.auth_redeem_link((select v ->> 'token' from lk), :a_reception, 'Link-pass-33', null, '10.5.5.5') ->> 'outcome',
          'invalid', 'a link cancelled after it was checked cannot set a password');
select is(pg_temp.sign_in('demo.reception', 'Link-pass-33'), 'refused', 'the password did not change');
select is(public.auth_redeem_link((select v ->> 'token' from lk), :a_manager, 'Link-pass-33', null, '10.5.5.5') ->> 'outcome',
          'invalid', 'a link never sets the password of someone else''s sign-in');

-- N2. IPv6: a whole /64 is one address -------------------------------------------------------

select app.auth_record_address_failure(('2001:db8:1:2::' || to_hex(n))::inet) from generate_series(1, 20) n;
select ok(app.auth_address_blocked_until('2001:db8:1:2:ffff::1') is not null,
          '20 failures from different addresses inside one IPv6 /64 block the whole /64');
select ok(app.auth_address_blocked_until('2001:db8:1:3::1') is null, 'the next /64 is not blocked');

-- N3. Provisioning the super admin again unlocks them -----------------------------------------

select public.auth_provision_platform_admin(:super_admin, 'Test Super Admin', 'sa.review', 'sa@example.com');
update app_auth.platform_logins set locked_at = now() where user_id = :super_admin;
select public.auth_provision_password(:super_admin, 'Admin-pass-44');
select is(public.auth_password_sign_in('platform', 'sa.review', 'Admin-pass-44', '10.6.6.7') ->> 'outcome', 'ok',
          'running the provisioning script again unlocks a locked super admin');

-- N7. The super admin's tenant settings save is all or nothing ---------------------------------

select pg_temp.login_as(:super_admin);
select throws_ok(format($q$select public.platform_save_tenant_settings(%L, null, %L, %L::jsonb)$q$,
                        current_setting('request.jwt.claims')::jsonb ->> 'session_id', :tenant_b,
                        '{"display_name":"Renamed","legal_name":"Renamed Private Limited","currency_code":"INR","time_zone":"Asia/Kolkata","phone_country_code":"+91","sign_in_method":"no_such_method","idle_sign_out_minutes":30,"is_own_password_change_allowed":false}'),
                 null, 'a bad value in the settings is refused');
select isnt((select display_name from public.tenants where id = :tenant_b), 'Renamed',
            'and the company name was not saved either');
select pg_temp.login_as(:a_owner);
select throws_ok(format($q$select public.platform_save_tenant_settings(%L, null, %L, '{}'::jsonb)$q$,
                        current_setting('request.jwt.claims')::jsonb ->> 'session_id', :tenant_a),
                 '42501', null, 'an Owner cannot use the super admin''s settings save');

select * from finish();
rollback;
