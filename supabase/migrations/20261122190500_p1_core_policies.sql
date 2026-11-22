-- P1 core 6/7: guards, row level security policies and table grants.
-- Tier C (tenant separation, permissions). Playbook 10.1, 11.3.
--
-- Pattern for every tenant table:
--   tenant_id = (select app.current_tenant_id())  and the permission / branch check,
--   or (select app.is_super_admin())               the separate super admin path.
-- No policy exists for anon, and anon has no table rights: signed-out visitors read nothing.
-- Deletes: no business table here allows a delete (Build Brief 3.3). Only a user's own web push
-- device can be removed.

-- ---------------------------------------------------------------------------
-- Column guards (signed-in users only; trusted server functions are not restricted here)
-- ---------------------------------------------------------------------------

-- Owner may change only the display name; everything else on tenants is super admin only.
create or replace function app.tg_tenants_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if app.is_untrusted() and not app.is_super_admin() then
    -- tenant_id is generated from id (empty in a before trigger), so it is left out of the comparison.
    if (to_jsonb(new) - 'display_name' - 'updated_at' - 'tenant_id')
       is distinct from (to_jsonb(old) - 'display_name' - 'updated_at' - 'tenant_id') then
      raise exception 'Only a super admin can change the company legal name.' using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;

create trigger tenants_guard before update on public.tenants
  for each row execute function app.tg_tenants_guard();

-- Currency, time zone and phone country code: super admin only (Phase 1 section 3.2).
create or replace function app.tg_tenant_settings_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if app.is_untrusted() and not app.is_super_admin() then
    if new.currency_code is distinct from old.currency_code
       or new.time_zone is distinct from old.time_zone
       or new.phone_country_code is distinct from old.phone_country_code then
      raise exception 'Only a super admin can change currency, time zone or phone country code.' using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;

create trigger tenant_settings_guard before update on public.tenant_settings
  for each row execute function app.tg_tenant_settings_guard();

-- Built-in roles and their permissions are fixed. The Owner copies a role to change it.
create or replace function app.tg_roles_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if app.is_untrusted() and not app.is_super_admin() then
    if new.is_built_in or (tg_op = 'UPDATE' and old.is_built_in) then
      raise exception 'Built-in roles cannot be created or edited. Copy the role instead.' using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;

create trigger roles_guard before insert or update on public.roles
  for each row execute function app.tg_roles_guard();

create or replace function app.tg_role_permissions_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if app.is_untrusted() and not app.is_super_admin() then
    if exists (select 1 from public.roles r
               where r.id in (new.role_id, case when tg_op = 'UPDATE' then old.role_id end)
                 and r.is_built_in) then
      raise exception 'Permissions of a built-in role cannot be changed. Copy the role instead.' using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;

create trigger role_permissions_guard before insert or update on public.role_permissions
  for each row execute function app.tg_role_permissions_guard();

-- Branch managers may edit only address, map link, location, pin code, phone and Google review
-- link of their branches, and (parent branch managers only) the child branch's in-charge.
create or replace function app.tg_branches_guard() returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_allowed text[] := array['address', 'map_link', 'latitude', 'longitude', 'pin_code', 'phone',
                            'google_review_link', 'updated_at'];
  v_new jsonb := to_jsonb(new);
  v_old jsonb := to_jsonb(old);
  v_key text;
begin
  if app.is_untrusted() and not app.is_super_admin() and not app.is_owner() then
    if new.parent_branch_id is not null and app.manages_branch(new.parent_branch_id) then
      v_allowed := array_append(v_allowed, 'in_charge_staff_id');
    end if;
    for v_key in select jsonb_object_keys(v_new) loop
      if not (v_key = any (v_allowed)) and (v_new -> v_key) is distinct from (v_old -> v_key) then
        raise exception 'A branch manager cannot change % of a branch.', v_key using errcode = '42501';
      end if;
    end loop;
  end if;
  return new;
end;
$$;

create trigger branches_guard before update on public.branches
  for each row execute function app.tg_branches_guard();

-- An "elevated" role: the Owner or Branch Manager role, any copy of them (directly or through
-- other copies), or any role that grants Manage staff, Manage settings or See all branches.
-- Only the Owner may give, take away or edit people in such roles (review B1, S1).
create or replace function app.is_elevated_role(p_role_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  with recursive chain as (
    select r.id, r.base_key, r.copied_from_role_id, 1 as depth
    from public.roles r where r.id = p_role_id
    union all
    select r.id, r.base_key, r.copied_from_role_id, c.depth + 1
    from public.roles r join chain c on r.id = c.copied_from_role_id
    where c.depth < 20
  )
  select exists (select 1 from chain where base_key in ('owner', 'branch_manager'))
      or exists (select 1 from public.role_permissions rp
                 where rp.role_id = p_role_id and rp.is_granted
                   and rp.permission_key in ('access.manage_staff', 'access.manage_settings', 'access.all_branches'))
$$;

comment on function app.is_elevated_role(uuid) is
  'True for Owner, Branch Manager, their copies, and roles granting manage staff, manage settings or all branches.';

-- Staff rules (Phase 1 sections 4.2, 4.3, and review B1, S1, S2):
--   status and sign-in link change only through the login module's actions;
--   username and incentive approval: Owner only (a manager adding staff gets the defaults);
--   people in elevated roles (Owner, Branch Manager, their copies) are edited only by the Owner;
--   a manager may assign any role except elevated ones (section 4.2: "any role except Owner and
--   Branch Manager", which includes their copies and any role that can manage staff, settings or
--   every branch), and never changes their own role;
--   location-history consent: the staff member only;
--   a staff member editing their own profile may change only their consent.
create or replace function app.tg_staff_profiles_guard() returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_is_owner  boolean;
  v_is_self   boolean;
begin
  if not app.is_untrusted() or app.is_super_admin() then
    return new;
  end if;

  v_is_owner := app.is_owner();
  v_is_self  := tg_op = 'UPDATE' and old.user_id is not distinct from auth.uid() and old.user_id is not null;

  if tg_op = 'INSERT' then
    if new.status <> 'active' or new.user_id is not null or new.has_location_history_consent
       or new.disabled_at is not null or new.disabled_reason is not null then
      raise exception 'New staff start Active, unlinked and without consent.' using errcode = '42501';
    end if;
    if not v_is_owner then
      if new.incentive_approver_staff_id is not null then
        raise exception 'Only the Owner can choose the incentive approver.' using errcode = '42501';
      end if;
      new.is_incentive_approval_needed := true;
    end if;
  else
    if not v_is_owner and not v_is_self and app.is_elevated_role(old.role_id) then
      raise exception 'Only the Owner can edit an Owner or a Branch Manager.' using errcode = '42501';
    end if;
    if new.status is distinct from old.status or new.user_id is distinct from old.user_id
       or new.disabled_at is distinct from old.disabled_at or new.disabled_reason is distinct from old.disabled_reason then
      raise exception 'Status changes only through Lock, Unblock, Disable and Re-enable.' using errcode = '42501';
    end if;
    if new.username is distinct from old.username and not v_is_owner then
      raise exception 'Only the Owner can change a username.' using errcode = '42501';
    end if;
    if new.has_location_history_consent is distinct from old.has_location_history_consent and not v_is_self then
      raise exception 'Only the staff member can give or withdraw location-history consent.' using errcode = '42501';
    end if;
    if (new.is_incentive_approval_needed is distinct from old.is_incentive_approval_needed
        or new.incentive_approver_staff_id is distinct from old.incentive_approver_staff_id) and not v_is_owner then
      raise exception 'Only the Owner can change incentive approval.' using errcode = '42501';
    end if;
    if v_is_self and not v_is_owner
       and (to_jsonb(new) - 'has_location_history_consent' - 'updated_at')
           is distinct from (to_jsonb(old) - 'has_location_history_consent' - 'updated_at') then
      raise exception 'You can change only your own location-history consent here.' using errcode = '42501';
    end if;
  end if;

  if (tg_op = 'INSERT' or new.role_id is distinct from old.role_id) and not v_is_owner then
    if tg_op = 'UPDATE' and v_is_self then
      raise exception 'You cannot change your own role.' using errcode = '42501';
    end if;
    if app.is_elevated_role(new.role_id) then
      raise exception 'Only the Owner can give the Owner or Branch Manager role, or a copy of them.' using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;

create trigger staff_profiles_guard before insert or update on public.staff_profiles
  for each row execute function app.tg_staff_profiles_guard();

-- Email and mobile are sign-in data (the sign-in code goes to the email). When anyone other than
-- the person changes them, the person is told at once (review B1). The login module adds
-- re-verification of a new email.
create or replace function app.tg_staff_contact_changed() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if (new.email is distinct from old.email or new.mobile is distinct from old.mobile)
     and new.user_id is distinct from auth.uid() then
    perform app.notify(new.tenant_id, new.id, 'access.contact_changed',
      jsonb_build_object('email_changed', new.email is distinct from old.email,
                         'mobile_changed', new.mobile is distinct from old.mobile),
      'staff_profiles', new.id, '/profile');
  end if;
  return null;
end;
$$;

create trigger staff_profiles_contact_changed after update of email, mobile on public.staff_profiles
  for each row execute function app.tg_staff_contact_changed();

-- ---------------------------------------------------------------------------
-- Row level security on
-- ---------------------------------------------------------------------------

alter table public.tenants            enable row level security;
alter table public.platform_admins    enable row level security;
alter table public.tenant_settings    enable row level security;
alter table public.permission_keys    enable row level security;
alter table public.roles              enable row level security;
alter table public.role_permissions   enable row level security;
alter table public.workspaces         enable row level security;
alter table public.branches           enable row level security;
alter table public.staff_profiles     enable row level security;
alter table public.branch_workspaces  enable row level security;
alter table public.branch_managers    enable row level security;
alter table public.staff_branches     enable row level security;
alter table public.activity_log       enable row level security;
alter table public.notifications      enable row level security;
alter table public.push_subscriptions enable row level security;

-- ---------------------------------------------------------------------------
-- Grants: nothing for anon; signed-in users get only the statements their policies allow.
-- ---------------------------------------------------------------------------

revoke all on public.tenants, public.platform_admins, public.tenant_settings, public.permission_keys,
  public.roles, public.role_permissions, public.workspaces, public.branches, public.staff_profiles,
  public.branch_workspaces, public.branch_managers, public.staff_branches, public.activity_log,
  public.notifications, public.push_subscriptions
from anon, authenticated, public;

-- tenants: the organisation ID is not readable column-by-column; Owner and super admin read it
-- through public.organisation_ids() (DL-020). Screens select named columns from tenants.
grant select (id, tenant_id, legal_name, display_name, created_at, created_by, updated_at) on public.tenants to authenticated;
grant insert, update on public.tenants to authenticated;
grant select, insert, update on public.tenant_settings, public.roles, public.role_permissions,
  public.workspaces, public.branches, public.staff_profiles, public.branch_workspaces,
  public.branch_managers, public.staff_branches
to authenticated;
grant select on public.platform_admins, public.permission_keys, public.activity_log to authenticated;
grant select on public.notifications to authenticated;
grant update (read_at) on public.notifications to authenticated;
grant select, insert, update, delete on public.push_subscriptions to authenticated;

grant all on public.tenants, public.platform_admins, public.tenant_settings, public.permission_keys,
  public.roles, public.role_permissions, public.workspaces, public.branches, public.staff_profiles,
  public.branch_workspaces, public.branch_managers, public.staff_branches,
  public.notifications, public.push_subscriptions
to service_role;
-- Even the server key can only add to the activity log.
grant select, insert on public.activity_log to service_role;

-- ---------------------------------------------------------------------------
-- Policies
-- ---------------------------------------------------------------------------

-- tenants
create policy tenants_select on public.tenants for select to authenticated
  using (id = (select app.current_tenant_id()) or (select app.is_super_admin()));
create policy tenants_insert on public.tenants for insert to authenticated
  with check ((select app.is_super_admin()));
create policy tenants_update on public.tenants for update to authenticated
  using ((id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()))
  with check ((id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()));

-- platform_admins: a super admin sees the list; anyone signed in can see only their own row.
create policy platform_admins_select on public.platform_admins for select to authenticated
  using (user_id = (select auth.uid()) or (select app.is_super_admin()));

-- permission_keys: the catalogue is readable by any signed-in user.
create policy permission_keys_select on public.permission_keys for select to authenticated
  using (true);

-- tenant_settings: every staff member reads their tenant's settings (labels, time zone, currency).
create policy tenant_settings_select on public.tenant_settings for select to authenticated
  using (tenant_id = (select app.current_tenant_id()) or (select app.is_super_admin()));
create policy tenant_settings_insert on public.tenant_settings for insert to authenticated
  with check ((select app.is_super_admin()));
create policy tenant_settings_update on public.tenant_settings for update to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()))
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()));

-- roles and role_permissions: readable by the tenant's staff; written by the Owner.
create policy roles_select on public.roles for select to authenticated
  using (tenant_id = (select app.current_tenant_id()) or (select app.is_super_admin()));
create policy roles_insert on public.roles for insert to authenticated
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()));
create policy roles_update on public.roles for update to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()))
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()));

create policy role_permissions_select on public.role_permissions for select to authenticated
  using (tenant_id = (select app.current_tenant_id()) or (select app.is_super_admin()));
create policy role_permissions_insert on public.role_permissions for insert to authenticated
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()));
create policy role_permissions_update on public.role_permissions for update to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()))
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()));

-- workspaces: readable by the tenant's staff; written with "Manage settings".
create policy workspaces_select on public.workspaces for select to authenticated
  using (tenant_id = (select app.current_tenant_id()) or (select app.is_super_admin()));
create policy workspaces_insert on public.workspaces for insert to authenticated
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('access.manage_settings')))
              or (select app.is_super_admin()));
create policy workspaces_update on public.workspaces for update to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('access.manage_settings')))
         or (select app.is_super_admin()))
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('access.manage_settings')))
              or (select app.is_super_admin()));

-- branches: visible branches only; created by the Owner; edited by the Owner or (limited) their managers.
create policy branches_select on public.branches for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and id = any ((select app.visible_branch_ids())::uuid[]))
         or (select app.is_super_admin()));
create policy branches_insert on public.branches for insert to authenticated
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()));
create policy branches_update on public.branches for update to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and ((select app.is_owner()) or app.manages_branch(id)))
         or (select app.is_super_admin()))
  with check ((tenant_id = (select app.current_tenant_id()) and ((select app.is_owner()) or app.manages_branch(id)))
              or (select app.is_super_admin()));

-- branch_workspaces and branch_managers: readable for visible branches; written by the Owner.
create policy branch_workspaces_select on public.branch_workspaces for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and branch_id = any ((select app.visible_branch_ids())::uuid[]))
         or (select app.is_super_admin()));
create policy branch_workspaces_insert on public.branch_workspaces for insert to authenticated
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()));
create policy branch_workspaces_update on public.branch_workspaces for update to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()))
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()));

create policy branch_managers_select on public.branch_managers for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and branch_id = any ((select app.visible_branch_ids())::uuid[]))
         or (select app.is_super_admin()));
create policy branch_managers_insert on public.branch_managers for insert to authenticated
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()));
create policy branch_managers_update on public.branch_managers for update to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()))
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()));

-- staff_profiles: yourself, staff you created, and (with "Manage staff") staff of your visible branches.
-- Other staff's names for everyone come from public.staff_directory() (no phone or email).
create policy staff_profiles_select on public.staff_profiles for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (user_id = (select auth.uid())
               or created_by = (select app.current_staff_id())
               or ((select app.has_permission('access.manage_staff')) and app.can_see_staff(id))))
         or (select app.is_super_admin()));
create policy staff_profiles_insert on public.staff_profiles for insert to authenticated
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('access.manage_staff')))
              or (select app.is_super_admin()));
create policy staff_profiles_update on public.staff_profiles for update to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (user_id = (select auth.uid())
               or ((select app.has_permission('access.manage_staff')) and app.can_see_staff(id))))
         or (select app.is_super_admin()))
  with check ((tenant_id = (select app.current_tenant_id())
               and (user_id = (select auth.uid())
                    or ((select app.has_permission('access.manage_staff')) and app.can_see_staff(id))))
              or (select app.is_super_admin()));

-- staff_branches: your own rows, and rows of your visible branches. Managers assign only within
-- branches they can see, and only staff they can see.
create policy staff_branches_select on public.staff_branches for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (staff_id = (select app.current_staff_id()) or branch_id = any ((select app.visible_branch_ids())::uuid[])))
         or (select app.is_super_admin()));
create policy staff_branches_insert on public.staff_branches for insert to authenticated
  with check ((tenant_id = (select app.current_tenant_id())
               and (select app.has_permission('access.manage_staff'))
               and branch_id = any ((select app.visible_branch_ids())::uuid[])
               and app.can_see_staff(staff_id))
              or (select app.is_super_admin()));
create policy staff_branches_update on public.staff_branches for update to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (select app.has_permission('access.manage_staff'))
          and branch_id = any ((select app.visible_branch_ids())::uuid[]))
         or (select app.is_super_admin()))
  with check ((tenant_id = (select app.current_tenant_id())
               and (select app.has_permission('access.manage_staff'))
               and branch_id = any ((select app.visible_branch_ids())::uuid[]))
              or (select app.is_super_admin()));

-- activity_log: Owner (all), branch managers (their branches' entries), super admin. Read only.
create policy activity_log_select on public.activity_log for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (select app.has_permission('access.view_activity_log'))
          and ((branch_id is null and (select app.has_permission('access.all_branches')))
               or branch_id = any ((select app.visible_branch_ids())::uuid[])))
         or (select app.is_super_admin()));

-- notifications: your own only. Marking read is the only change (column grant + guard).
create policy notifications_select on public.notifications for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and recipient_staff_id = (select app.current_staff_id()))
         or (select app.is_super_admin()));
create policy notifications_update on public.notifications for update to authenticated
  using (tenant_id = (select app.current_tenant_id()) and recipient_staff_id = (select app.current_staff_id()))
  with check (tenant_id = (select app.current_tenant_id()) and recipient_staff_id = (select app.current_staff_id()));

-- push_subscriptions: your own devices only.
create policy push_subscriptions_select on public.push_subscriptions for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and staff_id = (select app.current_staff_id()))
         or (select app.is_super_admin()));
create policy push_subscriptions_insert on public.push_subscriptions for insert to authenticated
  with check (tenant_id = (select app.current_tenant_id()) and staff_id = (select app.current_staff_id()));
create policy push_subscriptions_update on public.push_subscriptions for update to authenticated
  using (tenant_id = (select app.current_tenant_id()) and staff_id = (select app.current_staff_id()))
  with check (tenant_id = (select app.current_tenant_id()) and staff_id = (select app.current_staff_id()));
create policy push_subscriptions_delete on public.push_subscriptions for delete to authenticated
  using (tenant_id = (select app.current_tenant_id()) and staff_id = (select app.current_staff_id()));

-- ---------------------------------------------------------------------------
-- Staff directory: names and roles of every staff member of your tenant, without phone or email
-- (Phase 1 section 4.2: full name is seen by all staff of the tenant).
-- ---------------------------------------------------------------------------

create or replace function public.staff_directory()
returns table (id uuid, full_name text, role_id uuid)
language sql stable security definer
set search_path = ''
as $$
  select sp.id, sp.full_name, sp.role_id
  from public.staff_profiles sp
  where sp.tenant_id = app.current_tenant_id()
  order by sp.full_name
$$;

comment on function public.staff_directory() is
  'Names and roles of the signed-in user''s tenant staff. No phone numbers, emails or account status.';

revoke execute on function public.staff_directory() from public, anon;
grant execute on function public.staff_directory() to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Organisation IDs (DL-020): shown to the Owner (their own) and super admins (all) only.
-- ---------------------------------------------------------------------------

create or replace function public.organisation_ids()
returns table (tenant_id uuid, organisation_id text)
language sql stable security definer
set search_path = ''
as $$
  select t.id, t.organisation_id
  from public.tenants t
  where app.is_super_admin()
     or (t.id = app.current_tenant_id() and app.is_owner())
  order by t.display_name
$$;

comment on function public.organisation_ids() is
  'Organisation IDs: the Owner sees their own tenant''s, a super admin sees every tenant''s, nobody else any.';

revoke execute on function public.organisation_ids() from public, anon;
grant execute on function public.organisation_ids() to authenticated, service_role;
