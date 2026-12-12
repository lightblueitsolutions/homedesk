-- Standard 6.1 §0.1 / §5.6 (Ibrahim's answer 3, 12 Dec 2026): on screens a company's main admin
-- is the "Super Admin" and HomeDesk's own staff are the "Product Admin". Database names stay
-- (base_key 'owner', is_owner, platform_role 'super_admin'): only the built-in role's shown name
-- changes. DL-3310.

-- 1. Existing companies: the built-in Owner role is renamed, unless the company already chose
--    that name itself or renamed the built-in role (only the untouched default name changes).
update public.roles r
set name = 'Super Admin'
where r.is_built_in
  and r.base_key = 'owner'
  and r.name = 'Owner'
  and not exists (
    select 1 from public.roles o
    where o.tenant_id = r.tenant_id and o.id <> r.id and lower(o.name) = 'super admin'
  );

-- 2. New companies get the new name. Same function as 20261122190600, only the owner name differs.
create or replace function app.create_builtin_roles(p_tenant_id uuid) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role record;
begin
  for v_role in
    select * from (values
      ('owner', 'Super Admin', false),
      ('branch_manager', 'Branch Manager', false),
      ('receptionist', 'Receptionist', false),
      ('cashier', 'Cashier', false),
      ('verifier', 'Verifier', false),
      ('field_staff', 'Field Staff', false)
    ) as r(base_key, name, is_driver)
  loop
    insert into public.roles (tenant_id, name, base_key, is_built_in, is_driver)
    values (p_tenant_id, v_role.name, v_role.base_key, true, v_role.is_driver)
    on conflict do nothing;
  end loop;

  -- Super Admin (base key owner): every key, shown as granted in the role screen.
  insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
  select p_tenant_id, r.id, pk.key, 'full'
  from public.roles r cross join public.permission_keys pk
  where r.tenant_id = p_tenant_id and r.is_built_in and r.base_key = 'owner'
  on conflict (role_id, permission_key) do nothing;

  insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
  select p_tenant_id, r.id, g.permission_key, g.scope
  from app.default_role_grants() g
  join public.roles r on r.tenant_id = p_tenant_id and r.is_built_in and r.base_key = g.base_key
  on conflict (role_id, permission_key) do nothing;
end;
$$;

comment on function app.create_builtin_roles(uuid) is 'Creates built-in roles (Super Admin, Branch Manager, ...) and default permissions for a tenant. Idempotent.';
