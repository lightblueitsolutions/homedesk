-- Slow-clicks audit, step 2: "who am I and what may I do" in one query (DL-2833). Tier C (login and
-- permissions). Card TC-P9M32-01.
--
-- Before: my_access listed the person's rights by calling app.permission_scope once per permission
-- key, twice (once to filter, once to read the value): 112 calls, each one re-reading the session,
-- the AI-connector flag, the Owner check and the role's grants. About 100 ms of database work on
-- every page, every bell check and every board refresh.
-- Now: the same three facts are read once, and the role's grants are read in one grouped query.
-- The answer is the same, key for key and value for value, for every person:
--   * an AI assistant's session gets nothing outside app.ai_connector_allows (the AI-session clause
--     of permission_scope, DL-1005, kept here word for word in meaning);
--   * the Owner (the built-in Owner role, through app.is_owner_person, as permission_scope uses it)
--     gets "full" on every key it is allowed;
--   * anyone else gets, per key, "full" if any granted row says full, else "own" if any says own,
--     else the lowest other scope, from their own active role in their own company only, read
--     through the live-session check (app.session_user_id), exactly as permission_scope does.
-- app.permission_scope itself is not changed: every rule and door in the database still uses it.
-- The test 99_speed_my_access compares this function with the old one for every seeded person, in
-- normal and AI sessions, after changing role grants, and for locked, ended and idle sessions.

create or replace function public.my_access() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_staff_id uuid := app.current_staff_id();
  v_sp    public.staff_profiles%rowtype;
  v_role  public.roles%rowtype;
  v_ts    public.tenant_settings%rowtype;
  v_ai    boolean;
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

  -- The three facts permission_scope reads on every call, read once.
  v_ai    := app.session_is_ai_connector();
  v_owner := app.is_owner_person();
  v_user  := app.session_user_id();

  select coalesce(jsonb_object_agg(k.key, k.scope), '{}'::jsonb) into v_perms
  from (
    select pk.key,
           case
             -- An AI assistant's session: nothing outside the allow-list, Owner included (DL-1005).
             when v_ai and not app.ai_connector_allows(pk.key) then null
             when v_owner then 'full'
             else g.scope
           end as scope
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
    'permissions', v_perms);
end;
$$;
