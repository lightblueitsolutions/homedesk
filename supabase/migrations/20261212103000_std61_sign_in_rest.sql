-- Standard 6.1 §5.1, §5.3, §2.5 (DL-3130 to DL-3139). Tier C: login.
-- See docs/tier-c/p61-m14-sign-in-rest.md (TC-P61M14-01..03).
--   1. §5.1: people change their own username from My profile (same rule and uniqueness as the
--      staff form; logged).
--   2. §5.3: sign-in with a mobile number and password is a company switch. New companies start
--      with it off (the standard); companies that exist today keep it on, so nobody who signs in
--      with their mobile number today is turned away.
--   3. §2.5: a Super Admin's first access is confirmed by an email code, once email sending is set
--      up (until then nobody is locked out, DL-3125).

alter table public.tenant_settings add column is_mobile_sign_in_on boolean not null default false;
update public.tenant_settings set is_mobile_sign_in_on = true;
comment on column public.tenant_settings.is_mobile_sign_in_on is
  'Standard 6.1 §5.3: people may sign in with their mobile number and password. Off for new companies.';

create or replace function app.auth_find_staff(p_identity text) returns uuid
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_id     text := lower(btrim(coalesce(p_identity, '')));
  v_staff  uuid;
  v_digits text;
  v_nat    text;
  v_cands  text[];
  v_found  uuid[];
begin
  if v_id = '' or char_length(v_id) > 254 then
    return null;
  end if;
  select sp.id into v_staff from public.staff_profiles sp where sp.username = v_id;
  if found then
    return v_staff;
  end if;
  if position('@' in v_id) > 0 then
    select sp.id into v_staff from public.staff_profiles sp where lower(sp.email) = v_id;
    return v_staff;
  end if;
  -- A mobile number: spaces, dashes, dots and brackets are ignored; a leading 00 becomes +.
  v_digits := regexp_replace(v_id, '[[:space:]().-]', '', 'g');
  if v_digits !~ '^\+?[0-9]{6,16}$' then
    return null;
  end if;
  if v_digits like '+%' then
    v_cands := array[v_digits];
  elsif v_digits like '00%' then
    v_cands := array['+' || substr(v_digits, 3)];
  else
    v_nat := case when v_digits like '0%' then substr(v_digits, 2) else v_digits end;
    select coalesce(array_agg(distinct '+' || regexp_replace(ts.phone_country_code, '[^0-9]', '', 'g') || v_nat), '{}')
    into v_cands
    from public.tenant_settings ts
    where coalesce(ts.phone_country_code, '') <> '';
    -- Digits that already carry a country code (for example 91 and ten digits).
    if char_length(v_digits) >= 11 then
      v_cands := v_cands || ('+' || v_digits);
    end if;
  end if;
  select array_agg(sp.id) into v_found
  from (select s.id from public.staff_profiles s
        join public.tenant_settings ts on ts.tenant_id = s.tenant_id and ts.is_mobile_sign_in_on
        where s.mobile = any (v_cands) and s.status <> 'disabled'
        limit 2) sp;
  if cardinality(v_found) = 1 then
    return v_found[1];
  end if;
  return null;
end;
$$;

create or replace function public.auth_start_session(
  p_portal text, p_user_id uuid, p_session_id uuid, p_ip inet, p_device_label text, p_code_verified boolean,
  p_place text default null, p_trust_hash text default null, p_email_ready boolean default false
) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_sp         public.staff_profiles%rowtype;
  v_tf         jsonb;
  v_applies    boolean := false;
  v_step       text;
  v_trust      uuid;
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
    v_tf := app.two_factor_state(v_sp.id, p_email_ready);
    v_applies := coalesce((v_tf ->> 'applies')::boolean, false);
    if p_code_verified then
      -- Never email code then email code (standard 5.7).
      if v_applies and not app.two_factor_allows_code_only(v_sp.id) then
        raise exception 'This account cannot sign in.' using errcode = '42501';
      end if;
      v_step := case when v_applies then 'app' end;
    elsif not v_applies and coalesce(p_email_ready, false) and v_sp.email is not null
          and app.auth_is_owner_role(v_sp.role_id)
          and not exists (select 1 from app_auth.sign_in_state st
                          where st.user_id = p_user_id and st.last_signed_in_at is not null) then
      -- A Super Admin's first access is confirmed by an email code (standard 6.1 §2.5, DL-3132),
      -- once email sending is set up; until then nobody is locked out (DL-3125).
      v_step := 'email';
    elsif v_applies then
      v_trust := app.two_factor_trusted(p_user_id, p_trust_hash);
      if v_trust is null then
        v_step := case
          when (v_tf -> 'methods') ? 'app' and (v_tf ->> 'has_app')::boolean then 'app'
          when (v_tf -> 'methods') ? 'email' then 'email'
          when (v_tf -> 'methods') ? 'app' then 'app_setup'
        end;
      end if;
    end if;
    v_email := v_sp.email;
    v_landing := app.auth_landing(v_sp.id);
    insert into app_auth.sessions (session_id, user_id, kind, tenant_id, staff_id, needs_code, code_verified_at,
                                   ip_address, device_label, needs_password_change, signed_in_by, place, ends_at,
                                   second_step)
    values (p_session_id, p_user_id, 'staff', v_sp.tenant_id, v_sp.id, v_step is not null or p_code_verified,
            case when p_code_verified and v_step is null then now() end, p_ip, left(p_device_label, 200),
            v_sp.force_password_reset, case when p_code_verified then 'code' else 'password' end,
            app.auth_clean_place(p_place), app.auth_daily_sign_out_after(v_sp.tenant_id, now()), v_step);
    if v_trust is not null then
      update app_auth.trusted_devices set session_id = p_session_id where id = v_trust;
    end if;
    perform app.log_activity(v_sp.tenant_id, 'access.sign_in.succeeded', 'staff_profiles', v_sp.id, null, null,
                             jsonb_build_object('session_started', true,
                                                'by', case when p_code_verified then 'code' else 'password' end,
                                                'second_step', coalesce(v_step, case when v_trust is not null then 'trusted_computer' end)));
    -- Nobody is locked out (Ibrahim, 12 Dec 2026): two-factor applies but its only method is the
    -- email code and email sending is not set up yet. The person signs in with the password and
    -- the log says why no second step was asked (DL-3125).
    if v_applies and not p_code_verified and v_trust is null and v_step is null then
      perform app.log_activity(v_sp.tenant_id, 'access.two_factor.skipped', 'staff_profiles', v_sp.id, null, null,
                               jsonb_build_object('reason', 'email_not_ready'));
    end if;
    if v_step is null and not p_code_verified then
      perform app.auth_signed_in(p_user_id);
    end if;
  elsif p_portal = 'platform' then
    select pl.email into v_email
    from app_auth.platform_logins pl join public.platform_admins pa on pa.user_id = pl.user_id
    where pl.user_id = p_user_id and pa.is_active and pl.locked_at is null;
    if not found then
      raise exception 'This account cannot sign in.' using errcode = '42501';
    end if;
    v_step := case when not p_code_verified then 'email' end;
    v_landing := 'platform';
    insert into app_auth.sessions (session_id, user_id, kind, needs_code, code_verified_at, ip_address, device_label,
                                   signed_in_by, place, second_step)
    values (p_session_id, p_user_id, 'platform', true, case when p_code_verified then now() end, p_ip,
            left(p_device_label, 200), 'password', app.auth_clean_place(p_place), v_step);
  else
    raise exception 'Unknown sign-in portal.' using errcode = '22023';
  end if;

  if v_step = 'email' then
    if not app.auth_code_quota_ok('session', p_user_id) then
      return jsonb_build_object('needs_code', true, 'second_step', 'email', 'too_many_codes', true, 'landing', v_landing);
    end if;
    v_code := app.auth_issue_code(p_user_id, p_session_id, p_ip);
    return jsonb_build_object('needs_code', true, 'second_step', 'email', 'code', v_code ->> 'code', 'email', v_email,
                              'landing', v_landing, 'needs_password', coalesce(v_sp.force_password_reset, false));
  elsif v_step is not null then
    return jsonb_build_object('needs_code', true, 'second_step', v_step, 'landing', v_landing,
                              'needs_password', coalesce(v_sp.force_password_reset, false));
  end if;
  return jsonb_build_object('needs_code', false, 'landing', v_landing,
                            'needs_password', coalesce(v_sp.force_password_reset, false),
                            'trusted', v_trust is not null);
end;
$$;

create or replace function public.sign_in_rules() returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object('idle_sign_out_minutes', ts.idle_sign_out_minutes,
                            'daily_sign_out_time', to_char(ts.daily_sign_out_time, 'HH24:MI'),
                            'time_zone', ts.time_zone,
                            'is_mobile_sign_in_on', ts.is_mobile_sign_in_on)
  from public.tenant_settings ts
  where ts.tenant_id = app.current_tenant_id() and app.session_user_id() is not null and app.is_owner()
$$;

create or replace function public.sign_in_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_user   uuid := app.auth_act_as_session(p_session_id);
  v_tenant uuid := app.current_tenant_id();
  v_me     uuid := app.current_staff_id();
  v_target app_auth.sessions%rowtype;
  v_count  integer;
  v_idle   integer;
  v_daily  time;
  v_old    public.tenant_settings%rowtype;
  v_sp     public.staff_profiles%rowtype;
  v_rt     app_auth.role_two_factor;
  v_tf     jsonb;
  v_mode   text;
  v_methods text[];
  v_days   integer;
  v_on     boolean;
  v_locked boolean;
  v_ready  boolean := coalesce((p_args ->> 'email_ready')::boolean, false);
  v_name   text;
begin
  perform app.auth_note_visitor_ip(p_ip);
  if v_me is null then
    perform app.admin_fail('not_allowed', 'Only company staff use this.', '42501');
  end if;
  p_args := coalesce(p_args, '{}'::jsonb);

  if p_action = 'end_session' then
    select * into v_target from app_auth.sessions s
    where s.session_id = nullif(p_args ->> 'session_id', '')::uuid and s.tenant_id = v_tenant and s.kind = 'staff'
    for update;
    if not found or v_target.revoked_at is not null then
      perform app.admin_fail('session_gone', 'That device is already signed out.');
    end if;
    if v_target.session_id = p_session_id then
      perform app.admin_fail('value_invalid', 'Use Sign out for this device.', '22023');
    end if;
    if v_target.staff_id <> v_me and not app.is_owner() then
      perform app.admin_fail('not_allowed', 'Only the Super Admin signs out someone else''s device.', '42501');
    end if;
    update app_auth.sessions
    set revoked_at = now(), revoked_reason = case when v_target.staff_id = v_me then 'ended_by_self' else 'ended_by_admin' end
    where session_id = v_target.session_id;
    begin
      delete from auth.sessions a where a.id = v_target.session_id;
    exception when others then
      null; -- HomeDesk's own session row is what counts (as app.auth_revoke_sessions).
    end;
    perform app.log_activity(v_tenant, 'access.session.ended', 'staff_profiles', v_target.staff_id, null, null,
                             jsonb_build_object('device', v_target.device_label, 'place', v_target.place,
                                                'by', case when v_target.staff_id = v_me then 'self' else 'super_admin' end));
    return jsonb_build_object('ended', 1);

  elsif p_action = 'end_my_others' then
    update app_auth.sessions s set revoked_at = now(), revoked_reason = 'ended_by_self'
    where s.user_id = v_user and s.revoked_at is null and s.session_id <> p_session_id
      and not coalesce(s.is_ai_connector, false);
    get diagnostics v_count = row_count;
    begin
      delete from auth.sessions a where a.user_id = v_user and a.id <> p_session_id
        and not exists (select 1 from app_auth.sessions s where s.session_id = a.id and s.revoked_at is null);
    exception when others then
      null;
    end;
    perform app.log_activity(v_tenant, 'access.session.ended_others', 'staff_profiles', v_me, null, null,
                             jsonb_build_object('count', v_count));
    return jsonb_build_object('ended', v_count);

  elsif p_action = 'save_rules' then
    if not app.is_owner() then
      perform app.admin_fail('not_allowed', 'Only the Super Admin changes sign-in rules.', '42501');
    end if;
    select * into v_old from public.tenant_settings where tenant_id = v_tenant for update;
    begin
      v_idle := (p_args ->> 'idle_sign_out_minutes')::integer;
      v_daily := nullif(p_args ->> 'daily_sign_out_time', '')::time;
    exception when others then
      perform app.admin_fail('value_invalid', 'Give the sign-out rules.', '22023');
    end;
    if v_idle is null or (v_idle not between 60 and 43200 and v_idle is distinct from v_old.idle_sign_out_minutes) then
      perform app.admin_fail('idle_invalid', 'Automatic sign-out is 1 hour to 30 days.');
    end if;
    if v_daily is not null and extract(second from v_daily) <> 0 then
      perform app.admin_fail('value_invalid', 'Give the daily sign-out time in hours and minutes.', '22023');
    end if;
    update public.tenant_settings set idle_sign_out_minutes = v_idle, daily_sign_out_time = v_daily
    where tenant_id = v_tenant;
    perform app.log_activity(v_tenant, 'access.sign_in_rules.updated', 'tenant_settings', v_tenant, null,
                             jsonb_build_object('idle_sign_out_minutes', v_old.idle_sign_out_minutes,
                                                'daily_sign_out_time', v_old.daily_sign_out_time),
                             jsonb_build_object('idle_sign_out_minutes', v_idle, 'daily_sign_out_time', v_daily));
    return jsonb_build_object('idle_sign_out_minutes', v_idle, 'daily_sign_out_time', v_daily);

  -- ----------------------------------------------------------- two-factor (standard 5.7)
  elsif p_action = 'role_two_factor' then
    -- {role_id, mode, methods, remember_days, self_off, backup_codes, email_ready}. The Super Admin
    -- role's two-factor section is the one part of it that may change.
    if not app.is_owner() then
      perform app.admin_fail('not_allowed', 'Only the Super Admin sets two-factor for a role.', '42501');
    end if;
    select * into v_rt from app_auth.role_two_factor where role_id = nullif(p_args ->> 'role_id', '')::uuid for update;
    v_rt := app.two_factor_role(nullif(p_args ->> 'role_id', '')::uuid);
    if v_rt.role_id is null or v_rt.tenant_id <> v_tenant then
      perform app.admin_fail('role_invalid', 'Choose a role of this company.');
    end if;
    v_mode := p_args ->> 'mode';
    begin
      v_methods := array(select distinct m from jsonb_array_elements_text(p_args -> 'methods') m order by m);
      v_days := (p_args ->> 'remember_days')::integer;
    exception when others then
      perform app.admin_fail('value_invalid', 'Give the two-factor settings.', '22023');
    end;
    if v_mode is null or v_mode not in ('off', 'optional', 'mandatory')
       or cardinality(v_methods) not between 1 and 2 or not (v_methods <@ array['app', 'email'])
       or v_days is null or v_days not between 0 and 30 then
      perform app.admin_fail('value_invalid', 'Give the two-factor settings.', '22023');
    end if;
    -- Nobody may be locked out: no Mandatory or Optional two-factor that relies on email codes
    -- alone while email sending is not set up (Ibrahim, 12 Dec 2026).
    if v_mode <> 'off' and v_methods = array['email'] and not v_ready then
      perform app.admin_fail('email_not_ready', 'Email sending is not set up yet: allow the authenticator app.');
    end if;
    insert into app_auth.role_two_factor (role_id, tenant_id, mode, methods, remember_days, self_off, backup_codes, updated_at)
    values (v_rt.role_id, v_tenant, v_mode, v_methods, v_days,
            v_mode = 'optional' and coalesce((p_args ->> 'self_off')::boolean, false),
            case when app.auth_is_owner_role(v_rt.role_id) then coalesce((p_args ->> 'backup_codes')::boolean, true)
                 else v_rt.backup_codes end, now())
    on conflict (role_id) do update
    set mode = excluded.mode, methods = excluded.methods, remember_days = excluded.remember_days,
        self_off = excluded.self_off, backup_codes = excluded.backup_codes, updated_at = now();
    perform app.log_activity(v_tenant, 'access.role.two_factor_changed', 'roles', v_rt.role_id, null,
                             jsonb_build_object('mode', v_rt.mode, 'methods', v_rt.methods, 'remember_days', v_rt.remember_days,
                                                'self_off', v_rt.self_off, 'backup_codes', v_rt.backup_codes),
                             (select jsonb_build_object('mode', r.mode, 'methods', r.methods, 'remember_days', r.remember_days,
                                                        'self_off', r.self_off, 'backup_codes', r.backup_codes)
                              from app_auth.role_two_factor r where r.role_id = v_rt.role_id));
    return jsonb_build_object('saved', true);

  elsif p_action = 'staff_two_factor' then
    -- {staff_id, is_on, is_locked, email_ready}: whoever may manage that person (not oneself).
    v_sp := app.auth_target_staff(nullif(p_args ->> 'staff_id', '')::uuid, 'access.manage_staff');
    v_on := coalesce((p_args ->> 'is_on')::boolean, false);
    v_locked := v_on and coalesce((p_args ->> 'is_locked')::boolean, false);
    v_tf := app.two_factor_state(v_sp.id, v_ready);
    if v_on and v_tf ->> 'mode' = 'optional' and (v_tf -> 'role_methods') = '["email"]'::jsonb and not v_ready then
      perform app.admin_fail('email_not_ready', 'Email sending is not set up yet.');
    end if;
    insert into app_auth.staff_two_factor (staff_id, tenant_id, is_on, is_locked, updated_at)
    values (v_sp.id, v_sp.tenant_id, v_on, v_locked, now())
    on conflict (staff_id) do update set is_on = excluded.is_on, is_locked = excluded.is_locked, updated_at = now();
    if not v_on and v_sp.user_id is not null then
      delete from app_auth.trusted_devices where user_id = v_sp.user_id;
    end if;
    perform app.log_activity(v_tenant, 'access.staff.two_factor_changed', 'staff_profiles', v_sp.id, null,
                             jsonb_build_object('is_on', (v_tf ->> 'user_on')::boolean, 'is_locked', (v_tf ->> 'locked')::boolean),
                             jsonb_build_object('is_on', v_on, 'is_locked', v_locked));
    return jsonb_build_object('saved', true);

  elsif p_action = 'reset_two_factor' then
    -- {staff_id}: the Super Admin, for anyone in the company but themself (another Super Admin
    -- resets a Super Admin who lost everything).
    if not app.is_owner() then
      perform app.admin_fail('not_allowed', 'Only the Super Admin resets two-factor.', '42501');
    end if;
    select * into v_sp from public.staff_profiles sp
    where sp.id = nullif(p_args ->> 'staff_id', '')::uuid and sp.tenant_id = v_tenant for update;
    if not found or v_sp.id = v_me then
      perform app.admin_fail('staff_invalid', 'Choose someone else in this company.');
    end if;
    perform app.two_factor_reset(v_sp, 'super_admin', null);
    return jsonb_build_object('reset', true);

  elsif p_action = 'my_two_factor' then
    -- {on, email_ready}: my own switch, when my role is Optional (off only when allowed).
    v_on := coalesce((p_args ->> 'on')::boolean, false);
    v_tf := app.two_factor_state(v_me, v_ready);
    if v_on and not (v_tf ->> 'may_turn_on')::boolean and not (v_tf ->> 'user_on')::boolean then
      perform app.admin_fail('not_allowed', 'Your role decides two-factor.', '42501');
    end if;
    if not v_on and (v_tf ->> 'user_on')::boolean and not (v_tf ->> 'may_turn_off')::boolean then
      perform app.admin_fail('not_allowed', 'Two-factor is locked on for you.', '42501');
    end if;
    if v_on and not ((v_tf -> 'methods') ? 'email' or (v_tf ->> 'has_app')::boolean) then
      perform app.admin_fail('needs_app', 'Set up the authenticator app first.');
    end if;
    insert into app_auth.staff_two_factor (staff_id, tenant_id, is_on, is_locked, updated_at)
    values (v_me, v_tenant, v_on, false, now())
    on conflict (staff_id) do update set is_on = excluded.is_on, updated_at = now();
    delete from app_auth.trusted_devices where user_id = v_user;
    perform app.log_activity(v_tenant, 'access.staff.two_factor_changed', 'staff_profiles', v_me, null,
                             jsonb_build_object('is_on', (v_tf ->> 'user_on')::boolean),
                             jsonb_build_object('is_on', v_on, 'by', 'self'));
    return jsonb_build_object('saved', true);

  elsif p_action = 'my_authenticator' then
    -- {secret_enc, step}: the server checked one code against the new secret first.
    v_tf := app.two_factor_state(v_me, v_ready);
    if not ((v_tf -> 'role_methods') ? 'app') then
      perform app.admin_fail('not_allowed', 'Your role does not use the authenticator app.', '42501');
    end if;
    if char_length(coalesce(p_args ->> 'secret_enc', '')) not between 20 and 400 or (p_args ->> 'step') is null then
      perform app.admin_fail('value_invalid', 'Set up the authenticator again.', '22023');
    end if;
    insert into app_auth.totp (user_id, secret_enc, last_step, confirmed_at)
    values (v_user, p_args ->> 'secret_enc', (p_args ->> 'step')::bigint, now())
    on conflict (user_id) do update set secret_enc = excluded.secret_enc, last_step = excluded.last_step, confirmed_at = now();
    delete from app_auth.trusted_devices where user_id = v_user;
    perform app.log_activity(v_tenant, 'access.two_factor.app_set_up', 'staff_profiles', v_me, null, null,
                             jsonb_build_object('during', 'profile'));
    return jsonb_build_object('saved', true);

  elsif p_action = 'my_backup_codes' then
    -- {hashes: 10 SHA-256 hex}: a new set cancels the old one. Super Admin roles with backup codes on.
    v_tf := app.two_factor_state(v_me, v_ready);
    if not (v_tf ->> 'backup_codes')::boolean then
      perform app.admin_fail('not_allowed', 'Backup codes are for Super Admins.', '42501');
    end if;
    if jsonb_typeof(p_args -> 'hashes') <> 'array' or jsonb_array_length(p_args -> 'hashes') <> 10
       or exists (select 1 from jsonb_array_elements_text(p_args -> 'hashes') h where h !~ '^[0-9a-f]{64}$') then
      perform app.admin_fail('value_invalid', 'Make the backup codes again.', '22023');
    end if;
    delete from app_auth.backup_codes where user_id = v_user;
    insert into app_auth.backup_codes (user_id, code_hash)
    select v_user, h from jsonb_array_elements_text(p_args -> 'hashes') h;
    perform app.log_activity(v_tenant, 'access.two_factor.backup_codes_created', 'staff_profiles', v_me, null, null,
                             jsonb_build_object('count', 10));
    return jsonb_build_object('saved', true);

  -- ----------------------------------------------------------- standard 5.1 and 5.3
  elsif p_action = 'my_username' then
    -- {username}: my own username, from My profile (standard 5.1). Same rule and uniqueness as the
    -- staff form; logged with before and after.
    v_name := lower(btrim(coalesce(p_args ->> 'username', '')));
    select * into v_sp from public.staff_profiles where id = v_me for update;
    if v_name = v_sp.username then
      return jsonb_build_object('username', v_name);
    end if;
    if not app.username_is_valid(v_name) then
      perform app.admin_fail('username_invalid', 'Usernames are 3 to 30 lowercase letters, numbers, dots, dashes or underscores.');
    end if;
    if exists (select 1 from public.staff_profiles s where s.username = v_name and s.id <> v_me)
       or exists (select 1 from app_auth.platform_logins pl where pl.username = v_name) then
      perform app.admin_fail('username_taken', 'That username is taken.');
    end if;
    update public.staff_profiles set username = v_name where id = v_me;
    perform app.log_activity(v_tenant, 'access.staff.username_changed', 'staff_profiles', v_me, null,
                             jsonb_build_object('username', v_sp.username),
                             jsonb_build_object('username', v_name, 'by', 'self'));
    return jsonb_build_object('username', v_name);

  elsif p_action = 'mobile_sign_in' then
    -- {on}: may people sign in with their mobile number and password (standard 5.3). Super Admin.
    if not app.is_owner() then
      perform app.admin_fail('not_allowed', 'Only the Super Admin changes sign-in rules.', '42501');
    end if;
    v_on := coalesce((p_args ->> 'on')::boolean, false);
    select * into v_old from public.tenant_settings where tenant_id = v_tenant for update;
    update public.tenant_settings set is_mobile_sign_in_on = v_on where tenant_id = v_tenant;
    perform app.log_activity(v_tenant, 'access.sign_in_rules.updated', 'tenant_settings', v_tenant, null,
                             jsonb_build_object('is_mobile_sign_in_on', v_old.is_mobile_sign_in_on),
                             jsonb_build_object('is_mobile_sign_in_on', v_on));
    return jsonb_build_object('is_mobile_sign_in_on', v_on);
  end if;

  perform app.admin_fail('value_invalid', 'Unknown action.', '22023');
end;
$$;
