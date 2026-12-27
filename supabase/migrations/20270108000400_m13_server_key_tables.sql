-- Standard 8.1 §1.1 and §6.7 (DL-5945): the server key opens no table. HomeDesk's server code works
-- through database functions that run with their owner's rights. The key's own rights on tables wrote
-- nothing; two reads used them (the new company page and the account script) and now go another way.
-- The rights are taken away, here and for every table that comes later. Changes no row.
--
-- Left as they are, because Supabase owns them: the file store (storage), realtime and vault.
do $$
declare
  s text;
begin
  foreach s in array array['public', 'app', 'app_auth', 'booking_private', 'field_private', 'locate_private'] loop
    execute format('revoke all on all tables in schema %I from service_role', s);
    execute format('revoke all on all sequences in schema %I from service_role', s);
  end loop;
end $$;

alter default privileges for role postgres in schema public revoke all on tables from service_role;
alter default privileges for role postgres in schema public revoke all on sequences from service_role;

-- scripts/provision-accounts.mjs read the staff table with the key. It asks here instead: one staff
-- member, or the people of the test companies. The key itself is the check.
create function public.auth_provision_staff(p_staff_id uuid default null, p_tenant_ids uuid[] default null)
returns table (id uuid, user_id uuid, username text)
language sql stable
security definer
set search_path = ''
as $$
  select sp.id, sp.user_id, sp.username from public.staff_profiles sp
  where sp.id = p_staff_id or (p_staff_id is null and sp.tenant_id = any (p_tenant_ids))
$$;
revoke all on function public.auth_provision_staff(uuid, uuid[]) from public, anon, authenticated;
grant execute on function public.auth_provision_staff(uuid, uuid[]) to service_role;
comment on function public.auth_provision_staff(uuid, uuid[]) is
  'Server key only: whom scripts/provision-accounts.mjs gives a sign-in.';
