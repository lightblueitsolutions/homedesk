-- A staff mobile number that already signs somebody in elsewhere is refused (DL-5254, card TC-P22M4-14).
-- A mobile number can be a sign-in name (standard 6.1 section 5.3), and one that two people have signs in
-- neither. The rule sits on the table, so it holds for the staff page and for every other way a number is
-- saved: when a person is added, when their number changes and when they are re-activated. No existing row
-- changes, and a number that is not changed never stops a save.

-- It holds the number until the save is done, so two companies saving the same number at once cannot both
-- get it. The answer names nobody and no company.
create function app.mobile_signs_in_elsewhere(p_tenant uuid, p_mobile text) returns boolean
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  perform pg_advisory_xact_lock(hashtextextended('homedesk.staff_mobile:' || p_mobile, 0));
  return exists (select 1 from public.tenant_settings ts where ts.tenant_id = p_tenant and ts.is_mobile_sign_in_on)
     and exists (select 1 from public.staff_profiles s
                 join public.tenant_settings ts on ts.tenant_id = s.tenant_id and ts.is_mobile_sign_in_on
                 where s.mobile = p_mobile and s.tenant_id <> p_tenant and s.status <> 'disabled');
end;
$$;
comment on function app.mobile_signs_in_elsewhere(uuid, text) is
  'True when a mobile number cannot be used in this company, because it already signs a person in at another one.';
revoke all on function app.mobile_signs_in_elsewhere(uuid, text) from public, anon, authenticated;

create function app.tg_staff_mobile_sign_in() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if new.status = 'disabled'
     or (tg_op = 'UPDATE' and new.mobile is not distinct from old.mobile and old.status <> 'disabled') then
    return null;
  end if;
  if app.mobile_signs_in_elsewhere(new.tenant_id, new.mobile) then
    perform app.admin_fail('mobile_not_usable', 'This mobile number cannot be used for sign-in here.');
  end if;
  return null;
end;
$$;
revoke all on function app.tg_staff_mobile_sign_in() from public, anon, authenticated;

-- After the row is written: by then the number has its country code, and the row rules have already refused
-- anybody who may not save this person, so the answer about the number never reaches them.
create trigger staff_profiles_mobile_sign_in after insert or update of mobile, status on public.staff_profiles
  for each row execute function app.tg_staff_mobile_sign_in();
