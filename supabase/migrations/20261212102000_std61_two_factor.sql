-- Standard 6.1 §5.7, two-factor sign-in (DL-3120 to DL-3149). Tier C: login and permissions.
-- See docs/tier-c/p61-m13-two-factor.md for the plain-language review cards (TC-P61M13-01..08).
--
-- Ibrahim, answer 5 to the 6.1 audit (12 Dec 2026): replace the company-wide sign-in choice with
-- full §5.7 two-factor, same model as QuDesk. Existing companies keep two-factor off until they
-- turn it on. Plus (12 Dec 2026, 13:49 UTC): until email sending is set up, the email code is not
-- offered as a method or a sign-in path, Mandatory two-factor that relies on it is refused, and
-- nobody may be locked out.
--
--   1. Per role (the role page): Off / Optional / Mandatory (default Off); allowed methods (email
--      code, authenticator app; default both); remember this computer 0-30 days (0 for the Super
--      Admin role, 7 for others); users may turn it off themselves (default No, hidden when
--      Mandatory); backup codes (Super Admin roles only, default on). The Super Admin role's
--      two-factor section is editable while its permissions stay locked.
--   2. Per person (staff page): two-factor on, and locked on or the person may turn it off.
--      Mandatory forces it, Optional uses the person's switch, Off ignores it; the role wins. A
--      change applies from the next sign-in.
--   3. Authenticator app (TOTP, RFC 6238): the secret is encrypted by the server (AES-256-GCM)
--      before it reaches the database and never goes back to a browser after set-up.
--   4. Three sign-in paths: password then app code; password then email code; email code then app
--      code. Never email code then email code: a person whose two-factor allows only the email code
--      signs in with the password first, and the email-code sign-in is refused for them.
--   5. Remember this computer: a random token in an http-only cookie, its hash kept here, tied to
--      the session; sign-out, sign-out everywhere, a password change or a two-factor reset end it.
--   6. Backup codes for Super Admins: 10 at a time, shown once, single use, stored as hashes; a new
--      set cancels the old one.
--   7. Forgotten password where two-factor applies: no self-service reset; an admin asks for a new
--      password (audited, the person is told). Super Admin resets a person's two-factor (audited,
--      person told); a Super Admin with nothing left is reset by another Super Admin or the
--      Product Admin on a verified request (reason required).
--   8. Every setting change, set-up, use of a backup code, new backup-code set and reset is logged.
--
-- The company's old sign_in_method is retired: companies that had "password + email code" (or the
-- old "email code" method, which also asked for a code after a password) get every role set to
-- Mandatory with the email code only, so their people sign in exactly as before. The column stays
-- (no data loss) and nothing reads it any more.

-- ---------------------------------------------------------------------------
-- 1. Settings
-- ---------------------------------------------------------------------------

create table app_auth.role_two_factor (
  role_id         uuid primary key references public.roles (id) on delete cascade,
  tenant_id       uuid not null references public.tenants (id) on delete cascade,
  mode            text not null default 'off' check (mode in ('off', 'optional', 'mandatory')),
  methods         text[] not null default array['app', 'email']
                    check (cardinality(methods) between 1 and 2 and methods <@ array['app', 'email']),
  remember_days   integer not null default 7 check (remember_days between 0 and 30),
  self_off        boolean not null default false,
  backup_codes    boolean not null default true,
  updated_at      timestamptz not null default now(),
  check (mode <> 'mandatory' or not self_off)
);
comment on table app_auth.role_two_factor is
  'Two-factor per role (standard 5.7). No row: Off. Server-only; read and changed through reviewed functions.';

create table app_auth.staff_two_factor (
  staff_id    uuid primary key references public.staff_profiles (id) on delete cascade,
  tenant_id   uuid not null references public.tenants (id) on delete cascade,
  is_on       boolean not null default false,
  is_locked   boolean not null default false,
  updated_at  timestamptz not null default now()
);
comment on table app_auth.staff_two_factor is
  'Two-factor per person (standard 5.7): on, and locked on or not. No row: off, not locked.';

create table app_auth.totp (
  user_id       uuid primary key references auth.users (id) on delete cascade,
  secret_enc    text not null check (char_length(secret_enc) between 20 and 400),
  last_step     bigint not null default 0,
  confirmed_at  timestamptz not null default now()
);
comment on table app_auth.totp is
  'Authenticator app secrets, encrypted by the server before they reach the database; last_step stops a code being used twice.';

create table app_auth.backup_codes (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references auth.users (id) on delete cascade,
  code_hash   text not null check (code_hash ~ '^[0-9a-f]{64}$'),
  used_at     timestamptz,
  created_at  timestamptz not null default now()
);
create index backup_codes_user_idx on app_auth.backup_codes (user_id) where used_at is null;
comment on table app_auth.backup_codes is 'Super Admin backup codes: SHA-256 hashes only, single use.';

create table app_auth.trusted_devices (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null references auth.users (id) on delete cascade,
  token_hash   text not null check (token_hash ~ '^[0-9a-f]{64}$'),
  session_id   uuid references app_auth.sessions (session_id) on delete set null,
  expires_at   timestamptz not null,
  created_at   timestamptz not null default now(),
  unique (user_id, token_hash)
);
create index trusted_devices_session_idx on app_auth.trusted_devices (session_id);
comment on table app_auth.trusted_devices is
  'Remember this computer: hash of the cookie token, tied to the session that made or last used it.';

alter table app_auth.role_two_factor enable row level security;
alter table app_auth.staff_two_factor enable row level security;
alter table app_auth.totp enable row level security;
alter table app_auth.backup_codes enable row level security;
alter table app_auth.trusted_devices enable row level security;
revoke all on app_auth.role_two_factor, app_auth.staff_two_factor, app_auth.totp, app_auth.backup_codes,
  app_auth.trusted_devices from public, anon, authenticated, service_role;

-- Which second step a session is waiting for: 'email' (a code was sent), 'app' (authenticator
-- code), 'app_setup' (set the authenticator up now: the role allows only the app).
alter table app_auth.sessions add column second_step text check (second_step in ('email', 'app', 'app_setup'));

-- The retired company choice: companies that asked for a code after the password keep exactly that.
insert into app_auth.role_two_factor (role_id, tenant_id, mode, methods, remember_days)
select r.id, r.tenant_id, 'mandatory', array['email'], 0
from public.roles r
join public.tenant_settings ts on ts.tenant_id = r.tenant_id
where ts.sign_in_method in ('password_email_otp', 'email_otp')
on conflict (role_id) do nothing;
comment on column public.tenant_settings.sign_in_method is
  'Retired by standard 6.1 §5.7 (DL-3120): two-factor is set per role. Kept for history; nothing reads it.';

-- ---------------------------------------------------------------------------
-- 2. One person's two-factor
-- ---------------------------------------------------------------------------

-- The role's settings with defaults when it has no row. The Super Admin role (and copies of it)
-- remember a computer for 0 days by default.
create or replace function app.two_factor_role(p_role_id uuid) returns app_auth.role_two_factor
language sql stable security definer
set search_path = ''
as $$
  select coalesce(
    (select rt from app_auth.role_two_factor rt where rt.role_id = p_role_id),
    (select row(r.id, r.tenant_id, 'off', array['app', 'email'],
                case when app.auth_is_owner_role(r.id) then 0 else 7 end, false, true, now())::app_auth.role_two_factor
     from public.roles r where r.id = p_role_id))
$$;

-- What two-factor means for a person now. p_email_ready: email sending is set up (the server
-- knows; the database cannot). Without it the email code is not a usable method (DL-3125).
--   applies        Mandatory, or Optional with the person's switch on
--   methods        the role's methods the person can use: 'email' only with an email and email ready
--   has_app        an authenticator is set up
--   blocked        it applies but no method can be used (only email, and email not ready)
create or replace function app.two_factor_state(p_staff_id uuid, p_email_ready boolean) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_sp     public.staff_profiles%rowtype;
  v_role   app_auth.role_two_factor;
  v_on     boolean;
  v_locked boolean;
  v_app    boolean;
  v_owner  boolean;
  v_usable text[];
  v_applies boolean;
begin
  select * into v_sp from public.staff_profiles where id = p_staff_id;
  if not found then
    return null;
  end if;
  v_role := app.two_factor_role(v_sp.role_id);
  select st.is_on, st.is_locked into v_on, v_locked from app_auth.staff_two_factor st where st.staff_id = p_staff_id;
  v_on := coalesce(v_on, false);
  v_locked := coalesce(v_locked, false);
  v_app := v_sp.user_id is not null and exists (select 1 from app_auth.totp t where t.user_id = v_sp.user_id);
  v_owner := app.auth_is_owner_role(v_sp.role_id);
  v_applies := v_role.mode = 'mandatory' or (v_role.mode = 'optional' and v_on);
  v_usable := array(select m from unnest(v_role.methods) m
                    where m = 'app' or (m = 'email' and v_sp.email is not null and coalesce(p_email_ready, false))
                    order by m);
  return jsonb_build_object(
    'mode', v_role.mode,
    'applies', v_applies,
    'role_methods', to_jsonb(v_role.methods),
    'methods', to_jsonb(v_usable),
    'user_on', v_on,
    'locked', v_locked,
    'remember_days', v_role.remember_days,
    'self_off', v_role.self_off,
    'may_turn_on', v_role.mode = 'optional' and not v_on,
    'may_turn_off', v_role.mode = 'optional' and v_on and v_role.self_off and not v_locked,
    'has_app', v_app,
    'is_super_admin', v_owner,
    'backup_codes', v_owner and v_role.backup_codes,
    'backup_codes_left', case when v_sp.user_id is null then 0 else
      (select count(*)::int from app_auth.backup_codes b where b.user_id = v_sp.user_id and b.used_at is null) end,
    'blocked', v_applies and cardinality(v_usable) = 0);
end;
$$;

-- May this person sign in with an email code alone (the first step)? Not when two-factor applies
-- and the second step could only be another email code (never email then email), or they have no
-- authenticator yet. Unknown people: the caller answers with the same stand-in as before.
create or replace function app.two_factor_allows_code_only(p_staff_id uuid) returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tf jsonb := app.two_factor_state(p_staff_id, true);
begin
  return v_tf is not null and (not (v_tf ->> 'applies')::boolean
         or ((v_tf -> 'role_methods') ? 'app' and (v_tf ->> 'has_app')::boolean));
end;
$$;

-- A trusted computer for this person: the token's hash matches and has not run out.
create or replace function app.two_factor_trusted(p_user_id uuid, p_token_hash text) returns uuid
language sql stable security definer
set search_path = ''
as $$
  select td.id from app_auth.trusted_devices td
  where td.user_id = p_user_id and p_token_hash is not null and td.token_hash = p_token_hash and td.expires_at > now()
$$;

revoke execute on function app.two_factor_role(uuid), app.two_factor_state(uuid, boolean),
  app.two_factor_allows_code_only(uuid), app.two_factor_trusted(uuid, text) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 5. Trust ends with sign-out, sign-out everywhere, admin ending, password change, reset
-- ---------------------------------------------------------------------------

create or replace function app.tg_sessions_end_trust() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  -- An idle or 7-day end keeps the computer trusted; a deliberate sign-out does not.
  if new.revoked_at is not null and old.revoked_at is null and new.revoked_reason <> 'idle' then
    delete from app_auth.trusted_devices td where td.session_id = new.session_id;
  end if;
  return new;
end;
$$;
create trigger sessions_end_trust after update of revoked_at on app_auth.sessions
  for each row execute function app.tg_sessions_end_trust();

create or replace function app.tg_credentials_end_trust() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if new.password_hash is distinct from old.password_hash then
    delete from app_auth.trusted_devices td where td.user_id = new.user_id;
  end if;
  return new;
end;
$$;
create trigger credentials_end_trust after update of password_hash on app_auth.credentials
  for each row execute function app.tg_credentials_end_trust();

revoke execute on function app.tg_sessions_end_trust(), app.tg_credentials_end_trust() from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 4. Sign-in
-- ---------------------------------------------------------------------------

-- Does this person need a second step after the password? Kept for the password check, which
-- resets the wrong-try count at once when no second step follows (replaces the company method).
create or replace function app.auth_staff_needs_code(p_staff_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce((app.two_factor_state(p_staff_id, true) ->> 'applies')::boolean, false)
$$;

-- Remembers this computer for the role's days after a passed second step (0 days: never).
create or replace function app.two_factor_trust(p_session_id uuid, p_user_id uuid, p_staff_id uuid, p_token_hash text)
returns boolean
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_days integer := (app.two_factor_state(p_staff_id, true) ->> 'remember_days')::integer;
begin
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' or coalesce(v_days, 0) < 1 then
    return false;
  end if;
  insert into app_auth.trusted_devices (user_id, token_hash, session_id, expires_at)
  values (p_user_id, p_token_hash, p_session_id, now() + make_interval(days => least(v_days, 30)))
  on conflict (user_id, token_hash) do update
  set session_id = excluded.session_id, expires_at = excluded.expires_at;
  return true;
end;
$$;

revoke execute on function app.two_factor_trust(uuid, uuid, uuid, text) from public, anon, authenticated;

-- Starting a session: as in 20261212101000, with the second step decided by two-factor (per role
-- and person) instead of the company's sign-in method.
--   p_trust_hash   hash of the remember-this-computer cookie, when the browser has one
--   p_email_ready  email sending is set up (from the server's own settings)
-- A code-only sign-in (p_code_verified) is the first step of path 3: when two-factor applies the
-- authenticator code follows; it never starts for someone whose second step could only be email.
drop function public.auth_start_session(text, uuid, uuid, inet, text, boolean, text);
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

revoke execute on function public.auth_start_session(text, uuid, uuid, inet, text, boolean, text, text, boolean)
  from public, anon, authenticated;
grant execute on function public.auth_start_session(text, uuid, uuid, inet, text, boolean, text, text, boolean)
  to service_role;

-- The email code after a password: as before (20261122200300), only for a session waiting for an
-- email code (not one waiting for the authenticator).
create or replace function public.auth_verify_session_code(p_session_id uuid, p_code text, p_ip inet) returns text
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_code_id uuid;
  v_user_id uuid;
  v_outcome text;
begin
  perform app.auth_note_visitor_ip(p_ip);
  if app.auth_address_blocked_until(p_ip) is not null then
    return 'address_blocked';
  end if;
  select s.user_id into v_user_id from app_auth.sessions s
  where s.session_id = p_session_id and s.revoked_at is null and s.needs_code and s.code_verified_at is null
    and coalesce(s.second_step, 'email') = 'email';
  if v_user_id is null then
    return 'expired';
  end if;
  select c.id into v_code_id from app_auth.sign_in_codes c
  where c.session_id = p_session_id and c.used_at is null and c.cancelled_at is null
  order by c.created_at desc limit 1;
  v_outcome := app.auth_check_code(v_code_id, p_code, p_ip);
  if v_outcome = 'ok' then
    update app_auth.sessions set code_verified_at = now(), last_seen_at = now() where session_id = p_session_id;
    perform app.auth_signed_in(v_user_id);
  elsif v_outcome = 'too_many' then
    update app_auth.sessions set revoked_at = now(), revoked_reason = 'too_many_code_tries'
    where session_id = p_session_id and revoked_at is null;
  end if;
  return v_outcome;
end;
$$;

-- A fresh email code for a session waiting for one: as before (20261212100000), only while the
-- session waits for an email code.
create or replace function public.auth_resend_session_code(p_session_id uuid, p_ip inet) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_s     app_auth.sessions%rowtype;
  v_email text;
  v_code  jsonb;
begin
  select * into v_s from app_auth.sessions where session_id = p_session_id for update;
  if not found or v_s.revoked_at is not null or not v_s.needs_code or v_s.code_verified_at is not null
     or coalesce(v_s.second_step, 'email') <> 'email' then
    return jsonb_build_object('outcome', 'not_waiting');
  end if;
  if (select count(*) from app_auth.sign_in_codes c where c.session_id = p_session_id) >= 3 then
    return jsonb_build_object('outcome', 'too_many');
  end if;
  if exists (select 1 from app_auth.sign_in_codes c
             where c.session_id = p_session_id and c.created_at > now() - interval '30 seconds') then
    return jsonb_build_object('outcome', 'wait');
  end if;
  if not app.auth_code_quota_ok('session', v_s.user_id) then
    return jsonb_build_object('outcome', 'too_many_codes');
  end if;
  v_email := case v_s.kind
    when 'staff' then (select sp.email from public.staff_profiles sp where sp.id = v_s.staff_id)
    else (select pl.email from app_auth.platform_logins pl where pl.user_id = v_s.user_id)
  end;
  v_code := app.auth_issue_code(v_s.user_id, p_session_id, p_ip);
  return jsonb_build_object('outcome', 'sent', 'code', v_code ->> 'code', 'email', v_email);
end;
$$;

-- Email-code sign-in, step 1: as in 20261212100000, refused (with the same stand-in answer as an
-- unknown identity) for a person whose two-factor would then need a second email code.
create or replace function public.auth_begin_code_sign_in(p_username text, p_ip inet) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_sp    public.staff_profiles%rowtype;
  v_code  jsonb;
  v_id    uuid;
begin
  perform app.auth_note_visitor_ip(p_ip);
  if app.auth_address_blocked_until(p_ip) is not null then
    return jsonb_build_object('outcome', 'address_blocked');
  end if;
  perform app.auth_release_expired_lock((select sp.user_id from public.staff_profiles sp
                                          where sp.id = app.auth_find_staff(p_username)));
  select sp.* into v_sp
  from public.staff_profiles sp
  join public.tenant_settings ts on ts.tenant_id = sp.tenant_id
  where sp.id = app.auth_find_staff(p_username) and sp.status = 'active' and sp.email is not null
    and app.two_factor_allows_code_only(sp.id) and ts.tenant_id is not null;
  if not found then
    perform app.auth_record_address_failure(p_ip);
    insert into app_auth.sign_in_codes (user_id, code_hash, expires_at, ip_address)
    values (null, extensions.crypt(app.auth_new_code(), extensions.gen_salt('bf', 6)), now() + interval '10 minutes', p_ip)
    returning id into v_id;
    return jsonb_build_object('outcome', 'sent', 'challenge_id', v_id);
  end if;
  -- At most 3 codes asked for this way in 5 minutes for one person (standard 1.4). Over that, no
  -- email, and a stand-in code stored exactly like the one for an unknown identity (review S3), so
  -- typing any code against it answers the same and nobody learns that the account exists.
  if not app.auth_code_quota_ok('code_only', v_sp.user_id, v_sp.id) then
    insert into app_auth.sign_in_codes (user_id, code_hash, expires_at, ip_address)
    values (null, extensions.crypt(app.auth_new_code(), extensions.gen_salt('bf', 6)), now() + interval '10 minutes', p_ip)
    returning id into v_id;
    return jsonb_build_object('outcome', 'sent', 'challenge_id', v_id);
  end if;
  v_code := app.auth_issue_code(v_sp.user_id, null, p_ip, v_sp.id,
                                case when v_sp.user_id is null then app.auth_new_login_email('staff') end);
  return jsonb_build_object('outcome', 'sent', 'challenge_id', v_code ->> 'code_id',
                            'code', v_code ->> 'code', 'email', v_sp.email);
end;
$$;

-- Email-code sign-in, step 2: as in 20261211700000, with the same two-factor rule at the moment
-- the code is checked (the role may have changed since it was sent).
create or replace function public.auth_verify_code_sign_in(p_challenge_id uuid, p_code text, p_ip inet) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_outcome text;
  v_c       app_auth.sign_in_codes%rowtype;
begin
  perform app.auth_note_visitor_ip(p_ip);
  if app.auth_address_blocked_until(p_ip) is not null then
    return jsonb_build_object('outcome', 'address_blocked');
  end if;
  if exists (select 1 from app_auth.sign_in_codes c
             where c.id = p_challenge_id and (c.purpose <> 'sign_in' or c.session_id is not null)) then
    return jsonb_build_object('outcome', 'expired');
  end if;
  v_outcome := app.auth_check_code(p_challenge_id, p_code, p_ip);
  if v_outcome <> 'ok' then
    return jsonb_build_object('outcome', v_outcome);
  end if;
  select * into v_c from app_auth.sign_in_codes c where c.id = p_challenge_id;
  -- Two-factor may have changed since the code was sent (standard 5.7, DL-3122).
  if exists (select 1 from public.staff_profiles sp
             where (sp.id = v_c.staff_id or (v_c.user_id is not null and sp.user_id = v_c.user_id))
               and not app.two_factor_allows_code_only(sp.id)) then
    return jsonb_build_object('outcome', 'expired');
  end if;
  if v_c.user_id is null then
    -- Invited, no sign-in yet: still active and still without a sign-in?
    if not exists (select 1 from public.staff_profiles sp
                   where sp.id = v_c.staff_id and sp.status = 'active' and sp.user_id is null) then
      return jsonb_build_object('outcome', 'expired');
    end if;
    return jsonb_build_object('outcome', 'needs_account', 'login_email', v_c.login_email);
  end if;
  if not exists (select 1 from public.staff_profiles sp where sp.user_id = v_c.user_id and sp.status = 'active') then
    return jsonb_build_object('outcome', 'expired');
  end if;
  perform app.auth_signed_in(v_c.user_id);
  return jsonb_build_object('outcome', 'ok', 'user_id', v_c.user_id, 'login_email', app.auth_login_email(v_c.user_id));
end;
$$;

-- An invited person's first sign-in by code: as in 20261211700000, with the two-factor rule.
create or replace function public.auth_attach_code_user(p_challenge_id uuid, p_user_id uuid, p_ip inet) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_c  app_auth.sign_in_codes%rowtype;
  v_sp public.staff_profiles%rowtype;
begin
  perform app.auth_note_visitor_ip(p_ip);
  select * into v_c from app_auth.sign_in_codes where id = p_challenge_id for update;
  if not found or v_c.used_at is null or v_c.used_at < now() - interval '5 minutes'
     or v_c.user_id is not null or v_c.staff_id is null or v_c.purpose <> 'sign_in' then
    return jsonb_build_object('outcome', 'expired');
  end if;
  select * into v_sp from public.staff_profiles where id = v_c.staff_id for update;
  if v_sp.status <> 'active' or v_sp.user_id is not null
     or not app.two_factor_allows_code_only(v_sp.id)
     or (select u.email from auth.users u where u.id = p_user_id) is distinct from v_c.login_email
     or exists (select 1 from public.platform_admins pa where pa.user_id = p_user_id) then
    return jsonb_build_object('outcome', 'expired');
  end if;
  update public.staff_profiles set user_id = p_user_id where id = v_sp.id;
  update app_auth.sign_in_codes set user_id = p_user_id where id = v_c.id;
  insert into app_auth.sign_in_state (user_id, last_signed_in_at) values (p_user_id, now())
  on conflict (user_id) do update set failed_password_count = 0, last_signed_in_at = now(), updated_at = now();
  perform app.log_activity(v_sp.tenant_id, 'access.staff.first_sign_in_by_code', 'staff_profiles', v_sp.id,
                           null, null, null);
  return jsonb_build_object('outcome', 'ok', 'user_id', p_user_id, 'login_email', v_c.login_email);
end;
$$;

-- Forgot password (DL-2881): never where two-factor applies to the person (standard 5.7: an
-- admin resets it instead), as before for everyone else.
create or replace function app.auth_session_is_recovery(p_session_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (select 1 from app_auth.sessions s
                 where s.session_id = p_session_id and s.kind = 'staff' and s.signed_in_by = 'code'
                   and s.code_verified_at > now() - interval '15 minutes'
                   and not coalesce((app.two_factor_state(s.staff_id, true) ->> 'applies')::boolean, false))
$$;

-- A manager asks for a new password: as before (20261211710000), and the person is told (standard
-- 5.7: an admin reset is audited and the user told).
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
  if p_on then
    perform app.notify(v_sp.tenant_id, v_sp.id, 'access.password_change_asked', '{}'::jsonb, 'staff_profiles', v_sp.id, '/me');
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- 3 and 6. The second step: authenticator app, set-up during sign-in, backup codes, switch to email
-- (server only: the server passes the session id from the person's verified sign-in token)
-- ---------------------------------------------------------------------------

-- The waiting session, or nothing when it is not waiting for a second step any more.
create or replace function app.two_factor_waiting(p_session_id uuid) returns app_auth.sessions
language sql stable security definer
set search_path = ''
as $$
  select s.* from app_auth.sessions s
  where s.session_id = p_session_id and s.kind = 'staff' and s.revoked_at is null and s.needs_code
    and s.code_verified_at is null and s.second_step is not null
    and s.created_at > now() - interval '30 minutes'
$$;

-- Passes the second step: the session counts from now; the computer is remembered when asked.
create or replace function app.two_factor_pass(p_s app_auth.sessions, p_method text, p_trust_hash text) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_trusted boolean;
begin
  update app_auth.sessions set code_verified_at = now(), last_seen_at = now() where session_id = p_s.session_id;
  perform app.auth_signed_in(p_s.user_id);
  v_trusted := app.two_factor_trust(p_s.session_id, p_s.user_id, p_s.staff_id, p_trust_hash);
  perform app.log_activity(p_s.tenant_id, 'access.two_factor.passed', 'staff_profiles', p_s.staff_id, null, null,
                           jsonb_build_object('method', p_method, 'remembered', v_trusted));
  return jsonb_build_object('outcome', 'ok', 'remembered', v_trusted);
end;
$$;

-- A wrong second step: counts towards the person's 5 wrong tries (standard 1.4) and the address
-- limit; the 5th ends the session.
create or replace function app.two_factor_fail(p_s app_auth.sessions, p_ip inet) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  perform app.auth_record_address_failure(p_ip);
  if app.auth_count_failure(p_s.user_id) then
    update app_auth.sessions set revoked_at = now(), revoked_reason = 'too_many_code_tries'
    where session_id = p_s.session_id and revoked_at is null;
    return jsonb_build_object('outcome', 'too_many');
  end if;
  return jsonb_build_object('outcome', 'wrong');
end;
$$;

revoke execute on function app.two_factor_waiting(uuid), app.two_factor_pass(app_auth.sessions, text, text),
  app.two_factor_fail(app_auth.sessions, inet) from public, anon, authenticated;

-- What the second-step screen shows for a waiting session.
create or replace function public.auth_two_factor_step(p_session_id uuid, p_email_ready boolean) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_s  app_auth.sessions := app.two_factor_waiting(p_session_id);
  v_tf jsonb;
begin
  if v_s.session_id is null then
    return jsonb_build_object('waiting', false);
  end if;
  v_tf := app.two_factor_state(v_s.staff_id, p_email_ready);
  return jsonb_build_object(
    'waiting', true,
    'step', v_s.second_step,
    'username', (select sp.username from public.staff_profiles sp where sp.id = v_s.staff_id),
    -- Switch to an email code: only after a password (never email then email).
    'can_use_email', v_s.second_step <> 'email' and v_s.signed_in_by = 'password' and (v_tf -> 'methods') ? 'email',
    'can_use_app', v_s.second_step = 'email' and (v_tf -> 'methods') ? 'app' and (v_tf ->> 'has_app')::boolean,
    'can_use_backup', (v_tf ->> 'backup_codes')::boolean and (v_tf ->> 'backup_codes_left')::int > 0,
    'remember_days', (v_tf ->> 'remember_days')::int);
end;
$$;

-- The encrypted authenticator secret and the last step used, for the server to check a code.
create or replace function public.auth_two_factor_app_secret(p_session_id uuid, p_ip inet) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_s app_auth.sessions := app.two_factor_waiting(p_session_id);
begin
  if app.auth_address_blocked_until(p_ip) is not null then
    return jsonb_build_object('outcome', 'address_blocked');
  end if;
  if v_s.session_id is null or v_s.second_step <> 'app' then
    return jsonb_build_object('outcome', 'expired');
  end if;
  return coalesce((select jsonb_build_object('outcome', 'ok', 'secret_enc', t.secret_enc, 'last_step', t.last_step)
                   from app_auth.totp t where t.user_id = v_s.user_id), jsonb_build_object('outcome', 'expired'));
end;
$$;

-- The server's verdict on an authenticator code: p_step is the code's time step when it was right,
-- null when wrong. A step at or before the last one used is refused (a code works once).
create or replace function public.auth_two_factor_app_result(p_session_id uuid, p_ip inet, p_step bigint, p_trust_hash text)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_s  app_auth.sessions := app.two_factor_waiting(p_session_id);
  v_ok boolean;
begin
  perform app.auth_note_visitor_ip(p_ip);
  if v_s.session_id is null or v_s.second_step <> 'app' then
    return jsonb_build_object('outcome', 'expired');
  end if;
  perform 1 from app_auth.sessions where session_id = v_s.session_id for update;
  if p_step is not null then
    update app_auth.totp set last_step = p_step where user_id = v_s.user_id and last_step < p_step returning true into v_ok;
  end if;
  if not coalesce(v_ok, false) then
    return app.two_factor_fail(v_s, p_ip);
  end if;
  return app.two_factor_pass(v_s, 'app', p_trust_hash);
end;
$$;

-- Set up the authenticator during sign-in (the role allows only the app and the person has none):
-- the server checked one code against the new secret first.
create or replace function public.auth_two_factor_app_setup(p_session_id uuid, p_ip inet, p_secret_enc text, p_step bigint,
                                                            p_trust_hash text)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_s app_auth.sessions := app.two_factor_waiting(p_session_id);
begin
  perform app.auth_note_visitor_ip(p_ip);
  if v_s.session_id is null or v_s.second_step <> 'app_setup'
     or exists (select 1 from app_auth.totp t where t.user_id = v_s.user_id) then
    return jsonb_build_object('outcome', 'expired');
  end if;
  if char_length(coalesce(p_secret_enc, '')) not between 20 and 400 or p_step is null then
    return app.two_factor_fail(v_s, p_ip);
  end if;
  insert into app_auth.totp (user_id, secret_enc, last_step) values (v_s.user_id, p_secret_enc, p_step);
  perform app.log_activity(v_s.tenant_id, 'access.two_factor.app_set_up', 'staff_profiles', v_s.staff_id, null, null,
                           jsonb_build_object('during', 'sign_in'));
  return app.two_factor_pass(v_s, 'app', p_trust_hash);
end;
$$;

-- A backup code instead of the second step (Super Admin roles with backup codes on).
create or replace function public.auth_two_factor_backup(p_session_id uuid, p_ip inet, p_code_hash text, p_trust_hash text)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_s  app_auth.sessions := app.two_factor_waiting(p_session_id);
  v_id uuid;
begin
  perform app.auth_note_visitor_ip(p_ip);
  if app.auth_address_blocked_until(p_ip) is not null then
    return jsonb_build_object('outcome', 'address_blocked');
  end if;
  if v_s.session_id is null then
    return jsonb_build_object('outcome', 'expired');
  end if;
  if coalesce((app.two_factor_state(v_s.staff_id, true) ->> 'backup_codes')::boolean, false) then
    update app_auth.backup_codes set used_at = now()
    where id = (select b.id from app_auth.backup_codes b
                where b.user_id = v_s.user_id and b.code_hash = p_code_hash and b.used_at is null limit 1)
    returning id into v_id;
  end if;
  if v_id is null then
    return app.two_factor_fail(v_s, p_ip);
  end if;
  perform app.log_activity(v_s.tenant_id, 'access.two_factor.backup_code_used', 'staff_profiles', v_s.staff_id, null, null,
                           jsonb_build_object('left', (select count(*) from app_auth.backup_codes b
                                                       where b.user_id = v_s.user_id and b.used_at is null)));
  return app.two_factor_pass(v_s, 'backup_code', p_trust_hash);
end;
$$;

-- Send an email code instead of the authenticator code (after a password only; never email then
-- email). Returns the code for the server to email, as a sign-in code.
create or replace function public.auth_two_factor_use_email(p_session_id uuid, p_ip inet, p_email_ready boolean)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_s    app_auth.sessions := app.two_factor_waiting(p_session_id);
  v_code jsonb;
begin
  perform app.auth_note_visitor_ip(p_ip);
  if v_s.session_id is null or v_s.second_step = 'email' or v_s.signed_in_by <> 'password'
     or not ((app.two_factor_state(v_s.staff_id, p_email_ready) -> 'methods') ? 'email') then
    return jsonb_build_object('outcome', 'not_waiting');
  end if;
  if not app.auth_code_quota_ok('session', v_s.user_id) then
    return jsonb_build_object('outcome', 'too_many_codes');
  end if;
  update app_auth.sessions set second_step = 'email' where session_id = v_s.session_id;
  v_code := app.auth_issue_code(v_s.user_id, v_s.session_id, p_ip);
  return jsonb_build_object('outcome', 'sent', 'code', v_code ->> 'code',
                            'email', (select sp.email from public.staff_profiles sp where sp.id = v_s.staff_id));
end;
$$;

-- Back to the authenticator after choosing email (the person has one and the role allows it).
create or replace function public.auth_two_factor_use_app(p_session_id uuid) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_s app_auth.sessions := app.two_factor_waiting(p_session_id);
  v_tf jsonb;
begin
  if v_s.session_id is null or v_s.second_step <> 'email' then
    return jsonb_build_object('outcome', 'not_waiting');
  end if;
  v_tf := app.two_factor_state(v_s.staff_id, true);
  if not ((v_tf -> 'methods') ? 'app' and (v_tf ->> 'has_app')::boolean) then
    return jsonb_build_object('outcome', 'not_waiting');
  end if;
  update app_auth.sessions set second_step = 'app' where session_id = v_s.session_id;
  update app_auth.sign_in_codes set cancelled_at = now()
  where session_id = v_s.session_id and used_at is null and cancelled_at is null;
  return jsonb_build_object('outcome', 'ok');
end;
$$;

revoke execute on function public.auth_two_factor_step(uuid, boolean), public.auth_two_factor_app_secret(uuid, inet),
  public.auth_two_factor_app_result(uuid, inet, bigint, text),
  public.auth_two_factor_app_setup(uuid, inet, text, bigint, text),
  public.auth_two_factor_backup(uuid, inet, text, text), public.auth_two_factor_use_email(uuid, inet, boolean),
  public.auth_two_factor_use_app(uuid)
  from public, anon, authenticated;
grant execute on function public.auth_two_factor_step(uuid, boolean), public.auth_two_factor_app_secret(uuid, inet),
  public.auth_two_factor_app_result(uuid, inet, bigint, text),
  public.auth_two_factor_app_setup(uuid, inet, text, bigint, text),
  public.auth_two_factor_backup(uuid, inet, text, text), public.auth_two_factor_use_email(uuid, inet, boolean),
  public.auth_two_factor_use_app(uuid)
  to service_role;

-- After a right email code as the second step: logged, and the computer remembered when asked.
create or replace function public.auth_two_factor_after_email(p_session_id uuid, p_trust_hash text) returns boolean
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_s app_auth.sessions;
  v_trusted boolean;
begin
  select * into v_s from app_auth.sessions s
  where s.session_id = p_session_id and s.kind = 'staff' and s.revoked_at is null and s.second_step = 'email'
    and s.code_verified_at > now() - interval '2 minutes';
  if not found then
    return false;
  end if;
  v_trusted := app.two_factor_trust(v_s.session_id, v_s.user_id, v_s.staff_id, p_trust_hash);
  perform app.log_activity(v_s.tenant_id, 'access.two_factor.passed', 'staff_profiles', v_s.staff_id, null, null,
                           jsonb_build_object('method', 'email', 'remembered', v_trusted));
  return v_trusted;
end;
$$;

revoke execute on function public.auth_two_factor_after_email(uuid, text) from public, anon, authenticated;
grant execute on function public.auth_two_factor_after_email(uuid, text) to service_role;

-- ---------------------------------------------------------------------------
-- 1, 2, 7 and 8. Settings screens: reads, and the door
-- ---------------------------------------------------------------------------

-- My own two-factor (My profile). p_email_ready comes from the server page; it only changes what
-- is shown.
create or replace function public.my_two_factor(p_email_ready boolean default false) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select case when app.session_user_id() is null or app.current_staff_id() is null then null
              else app.two_factor_state(app.current_staff_id(), p_email_ready) end
$$;

-- One person's two-factor (staff page): the Owner, or someone who manages that person.
create or replace function public.access_two_factor(p_staff_id uuid, p_email_ready boolean default false) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select app.two_factor_state(sp.id, p_email_ready)
  from public.staff_profiles sp
  where sp.id = p_staff_id and sp.tenant_id = app.current_tenant_id() and app.session_user_id() is not null
    and (app.is_owner() or (app.has_permission('access.manage_staff') and app.can_see_staff(sp.id)))
$$;

-- A role's two-factor (role page, Owner only).
create or replace function public.access_role_two_factor(p_role_id uuid) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object('mode', rt.mode, 'methods', to_jsonb(rt.methods), 'remember_days', rt.remember_days,
                            'self_off', rt.self_off, 'backup_codes', rt.backup_codes,
                            'is_super_admin_role', app.auth_is_owner_role(r.id))
  from public.roles r
  cross join lateral (select (app.two_factor_role(r.id)).*) rt
  where r.id = p_role_id and r.tenant_id = app.current_tenant_id() and app.session_user_id() is not null
    and app.is_owner()
$$;

revoke execute on function public.my_two_factor(boolean), public.access_two_factor(uuid, boolean),
  public.access_role_two_factor(uuid) from public, anon;
grant execute on function public.my_two_factor(boolean), public.access_two_factor(uuid, boolean),
  public.access_role_two_factor(uuid) to authenticated;

-- Removes a person's authenticator, backup codes and trusted computers; logs it and tells them.
create or replace function app.two_factor_reset(p_sp public.staff_profiles, p_by text, p_reason text) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  if p_sp.user_id is not null then
    delete from app_auth.totp where user_id = p_sp.user_id;
    delete from app_auth.backup_codes where user_id = p_sp.user_id;
    delete from app_auth.trusted_devices where user_id = p_sp.user_id;
  end if;
  perform app.log_activity(p_sp.tenant_id, 'access.two_factor.reset', 'staff_profiles', p_sp.id, null, null,
                           jsonb_build_object('by', p_by, 'reason', p_reason));
  perform app.notify(p_sp.tenant_id, p_sp.id, 'access.two_factor_reset', '{}'::jsonb, 'staff_profiles', p_sp.id, '/me');
end;
$$;

revoke execute on function app.two_factor_reset(public.staff_profiles, text, text) from public, anon, authenticated;

-- The Product Admin resets a company Super Admin's two-factor on a verified support request
-- (standard 5.7; the reason records the request). Server only, platform session.
create or replace function public.platform_two_factor_reset(p_session_id uuid, p_ip inet, p_staff_id uuid, p_reason text)
returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_sp public.staff_profiles%rowtype;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if not app.is_super_admin() then
    raise exception 'Only the Product Admin can do this.' using errcode = '42501';
  end if;
  if char_length(btrim(coalesce(p_reason, ''))) not between 5 and 500 then
    raise exception 'Give the support request this answers.' using errcode = '22023', hint = 'reason_required';
  end if;
  select * into v_sp from public.staff_profiles where id = p_staff_id for update;
  if not found then
    raise exception 'No such person.' using errcode = '42501';
  end if;
  perform app.two_factor_reset(v_sp, 'product_admin', btrim(p_reason));
end;
$$;

revoke execute on function public.platform_two_factor_reset(uuid, inet, uuid, text) from public, anon, authenticated;
grant execute on function public.platform_two_factor_reset(uuid, inet, uuid, text) to service_role;

-- The sign-in door: as in 20261212101000, plus the two-factor actions:
--   role_two_factor, staff_two_factor, reset_two_factor, my_two_factor, my_authenticator, my_backup_codes.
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
  end if;

  perform app.admin_fail('value_invalid', 'Unknown action.', '22023');
end;
$$;
