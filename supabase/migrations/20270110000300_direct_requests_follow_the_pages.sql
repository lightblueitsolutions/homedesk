-- What a page refuses, a request without the page is refused too (DL-6050, card TC-P22M13-32). No row changes.

-- Who works at which location: the staff form lets only the Owner change a person in a manager-level or higher role,
-- and nobody their own. The form has a door of its own; this is the same rule for every other way in.
create function app.tg_staff_branches_guard() returns trigger
language plpgsql set search_path to ''
as $$
begin
  if not app.is_untrusted() or app.is_super_admin() or app.is_owner() then
    return null;
  end if;
  if new.staff_id = app.current_staff_id() then
    raise exception 'You cannot change your own locations.' using errcode = '42501';
  end if;
  if not app.role_assignable_by_caller((select s.role_id from public.staff_profiles s where s.tenant_id = new.tenant_id and s.id = new.staff_id)) then
    raise exception 'Only the Owner can change the locations of a person in a manager-level or higher role.' using errcode = '42501';
  end if;
  return null;
end;
$$;
revoke all on function app.tg_staff_branches_guard() from public;
grant execute on function app.tg_staff_branches_guard() to authenticated, service_role;
-- After the row rules, so that a refusal by those keeps its own words.
create trigger staff_branches_guard after insert or update on public.staff_branches
  for each row execute function app.tg_staff_branches_guard();

-- The list of vouchers is for the people who may open a settings screen that shows it, and the code everybody can use,
-- its budget and the customers it is for come only from the vouchers page.
alter policy vouchers_select on public.vouchers using (
  (tenant_id = (select app.current_tenant_id()) and ((select app.may_setting('vouchers', 'view')) or (select app.may_setting('referrals', 'view'))))
  or (select app.is_super_admin())
  or ((select app.is_platform_support()) and (
    (tenant_id = (select app.current_tenant_id()) and ((select app.may_setting('vouchers', 'view')) or (select app.may_setting('referrals', 'view'))))
    or (select app.is_platform_support()))));
revoke select on public.vouchers from authenticated;
grant select (id, tenant_id, name, kind, audience, how_applied, is_coupon, is_active, valid_from, valid_to, workspace_ids, branch_ids,
              created_at, created_by, updated_at) on public.vouchers to authenticated;
