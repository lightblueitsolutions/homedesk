-- P1 access 2/3: sign-in, codes, sessions, one-time links. Tier C (login and permissions).
-- Phase 1 sections 3.1, 4.3, 4.4; assumptions 01-13, 01-14, 01-19, 01-20, 01-21, 01-22.
--
-- Three kinds of function:
--   app.auth_*      internal building blocks; nobody may call them directly.
--   public.auth_*   server-only steps of signing in (before anyone is signed in). Callable only
--                   with the server key, from HomeDesk's own server code. Never from a browser.
--   public.my_*     the signed-in user's own session (heartbeat, sign-out, code entry, access).
-- Account actions (unblock, disable, links, sign out everywhere) are in the next migration.

-- ---------------------------------------------------------------------------
-- Building blocks
-- ---------------------------------------------------------------------------

create or replace function app.auth_internal_login_email(p_kind text, p_id uuid) returns text
language sql immutable
set search_path = ''
as $$
  select case p_kind when 'staff' then 's.' else 'p.' end || p_id::text || '@login.homedesk.invalid'
$$;

comment on function app.auth_internal_login_email(text, uuid) is
  'Hidden Supabase Auth address of a person. Built from a random id, never from the username (DL-021).';

create or replace function app.auth_normalise_username(p_username text) returns text
language sql immutable
set search_path = ''
as $$
  select lower(btrim(coalesce(p_username, '')))
$$;

-- 6 random digits from a secure random source.
create or replace function app.auth_new_code() returns text
language plpgsql volatile
set search_path = ''
as $$
declare
  v_b bytea := extensions.gen_random_bytes(4);
  v_n bigint;
begin
  v_n := get_byte(v_b, 0)::bigint * 16777216 + get_byte(v_b, 1) * 65536 + get_byte(v_b, 2) * 256 + get_byte(v_b, 3);
  return lpad((v_n % 1000000)::text, 6, '0');
end;
$$;

-- 32 random bytes, written with letters, digits, - and _ so it fits in a web link.
create or replace function app.auth_new_token() returns text
language sql volatile
set search_path = ''
as $$
  select rtrim(translate(encode(extensions.gen_random_bytes(32), 'base64'), '+/', '-_'), '=')
$$;

create or replace function app.auth_hash_token(p_token text) returns text
language sql immutable
set search_path = ''
as $$
  select encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex')
$$;

-- The visitor's internet address, as verified by HomeDesk's server, for the activity log rows
-- written inside this transaction (uses the core's signed app.set_visitor_ip).
create or replace function app.auth_note_visitor_ip(p_ip inet) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  perform app.set_visitor_ip(p_ip);
end;
$$;

-- Internet-address limit (assumption 01-13): blocked until this time, or null.
create or replace function app.auth_address_blocked_until(p_ip inet) returns timestamptz
language sql stable security definer
set search_path = ''
as $$
  select b.blocked_until from app_auth.address_blocks b
  where b.ip_address = coalesce(p_ip, '0.0.0.0'::inet) and b.blocked_until > now()
$$;

create or replace function app.auth_record_address_failure(p_ip inet) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_ip inet := coalesce(p_ip, '0.0.0.0'::inet);
begin
  insert into app_auth.address_failures (ip_address) values (v_ip);
  if (select count(*) from app_auth.address_failures f
      where f.ip_address = v_ip and f.failed_at > now() - interval '15 minutes') >= 20 then
    insert into app_auth.address_blocks (ip_address, blocked_until) values (v_ip, now() + interval '15 minutes')
    on conflict (ip_address) do update set blocked_until = excluded.blocked_until;
  end if;
  -- Keep the table small: attempts older than a day no longer matter.
  delete from app_auth.address_failures f where f.ip_address = v_ip and f.failed_at < now() - interval '1 day';
end;
$$;

-- Ends every live session of a person, at once (data stops answering on the next request).
-- Also removes their Supabase Auth refresh tokens where the database allows it.
create or replace function app.auth_revoke_sessions(p_user_id uuid, p_reason text, p_keep_session uuid default null)
returns integer
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  update app_auth.sessions s
  set revoked_at = now(), revoked_reason = p_reason
  where s.user_id = p_user_id and s.revoked_at is null
    and s.session_id is distinct from p_keep_session;
  get diagnostics v_count = row_count;
  begin
    delete from auth.sessions a where a.user_id = p_user_id and a.id is distinct from p_keep_session;
  exception when others then
    -- HomeDesk's own session row is what counts; Supabase Auth may refuse this on some plans.
    null;
  end;
  return v_count;
end;
$$;

-- Does this staff member need an email code at sign-in? (assumption 01-19: staff without an
-- email stay on password even if the tenant's method uses codes)
create or replace function app.auth_staff_needs_code(p_staff_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select ts.sign_in_method in ('password_email_otp', 'email_otp') and sp.email is not null
  from public.staff_profiles sp
  join public.tenant_settings ts on ts.tenant_id = sp.tenant_id
  where sp.id = p_staff_id
$$;

-- Locks a staff account after 5 wrong passwords: ends sessions, tells the Owner(s) and the
-- branch managers of the person's branches (Phase 1 section 4.7), writes the activity log.
create or replace function app.auth_lock_staff(p_staff_id uuid) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_sp public.staff_profiles%rowtype;
  v_recipient uuid;
begin
  select * into v_sp from public.staff_profiles where id = p_staff_id for update;
  if not found or v_sp.status <> 'active' then
    return;
  end if;
  update public.staff_profiles set status = 'locked' where id = p_staff_id;
  if v_sp.user_id is not null then
    perform app.auth_revoke_sessions(v_sp.user_id, 'locked');
  end if;
  perform app.log_activity(v_sp.tenant_id, 'access.staff.locked', 'staff_profiles', v_sp.id, null,
                           jsonb_build_object('status', v_sp.status), jsonb_build_object('status', 'locked'));
  for v_recipient in
    select distinct sp.id
    from public.staff_profiles sp
    where sp.tenant_id = v_sp.tenant_id and sp.status = 'active' and sp.id <> v_sp.id
      and (
        exists (select 1 from public.roles r where r.id = sp.role_id and r.is_built_in and r.base_key = 'owner')
        or exists (
          select 1
          from public.branch_managers bm
          join public.branches b on b.tenant_id = bm.tenant_id
          join public.staff_branches sb on sb.tenant_id = b.tenant_id and sb.branch_id = b.id
          where bm.staff_id = sp.id and bm.is_active and bm.tenant_id = v_sp.tenant_id
            and sb.staff_id = v_sp.id and sb.is_active
            and (bm.branch_id = b.id or bm.branch_id = b.parent_branch_id))
      )
  loop
    perform app.notify(v_sp.tenant_id, v_recipient, 'access.account_locked',
                       jsonb_build_object('staff_name', v_sp.full_name), 'staff_profiles', v_sp.id, '/staff');
  end loop;
end;
$$;

-- Creates a sign-in code for a session or a code-only sign-in and returns the code in plain
-- digits, once, so the server can email it. Only the hash is kept.
create or replace function app.auth_issue_code(p_user_id uuid, p_session_id uuid, p_ip inet) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_code text := app.auth_new_code();
  v_id   uuid;
begin
  -- A new code replaces any earlier unused code of the same session or person.
  update app_auth.sign_in_codes c set cancelled_at = now()
  where c.used_at is null and c.cancelled_at is null
    and ((p_session_id is not null and c.session_id = p_session_id)
         or (p_session_id is null and p_user_id is not null and c.user_id = p_user_id and c.session_id is null));
  insert into app_auth.sign_in_codes (user_id, session_id, code_hash, expires_at, ip_address)
  values (p_user_id, p_session_id, extensions.crypt(v_code, extensions.gen_salt('bf', 6)),
          now() + interval '10 minutes', p_ip)
  returning id into v_id;
  return jsonb_build_object('code_id', v_id, 'code', v_code);
end;
$$;

-- Checks a code. Outcomes: ok, wrong, expired, too_many (5 tries used).
create or replace function app.auth_check_code(p_code_id uuid, p_code text, p_ip inet) returns text
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_c app_auth.sign_in_codes%rowtype;
begin
  select * into v_c from app_auth.sign_in_codes where id = p_code_id for update;
  if not found or v_c.used_at is not null or v_c.cancelled_at is not null then
    perform app.auth_record_address_failure(p_ip);
    return 'expired';
  end if;
  if v_c.expires_at <= now() then
    return 'expired';
  end if;
  if v_c.tries >= 5 then
    return 'too_many';
  end if;
  if v_c.user_id is not null and coalesce(p_code, '') ~ '^[0-9]{6}$'
     and extensions.crypt(p_code, v_c.code_hash) = v_c.code_hash then
    update app_auth.sign_in_codes set used_at = now(), tries = tries + 1 where id = v_c.id;
    return 'ok';
  end if;
  update app_auth.sign_in_codes set tries = tries + 1 where id = v_c.id;
  perform app.auth_record_address_failure(p_ip);
  return case when v_c.tries + 1 >= 5 then 'too_many' else 'wrong' end;
end;
$$;

-- Where a person lands after signing in: field staff and drivers on the phone screens.
create or replace function app.auth_landing(p_staff_id uuid) returns text
language sql stable security definer
set search_path = ''
as $$
  select case
    when r.is_driver or r.base_key = 'field_staff' or src.base_key = 'field_staff' then 'field'
    else 'staff'
  end
  from public.staff_profiles sp
  join public.roles r on r.id = sp.role_id
  left join public.roles src on src.id = r.copied_from_role_id
  where sp.id = p_staff_id
$$;

-- ---------------------------------------------------------------------------
-- Server-only sign-in steps (server key only)
-- ---------------------------------------------------------------------------

-- Step 1 of a password sign-in. Answers 'proceed' with the hidden login address, or 'refused'
-- (unknown username, locked, disabled, no sign-in yet: all look the same) or 'address_blocked'.
-- Counts the attempt as wrong before the password is checked, so many attempts sent at the same
-- moment can never get more than 5 password checks; a correct password then resets the count.
create or replace function public.auth_begin_password_sign_in(p_portal text, p_username text, p_ip inet)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_username text := app.auth_normalise_username(p_username);
  v_user_id  uuid;
  v_ok       boolean := false;
  v_count    integer;
begin
  perform app.auth_note_visitor_ip(p_ip);
  if app.auth_address_blocked_until(p_ip) is not null then
    return jsonb_build_object('outcome', 'address_blocked');
  end if;

  if p_portal = 'staff' then
    select sp.user_id, sp.status = 'active' into v_user_id, v_ok
    from public.staff_profiles sp
    where sp.username = v_username and sp.user_id is not null;
  elsif p_portal = 'platform' then
    select pl.user_id, pa.is_active and pl.locked_at is null into v_user_id, v_ok
    from app_auth.platform_logins pl
    join public.platform_admins pa on pa.user_id = pl.user_id
    where pl.username = v_username;
  else
    raise exception 'Unknown sign-in portal.' using errcode = '22023';
  end if;

  if v_user_id is null or not coalesce(v_ok, false) then
    perform app.auth_record_address_failure(p_ip);
    return jsonb_build_object('outcome', 'refused');
  end if;

  insert into app_auth.sign_in_state (user_id) values (v_user_id) on conflict (user_id) do nothing;
  select failed_password_count into v_count from app_auth.sign_in_state where user_id = v_user_id for update;
  if v_count >= 5 then
    perform app.auth_record_address_failure(p_ip);
    return jsonb_build_object('outcome', 'refused');
  end if;
  update app_auth.sign_in_state
  set failed_password_count = failed_password_count + 1, last_failed_at = now(), updated_at = now()
  where user_id = v_user_id;

  return jsonb_build_object(
    'outcome', 'proceed',
    'user_id', v_user_id,
    'login_email', (select u.email from auth.users u where u.id = v_user_id));
end;
$$;

-- Step 2: the result of the password check. A correct password resets the count; a wrong one
-- counts against the internet address and, at 5 in a row, locks the account.
create or replace function public.auth_finish_password_sign_in(p_user_id uuid, p_succeeded boolean, p_ip inet)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_count    integer;
  v_staff_id uuid;
begin
  perform app.auth_note_visitor_ip(p_ip);
  if p_succeeded then
    update app_auth.sign_in_state
    set failed_password_count = 0, last_signed_in_at = now(), updated_at = now()
    where user_id = p_user_id;
    return jsonb_build_object('locked', false);
  end if;

  perform app.auth_record_address_failure(p_ip);
  select failed_password_count into v_count from app_auth.sign_in_state where user_id = p_user_id;
  if coalesce(v_count, 0) >= 5 then
    select sp.id into v_staff_id from public.staff_profiles sp where sp.user_id = p_user_id;
    if v_staff_id is not null then
      perform app.auth_lock_staff(v_staff_id);
    else
      update app_auth.platform_logins set locked_at = now(), updated_at = now()
      where user_id = p_user_id and locked_at is null;
      perform app.auth_revoke_sessions(p_user_id, 'locked');
    end if;
    return jsonb_build_object('locked', true);
  end if;
  return jsonb_build_object('locked', false);
end;
$$;

-- Step 3: registers the Supabase Auth session HomeDesk just started. When the sign-in method needs
-- an email code, the session reads nothing until the code is entered, and the code is returned
-- (once) with the address to email it to. p_code_verified: the person already entered a code
-- (code-only sign-in).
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
    v_needs_code := coalesce(app.auth_staff_needs_code(v_sp.id), false);
    v_email := v_sp.email;
    v_landing := app.auth_landing(v_sp.id);
    insert into app_auth.sessions (session_id, user_id, kind, tenant_id, staff_id, needs_code, code_verified_at,
                                   ip_address, device_label)
    values (p_session_id, p_user_id, 'staff', v_sp.tenant_id, v_sp.id, v_needs_code or p_code_verified,
            case when p_code_verified then now() end, p_ip, left(p_device_label, 200));
    perform app.log_activity(v_sp.tenant_id, 'access.sign_in.succeeded', 'staff_profiles', v_sp.id, null, null,
                             jsonb_build_object('session_started', true));
  elsif p_portal = 'platform' then
    select pl.email into v_email
    from app_auth.platform_logins pl join public.platform_admins pa on pa.user_id = pl.user_id
    where pl.user_id = p_user_id and pa.is_active and pl.locked_at is null;
    if not found then
      raise exception 'This account cannot sign in.' using errcode = '42501';
    end if;
    -- Super admins always enter an email code (Phase 1 section 3.1).
    v_needs_code := true;
    v_landing := 'platform';
    insert into app_auth.sessions (session_id, user_id, kind, needs_code, code_verified_at, ip_address, device_label)
    values (p_session_id, p_user_id, 'platform', true, case when p_code_verified then now() end, p_ip,
            left(p_device_label, 200));
  else
    raise exception 'Unknown sign-in portal.' using errcode = '22023';
  end if;

  if v_needs_code and not p_code_verified then
    v_code := app.auth_issue_code(p_user_id, p_session_id, p_ip);
    return jsonb_build_object('needs_code', true, 'code', v_code ->> 'code', 'email', v_email, 'landing', v_landing);
  end if;
  return jsonb_build_object('needs_code', false, 'landing', v_landing);
end;
$$;

-- A fresh code for a session waiting for one (at most 5 codes per session).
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
  if not found or v_s.revoked_at is not null or not v_s.needs_code or v_s.code_verified_at is not null then
    return jsonb_build_object('outcome', 'not_waiting');
  end if;
  if (select count(*) from app_auth.sign_in_codes c where c.session_id = p_session_id) >= 5 then
    return jsonb_build_object('outcome', 'too_many');
  end if;
  if exists (select 1 from app_auth.sign_in_codes c
             where c.session_id = p_session_id and c.created_at > now() - interval '30 seconds') then
    return jsonb_build_object('outcome', 'wait');
  end if;
  v_email := case v_s.kind
    when 'staff' then (select sp.email from public.staff_profiles sp where sp.id = v_s.staff_id)
    else (select pl.email from app_auth.platform_logins pl where pl.user_id = v_s.user_id)
  end;
  v_code := app.auth_issue_code(v_s.user_id, p_session_id, p_ip);
  return jsonb_build_object('outcome', 'sent', 'code', v_code ->> 'code', 'email', v_email);
end;
$$;

-- Code-only sign-in (tenant method "Email OTP only"), step 1. Always answers with a challenge id
-- so the screen looks the same whether or not the username can sign in with a code; the code and
-- email come back only when it can.
create or replace function public.auth_begin_code_sign_in(p_username text, p_ip inet) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_username text := app.auth_normalise_username(p_username);
  v_sp       public.staff_profiles%rowtype;
  v_code     jsonb;
  v_id       uuid;
begin
  perform app.auth_note_visitor_ip(p_ip);
  if app.auth_address_blocked_until(p_ip) is not null then
    return jsonb_build_object('outcome', 'address_blocked');
  end if;
  select sp.* into v_sp
  from public.staff_profiles sp
  join public.tenant_settings ts on ts.tenant_id = sp.tenant_id
  where sp.username = v_username and sp.user_id is not null and sp.status = 'active'
    and sp.email is not null and ts.sign_in_method = 'email_otp';
  if not found then
    perform app.auth_record_address_failure(p_ip);
    insert into app_auth.sign_in_codes (user_id, code_hash, expires_at, ip_address)
    values (null, extensions.crypt(app.auth_new_code(), extensions.gen_salt('bf', 6)), now() + interval '10 minutes', p_ip)
    returning id into v_id;
    return jsonb_build_object('outcome', 'sent', 'challenge_id', v_id);
  end if;
  -- No more than 5 codes in 15 minutes for one person, so nobody can flood their inbox.
  if (select count(*) from app_auth.sign_in_codes c
      where c.user_id = v_sp.user_id and c.session_id is null and c.created_at > now() - interval '15 minutes') >= 5 then
    insert into app_auth.sign_in_codes (user_id, code_hash, expires_at, ip_address, cancelled_at)
    values (null, 'x', now(), p_ip, now())
    returning id into v_id;
    return jsonb_build_object('outcome', 'sent', 'challenge_id', v_id);
  end if;
  v_code := app.auth_issue_code(v_sp.user_id, null, p_ip);
  return jsonb_build_object('outcome', 'sent', 'challenge_id', v_code ->> 'code_id',
                            'code', v_code ->> 'code', 'email', v_sp.email);
end;
$$;

-- Code-only sign-in, step 2. On 'ok' the server starts a Supabase Auth session for the returned
-- login address and registers it with auth_start_session(..., p_code_verified => true).
create or replace function public.auth_verify_code_sign_in(p_challenge_id uuid, p_code text, p_ip inet) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_outcome text;
  v_user_id uuid;
begin
  perform app.auth_note_visitor_ip(p_ip);
  if app.auth_address_blocked_until(p_ip) is not null then
    return jsonb_build_object('outcome', 'address_blocked');
  end if;
  v_outcome := app.auth_check_code(p_challenge_id, p_code, p_ip);
  if v_outcome <> 'ok' then
    return jsonb_build_object('outcome', v_outcome);
  end if;
  select c.user_id into v_user_id from app_auth.sign_in_codes c where c.id = p_challenge_id;
  -- The account may have been locked or disabled while the code was on its way.
  if not exists (select 1 from public.staff_profiles sp where sp.user_id = v_user_id and sp.status = 'active') then
    return jsonb_build_object('outcome', 'expired');
  end if;
  return jsonb_build_object('outcome', 'ok', 'user_id', v_user_id,
                            'login_email', (select u.email from auth.users u where u.id = v_user_id));
end;
$$;

-- ---------------------------------------------------------------------------
-- One-time links (server-only: the person holding the link is not signed in)
-- ---------------------------------------------------------------------------

-- Looks at a link without using it. p_username: for an Owner set-up link, the username the Owner
-- wants (checked for format and that nobody else has it).
create or replace function public.auth_check_link(p_token text, p_username text default null) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_l   app_auth.one_time_links%rowtype;
  v_sp  public.staff_profiles%rowtype;
  v_username text := app.auth_normalise_username(p_username);
  v_username_ok boolean;
begin
  select * into v_l from app_auth.one_time_links where token_hash = app.auth_hash_token(p_token);
  if not found or v_l.used_at is not null or v_l.cancelled_at is not null or v_l.expires_at <= now() then
    return jsonb_build_object('valid', false);
  end if;
  select * into v_sp from public.staff_profiles where id = v_l.staff_id;
  if v_sp.status = 'disabled' then
    return jsonb_build_object('valid', false);
  end if;
  if v_l.purpose = 'owner_setup' and p_username is not null then
    v_username_ok := v_username ~ '^[a-z0-9.-]{4,30}$'
      and not exists (select 1 from public.staff_profiles o where o.username = v_username and o.id <> v_sp.id)
      and not exists (select 1 from app_auth.platform_logins pl where pl.username = v_username);
  end if;
  return jsonb_build_object(
    'valid', true,
    'purpose', v_l.purpose,
    'staff_id', v_sp.id,
    'user_id', v_sp.user_id,
    'full_name', v_sp.full_name,
    'username', v_sp.username,
    'company', (select t.display_name from public.tenants t where t.id = v_sp.tenant_id),
    'login_email', coalesce((select u.email from auth.users u where u.id = v_sp.user_id),
                            app.auth_internal_login_email('staff', v_sp.id)),
    'expires_at', v_l.expires_at,
    'username_ok', v_username_ok);
end;
$$;

-- Uses a link, after the server has set the new password in Supabase Auth for p_user_id. Links the
-- sign-in to the staff member, applies the Owner's chosen username, and ends every other session
-- of the person (a reset means someone else may know the old password).
create or replace function public.auth_complete_link(p_token text, p_user_id uuid, p_username text default null)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_l   app_auth.one_time_links%rowtype;
  v_sp  public.staff_profiles%rowtype;
  v_username text := app.auth_normalise_username(p_username);
  v_check jsonb;
begin
  select * into v_l from app_auth.one_time_links where token_hash = app.auth_hash_token(p_token) for update;
  if not found or v_l.used_at is not null or v_l.cancelled_at is not null or v_l.expires_at <= now() then
    return jsonb_build_object('outcome', 'invalid');
  end if;
  select * into v_sp from public.staff_profiles where id = v_l.staff_id for update;
  if v_sp.status = 'disabled' or (v_sp.user_id is not null and v_sp.user_id <> p_user_id) then
    return jsonb_build_object('outcome', 'invalid');
  end if;
  if (select u.email from auth.users u where u.id = p_user_id)
     is distinct from coalesce((select u.email from auth.users u where u.id = v_sp.user_id),
                               app.auth_internal_login_email('staff', v_sp.id)) then
    return jsonb_build_object('outcome', 'invalid');
  end if;
  if v_l.purpose = 'owner_setup' then
    v_check := public.auth_check_link(p_token, p_username);
    if not coalesce((v_check ->> 'username_ok')::boolean, false) then
      return jsonb_build_object('outcome', 'username_taken');
    end if;
  end if;

  update app_auth.one_time_links set used_at = now() where id = v_l.id;
  update public.staff_profiles
  set user_id = p_user_id,
      username = case when v_l.purpose = 'owner_setup' then v_username else username end
  where id = v_sp.id;
  insert into app_auth.sign_in_state (user_id) values (p_user_id)
  on conflict (user_id) do update set failed_password_count = 0, updated_at = now();
  perform app.auth_revoke_sessions(p_user_id, 'password_changed');
  perform app.log_activity(v_sp.tenant_id, 'access.one_time_link.used', 'staff_profiles', v_sp.id, null, null,
                           jsonb_build_object('purpose', v_l.purpose));
  return jsonb_build_object('outcome', 'ok', 'username', case when v_l.purpose = 'owner_setup' then v_username else v_sp.username end);
end;
$$;

-- ---------------------------------------------------------------------------
-- Provisioning (server-only): first super admin, and the sandbox Owner's sign-in. Used by the
-- provisioning script; passwords never pass through the database (Supabase Auth hashes them).
-- ---------------------------------------------------------------------------

create or replace function public.auth_provision_platform_admin(
  p_user_id uuid, p_full_name text, p_username text, p_email text
) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  insert into public.platform_admins (user_id, full_name) values (p_user_id, p_full_name)
  on conflict (user_id) do update set full_name = excluded.full_name, updated_at = now();
  insert into app_auth.platform_logins (user_id, username, email)
  values (p_user_id, app.auth_normalise_username(p_username), lower(btrim(p_email)))
  on conflict (user_id) do update set username = excluded.username, email = excluded.email, updated_at = now();
end;
$$;

-- The sign-in id of an existing super admin, so the provisioning script can run again safely.
create or replace function public.auth_platform_user_id(p_username text) returns uuid
language sql stable security definer
set search_path = ''
as $$
  select user_id from app_auth.platform_logins where username = app.auth_normalise_username(p_username)
$$;

create or replace function public.auth_provision_staff_login(p_staff_id uuid, p_user_id uuid, p_username text)
returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_sp public.staff_profiles%rowtype;
begin
  select * into v_sp from public.staff_profiles where id = p_staff_id for update;
  if not found then
    raise exception 'No such staff member.' using errcode = 'P0002';
  end if;
  if v_sp.user_id is not null and v_sp.user_id <> p_user_id then
    raise exception 'This staff member already has a different sign-in.' using errcode = '23505';
  end if;
  update public.staff_profiles
  set user_id = p_user_id, username = coalesce(nullif(app.auth_normalise_username(p_username), ''), username)
  where id = p_staff_id;
  insert into app_auth.sign_in_state (user_id) values (p_user_id) on conflict (user_id) do nothing;
end;
$$;

-- ---------------------------------------------------------------------------
-- The signed-in user's own session (callable by signed-in users; each acts only on the session
-- named inside their own sign-in token)
-- ---------------------------------------------------------------------------

create or replace function app.auth_my_session_id() returns uuid
language sql stable
set search_path = ''
as $$
  select nullif(auth.jwt() ->> 'session_id', '')::uuid
$$;

-- State of my session: live, needs_code, ended (with reason), idle, or unknown (not started by HomeDesk).
create or replace function public.my_session() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_s    app_auth.sessions%rowtype;
  v_idle integer;
begin
  select * into v_s from app_auth.sessions
  where session_id = app.auth_my_session_id() and user_id = auth.uid();
  if not found then
    return jsonb_build_object('status', 'unknown');
  end if;
  v_idle := coalesce((select ts.idle_sign_out_minutes from public.tenant_settings ts where ts.tenant_id = v_s.tenant_id), 30);
  return jsonb_build_object(
    'status', case
      when v_s.revoked_at is not null then 'ended'
      when v_s.needs_code and v_s.code_verified_at is null then 'needs_code'
      when v_s.last_seen_at <= now() - make_interval(mins => v_idle) then 'idle'
      else 'live' end,
    'ended_reason', v_s.revoked_reason,
    'kind', v_s.kind,
    'idle_minutes', v_idle,
    'last_seen_at', v_s.last_seen_at);
end;
$$;

-- Heartbeat: the person did something on screen. Only a live session is kept alive.
create or replace function public.my_session_touch() returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  update app_auth.sessions s set last_seen_at = now()
  where s.session_id = app.auth_my_session_id() and s.user_id = auth.uid()
    and app.session_user_id() is not null;
  return public.my_session();
end;
$$;

-- Ends my session: 'signed_out' (the person pressed Sign out) or 'idle' (the idle timer ran out).
create or replace function public.my_session_end(p_reason text) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  if p_reason not in ('signed_out', 'idle') then
    raise exception 'Unknown reason.' using errcode = '22023';
  end if;
  update app_auth.sessions s set revoked_at = now(), revoked_reason = p_reason
  where s.session_id = app.auth_my_session_id() and s.user_id = auth.uid() and s.revoked_at is null;
end;
$$;

-- Enters the email code for a session (server-only: the server reads the session id from the
-- person's verified sign-in token and passes the verified visitor address, so wrong codes count
-- against the visitor's address, not the server's). ok, wrong, expired, too_many (session ended
-- after 5 tries), address_blocked.
create or replace function public.auth_verify_session_code(p_session_id uuid, p_code text, p_ip inet) returns text
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_code_id uuid;
  v_outcome text;
begin
  perform app.auth_note_visitor_ip(p_ip);
  if app.auth_address_blocked_until(p_ip) is not null then
    return 'address_blocked';
  end if;
  if not exists (select 1 from app_auth.sessions s
                 where s.session_id = p_session_id and s.revoked_at is null
                   and s.needs_code and s.code_verified_at is null) then
    return 'expired';
  end if;
  select c.id into v_code_id from app_auth.sign_in_codes c
  where c.session_id = p_session_id and c.used_at is null and c.cancelled_at is null
  order by c.created_at desc limit 1;
  v_outcome := app.auth_check_code(v_code_id, p_code, p_ip);
  if v_outcome = 'ok' then
    update app_auth.sessions set code_verified_at = now(), last_seen_at = now() where session_id = p_session_id;
  elsif v_outcome = 'too_many' then
    update app_auth.sessions set revoked_at = now(), revoked_reason = 'too_many_code_tries'
    where session_id = p_session_id and revoked_at is null;
  end if;
  return v_outcome;
end;
$$;

-- What the signed-in person may do, for the server to check before any action and for screens to
-- show the right menu. The database checks every permission again on every row.
create or replace function public.my_access() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_staff_id uuid := app.current_staff_id();
  v_sp   public.staff_profiles%rowtype;
  v_role public.roles%rowtype;
  v_ts   public.tenant_settings%rowtype;
begin
  if v_staff_id is null then
    if app.is_super_admin() then
      return jsonb_build_object(
        'kind', 'platform',
        'user_id', auth.uid(),
        'full_name', (select pa.full_name from public.platform_admins pa where pa.user_id = auth.uid()),
        'idle_minutes', 30);
    end if;
    return null;
  end if;
  select * into v_sp from public.staff_profiles where id = v_staff_id;
  select * into v_role from public.roles where id = v_sp.role_id;
  select * into v_ts from public.tenant_settings where tenant_id = v_sp.tenant_id;
  return jsonb_build_object(
    'kind', 'staff',
    'user_id', auth.uid(),
    'staff_id', v_sp.id,
    'tenant_id', v_sp.tenant_id,
    'company', (select t.display_name from public.tenants t where t.id = v_sp.tenant_id),
    'full_name', v_sp.full_name,
    'username', v_sp.username,
    'role_name', v_role.name,
    'is_owner', app.is_owner(),
    'landing', app.auth_landing(v_sp.id),
    'idle_minutes', v_ts.idle_sign_out_minutes,
    'may_change_own_password', v_ts.is_own_password_change_allowed,
    'branch_ids', to_jsonb(app.visible_branch_ids()),
    'permissions', coalesce((
      select jsonb_object_agg(pk.key, app.permission_scope(pk.key))
      from public.permission_keys pk
      where app.permission_scope(pk.key) is not null), '{}'::jsonb));
end;
$$;

-- After the person changed their own password (allowed only when the tenant setting is on; the
-- server checks it first): ends every other session of theirs.
create or replace function public.my_password_changed() returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_staff_id uuid := app.current_staff_id();
begin
  if v_staff_id is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;
  if not (select ts.is_own_password_change_allowed from public.tenant_settings ts
          where ts.tenant_id = app.current_tenant_id()) then
    raise exception 'Your company does not let staff change their own password.' using errcode = '42501';
  end if;
  perform app.auth_revoke_sessions(auth.uid(), 'password_changed', app.auth_my_session_id());
  perform app.log_activity(app.current_tenant_id(), 'access.staff.password_changed', 'staff_profiles', v_staff_id,
                           null, null, null);
end;
$$;

-- ---------------------------------------------------------------------------
-- Rights
-- ---------------------------------------------------------------------------

-- New app functions are not callable by visitors or signed-in users (only by the reviewed
-- functions above, which run as their owner, and by the server). Grants made by the core schema
-- are left as they are.
revoke execute on function
  app.auth_internal_login_email(text, uuid), app.auth_normalise_username(text), app.auth_new_code(),
  app.auth_new_token(), app.auth_hash_token(text), app.auth_address_blocked_until(inet),
  app.auth_record_address_failure(inet), app.auth_revoke_sessions(uuid, text, uuid),
  app.auth_staff_needs_code(uuid), app.auth_lock_staff(uuid), app.auth_issue_code(uuid, uuid, inet),
  app.auth_check_code(uuid, text, inet), app.auth_landing(uuid), app.auth_my_session_id(),
  app.auth_note_visitor_ip(inet)
from public, anon, authenticated;
grant execute on all functions in schema app to service_role;

revoke execute on function
  public.auth_begin_password_sign_in(text, text, inet),
  public.auth_finish_password_sign_in(uuid, boolean, inet),
  public.auth_start_session(text, uuid, uuid, inet, text, boolean),
  public.auth_resend_session_code(uuid, inet),
  public.auth_verify_session_code(uuid, text, inet),
  public.auth_begin_code_sign_in(text, inet),
  public.auth_verify_code_sign_in(uuid, text, inet),
  public.auth_check_link(text, text),
  public.auth_complete_link(text, uuid, text),
  public.auth_provision_platform_admin(uuid, text, text, text),
  public.auth_platform_user_id(text),
  public.auth_provision_staff_login(uuid, uuid, text)
from public, anon, authenticated;
grant execute on function
  public.auth_begin_password_sign_in(text, text, inet),
  public.auth_finish_password_sign_in(uuid, boolean, inet),
  public.auth_start_session(text, uuid, uuid, inet, text, boolean),
  public.auth_resend_session_code(uuid, inet),
  public.auth_verify_session_code(uuid, text, inet),
  public.auth_begin_code_sign_in(text, inet),
  public.auth_verify_code_sign_in(uuid, text, inet),
  public.auth_check_link(text, text),
  public.auth_complete_link(text, uuid, text),
  public.auth_provision_platform_admin(uuid, text, text, text),
  public.auth_platform_user_id(text),
  public.auth_provision_staff_login(uuid, uuid, text)
to service_role;

revoke execute on function
  public.my_session(), public.my_session_touch(), public.my_session_end(text),
  public.my_access(), public.my_password_changed()
from public, anon;
grant execute on function
  public.my_session(), public.my_session_touch(), public.my_session_end(text),
  public.my_access(), public.my_password_changed()
to authenticated, service_role;
