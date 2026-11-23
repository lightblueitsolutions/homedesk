-- P1 admin screens: staff, roles, branches and company settings through ONE server-only door.
-- Tier C (login and permissions, schema rules). Phase 1 sections 3.2, 4.1 to 4.6, 13.
-- Decisions DL-240 to DL-246. Cards TC-P1M6-01 to TC-P1M6-05.
--
-- What this adds
--   1. app.role_assignable_by_caller: who may give which role, and so who may manage whom. The
--      Owner: any role. Anyone else (a branch manager with "Manage staff"): never a manager-level
--      role (already the rule, app.is_elevated_role), and never a role that grants something
--      that neither they themselves nor any built-in role they may hand out (Receptionist,
--      Cashier, Verifier, Field Staff) has. So nobody can make someone more powerful than the
--      document allows them to (DL-241).
--   2. The same rule in the staff guard (direct writes) and in the account actions' target check.
--   3. The last Owner: an Owner can never be disabled or moved to another role when no other
--      Owner who is not disabled remains, whoever asks, even the super admin (DL-242).
--   4. public.admin_action(session, visitor address, action, args): server key only. Acts as the
--      caller's live session, records the verified visitor address, then runs one of
--      save_staff, copy_role, save_role, save_branch, save_company_settings. Every check of the
--      table guards and row level security is repeated inside, because a security-definer
--      function is not stopped by either (Playbook 10.2).
--   5. The "account locked" bell notice opens that person's staff page (/staff/<id>), which now
--      exists, instead of /staff.
--
-- Nothing here deletes a row. Roles, branches and links are switched off, never removed.

-- ---------------------------------------------------------------------------
-- 1. Scopes and the assignable-role rule
-- ---------------------------------------------------------------------------

-- Which scopes a permission key may have in a role (Phase 1 section 4.6: "Own jobs",
-- "Verification stage only"). Every other key is on (full) or off.
create or replace function app.permission_scopes(p_key text) returns text[]
language sql immutable
set search_path = ''
as $$
  select case p_key
    when 'jobs.move_stage' then array['full', 'own', 'verification_only']
    when 'jobs.cancel' then array['full', 'own']
    when 'money.record_payment' then array['full', 'own']
    when 'customers.view' then array['full', 'own']
    else array['full']
  end
$$;

comment on function app.permission_scopes(text) is
  'Scopes a role may give this permission key: full always; own / verification_only for the keys section 4.6 names.';

-- True when having scope p_have of a permission covers giving scope p_want of it.
create or replace function app.scope_covers(p_have text, p_want text) returns boolean
language sql immutable
set search_path = ''
as $$
  select coalesce(p_have = 'full' or p_have = p_want, false)
$$;

-- May the signed-in person give this role to someone (and so manage people who have it)?
create or replace function app.role_assignable_by_caller(p_role_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select case
    when app.current_staff_id() is null then false
    when not exists (select 1 from public.roles r
                     where r.id = p_role_id and r.tenant_id = app.current_tenant_id()) then false
    when app.is_owner() then true
    when app.is_elevated_role(p_role_id) then false
    else not exists (
      select 1
      from public.role_permissions rp
      where rp.role_id = p_role_id and rp.is_granted
        and not app.scope_covers(app.permission_scope(rp.permission_key), rp.scope)
        and not exists (
          select 1 from app.default_role_grants() g
          where g.base_key in ('receptionist', 'cashier', 'verifier', 'field_staff')
            and g.permission_key = rp.permission_key
            and app.scope_covers(g.scope, rp.scope)))
  end
$$;

comment on function app.role_assignable_by_caller(uuid) is
  'Owner: any role of the tenant. Others: no manager-level role, and no permission beyond their own or a built-in staff role''s (DL-241).';

-- True for the built-in Owner role (the only role app.is_owner() treats as Owner).
create or replace function app.is_builtin_owner_role(p_role_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (select 1 from public.roles r where r.id = p_role_id and r.is_built_in and r.base_key = 'owner')
$$;

-- The built-in Branch Manager role or a copy of it (directly or through other copies).
create or replace function app.is_branch_manager_role(p_role_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  with recursive chain as (
    select r.id, r.base_key, r.copied_from_role_id, 1 as depth from public.roles r where r.id = p_role_id
    union all
    select r.id, r.base_key, r.copied_from_role_id, c.depth + 1
    from public.roles r join chain c on r.id = c.copied_from_role_id
    where c.depth < 20
  )
  select exists (select 1 from chain where base_key = 'branch_manager')
$$;

-- ---------------------------------------------------------------------------
-- 2. Staff guard (direct writes) and the account actions' target check use the rule
-- ---------------------------------------------------------------------------

-- Same rules as before (core policies, PR 3 review B1, S1, S2), with "elevated role" replaced by
-- "a role the person may not give" (which includes every elevated role).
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
    if not v_is_owner and not v_is_self and not app.role_assignable_by_caller(old.role_id) then
      raise exception 'Only the Owner can edit a person in a manager-level or higher role.' using errcode = '42501';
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
    if not app.role_assignable_by_caller(new.role_id) then
      raise exception 'Only the Owner can give a manager-level role, or a role with more than you may give.' using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;

-- Account actions (unblock, disable, link): the same "who manages whom" rule.
create or replace function app.auth_target_staff(p_staff_id uuid, p_permission text)
returns public.staff_profiles
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_sp public.staff_profiles%rowtype;
begin
  select * into v_sp from public.staff_profiles where id = p_staff_id;
  if not found then
    raise exception 'You cannot do this for that staff member.' using errcode = '42501';
  end if;
  if app.is_super_admin() then
    return v_sp;
  end if;
  if v_sp.tenant_id is distinct from app.current_tenant_id()
     or v_sp.id = app.current_staff_id()
     or not (app.is_owner() or (p_permission is not null and app.has_permission(p_permission)
                                and app.can_see_staff(v_sp.id))) then
    raise exception 'You cannot do this for that staff member.' using errcode = '42501';
  end if;
  if not app.is_owner() and not app.role_assignable_by_caller(v_sp.role_id) then
    raise exception 'Only the Owner can do this for a person in a manager-level or higher role.' using errcode = '42501';
  end if;
  return v_sp;
end;
$$;

-- ---------------------------------------------------------------------------
-- 3. The last Owner (every path, trusted or not)
-- ---------------------------------------------------------------------------

create or replace function app.tg_staff_profiles_last_owner() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.status <> 'disabled' and app.is_builtin_owner_role(old.role_id)
     and (new.status = 'disabled' or not app.is_builtin_owner_role(new.role_id)) then
    -- One such change per tenant at a time, so two Owners cannot remove each other at once.
    perform 1 from public.tenants t where t.id = old.tenant_id for update;
    if not exists (
      select 1 from public.staff_profiles sp
      where sp.tenant_id = old.tenant_id and sp.id <> old.id and sp.status <> 'disabled'
        and app.is_builtin_owner_role(sp.role_id)) then
      raise exception 'A company always keeps at least one Owner.' using errcode = '23514', hint = 'last_owner';
    end if;
    -- An Owner stepping down themselves must leave an Owner who can actually sign in now
    -- (active, with a sign-in), not one added a moment ago without a sign-in, or a locked one.
    if old.id = app.current_staff_id() and not exists (
      select 1 from public.staff_profiles sp
      where sp.tenant_id = old.tenant_id and sp.id <> old.id and sp.status = 'active'
        and sp.user_id is not null and app.is_builtin_owner_role(sp.role_id)) then
      raise exception 'Another Owner who can sign in is needed first.' using errcode = '23514', hint = 'last_owner';
    end if;
  end if;
  return new;
end;
$$;

create trigger staff_profiles_last_owner before update of status, role_id on public.staff_profiles
  for each row execute function app.tg_staff_profiles_last_owner();

-- ---------------------------------------------------------------------------
-- 4. The admin door and its actions
-- ---------------------------------------------------------------------------

create or replace function app.admin_fail(p_key text, p_message text, p_code text default '23514') returns void
language plpgsql
set search_path = ''
as $$
begin
  raise exception '%', p_message using errcode = p_code, hint = p_key;
end;
$$;

-- Text from the screen: trimmed, empty is null.
create or replace function app.admin_text(p_args jsonb, p_key text) returns text
language sql immutable
set search_path = ''
as $$
  select nullif(btrim(p_args ->> p_key), '')
$$;

-- A list of ids from the screen (refuses anything that is not a list of ids).
create or replace function app.admin_uuid_list(p_value jsonb) returns uuid[]
language plpgsql immutable
set search_path = ''
as $$
begin
  if p_value is null or jsonb_typeof(p_value) = 'null' then
    return '{}';
  end if;
  if jsonb_typeof(p_value) <> 'array' or jsonb_array_length(p_value) > 200 then
    perform app.admin_fail('value_invalid', 'A list is not valid.', '22023');
  end if;
  return coalesce((select array_agg(distinct v::uuid) from jsonb_array_elements_text(p_value) v), '{}');
end;
$$;

-- Latitude and longitude from a map link, when the link carries them (Google Maps "@lat,lng",
-- "q=lat,lng" or "ll=lat,lng"). Null otherwise; the branch then keeps no point.
create or replace function app.admin_point_from_link(p_link text, out latitude numeric, out longitude numeric)
language plpgsql immutable
set search_path = ''
as $$
declare
  m text[];
begin
  m := regexp_match(coalesce(p_link, ''), '(?:@|[?&](?:q|ll|query)=)(-?[0-9]{1,2}\.[0-9]+),\s*(-?[0-9]{1,3}\.[0-9]+)');
  if m is not null and m[1]::numeric between -90 and 90 and m[2]::numeric between -180 and 180 then
    latitude := round(m[1]::numeric, 6);
    longitude := round(m[2]::numeric, 6);
  end if;
end;
$$;

-- 4a. Staff: add or edit one person (Phase 1 section 4.2).
--   args: staff_id (absent = new), full_name, username, mobile, email, role_id, branch_ids,
--         joined_on, is_incentive_approval_needed, incentive_approver_staff_id
create or replace function app.admin_save_staff(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_me        uuid := app.current_staff_id();
  v_tenant    uuid := app.current_tenant_id();
  v_is_owner  boolean := app.is_owner();
  v_visible   uuid[] := app.visible_branch_ids();
  v_settings  public.tenant_settings%rowtype;
  v_old       public.staff_profiles%rowtype;
  v_id        uuid;
  v_is_new    boolean;
  v_name      text := app.admin_text(p, 'full_name');
  v_username  text := lower(app.admin_text(p, 'username'));
  v_mobile    text := regexp_replace(coalesce(p ->> 'mobile', ''), '[^0-9]', '', 'g');
  v_email     text := lower(app.admin_text(p, 'email'));
  v_role      uuid := (p ->> 'role_id')::uuid;
  v_branches  uuid[] := app.admin_uuid_list(p -> 'branch_ids');
  v_joined    date := nullif(p ->> 'joined_on', '')::date;
  v_approval  boolean := coalesce((p ->> 'is_incentive_approval_needed')::boolean, true);
  v_approver  uuid := nullif(p ->> 'incentive_approver_staff_id', '')::uuid;
  v_before    uuid[];
  v_after     uuid[];
  v_role_changed boolean;
begin
  if v_me is null then
    perform app.admin_fail('not_signed_in', 'Not signed in.', '42501');
  end if;
  if not app.has_permission('access.manage_staff') then
    perform app.admin_fail('not_allowed', 'You may not manage staff.', '42501');
  end if;
  select * into v_settings from public.tenant_settings where tenant_id = v_tenant;

  v_is_new := p ->> 'staff_id' is null;
  if not v_is_new then
    v_id := (p ->> 'staff_id')::uuid;
    select * into v_old from public.staff_profiles where id = v_id and tenant_id = v_tenant for update;
    if not found or not (v_is_owner or app.can_see_staff(v_id)) then
      perform app.admin_fail('staff_invalid', 'That staff member is not one you manage.', '42501');
    end if;
    if not v_is_owner and v_id <> v_me and not app.role_assignable_by_caller(v_old.role_id) then
      perform app.admin_fail('not_allowed', 'Only the Owner can edit this person.', '42501');
    end if;
    if v_id = v_me and not v_is_owner then
      perform app.admin_fail('own_profile', 'Change your own details in My profile.', '42501');
    end if;
  end if;

  -- Fields (section 4.2)
  if v_name is null or char_length(v_name) not between 2 and 120 then
    perform app.admin_fail('name_invalid', 'Give a full name of 2 to 120 characters.');
  end if;
  if v_is_new or v_is_owner then
    if v_username is null or v_username !~ '^[a-z0-9.-]{4,30}$' then
      perform app.admin_fail('username_invalid', 'Usernames are 4 to 30 lowercase letters, numbers, dots or dashes.');
    end if;
    if exists (select 1 from public.staff_profiles s where s.username = v_username and s.id is distinct from v_id) then
      perform app.admin_fail('username_taken', 'That username is taken.');
    end if;
  else
    v_username := v_old.username;
  end if;
  if (v_settings.phone_country_code = '+91' and v_mobile !~ '^[0-9]{10}$') or v_mobile !~ '^[0-9]{6,15}$' then
    perform app.admin_fail('mobile_invalid', 'Give a valid mobile number.');
  end if;
  if v_email is not null
     and (char_length(v_email) > 254 or v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$') then
    perform app.admin_fail('email_invalid', 'Give a valid email address.');
  end if;
  if v_email is null and v_settings.sign_in_method <> 'password' then
    perform app.admin_fail('email_required', 'This company signs in with an email code, so an email is needed.');
  end if;

  -- Role (section 4.2: OW any; others any role they may give, never their own)
  if v_role is null or not exists (select 1 from public.roles r
                                   where r.id = v_role and r.tenant_id = v_tenant and r.is_active) then
    perform app.admin_fail('role_invalid', 'Choose an active role.');
  end if;
  v_role_changed := v_is_new or v_role is distinct from v_old.role_id;
  if v_role_changed then
    if not v_is_new and v_id = v_me and not v_is_owner then
      perform app.admin_fail('own_role', 'You cannot change your own role.', '42501');
    end if;
    if not app.role_assignable_by_caller(v_role) then
      perform app.admin_fail('role_not_assignable', 'Only the Owner can give this role.', '42501');
    end if;
  end if;

  -- Branches: at least one; a manager adds or removes only branches they see, and keeps the
  -- person's other branches as they are.
  if exists (select 1 from unnest(v_branches) b(id)
             where not exists (select 1 from public.branches x
                               where x.id = b.id and x.tenant_id = v_tenant and x.is_active)) then
    perform app.admin_fail('branch_invalid', 'Choose active branches of this company.');
  end if;
  if not v_is_owner and exists (select 1 from unnest(v_branches) b(id) where not (b.id = any (v_visible))) then
    perform app.admin_fail('branch_invalid', 'You can only give branches you manage.', '42501');
  end if;
  if not v_is_new then
    select coalesce(array_agg(sb.branch_id), '{}') into v_before
    from public.staff_branches sb where sb.staff_id = v_id and sb.is_active;
  else
    v_before := '{}';
  end if;
  v_after := array(
    select distinct x from unnest(
      v_branches
      || case when v_is_owner then '{}'::uuid[]
              else array(select b from unnest(v_before) b where not (b = any (v_visible))) end) x);
  if cardinality(v_after) = 0 then
    perform app.admin_fail('branches_required', 'Choose at least one branch.');
  end if;

  -- Incentive approval: Owner only (section 4.2); a manager's new staff get the defaults.
  if v_approver is not null and not exists (
       select 1 from public.staff_profiles s where s.id = v_approver and s.tenant_id = v_tenant and s.status <> 'disabled') then
    perform app.admin_fail('approver_invalid', 'Choose an approver of this company.');
  end if;
  if not v_is_owner then
    if v_is_new then
      v_approval := true;
      v_approver := null;
    else
      v_approval := v_old.is_incentive_approval_needed;
      v_approver := v_old.incentive_approver_staff_id;
    end if;
  end if;

  if v_is_new then
    insert into public.staff_profiles
      (tenant_id, full_name, username, mobile, email, role_id, joined_on,
       is_incentive_approval_needed, incentive_approver_staff_id)
    values
      (v_tenant, v_name, v_username, v_mobile, v_email, v_role, coalesce(v_joined, current_date),
       v_approval, v_approver)
    returning id into v_id;
  else
    update public.staff_profiles
    set full_name = v_name, username = v_username, mobile = v_mobile, email = v_email, role_id = v_role,
        joined_on = coalesce(v_joined, v_old.joined_on), is_incentive_approval_needed = v_approval,
        incentive_approver_staff_id = v_approver
    where id = v_id;
  end if;

  -- Branch toggles: switched on or off, never deleted.
  insert into public.staff_branches (tenant_id, staff_id, branch_id)
  select v_tenant, v_id, b from unnest(v_after) b
  on conflict (staff_id, branch_id) do update set is_active = true
    where public.staff_branches.is_active is distinct from true;
  update public.staff_branches set is_active = false
  where staff_id = v_id and is_active and not (branch_id = any (v_after));

  -- Section 4.7: the person is told when their role or branches change.
  if not v_is_new and (v_role_changed
       or (select coalesce(array_agg(x order by x), '{}') from unnest(v_before) x)
          is distinct from (select coalesce(array_agg(x order by x), '{}') from unnest(v_after) x)) then
    perform app.notify(v_tenant, v_id, 'access.role_changed',
      jsonb_build_object('role', (select r.name from public.roles r where r.id = v_role)),
      'staff_profiles', v_id, '/me');
  end if;
  return jsonb_build_object('staff_id', v_id);
exception
  when unique_violation then
    perform app.admin_fail('username_taken', 'That username is taken.');
end;
$$;

-- 4b. Roles (section 4.6): the Owner copies any role (built-in or custom) to make a custom one.
--   args: source_role_id, name
create or replace function app.admin_copy_role(p jsonb) returns jsonb
language plpgsql volatile security definer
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
  if v_name is null or char_length(v_name) not between 2 and 60 then
    perform app.admin_fail('name_invalid', 'Give a role name of 2 to 60 characters.');
  end if;
  if exists (select 1 from public.roles r where r.tenant_id = v_tenant and lower(r.name) = lower(v_name)) then
    perform app.admin_fail('name_taken', 'Another role has that name.');
  end if;
  insert into public.roles (tenant_id, name, is_driver, copied_from_role_id)
  values (v_tenant, v_name, v_src.is_driver, v_src.id)
  returning id into v_id;
  insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
  select v_tenant, v_id, rp.permission_key, rp.scope
  from public.role_permissions rp where rp.role_id = v_src.id and rp.is_granted;
  return jsonb_build_object('role_id', v_id);
end;
$$;

--   args: role_id, name, is_driver, is_active, permissions: { "<key>": "<scope>" } (granted only)
create or replace function app.admin_save_role(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_role   public.roles%rowtype;
  v_name   text := app.admin_text(p, 'name');
  v_perms  jsonb := coalesce(p -> 'permissions', '{}'::jsonb);
  v_key    text;
  v_scope  text;
begin
  if not app.is_owner() then
    perform app.admin_fail('not_allowed', 'Only the Owner manages roles.', '42501');
  end if;
  select * into v_role from public.roles where id = (p ->> 'role_id')::uuid and tenant_id = v_tenant for update;
  if not found then
    perform app.admin_fail('role_invalid', 'That role does not exist.');
  end if;
  if v_role.is_built_in then
    perform app.admin_fail('role_built_in', 'Built-in roles cannot be changed. Copy the role instead.', '42501');
  end if;
  if v_name is null or char_length(v_name) not between 2 and 60 then
    perform app.admin_fail('name_invalid', 'Give a role name of 2 to 60 characters.');
  end if;
  if exists (select 1 from public.roles r where r.tenant_id = v_tenant and lower(r.name) = lower(v_name) and r.id <> v_role.id) then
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
  if not coalesce((p ->> 'is_active')::boolean, true) and v_role.is_active
     and exists (select 1 from public.staff_profiles s where s.role_id = v_role.id and s.status <> 'disabled') then
    perform app.admin_fail('role_in_use', 'Staff still have this role. Give them another role first.');
  end if;

  update public.roles
  set name = v_name, is_driver = coalesce((p ->> 'is_driver')::boolean, false),
      is_active = coalesce((p ->> 'is_active')::boolean, true)
  where id = v_role.id;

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

-- 4c. Branches (section 4.5). The Owner adds and edits everything; a branch manager edits only
-- address, map link, pin code, phone and Google review link of the branches they manage, and the
-- in-charge of a child of their branch.
--   args: branch_id (absent = new), name, trade_name, type_label, parent_branch_id, address,
--         map_link, pin_code, phone, google_review_link, is_active, workspace_ids, manager_ids,
--         comparison_manager_ids, in_charge_staff_id, in_charge_can (list of: cancel_approver,
--         completed_editor, cash_receiver, day_closer)
create or replace function app.admin_save_branch(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant     uuid := app.current_tenant_id();
  v_is_owner   boolean := app.is_owner();
  v_old        public.branches%rowtype;
  v_id         uuid;
  v_is_new     boolean := p ->> 'branch_id' is null;
  v_parent     uuid;
  v_address    text := app.admin_text(p, 'address');
  v_map        text := app.admin_text(p, 'map_link');
  v_pin        text := regexp_replace(coalesce(p ->> 'pin_code', ''), '\s', '', 'g');
  v_phone      text := regexp_replace(coalesce(p ->> 'phone', ''), '[^0-9]', '', 'g');
  v_review     text := app.admin_text(p, 'google_review_link');
  v_in_charge  uuid := nullif(p ->> 'in_charge_staff_id', '')::uuid;
  v_ws         uuid[] := app.admin_uuid_list(p -> 'workspace_ids');
  v_managers   uuid[] := app.admin_uuid_list(p -> 'manager_ids');
  v_compare    uuid[] := app.admin_uuid_list(p -> 'comparison_manager_ids');
  v_can        text[];
  v_point      record;
  v_active     boolean := coalesce((p ->> 'is_active')::boolean, true);
  v_parent_mgr boolean;
begin
  if app.current_staff_id() is null then
    perform app.admin_fail('not_signed_in', 'Not signed in.', '42501');
  end if;
  if not v_is_new then
    v_id := (p ->> 'branch_id')::uuid;
    select * into v_old from public.branches where id = v_id and tenant_id = v_tenant for update;
    if not found or not (v_is_owner or app.manages_branch(v_id)) then
      perform app.admin_fail('not_allowed', 'You cannot edit this branch.', '42501');
    end if;
  elsif not v_is_owner then
    perform app.admin_fail('not_allowed', 'Only the Owner adds branches.', '42501');
  end if;

  -- Fields every editor may change.
  if v_address is null or char_length(v_address) not between 5 and 500 then
    perform app.admin_fail('address_invalid', 'Give the branch address.');
  end if;
  if v_pin !~ '^[0-9]{6}$' then
    perform app.admin_fail('pin_invalid', 'Give a 6-digit pin code.');
  end if;
  if v_phone !~ '^[0-9]{6,15}$' then
    perform app.admin_fail('phone_invalid', 'Give a valid branch phone number.');
  end if;
  if (v_map is not null and (v_map !~ '^https://' or char_length(v_map) > 500))
     or (v_review is not null and (v_review !~ '^https://' or char_length(v_review) > 500)) then
    perform app.admin_fail('link_invalid', 'Links must start with https://.');
  end if;
  select * into v_point from app.admin_point_from_link(v_map);

  if not v_is_owner then
    -- Branch manager: only their fields; the in-charge only as the parent branch's manager.
    if not (p ? 'in_charge_staff_id') then
      v_in_charge := v_old.in_charge_staff_id;
    end if;
    v_parent_mgr := v_old.parent_branch_id is not null and app.manages_branch(v_old.parent_branch_id);
    if v_in_charge is distinct from v_old.in_charge_staff_id then
      if not v_parent_mgr then
        perform app.admin_fail('not_allowed', 'Only the Owner or the parent branch''s manager chooses the in-charge.', '42501');
      end if;
      if v_in_charge is not null and not exists (
           select 1 from public.staff_profiles s where s.id = v_in_charge and s.tenant_id = v_tenant
             and s.status <> 'disabled' and app.can_see_staff(s.id)) then
        perform app.admin_fail('in_charge_invalid', 'Choose an in-charge from your staff.');
      end if;
    end if;
    update public.branches
    set address = v_address, map_link = v_map, pin_code = v_pin, phone = v_phone, google_review_link = v_review,
        latitude = case when v_map is distinct from v_old.map_link then v_point.latitude else latitude end,
        longitude = case when v_map is distinct from v_old.map_link then v_point.longitude else longitude end,
        in_charge_staff_id = case when v_parent_mgr then v_in_charge else in_charge_staff_id end
    where id = v_id;
    return jsonb_build_object('branch_id', v_id);
  end if;

  -- Owner: everything.
  if app.admin_text(p, 'name') is null or char_length(app.admin_text(p, 'name')) not between 2 and 80 then
    perform app.admin_fail('name_invalid', 'Give a branch name of 2 to 80 characters.');
  end if;
  if app.admin_text(p, 'trade_name') is null or char_length(app.admin_text(p, 'trade_name')) not between 2 and 120 then
    perform app.admin_fail('trade_name_invalid', 'Give the trade name customers see.');
  end if;
  if app.admin_text(p, 'type_label') is null or char_length(app.admin_text(p, 'type_label')) not between 2 and 40 then
    perform app.admin_fail('type_invalid', 'Give a branch type of 2 to 40 characters.');
  end if;
  if exists (select 1 from public.branches b where b.tenant_id = v_tenant
             and lower(b.name) = lower(app.admin_text(p, 'name')) and b.id is distinct from v_id) then
    perform app.admin_fail('name_taken', 'Another branch has that name.');
  end if;

  v_parent := nullif(p ->> 'parent_branch_id', '')::uuid;
  if v_parent is not null and (v_parent = v_id or not exists (
       select 1 from public.branches b where b.id = v_parent and b.tenant_id = v_tenant
         and b.parent_branch_id is null and b.is_active)) then
    perform app.admin_fail('parent_invalid', 'A parent must be an active branch without a parent.');
  end if;
  if v_parent is not null and not v_is_new
     and exists (select 1 from public.branches c where c.parent_branch_id = v_id) then
    perform app.admin_fail('parent_invalid', 'A branch with child branches cannot get a parent.');
  end if;
  if v_parent is null then
    v_in_charge := null;
  end if;

  if exists (select 1 from unnest(v_ws) w(id) where not exists (
       select 1 from public.workspaces x where x.id = w.id and x.tenant_id = v_tenant)) then
    perform app.admin_fail('value_invalid', 'A workspace is not valid.', '22023');
  end if;
  if cardinality(v_ws) = 0 and v_active
     and exists (select 1 from public.workspaces x where x.tenant_id = v_tenant and x.is_active) then
    perform app.admin_fail('workspaces_required', 'Switch on at least one workspace.');
  end if;
  -- Branch managers: staff whose role is Branch Manager or a copy of it (section 4.5).
  if exists (select 1 from unnest(v_managers) m(id) where not exists (
       select 1 from public.staff_profiles s where s.id = m.id and s.tenant_id = v_tenant and s.status <> 'disabled'
         and app.is_branch_manager_role(s.role_id))) then
    perform app.admin_fail('managers_invalid', 'Branch managers must have the Branch Manager role.');
  end if;
  if exists (select 1 from unnest(v_compare) c(id) where not (c.id = any (v_managers))) then
    perform app.admin_fail('managers_invalid', 'Only this branch''s managers can see comparisons.');
  end if;
  if v_in_charge is not null and not exists (
       select 1 from public.staff_profiles s where s.id = v_in_charge and s.tenant_id = v_tenant and s.status <> 'disabled') then
    perform app.admin_fail('in_charge_invalid', 'Choose an in-charge of this company.');
  end if;
  v_can := coalesce(array(select jsonb_array_elements_text(p -> 'in_charge_can')), '{}');
  if exists (select 1 from unnest(v_can) c where c not in ('cancel_approver', 'completed_editor', 'cash_receiver', 'day_closer')) then
    perform app.admin_fail('value_invalid', 'A branch in-charge permission is not valid.', '22023');
  end if;
  if v_parent is null then
    v_can := '{}';
  end if;

  if not v_is_new and not v_active and v_old.is_active then
    if exists (select 1 from public.branches c where c.parent_branch_id = v_id and c.is_active) then
      perform app.admin_fail('branch_has_children', 'Switch off its child branches first.');
    end if;
    if not exists (select 1 from public.branches b where b.tenant_id = v_tenant and b.is_active and b.id <> v_id) then
      perform app.admin_fail('last_branch', 'A company needs at least one active branch.');
    end if;
  end if;

  if v_is_new then
    insert into public.branches
      (tenant_id, name, trade_name, type_label, parent_branch_id, address, map_link, latitude, longitude,
       pin_code, phone, google_review_link, in_charge_staff_id, is_in_charge_cancel_approver,
       is_in_charge_completed_editor, is_in_charge_cash_receiver, is_in_charge_day_closer, is_active)
    values
      (v_tenant, app.admin_text(p, 'name'), app.admin_text(p, 'trade_name'), app.admin_text(p, 'type_label'),
       v_parent, v_address, v_map, v_point.latitude, v_point.longitude, v_pin, v_phone, v_review, v_in_charge,
       'cancel_approver' = any (v_can), 'completed_editor' = any (v_can), 'cash_receiver' = any (v_can),
       'day_closer' = any (v_can), v_active)
    returning id into v_id;
  else
    update public.branches
    set name = app.admin_text(p, 'name'), trade_name = app.admin_text(p, 'trade_name'),
        type_label = app.admin_text(p, 'type_label'), parent_branch_id = v_parent, address = v_address,
        map_link = v_map,
        latitude = case when v_map is distinct from v_old.map_link then v_point.latitude else latitude end,
        longitude = case when v_map is distinct from v_old.map_link then v_point.longitude else longitude end,
        pin_code = v_pin, phone = v_phone, google_review_link = v_review, in_charge_staff_id = v_in_charge,
        is_in_charge_cancel_approver = 'cancel_approver' = any (v_can),
        is_in_charge_completed_editor = 'completed_editor' = any (v_can),
        is_in_charge_cash_receiver = 'cash_receiver' = any (v_can),
        is_in_charge_day_closer = 'day_closer' = any (v_can),
        is_active = v_active
    where id = v_id;
  end if;

  -- Toggle lists: switched on or off, never deleted.
  insert into public.branch_workspaces (tenant_id, branch_id, workspace_id)
  select v_tenant, v_id, w from unnest(v_ws) w
  on conflict (branch_id, workspace_id) do update set is_enabled = true
    where public.branch_workspaces.is_enabled is distinct from true;
  update public.branch_workspaces set is_enabled = false
  where branch_id = v_id and is_enabled and not (workspace_id = any (v_ws));

  insert into public.branch_managers (tenant_id, branch_id, staff_id, may_see_comparisons)
  select v_tenant, v_id, m, m = any (v_compare) from unnest(v_managers) m
  on conflict (branch_id, staff_id) do update
    set is_active = true, may_see_comparisons = excluded.may_see_comparisons
    where public.branch_managers.is_active is distinct from true
       or public.branch_managers.may_see_comparisons is distinct from excluded.may_see_comparisons;
  update public.branch_managers set is_active = false
  where branch_id = v_id and is_active and not (staff_id = any (v_managers));

  return jsonb_build_object('branch_id', v_id);
end;
$$;

-- 4d. Company settings the Owner changes (section 3.2). Currency, time zone, phone country code
-- and the legal name stay with the super admin.
create or replace function app.admin_save_company_settings(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_display text := app.admin_text(p, 'display_name');
  v_sing text := app.admin_text(p, 'customer_label_singular');
  v_plur text := app.admin_text(p, 'customer_label_plural');
  v_desk text := app.admin_text(p, 'front_desk_label');
  v_idle integer := (p ->> 'idle_sign_out_minutes')::integer;
  v_overdue integer := (p ->> 'cash_overdue_after_hours')::integer;
  v_limit numeric := (p ->> 'external_driver_cash_limit_amount')::numeric;
begin
  if not app.is_owner() then
    perform app.admin_fail('not_allowed', 'Only the Owner changes company settings.', '42501');
  end if;
  if v_display is null or char_length(v_display) not between 2 and 120 then
    perform app.admin_fail('display_name_invalid', 'Give the company display name.');
  end if;
  if v_sing is null or v_plur is null or char_length(v_sing) > 40 or char_length(v_plur) > 40 then
    perform app.admin_fail('label_invalid', 'Give the customer word, one and many, up to 40 characters.');
  end if;
  if v_desk is null or char_length(v_desk) > 40 then
    perform app.admin_fail('desk_label_invalid', 'Give the front-desk label, up to 40 characters.');
  end if;
  if coalesce(p ->> 'sign_in_method', '') not in ('password', 'password_email_otp', 'email_otp') then
    perform app.admin_fail('value_invalid', 'Choose a sign-in method.', '22023');
  end if;
  if v_idle is null or v_idle not between 5 and 480 then
    perform app.admin_fail('idle_invalid', 'Idle sign-out is 5 to 480 minutes.');
  end if;
  if v_overdue is null or v_overdue not between 1 and 72 then
    perform app.admin_fail('overdue_invalid', 'Cash is overdue after 1 to 72 hours.');
  end if;
  if v_limit is null or v_limit < 0 or v_limit > 9999999 or v_limit <> round(v_limit, 2) then
    perform app.admin_fail('limit_invalid', 'Give a cash limit of 0 or more, with at most two decimals.');
  end if;
  if coalesce(p ->> 'cancellation_control', '') not in ('any_staff_with_reason', 'needs_approval') then
    perform app.admin_fail('value_invalid', 'Choose a cancellation control.', '22023');
  end if;

  update public.tenants set display_name = v_display where id = v_tenant and display_name is distinct from v_display;
  update public.tenant_settings
  set customer_label_singular = v_sing,
      customer_label_plural = v_plur,
      front_desk_label = v_desk,
      sign_in_method = p ->> 'sign_in_method',
      is_own_password_change_allowed = coalesce((p ->> 'is_own_password_change_allowed')::boolean, false),
      idle_sign_out_minutes = v_idle,
      is_front_desk_hub_tenant_wide = coalesce((p ->> 'is_front_desk_hub_tenant_wide')::boolean, false),
      is_contact_sharing_on = coalesce((p ->> 'is_contact_sharing_on')::boolean, true),
      cash_overdue_after_hours = v_overdue,
      external_driver_cash_limit_amount = v_limit,
      cancellation_control = p ->> 'cancellation_control'
  where tenant_id = v_tenant;
  return jsonb_build_object('ok', true);
end;
$$;

-- The door. Server key only: the server passes the session id from the caller's verified sign-in
-- token and the visitor address verified from the hosting platform's own headers.
create or replace function public.admin_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v     jsonb := coalesce(p_args, '{}'::jsonb);
  v_out jsonb;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if jsonb_typeof(v) <> 'object' then
    perform app.admin_fail('value_invalid', 'Not valid.', '22023');
  end if;
  case p_action
    when 'save_staff' then v_out := app.admin_save_staff(v);
    when 'copy_role' then v_out := app.admin_copy_role(v);
    when 'save_role' then v_out := app.admin_save_role(v);
    when 'save_branch' then v_out := app.admin_save_branch(v);
    when 'save_company_settings' then v_out := app.admin_save_company_settings(v);
    else perform app.admin_fail('value_invalid', 'Unknown action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  -- A malformed id, number, date or switch from the screen is a refusal, not a server error.
  when invalid_text_representation or numeric_value_out_of_range or invalid_datetime_format
       or datetime_field_overflow then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$$;

comment on function public.admin_action(uuid, inet, text, jsonb) is
  'Server only: one staff, role, branch or company-settings change as the person of a live session, with the verified visitor address.';

-- ---------------------------------------------------------------------------
-- 5. "Account locked" opens the person's staff page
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
  if v_sp.user_id is not null then
    perform app.auth_revoke_sessions(v_sp.user_id, 'locked');
  end if;
  perform app.log_activity(v_sp.tenant_id, 'access.staff.locked', 'staff_profiles', v_sp.id, null,
                           jsonb_build_object('status', v_sp.status), jsonb_build_object('status', 'locked'));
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

-- Notices already sent keep working: they open the staff list, which now exists.

-- ---------------------------------------------------------------------------
-- 6. Reads for the screens
-- ---------------------------------------------------------------------------

-- The tenant's roles with what the screens need to know about each: whether the signed-in person
-- may give it, whether it counts as Branch Manager (for the branch's manager toggles), and how
-- many people who are not disabled have it. Only for people who manage staff (or the Owner).
create or replace function public.admin_roles_overview()
returns table (id uuid, name text, is_built_in boolean, base_key text, is_driver boolean, is_active boolean,
               copied_from_role_id uuid, is_assignable boolean, is_branch_manager boolean, staff_count integer)
language sql stable security definer
set search_path = ''
as $$
  select r.id, r.name, r.is_built_in, r.base_key, r.is_driver, r.is_active, r.copied_from_role_id,
         app.role_assignable_by_caller(r.id), app.is_branch_manager_role(r.id),
         (select count(*)::int from public.staff_profiles s where s.role_id = r.id and s.status <> 'disabled')
  from public.roles r
  where r.tenant_id = app.current_tenant_id()
    and (app.is_owner() or app.has_permission('access.manage_staff'))
  order by r.is_built_in desc, r.name
$$;

comment on function public.admin_roles_overview() is
  'Roles of the caller''s company for the staff and role screens (Owner or Manage staff only).';

-- One page of the activity log as the signed-in person (row level security decides which rows:
-- the Owner all, a branch manager their branches). Newest first; the next page starts below the
-- last row shown (time and id, so rows written in the same moment are never skipped). Dates are
-- whole days in the company's time zone.
create or replace function public.activity_log_page(
  p_staff_id uuid default null, p_record_type text default null, p_record_id uuid default null,
  p_action text default null, p_from date default null, p_to date default null,
  p_before timestamptz default null, p_before_id uuid default null, p_limit integer default 50
) returns setof public.activity_log
language sql stable security invoker
set search_path = ''
as $$
  with tz as (
    select coalesce((select ts.time_zone from public.tenant_settings ts
                     where ts.tenant_id = (select app.current_tenant_id())), 'UTC') as name
  )
  select l.*
  from public.activity_log l, tz
  where (p_staff_id is null or l.created_by = p_staff_id)
    and (p_record_type is null or l.record_type = p_record_type)
    and (p_record_id is null or l.record_id = p_record_id)
    and (p_action is null or left(l.action, char_length(p_action)) = p_action)
    and (p_from is null or l.created_at >= (p_from::timestamp at time zone tz.name))
    and (p_to is null or l.created_at < ((p_to + 1)::timestamp at time zone tz.name))
    and (p_before is null or (l.created_at, l.id) < (p_before, coalesce(p_before_id, 'ffffffff-ffff-ffff-ffff-ffffffffffff'::uuid)))
  order by l.created_at desc, l.id desc
  limit least(greatest(coalesce(p_limit, 50), 1), 200)
$$;

comment on function public.activity_log_page(uuid, text, uuid, text, date, date, timestamptz, uuid, integer) is
  'Activity log screen: one page with filters, as the signed-in person (row level security applies).';

revoke execute on function public.admin_roles_overview(),
  public.activity_log_page(uuid, text, uuid, text, date, date, timestamptz, uuid, integer)
from public, anon;
grant execute on function public.admin_roles_overview(),
  public.activity_log_page(uuid, text, uuid, text, date, date, timestamptz, uuid, integer)
to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Rights
-- ---------------------------------------------------------------------------

revoke execute on function
  app.permission_scopes(text), app.scope_covers(text, text), app.role_assignable_by_caller(uuid),
  app.is_builtin_owner_role(uuid), app.is_branch_manager_role(uuid), app.tg_staff_profiles_last_owner(), app.admin_fail(text, text, text),
  app.admin_text(jsonb, text), app.admin_uuid_list(jsonb), app.admin_point_from_link(text),
  app.admin_save_staff(jsonb), app.admin_copy_role(jsonb), app.admin_save_role(jsonb),
  app.admin_save_branch(jsonb), app.admin_save_company_settings(jsonb)
from public, anon, authenticated;
-- The staff guard runs as the signed-in person on direct writes and calls these two.
grant execute on function app.role_assignable_by_caller(uuid), app.scope_covers(text, text) to authenticated;
grant execute on all functions in schema app to service_role;

revoke execute on function public.admin_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.admin_action(uuid, inet, text, jsonb) to service_role;
