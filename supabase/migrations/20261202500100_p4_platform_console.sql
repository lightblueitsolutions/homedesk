-- P4 step 2 (P4-M1): super admin console and the view-only Support role. Tier C (login and
-- permissions, tenant separation). Cards TC-P4M1-05 to TC-P4M1-08; decisions DL-1509 to DL-1520.
--
--   * my_access() tells the screens whether a platform user is a Super admin or Support.
--   * Console reads (tenant list with plan, state, branches, paid until, SMS credits and map loads;
--     a tenant's modules) for every platform user; nobody else gets a row.
--   * Platform users: the Super admin adds Super admins and Support users, changes their role,
--     switches them off and on, and makes a one-time set-up link (24 hours, works once, stored
--     only as a hash). Platform sign-in stays password plus email code for both roles.
--   * Every platform door is server-only (the server key) and acts as the caller's live session,
--     then checks the Super admin in the database (same shape as access_action, P1 review S2).

-- ===========================================================================
-- 1. Who is signed in: platform role for the screens
-- ===========================================================================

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
    if app.is_platform_user() then
      return jsonb_build_object(
        'kind', 'platform',
        'user_id', auth.uid(),
        'full_name', (select pa.full_name from public.platform_admins pa where pa.user_id = auth.uid()),
        'platform_role', (select pa.platform_role from public.platform_admins pa where pa.user_id = auth.uid()),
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

-- ===========================================================================
-- 2. Reads that Support shares with the Super admin
-- ===========================================================================

create or replace function public.organisation_ids()
returns table (tenant_id uuid, organisation_id text)
language sql stable security definer
set search_path = ''
as $$
  select t.id, t.organisation_id
  from public.tenants t
  where app.is_platform_user()
     or (t.id = app.current_tenant_id() and app.is_owner())
  order by t.display_name
$$;

create or replace function public.access_sign_in_overview(p_tenant_id uuid default null)
returns table (staff_id uuid, has_sign_in boolean, live_sessions integer, last_signed_in_at timestamptz,
               link_expires_at timestamptz)
language sql stable security definer
set search_path = ''
as $$
  select sp.id,
         sp.user_id is not null,
         (select count(*)::int from app_auth.sessions s
          where s.user_id = sp.user_id and s.revoked_at is null and s.last_seen_at > now() - interval '8 hours'),
         st.last_signed_in_at,
         (select max(l.expires_at) from app_auth.one_time_links l
          where l.staff_id = sp.id and l.used_at is null and l.cancelled_at is null and l.expires_at > now())
  from public.staff_profiles sp
  left join app_auth.sign_in_state st on st.user_id = sp.user_id
  where (app.is_platform_user() and sp.tenant_id = p_tenant_id)
     or (sp.tenant_id = app.current_tenant_id()
         and (app.is_owner() or (app.has_permission('access.manage_staff') and app.can_see_staff(sp.id))))
  order by sp.full_name
$$;

-- The tenant list (Phase 4 section 3.2): one row per tenant with plan, state, branches used and
-- allowed, paid until, SMS credits, map loads this month (tenant's own calendar month) and staff.
-- Empty for anyone who is not a platform user.
create or replace function public.platform_tenant_list()
returns table (tenant_id uuid, display_name text, legal_name text, organisation_id text, plan_key text, plan_name text,
               status text, billing_cycle text, branches_used integer, allowed_branches integer, paid_until date,
               sms_credits integer, map_loads_this_month integer, staff_count integer, created_at timestamptz)
language sql stable security definer
set search_path = ''
as $$
  select t.id, t.display_name, t.legal_name, t.organisation_id, p.plan_key, p.name,
         s.status, s.billing_cycle,
         (select count(*)::int from public.branches b where b.tenant_id = t.id and b.is_active),
         s.allowed_branches, s.paid_until,
         (select ss.balance_credits from public.sms_settings ss where ss.tenant_id = t.id),
         (select coalesce(sum(mu.loads), 0)::int from public.map_usage mu
          where mu.tenant_id = t.id
            and mu.used_on >= date_trunc('month', now() at time zone coalesce(ts.time_zone, 'Asia/Kolkata'))::date),
         (select count(*)::int from public.staff_profiles sp where sp.tenant_id = t.id and sp.status <> 'disabled'),
         t.created_at
  from public.tenants t
  left join public.tenant_settings ts on ts.tenant_id = t.id
  left join public.tenant_subscriptions s on s.tenant_id = t.id
  left join public.plans p on p.id = s.plan_id
  where app.is_platform_user()
  order by t.display_name
$$;

-- A tenant's modules: what the plan says, the override, and the result (section 6.3).
create or replace function public.platform_tenant_modules(p_tenant_id uuid)
returns table (module_key text, from_plan boolean, override_state text, is_on boolean, is_required boolean)
language sql stable security definer
set search_path = ''
as $$
  select k.module_key,
         coalesce(pm.is_on, false),
         coalesce(o.override_state, 'from_plan'),
         case coalesce(o.override_state, 'from_plan') when 'on' then true when 'off' then false
              else coalesce(pm.is_on, false) end,
         k.module_key = any (app.p4_required_module_keys())
  from unnest(app.p4_module_keys()) with ordinality as k(module_key, ord)
  join public.tenant_subscriptions s on s.tenant_id = p_tenant_id
  left join public.plan_modules pm on pm.plan_id = s.plan_id and pm.module_key = k.module_key
  left join public.tenant_module_overrides o on o.tenant_id = p_tenant_id and o.module_key = k.module_key
  where app.is_platform_user()
  order by k.ord
$$;

-- ===========================================================================
-- 3. Platform users and their set-up links
-- ===========================================================================

create table app_auth.platform_links (
  id                  uuid primary key default gen_random_uuid(),
  user_id             uuid not null references public.platform_admins (user_id) on delete restrict,
  token_hash          text not null unique,
  issued_by_user_id   uuid not null references public.platform_admins (user_id) on delete restrict,
  expires_at          timestamptz not null,
  used_at             timestamptz,
  cancelled_at        timestamptz,
  created_at          timestamptz not null default now()
);

create index platform_links_user_idx on app_auth.platform_links (user_id);
create index platform_links_issuer_idx on app_auth.platform_links (issued_by_user_id);
alter table app_auth.platform_links enable row level security;
revoke all on app_auth.platform_links from public, anon, authenticated;

comment on table app_auth.platform_links is
  'One-time set-up links for platform users (24 hours, once). Only the hash is stored.';

-- Super admin's list of platform users: name, username, sign-in code email, role, on/off, last
-- sign-in, unused link. Empty for anyone else (Support included: Phase 4 3.2 lists this screen
-- for the Super admin).
create or replace function public.platform_users_list()
returns table (user_id uuid, full_name text, username text, email text, platform_role text, is_active boolean,
               is_locked boolean, has_password boolean, last_signed_in_at timestamptz, link_expires_at timestamptz,
               created_at timestamptz)
language sql stable security definer
set search_path = ''
as $$
  select pa.user_id, pa.full_name, pl.username, pl.email, pa.platform_role, pa.is_active,
         pl.locked_at is not null,
         exists (select 1 from app_auth.credentials c where c.user_id = pa.user_id and c.password_hash is not null),
         st.last_signed_in_at,
         (select max(l.expires_at) from app_auth.platform_links l
          where l.user_id = pa.user_id and l.used_at is null and l.cancelled_at is null and l.expires_at > now()),
         pa.created_at
  from public.platform_admins pa
  join app_auth.platform_logins pl on pl.user_id = pa.user_id
  left join app_auth.sign_in_state st on st.user_id = pa.user_id
  where app.is_super_admin()
  order by pa.is_active desc, pa.full_name
$$;

-- A new set-up link for a platform user: earlier unused links are cancelled. Returns the token.
create or replace function app.p4_issue_platform_link(p_user_id uuid) returns text
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_token text := translate(encode(extensions.gen_random_bytes(32), 'base64'), '+/=', '-_');
begin
  update app_auth.platform_links set cancelled_at = now()
  where user_id = p_user_id and used_at is null and cancelled_at is null;
  insert into app_auth.platform_links (user_id, token_hash, issued_by_user_id, expires_at)
  values (p_user_id, app.auth_hash_token(v_token), app.session_user_id(), now() + interval '24 hours');
  return v_token;
end;
$$;

-- The one platform user door (server key only). Acts as the caller's live session, then checks the
-- Super admin. Actions:
--   add         p_target = the new Supabase Auth user the server made for a random hidden address;
--               values: full_name, username, email, role. Returns a set-up link token.
--   set_role    values: role. Not on oneself.
--   deactivate  ends every session at once. Not on oneself.
--   reactivate
--   new_link    a fresh set-up link (earlier ones stop working).
-- The last active Super admin can never be switched off or made Support.
-- Outcomes (jsonb): {outcome: ok, token?} or {outcome: username_taken | username_format | invalid |
-- not_found | self | last_super_admin}. Anyone but a Super admin: 42501.
create or replace function public.platform_user_action(
  p_session_id uuid, p_ip inet, p_action text, p_target uuid, p_values jsonb default '{}'::jsonb
) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_me        uuid;
  v_pa        public.platform_admins%rowtype;
  v_username  text;
  v_email     text;
  v_name      text;
  v_role      text;
  v_token     text;
begin
  v_me := app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if not app.is_super_admin() then
    raise exception 'Only a HomeDesk super admin can manage platform users.' using errcode = '42501';
  end if;
  if p_target is null then
    return jsonb_build_object('outcome', 'invalid');
  end if;

  if p_action = 'add' then
    v_name := btrim(p_values ->> 'full_name');
    v_username := app.auth_normalise_username(p_values ->> 'username');
    v_email := lower(btrim(p_values ->> 'email'));
    v_role := p_values ->> 'role';
    if v_name is null or char_length(v_name) not between 2 and 120
       or v_role is null or v_role not in ('super_admin', 'support')
       or v_email is null or char_length(v_email) > 254 or v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
      return jsonb_build_object('outcome', 'invalid');
    end if;
    if v_username is null or v_username !~ '^[a-z0-9.-]{4,30}$' then
      return jsonb_build_object('outcome', 'username_format');
    end if;
    -- Usernames are unique across all of HomeDesk (staff and platform).
    if exists (select 1 from public.staff_profiles sp where sp.username = v_username)
       or exists (select 1 from app_auth.platform_logins pl where pl.username = v_username) then
      return jsonb_build_object('outcome', 'username_taken');
    end if;
    -- The sign-in must be brand new: no staff member, platform user or password uses it yet, and it
    -- carries a HomeDesk hidden platform address.
    if not exists (select 1 from auth.users u where u.id = p_target
                   and u.email ~ '^p\.[0-9a-f]{32}@login\.homedesk\.invalid$')
       or exists (select 1 from public.staff_profiles sp where sp.user_id = p_target)
       or exists (select 1 from public.platform_admins pa where pa.user_id = p_target)
       or exists (select 1 from app_auth.credentials c where c.user_id = p_target) then
      return jsonb_build_object('outcome', 'invalid');
    end if;
    insert into public.platform_admins (user_id, full_name, platform_role, created_by_user_id)
    values (p_target, v_name, v_role, v_me);
    insert into app_auth.platform_logins (user_id, username, email) values (p_target, v_username, v_email);
    insert into app_auth.credentials (user_id, login_email)
    values (p_target, (select u.email from auth.users u where u.id = p_target));
    v_token := app.p4_issue_platform_link(p_target);
    perform app.log_platform_activity('platform.platform_user.added', 'platform_admins', p_target, null,
                                      jsonb_build_object('full_name', v_name, 'username', v_username, 'role', v_role));
    return jsonb_build_object('outcome', 'ok', 'token', v_token);
  end if;

  -- Serialise changes that could leave no active Super admin (two people switching each other off):
  -- every active Super admin row is locked first, always in the same order, then the target.
  perform 1 from public.platform_admins where is_active and platform_role = 'super_admin'
  order by user_id for update;
  -- The caller may have been switched off by someone else while this call waited.
  if not app.is_super_admin() then
    raise exception 'Only a HomeDesk super admin can manage platform users.' using errcode = '42501';
  end if;
  select * into v_pa from public.platform_admins where user_id = p_target for update;
  if not found then
    return jsonb_build_object('outcome', 'not_found');
  end if;

  if p_action = 'set_role' then
    v_role := p_values ->> 'role';
    if v_role is null or v_role not in ('super_admin', 'support') then
      return jsonb_build_object('outcome', 'invalid');
    end if;
    if p_target = v_me then
      return jsonb_build_object('outcome', 'self');
    end if;
    if v_role = v_pa.platform_role then
      return jsonb_build_object('outcome', 'ok');
    end if;
    if v_pa.platform_role = 'super_admin' and v_pa.is_active
       and (select count(*) from public.platform_admins where is_active and platform_role = 'super_admin') <= 1 then
      return jsonb_build_object('outcome', 'last_super_admin');
    end if;
    update public.platform_admins set platform_role = v_role, updated_at = now() where user_id = p_target;
    perform app.auth_revoke_sessions(p_target, 'signed_out_everywhere');
    perform app.log_platform_activity('platform.platform_user.role_changed', 'platform_admins', p_target,
                                      jsonb_build_object('role', v_pa.platform_role), jsonb_build_object('role', v_role));
    return jsonb_build_object('outcome', 'ok');

  elsif p_action = 'deactivate' then
    if p_target = v_me then
      return jsonb_build_object('outcome', 'self');
    end if;
    if not v_pa.is_active then
      return jsonb_build_object('outcome', 'ok');
    end if;
    if v_pa.platform_role = 'super_admin'
       and (select count(*) from public.platform_admins where is_active and platform_role = 'super_admin') <= 1 then
      return jsonb_build_object('outcome', 'last_super_admin');
    end if;
    update public.platform_admins set is_active = false, deactivated_at = now(), updated_at = now()
    where user_id = p_target;
    update app_auth.platform_links set cancelled_at = now()
    where user_id = p_target and used_at is null and cancelled_at is null;
    perform app.auth_revoke_sessions(p_target, 'disabled');
    perform app.log_platform_activity('platform.platform_user.deactivated', 'platform_admins', p_target, null, null);
    return jsonb_build_object('outcome', 'ok');

  elsif p_action = 'reactivate' then
    if v_pa.is_active then
      return jsonb_build_object('outcome', 'ok');
    end if;
    update public.platform_admins set is_active = true, deactivated_at = null, updated_at = now()
    where user_id = p_target;
    update app_auth.sign_in_state set failed_password_count = 0, updated_at = now() where user_id = p_target;
    update app_auth.platform_logins set locked_at = null, updated_at = now() where user_id = p_target;
    perform app.log_platform_activity('platform.platform_user.reactivated', 'platform_admins', p_target, null, null);
    return jsonb_build_object('outcome', 'ok');

  elsif p_action = 'new_link' then
    if not v_pa.is_active then
      return jsonb_build_object('outcome', 'invalid');
    end if;
    v_token := app.p4_issue_platform_link(p_target);
    perform app.log_platform_activity('platform.platform_user.link_issued', 'platform_admins', p_target, null, null);
    return jsonb_build_object('outcome', 'ok', 'token', v_token);
  end if;

  return jsonb_build_object('outcome', 'invalid');
end;
$$;

-- Looks at a platform set-up link without using it (server key only, before anyone signs in).
create or replace function public.auth_check_platform_link(p_token text) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_l  app_auth.platform_links%rowtype;
  v_pa public.platform_admins%rowtype;
begin
  select * into v_l from app_auth.platform_links where token_hash = app.auth_hash_token(p_token);
  if not found or v_l.used_at is not null or v_l.cancelled_at is not null or v_l.expires_at <= now() then
    return jsonb_build_object('valid', false);
  end if;
  select * into v_pa from public.platform_admins where user_id = v_l.user_id;
  if not v_pa.is_active then
    return jsonb_build_object('valid', false);
  end if;
  return jsonb_build_object(
    'valid', true,
    'purpose', 'platform_setup',
    'full_name', v_pa.full_name,
    'username', (select pl.username from app_auth.platform_logins pl where pl.user_id = v_l.user_id),
    'expires_at', v_l.expires_at);
end;
$$;

-- Uses a platform set-up link: in one locked step, checks it, marks it used, stores the password
-- hash, clears wrong tries and ends every session of the person. Outcomes: ok, invalid, or a
-- password problem (too_short, too_long, needs_letter, needs_number).
create or replace function public.auth_redeem_platform_link(p_token text, p_password text, p_ip inet) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_l       app_auth.platform_links%rowtype;
  v_pa      public.platform_admins%rowtype;
  v_problem text;
begin
  perform app.auth_note_visitor_ip(p_ip);
  select * into v_l from app_auth.platform_links where token_hash = app.auth_hash_token(p_token) for update;
  if not found or v_l.used_at is not null or v_l.cancelled_at is not null or v_l.expires_at <= now() then
    return jsonb_build_object('outcome', 'invalid');
  end if;
  select * into v_pa from public.platform_admins where user_id = v_l.user_id for update;
  if not v_pa.is_active then
    return jsonb_build_object('outcome', 'invalid');
  end if;
  v_problem := app.auth_password_problem(p_password);
  if v_problem is not null then
    return jsonb_build_object('outcome', v_problem);
  end if;
  update app_auth.platform_links set used_at = now() where id = v_l.id;
  perform app.auth_store_password(v_l.user_id, p_password);
  insert into app_auth.sign_in_state (user_id) values (v_l.user_id)
  on conflict (user_id) do update set failed_password_count = 0, updated_at = now();
  update app_auth.platform_logins set locked_at = null, updated_at = now() where user_id = v_l.user_id;
  perform app.auth_revoke_sessions(v_l.user_id, 'password_changed');
  insert into public.platform_activity_log (actor_user_id, action, record_type, record_id, ip_address)
  values (v_l.user_id, 'platform.platform_user.link_used', 'platform_admins', v_l.user_id, app.request_ip());
  return jsonb_build_object('outcome', 'ok',
                            'username', (select pl.username from app_auth.platform_logins pl where pl.user_id = v_l.user_id));
end;
$$;

-- Provisioning (server key only): sets a provisioned platform user's role. Used by
-- scripts/provision-accounts.mjs, which makes the first Super admin and the test Support user.
create or replace function public.auth_provision_platform_role(p_user_id uuid, p_role text) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  if p_role not in ('super_admin', 'support') then
    raise exception 'Unknown platform role.' using errcode = '22023';
  end if;
  update public.platform_admins set platform_role = p_role, updated_at = now() where user_id = p_user_id;
  if not found then
    raise exception 'No such platform user.' using errcode = 'P0002';
  end if;
end;
$$;

-- ===========================================================================
-- 4. Rights
-- ===========================================================================

revoke execute on function app.p4_issue_platform_link(uuid) from public, anon, authenticated;
grant execute on function app.p4_issue_platform_link(uuid) to service_role;

-- Console reads: signed-in users may call them; each returns rows only to platform users.
revoke execute on function public.platform_tenant_list(), public.platform_tenant_modules(uuid),
  public.platform_users_list() from public, anon;
grant execute on function public.platform_tenant_list(), public.platform_tenant_modules(uuid),
  public.platform_users_list() to authenticated, service_role;

-- Doors and link steps: server key only.
revoke execute on function public.platform_user_action(uuid, inet, text, uuid, jsonb),
  public.auth_check_platform_link(text), public.auth_redeem_platform_link(text, text, inet),
  public.auth_provision_platform_role(uuid, text)
from public, anon, authenticated;
grant execute on function public.platform_user_action(uuid, inet, text, uuid, jsonb),
  public.auth_check_platform_link(text), public.auth_redeem_platform_link(text, text, inet),
  public.auth_provision_platform_role(uuid, text)
to service_role;
