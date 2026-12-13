-- LBIT standard 6.1 §22, AI connector (MCP), on the QuDesk model (DL-3900 to DL-3912).
-- Tier C: login, permissions, tenant separation. Cards TC-P11M27-01 (switches and gate),
-- TC-P11M27-02 (sign-in through Supabase's OAuth server), TC-P11M27-03 (roles and permission keys).
--
-- A person connects an AI app (Claude, ChatGPT, ...) to their own HomeDesk account through
-- Supabase's built-in OAuth 2.1 server. Each token the app gets is a normal Supabase sign-in token
-- that also carries the app's `client_id`. HomeDesk accepts such a token only while ALL of these
-- hold, checked on every statement (app.session_user_id, which every row rule and door reads), so
-- ending any of them stops the token at once, before its hour runs out:
--   * the connection exists and is live: HomeDesk's own connect page made it, after the normal
--     sign-in (and a fresh email code when the person's sign-in needs one), and nobody disconnected it;
--   * the company's AI assistant access is On (Off by default; §22.4);
--   * the person's role may connect an AI assistant (No by default, Yes for the Owner; §22.5);
--   * the person's own "My AI access" is On (§22.6);
--   * the person is active, the company is not paused, and Supabase still holds the session.
-- What the AI may do is then what the person may do: the same row rules, permissions, doors and
-- activity log. Every activity log row written under an AI token is marked with the AI app's name
-- ("via AI assistant (Claude)", §22.7). Product staff (HomeDesk's own console) never connect.
--
-- This replaces the November design (DL-1000 to DL-1013: HomeDesk's own OAuth server, sealed tokens,
-- a fixed permission allow-list). Its live connections end here; its tables stay, empty of live
-- rows, so the company-removal job that empties them keeps working.

-- ===========================================================================
-- 0. Retire the November connector
-- ===========================================================================

-- Every live connection ends, and its HomeDesk session with it. People connect again through the
-- new link.
update app_auth.ai_grants set revoked_at = now(), revoked_reason = 'disconnected'
where revoked_at is null;
update app_auth.sessions set revoked_at = now(), revoked_reason = 'ai_disconnected'
where is_ai_connector and revoked_at is null;
delete from app_auth.ai_tokens;
delete from app_auth.ai_call_counts;
delete from app_auth.ai_auth_codes where used_at is null;

drop trigger if exists tenant_settings_ai_connector on public.tenant_settings;

-- The November doors (registration, authorise, code, tokens, refresh, revoke, screens).
do $$
declare
  r record;
begin
  for r in
    select p.oid::regprocedure as fn
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where (n.nspname = 'public' and p.proname in (
             'ai_register_client', 'ai_client', 'ai_authorize', 'ai_redeem_code', 'ai_activate_grant',
             'ai_use_token', 'ai_begin_refresh', 'ai_undo_refresh', 'ai_finish_refresh', 'ai_revoke_token',
             'my_ai_connector', 'ai_connections', 'ai_connector_action'))
       or (n.nspname = 'app' and p.proname in (
             'ai_fail', 'ai_redirect_ok', 'ai_pkce_s256', 'ai_store_tokens', 'ai_grant_live',
             'ai_staff_may_connect', 'ai_revoke_grant', 'tg_tenant_settings_ai_connector'))
  loop
    execute format('drop function %s', r.fn);
  end loop;
end;
$$;

-- ===========================================================================
-- 1. The three switches
-- ===========================================================================

-- §22.4: the company switch, Off by default. Every company starts Off again here: the November
-- connections ended above, and §22.8 says no live company is switched On before the §22.9 checks
-- pass. The Owner switches it On again in Rule Settings, General, AI Assistant.
comment on column public.tenant_settings.is_ai_connector_on is
  'AI assistant access for the whole company (standard 6.1 §22.4). Off by default; Off ends every AI connection at once.';
update public.tenant_settings set is_ai_connector_on = false where is_ai_connector_on;

-- §22.5: per role. Yes for the Owner role (shown as Super Admin), No for every other role, new or copied.
alter table public.roles add column ai_assistant boolean not null default false;
comment on column public.roles.ai_assistant is
  'Users of this role may connect an AI assistant (standard 6.1 §22.5). No by default; Yes for the Owner role.';
update public.roles set ai_assistant = true where is_built_in and base_key = 'owner' and not ai_assistant;

create or replace function app.tg_roles_ai_default() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.ai_assistant := coalesce(new.is_built_in and new.base_key = 'owner', false);
  return new;
end;
$$;
create trigger roles_ai_default before insert on public.roles
  for each row execute function app.tg_roles_ai_default();

-- §22.6: the person's own switch, On by default.
alter table public.staff_profiles add column ai_access_on boolean not null default true;
comment on column public.staff_profiles.ai_access_on is
  'My AI access (standard 6.1 §22.6): Off disconnects every AI the person connected and refuses new ones.';

-- The switches change only through their own functions below (which check who may change them and
-- end connections), never by a direct table write, and never through an AI token.
create or replace function app.tg_ai_switch_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if (to_jsonb(new) -> tg_argv[0]) is distinct from (to_jsonb(old) -> tg_argv[0])
     and (app.is_untrusted() or app.session_is_ai_connector()) then
    raise exception 'Change AI assistant access on its own screen.' using errcode = '42501', hint = 'not_allowed';
  end if;
  return new;
end;
$$;
create trigger tenant_settings_ai_guard before update of is_ai_connector_on on public.tenant_settings
  for each row execute function app.tg_ai_switch_guard('is_ai_connector_on');
create trigger roles_ai_guard before update of ai_assistant on public.roles
  for each row execute function app.tg_ai_switch_guard('ai_assistant');
create trigger staff_profiles_ai_guard before update of ai_access_on on public.staff_profiles
  for each row execute function app.tg_ai_switch_guard('ai_access_on');

-- ===========================================================================
-- 2. Permission keys (§22.4: ai_assistant.view and ai_assistant.manage, Owner by default)
-- ===========================================================================

alter table public.permission_keys drop constraint permission_keys_module_check;
alter table public.permission_keys add constraint permission_keys_module_check check (module in (
  'platform', 'access', 'customers', 'jobs', 'field', 'money', 'loyalty', 'earnings', 'messaging',
  'leads', 'insights', 'ai_assistant'));

insert into public.permission_keys (key, module, sort_order) values
  ('ai_assistant.view', 'ai_assistant', 900),
  ('ai_assistant.manage', 'ai_assistant', 910)
on conflict (key) do nothing;

-- The November role permission is replaced by the role's own AI assistant setting (§22.5).
delete from public.role_permissions where permission_key = 'access.use_ai_connector';
delete from public.permission_keys where key = 'access.use_ai_connector';

-- ===========================================================================
-- 3. Connections
-- ===========================================================================

create table app_auth.ai_connections (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references public.tenants (id) on delete cascade,
  staff_id      uuid not null,
  user_id       uuid not null references auth.users (id) on delete cascade,
  -- The AI app, as registered with Supabase's OAuth server (auth.oauth_clients.id).
  client_id     uuid not null,
  -- Its registered name, as the app itself gave it: HomeDesk cannot verify it (§22.2).
  client_name   text not null check (char_length(client_name) between 1 and 80),
  connected_at  timestamptz not null default now(),
  last_used_at  timestamptz,
  ended_at      timestamptz,
  ended_reason  text check (ended_reason in ('own', 'own_all', 'own_switch', 'admin', 'admin_all', 'tenant_off',
                                             'role_off', 'user_off', 'signed_out_everywhere', 'two_factor_reset')),
  ended_by      uuid,
  check ((ended_at is null) = (ended_reason is null)),
  foreign key (tenant_id, staff_id) references public.staff_profiles (tenant_id, id) on delete cascade
);

create unique index ai_connections_live_uq on app_auth.ai_connections (user_id, client_id) where ended_at is null;
create index ai_connections_tenant_idx on app_auth.ai_connections (tenant_id, connected_at desc);
create index ai_connections_staff_idx on app_auth.ai_connections (tenant_id, staff_id);

comment on table app_auth.ai_connections is
  'Each AI app a person connected (standard 6.1 §22): live while ended_at is null. One person may connect several apps.';

-- Calls per minute, per person and per company (§22.3 rate limit).
create table app_auth.ai_rate (
  bucket        text not null check (char_length(bucket) <= 80),
  minute_start  timestamptz not null,
  hits          integer not null default 0 check (hits >= 0),
  primary key (bucket, minute_start)
);

alter table app_auth.ai_connections enable row level security;
alter table app_auth.ai_rate enable row level security;
revoke all on app_auth.ai_connections, app_auth.ai_rate from public, anon, authenticated, service_role;

-- "via AI assistant (<app name>)" on the activity log (§22.7).
alter table public.activity_log
  add column ai_app text check (char_length(ai_app) <= 80);
comment on column public.activity_log.ai_app is
  'The AI app''s registered name when the row was written through an AI connection (standard 6.1 §22.7). Set by the database.';

-- ===========================================================================
-- 4. Helpers
-- ===========================================================================

create or replace function app.ai_is_uuid(p text) returns boolean
language sql immutable
set search_path = ''
as $$ select coalesce(p ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$', false) $$;

-- The AI app of the current token, or null for every other sign-in.
create or replace function app.ai_client_id() returns uuid
language plpgsql stable
set search_path = ''
as $$
declare
  v text;
begin
  begin
    v := nullif((select auth.jwt()) ->> 'client_id', '');
  exception when others then
    return null;
  end;
  return case when app.ai_is_uuid(v) then v::uuid end;
end;
$$;

-- The registered name of an AI app, or null when Supabase no longer holds it.
create or replace function app.ai_client_name(p_client uuid) returns text
language plpgsql stable security definer
set search_path = ''
as $$
begin
  return (select coalesce(nullif(left(btrim(c.client_name), 80), ''), 'AI assistant')
          from auth.oauth_clients c where c.id = p_client and c.deleted_at is null limit 1);
end;
$$;

-- Why a person may not use an AI assistant now, or null when they may (§22.2 item 6).
create or replace function app.ai_refusal(p_user uuid) returns text
language plpgsql stable security definer
set search_path = ''
as $$
declare
  r record;
begin
  if p_user is null then
    return 'inactive';
  end if;
  if exists (select 1 from public.platform_admins pa where pa.user_id = p_user) then
    return 'product_staff';
  end if;
  select sp.status, sp.ai_access_on, ro.ai_assistant, ro.is_active as role_active, ts.is_ai_connector_on,
         sub.status as sub_status
  into r
  from public.staff_profiles sp
  join public.roles ro on ro.id = sp.role_id and ro.tenant_id = sp.tenant_id
  join public.tenant_settings ts on ts.tenant_id = sp.tenant_id
  left join public.tenant_subscriptions sub on sub.tenant_id = sp.tenant_id
  where sp.user_id = p_user
  order by (sp.status = 'active') desc
  limit 1;
  if not found or r.status <> 'active' or not (r.sub_status is null or r.sub_status in ('active', 'read_only')) then
    return 'inactive';
  end if;
  if not r.is_ai_connector_on then
    return 'tenant_off';
  end if;
  if not (r.ai_assistant and r.role_active) then
    return 'role_off';
  end if;
  if not r.ai_access_on then
    return 'user_off';
  end if;
  return null;
end;
$$;

-- The gate (§22.1): the person behind an AI token, only while every condition holds; else null.
create or replace function app.ai_token_user(p_client uuid) returns uuid
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_sid uuid;
begin
  if v_uid is null or p_client is null then
    return null;
  end if;
  begin
    v_sid := nullif((select auth.jwt()) ->> 'session_id', '')::uuid;
  exception when others then
    return null;
  end;
  -- Supabase still holds the session, and it was issued to this AI app.
  if v_sid is null or not exists (select 1 from auth.sessions a
                                  where a.id = v_sid and a.user_id = v_uid and a.oauth_client_id = p_client) then
    return null;
  end if;
  if not exists (select 1 from app_auth.ai_connections c
                 join public.staff_profiles sp on sp.tenant_id = c.tenant_id and sp.id = c.staff_id
                 where c.user_id = v_uid and c.client_id = p_client and c.ended_at is null
                   and sp.user_id = v_uid) then
    return null;
  end if;
  if app.ai_refusal(v_uid) is not null then
    return null;
  end if;
  return v_uid;
end;
$$;

-- A per-minute counter; false once the bucket is over its limit this minute.
create or replace function app.ai_rate_hit(p_bucket text, p_limit integer) returns boolean
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_minute timestamptz := date_trunc('minute', now());
  v_hits integer;
begin
  insert into app_auth.ai_rate (bucket, minute_start, hits) values (left(p_bucket, 80), v_minute, 1)
  on conflict (bucket, minute_start) do update set hits = app_auth.ai_rate.hits + 1
  returning hits into v_hits;
  -- Old minutes are not needed; a few at a time keeps the table small without a scheduled job.
  delete from app_auth.ai_rate where ctid in (
    select ctid from app_auth.ai_rate where minute_start < v_minute - interval '15 minutes' limit 50);
  return v_hits <= p_limit;
end;
$$;

-- One AI Activity row (§22.7) in the activity log, for the person the connection belongs to or the
-- person who acted. Written directly, so it works from the connect page, a trigger or a tool call.
create or replace function app.ai_log(
  p_tenant uuid, p_actor_staff uuid, p_action text, p_connection uuid, p_values jsonb
) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_user uuid;
begin
  if p_actor_staff is not null then
    select sp.user_id into v_user from public.staff_profiles sp where sp.tenant_id = p_tenant and sp.id = p_actor_staff;
  end if;
  insert into public.activity_log
    (tenant_id, created_by, actor_user_id, actor_kind, action, record_type, record_id, new_values, ip_address)
  values
    (p_tenant, case when v_user is not null then p_actor_staff end, v_user,
     case when v_user is not null then 'staff' else 'system' end,
     p_action, 'ai_connections', p_connection, coalesce(p_values, '{}'::jsonb), app.request_ip());
end;
$$;

-- ===========================================================================
-- 5. The gate on every statement
-- ===========================================================================

-- The live-session check (std61 sessions, 20261212101000), in plpgsql so its plan is kept
-- (DL-2835). A token issued to an AI app has no HomeDesk device session: it is judged by the AI
-- gate alone. Every other sign-in is checked exactly as before.
create or replace function app.session_user_id() returns uuid
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_client uuid := app.ai_client_id();
begin
  if v_client is not null then
    return app.ai_token_user(v_client);
  end if;
  return (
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
    and (s.ends_at is null or s.ends_at > now())
    and (sub.status is null or sub.status in ('active', 'read_only')
         or (sub.status = 'scheduled_for_removal' and not coalesce(s.is_ai_connector, false)
             and app.p4_is_company_owner(s.user_id, s.tenant_id)))
  limit 1);
end;
$$;

comment on function app.session_user_id() is
  'The signed-in user''s id while their HomeDesk session is live, or while their AI connection passes the AI gate (standard 6.1 §22).';

-- True while the request runs through an AI app: a Supabase OAuth token (client_id), or a session
-- from the November design (none is live after this migration).
create or replace function app.session_is_ai_connector() returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
begin
  if app.ai_client_id() is not null then
    return true;
  end if;
  return coalesce((
    select s.is_ai_connector
    from app_auth.sessions s
    where s.session_id = (select nullif(auth.jwt() ->> 'session_id', '')::uuid)
    limit 1), false);
end;
$$;

-- §22.3 and §22.5: the AI gets exactly the role's normal permissions. The fixed November
-- allow-list (DL-1005) is gone; the hard locks stay (an AI never changes roles, permissions, staff
-- accounts or AI switches, never completes or cancels an order, and is never "the Owner" for the
-- Owner-only company rules: app.is_owner stays false for it).
create or replace function app.permission_scope(p_key text) returns text
language plpgsql stable security definer
set search_path = ''
as $$
begin
  return (
  select case
    when (select app.is_owner_person()) then 'full'
    else (
      select case
               when bool_or(rp.scope = 'full') then 'full'
               when bool_or(rp.scope = 'own') then 'own'
               else min(rp.scope)
             end
      from public.staff_profiles sp
      join public.roles r on r.id = sp.role_id and r.tenant_id = sp.tenant_id and r.is_active
      join public.role_permissions rp on rp.role_id = r.id and rp.tenant_id = sp.tenant_id
      where sp.user_id = (select app.session_user_id()) and sp.status = 'active'
        and rp.permission_key = p_key and rp.is_granted
    )
  end
  limit 1);
end;
$$;

comment on function app.permission_scope(text) is
  'full / own / verification_only for the signed-in user, or null when the permission is not granted. An AI assistant gets the role''s own permissions (standard 6.1 §22.5).';

-- my_access (20261211410000) without the allow-list clause, plus ai_menu (whether the user menu
-- shows AI Assistant, the same answer as my_ai_menu) so the staff frame needs no extra trip.
create or replace function public.my_access() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_staff_id uuid := app.current_staff_id();
  v_sp    public.staff_profiles%rowtype;
  v_role  public.roles%rowtype;
  v_ts    public.tenant_settings%rowtype;
  v_owner boolean;
  v_user  uuid;
  v_perms jsonb;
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

  v_owner := app.is_owner_person();
  v_user  := app.session_user_id();

  select coalesce(jsonb_object_agg(k.key, k.scope), '{}'::jsonb) into v_perms
  from (
    select pk.key,
           case when v_owner then 'full' else g.scope end as scope
    from public.permission_keys pk
    left join (
      select rp.permission_key,
             case
               when bool_or(rp.scope = 'full') then 'full'
               when bool_or(rp.scope = 'own') then 'own'
               else min(rp.scope)
             end as scope
      from public.staff_profiles sp
      join public.roles r on r.id = sp.role_id and r.tenant_id = sp.tenant_id and r.is_active
      join public.role_permissions rp on rp.role_id = r.id and rp.tenant_id = sp.tenant_id
      where sp.user_id = v_user and sp.status = 'active' and rp.is_granted
      group by rp.permission_key
    ) g on g.permission_key = pk.key
  ) k
  where k.scope is not null;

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
    'words', jsonb_build_object('branch', v_ts.branch_label_singular, 'branches', v_ts.branch_label_plural,
                                'head', v_ts.branch_head_label),
    'ai_menu', coalesce(v_ts.is_ai_connector_on and v_role.ai_assistant and v_role.is_active, false),
    'permissions', v_perms);
end;
$$;

drop function if exists app.ai_connector_allows(text);

-- §22.7: every activity log row written through an AI app says so, with the app's name. Never
-- what the caller sent: only the database's own reading of the token.
create or replace function app.tg_activity_log_via() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_client uuid := app.ai_client_id();
begin
  new.via := case when v_client is not null or app.session_is_ai_connector() then 'ai_connector' end;
  new.ai_app := case when v_client is not null then left(coalesce(app.ai_client_name(v_client), 'AI assistant'), 80) end;
  return new;
end;
$$;

-- ===========================================================================
-- 6. Ending connections (immediately: the gate refuses the token on its next statement)
-- ===========================================================================

-- Marks connections ended, withdraws the app's consent at Supabase, deletes its Supabase sessions
-- (no more refresh) and writes one AI Activity row each.
create or replace function app.ai_end(p_ids uuid[], p_reason text, p_actor_staff uuid) returns integer
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  r record;
  n integer := 0;
begin
  for r in
    update app_auth.ai_connections c
    set ended_at = now(), ended_reason = p_reason, ended_by = p_actor_staff
    where c.id = any (p_ids) and c.ended_at is null
    returning c.id, c.tenant_id, c.staff_id, c.user_id, c.client_id, c.client_name
  loop
    update auth.oauth_consents set revoked_at = now()
    where user_id = r.user_id and client_id = r.client_id and revoked_at is null;
    delete from auth.sessions where user_id = r.user_id and oauth_client_id = r.client_id;
    perform app.ai_log(r.tenant_id, p_actor_staff, 'ai_assistant.connection.disconnected', r.id,
      jsonb_build_object('ai_app', r.client_name, 'staff', r.staff_id, 'reason', p_reason));
    n := n + 1;
  end loop;
  return n;
end;
$$;

-- Every live connection of a company, optionally only one person's or one role's.
create or replace function app.ai_end_where(p_tenant uuid, p_staff uuid, p_role uuid, p_reason text, p_actor_staff uuid)
returns integer
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  return app.ai_end(coalesce((
    select array_agg(c.id)
    from app_auth.ai_connections c
    join public.staff_profiles sp on sp.tenant_id = c.tenant_id and sp.id = c.staff_id
    where c.ended_at is null and c.tenant_id = p_tenant
      and (p_staff is null or c.staff_id = p_staff)
      and (p_role is null or sp.role_id = p_role)), '{}'::uuid[]), p_reason, p_actor_staff);
end;
$$;

comment on function app.ai_end_where(uuid, uuid, uuid, text, uuid) is
  'Ends AI connections at once (standard 6.1 §22). A two-factor reset (PR 185) calls it with reason two_factor_reset.';

-- Deactivated or locked, moved to a role without AI access, or own switch Off.
create or replace function app.tg_staff_profiles_ai() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if new.status <> 'active' and old.status = 'active' then
    perform app.ai_end_where(new.tenant_id, new.id, null, 'user_off', app.current_staff_id());
  elsif new.role_id is distinct from old.role_id
        and not coalesce((select r.ai_assistant and r.is_active from public.roles r where r.id = new.role_id), false) then
    perform app.ai_end_where(new.tenant_id, new.id, null, 'role_off', app.current_staff_id());
  elsif old.ai_access_on and not new.ai_access_on then
    perform app.ai_end_where(new.tenant_id, new.id, null, 'own_switch', app.current_staff_id());
  end if;
  return new;
end;
$$;
create trigger staff_profiles_ai after update of status, role_id, ai_access_on on public.staff_profiles
  for each row execute function app.tg_staff_profiles_ai();

-- A role set to No, or switched off.
create or replace function app.tg_roles_ai() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if (old.ai_assistant and not new.ai_assistant) or (old.is_active and not new.is_active) then
    perform app.ai_end_where(new.tenant_id, null, new.id, 'role_off', app.current_staff_id());
  end if;
  return new;
end;
$$;
create trigger roles_ai after update of ai_assistant, is_active on public.roles
  for each row execute function app.tg_roles_ai();

-- The company switch Off. Turning it back On restores nothing: people connect again.
create or replace function app.tg_tenant_settings_ai() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if old.is_ai_connector_on and not new.is_ai_connector_on then
    perform app.ai_end_where(new.tenant_id, null, null, 'tenant_off', app.current_staff_id());
  end if;
  return new;
end;
$$;
create trigger tenant_settings_ai after update of is_ai_connector_on on public.tenant_settings
  for each row execute function app.tg_tenant_settings_ai();

-- "Sign out everywhere", a password change or an email change ends the person's AI connections too.
create or replace function app.tg_sessions_ai() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if old.revoked_at is null and new.revoked_at is not null and new.kind = 'staff'
     and new.revoked_reason in ('signed_out_everywhere', 'password_changed', 'email_changed') then
    perform app.ai_end_where(new.tenant_id, new.staff_id, null, 'signed_out_everywhere', null);
  end if;
  return new;
end;
$$;
create trigger sessions_ai after update of revoked_at on app_auth.sessions
  for each row execute function app.tg_sessions_ai();

-- ===========================================================================
-- 7. The connect page (as the person, through their own browser sign-in)
-- ===========================================================================

-- True when the person's browser session needs an email code and it was not entered in the last
-- 10 minutes: the connect page then asks them to confirm it is them again (§22.2 item 2).
create or replace function app.ai_needs_fresh_code() returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
begin
  return coalesce((
    select s.needs_code and (s.code_verified_at is null or s.code_verified_at < now() - interval '10 minutes')
    from app_auth.sessions s
    where s.session_id = (select nullif(auth.jwt() ->> 'session_id', '')::uuid)
      and s.user_id = (select auth.uid())
    limit 1), false);
end;
$$;

-- Checks (p_commit false) or records (p_commit true) a connection for the signed-in person and the
-- AI app Supabase's OAuth server named. Refusals are written to AI Activity too (§22.7). The page
-- approves the request at Supabase only after this answered ok.
create or replace function public.ai_connection_open(p_client uuid, p_commit boolean default true) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_uid    uuid := app.session_user_id();
  v_staff  uuid := app.current_staff_id();
  v_tenant uuid := app.current_tenant_id();
  v_name   text;
  v_reason text;
  v_id     uuid;
begin
  if app.session_is_ai_connector() then
    raise exception 'An AI assistant cannot connect another one.' using errcode = '42501', hint = 'not_through_ai';
  end if;
  if v_uid is null then
    return jsonb_build_object('ok', false, 'reason', case when app.is_platform_user() then 'product_staff' else 'inactive' end);
  end if;
  v_name := app.ai_client_name(p_client);
  v_reason := app.ai_refusal(v_uid);
  if v_reason is null and v_name is null then
    v_reason := 'unknown_app';
  end if;
  if v_reason is null and app.ai_needs_fresh_code() then
    return jsonb_build_object('ok', false, 'reason', 'confirm_again', 'ai_app', v_name);
  end if;
  if v_reason is null and p_commit and not app.ai_rate_hit('ai_connect:' || v_uid, 20) then
    v_reason := 'rate_limited';
  end if;
  if v_reason is not null then
    if v_tenant is not null and v_staff is not null then
      perform app.ai_log(v_tenant, v_staff, 'ai_assistant.connection.refused', null,
        jsonb_build_object('ai_app', coalesce(v_name, 'AI assistant'), 'staff', v_staff, 'reason', v_reason,
                           'step', 'connect', 'result', 'refused'));
    end if;
    return jsonb_build_object('ok', false, 'reason', v_reason);
  end if;
  if not p_commit then
    return jsonb_build_object('ok', true, 'ai_app', v_name);
  end if;
  select c.id into v_id from app_auth.ai_connections c
  where c.user_id = v_uid and c.client_id = p_client and c.ended_at is null;
  if v_id is null then
    insert into app_auth.ai_connections (tenant_id, staff_id, user_id, client_id, client_name)
    values (v_tenant, v_staff, v_uid, p_client, v_name) returning id into v_id;
  else
    update app_auth.ai_connections set connected_at = now(), client_name = v_name where id = v_id;
  end if;
  perform app.ai_log(v_tenant, v_staff, 'ai_assistant.connection.connected', v_id,
    jsonb_build_object('ai_app', v_name, 'staff', v_staff));
  return jsonb_build_object('ok', true, 'ai_app', v_name, 'id', v_id);
end;
$$;

-- The AI Assistant page and the connect page: the signed-in person's own state.
create or replace function public.my_ai_state() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_staff uuid := app.current_staff_id();
  r record;
begin
  if v_staff is null then
    raise exception 'Not signed in.' using errcode = '42501', hint = 'not_allowed';
  end if;
  select sp.full_name, sp.username, sp.ai_access_on, ro.name as role_name, ro.ai_assistant and ro.is_active as role_ok,
         t.display_name as company, ts.is_ai_connector_on as tenant_on, sp.tenant_id
  into r
  from public.staff_profiles sp
  join public.roles ro on ro.id = sp.role_id
  join public.tenants t on t.id = sp.tenant_id
  join public.tenant_settings ts on ts.tenant_id = sp.tenant_id
  where sp.id = v_staff;
  return jsonb_build_object(
    'user_name', r.full_name, 'username', r.username, 'role_name', r.role_name, 'company', r.company,
    'tenant_on', r.tenant_on, 'role_ok', r.role_ok, 'user_on', r.ai_access_on,
    'refusal', app.ai_refusal((select auth.uid())),
    'connections', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', c.id, 'ai_app', c.client_name, 'connected_at', c.connected_at, 'last_used_at', c.last_used_at,
               'actions_7d', (select count(*) from public.activity_log a
                              where a.tenant_id = c.tenant_id and a.action = 'ai_assistant.tool.called'
                                and a.record_id = c.id and a.created_at > now() - interval '7 days'))
             order by c.connected_at)
      from app_auth.ai_connections c
      where c.tenant_id = r.tenant_id and c.staff_id = v_staff and c.ended_at is null), '[]'::jsonb));
end;
$$;

-- The user menu shows "AI Assistant" only when the company switch is On and the person's role
-- allows it (§22.6, §9: show only what the person can open). The person's own switch does not hide
-- it: the page is where they switch it back On.
create or replace function public.my_ai_menu() returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
begin
  return coalesce((
    select ts.is_ai_connector_on and ro.ai_assistant and ro.is_active
    from public.staff_profiles sp
    join public.roles ro on ro.id = sp.role_id
    join public.tenant_settings ts on ts.tenant_id = sp.tenant_id
    where sp.id = app.current_staff_id()
    limit 1), false);
end;
$$;

-- ===========================================================================
-- 8. The switches and disconnects (screens; never through an AI token)
-- ===========================================================================

create or replace function app.ai_refuse_through_ai() returns void
language plpgsql stable
set search_path = ''
as $$
begin
  if app.session_is_ai_connector() then
    raise exception 'An AI assistant cannot change AI assistant access.' using errcode = '42501', hint = 'not_through_ai';
  end if;
end;
$$;

create or replace function app.ai_may(p_key text) returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
begin
  return app.is_owner() or app.has_permission(p_key);
end;
$$;

-- §22.4: AI assistant access On or Off for the whole company. Off ends every connection (trigger).
create or replace function public.set_ai_assistant_access(p_on boolean) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  perform app.ai_refuse_through_ai();
  if v_tenant is null or not app.ai_may('ai_assistant.manage') then
    raise exception 'Only someone allowed to manage AI Assistant can change this.' using errcode = '42501', hint = 'not_allowed';
  end if;
  update public.tenant_settings set is_ai_connector_on = coalesce(p_on, false)
  where tenant_id = v_tenant and is_ai_connector_on is distinct from coalesce(p_on, false);
  return jsonb_build_object('ok', true);
end;
$$;

-- §22.5: may users of this role connect an AI assistant. The Owner sets it on any role, the Owner
-- role and built-in roles included (like two-factor, it is not a permission). No ends that role's
-- connections (trigger).
create or replace function public.set_role_ai_assistant(p_role_id uuid, p_on boolean) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  perform app.ai_refuse_through_ai();
  if v_tenant is null or not app.is_owner() then
    raise exception 'Only the Super Admin can change roles.' using errcode = '42501', hint = 'not_allowed';
  end if;
  if not exists (select 1 from public.roles r where r.id = p_role_id and r.tenant_id = v_tenant) then
    raise exception 'Role not found.' using errcode = 'P0002', hint = 'not_found';
  end if;
  if coalesce(p_on, false)
     and not (select ts.is_ai_connector_on from public.tenant_settings ts where ts.tenant_id = v_tenant) then
    raise exception 'Switch on AI assistant access for the company first.' using errcode = '42501', hint = 'tenant_off';
  end if;
  update public.roles set ai_assistant = coalesce(p_on, false)
  where id = p_role_id and tenant_id = v_tenant and ai_assistant is distinct from coalesce(p_on, false);
  return jsonb_build_object('ok', true);
end;
$$;

-- §22.6: My AI access. Off disconnects every AI the person connected (trigger).
create or replace function public.set_my_ai_access(p_on boolean) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_staff uuid := app.current_staff_id();
begin
  perform app.ai_refuse_through_ai();
  if v_staff is null then
    raise exception 'Not signed in.' using errcode = '42501', hint = 'not_allowed';
  end if;
  update public.staff_profiles set ai_access_on = coalesce(p_on, false)
  where id = v_staff and ai_access_on is distinct from coalesce(p_on, false);
  return jsonb_build_object('ok', true);
end;
$$;

-- Disconnect one connection (one's own, or anyone's with ai_assistant.manage), all of one's own
-- (p_scope 'mine'), or every one in the company (p_scope 'all', ai_assistant.manage).
create or replace function public.ai_disconnect(p_id uuid default null, p_scope text default null) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_staff  uuid := app.current_staff_id();
  v_owner  uuid;
  n integer := 0;
begin
  perform app.ai_refuse_through_ai();
  if v_tenant is null or v_staff is null then
    raise exception 'Not signed in.' using errcode = '42501', hint = 'not_allowed';
  end if;
  if p_id is not null then
    select c.staff_id into v_owner from app_auth.ai_connections c
    where c.id = p_id and c.tenant_id = v_tenant and c.ended_at is null;
    if v_owner is null then
      raise exception 'Connection not found.' using errcode = 'P0002', hint = 'not_found';
    end if;
    if v_owner <> v_staff and not app.ai_may('ai_assistant.manage') then
      raise exception 'Only someone allowed to manage AI Assistant can disconnect others.' using errcode = '42501', hint = 'not_allowed';
    end if;
    n := app.ai_end(array[p_id], case when v_owner = v_staff then 'own' else 'admin' end, v_staff);
  elsif p_scope = 'mine' then
    n := app.ai_end_where(v_tenant, v_staff, null, 'own_all', v_staff);
  elsif p_scope = 'all' then
    if not app.ai_may('ai_assistant.manage') then
      raise exception 'Only someone allowed to manage AI Assistant can disconnect everyone.' using errcode = '42501', hint = 'not_allowed';
    end if;
    n := app.ai_end_where(v_tenant, null, null, 'admin_all', v_staff);
  else
    raise exception 'Nothing to disconnect.' using errcode = '22023', hint = 'value_invalid';
  end if;
  return jsonb_build_object('ok', true, 'ended', n);
end;
$$;

-- Rule Settings, AI Assistant: the company switch and every live connection (ai_assistant.view).
create or replace function public.ai_assistant_settings() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if v_tenant is null or not (app.ai_may('ai_assistant.view') or app.ai_may('ai_assistant.manage')) then
    raise exception 'Not allowed.' using errcode = '42501', hint = 'not_allowed';
  end if;
  return jsonb_build_object(
    'on', (select ts.is_ai_connector_on from public.tenant_settings ts where ts.tenant_id = v_tenant),
    'connections', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', c.id, 'staff_id', c.staff_id, 'user_name', sp.full_name, 'role_name', ro.name,
               'ai_app', c.client_name, 'connected_at', c.connected_at, 'last_used_at', c.last_used_at)
             order by sp.full_name, c.connected_at)
      from app_auth.ai_connections c
      join public.staff_profiles sp on sp.tenant_id = c.tenant_id and sp.id = c.staff_id
      join public.roles ro on ro.id = sp.role_id
      where c.tenant_id = v_tenant and c.ended_at is null), '[]'::jsonb));
end;
$$;

-- ===========================================================================
-- 9. Tool calls (the /connect-ai endpoint, as the AI token)
-- ===========================================================================

-- Before each tool call: the gate, then 60 calls a minute per person and 300 per company, so an
-- assistant stuck in a loop cannot slow HomeDesk for others (§22.3).
create or replace function public.ai_tool_begin() returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_client uuid := app.ai_client_id();
  v_staff  uuid := app.current_staff_id();
  v_tenant uuid := app.current_tenant_id();
  v_id     uuid;
begin
  if v_client is null or v_staff is null then
    raise exception 'AI access has ended.' using errcode = '42501', hint = 'ai_access_ended';
  end if;
  if not app.ai_rate_hit('ai_user:' || v_staff, 60) or not app.ai_rate_hit('ai_org:' || v_tenant, 300) then
    raise exception 'Too many requests. Wait a minute.' using errcode = '54000', hint = 'ai_rate_limited';
  end if;
  update app_auth.ai_connections set last_used_at = now()
  where tenant_id = v_tenant and staff_id = v_staff and client_id = v_client and ended_at is null
  returning id into v_id;
  return jsonb_build_object('connection', v_id);
end;
$$;

-- After each tool call: one AI Activity row (§22.7). p_action is plain words HomeDesk built from
-- fixed templates. Refused calls are logged too.
create or replace function public.ai_tool_log(
  p_tool text, p_action text, p_changed boolean, p_result text,
  p_record_type text default null, p_record_id text default null, p_link text default null
) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_client uuid := app.ai_client_id();
  v_staff  uuid := app.current_staff_id();
  v_tenant uuid := app.current_tenant_id();
  c app_auth.ai_connections%rowtype;
begin
  if v_client is null or v_staff is null then
    raise exception 'AI access has ended.' using errcode = '42501', hint = 'ai_access_ended';
  end if;
  if p_tool is null or p_tool !~ '^[a-z_]{2,40}$' or p_result not in ('done', 'refused')
     or char_length(coalesce(p_action, '')) not between 1 and 200 then
    raise exception 'Invalid AI Activity row.' using errcode = '22023', hint = 'value_invalid';
  end if;
  select * into c from app_auth.ai_connections
  where tenant_id = v_tenant and staff_id = v_staff and client_id = v_client and ended_at is null limit 1;
  perform app.ai_log(v_tenant, v_staff, 'ai_assistant.tool.called', c.id,
    jsonb_build_object('ai_app', c.client_name, 'staff', v_staff, 'tool', p_tool, 'action', left(p_action, 200),
      'changed', coalesce(p_changed, false), 'result', p_result,
      'record_type', left(p_record_type, 40), 'record_id', left(p_record_id, 80),
      'link', case when p_link ~ '^/[A-Za-z0-9/_?=&.-]{0,200}$' then p_link end));
end;
$$;

-- ===========================================================================
-- 10. AI Activity: one's own, or everyone's with ai_assistant.view (§22.6 item 5, §22.7)
-- ===========================================================================

create or replace function public.ai_activity(
  p_all boolean default false, p_staff uuid default null, p_role uuid default null, p_ai_app text default null,
  p_from timestamptz default null, p_to timestamptz default null, p_kind text default null,
  p_limit integer default 100, p_offset integer default 0
) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_staff  uuid := app.current_staff_id();
begin
  if app.session_is_ai_connector() then
    raise exception 'AI Activity is not shared with an AI assistant.' using errcode = '42501', hint = 'not_through_ai';
  end if;
  if v_tenant is null or v_staff is null then
    raise exception 'Not signed in.' using errcode = '42501', hint = 'not_allowed';
  end if;
  if p_all and not (app.ai_may('ai_assistant.view') or app.ai_may('ai_assistant.manage')) then
    raise exception 'Not allowed.' using errcode = '42501', hint = 'not_allowed';
  end if;
  return coalesce((select jsonb_agg(x order by x ->> 'at' desc, x ->> 'id') from (
    select jsonb_build_object(
      'id', a.id, 'at', a.created_at,
      'staff_id', coalesce(nullif(a.new_values ->> 'staff', '')::uuid, a.created_by),
      'user_name', coalesce(sp.full_name, a.actor_display_name),
      'role_name', ro.name, 'ai_app', a.new_values ->> 'ai_app', 'kind', a.action,
      'tool', a.new_values ->> 'tool', 'action', a.new_values ->> 'action',
      'changed', coalesce((a.new_values ->> 'changed')::boolean, false),
      'result', coalesce(a.new_values ->> 'result',
                         case a.action when 'ai_assistant.connection.refused' then 'refused' else 'done' end),
      'reason', a.new_values ->> 'reason', 'record_type', a.new_values ->> 'record_type',
      'record_id', a.new_values ->> 'record_id', 'link', a.new_values ->> 'link') as x
    from public.activity_log a
    left join public.staff_profiles sp
      on sp.tenant_id = a.tenant_id and sp.id = coalesce(nullif(a.new_values ->> 'staff', '')::uuid, a.created_by)
    left join public.roles ro on ro.id = sp.role_id
    where a.tenant_id = v_tenant and a.record_type = 'ai_connections'
      and a.action in ('ai_assistant.tool.called', 'ai_assistant.connection.connected',
                       'ai_assistant.connection.disconnected', 'ai_assistant.connection.refused')
      and (case when p_all then p_staff is null or sp.id = p_staff else sp.id = v_staff end)
      and (p_role is null or sp.role_id = p_role)
      and (p_ai_app is null or a.new_values ->> 'ai_app' = p_ai_app)
      and (p_from is null or a.created_at >= p_from) and (p_to is null or a.created_at <= p_to)
      and (p_kind is null or (p_kind = 'changed') = coalesce((a.new_values ->> 'changed')::boolean, false))
    order by a.created_at desc, a.id
    limit least(greatest(coalesce(p_limit, 100), 1), 1000) offset greatest(coalesce(p_offset, 0), 0)) t), '[]'::jsonb);
end;
$$;

-- The export of everyone's AI Activity, under the normal activity log download permission; the
-- download itself is logged.
create or replace function public.ai_activity_exported(p_rows integer) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  perform app.ai_refuse_through_ai();
  if v_tenant is null or not (app.ai_may('ai_assistant.view') or app.ai_may('ai_assistant.manage'))
     or not app.ai_may('access.export_activity_log') then
    raise exception 'Not allowed.' using errcode = '42501', hint = 'not_allowed';
  end if;
  perform app.log_activity(v_tenant, 'ai_assistant.activity.exported', 'activity_log', null, null, null,
                           jsonb_build_object('rows', greatest(coalesce(p_rows, 0), 0)));
  return jsonb_build_object('ok', true);
end;
$$;

-- ===========================================================================
-- 11. One-time keys (standard 1.3): the screens' saves go through keyed_rpc
-- ===========================================================================

create or replace function app.request_key_rpc_functions() returns text[]
language sql immutable
set search_path = ''
as $$
  select array[
    -- Customers
    'anonymise_customer', 'change_customer_mobile', 'import_customers',
    'merge_customers', 'create_customer',
    -- Payment modes (settings): removing one with a reason
    'delete_payment_mode',
    -- Settings and personal choices
    'reorder_workspace_stages', 'set_workspace_delivered_column', 'set_my_landing_page',
    'set_my_rail_tone',
    -- AI assistant (standard 6.1 §22)
    'set_ai_assistant_access', 'set_role_ai_assistant', 'set_my_ai_access', 'ai_disconnect',
    'ai_activity_exported'
  ]
$$;

-- ===========================================================================
-- 12. Rights
-- ===========================================================================

revoke execute on function
  app.ai_is_uuid(text), app.ai_client_id(), app.ai_client_name(uuid), app.ai_refusal(uuid),
  app.ai_token_user(uuid), app.ai_rate_hit(text, integer), app.ai_log(uuid, uuid, text, uuid, jsonb),
  app.ai_end(uuid[], text, uuid), app.ai_end_where(uuid, uuid, uuid, text, uuid), app.ai_needs_fresh_code(),
  app.ai_refuse_through_ai(), app.ai_may(text), app.tg_roles_ai_default(), app.tg_ai_switch_guard(),
  app.tg_staff_profiles_ai(), app.tg_roles_ai(), app.tg_tenant_settings_ai(), app.tg_sessions_ai()
from public, anon, authenticated;
-- The gate runs inside every row rule a signed-in person (or AI token) triggers.
grant execute on function app.ai_client_id(), app.ai_token_user(uuid), app.ai_is_uuid(text) to authenticated;

revoke execute on function
  public.ai_connection_open(uuid, boolean), public.my_ai_state(), public.my_ai_menu(),
  public.set_ai_assistant_access(boolean), public.set_role_ai_assistant(uuid, boolean),
  public.set_my_ai_access(boolean), public.ai_disconnect(uuid, text), public.ai_assistant_settings(),
  public.ai_tool_begin(), public.ai_tool_log(text, text, boolean, text, text, text, text),
  public.ai_activity(boolean, uuid, uuid, text, timestamptz, timestamptz, text, integer, integer),
  public.ai_activity_exported(integer)
from public, anon;
grant execute on function
  public.ai_connection_open(uuid, boolean), public.my_ai_state(), public.my_ai_menu(),
  public.set_ai_assistant_access(boolean), public.set_role_ai_assistant(uuid, boolean),
  public.set_my_ai_access(boolean), public.ai_disconnect(uuid, text), public.ai_assistant_settings(),
  public.ai_tool_begin(), public.ai_tool_log(text, text, boolean, text, text, text, text),
  public.ai_activity(boolean, uuid, uuid, text, timestamptz, timestamptz, text, integer, integer),
  public.ai_activity_exported(integer)
to authenticated;
