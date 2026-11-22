-- P1 access 4/4: fixes from the independent review of PR 5 (22 Nov 2026). Tier C (login and
-- permissions). Decision DL-030.
--   B1  account actions treat copies of Owner / Branch Manager, and other high-level roles, as the
--       built-in ones (app.is_elevated_role), so a manager cannot reset, disable or unblock them.
--   B2  HomeDesk checks passwords itself, inside the same locked database step that counts wrong
--       tries. Supabase Auth's own password for every person is a long random value nobody knows,
--       so guessing passwords straight against Supabase Auth can never succeed. The hidden sign-in
--       address is random too (not the staff id).
--   S1  an unknown, locked or disabled username costs the same password-hash work as a real one.
--   S2  account actions, own password change and tenant settings run in ONE server-only call that
--       sets the verified visitor address and acts as the caller's live session.
--   S3  changing one's own password no longer goes through Supabase Auth (see B2), so the
--       company setting and the password rules cannot be skipped.
--   S5  a set-up or reset link is used up in the same step that stores the new password.
--   N1  wrong email codes count towards the 5-in-a-row account lock.
--   N2  an IPv6 visitor's whole /64 counts as one address for the address limit.
--   N3  provisioning the super admin again unlocks them.
--   N7  the super admin's tenant settings save is one transaction.

-- ---------------------------------------------------------------------------
-- 1. Passwords and hidden sign-in addresses (B2, S3)
-- ---------------------------------------------------------------------------

create table app_auth.credentials (
  user_id             uuid primary key references auth.users (id) on delete cascade,
  login_email         text not null unique,
  password_hash       text,
  password_changed_at timestamptz,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now()
);
alter table app_auth.credentials enable row level security;
revoke all on app_auth.credentials from public, anon, authenticated, service_role;

comment on table app_auth.credentials is
  'HomeDesk''s own password hash (bcrypt) and the hidden Supabase Auth address of each person. Supabase Auth''s password is random and never used (DL-030).';

-- One-time links for a person with no sign-in yet carry the hidden address their sign-in will get.
alter table app_auth.one_time_links add column login_email text;

drop function if exists app.auth_internal_login_email(text, uuid);

-- A new hidden sign-in address: 128 random bits, never derived from an id or a username.
create or replace function app.auth_new_login_email(p_kind text) returns text
language sql volatile
set search_path = ''
as $$
  select case p_kind when 'staff' then 's.' else 'p.' end
         || encode(extensions.gen_random_bytes(16), 'hex') || '@login.homedesk.invalid'
$$;

-- Same rule as src/core/auth/password-policy.ts (assumption 01-13). Null when the password is fine.
create or replace function app.auth_password_problem(p_password text) returns text
language sql immutable
set search_path = ''
as $$
  select case
    when p_password is null or char_length(p_password) < 8 then 'too_short'
    when octet_length(p_password) > 72 then 'too_long'
    when p_password !~ '[[:alpha:]]' then 'needs_letter'
    when p_password !~ '[[:digit:]]' then 'needs_number'
  end
$$;

-- Stores a new password hash for a person (refuses a password that breaks the rules).
create or replace function app.auth_store_password(p_user_id uuid, p_password text) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_problem text := app.auth_password_problem(p_password);
begin
  if v_problem is not null then
    raise exception 'The password breaks the rules (%).', v_problem using errcode = '22023';
  end if;
  insert into app_auth.credentials (user_id, login_email, password_hash, password_changed_at)
  values (p_user_id, (select u.email from auth.users u where u.id = p_user_id),
          extensions.crypt(p_password, extensions.gen_salt('bf', 10)), now())
  on conflict (user_id) do update
  set password_hash = excluded.password_hash, password_changed_at = now(), updated_at = now();
end;
$$;

-- The hidden address HomeDesk uses to start a Supabase Auth session for a person.
create or replace function app.auth_login_email(p_user_id uuid) returns text
language sql stable security definer
set search_path = ''
as $$
  select coalesce((select c.login_email from app_auth.credentials c where c.user_id = p_user_id),
                  (select u.email from auth.users u where u.id = p_user_id))
$$;

-- ---------------------------------------------------------------------------
-- 2. Address limit by /64 for IPv6 (N2)
-- ---------------------------------------------------------------------------

create or replace function app.auth_address_key(p_ip inet) returns inet
language sql immutable
set search_path = ''
as $$
  select case
    when p_ip is null then '0.0.0.0'::inet
    when family(p_ip) = 6 then network(set_masklen(p_ip, 64))::inet
    else host(p_ip)::inet
  end
$$;

create or replace function app.auth_address_blocked_until(p_ip inet) returns timestamptz
language sql stable security definer
set search_path = ''
as $$
  select b.blocked_until from app_auth.address_blocks b
  where b.ip_address = app.auth_address_key(p_ip) and b.blocked_until > now()
$$;

create or replace function app.auth_record_address_failure(p_ip inet) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_ip inet := app.auth_address_key(p_ip);
begin
  insert into app_auth.address_failures (ip_address) values (v_ip);
  if (select count(*) from app_auth.address_failures f
      where f.ip_address = v_ip and f.failed_at > now() - interval '15 minutes') >= 20 then
    insert into app_auth.address_blocks (ip_address, blocked_until) values (v_ip, now() + interval '15 minutes')
    on conflict (ip_address) do update set blocked_until = excluded.blocked_until;
  end if;
  delete from app_auth.address_failures f where f.ip_address = v_ip and f.failed_at < now() - interval '1 day';
end;
$$;

-- ---------------------------------------------------------------------------
-- 3. Wrong tries on an account: passwords and codes (B2, N1)
-- ---------------------------------------------------------------------------

-- Locks a person: a staff member (Owner and branch managers told) or a super admin.
create or replace function app.auth_lock_user(p_user_id uuid) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_staff_id uuid;
begin
  select sp.id into v_staff_id from public.staff_profiles sp where sp.user_id = p_user_id;
  if v_staff_id is not null then
    perform app.auth_lock_staff(v_staff_id);
  else
    update app_auth.platform_logins set locked_at = now(), updated_at = now()
    where user_id = p_user_id and locked_at is null;
    perform app.auth_revoke_sessions(p_user_id, 'locked');
  end if;
end;
$$;

-- One wrong try (password or code) on an account; the 5th in a row locks it.
create or replace function app.auth_count_failure(p_user_id uuid) returns boolean
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  insert into app_auth.sign_in_state (user_id) values (p_user_id) on conflict (user_id) do nothing;
  update app_auth.sign_in_state
  set failed_password_count = failed_password_count + 1, last_failed_at = now(), updated_at = now()
  where user_id = p_user_id
  returning failed_password_count into v_count;
  if v_count >= 5 then
    perform app.auth_lock_user(p_user_id);
    return true;
  end if;
  return false;
end;
$$;

-- A finished sign-in (password, and code when one is needed): the run of wrong tries starts again.
create or replace function app.auth_signed_in(p_user_id uuid) returns void
language sql volatile security definer
set search_path = ''
as $$
  update app_auth.sign_in_state
  set failed_password_count = 0, last_signed_in_at = now(), updated_at = now()
  where user_id = p_user_id
$$;

-- Checks a code. Outcomes: ok, wrong, expired, too_many (5 tries used). A wrong code also counts
-- against the person's account (N1), so knowing the password alone gives no endless code guesses.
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
  if v_c.user_id is not null and app.auth_count_failure(v_c.user_id) then
    update app_auth.sign_in_codes set cancelled_at = now() where id = v_c.id;
    return 'too_many';
  end if;
  return case when v_c.tries + 1 >= 5 then 'too_many' else 'wrong' end;
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. Password sign-in: one locked step that checks the password (B2, S1)
-- ---------------------------------------------------------------------------

drop function if exists public.auth_begin_password_sign_in(text, text, inet);
drop function if exists public.auth_finish_password_sign_in(uuid, boolean, inet);

-- Answers 'ok' (with the person and their hidden address, for the server to start the Supabase
-- Auth session), 'refused' (unknown username, wrong password, locked, disabled, no sign-in yet:
-- all look the same and cost the same work) or 'address_blocked'.
-- The person's row is locked while the password is checked, so attempts sent at the same moment
-- are checked one after another and never get more than 5 tries.
create or replace function public.auth_password_sign_in(p_portal text, p_username text, p_password text, p_ip inet)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_username   text := app.auth_normalise_username(p_username);
  v_password   text := left(coalesce(p_password, ''), 200);
  v_user_id    uuid;
  v_staff_id   uuid;
  v_ok         boolean := false;
  v_hash       text;
  v_count      integer;
  v_needs_code boolean;
begin
  perform app.auth_note_visitor_ip(p_ip);
  if app.auth_address_blocked_until(p_ip) is not null then
    return jsonb_build_object('outcome', 'address_blocked');
  end if;

  if p_portal = 'staff' then
    select sp.user_id, sp.id, sp.status = 'active' into v_user_id, v_staff_id, v_ok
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

  if v_user_id is not null and coalesce(v_ok, false) then
    insert into app_auth.sign_in_state (user_id) values (v_user_id) on conflict (user_id) do nothing;
    select failed_password_count into v_count from app_auth.sign_in_state where user_id = v_user_id for update;
    select c.password_hash into v_hash from app_auth.credentials c where c.user_id = v_user_id;
  end if;

  if v_hash is null or v_count >= 5 then
    -- Same hashing work as a real check, so the answer time does not tell which usernames exist.
    perform extensions.crypt(v_password, extensions.gen_salt('bf', 10));
    perform app.auth_record_address_failure(p_ip);
    return jsonb_build_object('outcome', 'refused');
  end if;

  if extensions.crypt(v_password, v_hash) is distinct from v_hash then
    perform app.auth_record_address_failure(p_ip);
    perform app.auth_count_failure(v_user_id);
    return jsonb_build_object('outcome', 'refused');
  end if;

  -- Right password. When an email code follows, the run of wrong tries ends only with the code.
  v_needs_code := case when p_portal = 'platform' then true
                       else coalesce(app.auth_staff_needs_code(v_staff_id), false) end;
  if not v_needs_code then
    perform app.auth_signed_in(v_user_id);
  end if;
  return jsonb_build_object('outcome', 'ok', 'user_id', v_user_id, 'login_email', app.auth_login_email(v_user_id));
end;
$$;

-- The email code for a session: a right code finishes the sign-in (and its run of wrong tries).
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
  where s.session_id = p_session_id and s.revoked_at is null and s.needs_code and s.code_verified_at is null;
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

-- Code-only sign-in, step 2: also finishes the run of wrong tries, and returns the hidden address.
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
  if not exists (select 1 from public.staff_profiles sp where sp.user_id = v_user_id and sp.status = 'active') then
    return jsonb_build_object('outcome', 'expired');
  end if;
  perform app.auth_signed_in(v_user_id);
  return jsonb_build_object('outcome', 'ok', 'user_id', v_user_id, 'login_email', app.auth_login_email(v_user_id));
end;
$$;

-- ---------------------------------------------------------------------------
-- 5. One-time links: used up in the same step that stores the password (S5)
-- ---------------------------------------------------------------------------

drop function if exists public.auth_complete_link(text, uuid, text);

-- Looks at a link without using it. login_email: the hidden address the person's sign-in has, or
-- (no sign-in yet) the one the link reserved, for the server to create the Supabase Auth user.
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
    'login_email', case when v_sp.user_id is not null then app.auth_login_email(v_sp.user_id) else v_l.login_email end,
    'expires_at', v_l.expires_at,
    'username_ok', v_username_ok);
end;
$$;

-- Uses a link: in one locked step, checks it, marks it used, stores the new password hash, links
-- the sign-in, applies the Owner's chosen username and ends every session of the person.
-- p_user_id: the Supabase Auth user of the hidden address (the server creates it first, with a
-- random password, when the person has no sign-in yet). Outcomes: ok, invalid, username_taken,
-- username_format, or a password problem (too_short, too_long, needs_letter, needs_number).
create or replace function public.auth_redeem_link(
  p_token text, p_user_id uuid, p_password text, p_username text, p_ip inet
) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_l        app_auth.one_time_links%rowtype;
  v_sp       public.staff_profiles%rowtype;
  v_username text := app.auth_normalise_username(p_username);
  v_expected text;
  v_problem  text;
begin
  perform app.auth_note_visitor_ip(p_ip);
  select * into v_l from app_auth.one_time_links where token_hash = app.auth_hash_token(p_token) for update;
  if not found or v_l.used_at is not null or v_l.cancelled_at is not null or v_l.expires_at <= now() then
    return jsonb_build_object('outcome', 'invalid');
  end if;
  select * into v_sp from public.staff_profiles where id = v_l.staff_id for update;
  if v_sp.status = 'disabled' or (v_sp.user_id is not null and v_sp.user_id <> p_user_id) then
    return jsonb_build_object('outcome', 'invalid');
  end if;
  v_expected := case when v_sp.user_id is not null then app.auth_login_email(v_sp.user_id) else v_l.login_email end;
  if v_expected is null
     or (select u.email from auth.users u where u.id = p_user_id) is distinct from v_expected
     or exists (select 1 from public.staff_profiles o where o.user_id = p_user_id and o.id <> v_sp.id)
     or exists (select 1 from public.platform_admins pa where pa.user_id = p_user_id) then
    return jsonb_build_object('outcome', 'invalid');
  end if;
  if v_l.purpose = 'owner_setup' then
    if v_username !~ '^[a-z0-9.-]{4,30}$' then
      return jsonb_build_object('outcome', 'username_format');
    end if;
    if exists (select 1 from public.staff_profiles o where o.username = v_username and o.id <> v_sp.id)
       or exists (select 1 from app_auth.platform_logins pl where pl.username = v_username) then
      return jsonb_build_object('outcome', 'username_taken');
    end if;
  end if;
  v_problem := app.auth_password_problem(p_password);
  if v_problem is not null then
    return jsonb_build_object('outcome', v_problem);
  end if;

  update app_auth.one_time_links set used_at = now() where id = v_l.id;
  perform app.auth_store_password(p_user_id, p_password);
  update public.staff_profiles
  set user_id = p_user_id,
      username = case when v_l.purpose = 'owner_setup' then v_username else username end
  where id = v_sp.id;
  insert into app_auth.sign_in_state (user_id) values (p_user_id)
  on conflict (user_id) do update set failed_password_count = 0, updated_at = now();
  perform app.auth_revoke_sessions(p_user_id, 'password_changed');
  perform app.log_activity(v_sp.tenant_id, 'access.one_time_link.used', 'staff_profiles', v_sp.id, null, null,
                           jsonb_build_object('purpose', v_l.purpose));
  return jsonb_build_object('outcome', 'ok',
                            'username', case when v_l.purpose = 'owner_setup' then v_username else v_sp.username end);
end;
$$;

-- ---------------------------------------------------------------------------
-- 6. Provisioning (server key only): passwords are hashed here, never by Supabase Auth
-- ---------------------------------------------------------------------------

-- Sets the password of a person the provisioning script created or found. Also unlocks a super
-- admin and clears their wrong tries, so running the script again is the super admin's unlock (N3).
create or replace function public.auth_provision_password(p_user_id uuid, p_password text) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  if not exists (select 1 from auth.users u where u.id = p_user_id) then
    raise exception 'No such sign-in.' using errcode = 'P0002';
  end if;
  perform app.auth_store_password(p_user_id, p_password);
  insert into app_auth.sign_in_state (user_id) values (p_user_id)
  on conflict (user_id) do update set failed_password_count = 0, updated_at = now();
  update app_auth.platform_logins set locked_at = null, updated_at = now() where user_id = p_user_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- 7. Acting as the caller's live session in one server-only call (S2)
-- ---------------------------------------------------------------------------

-- Makes the rest of this transaction run as the person of a live HomeDesk session: every
-- permission helper then sees them exactly as it would on their own request. The server reads the
-- session id from the person's verified sign-in token.
create or replace function app.auth_act_as_session(p_session_id uuid) returns uuid
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_user_id uuid;
begin
  select s.user_id into v_user_id from app_auth.sessions s where s.session_id = p_session_id;
  if v_user_id is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_user_id, 'role', 'authenticated', 'session_id', p_session_id)::text, true);
  -- Older API servers also set the single-claim setting, which auth.uid() reads first.
  if nullif(current_setting('request.jwt.claim.sub', true), '') is not null then
    perform set_config('request.jwt.claim.sub', v_user_id::text, true);
  end if;
  if app.session_user_id() is distinct from v_user_id then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;
  return v_user_id;
end;
$$;

-- B1: a role whose copy chain starts at the Owner role counts as the Owner.
create or replace function app.auth_is_owner_role(p_role_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  with recursive chain as (
    select r.id, r.base_key, r.copied_from_role_id, 1 as depth from public.roles r where r.id = p_role_id
    union all
    select r.id, r.base_key, r.copied_from_role_id, c.depth + 1
    from public.roles r join chain c on r.id = c.copied_from_role_id
    where c.depth < 20
  )
  select exists (select 1 from chain where base_key = 'owner')
$$;

-- B1: only the Owner (or the super admin) acts on a person in a high-level role: Owner, Branch
-- Manager, their copies, or any role granting Manage staff, Manage settings or All branches.
create or replace function app.auth_target_staff(p_staff_id uuid, p_permission text)
returns public.staff_profiles
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_sp public.staff_profiles%rowtype;
begin
  select * into v_sp from public.staff_profiles where id = p_staff_id;
  if not found then
    raise exception 'You cannot do this for that staff member.' using errcode = '42501';
  end if;
  if app.is_super_admin() then
    return v_sp;
  end if;
  if v_sp.tenant_id is distinct from app.current_tenant_id()
     or v_sp.id = app.current_staff_id()
     or not (app.is_owner() or (p_permission is not null and app.has_permission(p_permission)
                                and app.can_see_staff(v_sp.id))) then
    raise exception 'You cannot do this for that staff member.' using errcode = '42501';
  end if;
  if not app.is_owner() and app.is_elevated_role(v_sp.role_id) then
    raise exception 'Only the Owner can do this for a person in a manager-level role.' using errcode = '42501';
  end if;
  return v_sp;
end;
$$;

drop function if exists app.auth_role_key(uuid);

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
  set status = 'disabled', disabled_at = now(), disabled_reason = left(btrim(p_reason), 500)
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

create or replace function public.access_issue_link(p_staff_id uuid) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_sp       public.staff_profiles%rowtype := app.auth_target_staff(p_staff_id, 'access.issue_reset_links');
  v_is_owner boolean;
  v_purpose  text;
  v_token    text := app.auth_new_token();
  v_expires  timestamptz := now() + interval '24 hours';
begin
  v_is_owner := app.auth_is_owner_role(v_sp.role_id);
  if v_is_owner and not app.is_super_admin() then
    raise exception 'Only the HomeDesk super admin can issue a link for the Owner.' using errcode = '42501';
  end if;
  if v_sp.status = 'disabled' then
    raise exception 'A disabled account cannot get a link. Re-enable it first.' using errcode = '22023';
  end if;
  v_purpose := case
    when v_sp.user_id is not null then 'password_reset'
    when v_is_owner then 'owner_setup'
    else 'staff_setup' end;
  update app_auth.one_time_links set cancelled_at = now()
  where staff_id = v_sp.id and used_at is null and cancelled_at is null;
  insert into app_auth.one_time_links
    (tenant_id, staff_id, purpose, token_hash, issued_by_user_id, issued_by_kind, expires_at, login_email)
  values
    (v_sp.tenant_id, v_sp.id, v_purpose, app.auth_hash_token(v_token), auth.uid(),
     case when app.current_staff_id() is not null then 'staff' else 'super_admin' end, v_expires,
     case when v_sp.user_id is null then app.auth_new_login_email('staff') end);
  perform app.log_activity(v_sp.tenant_id, 'access.one_time_link.issued', 'staff_profiles', v_sp.id, null, null,
                           jsonb_build_object('purpose', v_purpose, 'expires_at', v_expires));
  return jsonb_build_object('token', v_token, 'purpose', v_purpose, 'expires_at', v_expires,
                            'full_name', v_sp.full_name, 'mobile', v_sp.mobile);
end;
$$;

-- The one entry point for account actions (S2). Server key only: the server passes the session id
-- from the caller's verified sign-in token and the verified visitor address; the database sets the
-- address and acts as that live session, then every check of the action itself runs as before.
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
    when 'sign_out_everywhere' then
      return jsonb_build_object('ok', true, 'sessions_ended', public.access_sign_out_everywhere(p_staff_id));
    when 'link' then return public.access_issue_link(p_staff_id);
    else raise exception 'Unknown action.' using errcode = '22023';
  end case;
  return jsonb_build_object('ok', true);
end;
$$;

-- Own password change (S2, S3, re-review R3): only when the company setting is on, only with the
-- current password, and with the password rules; every other session of the person ends, this one
-- stays. A wrong current password counts towards the 5-in-a-row lock, so someone at a desk left
-- signed in cannot guess it. Outcomes: ok, forbidden, wrong_current, or a password problem.
drop function if exists public.my_password_changed();

create or replace function public.auth_change_own_password(
  p_session_id uuid, p_current_password text, p_password text, p_ip inet
) returns text
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_user_id  uuid := app.auth_act_as_session(p_session_id);
  v_staff_id uuid := app.current_staff_id();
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
  if v_hash is null
     or extensions.crypt(left(coalesce(p_current_password, ''), 200), v_hash) is distinct from v_hash then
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
                           null, null, null);
  return 'ok';
end;
$$;

-- Super admin: a tenant's super-admin settings, saved together or not at all (N7), with the
-- visitor address (S2). Outcomes: ok, not_found; refused with 42501 for anyone but a super admin.
create or replace function public.platform_save_tenant_settings(
  p_session_id uuid, p_ip inet, p_tenant_id uuid, p_values jsonb
) returns text
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if not app.is_super_admin() then
    raise exception 'Only the HomeDesk super admin can change these settings.' using errcode = '42501';
  end if;
  update public.tenants
  set display_name = p_values ->> 'display_name', legal_name = p_values ->> 'legal_name'
  where id = p_tenant_id;
  if not found then
    return 'not_found';
  end if;
  update public.tenant_settings
  set currency_code = p_values ->> 'currency_code',
      time_zone = p_values ->> 'time_zone',
      phone_country_code = p_values ->> 'phone_country_code',
      sign_in_method = p_values ->> 'sign_in_method',
      idle_sign_out_minutes = (p_values ->> 'idle_sign_out_minutes')::integer,
      is_own_password_change_allowed = (p_values ->> 'is_own_password_change_allowed')::boolean
  where tenant_id = p_tenant_id;
  return 'ok';
end;
$$;

-- ---------------------------------------------------------------------------
-- Rights
-- ---------------------------------------------------------------------------

revoke execute on function
  app.auth_new_login_email(text), app.auth_password_problem(text), app.auth_store_password(uuid, text),
  app.auth_login_email(uuid), app.auth_address_key(inet), app.auth_lock_user(uuid),
  app.auth_count_failure(uuid), app.auth_signed_in(uuid), app.auth_act_as_session(uuid),
  app.auth_is_owner_role(uuid)
from public, anon, authenticated;
grant execute on all functions in schema app to service_role;

-- The account actions are reached only through access_action (S2).
revoke execute on function
  public.access_unblock(uuid), public.access_disable(uuid, text), public.access_reenable(uuid, text),
  public.access_sign_out_everywhere(uuid), public.access_issue_link(uuid)
from public, anon, authenticated;

revoke execute on function
  public.auth_password_sign_in(text, text, text, inet),
  public.auth_redeem_link(text, uuid, text, text, inet),
  public.auth_provision_password(uuid, text),
  public.access_action(uuid, inet, text, uuid, text),
  public.auth_change_own_password(uuid, text, text, inet),
  public.platform_save_tenant_settings(uuid, inet, uuid, jsonb)
from public, anon, authenticated;
grant execute on function
  public.auth_password_sign_in(text, text, text, inet),
  public.auth_redeem_link(text, uuid, text, text, inet),
  public.auth_provision_password(uuid, text),
  public.access_action(uuid, inet, text, uuid, text),
  public.auth_change_own_password(uuid, text, text, inet),
  public.platform_save_tenant_settings(uuid, inet, uuid, jsonb)
to service_role;
