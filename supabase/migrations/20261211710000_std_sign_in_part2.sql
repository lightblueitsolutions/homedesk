-- Standard v4.1 step 9, sign-in part 2 (DL-2880 to DL-2899). Tier C: login and permissions.
-- See docs/tier-c/p9-m9-sign-in-part-2.md for the plain-language review cards (TC-P9M9-01..07).
--
--   1. Staff states (standard 7.1): Suspended is new (temporarily blocked, reversible). Disabled
--      shows as "Deactivated" on screens; "Invited" is a person not yet set up (no sign-in), shown
--      from the data, not stored (DL-2882).
--   2. Employee ID: optional, up to 30 characters, unique in the company (DL-2883).
--   3. "Must change password": a manager asks; the person's next screen is a change-password
--      screen, and their sessions read nothing until the password is changed (DL-2880).
--   4. Forgot password: after signing in with an email code, My profile changes the password
--      without the old one for 15 minutes (DL-2881).
--   5. The staff form door: email required and unique, employee ID, the new username rule, and the
--      Owner role is given only by an Owner handover (DL-2869, DL-2884).
--   6. Owner handover (standard 5.6): the Owner confirms with a fresh email code, the person
--      receiving confirms with their own code; on a hand-over the old Owner moves to a role chosen
--      at the start; every Owner is told (DL-2885 to DL-2889).

-- ---------------------------------------------------------------------------
-- 1 and 2. Columns
-- ---------------------------------------------------------------------------

alter table public.staff_profiles
  add column force_password_reset boolean not null default false,
  add column employee_id text,
  add column suspended_at timestamptz,
  add column suspended_reason text;

alter table public.staff_profiles drop constraint staff_profiles_status_check;
alter table public.staff_profiles
  add constraint staff_profiles_status_check check (status in ('active', 'locked', 'suspended', 'disabled')),
  add constraint staff_profiles_suspended check ((status = 'suspended') = (suspended_at is not null)),
  add constraint staff_profiles_suspended_reason_check check (char_length(suspended_reason) <= 500),
  add constraint staff_profiles_employee_id_check
    check (employee_id is null or (char_length(employee_id) between 1 and 30 and employee_id = btrim(employee_id)));

create unique index staff_profiles_employee_id_key on public.staff_profiles (tenant_id, lower(employee_id))
  where employee_id is not null;

comment on column public.staff_profiles.force_password_reset is
  'Must change password at the next screen (standard 5.2). Set and cleared only through the account actions.';
comment on column public.staff_profiles.employee_id is 'Optional company employee ID, unique in the company (standard 7.2).';

alter table app_auth.sessions
  add column needs_password_change boolean not null default false,
  add column signed_in_by text check (signed_in_by in ('password', 'code'));
alter table app_auth.sessions drop constraint sessions_revoked_reason_check;
alter table app_auth.sessions add constraint sessions_revoked_reason_check
  check (revoked_reason in ('signed_out', 'idle', 'signed_out_everywhere', 'disabled', 'locked', 'password_changed',
                            'too_many_code_tries', 'ai_disconnected', 'suspended', 'email_changed'));

-- Permission helper for the staff guard below (DL-2891): is this role the Owner role or a copy of
-- it? The guard runs as the signed-in person when they write a staff row directly (a manager
-- adding a receptionist), so they must be able to ask. Like app.role_assignable_by_caller it only
-- reads roles; the sign-in building block app.auth_is_owner_role stays server-only.
create or replace function app.role_is_owner_like(p_role_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  -- Answers only for the caller's own company's roles (review N4); another company's role is "no".
  select exists (select 1 from public.roles r where r.id = p_role_id and r.tenant_id = app.current_tenant_id())
         and app.auth_is_owner_role(p_role_id)
$$;

revoke execute on function app.role_is_owner_like(uuid) from public, anon;
grant execute on function app.role_is_owner_like(uuid) to authenticated, service_role;

-- Staff guard: as before (20261123233000), plus: the new account fields change only through the
-- account actions, and nobody gives the Owner role by a direct write (only the handover does).
create or replace function app.tg_staff_profiles_guard() returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_is_owner  boolean;
  v_is_self   boolean;
begin
  if not app.is_untrusted() or app.is_super_admin() then
    return new;
  end if;

  v_is_owner := app.is_owner();
  v_is_self  := tg_op = 'UPDATE' and old.user_id is not distinct from auth.uid() and old.user_id is not null;

  if tg_op = 'INSERT' then
    if new.status <> 'active' or new.user_id is not null or new.has_location_history_consent
       or new.disabled_at is not null or new.disabled_reason is not null
       or new.force_password_reset or new.suspended_at is not null then
      raise exception 'New staff start Active, unlinked and without consent.' using errcode = '42501';
    end if;
    if not v_is_owner then
      if new.incentive_approver_staff_id is not null then
        raise exception 'Only the Owner can choose the incentive approver.' using errcode = '42501';
      end if;
      new.is_incentive_approval_needed := true;
    end if;
  else
    if not v_is_owner and not v_is_self and not app.role_assignable_by_caller(old.role_id) then
      raise exception 'Only the Owner can edit a person in a manager-level or higher role.' using errcode = '42501';
    end if;
    if new.status is distinct from old.status or new.user_id is distinct from old.user_id
       or new.disabled_at is distinct from old.disabled_at or new.disabled_reason is distinct from old.disabled_reason
       or new.suspended_at is distinct from old.suspended_at or new.suspended_reason is distinct from old.suspended_reason
       or new.force_password_reset is distinct from old.force_password_reset
       or new.released_username is distinct from old.released_username
       or new.username_released_at is distinct from old.username_released_at then
      raise exception 'Status changes only through the account actions.' using errcode = '42501';
    end if;
    -- The email is a sign-in key (email codes, standard 5.4): it changes only through the staff
    -- form's door, which checks reset-link rights (review B1), never by a direct write.
    if new.email is distinct from old.email then
      raise exception 'Change an email in the staff form.' using errcode = '42501';
    end if;
    if new.username is distinct from old.username and not v_is_owner then
      raise exception 'Only the Owner can change a username.' using errcode = '42501';
    end if;
    if new.has_location_history_consent is distinct from old.has_location_history_consent and not v_is_self then
      raise exception 'Only the staff member can give or withdraw location-history consent.' using errcode = '42501';
    end if;
    if (new.is_incentive_approval_needed is distinct from old.is_incentive_approval_needed
        or new.incentive_approver_staff_id is distinct from old.incentive_approver_staff_id) and not v_is_owner then
      raise exception 'Only the Owner can change incentive approval.' using errcode = '42501';
    end if;
    if v_is_self and not v_is_owner
       and (to_jsonb(new) - 'has_location_history_consent' - 'updated_at')
           is distinct from (to_jsonb(old) - 'has_location_history_consent' - 'updated_at') then
      raise exception 'You can change only your own location-history consent here.' using errcode = '42501';
    end if;
  end if;

  if (tg_op = 'INSERT' or new.role_id is distinct from old.role_id) then
    -- The Owner role is given only by a handover with codes from both people (standard 5.6).
    if app.role_is_owner_like(new.role_id)
       and (tg_op = 'INSERT' or not app.role_is_owner_like(old.role_id)) then
      raise exception 'The Owner role is given only by an Owner handover.' using errcode = '42501';
    end if;
    if not v_is_owner then
      if tg_op = 'UPDATE' and v_is_self then
        raise exception 'You cannot change your own role.' using errcode = '42501';
      end if;
      if not app.role_assignable_by_caller(new.role_id) then
        raise exception 'Only the Owner can give a manager-level role, or a role with more than you may give.' using errcode = '42501';
      end if;
    end if;
  end if;
  return new;
end;
$$;

-- The last Owner: as before (20261123233000), and a suspended Owner counts as gone, like a
-- deactivated one (an Owner who is Active or Locked still counts).
create or replace function app.tg_staff_profiles_last_owner() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.status in ('active', 'locked') and app.is_builtin_owner_role(old.role_id)
     and (new.status not in ('active', 'locked') or not app.is_builtin_owner_role(new.role_id)) then
    perform 1 from public.tenants t where t.id = old.tenant_id for update;
    if not exists (
      select 1 from public.staff_profiles sp
      where sp.tenant_id = old.tenant_id and sp.id <> old.id and sp.status in ('active', 'locked')
        and app.is_builtin_owner_role(sp.role_id)) then
      raise exception 'A company always keeps at least one Owner.' using errcode = '23514', hint = 'last_owner';
    end if;
    if old.id = app.current_staff_id() and not exists (
      select 1 from public.staff_profiles sp
      where sp.tenant_id = old.tenant_id and sp.id <> old.id and sp.status = 'active'
        and sp.user_id is not null and app.is_builtin_owner_role(sp.role_id)) then
      raise exception 'Another Owner who can sign in is needed first.' using errcode = '23514', hint = 'last_owner';
    end if;
  end if;
  return new;
end;
$$;

-- ---------------------------------------------------------------------------
-- 3. Must change password: the session reads nothing until it is changed
-- ---------------------------------------------------------------------------

-- As in step 8 (20261211700000), plus: a session that must change its password first reads nothing.
create or replace function app.session_user_id() returns uuid
language sql stable security definer
set search_path = ''
as $$
  select s.user_id
  from app_auth.sessions s
  left join public.tenant_settings ts on ts.tenant_id = s.tenant_id
  left join public.tenant_subscriptions sub on sub.tenant_id = s.tenant_id
  where s.session_id = (select nullif(auth.jwt() ->> 'session_id', '')::uuid)
    and s.user_id = (select auth.uid())
    and s.revoked_at is null
    and (not s.needs_code or s.code_verified_at is not null)
    and not s.needs_password_change
    and s.last_seen_at > now() - make_interval(mins => coalesce(ts.idle_sign_out_minutes, 30) + 2)
    and (s.is_ai_connector or s.created_at > now() - interval '7 days')
    and (sub.status is null or sub.status in ('active', 'read_only')
         or (sub.status = 'scheduled_for_removal' and not coalesce(s.is_ai_connector, false)
             and app.p4_is_company_owner(s.user_id, s.tenant_id)))
$$;
comment on function app.session_user_id() is
  'The signed-in user''s id, but only while their HomeDesk session is live (not ended, not idle, not past 7 days, code entered when needed, no password change waiting) and their company is not paused (DL-1520, DL-2867, DL-2880).';

-- As in step 8, plus 'needs_password' (the gatekeeper then shows only the change-password screen).
create or replace function public.my_session() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_s       app_auth.sessions%rowtype;
  v_idle    integer;
  v_paused  boolean;
  v_export  boolean;
  v_expires timestamptz;
begin
  select * into v_s from app_auth.sessions
  where session_id = app.auth_my_session_id() and user_id = auth.uid();
  if not found then
    return jsonb_build_object('status', 'unknown');
  end if;
  v_idle := coalesce((select ts.idle_sign_out_minutes from public.tenant_settings ts where ts.tenant_id = v_s.tenant_id), 30);
  v_export := v_s.tenant_id is not null and app.tenant_status(v_s.tenant_id) = 'scheduled_for_removal'
              and not coalesce(v_s.is_ai_connector, false) and app.p4_is_company_owner(v_s.user_id, v_s.tenant_id);
  v_paused := app.tenant_paused(v_s.tenant_id) and not v_export;
  v_expires := case when v_s.is_ai_connector then null else v_s.created_at + interval '7 days' end;
  return jsonb_build_object(
    'status', case
      when v_s.revoked_at is not null then 'ended'
      when v_paused then 'ended'
      when v_expires is not null and v_expires <= now() then 'ended'
      when v_s.needs_code and v_s.code_verified_at is null then 'needs_code'
      when v_s.last_seen_at <= now() - make_interval(mins => v_idle) then 'idle'
      when v_s.needs_password_change then 'needs_password'
      else 'live' end,
    'export_only', v_export,
    'ended_reason', case when v_s.revoked_at is not null then v_s.revoked_reason
                         when v_paused then 'company_paused'
                         when v_expires is not null and v_expires <= now() then 'expired' end,
    'kind', v_s.kind,
    'idle_minutes', v_idle,
    'last_seen_at', v_s.last_seen_at,
    'expires_at', v_expires,
    'company_status', case when v_s.tenant_id is null then null else app.tenant_status(v_s.tenant_id) end,
    'modules_off', case when v_s.tenant_id is null then '[]'::jsonb else
      (select coalesce(jsonb_agg(k), '[]'::jsonb) from unnest(app.p4_module_keys() || array['appointments']) as k
       where not app.module_on(v_s.tenant_id, k)) end);
end;
$$;

-- The heartbeat keeps a session waiting for its new password awake too (so the person is not
-- signed out while typing it); everything else as before (20261122200100).
create or replace function public.my_session_touch() returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  update app_auth.sessions s set last_seen_at = now()
  where s.session_id = app.auth_my_session_id() and s.user_id = auth.uid()
    and (app.session_user_id() is not null or (public.my_session() ->> 'status') = 'needs_password');
  return public.my_session();
end;
$$;

-- As in step 8, plus: how the person signed in, and whether a new password is needed first.
create or replace function public.auth_start_session(
  p_portal text, p_user_id uuid, p_session_id uuid, p_ip inet, p_device_label text, p_code_verified boolean
) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_sp         public.staff_profiles%rowtype;
  v_needs_code boolean;
  v_email      text;
  v_code       jsonb;
  v_landing    text;
begin
  perform app.auth_note_visitor_ip(p_ip);
  if p_portal = 'staff' then
    select * into v_sp from public.staff_profiles where user_id = p_user_id and status = 'active';
    if not found then
      raise exception 'This account cannot sign in.' using errcode = '42501';
    end if;
    -- A code alone never starts a session in a password-plus-code company (DL-2895).
    if p_code_verified and (select ts.sign_in_method from public.tenant_settings ts
                            where ts.tenant_id = v_sp.tenant_id) = 'password_email_otp' then
      raise exception 'This account cannot sign in.' using errcode = '42501';
    end if;
    v_needs_code := coalesce(app.auth_staff_needs_code(v_sp.id), false);
    v_email := v_sp.email;
    v_landing := app.auth_landing(v_sp.id);
    insert into app_auth.sessions (session_id, user_id, kind, tenant_id, staff_id, needs_code, code_verified_at,
                                   ip_address, device_label, needs_password_change, signed_in_by)
    values (p_session_id, p_user_id, 'staff', v_sp.tenant_id, v_sp.id, v_needs_code or p_code_verified,
            case when p_code_verified then now() end, p_ip, left(p_device_label, 200),
            v_sp.force_password_reset, case when p_code_verified then 'code' else 'password' end);
    perform app.log_activity(v_sp.tenant_id, 'access.sign_in.succeeded', 'staff_profiles', v_sp.id, null, null,
                             jsonb_build_object('session_started', true,
                                                'by', case when p_code_verified then 'code' else 'password' end));
  elsif p_portal = 'platform' then
    select pl.email into v_email
    from app_auth.platform_logins pl join public.platform_admins pa on pa.user_id = pl.user_id
    where pl.user_id = p_user_id and pa.is_active and pl.locked_at is null;
    if not found then
      raise exception 'This account cannot sign in.' using errcode = '42501';
    end if;
    v_needs_code := true;
    v_landing := 'platform';
    insert into app_auth.sessions (session_id, user_id, kind, needs_code, code_verified_at, ip_address, device_label,
                                   signed_in_by)
    values (p_session_id, p_user_id, 'platform', true, case when p_code_verified then now() end, p_ip,
            left(p_device_label, 200), 'password');
  else
    raise exception 'Unknown sign-in portal.' using errcode = '22023';
  end if;

  if v_needs_code and not p_code_verified then
    if not app.auth_code_quota_ok('session', p_user_id) then
      return jsonb_build_object('needs_code', true, 'too_many_codes', true, 'landing', v_landing);
    end if;
    v_code := app.auth_issue_code(p_user_id, p_session_id, p_ip);
    return jsonb_build_object('needs_code', true, 'code', v_code ->> 'code', 'email', v_email, 'landing', v_landing,
                              'needs_password', v_sp.force_password_reset);
  end if;
  return jsonb_build_object('needs_code', false, 'landing', v_landing,
                            'needs_password', coalesce(v_sp.force_password_reset, false));
end;
$$;

-- The new password for a session that must change it (server only: the server passes the session
-- id from the person's verified sign-in token). Outcomes: ok, not_needed, same_as_before, or a
-- password problem. Every other session of the person ends; this one goes on.
create or replace function public.auth_set_new_password(p_session_id uuid, p_password text, p_ip inet) returns text
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_s       app_auth.sessions%rowtype;
  v_idle    integer;
  v_hash    text;
  v_problem text;
begin
  perform app.auth_note_visitor_ip(p_ip);
  select * into v_s from app_auth.sessions where session_id = p_session_id for update;
  if not found then
    return 'not_needed';
  end if;
  v_idle := coalesce((select ts.idle_sign_out_minutes from public.tenant_settings ts where ts.tenant_id = v_s.tenant_id), 30);
  if v_s.kind <> 'staff' or v_s.revoked_at is not null or not v_s.needs_password_change
     or (v_s.needs_code and v_s.code_verified_at is null)
     or v_s.created_at <= now() - interval '7 days'
     or v_s.last_seen_at <= now() - make_interval(mins => v_idle)
     or app.tenant_paused(v_s.tenant_id)
     or not exists (select 1 from public.staff_profiles sp where sp.id = v_s.staff_id and sp.status = 'active') then
    return 'not_needed';
  end if;
  v_problem := app.auth_password_problem(p_password);
  if v_problem is not null then
    return v_problem;
  end if;
  select c.password_hash into v_hash from app_auth.credentials c where c.user_id = v_s.user_id;
  if v_hash is not null and extensions.crypt(left(p_password, 200), v_hash) = v_hash then
    return 'same_as_before';
  end if;
  perform app.auth_store_password(v_s.user_id, p_password);
  update public.staff_profiles set force_password_reset = false where id = v_s.staff_id;
  update app_auth.sessions set needs_password_change = false, last_seen_at = now() where session_id = p_session_id;
  update app_auth.sign_in_state set failed_password_count = 0, updated_at = now() where user_id = v_s.user_id;
  perform app.auth_revoke_sessions(v_s.user_id, 'password_changed', p_session_id);
  perform app.auth_act_as_session(p_session_id);
  perform app.log_activity(v_s.tenant_id, 'access.staff.password_changed', 'staff_profiles', v_s.staff_id,
                           null, null, jsonb_build_object('asked_by_manager', true));
  return 'ok';
end;
$$;

revoke execute on function public.auth_set_new_password(uuid, text, inet) from public, anon, authenticated;
grant execute on function public.auth_set_new_password(uuid, text, inet) to service_role;

-- ---------------------------------------------------------------------------
-- 4. Forgot password: a fresh code sign-in may set a new password without the old one
-- ---------------------------------------------------------------------------

-- True while the signed-in person's session began with an email code less than 15 minutes ago,
-- and never in a password-plus-code company (there a forgotten password needs a reset link from a
-- manager, DL-2895).
create or replace function app.auth_session_is_recovery(p_session_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (select 1 from app_auth.sessions s
                 join public.tenant_settings ts on ts.tenant_id = s.tenant_id
                 where s.session_id = p_session_id and s.kind = 'staff' and s.signed_in_by = 'code'
                   and s.code_verified_at > now() - interval '15 minutes'
                   and ts.sign_in_method <> 'password_email_otp')
$$;

-- For the My profile screen: may the person leave out the current password right now?
create or replace function public.my_password_recovery() returns boolean
language sql stable security definer
set search_path = ''
as $$
  select app.session_user_id() is not null and app.auth_session_is_recovery(app.auth_my_session_id())
$$;

revoke execute on function app.auth_session_is_recovery(uuid), public.my_password_recovery() from public, anon;
grant execute on function public.my_password_recovery() to authenticated;

-- Own password change: as before (20261122200300), and within 15 minutes of signing in with an
-- email code (Forgot password) the current password is not asked for (standard 5.4, DL-2881).
create or replace function public.auth_change_own_password(
  p_session_id uuid, p_current_password text, p_password text, p_ip inet
) returns text
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_user_id  uuid := app.auth_act_as_session(p_session_id);
  v_staff_id uuid := app.current_staff_id();
  v_recovery boolean := app.auth_session_is_recovery(p_session_id);
  v_hash     text;
  v_problem  text;
begin
  perform app.auth_note_visitor_ip(p_ip);
  if v_staff_id is null or not coalesce((select ts.is_own_password_change_allowed from public.tenant_settings ts
                                         where ts.tenant_id = app.current_tenant_id()), false) then
    return 'forbidden';
  end if;
  insert into app_auth.sign_in_state (user_id) values (v_user_id) on conflict (user_id) do nothing;
  perform 1 from app_auth.sign_in_state where user_id = v_user_id for update;
  select c.password_hash into v_hash from app_auth.credentials c where c.user_id = v_user_id;
  if not v_recovery and (v_hash is null
     or extensions.crypt(left(coalesce(p_current_password, ''), 200), v_hash) is distinct from v_hash) then
    perform app.auth_record_address_failure(p_ip);
    perform app.auth_count_failure(v_user_id);
    return 'wrong_current';
  end if;
  v_problem := app.auth_password_problem(p_password);
  if v_problem is not null then
    return v_problem;
  end if;
  perform app.auth_store_password(v_user_id, p_password);
  update app_auth.sign_in_state set failed_password_count = 0, updated_at = now() where user_id = v_user_id;
  perform app.auth_revoke_sessions(v_user_id, 'password_changed', p_session_id);
  perform app.log_activity(app.current_tenant_id(), 'access.staff.password_changed', 'staff_profiles', v_staff_id,
                           null, null, case when v_recovery then jsonb_build_object('after_code_sign_in', true) end);
  return 'ok';
end;
$$;

-- ---------------------------------------------------------------------------
-- 1 and 3. The account actions: suspend, unsuspend, ask for a new password
-- ---------------------------------------------------------------------------

-- Disable: as before (20261122200300); a suspended person may be disabled too.
create or replace function public.access_disable(p_staff_id uuid, p_reason text) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_sp public.staff_profiles%rowtype := app.auth_target_staff(p_staff_id, 'access.manage_staff');
begin
  if char_length(btrim(coalesce(p_reason, ''))) < 3 then
    raise exception 'Give a reason.' using errcode = '22023';
  end if;
  if app.auth_is_owner_role(v_sp.role_id) and not app.is_super_admin() then
    raise exception 'Only the HomeDesk super admin can disable an Owner.' using errcode = '42501';
  end if;
  if v_sp.status = 'disabled' then
    raise exception 'This account is already disabled.' using errcode = '22023';
  end if;
  update public.staff_profiles
  set status = 'disabled', disabled_at = now(), disabled_reason = left(btrim(p_reason), 500),
      suspended_at = null, suspended_reason = null
  where id = v_sp.id;
  if v_sp.user_id is not null then
    perform app.auth_revoke_sessions(v_sp.user_id, 'disabled');
  end if;
  update app_auth.one_time_links set cancelled_at = now()
  where staff_id = v_sp.id and used_at is null and cancelled_at is null;
  perform app.log_activity(v_sp.tenant_id, 'access.staff.disabled', 'staff_profiles', v_sp.id, null,
                           jsonb_build_object('status', v_sp.status),
                           jsonb_build_object('status', 'disabled', 'reason', left(btrim(p_reason), 500)));
end;
$$;

-- Suspend: Active or Locked -> Suspended, with a reason. Ends every session at once. Whoever may
-- manage the person; an Owner only by the HomeDesk super admin (as Disable).
create or replace function public.access_suspend(p_staff_id uuid, p_reason text) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_sp public.staff_profiles%rowtype := app.auth_target_staff(p_staff_id, 'access.manage_staff');
begin
  if char_length(btrim(coalesce(p_reason, ''))) < 3 then
    raise exception 'Give a reason.' using errcode = '22023';
  end if;
  if app.auth_is_owner_role(v_sp.role_id) and not app.is_super_admin() then
    raise exception 'Only the HomeDesk super admin can suspend an Owner.' using errcode = '42501';
  end if;
  if v_sp.status not in ('active', 'locked') then
    raise exception 'Only an active or locked account can be suspended.' using errcode = '22023';
  end if;
  update public.staff_profiles
  set status = 'suspended', suspended_at = now(), suspended_reason = left(btrim(p_reason), 500)
  where id = v_sp.id;
  if v_sp.user_id is not null then
    perform app.auth_revoke_sessions(v_sp.user_id, 'suspended');
  end if;
  perform app.log_activity(v_sp.tenant_id, 'access.staff.suspended', 'staff_profiles', v_sp.id, null,
                           jsonb_build_object('status', v_sp.status),
                           jsonb_build_object('status', 'suspended', 'reason', left(btrim(p_reason), 500)));
end;
$$;

-- Unsuspend: Suspended -> Active, with a reason. The run of wrong tries starts again.
create or replace function public.access_unsuspend(p_staff_id uuid, p_reason text) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_sp public.staff_profiles%rowtype := app.auth_target_staff(p_staff_id, 'access.manage_staff');
begin
  if char_length(btrim(coalesce(p_reason, ''))) < 3 then
    raise exception 'Give a reason.' using errcode = '22023';
  end if;
  if v_sp.status <> 'suspended' then
    raise exception 'This account is not suspended.' using errcode = '22023';
  end if;
  update public.staff_profiles set status = 'active', suspended_at = null, suspended_reason = null where id = v_sp.id;
  if v_sp.user_id is not null then
    update app_auth.sign_in_state set failed_password_count = 0, updated_at = now() where user_id = v_sp.user_id;
  end if;
  perform app.log_activity(v_sp.tenant_id, 'access.staff.unsuspended', 'staff_profiles', v_sp.id, null,
                           jsonb_build_object('status', 'suspended'),
                           jsonb_build_object('status', 'active', 'reason', left(btrim(p_reason), 500)));
end;
$$;

-- Must change password at the next screen (on) or not (off). Whoever may issue reset links for the
-- person. Sessions already open are sent to the change-password screen at once.
create or replace function public.access_force_password(p_staff_id uuid, p_on boolean) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_sp public.staff_profiles%rowtype := app.auth_target_staff(p_staff_id, 'access.issue_reset_links');
begin
  if app.auth_is_owner_role(v_sp.role_id) and not app.is_super_admin() then
    raise exception 'Only the HomeDesk super admin can ask an Owner for a new password.' using errcode = '42501';
  end if;
  if v_sp.status = 'disabled' or (p_on and v_sp.user_id is null) then
    raise exception 'This person has no sign-in to change.' using errcode = '22023';
  end if;
  if v_sp.force_password_reset = p_on then
    return;
  end if;
  update public.staff_profiles set force_password_reset = p_on where id = v_sp.id;
  if v_sp.user_id is not null then
    update app_auth.sessions set needs_password_change = p_on
    where user_id = v_sp.user_id and revoked_at is null and not is_ai_connector;
  end if;
  perform app.log_activity(v_sp.tenant_id,
                           case when p_on then 'access.staff.password_change_asked' else 'access.staff.password_change_cancelled' end,
                           'staff_profiles', v_sp.id, null,
                           jsonb_build_object('force_password_reset', v_sp.force_password_reset),
                           jsonb_build_object('force_password_reset', p_on));
end;
$$;

revoke execute on function public.access_suspend(uuid, text), public.access_unsuspend(uuid, text),
  public.access_force_password(uuid, boolean) from public, anon, authenticated;

-- The one entry point for account actions: as before (20261122200300), plus the new actions.
create or replace function public.access_action(
  p_session_id uuid, p_ip inet, p_action text, p_staff_id uuid, p_reason text default null
) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  case p_action
    when 'unblock' then perform public.access_unblock(p_staff_id);
    when 'disable' then perform public.access_disable(p_staff_id, p_reason);
    when 'reenable' then perform public.access_reenable(p_staff_id, p_reason);
    when 'suspend' then perform public.access_suspend(p_staff_id, p_reason);
    when 'unsuspend' then perform public.access_unsuspend(p_staff_id, p_reason);
    when 'force_password' then perform public.access_force_password(p_staff_id, true);
    when 'cancel_force_password' then perform public.access_force_password(p_staff_id, false);
    when 'sign_out_everywhere' then
      return jsonb_build_object('ok', true, 'sessions_ended', public.access_sign_out_everywhere(p_staff_id));
    when 'link' then return public.access_issue_link(p_staff_id);
    else raise exception 'Unknown action.' using errcode = '22023';
  end case;
  return jsonb_build_object('ok', true);
end;
$$;

-- ---------------------------------------------------------------------------
-- 5. The staff form door
-- ---------------------------------------------------------------------------

-- As in standard step 5 (20261211100000), plus: the new username rule (and a username a super
-- admin has is taken too); email required and unique across HomeDesk; employee ID; and the Owner
-- role only through a handover.
create or replace function app.admin_save_staff(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_me        uuid := app.current_staff_id();
  v_tenant    uuid := app.current_tenant_id();
  v_is_owner  boolean := app.is_owner();
  v_visible   uuid[] := app.visible_branch_ids();
  v_settings  public.tenant_settings%rowtype;
  v_old       public.staff_profiles%rowtype;
  v_id        uuid;
  v_is_new    boolean;
  v_name      text := app.admin_text(p, 'full_name');
  v_username  text := lower(app.admin_text(p, 'username'));
  v_mobile    text := btrim(coalesce(p ->> 'mobile', ''));
  v_email     text := lower(app.admin_text(p, 'email'));
  v_employee  text := app.admin_text(p, 'employee_id');
  v_role      uuid := (p ->> 'role_id')::uuid;
  v_branches  uuid[] := app.admin_uuid_list(p -> 'branch_ids');
  v_joined    date := nullif(p ->> 'joined_on', '')::date;
  v_approval  boolean := coalesce((p ->> 'is_incentive_approval_needed')::boolean, true);
  v_approver  uuid := nullif(p ->> 'incentive_approver_staff_id', '')::uuid;
  v_before    uuid[];
  v_after     uuid[];
  v_role_changed boolean;
  v_constraint text;
begin
  if v_me is null then
    perform app.admin_fail('not_signed_in', 'Not signed in.', '42501');
  end if;
  if not app.has_permission('access.manage_staff') then
    perform app.admin_fail('not_allowed', 'You may not manage staff.', '42501');
  end if;
  select * into v_settings from public.tenant_settings where tenant_id = v_tenant;

  v_is_new := p ->> 'staff_id' is null;
  if not v_is_new then
    v_id := (p ->> 'staff_id')::uuid;
    select * into v_old from public.staff_profiles where id = v_id and tenant_id = v_tenant for update;
    if not found or not (v_is_owner or app.can_see_staff(v_id)) then
      perform app.admin_fail('staff_invalid', 'That staff member is not one you manage.', '42501');
    end if;
    if not v_is_owner and v_id <> v_me and not app.role_assignable_by_caller(v_old.role_id) then
      perform app.admin_fail('not_allowed', 'Only the Owner can edit this person.', '42501');
    end if;
    if v_id = v_me and not v_is_owner then
      perform app.admin_fail('own_profile', 'Change your own details in My profile.', '42501');
    end if;
  end if;

  -- Fields (section 4.2, standard 5.1 and 7.2)
  if v_name is null or char_length(v_name) not between 2 and 120 then
    perform app.admin_fail('name_invalid', 'Give a full name of 2 to 120 characters.');
  end if;
  if v_is_new or v_is_owner then
    if not app.username_is_valid(v_username) then
      perform app.admin_fail('username_invalid',
        'Usernames are 3 to 30 lowercase letters, numbers, dots, dashes or underscores, starting and ending with a letter or number.');
    end if;
    if exists (select 1 from public.staff_profiles s where s.username = v_username and s.id is distinct from v_id)
       or exists (select 1 from app_auth.platform_logins pl where pl.username = v_username) then
      perform app.admin_fail('username_taken', 'That username is taken.');
    end if;
  else
    v_username := v_old.username;
  end if;
  v_mobile := app.normalise_phone(v_mobile, v_settings.phone_country_code);
  if v_mobile is null or not app.phone_is_valid(v_mobile, v_settings.phone_country_code) then
    perform app.admin_fail('mobile_invalid', 'Give a valid mobile number.');
  end if;
  if v_email is null then
    perform app.admin_fail('email_required', 'Give an email address: it is needed to sign in with an email code.');
  end if;
  if char_length(v_email) > 254 or v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    perform app.admin_fail('email_invalid', 'Give a valid email address.');
  end if;
  if exists (select 1 from public.staff_profiles s where lower(s.email) = v_email and s.id is distinct from v_id) then
    perform app.admin_fail('email_taken', 'Another person already has this email address.');
  end if;
  -- The email signs the person in with a code (standard 5.4), so changing it needs the same
  -- rights as a password link (review B1): the Owner, or someone who may issue reset links for
  -- the person. An Owner's email only the Owner themselves (here) or the super admin changes.
  if not v_is_new and v_email is distinct from lower(v_old.email) then
    if app.auth_is_owner_role(v_old.role_id) and v_id <> v_me then
      perform app.admin_fail('email_owner_only',
        'Only that Owner, or the HomeDesk super admin, can change an Owner''s email.', '42501');
    end if;
    if not v_is_owner and not app.has_permission('access.issue_reset_links') then
      perform app.admin_fail('email_not_allowed',
        'Changing someone''s email needs the right to send password links.', '42501');
    end if;
  end if;
  if v_employee is not null and char_length(v_employee) > 30 then
    perform app.admin_fail('employee_id_invalid', 'Employee IDs are up to 30 characters.');
  end if;
  if v_employee is not null and exists (
       select 1 from public.staff_profiles s
       where s.tenant_id = v_tenant and lower(s.employee_id) = lower(v_employee) and s.id is distinct from v_id) then
    perform app.admin_fail('employee_id_taken', 'Another person in this company has this employee ID.');
  end if;

  -- Role (section 4.2: OW any; others any role they may give, never their own). The Owner role
  -- itself is given only by an Owner handover (standard 5.6).
  if v_role is null or not exists (select 1 from public.roles r
                                   where r.id = v_role and r.tenant_id = v_tenant and r.is_active) then
    perform app.admin_fail('role_invalid', 'Choose an active role.');
  end if;
  v_role_changed := v_is_new or v_role is distinct from v_old.role_id;
  if v_role_changed then
    if not v_is_new and v_id = v_me and not v_is_owner then
      perform app.admin_fail('own_role', 'You cannot change your own role.', '42501');
    end if;
    if not app.role_assignable_by_caller(v_role) then
      perform app.admin_fail('role_not_assignable', 'Only the Owner can give this role.', '42501');
    end if;
    if app.auth_is_owner_role(v_role) and (v_is_new or not app.auth_is_owner_role(v_old.role_id)) then
      perform app.admin_fail('owner_by_handover', 'Make someone an Owner with "Make Owner" on their page.');
    end if;
  end if;

  -- Branches: at least one; a manager adds or removes only branches they see, and keeps the
  -- person's other branches as they are.
  if exists (select 1 from unnest(v_branches) b(id)
             where not exists (select 1 from public.branches x
                               where x.id = b.id and x.tenant_id = v_tenant and x.is_active)) then
    perform app.admin_fail('branch_invalid', 'Choose active branches of this company.');
  end if;
  if not v_is_owner and exists (select 1 from unnest(v_branches) b(id) where not (b.id = any (v_visible))) then
    perform app.admin_fail('branch_invalid', 'You can only give branches you manage.', '42501');
  end if;
  if not v_is_new then
    select coalesce(array_agg(sb.branch_id), '{}') into v_before
    from public.staff_branches sb where sb.staff_id = v_id and sb.is_active;
  else
    v_before := '{}';
  end if;
  v_after := array(
    select distinct x from unnest(
      v_branches
      || case when v_is_owner then '{}'::uuid[]
              else array(select b from unnest(v_before) b where not (b = any (v_visible))) end) x);
  if cardinality(v_after) = 0 then
    perform app.admin_fail('branches_required', 'Choose at least one branch.');
  end if;

  -- Incentive approval: Owner only (section 4.2); a manager's new staff get the defaults.
  if v_approver is not null and not exists (
       select 1 from public.staff_profiles s where s.id = v_approver and s.tenant_id = v_tenant and s.status <> 'disabled') then
    perform app.admin_fail('approver_invalid', 'Choose an approver of this company.');
  end if;
  if not v_is_owner then
    if v_is_new then
      v_approval := true;
      v_approver := null;
    else
      v_approval := v_old.is_incentive_approval_needed;
      v_approver := v_old.incentive_approver_staff_id;
    end if;
  end if;

  if v_is_new then
    insert into public.staff_profiles
      (tenant_id, full_name, username, mobile, email, employee_id, role_id, joined_on,
       is_incentive_approval_needed, incentive_approver_staff_id)
    values
      (v_tenant, v_name, v_username, v_mobile, v_email, v_employee, v_role, coalesce(v_joined, current_date),
       v_approval, v_approver)
    returning id into v_id;
  else
    -- A deactivated person whose username was freed gets a new one here (Owner only).
    update public.staff_profiles
    set full_name = v_name, username = v_username, mobile = v_mobile, email = v_email, employee_id = v_employee,
        role_id = v_role, joined_on = coalesce(v_joined, v_old.joined_on), is_incentive_approval_needed = v_approval,
        incentive_approver_staff_id = v_approver,
        username_released_at = case when v_username is null then v_old.username_released_at end
    where id = v_id;
    -- A changed email ends the person's sessions and any code waiting for them (review B1), except
    -- the Owner's own current session when they change their own email.
    if v_email is distinct from lower(v_old.email) then
      update app_auth.sign_in_codes set cancelled_at = now()
      where used_at is null and cancelled_at is null
        and ((v_old.user_id is not null and user_id = v_old.user_id) or staff_id = v_id);
      if v_old.user_id is not null then
        perform app.auth_revoke_sessions(v_old.user_id, 'email_changed',
                                         case when v_id = v_me then app.auth_my_session_id() end);
      end if;
    end if;
  end if;

  insert into public.staff_branches (tenant_id, staff_id, branch_id)
  select v_tenant, v_id, b from unnest(v_after) b
  on conflict (staff_id, branch_id) do update set is_active = true
    where public.staff_branches.is_active is distinct from true;
  update public.staff_branches set is_active = false
  where staff_id = v_id and is_active and not (branch_id = any (v_after));

  if not v_is_new and (v_role_changed
       or (select coalesce(array_agg(x order by x), '{}') from unnest(v_before) x)
          is distinct from (select coalesce(array_agg(x order by x), '{}') from unnest(v_after) x)) then
    perform app.notify(v_tenant, v_id, 'access.role_changed',
      jsonb_build_object('role', (select r.name from public.roles r where r.id = v_role)),
      'staff_profiles', v_id, '/me');
  end if;
  return jsonb_build_object('staff_id', v_id);
exception
  when unique_violation then
    get stacked diagnostics v_constraint = constraint_name;
    if v_constraint = 'staff_profiles_email_key' then
      perform app.admin_fail('email_taken', 'Another person already has this email address.');
    elsif v_constraint = 'staff_profiles_employee_id_key' then
      perform app.admin_fail('employee_id_taken', 'Another person in this company has this employee ID.');
    end if;
    perform app.admin_fail('username_taken', 'That username is taken.');
end;
$function$;

-- ---------------------------------------------------------------------------
-- 6. Owner handover
-- ---------------------------------------------------------------------------

create table public.owner_handovers (
  id                 uuid primary key default gen_random_uuid(),
  tenant_id          uuid not null references public.tenants (id) on delete restrict,
  from_staff_id      uuid not null,
  to_staff_id        uuid not null,
  -- grant: the receiver becomes another Owner; transfer: the receiver becomes Owner and the
  -- person who started moves to from_new_role_id.
  kind               text not null check (kind in ('grant', 'transfer')),
  from_new_role_id   uuid,
  status             text not null default 'confirming'
                       check (status in ('confirming', 'waiting_receiver', 'done', 'cancelled', 'declined')),
  from_confirmed_at  timestamptz,
  to_confirmed_at    timestamptz,
  ended_at           timestamptz,
  expires_at         timestamptz not null,
  created_at         timestamptz not null default now(),
  created_by         uuid,
  updated_at         timestamptz,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, from_staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, to_staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, from_new_role_id) references public.roles (tenant_id, id) on delete restrict,
  check (from_staff_id <> to_staff_id),
  check ((kind = 'transfer') = (from_new_role_id is not null)),
  check ((status in ('confirming', 'waiting_receiver')) = (ended_at is null))
);

create index owner_handovers_tenant_idx on public.owner_handovers (tenant_id, created_at desc);
create index owner_handovers_from_idx on public.owner_handovers (tenant_id, from_staff_id);
create index owner_handovers_to_idx on public.owner_handovers (tenant_id, to_staff_id);
create index owner_handovers_role_idx on public.owner_handovers (tenant_id, from_new_role_id);
create index owner_handovers_created_by_idx on public.owner_handovers (tenant_id, created_by);
create trigger owner_handovers_row_defaults before insert or update on public.owner_handovers
  for each row execute function app.tg_row_defaults();
-- One handover at a time per company.
create unique index owner_handovers_one_open on public.owner_handovers (tenant_id)
  where status in ('confirming', 'waiting_receiver');

comment on table public.owner_handovers is
  'Owner handovers (standard 5.6): the Owner confirms with an email code, the receiver with their own. Written only by public.owner_handover_action.';

alter table public.owner_handovers enable row level security;
revoke all on public.owner_handovers from public, anon, authenticated;
grant select on public.owner_handovers to authenticated;
create policy owner_handovers_select on public.owner_handovers for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and ((select app.is_owner()) or to_staff_id = (select app.current_staff_id())))
         or (select app.is_super_admin()));

alter table app_auth.sign_in_codes
  add column handover_id uuid references public.owner_handovers (id) on delete restrict;
alter table app_auth.sign_in_codes drop constraint sign_in_codes_purpose_check;
alter table app_auth.sign_in_codes
  add constraint sign_in_codes_purpose_check check (purpose in ('sign_in', 'handover_from', 'handover_to')),
  add constraint sign_in_codes_handover check ((purpose = 'sign_in') = (handover_id is null));
create index sign_in_codes_handover_idx on app_auth.sign_in_codes (handover_id) where handover_id is not null;

-- A handover code for one side (at most 3 per side, 30 seconds apart, within the person's 3 codes
-- in 5 minutes). Returns the code once, or an outcome: wait, too_many, too_many_codes.
create or replace function app.owner_handover_code(p_handover_id uuid, p_purpose text, p_user_id uuid, p_ip inet)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_code text;
begin
  if (select count(*) from app_auth.sign_in_codes c where c.handover_id = p_handover_id and c.purpose = p_purpose) >= 3 then
    return jsonb_build_object('outcome', 'too_many');
  end if;
  if exists (select 1 from app_auth.sign_in_codes c
             where c.handover_id = p_handover_id and c.purpose = p_purpose and c.created_at > now() - interval '30 seconds') then
    return jsonb_build_object('outcome', 'wait');
  end if;
  if not app.auth_code_quota_ok('handover', p_user_id) then
    return jsonb_build_object('outcome', 'too_many_codes');
  end if;
  update app_auth.sign_in_codes set cancelled_at = now()
  where handover_id = p_handover_id and purpose = p_purpose and used_at is null and cancelled_at is null;
  v_code := app.auth_new_code();
  insert into app_auth.sign_in_codes (user_id, code_hash, expires_at, ip_address, purpose, handover_id)
  values (p_user_id, extensions.crypt(v_code, extensions.gen_salt('bf', 6)), now() + interval '10 minutes', p_ip,
          p_purpose, p_handover_id);
  return jsonb_build_object('outcome', 'sent', 'code', v_code);
end;
$$;

-- Checks the latest code of one side: ok, wrong, expired, too_many.
create or replace function app.owner_handover_check(p_handover_id uuid, p_purpose text, p_code text, p_ip inet)
returns text
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_code_id uuid;
begin
  select c.id into v_code_id from app_auth.sign_in_codes c
  where c.handover_id = p_handover_id and c.purpose = p_purpose and c.used_at is null and c.cancelled_at is null
  order by c.created_at desc limit 1;
  return app.auth_check_code(v_code_id, p_code, p_ip);
end;
$$;

-- The Owner handover door (server only, with the caller's session and verified address).
-- Actions and values:
--   start {to_staff_id, kind, from_new_role_id}  Owner: begins, a code goes to the Owner's email
--   resend_from {handover_id}                     Owner: a fresh code
--   confirm_from {handover_id, code}              Owner: the code; the receiver is told
--   send_to {handover_id}                         receiver: a code to their own email
--   confirm_to {handover_id, code}                receiver: the code; the handover is done
--   cancel {handover_id}                          Owner who started: cancels; receiver: declines
-- Answers {outcome, ...}; refusals raise with a hint key, like the other doors.
create or replace function public.owner_handover_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_me       public.staff_profiles%rowtype;
  v_to       public.staff_profiles%rowtype;
  v_from     public.staff_profiles%rowtype;
  v_h        public.owner_handovers%rowtype;
  v_kind     text := p_args ->> 'kind';
  v_role     uuid;
  v_owner_role uuid;
  v_out      jsonb;
  v_check    text;
  v_recipient uuid;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  select * into v_me from public.staff_profiles where id = app.current_staff_id();
  if v_me.id is null then
    perform app.admin_fail('not_signed_in', 'Not signed in.', '42501');
  end if;
  if p_action <> 'start' then
    select * into v_h from public.owner_handovers
    where id = nullif(p_args ->> 'handover_id', '')::uuid and tenant_id = v_me.tenant_id for update;
    if v_h.id is null or v_h.status not in ('confirming', 'waiting_receiver') then
      perform app.admin_fail('handover_gone', 'This handover is no longer open.', '22023');
    end if;
    if v_h.expires_at <= now() and p_action <> 'cancel' then
      update public.owner_handovers set status = 'cancelled', ended_at = now() where id = v_h.id;
      return jsonb_build_object('outcome', 'expired');
    end if;
  end if;

  case p_action
  when 'start' then
    if not app.is_owner() then
      perform app.admin_fail('not_allowed', 'Only an Owner can make someone an Owner.', '42501');
    end if;
    if v_me.email is null then
      perform app.admin_fail('no_email', 'Add your own email address first: the code goes there.', '22023');
    end if;
    select * into v_to from public.staff_profiles
    where id = nullif(p_args ->> 'to_staff_id', '')::uuid and tenant_id = v_me.tenant_id;
    if v_to.id is null or v_to.id = v_me.id or v_to.status <> 'active' or v_to.user_id is null
       or v_to.email is null or app.auth_is_owner_role(v_to.role_id) then
      perform app.admin_fail('target_invalid',
        'This person must be active, already signed in once, have an email address, and not be an Owner.', '22023');
    end if;
    if v_kind is null or v_kind not in ('grant', 'transfer') then
      perform app.admin_fail('value_invalid', 'Choose add or hand over.', '22023');
    end if;
    if v_kind = 'transfer' then
      v_role := nullif(p_args ->> 'from_new_role_id', '')::uuid;
      if v_role is null or app.auth_is_owner_role(v_role) or not exists (
           select 1 from public.roles r where r.id = v_role and r.tenant_id = v_me.tenant_id and r.is_active) then
        perform app.admin_fail('role_invalid', 'Choose the role you will have afterwards.', '22023');
      end if;
    end if;
    -- An earlier open handover the same Owner started is replaced; another Owner's blocks this one.
    update public.owner_handovers set status = 'cancelled', ended_at = now()
    where tenant_id = v_me.tenant_id and status in ('confirming', 'waiting_receiver')
      and (from_staff_id = v_me.id or expires_at <= now());
    if exists (select 1 from public.owner_handovers h
               where h.tenant_id = v_me.tenant_id and h.status in ('confirming', 'waiting_receiver')) then
      perform app.admin_fail('handover_open', 'Another Owner has a handover waiting. Ask them to finish or cancel it.', '22023');
    end if;
    insert into public.owner_handovers (tenant_id, from_staff_id, to_staff_id, kind, from_new_role_id, expires_at,
                                        created_by)
    values (v_me.tenant_id, v_me.id, v_to.id, v_kind, v_role, now() + interval '24 hours', v_me.id)
    returning * into v_h;
    v_out := app.owner_handover_code(v_h.id, 'handover_from', v_me.user_id, p_ip);
    perform app.log_activity(v_me.tenant_id, 'access.owner_handover.started', 'owner_handovers', v_h.id, null, null,
                             jsonb_build_object('kind', v_kind, 'to_staff_id', v_to.id));
    return v_out || jsonb_build_object('handover_id', v_h.id, 'email', v_me.email);

  when 'resend_from' then
    if v_h.from_staff_id <> v_me.id or v_h.status <> 'confirming' then
      perform app.admin_fail('not_allowed', 'This is not your handover to confirm.', '42501');
    end if;
    return app.owner_handover_code(v_h.id, 'handover_from', v_me.user_id, p_ip)
           || jsonb_build_object('handover_id', v_h.id, 'email', v_me.email);

  when 'confirm_from' then
    if v_h.from_staff_id <> v_me.id or v_h.status <> 'confirming' or not app.is_owner() then
      perform app.admin_fail('not_allowed', 'This is not your handover to confirm.', '42501');
    end if;
    v_check := app.owner_handover_check(v_h.id, 'handover_from', p_args ->> 'code', p_ip);
    if v_check = 'ok' then
      update public.owner_handovers set status = 'waiting_receiver', from_confirmed_at = now() where id = v_h.id;
      perform app.notify(v_me.tenant_id, v_h.to_staff_id, 'access.owner_handover_waiting',
                         jsonb_build_object('staff_name', v_me.full_name), 'owner_handovers', v_h.id, '/owner-handover');
      perform app.log_activity(v_me.tenant_id, 'access.owner_handover.confirmed_by_owner', 'owner_handovers', v_h.id,
                               null, null, null);
    end if;
    return jsonb_build_object('outcome', v_check);

  when 'send_to' then
    if v_h.to_staff_id <> v_me.id or v_h.status <> 'waiting_receiver' then
      perform app.admin_fail('not_allowed', 'This handover is not waiting for you.', '42501');
    end if;
    if v_me.email is null then
      perform app.admin_fail('no_email', 'Your account has no email address for the code.', '22023');
    end if;
    return app.owner_handover_code(v_h.id, 'handover_to', v_me.user_id, p_ip)
           || jsonb_build_object('handover_id', v_h.id, 'email', v_me.email);

  when 'confirm_to' then
    if v_h.to_staff_id <> v_me.id or v_h.status <> 'waiting_receiver' then
      perform app.admin_fail('not_allowed', 'This handover is not waiting for you.', '42501');
    end if;
    v_check := app.owner_handover_check(v_h.id, 'handover_to', p_args ->> 'code', p_ip);
    if v_check <> 'ok' then
      return jsonb_build_object('outcome', v_check);
    end if;
    -- Both people must still be who they were: the Owner still an Owner, the receiver still active.
    select * into v_from from public.staff_profiles where id = v_h.from_staff_id for update;
    if v_from.status not in ('active', 'locked') or not app.auth_is_owner_role(v_from.role_id) or v_me.status <> 'active'
       or (v_h.kind = 'transfer' and not exists (select 1 from public.roles r
                                                 where r.id = v_h.from_new_role_id and r.is_active)) then
      update public.owner_handovers set status = 'cancelled', ended_at = now() where id = v_h.id;
      return jsonb_build_object('outcome', 'expired');
    end if;
    select r.id into v_owner_role from public.roles r
    where r.tenant_id = v_me.tenant_id and r.is_built_in and r.base_key = 'owner';
    update public.staff_profiles set role_id = v_owner_role where id = v_me.id;
    if v_h.kind = 'transfer' then
      update public.staff_profiles set role_id = v_h.from_new_role_id where id = v_from.id;
    end if;
    update public.owner_handovers
    set status = 'done', to_confirmed_at = now(), ended_at = now() where id = v_h.id;
    perform app.log_activity(v_me.tenant_id, 'access.owner_handover.completed', 'owner_handovers', v_h.id, null, null,
                             jsonb_build_object('kind', v_h.kind, 'from_staff_id', v_from.id, 'to_staff_id', v_me.id,
                                                'from_new_role_id', v_h.from_new_role_id));
    -- Every Owner of the company is told, including both people (standard 5.6).
    for v_recipient in
      select sp.id from public.staff_profiles sp
      where sp.tenant_id = v_me.tenant_id and sp.status = 'active' and app.auth_is_owner_role(sp.role_id)
      union select v_from.id
    loop
      perform app.notify(v_me.tenant_id, v_recipient, 'access.owner_handover_done',
                         jsonb_build_object('from_name', v_from.full_name, 'to_name', v_me.full_name, 'kind', v_h.kind),
                         'owner_handovers', v_h.id, '/staff/' || v_me.id);
    end loop;
    return jsonb_build_object('outcome', 'ok');

  when 'cancel' then
    if v_h.from_staff_id = v_me.id then
      update public.owner_handovers set status = 'cancelled', ended_at = now() where id = v_h.id;
      if v_h.status = 'waiting_receiver' then
        perform app.notify(v_me.tenant_id, v_h.to_staff_id, 'access.owner_handover_cancelled',
                           jsonb_build_object('staff_name', v_me.full_name), 'owner_handovers', v_h.id, '/owner-handover');
      end if;
    elsif v_h.to_staff_id = v_me.id and v_h.status = 'waiting_receiver' then
      update public.owner_handovers set status = 'declined', ended_at = now() where id = v_h.id;
      perform app.notify(v_me.tenant_id, v_h.from_staff_id, 'access.owner_handover_declined',
                         jsonb_build_object('staff_name', v_me.full_name), 'owner_handovers', v_h.id, '/owner-handover');
    else
      perform app.admin_fail('not_allowed', 'This is not your handover.', '42501');
    end if;
    perform app.log_activity(v_me.tenant_id, 'access.owner_handover.ended', 'owner_handovers', v_h.id, null, null,
                             jsonb_build_object('by', case when v_h.from_staff_id = v_me.id then 'owner' else 'receiver' end));
    return jsonb_build_object('outcome', 'ok');

  else
    perform app.admin_fail('value_invalid', 'Unknown action.', '22023');
  end case;
  return null;
end;
$$;

-- The handover the signed-in person is part of (started by them, or waiting for them), for the
-- Owner handover page. Null when there is none.
create or replace function public.owner_handover_mine() returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id', h.id, 'kind', h.kind, 'status', h.status, 'expires_at', h.expires_at,
    'is_mine', h.from_staff_id = app.current_staff_id(),
    'from_name', f.full_name, 'to_name', t.full_name, 'to_staff_id', h.to_staff_id,
    'from_new_role', (select r.name from public.roles r where r.id = h.from_new_role_id))
  from public.owner_handovers h
  join public.staff_profiles f on f.id = h.from_staff_id
  join public.staff_profiles t on t.id = h.to_staff_id
  where h.tenant_id = app.current_tenant_id()
    and h.status in ('confirming', 'waiting_receiver') and h.expires_at > now()
    and (h.from_staff_id = app.current_staff_id()
         or (h.to_staff_id = app.current_staff_id() and h.status = 'waiting_receiver'))
  order by h.created_at desc
  limit 1
$$;

revoke execute on function app.owner_handover_code(uuid, text, uuid, inet),
  app.owner_handover_check(uuid, text, text, inet) from public, anon, authenticated;
revoke execute on function public.owner_handover_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.owner_handover_action(uuid, inet, text, jsonb) to service_role;
revoke execute on function public.owner_handover_mine() from public, anon;
grant execute on function public.owner_handover_mine() to authenticated;

-- The one-time key door knows the handover door; its code answers are never kept (DL-2889).
create or replace function app.request_key_secret_answer(p_scope text) returns boolean
language sql immutable
set search_path = ''
as $$
  select p_scope = any (array[
    'access_action:link',
    'booking_action:new_code',
    'booking_action:save_link',
    'memberships_action:share_wallet',
    'locate_action:new_link',
    'sms_options_action:cancel_send_code',
    'sms_options_action:mobile_send_code',
    'field_action:tracking_link',
    'staff_documents_action:open',
    'messaging_action:open_template',
    'messaging_action:open_google_review',
    'messaging_action:send_rating_link',
    'ai_connector_action:set_on',
    'owner_handover_action:start',
    'owner_handover_action:resend_from',
    'owner_handover_action:send_to'
  ])
$$;

-- Same as 20261211060000, plus 'owner_handover_action' in the list of company doors.
create or replace function public.keyed_action(
  p_door text, p_session_id uuid, p_ip inet, p_action text, p_args jsonb, p_request_key text
) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_key   uuid;
  v_scope text;
  v_prev  jsonb;
  v_out   jsonb;
begin
  if p_door is null or not (p_door = any (array[
      'access_action', 'admin_action', 'ai_connector_action', 'announcements_action', 'booking_action',
      'branch_hours_action', 'complaint_photos_action', 'complaints_action', 'dashboard_action',
      'delay_alerts_action', 'driver_pay_action', 'earnings_action', 'field_action', 'field_extras_action',
      'incentive_calculator_action', 'jobs_action', 'leads_action', 'locate_action', 'memberships_action',
      'messaging_action', 'offers_action', 'offline_action', 'order_uploads_action', 'points_action',
      'referrals_action', 'retention_action', 'sms_options_action', 'staff_documents_action', 'vouchers_action',
      'setup_wizard_mark', 'auto_close_action', 'owner_handover_action'])) then
    perform app.jobs_fail('value_invalid', 'Unknown door.', '22023');
  end if;
  if p_action is null or p_action !~ '^[a-z_]{1,60}$' then
    perform app.jobs_fail('value_invalid', 'Unknown action.', '22023');
  end if;

  perform app.auth_act_as_session(p_session_id);
  v_key := app.request_key_parse(p_request_key);
  v_scope := p_door || ':' || p_action;

  v_prev := app.request_key_find(v_key, v_scope);
  if v_prev is not null then
    if app.request_key_secret_answer(v_scope) then
      perform app.jobs_fail('request_key_used', 'This was already done. Refresh the page.', '22023');
    end if;
    return nullif(v_prev -> 'result', 'null'::jsonb);
  end if;

  if p_door = 'access_action' then
    v_out := public.access_action(p_session_id, p_ip, p_action,
                                  nullif(p_args ->> 'staff_id', '')::uuid, p_args ->> 'reason');
  elsif p_door = 'setup_wizard_mark' then
    v_out := public.setup_wizard_mark(p_session_id, p_ip, p_args ->> 'step', p_action);
  else
    execute format('select public.%I($1, $2, $3, $4)', p_door)
      into v_out using p_session_id, p_ip, p_action, coalesce(p_args, '{}'::jsonb);
  end if;

  perform app.request_key_save(v_key, v_scope,
                               case when app.request_key_secret_answer(v_scope) then null else v_out end);
  return v_out;
end;
$$;

revoke execute on function public.keyed_action(text, uuid, inet, text, jsonb, text) from public, anon, authenticated;
grant execute on function public.keyed_action(text, uuid, inet, text, jsonb, text) to service_role;


-- Owner handovers have a Super admin read rule: give it its Support twin (P4 step 1 rule).
select app.p4_mirror_support_reads();
