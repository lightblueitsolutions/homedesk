-- Standard 6.3 (Role Master grid) database part. Tier C (permissions, schema).
-- Thread B of the standard 6.1 build, DL-3210..3219, cards TC-P10M3-01..02.
--
-- 1. roles.description (optional, standard 6.3 step 1) and roles.access_saved_at: when the role's
--    access was last saved, so the grid can mark keys added to the catalogue since then as "New"
--    (standard 6.3). Empty on roles saved before this: they count from their last change, worked out
--    when read, so no existing role is touched here.
-- 2. save_role also creates a role (role_id empty): the New Role screen and Duplicate (pre-filled,
--    saved only on Proceed) use it. A duplicate records which role it came from.
-- 3. The Super Admin (Owner) role, and copies made from it before, cannot be duplicated
--    (standard 6.3, DL-3212). Copies that exist keep working; they are given only by handover.
-- Give up rather than make people wait behind a table lock on the live site.
set local lock_timeout = '5s';

alter table public.roles
  add column description text check (description is null or char_length(description) between 1 and 300),
  add column access_saved_at timestamptz;

alter table public.roles alter column access_saved_at set default now();

comment on column public.roles.description is 'Optional note on what the role is for (Role Master step 1).';
comment on column public.roles.access_saved_at is
  'When the role''s access was last saved. Catalogue items added after this show "New" in the role editor.';

-- ---------------------------------------------------------------------------------------------
create or replace function app.admin_save_role(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_role   public.roles%rowtype;
  v_new    boolean := nullif(p ->> 'role_id', '') is null;
  v_name   text := app.admin_text(p, 'name');
  v_desc   text := app.admin_text(p, 'description');
  v_from   uuid := nullif(p ->> 'copied_from_role_id', '')::uuid;
  v_perms  jsonb := coalesce(p -> 'permissions', '{}'::jsonb);
  v_key    text;
  v_scope  text;
begin
  if not app.is_owner() then
    perform app.admin_fail('not_allowed', 'Only the Owner manages roles.', '42501');
  end if;
  if not v_new then
    select * into v_role from public.roles where id = (p ->> 'role_id')::uuid and tenant_id = v_tenant for update;
    if not found then
      perform app.admin_fail('role_invalid', 'That role does not exist.');
    end if;
    if v_role.is_built_in then
      perform app.admin_fail('role_built_in', 'Built-in roles cannot be changed. Duplicate the role instead.', '42501');
    end if;
  end if;
  if v_from is not null then
    if not exists (select 1 from public.roles r where r.id = v_from and r.tenant_id = v_tenant) then
      perform app.admin_fail('role_invalid', 'Choose a role to duplicate.');
    end if;
    if v_new and app.auth_is_owner_role(v_from) then
      perform app.admin_fail('role_owner_copy', 'The Owner role cannot be duplicated.', '42501');
    end if;
  end if;
  if v_name is null or char_length(v_name) not between 2 and 60 then
    perform app.admin_fail('name_invalid', 'Give a role name of 2 to 60 characters.');
  end if;
  if v_desc is not null and char_length(v_desc) > 300 then
    perform app.admin_fail('description_invalid', 'Keep the description to 300 characters.');
  end if;
  if exists (select 1 from public.roles r where r.tenant_id = v_tenant and lower(r.name) = lower(v_name)
             and (v_new or r.id <> v_role.id)) then
    perform app.admin_fail('name_taken', 'Another role has that name.');
  end if;
  if jsonb_typeof(v_perms) <> 'object' then
    perform app.admin_fail('value_invalid', 'Permissions are not valid.', '22023');
  end if;
  for v_key, v_scope in select key, value #>> '{}' from jsonb_each(v_perms) loop
    if not exists (select 1 from public.permission_keys pk where pk.key = v_key)
       or v_scope is null or not (v_scope = any (app.permission_scopes(v_key))) then
      perform app.admin_fail('permission_invalid', 'A permission is not valid.', '22023');
    end if;
  end loop;

  if v_new then
    insert into public.roles (tenant_id, name, description, is_driver, is_active, copied_from_role_id, access_saved_at)
    values (v_tenant, v_name, v_desc, coalesce((p ->> 'is_driver')::boolean, false),
            coalesce((p ->> 'is_active')::boolean, true), v_from, now())
    returning * into v_role;
  else
    if not coalesce((p ->> 'is_active')::boolean, true) and v_role.is_active
       and exists (select 1 from public.staff_profiles s where s.role_id = v_role.id and s.status <> 'disabled') then
      perform app.admin_fail('role_in_use', 'Staff still have this role. Give them another role first.');
    end if;
    update public.roles
    set name = v_name, description = v_desc, is_driver = coalesce((p ->> 'is_driver')::boolean, false),
        is_active = coalesce((p ->> 'is_active')::boolean, true), access_saved_at = now()
    where id = v_role.id;
  end if;

  -- Permission toggles: switched on (with scope) or off, never deleted.
  insert into public.role_permissions (tenant_id, role_id, permission_key, scope, is_granted)
  select v_tenant, v_role.id, e.key, e.value #>> '{}', true from jsonb_each(v_perms) e
  on conflict (role_id, permission_key) do update
    set scope = excluded.scope, is_granted = true
    where public.role_permissions.scope is distinct from excluded.scope
       or public.role_permissions.is_granted is distinct from true;
  update public.role_permissions set is_granted = false
  where role_id = v_role.id and is_granted and not (v_perms ? permission_key);
  return jsonb_build_object('role_id', v_role.id);
end;
$$;

-- The old "Copy" door stays for any open screen, with the same Owner-role refusal.
create or replace function app.admin_copy_role(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_src    public.roles%rowtype;
  v_name   text := app.admin_text(p, 'name');
  v_id     uuid;
begin
  if not app.is_owner() then
    perform app.admin_fail('not_allowed', 'Only the Owner manages roles.', '42501');
  end if;
  select * into v_src from public.roles where id = (p ->> 'source_role_id')::uuid and tenant_id = v_tenant;
  if not found then
    perform app.admin_fail('role_invalid', 'Choose a role to copy.');
  end if;
  if app.auth_is_owner_role(v_src.id) then
    perform app.admin_fail('role_owner_copy', 'The Owner role cannot be duplicated.', '42501');
  end if;
  if v_name is null or char_length(v_name) not between 2 and 60 then
    perform app.admin_fail('name_invalid', 'Give a role name of 2 to 60 characters.');
  end if;
  if exists (select 1 from public.roles r where r.tenant_id = v_tenant and lower(r.name) = lower(v_name)) then
    perform app.admin_fail('name_taken', 'Another role has that name.');
  end if;
  insert into public.roles (tenant_id, name, description, is_driver, copied_from_role_id, access_saved_at)
  values (v_tenant, v_name, v_src.description, v_src.is_driver, v_src.id, now())
  returning id into v_id;
  insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
  select v_tenant, v_id, rp.permission_key, rp.scope
  from public.role_permissions rp where rp.role_id = v_src.id and rp.is_granted;
  return jsonb_build_object('role_id', v_id);
end;
$$;

-- Roles list: also the description, when access was last saved, and whether it is the Owner role
-- or a copy of it (no Duplicate button).
drop function public.admin_roles_overview();
create function public.admin_roles_overview()
returns table (id uuid, name text, is_built_in boolean, base_key text, is_driver boolean, is_active boolean,
               copied_from_role_id uuid, is_assignable boolean, is_branch_manager boolean, staff_count integer,
               description text, access_saved_at timestamptz, is_owner_like boolean)
language sql
stable
security definer
set search_path = ''
as $$
  select r.id, r.name, r.is_built_in, r.base_key, r.is_driver, r.is_active, r.copied_from_role_id,
         app.role_assignable_by_caller(r.id), app.is_branch_manager_role(r.id),
         (select count(*)::int from public.staff_profiles s where s.role_id = r.id and s.status <> 'disabled'),
         r.description, coalesce(r.access_saved_at, r.updated_at, r.created_at), app.auth_is_owner_role(r.id)
  from public.roles r
  where r.tenant_id = app.current_tenant_id()
    and (app.is_owner() or app.has_permission('access.manage_staff'))
  order by r.is_built_in desc, r.name
$$;
revoke all on function public.admin_roles_overview() from public, anon;
grant execute on function public.admin_roles_overview() to authenticated, service_role;
