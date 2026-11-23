-- Phase 3 step 11: field extras (Phase 3 document section 12). Decisions DL-956 to DL-965.
--
-- Step 1 (PR 57) made branch_pincodes and photo_checklist_items. This step adds their logic:
--   1. Pin code serviceability: the list a branch serves is changed only through the server-only
--      door; public.pincode_check says served / outside / no list / no pin; the first entry warns
--      and asks for a reason, kept in the activity log.
--   2. Photo checklist: items per workspace at a stage; a checklist photo is a job file
--      (attachments, purpose 'checklist_photo') for one item; every forward move of an order is
--      checked by a trigger on jobs.stage_id, so no screen or later module can step past it.
--   3. Route batching: public.route_batch_candidates lists a branch's Ready jobs with where they
--      are; the grouping itself (3 km, DL-960) is pure code on the server and is only a suggestion.
--   4. Technician card: staff_photos (one small picture per person, kept in the database, never in
--      the customer file bucket), and the public tracking page now also gives role and whether a
--      picture exists (DL-963). The picture itself is fetched through its own link-checked function.
--
-- Not changed here on purpose: public.job_completion_blockers (other threads redefine it); the phone
-- reads public.job_checklist instead.

-- ---------------------------------------------------------------------------
-- 1. Helpers
-- ---------------------------------------------------------------------------

-- Pin codes are compared without spaces or dashes, in upper case ("682 001" is "682001").
create or replace function app.pincode_norm(p_value text) returns text
language sql immutable
set search_path = ''
as $$
  select nullif(upper(regexp_replace(coalesce(p_value, ''), '[\s-]+', '', 'g')), '')
$$;

-- served | outside | no_list (the branch lists none: no check) | no_pin (nothing to check).
-- Runs as the caller (row level security): a branch the person cannot see has no visible list.
create or replace function public.pincode_check(p_branch_id uuid, p_pin text) returns text
language plpgsql stable
set search_path = ''
as $$
declare
  v_pin text := app.pincode_norm(p_pin);
begin
  if not exists (select 1 from public.branch_pincodes b where b.branch_id = p_branch_id) then
    return 'no_list';
  end if;
  if v_pin is null then
    return 'no_pin';
  end if;
  return case when exists (select 1 from public.branch_pincodes b where b.branch_id = p_branch_id and b.pin_code = v_pin)
              then 'served' else 'outside' end;
end;
$$;

comment on function public.pincode_check(uuid, text) is
  'served, outside, no_list (the branch lists no pin codes) or no_pin. Runs as the caller.';

-- ---------------------------------------------------------------------------
-- 2. Checklist photos are job files
-- ---------------------------------------------------------------------------

alter table public.attachments add column checklist_item_id uuid;
alter table public.attachments
  add constraint attachments_checklist_item_fkey foreign key (tenant_id, checklist_item_id)
  references public.photo_checklist_items (tenant_id, id) on delete restrict;
create index attachments_checklist_item_idx on public.attachments (tenant_id, checklist_item_id)
  where checklist_item_id is not null;

alter table public.attachments drop constraint attachments_purpose_check;
alter table public.attachments
  add constraint attachments_purpose_check
  check (purpose in ('customer_photo', 'job_photo', 'verification_photo', 'proof_of_delivery', 'order_upload',
                     'checklist_photo'));
alter table public.attachments
  add constraint attachments_checklist_link_check
  check ((purpose = 'checklist_photo') = (checklist_item_id is not null));

comment on column public.attachments.checklist_item_id is
  'The photo checklist item a checklist photo answers (purpose checklist_photo only).';

-- A signed-in user's own statement can never change a checklist photo: add and remove go through
-- the door, which keeps the rules.
create or replace function app.tg_attachments_checklist_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if app.is_untrusted() and (old.purpose = 'checklist_photo' or new.purpose = 'checklist_photo') then
    raise exception 'Checklist photos are changed from the order screen.' using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger attachments_checklist_guard before update on public.attachments
  for each row execute function app.tg_attachments_checklist_guard();

-- A photo counts only when storage really holds it at the recorded size.
create or replace function app.checklist_item_done(p_tenant_id uuid, p_job_id uuid, p_item_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (select 1 from public.attachments a
                 where a.tenant_id = p_tenant_id and a.job_id = p_job_id and a.checklist_item_id = p_item_id
                   and a.purpose = 'checklist_photo' and a.deleted_at is null and a.erased_at is null
                   and app.order_upload_is_stored(a.storage_path, a.size_bytes))
$$;

-- An item added after an order had already reached (or passed) the item's stage never applies to
-- that order: it could no longer be a real "before" photo (review S3, DL-958).
create or replace function app.checklist_applies(p_tenant_id uuid, p_job_id uuid, p_item_created timestamptz, p_item_sort integer)
returns boolean
language sql stable security definer
set search_path = ''
as $$
  select not exists (
    select 1 from public.job_stage_history h
    join public.workspace_stages hs on hs.tenant_id = h.tenant_id and hs.id = h.to_stage_id
    where h.tenant_id = p_tenant_id and h.job_id = p_job_id and h.created_at < p_item_created
      and h.event in ('entered', 'confirmed', 'moved', 'verification_approved')
      and hs.sort_order >= p_item_sort)
$$;

-- Items still without a photo that an order must have before it reaches a stage (every active item
-- of its workspace whose stage is that stage or earlier). Labels, in the company's order.
create or replace function app.checklist_missing(p_job public.jobs, p_to_sort integer) returns text[]
language sql stable security definer
set search_path = ''
as $$
  select coalesce(array_agg(i.label order by i.sort_order, i.created_at), '{}')
  from public.photo_checklist_items i
  join public.workspace_stages s on s.tenant_id = i.tenant_id and s.id = i.stage_id
  where i.tenant_id = p_job.tenant_id and i.workspace_id = p_job.workspace_id and i.is_active
    and s.sort_order <= p_to_sort
    and app.checklist_applies(i.tenant_id, p_job.id, i.created_at, s.sort_order)
    and not app.checklist_item_done(i.tenant_id, p_job.id, i.id)
$$;

-- Every forward move of an order (any screen, any module, any role) is checked here, with the same
-- skips as the order upload rule: moves to New, On hold and Cancelled, and moves back, never block;
-- a move out of On hold counts as forward.
create or replace function app.tg_jobs_checklist_required() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_to      public.workspace_stages;
  v_from    public.workspace_stages;
  v_missing text[];
begin
  if new.stage_id is null or new.stage_id is not distinct from old.stage_id then
    return new;
  end if;
  select * into v_to from public.workspace_stages s where s.tenant_id = new.tenant_id and s.id = new.stage_id;
  if v_to.tag in ('cancelled', 'on_hold', 'new') then
    return new;
  end if;
  select * into v_from from public.workspace_stages s where s.tenant_id = old.tenant_id and s.id = old.stage_id;
  if v_from.id is not null and v_from.tag <> 'on_hold' and v_to.sort_order <= v_from.sort_order then
    return new;
  end if;
  v_missing := app.checklist_missing(new, v_to.sort_order);
  if cardinality(v_missing) > 0 then
    raise exception 'Take the required photos first: %.', array_to_string(v_missing, ', ')
      using errcode = '23514', hint = 'checklist_needed';
  end if;
  return new;
end;
$$;

create trigger jobs_checklist_required before update of stage_id on public.jobs
  for each row execute function app.tg_jobs_checklist_required();

-- Items: only a stage that is a working stage of the same workspace, not hidden.
create or replace function app.tg_photo_checklist_items_guard() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_stage public.workspace_stages;
begin
  select * into v_stage from public.workspace_stages s where s.tenant_id = new.tenant_id and s.id = new.stage_id;
  if v_stage.id is null or v_stage.workspace_id <> new.workspace_id or v_stage.is_hidden
     or v_stage.tag in ('new', 'verification', 'on_hold', 'cancelled') then
    raise exception 'Choose a working stage of this workspace.' using errcode = '23514', hint = 'checklist_stage_invalid';
  end if;
  if tg_op = 'UPDATE' and new.workspace_id is distinct from old.workspace_id then
    raise exception 'A checklist item stays with its workspace.' using errcode = '42501';
  end if;
  new.label := btrim(new.label);
  return new;
end;
$$;

create trigger photo_checklist_items_guard before insert or update on public.photo_checklist_items
  for each row execute function app.tg_photo_checklist_items_guard();

-- ---------------------------------------------------------------------------
-- 3. Staff photos (the technician card)
-- ---------------------------------------------------------------------------

create table public.staff_photos (
  id          uuid primary key default gen_random_uuid(),
  tenant_id   uuid not null references public.tenants (id) on delete restrict,
  staff_id    uuid not null,
  mime_type   text not null check (mime_type in ('image/jpeg', 'image/webp')),
  image       bytea not null check (octet_length(image) between 100 and 102400),
  created_at  timestamptz not null default now(),
  created_by  uuid,
  updated_at  timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, staff_id),
  foreign key (tenant_id, staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index staff_photos_created_by_idx on public.staff_photos (tenant_id, created_by);

comment on table public.staff_photos is
  'One small picture per staff member (at most 100 KB, resized on the phone), kept here and not in the file '
  'bucket. Shown on the customer tracking page only when the company shows driver details.';

create trigger staff_photos_row_defaults before insert or update on public.staff_photos
  for each row execute function app.tg_row_defaults();
create trigger staff_photos_activity after insert or update on public.staff_photos
  for each row execute function app.tg_activity_log('access.staff_photo', 'image');

alter table public.staff_photos enable row level security;
revoke all on public.staff_photos from anon, authenticated, public;
-- The picture itself is never selectable by a statement: it is read through public.staff_photo.
grant select (id, tenant_id, staff_id, mime_type, created_at, updated_at) on public.staff_photos to authenticated;
grant all on public.staff_photos to service_role;

create policy staff_photos_select on public.staff_photos for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and app.can_see_staff(staff_id)) or (select app.is_super_admin()));

-- A staff picture for the signed-in person's own company (the staff screens).
create or replace function public.staff_photo(p_staff_id uuid) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object('mime_type', p.mime_type, 'data', encode(p.image, 'base64'))
  from public.staff_photos p
  where p.staff_id = p_staff_id and p.tenant_id = app.current_tenant_id() and app.can_see_staff(p_staff_id)
$$;

-- ---------------------------------------------------------------------------
-- 4. The public tracking page: technician card
-- ---------------------------------------------------------------------------

-- Same as before (field review fixes), plus the person's role and whether a picture exists.
create or replace function public.tracking_page(p_token text, p_ip inet default null, p_count_map boolean default false)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_link    public.tracking_links;
  v_job     public.jobs;
  v_branch  public.branches;
  v_addr    public.customer_addresses;
  v_tag     text;
  v_person  uuid;
  v_sharing boolean;
  v_point   public.location_points;
  v_others  integer;
  v_vehicle text;
  v_live    boolean := false;
  v_ip      inet := case when p_ip is null then null
                         when family(p_ip) = 6 then network(set_masklen(p_ip, 64))::inet
                         else host(p_ip)::inet end;
begin
  if v_ip is not null and (select count(*) from field_private.tracking_misses m
      where m.ip_address = v_ip and m.missed_at > now() - interval '15 minutes') >= 30 then
    return jsonb_build_object('state', 'not_found');
  end if;
  if p_token is null or p_token !~ '^[A-Za-z0-9_-]{22,64}$' then
    if v_ip is not null then insert into field_private.tracking_misses (ip_address) values (v_ip); end if;
    return jsonb_build_object('state', 'not_found');
  end if;
  select * into v_link from public.tracking_links l where l.token_hash = extensions.digest(p_token, 'sha256');
  if v_link.id is null then
    if v_ip is not null then insert into field_private.tracking_misses (ip_address) values (v_ip); end if;
    return jsonb_build_object('state', 'not_found');
  end if;
  if v_link.revoked_at is not null or v_link.expires_at <= now() then
    return jsonb_build_object('state', 'not_found');
  end if;

  select * into v_job from public.jobs j where j.tenant_id = v_link.tenant_id and j.id = v_link.job_id;
  select * into v_branch from public.branches b where b.tenant_id = v_job.tenant_id and b.id = v_job.branch_id;
  if v_job.cancelled_at is not null then
    return jsonb_build_object('state', 'cancelled', 'branch', v_branch.trade_name);
  end if;
  if v_job.completed_at is not null then
    return jsonb_build_object('state', 'completed', 'branch', v_branch.trade_name);
  end if;
  v_person := app.field_tracked_staff(v_job);
  v_tag := app.field_stage_tag(v_job);
  if v_person is null or v_tag not in ('dispatched', 'in_progress')
     or (v_tag = 'in_progress' and v_job.started_at < now() - interval '12 hours') then
    return jsonb_build_object('state', 'unavailable', 'branch', v_branch.trade_name);
  end if;

  select ts.is_contact_sharing_on into v_sharing from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id;
  select * into v_addr from public.customer_addresses a where a.tenant_id = v_job.tenant_id and a.id = v_job.address_id and a.erased_at is null;

  v_live := v_tag = 'in_progress' and v_job.cancel_requested_at is null
            and app.field_current_job(v_job.tenant_id, v_person) = v_job.id;
  if v_live then
    select * into v_point from public.location_points p
    where p.tenant_id = v_job.tenant_id and p.job_id = v_job.id and p.is_latest and p.staff_id = v_person;
    if p_count_map then
      perform app.field_count_map(v_job.tenant_id, 'tracking_page');
    end if;
  else
    select count(*) into v_others from public.jobs o
    join public.workspace_stages os on os.tenant_id = o.tenant_id and os.id = o.stage_id and os.tag = 'in_progress'
    where o.tenant_id = v_job.tenant_id and o.id <> v_job.id and o.completed_at is null and o.cancelled_at is null
      and app.field_tracked_staff(o) = v_person;
  end if;
  if v_sharing and v_job.vehicle_id is not null then
    select v.vehicle_number into v_vehicle from public.vehicles v where v.tenant_id = v_job.tenant_id and v.id = v_job.vehicle_id;
  end if;

  return jsonb_build_object(
    'state', case when v_live then 'live' else 'waiting' end,
    'branch', v_branch.trade_name,
    'job_number', v_job.job_number,
    'address', case when v_addr.id is not null then concat_ws(', ', v_addr.address_text, v_addr.landmark) end,
    'destination', case when v_live and v_addr.latitude is not null
                        then jsonb_build_object('latitude', v_addr.latitude, 'longitude', v_addr.longitude) end,
    'point', case when v_point.id is not null
                  then jsonb_build_object('latitude', v_point.latitude, 'longitude', v_point.longitude,
                                          'recorded_at', v_point.recorded_at,
                                          'is_stale', v_point.recorded_at < now() - interval '10 minutes') end,
    'others', coalesce(v_others, 0),
    'driver', case when v_sharing then
      (select jsonb_build_object('name', sp.full_name, 'phone', sp.mobile, 'vehicle_number', v_vehicle,
                                 'role', r.name,
                                 'has_photo', exists (select 1 from public.staff_photos ph
                                                      where ph.tenant_id = sp.tenant_id and ph.staff_id = sp.id))
       from public.staff_profiles sp join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id
       where sp.tenant_id = v_job.tenant_id and sp.id = v_person) end
  );
end;
$$;

-- The technician's picture for a live tracking link: the same checks as the page (code, state, the
-- company showing driver details), and nothing else is returned. Never counts misses (the page does).
create or replace function public.tracking_staff_photo(p_token text) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_link    public.tracking_links;
  v_job     public.jobs;
  v_person  uuid;
  v_tag     text;
  v_sharing boolean;
begin
  if p_token is null or p_token !~ '^[A-Za-z0-9_-]{22,64}$' then
    return null;
  end if;
  select * into v_link from public.tracking_links l where l.token_hash = extensions.digest(p_token, 'sha256');
  if v_link.id is null or v_link.revoked_at is not null or v_link.expires_at <= now() then
    return null;
  end if;
  select * into v_job from public.jobs j where j.tenant_id = v_link.tenant_id and j.id = v_link.job_id;
  if v_job.id is null or v_job.cancelled_at is not null or v_job.completed_at is not null then
    return null;
  end if;
  v_person := app.field_tracked_staff(v_job);
  v_tag := app.field_stage_tag(v_job);
  if v_person is null or v_tag not in ('dispatched', 'in_progress')
     or (v_tag = 'in_progress' and v_job.started_at < now() - interval '12 hours') then
    return null;
  end if;
  select ts.is_contact_sharing_on into v_sharing from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id;
  if not coalesce(v_sharing, false) then
    return null;
  end if;
  return (select jsonb_build_object('mime_type', p.mime_type, 'data', encode(p.image, 'base64'))
          from public.staff_photos p where p.tenant_id = v_job.tenant_id and p.staff_id = v_person);
end;
$$;

comment on function public.tracking_staff_photo(text) is
  'Server only: the picture of the person on a live tracking link, when the company shows driver details.';

-- ---------------------------------------------------------------------------
-- 5. Checklist reads and route batching reads
-- ---------------------------------------------------------------------------

-- An order's checklist: each item with its photos, and what is still missing. Null when the person
-- cannot see the order. No links: the server signs them.
create or replace function public.job_checklist(p_job_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_job   public.jobs;
  v_me    uuid := app.current_staff_id();
  v_open  boolean;
  v_items jsonb;
begin
  select * into v_job from public.jobs j where j.id = p_job_id and j.tenant_id = app.current_tenant_id();
  if v_job.id is null or not app.can_see_job(v_job.branch_id, v_job.id) then
    return null;
  end if;
  v_open := v_job.cancelled_at is null and app.jobs_can_edit(v_job);
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', i.id, 'label', i.label, 'stage', s.name,
           'is_done', app.checklist_item_done(i.tenant_id, v_job.id, i.id),
           'photos', coalesce((
             select jsonb_agg(jsonb_build_object(
                      'id', a.id, 'storage_path', a.storage_path, 'file_name', a.file_name, 'at', a.created_at,
                      'is_stored', app.order_upload_is_stored(a.storage_path, a.size_bytes),
                      'can_remove', v_open and ((a.created_by = v_me and v_job.completed_at is null)
                                                or app.is_owner() or app.manages_branch(v_job.branch_id)))
                    order by a.created_at)
             from public.attachments a
             where a.tenant_id = i.tenant_id and a.job_id = v_job.id and a.checklist_item_id = i.id
               and a.deleted_at is null and a.erased_at is null), '[]'::jsonb))
         order by i.sort_order, i.created_at), '[]'::jsonb)
  into v_items
  from public.photo_checklist_items i
  join public.workspace_stages s on s.tenant_id = i.tenant_id and s.id = i.stage_id
  where i.tenant_id = v_job.tenant_id and i.workspace_id = v_job.workspace_id and i.is_active
    and (app.checklist_applies(i.tenant_id, v_job.id, i.created_at, s.sort_order)
         or app.checklist_item_done(i.tenant_id, v_job.id, i.id));
  return jsonb_build_object(
    'can_add', v_open,
    'items', v_items,
    'missing', (select count(*) from jsonb_array_elements(v_items) x where not (x ->> 'is_done')::boolean));
end;
$$;

comment on function public.job_checklist(uuid) is
  'The photo checklist of an order: items, their photos (no links), what is missing and whether the person may add.';

-- The branch's Ready jobs with where they are, for the route batching suggestion. Runs as the
-- caller (row level security), only for people who may dispatch, at most 200 jobs, oldest first.
-- Coordinates come from the address, else from the centre of its pin code.
create or replace function public.route_batch_candidates(p_branch_id uuid) returns jsonb
language plpgsql stable
set search_path = ''
as $$
begin
  if not app.has_permission('jobs.dispatch') or not app.can_see_branch(p_branch_id) then
    return null;
  end if;
  return coalesce((
    select jsonb_agg(x order by x.created_at) from (
      select j.id, j.job_number, j.created_at, w.display_name as workspace_name, j.requested_window,
             concat_ws(', ', a.address_text, a.landmark) as address, a.pin_code,
             coalesce(a.latitude, pc.latitude) as latitude, coalesce(a.longitude, pc.longitude) as longitude
      from public.jobs j
      join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id and s.tag = 'ready'
      join public.workspaces w on w.tenant_id = j.tenant_id and w.id = j.workspace_id
      left join public.customer_addresses a on a.tenant_id = j.tenant_id and a.id = j.address_id and a.erased_at is null
      left join public.pincode_centres pc on pc.pin_code = a.pin_code
      where j.branch_id = p_branch_id and j.completed_at is null and j.cancelled_at is null
      order by j.created_at
      limit 200) x), '[]'::jsonb);
end;
$$;

comment on function public.route_batch_candidates(uuid) is
  'Ready jobs of a branch with address, pin code and coordinates, for people who may dispatch. Runs as the caller.';

-- ---------------------------------------------------------------------------
-- 6. Door actions
-- ---------------------------------------------------------------------------

-- save_pincodes: args branch_id, codes (the whole list; an empty list means no check). Owner or the
-- branch's manager. Up to 300 codes; each 3 to 10 letters, digits, spaces or dashes.
create or replace function app.field_extras_save_pincodes(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_branch  uuid := nullif(p ->> 'branch_id', '')::uuid;
  v_tenant  uuid := app.current_tenant_id();
  v_codes   text[];
  v_removed text[];
  v_added   integer;
begin
  if v_branch is null
     or not exists (select 1 from public.branches b where b.id = v_branch and b.tenant_id = v_tenant)
     or not (app.is_owner() or app.manages_branch(v_branch)) then
    perform app.admin_fail('not_allowed', 'You cannot change the pin codes of this branch.', '42501');
  end if;
  if jsonb_typeof(p -> 'codes') <> 'array' or jsonb_array_length(p -> 'codes') > 300 then
    perform app.admin_fail('pincodes_invalid', 'Give up to 300 pin codes.');
  end if;
  select coalesce(array_agg(distinct c), '{}') into v_codes
  from (select app.pincode_norm(x) as c from jsonb_array_elements_text(p -> 'codes') x) q
  where c is not null;
  if exists (select 1 from unnest(v_codes) c where c !~ '^[0-9A-Z]{3,10}$') then
    perform app.admin_fail('pincodes_invalid', 'A pin code is 3 to 10 letters or digits.');
  end if;
  select coalesce(array_agg(b.pin_code), '{}') into v_removed
  from public.branch_pincodes b where b.tenant_id = v_tenant and b.branch_id = v_branch and not (b.pin_code = any (v_codes));
  if cardinality(v_removed) > 0 then
    perform app.log_activity(v_tenant, 'access.branch_pincode.removed', 'branches', v_branch, v_branch,
                             jsonb_build_object('pin_codes', to_jsonb(v_removed)), null);
    delete from public.branch_pincodes b
    where b.tenant_id = v_tenant and b.branch_id = v_branch and b.pin_code = any (v_removed);
  end if;
  insert into public.branch_pincodes (tenant_id, branch_id, pin_code, created_by)
  select v_tenant, v_branch, c, app.current_staff_id() from unnest(v_codes) c
  on conflict (tenant_id, branch_id, pin_code) do nothing;
  get diagnostics v_added = row_count;
  return jsonb_build_object('added', v_added, 'removed', cardinality(v_removed), 'total', cardinality(v_codes));
end;
$$;

-- log_outside_area: args job_ids, pin_code, reason. The orders must be ones the person can see,
-- made in the last 10 minutes at a branch that lists pin codes, and the pin code must be outside
-- that list; the reason is kept in each order's history.
create or replace function app.field_extras_log_outside(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_ids    uuid[] := app.admin_uuid_list(p -> 'job_ids');
  v_reason text := app.admin_text(p, 'reason');
  v_pin    text := app.pincode_norm(p ->> 'pin_code');
  v_job    public.jobs;
  v_n      integer := 0;
begin
  if v_reason is null or char_length(v_reason) > 300 then
    perform app.admin_fail('reason_required', 'Say why this order is taken outside the area.');
  end if;
  if cardinality(v_ids) = 0 or cardinality(v_ids) > 10 or v_pin is null then
    perform app.admin_fail('value_invalid', 'Not valid.', '22023');
  end if;
  for v_job in select j.* from public.jobs j
               where j.id = any (v_ids) and j.tenant_id = app.current_tenant_id()
                 and j.created_at > now() - interval '10 minutes'
                 and app.can_see_job(j.branch_id, j.id)
  loop
    if public.pincode_check(v_job.branch_id, v_pin) = 'outside' then
      perform app.log_activity(v_job.tenant_id, 'jobs.service_area.outside', 'jobs', v_job.id, v_job.branch_id,
                               null, jsonb_build_object('pin_code', v_pin, 'reason', v_reason));
      v_n := v_n + 1;
    end if;
  end loop;
  return jsonb_build_object('logged', v_n);
end;
$$;

-- Every order made outside a branch's pin code list leaves a history entry at once, even when the
-- browser never sends the reason (review S2). The reason, when given, is added by log_outside_area.
create or replace function app.tg_jobs_outside_area() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_pin text;
begin
  select a.pin_code into v_pin from public.customer_addresses a
  where a.tenant_id = new.tenant_id and a.id = new.address_id and a.erased_at is null;
  if v_pin is not null
     and exists (select 1 from public.branch_pincodes b where b.tenant_id = new.tenant_id and b.branch_id = new.branch_id)
     and not exists (select 1 from public.branch_pincodes b
                     where b.tenant_id = new.tenant_id and b.branch_id = new.branch_id and b.pin_code = app.pincode_norm(v_pin)) then
    perform app.log_activity(new.tenant_id, 'jobs.service_area.outside', 'jobs', new.id, new.branch_id,
                             null, jsonb_build_object('pin_code', app.pincode_norm(v_pin), 'reason', 'No reason given'));
  end if;
  return new;
end;
$$;

create trigger jobs_outside_area after insert on public.jobs
  for each row execute function app.tg_jobs_outside_area();

-- checklist_save: args id (to change one), workspace_id, label, stage_id, sort_order, is_active.
-- "Manage settings". An item is never deleted: switch it off. At most 12 active per workspace.
create or replace function app.field_extras_checklist_save(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_id     uuid := nullif(p ->> 'id', '')::uuid;
  v_ws     uuid := nullif(p ->> 'workspace_id', '')::uuid;
  v_label  text := app.admin_text(p, 'label');
  v_stage  uuid := nullif(p ->> 'stage_id', '')::uuid;
  v_sort   smallint := coalesce(nullif(p ->> 'sort_order', '')::smallint, 0);
  v_active boolean := coalesce((p ->> 'is_active')::boolean, true);
  v_row    public.photo_checklist_items;
begin
  if not app.has_permission('access.manage_settings') then
    perform app.admin_fail('not_allowed', 'You cannot change the photo checklist.', '42501');
  end if;
  if v_label is null or char_length(v_label) > 60 then
    perform app.admin_fail('label_invalid', 'Give the photo a name of up to 60 letters.');
  end if;
  if v_id is null then
    if v_ws is null or not exists (select 1 from public.workspaces w where w.id = v_ws and w.tenant_id = v_tenant) then
      perform app.admin_fail('value_invalid', 'Choose a workspace.', '22023');
    end if;
    if v_active and (select count(*) from public.photo_checklist_items i
                     where i.tenant_id = v_tenant and i.workspace_id = v_ws and i.is_active) >= 12 then
      perform app.admin_fail('checklist_full', 'A workspace can ask for up to 12 photos.');
    end if;
    insert into public.photo_checklist_items (tenant_id, workspace_id, label, stage_id, sort_order, is_active, created_by)
    values (v_tenant, v_ws, v_label, v_stage, v_sort, v_active, app.current_staff_id())
    returning * into v_row;
  else
    select * into v_row from public.photo_checklist_items i where i.id = v_id and i.tenant_id = v_tenant for update;
    if v_row.id is null then
      perform app.admin_fail('not_found', 'This photo is not on the list.', 'P0002');
    end if;
    if v_active and not v_row.is_active and (select count(*) from public.photo_checklist_items i
        where i.tenant_id = v_tenant and i.workspace_id = v_row.workspace_id and i.is_active) >= 12 then
      perform app.admin_fail('checklist_full', 'A workspace can ask for up to 12 photos.');
    end if;
    update public.photo_checklist_items
    set label = v_label, stage_id = v_stage, sort_order = v_sort, is_active = v_active
    where id = v_row.id returning * into v_row;
  end if;
  return jsonb_build_object('id', v_row.id);
end;
$$;

-- checklist_photo_add: records a checklist photo before its file is sent (record first, then
-- upload, as for every job file). Up to 3 photos per item per order. Same people as order uploads.
create or replace function app.field_extras_checklist_photo_add(p jsonb) returns uuid
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_job    public.jobs;
  v_item   public.photo_checklist_items;
  v_path   text := p ->> 'storage_path';
  v_mime   text := p ->> 'mime_type';
  v_size   integer := (p ->> 'size_bytes')::integer;
  v_prefix text;
  v_id     uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load(nullif(p ->> 'job_id', '')::uuid);
  if v_job.cancelled_at is not null then
    perform app.jobs_fail('job_ended', 'This order is cancelled.');
  end if;
  if not app.jobs_can_edit(v_job) then
    perform app.jobs_fail('not_allowed', 'You cannot add photos to this order.', '42501');
  end if;
  select * into v_item from public.photo_checklist_items i
  where i.id = nullif(p ->> 'item_id', '')::uuid and i.tenant_id = v_job.tenant_id
    and i.workspace_id = v_job.workspace_id and i.is_active;
  if v_item.id is null then
    perform app.jobs_fail('not_found', 'This photo is not on the checklist.', 'P0002');
  end if;
  if v_mime not in ('image/jpeg', 'image/png', 'image/webp', 'image/heic') then
    perform app.jobs_fail('file_type_invalid', 'This type of file is not accepted here.');
  end if;
  if v_size is null or v_size < 1 or v_size > 5242880 then
    perform app.jobs_fail('file_too_big', 'A file can be up to 5 MB.');
  end if;
  if (select count(*) from public.attachments a
      where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.checklist_item_id = v_item.id
        and a.deleted_at is null and a.erased_at is null) >= 3 then
    perform app.jobs_fail('upload_limit', 'This photo already has the most files allowed.');
  end if;
  v_prefix := v_job.tenant_id::text || '/customers/' || v_job.customer_id::text || '/jobs/' || v_job.id::text || '/';
  if v_path is null
     or v_path !~ ('^' || v_prefix
                   || '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp|heic)$') then
    perform app.jobs_fail('path_invalid', 'The file is not in this order''s folder.', '42501');
  end if;
  insert into public.attachments (tenant_id, customer_id, job_id, purpose, checklist_item_id, storage_path, file_name,
                                  mime_type, size_bytes, created_by)
  values (v_job.tenant_id, v_job.customer_id, v_job.id, 'checklist_photo', v_item.id, v_path,
          left(coalesce(nullif(btrim(p ->> 'file_name'), ''), 'photo'), 200), v_mime, v_size, v_caller.staff_id)
  returning id into v_id;
  return v_id;
end;
$$;

-- checklist_photo_remove: args attachment_id, reason. To the recycle bin. The person who added it
-- while the order is open, the branch manager or the Owner. A photo whose upload never finished is
-- removed by whoever started it. The last stored photo of an item stays once the order has reached
-- that item's stage.
create or replace function app.field_extras_checklist_photo_remove(p jsonb) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_file   public.attachments;
  v_job    public.jobs;
  v_item   public.photo_checklist_items;
  v_stored boolean;
  v_at     integer;
  v_need   integer;
  v_reason text := app.admin_text(p, 'reason');
begin
  select * into v_caller from app.jobs_caller();
  select * into v_file from public.attachments a
  where a.id = nullif(p ->> 'attachment_id', '')::uuid and a.tenant_id = v_caller.tenant_id
    and a.purpose = 'checklist_photo' for update;
  if v_file.id is null then
    perform app.jobs_fail('not_found', 'File not found.', 'P0002');
  end if;
  v_job := app.jobs_load(v_file.job_id);
  if v_file.deleted_at is not null or v_file.erased_at is not null then
    perform app.jobs_fail('already_removed', 'This file is already removed.');
  end if;
  if v_reason is null or char_length(v_reason) > 300 then
    perform app.jobs_fail('reason_required', 'Say why the file is removed.');
  end if;
  v_stored := app.order_upload_is_stored(v_file.storage_path, v_file.size_bytes);
  if not v_stored and v_file.created_by = v_caller.staff_id then
    null;
  elsif not ((v_file.created_by = v_caller.staff_id and v_job.completed_at is null and v_job.cancelled_at is null
              and app.jobs_can_edit(v_job))
             or ((app.is_owner() or app.manages_branch(v_job.branch_id)) and app.jobs_can_edit(v_job))) then
    perform app.jobs_fail('not_allowed', 'Only the person who added it, the branch manager or the Owner can remove this photo.', '42501');
  end if;
  if v_stored then
    select * into v_item from public.photo_checklist_items i where i.tenant_id = v_file.tenant_id and i.id = v_file.checklist_item_id;
    select s.sort_order into v_at from public.workspace_stages s where s.tenant_id = v_job.tenant_id and s.id = v_job.stage_id;
    select s.sort_order into v_need from public.workspace_stages s where s.tenant_id = v_item.tenant_id and s.id = v_item.stage_id;
    if v_item.is_active and (v_job.completed_at is not null or coalesce(v_at, -1) >= v_need)
       and (select count(*) from public.attachments a
            where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.checklist_item_id = v_item.id
              and a.deleted_at is null and a.erased_at is null
              and app.order_upload_is_stored(a.storage_path, a.size_bytes)) <= 1 then
      perform app.jobs_fail('checklist_last_needed', 'This order needs this photo. Take the new one first, then remove this one.');
    end if;
  end if;
  update public.attachments
  set deleted_at = now(), deleted_by = v_caller.staff_id, delete_reason = v_reason
  where id = v_file.id;
end;
$$;

-- staff_photo_set: args staff_id (default: the person), mime_type, data (base64 of a small JPEG or
-- WebP, at most 100 KB). The person's own, or the Owner, or someone who manages staff for a person
-- who is not a manager.
create or replace function app.field_extras_staff_photo_set(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_me     uuid := app.current_staff_id();
  v_staff  uuid := coalesce(nullif(p ->> 'staff_id', '')::uuid, v_me);
  v_mime   text := p ->> 'mime_type';
  v_data   text := p ->> 'data';
  v_bytes  bytea;
  v_role   uuid;
begin
  select sp.role_id into v_role from public.staff_profiles sp where sp.id = v_staff and sp.tenant_id = v_tenant;
  if v_role is null then
    perform app.admin_fail('not_allowed', 'You cannot change this picture.', '42501');
  end if;
  if not (v_staff = v_me or app.is_owner()
          or (app.has_permission('access.manage_staff') and app.can_see_staff(v_staff) and not app.is_elevated_role(v_role))) then
    perform app.admin_fail('not_allowed', 'You cannot change this picture.', '42501');
  end if;
  if v_mime not in ('image/jpeg', 'image/webp') or v_data is null or v_data !~ '^[A-Za-z0-9+/]+={0,2}$'
     or char_length(v_data) > 140000 then
    perform app.admin_fail('photo_invalid', 'Choose a small JPEG or WebP picture.');
  end if;
  v_bytes := decode(v_data, 'base64');
  if octet_length(v_bytes) not between 100 and 102400
     or not (case v_mime
               when 'image/jpeg' then substring(v_bytes from 1 for 3) = '\xffd8ff'::bytea
               else substring(v_bytes from 1 for 4) = 'RIFF'::bytea and substring(v_bytes from 9 for 4) = 'WEBP'::bytea
             end) then
    perform app.admin_fail('photo_invalid', 'Choose a small JPEG or WebP picture.');
  end if;
  insert into public.staff_photos (tenant_id, staff_id, mime_type, image, created_by)
  values (v_tenant, v_staff, v_mime, v_bytes, v_me)
  on conflict (tenant_id, staff_id) do update set mime_type = excluded.mime_type, image = excluded.image;
  return jsonb_build_object('staff_id', v_staff);
end;
$$;

create or replace function app.field_extras_staff_photo_remove(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_me     uuid := app.current_staff_id();
  v_staff  uuid := coalesce(nullif(p ->> 'staff_id', '')::uuid, v_me);
  v_role   uuid;
  v_row    public.staff_photos;
begin
  select sp.role_id into v_role from public.staff_profiles sp where sp.id = v_staff and sp.tenant_id = v_tenant;
  if v_role is null
     or not (v_staff = v_me or app.is_owner()
             or (app.has_permission('access.manage_staff') and app.can_see_staff(v_staff) and not app.is_elevated_role(v_role))) then
    perform app.admin_fail('not_allowed', 'You cannot change this picture.', '42501');
  end if;
  select * into v_row from public.staff_photos ph where ph.tenant_id = v_tenant and ph.staff_id = v_staff for update;
  if v_row.id is not null then
    perform app.log_activity(v_tenant, 'access.staff_photo.removed', 'staff_photos', v_row.id, null,
                             jsonb_build_object('staff_id', v_staff), null);
    delete from public.staff_photos where id = v_row.id;
  end if;
  return jsonb_build_object('staff_id', v_staff);
end;
$$;

-- The door. Server key only: acts as the person's live session and records the verified visitor
-- address, like every other door.
create or replace function public.field_extras_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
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
    when 'save_pincodes' then v_out := app.field_extras_save_pincodes(v);
    when 'log_outside_area' then v_out := app.field_extras_log_outside(v);
    when 'checklist_save' then v_out := app.field_extras_checklist_save(v);
    when 'checklist_photo_add' then v_out := to_jsonb(app.field_extras_checklist_photo_add(v));
    when 'checklist_photo_remove' then
      perform app.field_extras_checklist_photo_remove(v);
    when 'staff_photo_set' then v_out := app.field_extras_staff_photo_set(v);
    when 'staff_photo_remove' then v_out := app.field_extras_staff_photo_remove(v);
    else perform app.admin_fail('value_invalid', 'Unknown action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  when invalid_text_representation or numeric_value_out_of_range or invalid_datetime_format
       or datetime_field_overflow or invalid_parameter_value then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$$;

comment on function public.field_extras_action(uuid, inet, text, jsonb) is
  'Server only: pin code lists, photo checklist items and photos, staff pictures, as the person of a live session.';

-- ---------------------------------------------------------------------------
-- Rights
-- ---------------------------------------------------------------------------

revoke execute on function
  app.pincode_norm(text), app.tg_attachments_checklist_guard(), app.checklist_item_done(uuid, uuid, uuid),
  app.checklist_missing(public.jobs, integer), app.checklist_applies(uuid, uuid, timestamptz, integer), app.tg_jobs_checklist_required(), app.tg_jobs_outside_area(), app.tg_photo_checklist_items_guard(),
  app.field_extras_save_pincodes(jsonb), app.field_extras_log_outside(jsonb), app.field_extras_checklist_save(jsonb),
  app.field_extras_checklist_photo_add(jsonb), app.field_extras_checklist_photo_remove(jsonb),
  app.field_extras_staff_photo_set(jsonb), app.field_extras_staff_photo_remove(jsonb),
  public.pincode_check(uuid, text), public.staff_photo(uuid), public.job_checklist(uuid),
  public.route_batch_candidates(uuid), public.field_extras_action(uuid, inet, text, jsonb),
  public.tracking_staff_photo(text)
from public, anon, authenticated;

grant execute on function
  app.pincode_norm(text), app.tg_attachments_checklist_guard(), app.checklist_item_done(uuid, uuid, uuid),
  app.checklist_missing(public.jobs, integer), app.checklist_applies(uuid, uuid, timestamptz, integer), app.tg_jobs_checklist_required(), app.tg_jobs_outside_area(), app.tg_photo_checklist_items_guard(),
  app.field_extras_save_pincodes(jsonb), app.field_extras_log_outside(jsonb), app.field_extras_checklist_save(jsonb),
  app.field_extras_checklist_photo_add(jsonb), app.field_extras_checklist_photo_remove(jsonb),
  app.field_extras_staff_photo_set(jsonb), app.field_extras_staff_photo_remove(jsonb),
  public.pincode_check(uuid, text), public.staff_photo(uuid), public.job_checklist(uuid),
  public.route_batch_candidates(uuid), public.field_extras_action(uuid, inet, text, jsonb),
  public.tracking_staff_photo(text)
to service_role;

-- Signed-in people read through these (each checks the person itself) and fire these triggers.
grant execute on function
  app.pincode_norm(text), app.tg_attachments_checklist_guard(), app.tg_jobs_checklist_required(), app.tg_jobs_outside_area(),
  app.tg_photo_checklist_items_guard(), public.pincode_check(uuid, text), public.staff_photo(uuid),
  public.job_checklist(uuid), public.route_batch_candidates(uuid)
to authenticated;
