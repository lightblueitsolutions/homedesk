-- Customer location by link, 1/2: settings, tables, rules and read rights. Tier C (schema, compliance
-- data: customer location; a public page). Ibrahim, 23 Nov 2026. Cards TC-P2M8-01 to 06, decisions
-- DL-1200 to DL-1214.
--
-- What it is: staff send the customer a one-time HomeDesk link (on WhatsApp, by email, or copied).
-- The customer opens it, allows location in the browser, and the point is saved on the order's
-- address, where the map, the job sheet and the field app read it. Staff can change the point at any
-- time (a new link, a pasted Google Maps link, or a dragged pin); every change is kept, append-only.
--
--   1. Company settings: the feature switch (on by default), how long a link works (24 hours), and
--      how many times one link may save a location (once).
--   2. jobs.location_kind gains 'location_link' ("Location link sent") for the first entry.
--   3. customer_addresses.location_source gains 'customer_link' (the customer's own phone) and 'pin'
--      (a pin placed by staff). Such a point is kept as given: the address trigger no longer
--      recomputes it, unless the address's map link or pin code is changed afterwards.
--   4. location_requests: one row per link. Only a SHA-256 of the code is kept; the code is shown
--      once. No phone number or email is stored. A link made during a first entry is not tied to an
--      order until the entry is saved ("attached").
--   5. location_changes: append-only history of every point given to an address (who, when, how,
--      the previous point). Never updated except to erase the point when the customer is anonymised;
--      never deleted.
--   6. Anonymise: when an address is erased, its history points and its links' captured points are
--      erased with it.
--
-- Users get read rights only (no code hash). Every change goes through the server-only door in 2/2.

-- ---------------------------------------------------------------------------
-- 1. Company settings
-- ---------------------------------------------------------------------------

alter table public.tenant_settings
  add column is_location_link_on   boolean not null default true,
  add column location_link_hours   smallint not null default 24 check (location_link_hours between 1 and 168),
  add column location_link_uses    smallint not null default 1 check (location_link_uses between 1 and 5);

comment on column public.tenant_settings.is_location_link_on is
  'Location by link (DL-1200): staff may send customers a one-time link that saves their location. Owner switch.';
comment on column public.tenant_settings.location_link_hours is
  'How long a location link works after it is made, in hours (1 to 168, default 24).';
comment on column public.tenant_settings.location_link_uses is
  'How many times one location link may save a location (1 to 5, default 1).';

-- ---------------------------------------------------------------------------
-- 2. First entry: "Location link sent"
-- ---------------------------------------------------------------------------

alter table public.jobs drop constraint if exists jobs_location_kind_check;
alter table public.jobs add constraint jobs_location_kind_check
  check (location_kind in ('map_link', 'whatsapp', 'typed', 'none', 'location_link'));
comment on column public.jobs.location_kind is
  'How the location was shared at first entry: map_link, whatsapp, typed, none, or location_link (HomeDesk''s own '
  'location link was sent). Fixed after first entry. The point itself lives on the address and may change (DL-1203).';

-- ---------------------------------------------------------------------------
-- 3. Address points given by the customer's phone or a staff pin
-- ---------------------------------------------------------------------------

alter table public.customer_addresses drop constraint if exists customer_addresses_location_source_check;
alter table public.customer_addresses add constraint customer_addresses_location_source_check
  check (location_source in ('map_link', 'pincode_centre', 'customer_link', 'pin'));

-- Same rules as before (customers module), plus: a point set by the location door (customer's phone
-- or a staff pin) is taken as given, and kept while the map link and pin code stay the same.
create or replace function app.tg_customer_addresses_location() returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_lat numeric;
  v_lng numeric;
  v_link_changed boolean := tg_op = 'INSERT'
    or new.map_link is distinct from old.map_link
    or new.pin_code is distinct from old.pin_code
    or new.latitude is distinct from old.latitude
    or new.longitude is distinct from old.longitude
    or new.location_source is distinct from old.location_source;
begin
  if new.erased_at is not null or not v_link_changed then
    return new;
  end if;
  -- The location door (reviewed, security definer) sets the point itself. Signed-in users never can:
  -- the flag is honoured only outside a direct user statement.
  if tg_op = 'UPDATE' and not app.is_untrusted()
     and coalesce(current_setting('app.locate_point', true), '') = 'on'
     and new.location_source in ('customer_link', 'pin', 'map_link')
     and new.map_link is not distinct from old.map_link and new.pin_code is not distinct from old.pin_code then
    return new;
  end if;
  -- A customer or pin point stays while the link and pin code stay (another save of the address
  -- must not move it back to the pin code centre).
  if tg_op = 'UPDATE' and old.location_source in ('customer_link', 'pin')
     and new.map_link is not distinct from old.map_link and new.pin_code is not distinct from old.pin_code then
    new.latitude := old.latitude;
    new.longitude := old.longitude;
    new.location_source := old.location_source;
    return new;
  end if;
  new.map_link := nullif(btrim(new.map_link), '');
  if new.map_link is not null and not app.is_map_link(new.map_link) then
    raise exception 'Paste a Google Maps link (google.com/maps or maps.app.goo.gl).' using errcode = '22023';
  end if;
  -- Coordinates are never taken from the caller: they come from the link itself, else from the pin
  -- code centre. A short link carries none; the server expands it to the full link before saving.
  select c.latitude, c.longitude into v_lat, v_lng from app.coords_from_map_link(new.map_link) c;
  if v_lat is not null then
    new.latitude := v_lat;
    new.longitude := v_lng;
    new.location_source := 'map_link';
  else
    select pc.latitude, pc.longitude into v_lat, v_lng
    from public.pincode_centres pc where pc.pin_code = new.pin_code;
    new.latitude := v_lat;
    new.longitude := v_lng;
    new.location_source := case when v_lat is not null then 'pincode_centre' end;
  end if;
  return new;
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. location_requests: one row per location link
-- ---------------------------------------------------------------------------

create table public.location_requests (
  id                  uuid primary key default gen_random_uuid(),
  tenant_id           uuid not null references public.tenants (id) on delete restrict,
  branch_id           uuid not null,
  -- Null until the first entry it was made for is saved (then the order and its address).
  job_id              uuid,
  address_id          uuid,
  customer_id         uuid,
  -- SHA-256 of the random code in the link. The code itself is shown once and never stored.
  token_hash          bytea not null check (octet_length(token_hash) = 32),
  channel             text not null check (channel in ('whatsapp', 'email', 'copy')),
  expires_at          timestamptz not null,
  max_uses            smallint not null default 1 check (max_uses between 1 and 5),
  use_count           smallint not null default 0 check (use_count >= 0),
  -- The last point the customer's phone gave through this link (kept for a link not yet attached;
  -- erased 7 days after the link ends, and on anonymise).
  captured_latitude   numeric(9, 6) check (captured_latitude between -90 and 90),
  captured_longitude  numeric(9, 6) check (captured_longitude between -180 and 180),
  captured_accuracy_m integer check (captured_accuracy_m between 0 and 100000),
  captured_at         timestamptz,
  attached_at         timestamptz,
  revoked_at          timestamptz,
  revoked_by          uuid,
  created_at          timestamptz not null default now(),
  created_by          uuid,
  updated_at          timestamptz,
  unique (tenant_id, id),
  unique (token_hash),
  check (use_count <= max_uses),
  check ((captured_latitude is null) = (captured_longitude is null)),
  check (job_id is null or (address_id is not null and attached_at is not null)),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, address_id) references public.customer_addresses (tenant_id, id) on delete restrict,
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, revoked_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index location_requests_job_idx on public.location_requests (tenant_id, job_id, created_at desc);
create index location_requests_address_idx on public.location_requests (tenant_id, address_id);
create index location_requests_customer_idx on public.location_requests (tenant_id, customer_id);
create index location_requests_branch_idx on public.location_requests (tenant_id, branch_id);
create index location_requests_created_by_idx on public.location_requests (tenant_id, created_by, created_at desc);
create index location_requests_revoked_by_idx on public.location_requests (tenant_id, revoked_by);
create index location_requests_expires_idx on public.location_requests (expires_at);

comment on table public.location_requests is
  'One-time location link sent to a customer (DL-1201). Only a hash of the code is kept; no phone number or email. '
  'Works until expires_at, for max_uses saves, unless revoked.';

-- ---------------------------------------------------------------------------
-- 5. location_changes: append-only history of an address's point
-- ---------------------------------------------------------------------------

create table public.location_changes (
  id                 uuid primary key default gen_random_uuid(),
  tenant_id          uuid not null references public.tenants (id) on delete restrict,
  branch_id          uuid not null,
  address_id         uuid not null,
  customer_id        uuid not null,
  -- The order the change was made from (null only for a link attached to no order).
  job_id             uuid,
  request_id         uuid,
  source             text not null check (source in ('customer_link', 'map_link', 'pin', 'pincode_centre')),
  latitude           numeric(9, 6) check (latitude between -90 and 90),
  longitude          numeric(9, 6) check (longitude between -180 and 180),
  accuracy_m         integer check (accuracy_m between 0 and 100000),
  previous_latitude  numeric(9, 6) check (previous_latitude between -90 and 90),
  previous_longitude numeric(9, 6) check (previous_longitude between -180 and 180),
  -- Staff who made the change; null when the customer's own phone gave it through a link.
  changed_by         uuid,
  erased_at          timestamptz,
  created_at         timestamptz not null default now(),
  created_by         uuid,
  updated_at         timestamptz,
  unique (tenant_id, id),
  check ((latitude is null) = (longitude is null)),
  check (erased_at is not null or latitude is not null),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, address_id) references public.customer_addresses (tenant_id, id) on delete restrict,
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, request_id) references public.location_requests (tenant_id, id) on delete restrict,
  foreign key (tenant_id, changed_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index location_changes_address_idx on public.location_changes (tenant_id, address_id, created_at desc);
create index location_changes_job_idx on public.location_changes (tenant_id, job_id);
create index location_changes_customer_idx on public.location_changes (tenant_id, customer_id);
create index location_changes_branch_idx on public.location_changes (tenant_id, branch_id);
create index location_changes_request_idx on public.location_changes (tenant_id, request_id);
create index location_changes_changed_by_idx on public.location_changes (tenant_id, changed_by);
create index location_changes_created_by_idx on public.location_changes (tenant_id, created_by);

comment on table public.location_changes is
  'Every point given to a customer address (DL-1204): how (customer link, pasted map link, staff pin), who, when, '
  'and the point before. Append-only: never deleted; only anonymise erases the coordinates.';

-- Append-only: no delete ever; the only update is anonymise erasing the coordinates.
create or replace function app.tg_location_changes_append_only() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'Location history is never deleted.' using errcode = '42501', hint = 'append_only';
  end if;
  if app.is_untrusted()
     or old.erased_at is not null
     or new.erased_at is null or new.latitude is not null or new.longitude is not null
     or new.previous_latitude is not null or new.previous_longitude is not null or new.accuracy_m is not null
     or (new.id, new.tenant_id, new.branch_id, new.address_id, new.customer_id, new.job_id, new.request_id, new.source,
         new.changed_by, new.created_at, new.created_by)
        is distinct from
        (old.id, old.tenant_id, old.branch_id, old.address_id, old.customer_id, old.job_id, old.request_id, old.source,
         old.changed_by, old.created_at, old.created_by) then
    raise exception 'Location history cannot be changed.' using errcode = '42501', hint = 'append_only';
  end if;
  return new;
end;
$$;

create trigger location_changes_append_only before update or delete on public.location_changes
  for each row execute function app.tg_location_changes_append_only();

-- ---------------------------------------------------------------------------
-- 6. Anonymise: an erased address takes its points with it
-- ---------------------------------------------------------------------------

create or replace function app.tg_customer_addresses_erase_locate() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if new.erased_at is not null and old.erased_at is null then
    update public.location_changes c
    set latitude = null, longitude = null, accuracy_m = null, previous_latitude = null, previous_longitude = null,
        erased_at = now()
    where c.tenant_id = new.tenant_id and c.address_id = new.id and c.erased_at is null;
    update public.location_requests r
    set captured_latitude = null, captured_longitude = null, captured_accuracy_m = null,
        revoked_at = coalesce(r.revoked_at, now())
    where r.tenant_id = new.tenant_id and r.address_id = new.id;
  end if;
  return null;
end;
$$;

create trigger customer_addresses_erase_locate after update of erased_at on public.customer_addresses
  for each row execute function app.tg_customer_addresses_erase_locate();

-- Every other way the point moves (the address's Google Maps link or pin code edited on the customer
-- screen, a later first entry or pending lead that gives the address its first map link) also leaves
-- a history row with the previous point (review B1). The location door writes its own, richer row,
-- so it is skipped here; a signed-in user setting the door's flag does not skip it.
create or replace function app.tg_customer_addresses_point_history() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_job_id    uuid;
  v_branch_id uuid;
  v_staff     uuid := app.current_staff_id();
begin
  if new.erased_at is not null or new.latitude is null then
    return null;
  end if;
  if coalesce(current_setting('app.locate_point', true), '') = 'on'
     and coalesce(current_setting('role', true), '') not in ('authenticated', 'anon') then
    return null;
  end if;
  select j.id, j.branch_id into v_job_id, v_branch_id from public.jobs j
  where j.tenant_id = new.tenant_id and j.address_id = new.id
  order by j.created_at desc limit 1;
  if v_branch_id is null then
    select c.preferred_branch_id into v_branch_id from public.customers c
    where c.tenant_id = new.tenant_id and c.id = new.customer_id;
  end if;
  if v_branch_id is null then
    select b.id into v_branch_id from public.branches b where b.tenant_id = new.tenant_id order by b.created_at limit 1;
  end if;
  insert into public.location_changes (tenant_id, branch_id, address_id, customer_id, job_id, source, latitude,
                                       longitude, previous_latitude, previous_longitude, changed_by, created_by)
  values (new.tenant_id, v_branch_id, new.id, new.customer_id, v_job_id,
          case when new.location_source = 'pincode_centre' then 'pincode_centre' else 'map_link' end,
          new.latitude, new.longitude, old.latitude, old.longitude, v_staff, v_staff);
  return null;
end;
$$;

create trigger customer_addresses_point_history after update on public.customer_addresses
  for each row
  when (old.latitude is distinct from new.latitude or old.longitude is distinct from new.longitude)
  execute function app.tg_customer_addresses_point_history();

revoke execute on function app.tg_customer_addresses_point_history() from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Row defaults and the activity log (never the code hash, never a coordinate)
-- ---------------------------------------------------------------------------

create trigger location_requests_row_defaults before insert or update on public.location_requests
  for each row execute function app.tg_row_defaults();
create trigger location_changes_row_defaults before insert or update on public.location_changes
  for each row execute function app.tg_row_defaults();

create trigger location_requests_activity after insert or update on public.location_requests
  for each row execute function app.tg_activity_log('locate.request',
    'token_hash,captured_latitude,captured_longitude,captured_accuracy_m');
create trigger location_changes_activity after insert or update on public.location_changes
  for each row execute function app.tg_activity_log('locate.change',
    'latitude,longitude,accuracy_m,previous_latitude,previous_longitude');

-- ---------------------------------------------------------------------------
-- Row level security: read only; the code hash is never readable
-- ---------------------------------------------------------------------------

alter table public.location_requests enable row level security;
alter table public.location_changes  enable row level security;

revoke all on public.location_requests, public.location_changes from anon, authenticated, public;
grant select (id, tenant_id, branch_id, job_id, address_id, customer_id, channel, expires_at, max_uses, use_count,
              captured_latitude, captured_longitude, captured_accuracy_m, captured_at, attached_at, revoked_at,
              revoked_by, created_at, created_by, updated_at)
  on public.location_requests to authenticated;
grant select on public.location_changes to authenticated;
grant all on public.location_requests, public.location_changes to service_role;

-- A link: the person who made it; people who may see the order (its branch's queue, or their own
-- order); the Owner. Super admin: accepted risk (Build Brief 3.7).
create policy location_requests_select on public.location_requests for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (created_by = (select app.current_staff_id())
               or (select app.is_owner())
               or (job_id is not null and app.can_see_job(branch_id, job_id))))
         or (select app.is_super_admin()));

-- History: people who may see the order it was made from, or the branch's queue; the Owner.
create policy location_changes_select on public.location_changes for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and ((select app.is_owner())
               or (job_id is not null and app.can_see_job(branch_id, job_id))
               or (app.can_see_branch(branch_id) and (select app.has_permission('jobs.view_queue')))))
         or (select app.is_super_admin()));

-- Wrong codes on the public page, counted per visitor address (deleted after a day).
create schema if not exists locate_private;
revoke all on schema locate_private from public, anon, authenticated;
create table locate_private.misses (
  ip_address inet not null,
  missed_at  timestamptz not null default now()
);
create index misses_ip_idx on locate_private.misses (ip_address, missed_at);
alter table locate_private.misses enable row level security;
revoke all on locate_private.misses from public, anon, authenticated;
