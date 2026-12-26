-- Standard 8.1 §7.3 (DL-5942): My profile shows the Organisation ID next to the User ID, because
-- support asks for both. Until now only the Super Admin could read it. It is a number to name the
-- company by; it opens nothing and is not asked at sign-in. Changes no row.
create function public.my_organisation_id() returns text
language sql stable
security definer
set search_path = ''
as $$
  select t.organisation_id from public.tenants t
  where t.id = app.current_tenant_id() and app.current_staff_id() is not null
$$;
revoke all on function public.my_organisation_id() from public, anon;
grant execute on function public.my_organisation_id() to authenticated;
comment on function public.my_organisation_id() is
  'The Organisation ID of the signed-in person''s own company, for My profile (standard 8.1 §7.3).';
