-- Who runs a location follows the person's role and locations (DL-6030, card TC-P22M13-05).
--
-- The managers of a location are people whose role is Branch Manager or a copy of it (Phase 1, section
-- 4.5). The location's page asks for that when a manager is chosen. From now on the entry also ends when
-- the role changes later, and when the location is taken off the person's list on the Staff page. The
-- in-charge of a location who is taken off its list is no longer its in-charge.
--
-- The entry is switched off, never deleted, and the activity log keeps who did it. Works from the next
-- change on: this file changes no stored row.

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
  update public.branch_managers set is_active = false
  where tenant_id = new.tenant_id and staff_id = new.staff_id and branch_id = new.branch_id and is_active;
  update public.branches set in_charge_staff_id = null
  where tenant_id = new.tenant_id and id = new.branch_id and in_charge_staff_id = new.staff_id;
  return null;
end;
$function$;
revoke all on function app.tg_staff_leaves_location() from public, anon, authenticated;

create trigger staff_profiles_leaves_managers
  after update of role_id on public.staff_profiles
  for each row when (old.role_id is distinct from new.role_id)
  execute function app.tg_staff_leaves_managers();

create trigger staff_branches_leaves_location
  after update of is_active on public.staff_branches
  for each row when (old.is_active and not new.is_active)
  execute function app.tg_staff_leaves_location();
