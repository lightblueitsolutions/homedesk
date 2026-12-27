-- Who runs a location follows the person's role and locations (DL-6030, card TC-P22M13-05).
--
-- The managers of a location are people whose role is Branch Manager or a copy of it (Phase 1, section
-- 4.5). The table itself asks for that now, as the location's page does, and another role ends the entry.
-- A location that the Owner takes off a person's list ends their place as its manager. Whoever may
-- take the in-charge of a location off its list ends their place as its in-charge.
--
-- A manager's entry is switched off, never deleted, and the activity log keeps who did it.

create or replace function app.tg_staff_leaves_managers()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if not app.is_branch_manager_role(new.role_id) then
    update public.branch_managers set is_active = false
    where tenant_id = new.tenant_id and staff_id = new.id and is_active;
  end if;
  return null;
end;
$function$;
revoke all on function app.tg_staff_leaves_managers() from public, anon, authenticated;

create or replace function app.tg_staff_leaves_location()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
begin
  -- Only the Owner chooses managers; a step without a signed-in person is the system's own.
  if auth.uid() is null or coalesce(app.is_owner(), false) or coalesce(app.is_super_admin(), false) then
    update public.branch_managers set is_active = false
    where tenant_id = new.tenant_id and staff_id = new.staff_id and branch_id = new.branch_id and is_active;
  end if;
  update public.branches set in_charge_staff_id = null
  where tenant_id = new.tenant_id and id = new.branch_id and in_charge_staff_id = new.staff_id;
  return null;
end;
$function$;
revoke all on function app.tg_staff_leaves_location() from public, anon, authenticated;

-- The person's row is held while the role is read, so a change of role at the same moment waits. After the
-- write, so the row rules answer first.
create or replace function app.tg_branch_managers_role()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_role uuid;
begin
  select s.role_id into v_role from public.staff_profiles s
  where s.tenant_id = new.tenant_id and s.id = new.staff_id for share;
  if v_role is null or not app.is_branch_manager_role(v_role) then
    perform app.admin_fail('managers_invalid', 'Branch managers must have the Branch Manager role.');
  end if;
  return null;
end;
$function$;
revoke all on function app.tg_branch_managers_role() from public, anon, authenticated;

create trigger branch_managers_role
  after insert or update of is_active on public.branch_managers
  for each row when (new.is_active)
  execute function app.tg_branch_managers_role();

create trigger staff_profiles_leaves_managers
  after update of role_id on public.staff_profiles
  for each row when (old.role_id is distinct from new.role_id)
  execute function app.tg_staff_leaves_managers();

create trigger staff_branches_leaves_location
  after update of is_active on public.staff_branches
  for each row when (old.is_active and not new.is_active)
  execute function app.tg_staff_leaves_location();
