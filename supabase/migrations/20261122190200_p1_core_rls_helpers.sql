-- P1 core 3/7: row level security helper functions (Playbook 10.1 item 2, 11.3).
-- Tier C (tenant separation, permissions).
--
-- Everything about the signed-in user (tenant, role, permissions, branches) is read from HomeDesk's
-- own tables through these functions. Never from sign-in metadata, never from anything the browser
-- sends. They are security definer so they can read those tables without tripping row level
-- security themselves, and they only ever answer about the signed-in user.
--
-- A user who is Locked or Disabled has no tenant: every tenant policy then returns nothing.
--
-- In policies, call the no-argument helpers as (select app.fn()) so Postgres runs them once per
-- statement, not once per row.

create or replace function app.current_staff_id() returns uuid
language sql stable security definer
set search_path = ''
as $$
  select sp.id
  from public.staff_profiles sp
  where sp.user_id = (select auth.uid()) and sp.status = 'active'
$$;

comment on function app.current_staff_id() is 'Staff profile id of the signed-in user, or null if none, locked or disabled.';

create or replace function app.current_tenant_id() returns uuid
language sql stable security definer
set search_path = ''
as $$
  select sp.tenant_id
  from public.staff_profiles sp
  where sp.user_id = (select auth.uid()) and sp.status = 'active'
$$;

comment on function app.current_tenant_id() is 'Tenant of the signed-in user, or null if none, locked or disabled.';

create or replace function app.is_super_admin() returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.platform_admins pa
    where pa.user_id = (select auth.uid()) and pa.is_active
  )
$$;

comment on function app.is_super_admin() is
  'True for an active Light Blue IT Solutions super admin. The separate super admin policy path (never the service key).';

create or replace function app.is_owner() returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.staff_profiles sp
    join public.roles r on r.id = sp.role_id and r.tenant_id = sp.tenant_id
    where sp.user_id = (select auth.uid()) and sp.status = 'active'
      and r.is_built_in and r.base_key = 'owner'
  )
$$;

comment on function app.is_owner() is 'True when the signed-in user has the built-in Owner role.';

-- Scope of a permission for the signed-in user: 'full', 'own', 'verification_only', or null when not granted.
-- The Owner always has everything.
create or replace function app.permission_scope(p_key text) returns text
language sql stable security definer
set search_path = ''
as $$
  select case
    when (select app.is_owner()) then 'full'
    else (
      select case
               when bool_or(rp.scope = 'full') then 'full'
               when bool_or(rp.scope = 'own') then 'own'
               else min(rp.scope)
             end
      from public.staff_profiles sp
      join public.roles r on r.id = sp.role_id and r.tenant_id = sp.tenant_id and r.is_active
      join public.role_permissions rp on rp.role_id = r.id and rp.tenant_id = sp.tenant_id
      where sp.user_id = (select auth.uid()) and sp.status = 'active'
        and rp.permission_key = p_key and rp.is_granted
    )
  end
$$;

comment on function app.permission_scope(text) is
  'full / own / verification_only for the signed-in user, or null when the permission is not granted.';

create or replace function app.has_permission(p_key text) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select app.permission_scope(p_key) is not null
$$;

comment on function app.has_permission(text) is
  'True when the signed-in user''s role grants this permission key (any scope). The Owner always has every permission.';

-- Branches the signed-in user can see: every branch of the tenant with "See all branches",
-- otherwise the branches they work in, the branches they manage, and the child branches of the
-- branches they manage (Phase 1 section 4.5, 4.8).
create or replace function app.visible_branch_ids() returns uuid[]
language sql stable security definer
set search_path = ''
as $$
  with me as (
    select sp.id as staff_id, sp.tenant_id
    from public.staff_profiles sp
    where sp.user_id = (select auth.uid()) and sp.status = 'active'
  ),
  managed as (
    select bm.branch_id
    from public.branch_managers bm join me on bm.staff_id = me.staff_id and bm.tenant_id = me.tenant_id
    where bm.is_active
  )
  select coalesce(array_agg(b.id), '{}')
  from public.branches b
  join me on b.tenant_id = me.tenant_id
  where app.has_permission('access.all_branches')
     or b.id in (select sb.branch_id from public.staff_branches sb
                 where sb.staff_id = me.staff_id and sb.tenant_id = me.tenant_id and sb.is_active)
     or b.id in (select branch_id from managed)
     or b.parent_branch_id in (select branch_id from managed)
$$;

comment on function app.visible_branch_ids() is
  'Branch ids the signed-in user may see. Use as: branch_id = any ((select app.visible_branch_ids())::uuid[]).';

create or replace function app.can_see_branch(p_branch_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select case
    when p_branch_id is null then app.has_permission('access.all_branches')
    else p_branch_id = any (app.visible_branch_ids())
  end
$$;

comment on function app.can_see_branch(uuid) is
  'True when the signed-in user may see this branch. A null branch (tenant-wide record) needs "See all branches".';

-- True when the signed-in user is an active manager of this branch or of its parent.
create or replace function app.manages_branch(p_branch_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.staff_profiles sp
    join public.branch_managers bm on bm.staff_id = sp.id and bm.tenant_id = sp.tenant_id and bm.is_active
    join public.branches b on b.tenant_id = sp.tenant_id and b.id = p_branch_id
    where sp.user_id = (select auth.uid()) and sp.status = 'active'
      and (bm.branch_id = b.id or bm.branch_id = b.parent_branch_id)
  )
$$;

comment on function app.manages_branch(uuid) is 'True when the signed-in user manages this branch or its parent branch.';

-- True when the signed-in user may see this staff member: themselves, staff they created, or staff
-- who work in a branch the user can see.
create or replace function app.can_see_staff(p_staff_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.staff_profiles s
    where s.id = p_staff_id
      and s.tenant_id = app.current_tenant_id()
      and (
        s.user_id = (select auth.uid())
        or s.created_by = app.current_staff_id()
        or app.has_permission('access.all_branches')
        or exists (
          select 1 from public.staff_branches sb
          where sb.staff_id = s.id and sb.tenant_id = s.tenant_id and sb.is_active
            and sb.branch_id = any (app.visible_branch_ids())
        )
      )
  )
$$;

comment on function app.can_see_staff(uuid) is
  'True when the signed-in user may see this staff member (self, created by them, or shares a visible branch).';

-- Execute rights: only signed-in users (policies call these as the user) and the server.
revoke execute on all functions in schema app from public, anon;
grant execute on function
  app.is_untrusted(),
  app.current_staff_id(),
  app.current_tenant_id(),
  app.is_super_admin(),
  app.is_owner(),
  app.permission_scope(text),
  app.has_permission(text),
  app.visible_branch_ids(),
  app.can_see_branch(uuid),
  app.manages_branch(uuid),
  app.can_see_staff(uuid)
to authenticated, service_role;
