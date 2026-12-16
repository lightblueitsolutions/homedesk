-- LBIT standard 6.1 §22, AI assistant (MCP): switched on per role only (Ibrahim, 13 Dec 2026).
-- Tier C: the AI gate and its defaults (card TC-P11M28-01) and permissions (card TC-P11M28-02).
-- Decisions DL-3920 to DL-3925.
--
-- Ibrahim found three AI controls too many: a company-wide switch in Settings, an "AI assistant"
-- card on each role, and two AI permission rows in the role's permission list. Now there is one:
--   * Role Master: one "AI assistant (MCP)" setting per role. No for every role (new and copied
--     included), always Yes for the Owner role (shown as Super Admin). To stop AI for the company,
--     the Super Admin sets the roles to No.
--   * The company-wide switch (tenant_settings.is_ai_connector_on), its function and its triggers
--     are removed, and so are the permission keys ai_assistant.view and ai_assistant.manage: Rule
--     Settings, AI Assistant (every connection, Disconnect all, everyone's AI Activity) is for the
--     Super Admin.
--   * A person whose role has it sees AI Assistant in their own menu, with their own switch, now
--     Off by default. The link to paste into an AI app shows only once they switch it On.
--   * The plan lock (§22.4) moves from the company switch to the role setting: "ai_assistant" is a
--     plan module, on in every plan today. When HomeDesk switches it off for a company's plan (or
--     for the company), roles cannot be set to Yes and the gate refuses every AI token ('plan').
-- What ends connections at once is unchanged (§22): a role set to No, a person's own switch Off,
-- a role change, an inactive account, Disconnect, Sign out everywhere.
--
-- Existing data: nobody gains AI access through this change.
--   * A company whose switch was Off: its roles other than the Owner role go back to No.
--   * Every person's own switch goes Off, except a person with an AI app connected right now (they
--     switched it on and use it): theirs stays On and their connection keeps working.

-- ===========================================================================
-- 1. The plan lock: "ai_assistant" becomes a plan module (§22.4)
-- ===========================================================================

create or replace function app.p4_module_keys() returns text[]
language sql immutable
set search_path = ''
as $$
  select array['tenants', 'access', 'customers', 'jobs', 'recurring_orders', 'field', 'money', 'loyalty',
               'earnings', 'messaging', 'leads', 'insights', 'ai_assistant']
$$;

-- On in every plan for now; HomeDesk's console switches it per plan or per company.
insert into public.plan_modules (plan_id, module_key, is_on)
select p.id, 'ai_assistant', true from public.plans p
on conflict (plan_id, module_key) do nothing;

-- ===========================================================================
-- 2. Existing data, before the company switch goes (nobody gains access)
-- ===========================================================================

update public.roles r set ai_assistant = false
from public.tenant_settings ts
where ts.tenant_id = r.tenant_id and not ts.is_ai_connector_on
  and r.ai_assistant and not (r.is_built_in and r.base_key = 'owner');

update public.staff_profiles sp set ai_access_on = false
where sp.ai_access_on
  and not exists (select 1 from app_auth.ai_connections c
                  where c.tenant_id = sp.tenant_id and c.staff_id = sp.id and c.ended_at is null);

-- §22.6: a person's own switch is Off until they switch it On.
alter table public.staff_profiles alter column ai_access_on set default false;
comment on column public.staff_profiles.ai_access_on is
  'My AI access (standard 6.1 §22.6): Off by default. On shows the link to connect an AI app; Off disconnects every AI the person connected and refuses new ones.';

-- The Owner role always has it (§22.5).
update public.roles set ai_assistant = true where is_built_in and base_key = 'owner' and not ai_assistant;
comment on column public.roles.ai_assistant is
  'AI assistant (MCP): users of this role may connect an AI app (standard 6.1 §22.5). No by default; always Yes for the Owner role. The only AI switch.';

-- ===========================================================================
-- 3. The company switch goes
-- ===========================================================================

drop trigger if exists tenant_settings_ai on public.tenant_settings;
drop trigger if exists tenant_settings_ai_guard on public.tenant_settings;
drop function if exists app.tg_tenant_settings_ai();
drop function if exists public.set_ai_assistant_access(boolean);
alter table public.tenant_settings drop column if exists is_ai_connector_on;

-- ===========================================================================
-- 4. The AI permission keys go: one AI setting per role (§22.5)
-- ===========================================================================

delete from public.role_permissions where permission_key in ('ai_assistant.view', 'ai_assistant.manage');
delete from public.permission_keys where key in ('ai_assistant.view', 'ai_assistant.manage');

-- ===========================================================================
-- 5. The gate: plan, role, own switch
-- ===========================================================================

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
  select sp.status, sp.tenant_id, sp.ai_access_on, ro.ai_assistant, ro.is_active as role_active,
         sub.status as sub_status
  into r
  from public.staff_profiles sp
  join public.roles ro on ro.id = sp.role_id and ro.tenant_id = sp.tenant_id
  left join public.tenant_subscriptions sub on sub.tenant_id = sp.tenant_id
  where sp.user_id = p_user
  order by (sp.status = 'active') desc
  limit 1;
  if not found or r.status <> 'active' or not (r.sub_status is null or r.sub_status in ('active', 'read_only')) then
    return 'inactive';
  end if;
  if not app.module_on(r.tenant_id, 'ai_assistant') then
    return 'plan';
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

comment on function app.ai_refusal(uuid) is
  'Why a person may not use an AI assistant now (inactive, product_staff, plan, role_off, user_off), or null (standard 6.1 §22).';

-- my_access (20261213100000) with ai_menu from the role and the plan only.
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
    'ai_menu', coalesce(v_role.ai_assistant and v_role.is_active and app.module_on(v_sp.tenant_id, 'ai_assistant'), false),
    'permissions', v_perms);
end;
$$;

-- The user menu shows "AI Assistant" when the person's role has it and the plan includes it. The
-- person's own switch does not hide it: the page is where they switch it On.
create or replace function public.my_ai_menu() returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
begin
  return coalesce((
    select ro.ai_assistant and ro.is_active and app.module_on(sp.tenant_id, 'ai_assistant')
    from public.staff_profiles sp
    join public.roles ro on ro.id = sp.role_id
    where sp.id = app.current_staff_id()
    limit 1), false);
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
         t.display_name as company, sp.tenant_id
  into r
  from public.staff_profiles sp
  join public.roles ro on ro.id = sp.role_id
  join public.tenants t on t.id = sp.tenant_id
  where sp.id = v_staff;
  return jsonb_build_object(
    'user_name', r.full_name, 'username', r.username, 'role_name', r.role_name, 'company', r.company,
    'plan_ok', app.module_on(r.tenant_id, 'ai_assistant'), 'role_ok', r.role_ok, 'user_on', r.ai_access_on,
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

-- ===========================================================================
-- 6. Role Master: the one AI setting (§22.5)
-- ===========================================================================

-- Set by the Super Admin on any role except the Owner role, which always has it. Yes needs the
-- plan to include AI Assistant. No ends that role's connections at once (trigger roles_ai).
create or replace function public.set_role_ai_assistant(p_role_id uuid, p_on boolean) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_role   public.roles%rowtype;
begin
  perform app.ai_refuse_through_ai();
  if v_tenant is null or not app.is_owner() then
    raise exception 'Only the Super Admin can change roles.' using errcode = '42501', hint = 'not_allowed';
  end if;
  select * into v_role from public.roles r where r.id = p_role_id and r.tenant_id = v_tenant;
  if not found then
    raise exception 'Role not found.' using errcode = 'P0002', hint = 'not_found';
  end if;
  if v_role.is_built_in and v_role.base_key = 'owner' then
    if coalesce(p_on, false) then
      return jsonb_build_object('ok', true);
    end if;
    raise exception 'The Super Admin always has AI assistant.' using errcode = '42501', hint = 'owner_role';
  end if;
  if coalesce(p_on, false) and not app.module_on(v_tenant, 'ai_assistant') then
    raise exception 'Your plan does not include AI assistant.' using errcode = '42501', hint = 'plan';
  end if;
  update public.roles set ai_assistant = coalesce(p_on, false)
  where id = p_role_id and tenant_id = v_tenant and ai_assistant is distinct from coalesce(p_on, false);
  return jsonb_build_object('ok', true);
end;
$$;

-- ===========================================================================
-- 7. Rule Settings, AI Assistant: the Super Admin's view (no switch any more)
-- ===========================================================================

create or replace function public.ai_assistant_settings() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if v_tenant is null or not app.is_owner() then
    raise exception 'Not allowed.' using errcode = '42501', hint = 'not_allowed';
  end if;
  return jsonb_build_object(
    'plan_ok', app.module_on(v_tenant, 'ai_assistant'),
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

-- Disconnect one connection (one's own, or anyone's for the Super Admin), all of one's own
-- (p_scope 'mine'), or every one in the company (p_scope 'all', Super Admin).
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
    if v_owner <> v_staff and not app.is_owner() then
      raise exception 'Only the Super Admin can disconnect others.' using errcode = '42501', hint = 'not_allowed';
    end if;
    n := app.ai_end(array[p_id], case when v_owner = v_staff then 'own' else 'admin' end, v_staff);
  elsif p_scope = 'mine' then
    n := app.ai_end_where(v_tenant, v_staff, null, 'own_all', v_staff);
  elsif p_scope = 'all' then
    if not app.is_owner() then
      raise exception 'Only the Super Admin can disconnect everyone.' using errcode = '42501', hint = 'not_allowed';
    end if;
    n := app.ai_end_where(v_tenant, null, null, 'admin_all', v_staff);
  else
    raise exception 'Nothing to disconnect.' using errcode = '22023', hint = 'value_invalid';
  end if;
  return jsonb_build_object('ok', true, 'ended', n);
end;
$$;

-- AI Activity: one's own, or everyone's for the Super Admin (§22.6 item 5, §22.7).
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
  if p_all and not app.is_owner() then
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

-- The export of everyone's AI Activity (Super Admin); the download itself is logged.
create or replace function public.ai_activity_exported(p_rows integer) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  perform app.ai_refuse_through_ai();
  if v_tenant is null or not app.is_owner() then
    raise exception 'Not allowed.' using errcode = '42501', hint = 'not_allowed';
  end if;
  perform app.log_activity(v_tenant, 'ai_assistant.activity.exported', 'activity_log', null, null, null,
                           jsonb_build_object('rows', greatest(coalesce(p_rows, 0), 0)));
  return jsonb_build_object('ok', true);
end;
$$;

drop function if exists app.ai_may(text);

-- ===========================================================================
-- 8. One-time keys (standard 1.3): the company switch's save is gone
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
    'set_role_ai_assistant', 'set_my_ai_access', 'ai_disconnect', 'ai_activity_exported'
  ]
$$;
