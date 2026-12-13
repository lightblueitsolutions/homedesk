-- Standard 6.1 §1.4, sign-in limits (DL-3100 to DL-3109). Tier C: login and permissions.
-- See docs/tier-c/p61-m11-sign-in-limits.md for the plain-language review card (TC-P61M11-01..03).
--
--   1. A lock from wrong tries opens by itself after 15 minutes (Ibrahim, answer 6 to the 6.1
--      audit, 12 Dec 2026). A manager can still unlock sooner (Unblock), as before.
--   2. Five wrong tries within 10 minutes lock the account; an older run of wrong tries starts again.
--   3. At most 3 sign-in codes per person in any 5 minutes, every kind of code counted together
--      (sign-in after a password, email-code sign-in, Owner handover), replacing the per-kind
--      count of DL-2893.
-- Nothing else changes: the 20-per-address block, 3 tries per code and the account actions stay.

-- ---------------------------------------------------------------------------
-- 1. When a lock opens
-- ---------------------------------------------------------------------------

alter table app_auth.sign_in_state add column locked_until timestamptz;
comment on column app_auth.sign_in_state.locked_until is
  'When a lock from wrong tries opens by itself (standard 1.4: 15 minutes). Null: not locked by wrong tries.';

-- People locked today: 15 minutes from their last wrong try (or from now when none is recorded).
update app_auth.sign_in_state st
set locked_until = coalesce(st.last_failed_at, now()) + interval '15 minutes', updated_at = now()
where exists (select 1 from public.staff_profiles sp where sp.user_id = st.user_id and sp.status = 'locked')
   or exists (select 1 from app_auth.platform_logins pl where pl.user_id = st.user_id and pl.locked_at is not null);

-- Opens a lock whose 15 minutes have passed: the account is Active again, the run of wrong tries
-- starts again, and the activity log says it opened by itself. Does nothing otherwise. Called at the
-- start of every sign-in attempt, so no scheduled job is needed (standard 13: no extra database load).
create or replace function app.auth_release_expired_lock(p_user_id uuid) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_until timestamptz;
  v_sp    public.staff_profiles%rowtype;
begin
  if p_user_id is null then
    return;
  end if;
  select st.locked_until into v_until from app_auth.sign_in_state st where st.user_id = p_user_id for update;
  if v_until is null or v_until > now() then
    return;
  end if;
  update app_auth.sign_in_state
  set locked_until = null, failed_password_count = 0, updated_at = now()
  where user_id = p_user_id;
  select * into v_sp from public.staff_profiles where user_id = p_user_id for update;
  if found and v_sp.status = 'locked' then
    update public.staff_profiles set status = 'active' where id = v_sp.id;
    perform app.log_activity(v_sp.tenant_id, 'access.staff.unlocked_automatically', 'staff_profiles', v_sp.id, null,
                             jsonb_build_object('status', 'locked'), jsonb_build_object('status', 'active'));
  elsif not found then
    update app_auth.platform_logins set locked_at = null, updated_at = now()
    where user_id = p_user_id and locked_at is not null;
  end if;
end;
$$;

revoke execute on function app.auth_release_expired_lock(uuid) from public, anon, authenticated;

-- A manager's Unblock also clears the 15-minute timer (as before, 20261122200200, plus that line).
create or replace function public.access_unblock(p_staff_id uuid) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_sp public.staff_profiles%rowtype := app.auth_target_staff(p_staff_id, 'access.unblock_accounts');
begin
  if v_sp.status = 'disabled' then
    raise exception 'A disabled account cannot be unblocked. The Owner can re-enable it.' using errcode = '42501';
  end if;
  if v_sp.status <> 'locked' then
    raise exception 'This account is not locked.' using errcode = '22023';
  end if;
  update public.staff_profiles set status = 'active' where id = v_sp.id;
  if v_sp.user_id is not null then
    update app_auth.sign_in_state set failed_password_count = 0, locked_until = null, updated_at = now()
    where user_id = v_sp.user_id;
  end if;
  perform app.log_activity(v_sp.tenant_id, 'access.staff.unblocked', 'staff_profiles', v_sp.id, null,
                           jsonb_build_object('status', 'locked'), jsonb_build_object('status', 'active'));
end;
$$;

-- ---------------------------------------------------------------------------
-- Locking: as before (20261123233000, 20261122200300), plus the 15-minute timer
-- ---------------------------------------------------------------------------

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
  -- Opens again by itself after 15 minutes (standard 1.4, DL-3101).
  if v_sp.user_id is not null then
    update app_auth.sign_in_state set locked_until = now() + interval '15 minutes', updated_at = now()
    where user_id = v_sp.user_id;
  end if;
  if v_sp.user_id is not null then
    perform app.auth_revoke_sessions(v_sp.user_id, 'locked');
  end if;
  perform app.log_activity(v_sp.tenant_id, 'access.staff.locked', 'staff_profiles', v_sp.id, null,
                           jsonb_build_object('status', v_sp.status), jsonb_build_object('status', 'locked', 'opens_after_minutes', 15));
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
                       jsonb_build_object('staff_name', v_sp.full_name), 'staff_profiles', v_sp.id,
                       '/staff/' || v_sp.id::text);
  end loop;
end;
$$;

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
    update app_auth.sign_in_state set locked_until = now() + interval '15 minutes', updated_at = now()
    where user_id = p_user_id;
    perform app.auth_revoke_sessions(p_user_id, 'locked');
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- 2. Five wrong tries within 10 minutes (as before, 20261122200300, with the window)
-- ---------------------------------------------------------------------------

create or replace function app.auth_count_failure(p_user_id uuid) returns boolean
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  insert into app_auth.sign_in_state (user_id) values (p_user_id) on conflict (user_id) do nothing;
  -- Only wrong tries in the last 10 minutes count (standard 1.4): an older run starts again at one.
  update app_auth.sign_in_state
  set failed_password_count = case when last_failed_at > now() - interval '10 minutes'
                                   then failed_password_count + 1 else 1 end,
      last_failed_at = now(), updated_at = now()
  where user_id = p_user_id
  returning failed_password_count into v_count;
  if v_count >= 5 then
    perform app.auth_lock_user(p_user_id);
    return true;
  end if;
  return false;
end;
$$;

-- Password sign-in: as before (20261211700000), and an expired lock opens first.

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
  v_last_failed timestamptz;
begin
  perform app.auth_note_visitor_ip(p_ip);
  if app.auth_address_blocked_until(p_ip) is not null then
    return jsonb_build_object('outcome', 'address_blocked');
  end if;

  -- A lock from wrong tries opens by itself after 15 minutes (standard 1.4, DL-3101).
  if p_portal = 'staff' then
    perform app.auth_release_expired_lock((select sp.user_id from public.staff_profiles sp
                                            where sp.id = app.auth_find_staff(p_username)));
  elsif p_portal = 'platform' then
    perform app.auth_release_expired_lock(app.auth_find_platform_user(p_username));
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
    select failed_password_count, last_failed_at into v_count, v_last_failed
    from app_auth.sign_in_state where user_id = v_user_id for update;
    select c.password_hash into v_hash from app_auth.credentials c where c.user_id = v_user_id;
  end if;

  if v_hash is null or v_count >= 5 and v_last_failed > now() - interval '10 minutes' then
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

-- Email-code sign-in, step 1: as before (20261211700000), and an expired lock opens first.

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

-- ---------------------------------------------------------------------------
-- 3. Three codes per person in 5 minutes, every kind together
-- ---------------------------------------------------------------------------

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
            -- Every kind of code together (standard 1.4, DL-3102); p_kind is kept for the callers.
            and p_kind is not null) < 3
$$;

revoke execute on function app.auth_code_quota_ok(text, uuid, uuid) from public, anon, authenticated;
