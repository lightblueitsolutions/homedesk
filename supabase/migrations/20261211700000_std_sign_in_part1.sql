-- Standard v4.1 step 8, sign-in part 1 (DL-2860 to DL-2879). Tier C: login and permissions.
-- See docs/tier-c/p9-m8-sign-in-part-1.md for the plain-language review cards (TC-P9M8-01..07).
--
--   1. Username rule (standard 5.1): a-z, 0-9, dot, hyphen, underscore; 3 to 30; starts and ends
--      with a letter or digit. Every existing username is checked first (DL-2860).
--   2. A deactivated person's username is freed 12 months after they were deactivated; the old
--      name is kept in released_username for history (DL-2862).
--   3. The live "available / taken" check, for the staff form only (DL-2861).
--   4. Sign in with username, email or mobile number (DL-2863). An exact username or email always
--      wins; a mobile number must match exactly one account.
--   5. Email code (OTP) sign-in always available to every staff member with an email, whatever the
--      company's sign-in method, including a person invited but not yet set up (DL-2864).
--   6. Codes: 3 wrong tries end a code; at most 3 codes per person in any 5 minutes, all kinds
--      together; at most 3 codes per password sign-in (DL-2865, DL-2866).
--   7. Sessions: 7 days at most from sign-in (AI assistant connections keep their own limits);
--      new companies start with an 8-hour idle sign-out (DL-2867, DL-2868).
--   8. Emails are unique across HomeDesk (DL-2869). "Email required" is enforced by the staff form
--      door in the step 9 migration (20261211710000), which rewrites app.admin_save_staff.

-- ---------------------------------------------------------------------------
-- 1. Username rule
-- ---------------------------------------------------------------------------

create or replace function app.username_is_valid(p_username text) returns boolean
language sql immutable
set search_path = ''
as $$
  select coalesce(p_username ~ '^[a-z0-9][a-z0-9._-]{1,28}[a-z0-9]$', false)
$$;

comment on function app.username_is_valid(text) is
  'Standard 5.1: lowercase a-z, 0-9, dot, hyphen, underscore; 3 to 30; starts and ends with a letter or digit.';
revoke execute on function app.username_is_valid(text) from public, anon;
grant execute on function app.username_is_valid(text) to authenticated, service_role;

-- Existing usernames are checked before the rule changes: the migration stops, and nothing
-- changes, if any username would break the new rule.
do $$
declare
  v_bad integer;
begin
  select count(*) into v_bad from (
    select username from public.staff_profiles where not app.username_is_valid(username)
    union all
    select username from app_auth.platform_logins where not app.username_is_valid(username)) x;
  if v_bad > 0 then
    raise exception '% existing username(s) break the new username rule; fix them first.', v_bad;
  end if;
end;
$$;

alter table public.staff_profiles drop constraint staff_profiles_username_check;
alter table app_auth.platform_logins drop constraint platform_logins_username_check;
alter table app_auth.platform_logins
  add constraint platform_logins_username_check
  check (username ~ '^[a-z0-9][a-z0-9._-]{1,28}[a-z0-9]$');

-- ---------------------------------------------------------------------------
-- 2. Freed usernames (12 months after deactivation)
-- ---------------------------------------------------------------------------

alter table public.staff_profiles
  add column released_username text,
  add column username_released_at timestamptz;
alter table public.staff_profiles alter column username drop not null;
alter table public.staff_profiles
  add constraint staff_profiles_username_check
    check (username ~ '^[a-z0-9][a-z0-9._-]{1,28}[a-z0-9]$'),
  -- Only a deactivated person may be without a username, and only once it was released.
  add constraint staff_profiles_username_released
    check ((username is null) = (username_released_at is not null)
           and (username is not null or status = 'disabled')),
  add constraint staff_profiles_released_username_check
    check (released_username is null or char_length(released_username) <= 30);

comment on column public.staff_profiles.released_username is
  'The username a deactivated person had before it was freed for reuse 12 months after deactivation (standard 5.1).';

-- Daily: frees the usernames of people deactivated 12 months ago or more. Safe to repeat.
create or replace function app.run_username_release() returns integer
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_sp    record;
  v_count integer := 0;
begin
  for v_sp in
    select sp.id, sp.tenant_id, sp.username
    from public.staff_profiles sp
    where sp.status = 'disabled' and sp.username is not null
      and sp.disabled_at <= now() - interval '12 months'
    for update skip locked
  loop
    update public.staff_profiles
    set released_username = v_sp.username, username = null, username_released_at = now()
    where id = v_sp.id;
    perform app.log_activity(v_sp.tenant_id, 'access.staff.username_released', 'staff_profiles', v_sp.id, null,
                             jsonb_build_object('username', v_sp.username), jsonb_build_object('username', null));
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

revoke execute on function app.run_username_release() from public, anon, authenticated;

-- Every day at 02:40 UTC. Re-running this migration replaces the job.
select cron.schedule('homedesk-username-release', '40 2 * * *', $$select app.run_username_release()$$);

-- Re-enable: as before (P1, 20261122200200), and a person whose username was freed gets a new
-- username in the staff form first.
create or replace function public.access_reenable(p_staff_id uuid, p_reason text) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_sp public.staff_profiles%rowtype := app.auth_target_staff(p_staff_id, null);
begin
  if not (app.is_owner() or app.is_super_admin()) then
    raise exception 'Only the Owner can re-enable an account.' using errcode = '42501';
  end if;
  if char_length(btrim(coalesce(p_reason, ''))) < 3 then
    raise exception 'Give a reason.' using errcode = '22023';
  end if;
  if v_sp.status <> 'disabled' then
    raise exception 'This account is not disabled.' using errcode = '22023';
  end if;
  if v_sp.username is null then
    raise exception 'Give this person a new username first.' using errcode = '22023', hint = 'needs_username';
  end if;
  update public.staff_profiles set status = 'active', disabled_at = null, disabled_reason = null where id = v_sp.id;
  if v_sp.user_id is not null then
    update app_auth.sign_in_state set failed_password_count = 0, updated_at = now() where user_id = v_sp.user_id;
  end if;
  perform app.log_activity(v_sp.tenant_id, 'access.staff.re_enabled', 'staff_profiles', v_sp.id, null,
                           jsonb_build_object('status', 'disabled'),
                           jsonb_build_object('status', 'active', 'reason', left(btrim(p_reason), 500)));
end;
$$;

-- The other places that check a chosen username (Owner set-up link, platform users) use the new
-- rule: their old pattern is swapped for app.username_is_valid, and this stops if a body changed.
do $$
declare
  v_fn  text;
  v_def text;
  v_new text;
begin
  foreach v_fn in array array[
    'public.auth_check_link(text, text)',
    'public.auth_redeem_link(text, uuid, text, text, inet)',
    'public.platform_user_action(uuid, inet, text, uuid, jsonb)'
  ] loop
    v_def := pg_get_functiondef(v_fn::regprocedure);
    v_new := replace(replace(v_def,
      'v_username !~ ''^[a-z0-9.-]{4,30}$''', 'not app.username_is_valid(v_username)'),
      'v_username ~ ''^[a-z0-9.-]{4,30}$''', 'app.username_is_valid(v_username)');
    if v_new = v_def then
      raise exception 'Function % no longer has the old username pattern; update this migration.', v_fn;
    end if;
    execute v_new;
  end loop;
end;
$$;

-- ---------------------------------------------------------------------------
-- 3. The live username check (staff form only)
-- ---------------------------------------------------------------------------

-- 'available', 'taken' or 'invalid'. Only for a person who may add staff; changing an existing
-- person's username (p_staff_id given) is the Owner's alone, as in the staff form. Answers nothing
-- else about the account that has the name. The route in front of it allows 60 checks a minute
-- per internet address (standard 1.4).
create or replace function public.access_username_check(p_username text, p_staff_id uuid default null)
returns text
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_username text := app.auth_normalise_username(p_username);
begin
  if app.current_staff_id() is null or not app.has_permission('access.manage_staff') then
    raise exception 'You may not manage staff.' using errcode = '42501';
  end if;
  if p_staff_id is not null and not app.is_owner() then
    raise exception 'Only the Owner can change a username.' using errcode = '42501';
  end if;
  if not app.username_is_valid(v_username) then
    return 'invalid';
  end if;
  if exists (select 1 from public.staff_profiles s where s.username = v_username and s.id is distinct from p_staff_id)
     or exists (select 1 from app_auth.platform_logins pl where pl.username = v_username) then
    return 'taken';
  end if;
  return 'available';
end;
$$;

revoke execute on function public.access_username_check(text, uuid) from public, anon;
grant execute on function public.access_username_check(text, uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 4. Username, email or mobile number at sign-in
-- ---------------------------------------------------------------------------

-- Emails are unique across HomeDesk, so an email finds at most one person (standard 7.2).
do $$
begin
  if exists (select 1 from public.staff_profiles where email is not null
             group by lower(email) having count(*) > 1) then
    raise exception 'Two staff share an email address; fix that before emails become unique.';
  end if;
end;
$$;
create unique index staff_profiles_email_key on public.staff_profiles (lower(email)) where email is not null;
create index staff_profiles_mobile_idx on public.staff_profiles (mobile);
create index platform_logins_email_idx on app_auth.platform_logins (lower(email));

-- The staff member a typed identity names, or null. An exact username always wins, then an exact
-- email; anything else is read as a mobile number, which must match exactly one person who is not
-- deactivated. A number without a country code is tried with each company's own code, so no
-- country is assumed by HomeDesk itself (sign-in flow standard section 2).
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
        where s.mobile = any (v_cands) and s.status <> 'disabled'
        limit 2) sp;
  if cardinality(v_found) = 1 then
    return v_found[1];
  end if;
  return null;
end;
$$;

comment on function app.auth_find_staff(text) is
  'The staff member a typed sign-in identity names: exact username, then exact email, then a mobile number matching exactly one person (DL-2863).';

-- A super admin types a username or their email.
create or replace function app.auth_find_platform_user(p_identity text) returns uuid
language sql stable security definer
set search_path = ''
as $$
  select coalesce(
    (select pl.user_id from app_auth.platform_logins pl where pl.username = lower(btrim(coalesce(p_identity, '')))),
    (select min(pl.user_id::text)::uuid from app_auth.platform_logins pl
     where lower(pl.email) = lower(btrim(coalesce(p_identity, '')))
     having count(*) = 1))
$$;

revoke execute on function app.auth_find_staff(text), app.auth_find_platform_user(text)
  from public, anon, authenticated;

-- Password sign-in: as before (20261122200300), with the identity found by app.auth_find_staff.
create or replace function public.auth_password_sign_in(p_portal text, p_username text, p_password text, p_ip inet)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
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
    where sp.id = app.auth_find_staff(p_username) and sp.user_id is not null;
  elsif p_portal = 'platform' then
    select pl.user_id, pa.is_active and pl.locked_at is null into v_user_id, v_ok
    from app_auth.platform_logins pl
    join public.platform_admins pa on pa.user_id = pl.user_id
    where pl.user_id = app.auth_find_platform_user(p_username);
  else
    raise exception 'Unknown sign-in portal.' using errcode = '22023';
  end if;

  if v_user_id is not null and coalesce(v_ok, false) then
    insert into app_auth.sign_in_state (user_id) values (v_user_id) on conflict (user_id) do nothing;
    select failed_password_count into v_count from app_auth.sign_in_state where user_id = v_user_id for update;
    select c.password_hash into v_hash from app_auth.credentials c where c.user_id = v_user_id;
  end if;

  if v_hash is null or v_count >= 5 then
    -- Same hashing work as a real check, so the answer time does not tell which accounts exist.
    perform extensions.crypt(v_password, extensions.gen_salt('bf', 10));
    perform app.auth_record_address_failure(p_ip);
    return jsonb_build_object('outcome', 'refused');
  end if;

  if extensions.crypt(v_password, v_hash) is distinct from v_hash then
    perform app.auth_record_address_failure(p_ip);
    perform app.auth_count_failure(v_user_id);
    return jsonb_build_object('outcome', 'refused');
  end if;

  v_needs_code := case when p_portal = 'platform' then true
                       else coalesce(app.auth_staff_needs_code(v_staff_id), false) end;
  if not v_needs_code then
    perform app.auth_signed_in(v_user_id);
  end if;
  return jsonb_build_object('outcome', 'ok', 'user_id', v_user_id, 'login_email', app.auth_login_email(v_user_id));
end;
$$;

-- ---------------------------------------------------------------------------
-- 5 and 6. Email codes: always available, 3 tries, 3 per 5 minutes
-- ---------------------------------------------------------------------------

-- A code may belong to a person invited but not yet set up (no sign-in yet): then it names the
-- staff member, and the hidden sign-in address reserved for them. purpose: what the code is for
-- (step 9 adds the Owner handover codes); a sign-in only ever accepts a 'sign_in' code.
alter table app_auth.sign_in_codes
  add column staff_id uuid references public.staff_profiles (id) on delete restrict,
  add column login_email text,
  add column purpose text not null default 'sign_in';
alter table app_auth.sign_in_codes
  add constraint sign_in_codes_purpose_check check (purpose in ('sign_in')),
  add constraint sign_in_codes_staff_needs_email check (staff_id is null or login_email is not null);
create index sign_in_codes_staff_idx on app_auth.sign_in_codes (staff_id) where staff_id is not null;
create index sign_in_codes_recent_idx on app_auth.sign_in_codes (user_id, created_at desc);

comment on table app_auth.sign_in_codes is
  'Email codes, hashed. Single use, 10 minutes, 3 wrong tries; at most 3 per person in 5 minutes (standard 5.4, 1.4).';

-- May this person be sent another code of this kind now? At most 3 in any 5 minutes, counted
-- separately per kind (review B2), so that codes a stranger asks for by name never stop the person's
-- own sign-in:
--   session    codes after a correct password (only the person can cause these);
--   code_only  codes asked for with just a username, email or mobile number;
--   handover   Owner handover codes (asked for from a signed-in session).
-- Codes already entered correctly do not count.
create or replace function app.auth_code_quota_ok(p_kind text, p_user_id uuid, p_staff_id uuid default null)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select (select count(*) from app_auth.sign_in_codes c
          where c.created_at > now() - interval '5 minutes'
            -- A code the person entered correctly is done with: only codes still unconfirmed count,
            -- so someone who finishes three sign-ins in a row can sign in a fourth time.
            and c.used_at is null
            and ((p_user_id is not null and c.user_id = p_user_id)
                 or (p_staff_id is not null and c.staff_id = p_staff_id))
            and case p_kind
                  when 'session' then c.purpose = 'sign_in' and c.session_id is not null
                  when 'code_only' then c.purpose = 'sign_in' and c.session_id is null
                  when 'handover' then c.purpose in ('handover_from', 'handover_to')
                  else true end) < 3
$$;

-- As before (20261122200100), plus the staff member for a person without a sign-in yet. Only the
-- hash is kept; the plain digits are returned once so the server can email them.
create or replace function app.auth_issue_code(p_user_id uuid, p_session_id uuid, p_ip inet,
                                               p_staff_id uuid default null, p_login_email text default null)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_code text := app.auth_new_code();
  v_id   uuid;
begin
  update app_auth.sign_in_codes c set cancelled_at = now()
  where c.used_at is null and c.cancelled_at is null and c.purpose = 'sign_in'
    and ((p_session_id is not null and c.session_id = p_session_id)
         or (p_session_id is null and p_user_id is not null and c.user_id = p_user_id and c.session_id is null)
         or (p_session_id is null and p_user_id is null and p_staff_id is not null and c.staff_id = p_staff_id));
  insert into app_auth.sign_in_codes (user_id, session_id, staff_id, login_email, code_hash, expires_at, ip_address)
  values (p_user_id, p_session_id, case when p_user_id is null then p_staff_id end,
          case when p_user_id is null then p_login_email end,
          extensions.crypt(v_code, extensions.gen_salt('bf', 6)), now() + interval '10 minutes', p_ip)
  returning id into v_id;
  return jsonb_build_object('code_id', v_id, 'code', v_code);
end;
$$;

drop function if exists app.auth_issue_code(uuid, uuid, inet);

-- Checks a code: ok, wrong, expired, too_many. 3 wrong tries end the code (standard 5.4). A wrong
-- code also counts against the person's account (5 in a row lock it), as before.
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
  if v_c.tries >= 3 then
    return 'too_many';
  end if;
  if (v_c.user_id is not null or v_c.staff_id is not null) and coalesce(p_code, '') ~ '^[0-9]{6}$'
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
  if v_c.tries + 1 >= 3 then
    update app_auth.sign_in_codes set cancelled_at = now() where id = v_c.id;
    return 'too_many';
  end if;
  return 'wrong';
end;
$$;

-- Code-only sign-in, step 1. Always answers with a challenge id, so the screen looks the same
-- whether or not the identity names someone; the code and email come back only when it does.
-- Now open to every active staff member with an email (standard 5.4), including a person who has
-- not set up a sign-in yet (standard 7.1, invited), EXCEPT in a company whose sign-in method is
-- password plus email code: there both checks stay required and a code alone never signs anyone
-- in (Ibrahim, decision card 11 Dec 2026, DL-2895). Such a person gets the same stand-in answer as
-- an unknown identity, so the screen does not tell which company or method an account has.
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
  select sp.* into v_sp
  from public.staff_profiles sp
  join public.tenant_settings ts on ts.tenant_id = sp.tenant_id
  where sp.id = app.auth_find_staff(p_username) and sp.status = 'active' and sp.email is not null
    and ts.sign_in_method <> 'password_email_otp';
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

-- Code-only sign-in, step 2. 'ok' with the person's hidden address; or, for a person invited but
-- not yet set up, 'needs_account' with the address reserved for them: the server creates the
-- Supabase Auth user for it and links it with public.auth_attach_code_user.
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
  -- The company may have moved to password plus email code since the code was sent (DL-2895).
  if exists (select 1 from public.staff_profiles sp
             join public.tenant_settings ts on ts.tenant_id = sp.tenant_id
             where (sp.id = v_c.staff_id or (v_c.user_id is not null and sp.user_id = v_c.user_id))
               and ts.sign_in_method = 'password_email_otp') then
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

-- Links the Supabase Auth user the server just created for an invited person's reserved address,
-- within 5 minutes of the right code. 'ok' with the user and address, or 'expired'.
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
     or (select ts.sign_in_method from public.tenant_settings ts where ts.tenant_id = v_sp.tenant_id)
        = 'password_email_otp'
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

revoke execute on function public.auth_attach_code_user(uuid, uuid, inet) from public, anon, authenticated;
grant execute on function public.auth_attach_code_user(uuid, uuid, inet) to service_role;

-- A session's code after a password (as 20261122200100, with the 5-minute limit): the first code
-- is sent only within the limit; otherwise 'too_many_codes' and no code.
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
    v_needs_code := true;
    v_landing := 'platform';
    insert into app_auth.sessions (session_id, user_id, kind, needs_code, code_verified_at, ip_address, device_label)
    values (p_session_id, p_user_id, 'platform', true, case when p_code_verified then now() end, p_ip,
            left(p_device_label, 200));
  else
    raise exception 'Unknown sign-in portal.' using errcode = '22023';
  end if;

  if v_needs_code and not p_code_verified then
    if not app.auth_code_quota_ok('session', p_user_id) then
      return jsonb_build_object('needs_code', true, 'too_many_codes', true, 'landing', v_landing);
    end if;
    v_code := app.auth_issue_code(p_user_id, p_session_id, p_ip);
    return jsonb_build_object('needs_code', true, 'code', v_code ->> 'code', 'email', v_email, 'landing', v_landing);
  end if;
  return jsonb_build_object('needs_code', false, 'landing', v_landing);
end;
$$;

-- A fresh code for a session waiting for one: at most 3 codes per session (the first and two
-- resends), 30 seconds apart, and within the person's 3 codes in 5 minutes.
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

revoke execute on function app.auth_code_quota_ok(text, uuid, uuid),
  app.auth_issue_code(uuid, uuid, inet, uuid, text) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 7. Sessions: 7 days at most; 8-hour idle for new companies
-- ---------------------------------------------------------------------------

alter table public.tenant_settings alter column idle_sign_out_minutes set default 480;

-- Same as Phase 4 (20261202800000), plus: a session counts for 7 days after sign-in at most
-- (standard 5.5). An AI assistant's connection keeps its own token limits (DL-2867).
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
    and s.last_seen_at > now() - make_interval(mins => coalesce(ts.idle_sign_out_minutes, 30) + 2)
    and (s.is_ai_connector or s.created_at > now() - interval '7 days')
    and (sub.status is null or sub.status in ('active', 'read_only')
         or (sub.status = 'scheduled_for_removal' and not coalesce(s.is_ai_connector, false)
             and app.p4_is_company_owner(s.user_id, s.tenant_id)))
$$;
comment on function app.session_user_id() is
  'The signed-in user''s id, but only while their HomeDesk session is live (not ended, not idle, not past 7 days, code entered when needed) and their company is not paused (DL-1520, DL-2867).';

-- Same as Phase 4, plus the 7-day limit: an older session reads "ended, expired"; and the moment
-- it ends ('expires_at'), so the gatekeeper never remembers a live answer past it.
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
