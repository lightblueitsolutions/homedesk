-- Standard 6.1 §2.3 and §3.3: an optional square logo for the company and for each location (a
-- location without its own shows the company's). Tier C (database schema, file storage), card
-- TC-P9M613-06, decisions DL-3370..3374.
--
--   * tenant_settings.logo_path and branches.logo_path: the stored file, always inside the
--     company's own folder (the row's own tenant id, and for a location its own id).
--   * Private bucket "logos": PNG, JPEG or WebP up to 512 KB. Squareness is checked by the server
--     before upload (the database cannot read pictures). Every upload is a new file name, so no
--     rule lets anyone replace or delete a stored file; the company's people may read their own
--     company's logos only.
--   * public.save_logo: the one door that points a company or location at an uploaded file, or
--     clears it. Company: the Super Admin. Location: the Super Admin or that location's manager
--     (the same people who may edit the location, app.admin_save_branch).

-- ---------------------------------------------------------------------------
-- 1. Columns
-- ---------------------------------------------------------------------------

alter table public.tenant_settings add column if not exists logo_path text;
alter table public.tenant_settings drop constraint if exists tenant_settings_logo_path_shape;
alter table public.tenant_settings add constraint tenant_settings_logo_path_shape check (
  logo_path is null
  or logo_path ~ ('^' || tenant_id::text || '/company/[A-Za-z0-9_-]{8,64}\.(png|jpg|webp)$'));
comment on column public.tenant_settings.logo_path is
  'The company''s square logo in the private "logos" bucket, or null (standard 6.1 §2.3, DL-3370).';

alter table public.branches add column if not exists logo_path text;
alter table public.branches drop constraint if exists branches_logo_path_shape;
alter table public.branches add constraint branches_logo_path_shape check (
  logo_path is null
  or logo_path ~ ('^' || tenant_id::text || '/locations/' || id::text || '/[A-Za-z0-9_-]{8,64}\.(png|jpg|webp)$'));
comment on column public.branches.logo_path is
  'The location''s own square logo in the private "logos" bucket, or null to show the company''s (standard 6.1 §3.3, DL-3370).';

-- ---------------------------------------------------------------------------
-- 2. The private bucket and its rules
-- ---------------------------------------------------------------------------

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('logos', 'logos', false, 524288, array['image/png', 'image/jpeg', 'image/webp'])
on conflict (id) do update
  set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

-- May the signed-in person change this logo? 'company', or 'location' with the location's id.
create or replace function app.logo_may_change(p_target text, p_branch_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select app.current_tenant_id() is not null and app.current_staff_id() is not null and (
    (p_target = 'company' and app.is_owner())
    or (p_target = 'location' and p_branch_id is not null
        and exists (select 1 from public.branches b
                    where b.id = p_branch_id and b.tenant_id = app.current_tenant_id())
        and (app.is_owner() or app.manages_branch(p_branch_id))))
$$;
comment on function app.logo_may_change(text, uuid) is
  'True when the signed-in person may change the company logo (Super Admin) or this location''s logo (Super Admin or its manager) (DL-3371).';

-- May the signed-in person add a file at this path? Only a new file in their own company's
-- folder, for a logo they may change.
create or replace function app.logo_may_upload(p_name text) returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant text := app.current_tenant_id()::text;
  v_parts  text[] := string_to_array(p_name, '/');
begin
  if v_tenant is null or v_parts[1] is distinct from v_tenant then
    return false;
  end if;
  if p_name ~ ('^' || v_tenant || '/company/[A-Za-z0-9_-]{8,64}\.(png|jpg|webp)$') then
    return app.logo_may_change('company', null);
  end if;
  if p_name ~ ('^' || v_tenant || '/locations/[0-9a-f-]{36}/[A-Za-z0-9_-]{8,64}\.(png|jpg|webp)$') then
    return app.logo_may_change('location', v_parts[3]::uuid);
  end if;
  return false;
end;
$$;

drop policy if exists logos_insert on storage.objects;
create policy logos_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'logos' and app.logo_may_upload(name));

drop policy if exists logos_select on storage.objects;
create policy logos_select on storage.objects for select to authenticated
  using (bucket_id = 'logos' and app.current_tenant_id() is not null
         and split_part(name, '/', 1) = app.current_tenant_id()::text);

-- ---------------------------------------------------------------------------
-- 3. The door
-- ---------------------------------------------------------------------------

-- Points the company ('company') or a location ('location', p_branch_id) at an uploaded logo, or
-- clears it (p_path null). Outcomes: ok, not_allowed, not_found (no such stored file).
create or replace function public.save_logo(p_target text, p_branch_id uuid, p_path text) returns text
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if p_target is null or p_target not in ('company', 'location')
     or not app.logo_may_change(p_target, p_branch_id) then
    return 'not_allowed';
  end if;
  -- The file must be stored, and in this logo's own folder (never another location's or company's).
  if p_path is not null and (
       p_path not like v_tenant::text || case when p_target = 'company' then '/company/%'
                                              else '/locations/' || p_branch_id::text || '/%' end
       or not exists (select 1 from storage.objects o where o.bucket_id = 'logos' and o.name = p_path)) then
    return 'not_found';
  end if;
  if p_target = 'company' then
    update public.tenant_settings set logo_path = p_path where tenant_id = v_tenant;
  else
    update public.branches set logo_path = p_path where id = p_branch_id and tenant_id = v_tenant;
  end if;
  return 'ok';
end;
$$;
comment on function public.save_logo(text, uuid, text) is
  'Standard 6.1 §2.3/§3.3: sets or clears the company''s or a location''s square logo (DL-3371).';

revoke execute on function public.save_logo(text, uuid, text) from public, anon;
grant execute on function public.save_logo(text, uuid, text) to authenticated;
revoke execute on function app.logo_may_change(text, uuid), app.logo_may_upload(text) from public, anon;
grant execute on function app.logo_may_change(text, uuid), app.logo_may_upload(text) to authenticated;
