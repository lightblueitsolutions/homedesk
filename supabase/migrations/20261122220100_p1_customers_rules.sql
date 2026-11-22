-- P1 customers 2/4: rules the database enforces on customer records (Phase 1 section 6.2 to 6.4).
-- Tier C (schema, permissions, compliance data).
--
-- Guards restrict only statements run directly by a signed-in user (app.is_untrusted()). The
-- reviewed functions in migration 4/4 (change mobile, merge, anonymise) run as trusted code and do
-- their own checks.

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

-- Phone numbers are kept as national digits only: spaces, dashes and brackets are dropped, and the
-- tenant's country code or a leading trunk 0 is taken off. "+91 98470 12345", "098470 12345" and
-- "9847012345" are the same number.
create or replace function app.normalise_phone(p_phone text, p_country_code text) returns text
language plpgsql immutable
set search_path = ''
as $$
declare
  v_digits text := regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g');
  v_cc     text := regexp_replace(coalesce(p_country_code, ''), '[^0-9]', '', 'g');
begin
  if v_digits = '' then
    return null;
  end if;
  if v_cc <> '' and btrim(p_phone) like '+%' and v_digits like v_cc || '%' then
    v_digits := substr(v_digits, char_length(v_cc) + 1);
  elsif v_cc <> '' and v_digits like '00' || v_cc || '%' then
    v_digits := substr(v_digits, char_length(v_cc) + 3);
  elsif v_cc = '91' and char_length(v_digits) = 12 and v_digits like '91%' then
    v_digits := substr(v_digits, 3);
  end if;
  if v_cc = '91' and char_length(v_digits) = 11 and v_digits like '0%' then
    v_digits := substr(v_digits, 2);
  end if;
  return v_digits;
end;
$$;

comment on function app.normalise_phone(text, text) is 'National digits of a phone number, without country code or trunk 0.';

-- Whether national digits form a valid phone number for a country code. India (+91, the default
-- country of every new company): exactly 10 digits starting 6 to 9. Other countries, until their
-- own rule is added here: 6 to 15 digits. Used by the database, the import and (same rule) the screens.
create or replace function app.phone_is_valid(p_digits text, p_country_code text) returns boolean
language sql immutable
set search_path = ''
as $$
  select case regexp_replace(coalesce(p_country_code, '+91'), '[^0-9]', '', 'g')
    when '91' then coalesce(p_digits, '') ~ '^[6-9][0-9]{9}$'
    else coalesce(p_digits, '') ~ '^[0-9]{6,15}$'
  end
$$;

comment on function app.phone_is_valid(text, text) is
  'True when national digits are a valid phone number for the country code (India: 10 digits, 6 to 9 first).';

-- The country rule in words, for error messages.
create or replace function app.phone_rule_text(p_country_code text) returns text
language sql immutable
set search_path = ''
as $$
  select case regexp_replace(coalesce(p_country_code, '+91'), '[^0-9]', '', 'g')
    when '91' then 'Enter a 10-digit mobile number starting with 6, 7, 8 or 9.'
    else 'Enter a phone number of 6 to 15 digits.'
  end
$$;

-- Map links HomeDesk reads: Google Maps on its own hosts (long links and the short
-- maps.app.goo.gl / goo.gl/maps links, which the server expands before saving). Any other host is
-- refused, so a link cannot point people somewhere else.
create or replace function app.is_map_link(p_link text) returns boolean
language sql immutable
set search_path = ''
as $$
  select coalesce(p_link, '') ~* '^https?://((www\.)?google\.(com|co\.in|ae|com\.sa|com\.qa|com\.om|com\.kw|com\.bh|co\.uk|com\.au|ca|com\.sg|com\.my|lk|com\.pk|com\.bd|com\.np)/maps([/?#]|$)|maps\.google\.(com|co\.in|ae|com\.sa|com\.qa|com\.om|com\.kw|com\.bh|co\.uk|com\.au|ca|com\.sg|com\.my|lk|com\.pk|com\.bd|com\.np)([/?#]|$)|maps\.app\.goo\.gl/|goo\.gl/maps/)'
     and p_link !~ '\s'
     and char_length(p_link) <= 2000
$$;

comment on function app.is_map_link(text) is
  'True for a Google Maps link on a listed host (google.com, google.co.in, Gulf and nearby country domains, maps.app.goo.gl). Same list as lib/mapLink.ts.';

create or replace function app.tenant_phone_country_code(p_tenant_id uuid) returns text
language sql stable security definer
set search_path = ''
as $$
  select ts.phone_country_code from public.tenant_settings ts where ts.tenant_id = p_tenant_id
$$;

-- Whether the statement was started by a signed-in user (or anonymous visitor), decided by the
-- database role in force, never by a token claim. Works inside security-definer functions too:
-- they change current_user but not the role set for the session ("role" setting) or session_user.
create or replace function app.invoker_is_untrusted() returns boolean
language sql stable
set search_path = ''
as $$
  select coalesce(nullif(current_setting('role', true), 'none'), session_user::text) in ('authenticated', 'anon')
$$;

comment on function app.invoker_is_untrusted() is
  'True when the caller is a signed-in user or anonymous visitor (by database role), even inside a security-definer function.';

-- Whether another customer of the tenant already has this mobile (trusted lookup; says only yes/no,
-- which the one-per-mobile rule reveals anyway).
create or replace function app.mobile_in_use(p_tenant_id uuid, p_mobile text, p_except_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (select 1 from public.customers c
                 where c.tenant_id = p_tenant_id and c.mobile = p_mobile and c.id is distinct from p_except_id)
     -- A signed-in user gets an answer only about their own tenant; the server and the database's own jobs about any.
     and (p_tenant_id = app.current_tenant_id() or not app.invoker_is_untrusted())
$$;

-- Status of a customer in a given tenant (null if there is no such customer in that tenant).
create or replace function app.customer_status(p_tenant_id uuid, p_customer_id uuid) returns text
language sql stable security definer
set search_path = ''
as $$
  select c.status from public.customers c where c.tenant_id = p_tenant_id and c.id = p_customer_id
     -- A signed-in user gets an answer only about their own tenant; the server and the database's own jobs about any.
     and (p_tenant_id = app.current_tenant_id() or not app.invoker_is_untrusted())
$$;

-- Customers of the signed-in user's own jobs. Empty until the jobs module replaces this function
-- body with its own query (it owns the jobs and job_assignments tables). Used for the "Own jobs'
-- customers" view scope of field staff (Phase 1 section 4.6).
create or replace function app.own_customer_ids() returns uuid[]
language sql stable security definer
set search_path = ''
as $$
  select '{}'::uuid[]
$$;

comment on function app.own_customer_ids() is
  'Customers linked to the signed-in user''s own jobs. Placeholder (empty) until the jobs module defines it.';

-- True when the signed-in user may see this customer: "View customers" in full, or the customer of
-- one of their own jobs.
create or replace function app.can_view_customer(p_customer_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select case app.permission_scope('customers.view')
    when 'full' then true
    when 'own' then p_customer_id = any (app.own_customer_ids())
    else false
  end
$$;

-- Coordinates from a map link, when the link carries them: Google Maps and WhatsApp location links
-- (…?q=9.93,76.26 / query= / ll= / @9.93,76.26 / !3d9.93!4d76.26). Short links (maps.app.goo.gl)
-- carry none: the server expands them first and sends the coordinates with the address.
create or replace function app.coords_from_map_link(p_link text, out latitude numeric, out longitude numeric)
language plpgsql immutable
set search_path = ''
as $$
declare
  v_link text := replace(replace(coalesce(p_link, ''), '%2C', ','), '%2c', ',');
  v_m    text[];
begin
  v_m := regexp_match(v_link, '!3d(-?[0-9]{1,2}(?:\.[0-9]+)?)!4d(-?[0-9]{1,3}(?:\.[0-9]+)?)');
  if v_m is null then
    v_m := regexp_match(v_link, '[?&](?:q|query|ll|destination|center|daddr|loc)=(?:loc:)?(-?[0-9]{1,2}(?:\.[0-9]+)?),\s*(-?[0-9]{1,3}(?:\.[0-9]+)?)');
  end if;
  if v_m is null then
    v_m := regexp_match(v_link, '@(-?[0-9]{1,2}(?:\.[0-9]+)?),(-?[0-9]{1,3}(?:\.[0-9]+)?)');
  end if;
  if v_m is null then
    return;
  end if;
  latitude := round(v_m[1]::numeric, 6);
  longitude := round(v_m[2]::numeric, 6);
  if latitude not between -90 and 90 or longitude not between -180 and 180 then
    latitude := null;
    longitude := null;
  end if;
end;
$$;

comment on function app.coords_from_map_link(text) is 'Latitude and longitude carried inside a map link, or nulls.';

-- ---------------------------------------------------------------------------
-- customers
-- ---------------------------------------------------------------------------

create or replace function app.tg_customers_normalise() returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_cc text;
begin
  -- A row for another tenant is left to the separation rule (nothing about that tenant is looked up).
  if app.is_untrusted() and new.tenant_id is distinct from app.current_tenant_id() then
    return new;
  end if;
  v_cc := app.tenant_phone_country_code(new.tenant_id);
  new.mobile := app.normalise_phone(new.mobile, v_cc);
  new.alternate_phone := app.normalise_phone(new.alternate_phone, v_cc);
  new.name := btrim(regexp_replace(new.name, '\s+', ' ', 'g'));
  -- Phone format follows the company's country (Playbook 10.4 item 1). Checked for every caller,
  -- so a typo can never become a second customer.
  if new.mobile is not null and (tg_op = 'INSERT' or new.mobile is distinct from old.mobile)
     and not app.phone_is_valid(new.mobile, v_cc) then
    raise exception '%', app.phone_rule_text(v_cc) using errcode = '22023';
  end if;
  if new.alternate_phone is not null and (tg_op = 'INSERT' or new.alternate_phone is distinct from old.alternate_phone)
     and not app.phone_is_valid(new.alternate_phone, v_cc) then
    raise exception 'Other phone: %', app.phone_rule_text(v_cc) using errcode = '22023';
  end if;
  -- One customer per mobile: say so plainly, without echoing the number back (Playbook 10.4 item 5).
  if new.mobile is not null and (tg_op = 'INSERT' or new.mobile is distinct from old.mobile)
     and app.mobile_in_use(new.tenant_id, new.mobile, new.id) then
    raise exception 'This mobile number already belongs to another customer.' using errcode = '23505';
  end if;
  return new;
end;
$$;

create trigger customers_normalise before insert or update of mobile, alternate_phone, name on public.customers
  for each row execute function app.tg_customers_normalise();

-- Signed-in users: new customers start active; mobile changes only through "Change mobile";
-- merge, anonymise and last-job fields change only through the reviewed functions; merged and
-- anonymised customers are read-only.
create or replace function app.tg_customers_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if not app.is_untrusted() then
    return new;
  end if;
  if tg_op = 'INSERT' then
    if new.status <> 'active' or new.merged_into_customer_id is not null or new.merged_at is not null
       or new.merged_by is not null or new.anonymised_at is not null or new.anonymised_by is not null
       or new.last_job_at is not null then
      raise exception 'A new customer starts active.' using errcode = '42501';
    end if;
    return new;
  end if;
  if old.status <> 'active' then
    raise exception 'This customer was merged or removed and can no longer be changed.' using errcode = '42501';
  end if;
  if new.mobile is distinct from old.mobile then
    raise exception 'Use "Change mobile" to change a mobile number.' using errcode = '42501';
  end if;
  if new.status is distinct from old.status
     or new.merged_into_customer_id is distinct from old.merged_into_customer_id
     or new.merged_at is distinct from old.merged_at or new.merged_by is distinct from old.merged_by
     or new.anonymised_at is distinct from old.anonymised_at or new.anonymised_by is distinct from old.anonymised_by
     or new.last_job_at is distinct from old.last_job_at then
    raise exception 'Merge and remove are separate actions.' using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger customers_guard before insert or update on public.customers
  for each row execute function app.tg_customers_guard();

-- ---------------------------------------------------------------------------
-- Shared guard for the customer's child records: they can be added or changed only while the
-- customer is active, never moved to another customer by a user, and erased rows never change.
-- A customer that does not exist in the row's tenant is left to the foreign key and the
-- separation rule to refuse.
-- ---------------------------------------------------------------------------

create or replace function app.check_customer_child(p_tenant_id uuid, p_customer_id uuid, p_op text,
                                                    p_old_customer_id uuid, p_old_erased_at timestamptz)
returns void
language plpgsql
set search_path = ''
as $$
declare
  v_status text;
begin
  if p_op = 'UPDATE' then
    if p_customer_id is distinct from p_old_customer_id then
      raise exception 'A record cannot move to another customer.' using errcode = '42501';
    end if;
    if p_old_erased_at is not null then
      raise exception 'Erased records cannot change.' using errcode = '42501';
    end if;
  end if;
  -- A row for another tenant is left to the separation rule, which refuses it without saying
  -- anything about that tenant's customer.
  if p_customer_id is null or p_tenant_id is distinct from app.current_tenant_id() then
    return;
  end if;
  v_status := app.customer_status(p_tenant_id, p_customer_id);
  if v_status is not null and v_status <> 'active' then
    raise exception 'This customer was merged or removed and can no longer be changed.' using errcode = '42501';
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- customer_addresses: location from the map link, else the pin code centre; one default.
-- ---------------------------------------------------------------------------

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

create trigger customer_addresses_location before insert or update on public.customer_addresses
  for each row execute function app.tg_customer_addresses_location();

create or replace function app.tg_customer_addresses_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if not app.is_untrusted() then
    return new;
  end if;
  perform app.check_customer_child(new.tenant_id, new.customer_id, tg_op,
    case when tg_op = 'UPDATE' then old.customer_id end, case when tg_op = 'UPDATE' then old.erased_at end);
  if tg_op = 'INSERT' then
    if new.deleted_at is not null or new.deleted_by is not null or new.erased_at is not null then
      raise exception 'A new address starts in use.' using errcode = '42501';
    end if;
  else
    if new.erased_at is distinct from old.erased_at then
      raise exception 'Addresses are erased only by removing the customer.' using errcode = '42501';
    end if;
    if new.deleted_at is distinct from old.deleted_at then
      if old.deleted_at is not null then
        raise exception 'Restore deleted addresses from the recycle bin.' using errcode = '42501';
      end if;
      if new.delete_reason is null then
        raise exception 'A reason is needed to delete an address.' using errcode = '23514';
      end if;
      new.deleted_at := now();
      new.deleted_by := app.current_staff_id();
      new.is_default := false;
    elsif old.deleted_at is not null then
      raise exception 'A deleted address cannot be changed.' using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;

create trigger customer_addresses_guard before insert or update on public.customer_addresses
  for each row execute function app.tg_customer_addresses_guard();

-- The first address of a customer becomes the default; making one default clears the others.
create or replace function app.tg_customer_addresses_default() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.deleted_at is not null or new.erased_at is not null then
    new.is_default := false;
    return new;
  end if;
  if tg_op = 'INSERT' and not new.is_default and not exists (
       select 1 from public.customer_addresses a
       where a.tenant_id = new.tenant_id and a.customer_id = new.customer_id and a.id <> new.id
         and a.is_default) then
    new.is_default := true;
  end if;
  if new.is_default then
    update public.customer_addresses a set is_default = false
    where a.tenant_id = new.tenant_id and a.customer_id = new.customer_id and a.id <> new.id and a.is_default;
  end if;
  return new;
end;
$$;

-- Runs after the guard (trigger names fire in alphabetical order: _default, _guard, _location,
-- _row_defaults). The guard has already turned a delete into is_default = false.
create trigger customer_addresses_zz_default before insert or update on public.customer_addresses
  for each row execute function app.tg_customer_addresses_default();

-- ---------------------------------------------------------------------------
-- customer_notes: the author may edit or delete their note for 24 hours; the Owner may delete.
-- ---------------------------------------------------------------------------

create or replace function app.tg_customer_notes_guard() returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_is_author boolean;
  v_in_window boolean;
begin
  if not app.is_untrusted() then
    return new;
  end if;
  perform app.check_customer_child(new.tenant_id, new.customer_id, tg_op,
    case when tg_op = 'UPDATE' then old.customer_id end, case when tg_op = 'UPDATE' then old.erased_at end);
  if tg_op = 'INSERT' then
    if new.deleted_at is not null or new.deleted_by is not null or new.erased_at is not null then
      raise exception 'A new note starts in use.' using errcode = '42501';
    end if;
    return new;
  end if;
  v_is_author := old.created_by is not distinct from app.current_staff_id() and old.created_by is not null;
  v_in_window := old.created_at > now() - interval '24 hours';
  if old.deleted_at is not null then
    raise exception 'Restore deleted notes from the recycle bin.' using errcode = '42501';
  end if;
  if new.erased_at is distinct from old.erased_at then
    raise exception 'Notes are erased only by removing the customer.' using errcode = '42501';
  end if;
  if new.body is distinct from old.body and not (v_is_author and v_in_window) then
    raise exception 'Only the author can edit a note, within 24 hours.' using errcode = '42501';
  end if;
  if new.delete_reason is distinct from old.delete_reason and new.deleted_at is not distinct from old.deleted_at then
    raise exception 'A delete reason is given only when deleting.' using errcode = '42501';
  end if;
  if new.deleted_at is distinct from old.deleted_at then
    if not ((v_is_author and v_in_window) or app.is_owner()) then
      raise exception 'Only the author (within 24 hours) or the Owner can delete a note.' using errcode = '42501';
    end if;
    if new.delete_reason is null then
      raise exception 'A reason is needed to delete a note.' using errcode = '23514';
    end if;
    new.deleted_at := now();
    new.deleted_by := app.current_staff_id();
  end if;
  return new;
end;
$$;

create trigger customer_notes_guard before insert or update on public.customer_notes
  for each row execute function app.tg_customer_notes_guard();

-- ---------------------------------------------------------------------------
-- customer_flags: anyone who can see the customer adds a flag; removal needs "Remove customer
-- flags" and a reason, and is the only change allowed.
-- ---------------------------------------------------------------------------

create or replace function app.tg_customer_flags_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if not app.is_untrusted() then
    return new;
  end if;
  perform app.check_customer_child(new.tenant_id, new.customer_id, tg_op,
    case when tg_op = 'UPDATE' then old.customer_id end, null);
  if tg_op = 'INSERT' then
    if new.removed_at is not null or new.removed_by is not null or new.remove_reason is not null then
      raise exception 'A new flag starts on.' using errcode = '42501';
    end if;
    if new.tenant_id = app.current_tenant_id() and not exists (
         select 1 from public.flag_types ft
         where ft.tenant_id = new.tenant_id and ft.id = new.flag_type_id and ft.is_active) then
      raise exception 'This flag is switched off.' using errcode = '22023';
    end if;
    return new;
  end if;
  if old.removed_at is not null then
    raise exception 'A removed flag cannot change. Add the flag again instead.' using errcode = '42501';
  end if;
  if new.flag_type_id is distinct from old.flag_type_id then
    raise exception 'A flag cannot change into another flag.' using errcode = '42501';
  end if;
  if new.remove_reason is distinct from old.remove_reason or new.removed_at is distinct from old.removed_at
     or new.removed_by is distinct from old.removed_by then
    if not app.has_permission('customers.remove_flag') then
      raise exception 'You cannot remove customer flags.' using errcode = '42501';
    end if;
    if new.remove_reason is null then
      raise exception 'A reason is needed to remove a flag.' using errcode = '23514';
    end if;
    new.removed_at := now();
    new.removed_by := app.current_staff_id();
  end if;
  return new;
end;
$$;

create trigger customer_flags_guard before insert or update on public.customer_flags
  for each row execute function app.tg_customer_flags_guard();

-- ---------------------------------------------------------------------------
-- attachments: files only under the tenant's own customer folder; the uploader may delete within
-- 24 hours, the Owner any time; nothing else changes.
-- ---------------------------------------------------------------------------

create or replace function app.tg_attachments_guard() returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_is_uploader boolean;
begin
  if not app.is_untrusted() then
    return new;
  end if;
  perform app.check_customer_child(new.tenant_id, new.customer_id, tg_op,
    case when tg_op = 'UPDATE' then old.customer_id end, case when tg_op = 'UPDATE' then old.erased_at end);
  if tg_op = 'INSERT' then
    if new.deleted_at is not null or new.deleted_by is not null or new.erased_at is not null then
      raise exception 'A new file starts in use.' using errcode = '42501';
    end if;
    -- Only for the user's own tenant: a row for another tenant is refused by the separation rule.
    -- The stored name is a random id and the type only (<tenant>/customers/<customer>/<uuid>.<ext>),
    -- never the original file name, so nothing personal is left in a path.
    if new.tenant_id = app.current_tenant_id()
       and new.storage_path !~ ('^' || new.tenant_id::text || '/customers/' || new.customer_id::text
                                || '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp|heic|pdf)$') then
      raise exception 'Customer files must be stored in the customer''s own folder under a random name.' using errcode = '42501';
    end if;
    return new;
  end if;
  if old.deleted_at is not null then
    raise exception 'Restore deleted files from the recycle bin.' using errcode = '42501';
  end if;
  if (to_jsonb(new) - 'deleted_at' - 'deleted_by' - 'delete_reason' - 'updated_at')
     is distinct from (to_jsonb(old) - 'deleted_at' - 'deleted_by' - 'delete_reason' - 'updated_at') then
    raise exception 'A file record cannot be changed; delete it and add it again.' using errcode = '42501';
  end if;
  v_is_uploader := old.created_by is not distinct from app.current_staff_id() and old.created_by is not null;
  if new.deleted_at is distinct from old.deleted_at then
    if not ((v_is_uploader and old.created_at > now() - interval '24 hours') or app.is_owner()) then
      raise exception 'Only the uploader (within 24 hours) or the Owner can delete a file.' using errcode = '42501';
    end if;
    if new.delete_reason is null then
      raise exception 'A reason is needed to delete a file.' using errcode = '23514';
    end if;
    new.deleted_at := now();
    new.deleted_by := app.current_staff_id();
  end if;
  return new;
end;
$$;

create trigger attachments_guard before insert or update on public.attachments
  for each row execute function app.tg_attachments_guard();

-- ---------------------------------------------------------------------------
-- flag_types: names are trimmed.
-- ---------------------------------------------------------------------------

create or replace function app.tg_flag_types_normalise() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.name := btrim(regexp_replace(new.name, '\s+', ' ', 'g'));
  return new;
end;
$$;

create trigger flag_types_normalise before insert or update of name on public.flag_types
  for each row execute function app.tg_flag_types_normalise();
