-- P1 customers 1/4: tables for the customer directory (Phase 1 section 6, step 5).
-- Tier C (schema, compliance data). See docs/tier-c/p1-m2-customers.md.
--
-- Owned by the customers module: pincode_centres, flag_types, customers, customer_addresses,
-- customer_notes, customer_flags, attachments, file_removals.
--
-- Rules carried by the structure (Build Brief 3.6, Phase 1 section 6.4):
--   one customer per mobile per tenant (unique (tenant_id, mobile));
--   nothing here is ever hard-deleted: addresses, notes and photos are soft-deleted (recycle bin),
--   flags are "removed" with who, when and why, merged and anonymised customers stay as rows;
--   no cascade deletes; composite foreign keys (tenant_id, x_id) so a row never points at
--   another tenant's row.

create extension if not exists pg_trgm with schema extensions;

-- ---------------------------------------------------------------------------
-- pincode_centres: shared reference (no tenant). Centre point of each Indian pin code, used when
-- an address has no map link (Phase 1 section 6.3). Loaded once by the server (Tier B).
-- ---------------------------------------------------------------------------

create table public.pincode_centres (
  pin_code   text primary key check (pin_code ~ '^[1-9][0-9]{5}$'),
  latitude   numeric(9, 6) not null check (latitude between -90 and 90),
  longitude  numeric(9, 6) not null check (longitude between -180 and 180),
  district   text check (char_length(district) <= 80),
  state      text check (char_length(state) <= 80),
  created_at timestamptz not null default now()
);

comment on table public.pincode_centres is
  'Shared reference table (no tenant): the centre point of each pin code. Read by every signed-in user; '
  'written only by the server loader.';

-- ---------------------------------------------------------------------------
-- flag_types: the tenant's own flag names ("VIP", "Difficult address", ...). Owner-managed list.
-- ---------------------------------------------------------------------------

create table public.flag_types (
  id          uuid primary key default gen_random_uuid(),
  tenant_id   uuid not null references public.tenants (id) on delete restrict,
  name        text not null check (char_length(btrim(name)) between 1 and 40),
  tone        text not null default 'warn' check (tone in ('neutral', 'info', 'warn', 'danger', 'brand')),
  is_active   boolean not null default true,
  sort_order  integer not null default 0 check (sort_order between 0 and 10000),
  created_at  timestamptz not null default now(),
  created_by  uuid,
  updated_at  timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create unique index flag_types_name_uq on public.flag_types (tenant_id, lower(btrim(name)));
create index flag_types_created_by_idx on public.flag_types (tenant_id, created_by);

comment on table public.flag_types is 'Flag names a tenant can put on customers. Switched off, never deleted.';

-- ---------------------------------------------------------------------------
-- customers
-- ---------------------------------------------------------------------------

create table public.customers (
  id                      uuid primary key default gen_random_uuid(),
  tenant_id               uuid not null references public.tenants (id) on delete restrict,
  -- National number, digits only (normalised by trigger). Null only for "number pending" walk-ins
  -- and for anonymised customers.
  mobile                  text check (mobile ~ '^[0-9]{6,15}$'),
  name                    text not null check (char_length(btrim(name)) between 1 and 120),
  alternate_phone         text check (alternate_phone ~ '^[0-9]{6,15}$'),
  gender                  text not null default 'not_given' check (gender in ('male', 'female', 'other', 'not_given')),
  date_of_birth           date check (date_of_birth between date '1900-01-01' and date '2100-01-01'),
  preferred_branch_id     uuid,
  source                  text not null default 'phone'
                            check (source in ('walk_in', 'phone', 'whatsapp', 'referral', 'import', 'other')),
  status                  text not null default 'active' check (status in ('active', 'merged', 'anonymised')),
  merged_into_customer_id uuid,
  merged_at               timestamptz,
  merged_by               uuid,
  anonymised_at           timestamptz,
  anonymised_by           uuid,
  -- Written by the jobs module (trusted code) when a job for this customer is created.
  last_job_at             timestamptz,
  created_at              timestamptz not null default now(),
  created_by              uuid,
  updated_at              timestamptz,
  unique (tenant_id, id),
  -- Decided (Build Brief 3.6): one customer per mobile per tenant. Merged customers keep their
  -- number, so the old number still finds the kept customer.
  unique (tenant_id, mobile),
  foreign key (tenant_id, preferred_branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, merged_into_customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, merged_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, anonymised_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((status = 'merged') = (merged_into_customer_id is not null)),
  check (merged_into_customer_id is distinct from id),
  check ((status = 'anonymised') = (anonymised_at is not null)),
  check (status <> 'anonymised' or (mobile is null and alternate_phone is null and date_of_birth is null))
);

comment on table public.customers is
  'The tenant''s end customers (label set per tenant, e.g. "Patient"). One per mobile per tenant. '
  'Merged and anonymised customers stay as read-only rows; nothing is deleted.';
comment on column public.customers.mobile is
  'Digits only, without the country code. Changed only through change_customer_mobile (reason, logged).';

-- Fast lookups: exact and prefix mobile (the first-entry form), alternate phone, name search.
create index customers_mobile_prefix_idx on public.customers (tenant_id, mobile text_pattern_ops);
create index customers_alt_phone_idx on public.customers (tenant_id, alternate_phone text_pattern_ops)
  where alternate_phone is not null;
create index customers_name_trgm_idx on public.customers using gin (lower(name) extensions.gin_trgm_ops);
create index customers_tenant_name_idx on public.customers (tenant_id, lower(name));
create index customers_tenant_last_job_idx on public.customers (tenant_id, last_job_at desc nulls last);
create index customers_preferred_branch_idx on public.customers (tenant_id, preferred_branch_id);
create index customers_merged_into_idx on public.customers (tenant_id, merged_into_customer_id);
create index customers_created_by_idx on public.customers (tenant_id, created_by);
create index customers_merged_by_idx on public.customers (tenant_id, merged_by);
create index customers_anonymised_by_idx on public.customers (tenant_id, anonymised_by);

-- ---------------------------------------------------------------------------
-- customer_addresses (several per customer)
-- ---------------------------------------------------------------------------

create table public.customer_addresses (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references public.tenants (id) on delete restrict,
  customer_id     uuid not null,
  label           text not null default 'home' check (label in ('home', 'work', 'other')),
  label_text      text check (char_length(btrim(label_text)) between 1 and 40),
  address_text    text not null check (char_length(btrim(address_text)) between 1 and 500),
  map_link        text check (char_length(map_link) between 8 and 2000 and map_link ~* '^https?://'),
  landmark        text check (char_length(btrim(landmark)) between 1 and 120),
  pin_code        text check (pin_code ~ '^[1-9][0-9]{5}$'),
  latitude        numeric(9, 6) check (latitude between -90 and 90),
  longitude       numeric(9, 6) check (longitude between -180 and 180),
  location_source text check (location_source in ('map_link', 'pincode_centre')),
  is_default      boolean not null default false,
  -- Recycle bin (kept 90 days, restorable by Owner and branch managers; Phase 1 section 7.5).
  deleted_at      timestamptz,
  deleted_by      uuid,
  delete_reason   text check (char_length(btrim(delete_reason)) between 1 and 300),
  -- Set when the customer is anonymised: the address text is gone for good.
  erased_at       timestamptz,
  created_at      timestamptz not null default now(),
  created_by      uuid,
  updated_at      timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, deleted_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (erased_at is not null or pin_code is not null),
  check ((latitude is null) = (longitude is null)),
  check ((latitude is null) = (location_source is null)),
  check ((deleted_at is null) = (deleted_by is null) or erased_at is not null),
  check (not (is_default and (deleted_at is not null or erased_at is not null)))
);

comment on table public.customer_addresses is
  'Addresses of a customer. Location comes from the map link, else from the pin code centre. '
  'Deleted addresses go to the recycle bin; anonymised ones are erased in place.';

-- At most one default address per customer.
create unique index customer_addresses_one_default_uq on public.customer_addresses (tenant_id, customer_id)
  where is_default;
create index customer_addresses_customer_idx on public.customer_addresses (tenant_id, customer_id);
create index customer_addresses_pin_idx on public.customer_addresses (tenant_id, pin_code)
  where deleted_at is null and erased_at is null;
create index customer_addresses_created_by_idx on public.customer_addresses (tenant_id, created_by);
create index customer_addresses_deleted_by_idx on public.customer_addresses (tenant_id, deleted_by);

-- ---------------------------------------------------------------------------
-- customer_notes (timestamped entries; the author may edit their own note for 24 hours)
-- ---------------------------------------------------------------------------

create table public.customer_notes (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references public.tenants (id) on delete restrict,
  customer_id   uuid not null,
  body          text not null check (char_length(body) <= 4000),
  deleted_at    timestamptz,
  deleted_by    uuid,
  delete_reason text check (char_length(btrim(delete_reason)) between 1 and 300),
  erased_at     timestamptz,
  created_at    timestamptz not null default now(),
  created_by    uuid,
  updated_at    timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, deleted_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (erased_at is not null or char_length(btrim(body)) >= 1)
);

create index customer_notes_customer_idx on public.customer_notes (tenant_id, customer_id, created_at desc);
create index customer_notes_created_by_idx on public.customer_notes (tenant_id, created_by);
create index customer_notes_deleted_by_idx on public.customer_notes (tenant_id, deleted_by);

comment on table public.customer_notes is 'Timestamped notes on a customer. Soft-deleted to the recycle bin, erased on anonymise.';

-- ---------------------------------------------------------------------------
-- customer_flags: anyone who can see the customer adds; only "Remove customer flags" removes.
-- Removal is recorded on the row (who, when, why); the row stays.
-- ---------------------------------------------------------------------------

create table public.customer_flags (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references public.tenants (id) on delete restrict,
  customer_id   uuid not null,
  flag_type_id  uuid not null,
  removed_at    timestamptz,
  removed_by    uuid,
  remove_reason text check (char_length(btrim(remove_reason)) between 1 and 300),
  created_at    timestamptz not null default now(),
  created_by    uuid,
  updated_at    timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, flag_type_id) references public.flag_types (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, removed_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((removed_at is null) = (remove_reason is null))
);

-- One active flag of each kind per customer.
create unique index customer_flags_active_uq on public.customer_flags (tenant_id, customer_id, flag_type_id)
  where removed_at is null;
create index customer_flags_customer_idx on public.customer_flags (tenant_id, customer_id);
create index customer_flags_type_idx on public.customer_flags (tenant_id, flag_type_id);
create index customer_flags_created_by_idx on public.customer_flags (tenant_id, created_by);
create index customer_flags_removed_by_idx on public.customer_flags (tenant_id, removed_by);

-- ---------------------------------------------------------------------------
-- attachments: files kept in the private "attachments" storage bucket under
-- <tenant_id>/customers/<customer_id>/<file>. Customer photos now; the jobs module adds job files.
-- ---------------------------------------------------------------------------

create table public.attachments (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references public.tenants (id) on delete restrict,
  customer_id   uuid,
  purpose       text not null default 'customer_photo' check (purpose in ('customer_photo')),
  storage_path  text not null check (char_length(storage_path) between 10 and 400),
  file_name     text check (char_length(btrim(file_name)) between 1 and 200),
  mime_type     text not null check (mime_type in ('image/jpeg', 'image/png', 'image/webp', 'image/heic', 'application/pdf')),
  size_bytes    integer not null check (size_bytes between 1 and 5242880),
  deleted_at    timestamptz,
  deleted_by    uuid,
  delete_reason text check (char_length(btrim(delete_reason)) between 1 and 300),
  erased_at     timestamptz,
  created_at    timestamptz not null default now(),
  created_by    uuid,
  updated_at    timestamptz,
  unique (tenant_id, id),
  unique (storage_path),
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, deleted_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (purpose <> 'customer_photo' or customer_id is not null),
  check (erased_at is not null or file_name is not null)
);

create index attachments_customer_idx on public.attachments (tenant_id, customer_id);
create index attachments_created_by_idx on public.attachments (tenant_id, created_by);
create index attachments_deleted_by_idx on public.attachments (tenant_id, deleted_by);

comment on table public.attachments is
  'Photos and files. The file sits in the private attachments bucket under its tenant''s folder and is '
  'served only through short-lived signed links. Soft-deleted to the recycle bin; erased on anonymise.';

-- ---------------------------------------------------------------------------
-- file_removals: stored files that must be deleted from the bucket (a customer's photos when their
-- personal details are removed). Written in the same database change as the erase, so a removal
-- can never be forgotten; the server deletes the file, the database confirms it is really gone,
-- and anything not yet gone stays visible with its last error and is tried again (DL-053).
-- ---------------------------------------------------------------------------

create table public.file_removals (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references public.tenants (id) on delete restrict,
  attachment_id   uuid not null,
  customer_id     uuid not null,
  bucket          text not null default 'attachments' check (bucket in ('attachments')),
  storage_path    text not null check (char_length(storage_path) between 10 and 400),
  status          text not null default 'pending' check (status in ('pending', 'failed', 'removed')),
  attempts        integer not null default 0 check (attempts >= 0),
  last_error      text check (char_length(last_error) <= 300),
  last_attempt_at timestamptz,
  removed_at      timestamptz,
  created_at      timestamptz not null default now(),
  created_by      uuid,
  updated_at      timestamptz,
  unique (tenant_id, id),
  unique (bucket, storage_path),
  foreign key (tenant_id, attachment_id) references public.attachments (tenant_id, id) on delete restrict,
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((status = 'removed') = (removed_at is not null))
);

create index file_removals_open_idx on public.file_removals (tenant_id, status) where status <> 'removed';
create index file_removals_attachment_idx on public.file_removals (tenant_id, attachment_id);
create index file_removals_customer_idx on public.file_removals (tenant_id, customer_id);
create index file_removals_created_by_idx on public.file_removals (tenant_id, created_by);

comment on table public.file_removals is
  'Files to delete from storage (anonymise). Rows are added by the database, confirmed only when the '
  'file is really gone, and retried until then; failures stay visible.';

-- ---------------------------------------------------------------------------
-- Row defaults (created_at, created_by, frozen tenant_id) and the activity log.
-- Personal details are never written into the activity log, which can never be changed: the log
-- shows that the field changed, with the value as [hidden] (DL-052). Otherwise an anonymised
-- customer's name and number would live on forever in the log.
-- ---------------------------------------------------------------------------

create trigger flag_types_row_defaults before insert or update on public.flag_types
  for each row execute function app.tg_row_defaults();
create trigger customers_row_defaults before insert or update on public.customers
  for each row execute function app.tg_row_defaults();
create trigger customer_addresses_row_defaults before insert or update on public.customer_addresses
  for each row execute function app.tg_row_defaults();
create trigger customer_notes_row_defaults before insert or update on public.customer_notes
  for each row execute function app.tg_row_defaults();
create trigger customer_flags_row_defaults before insert or update on public.customer_flags
  for each row execute function app.tg_row_defaults();
create trigger attachments_row_defaults before insert or update on public.attachments
  for each row execute function app.tg_row_defaults();
create trigger file_removals_row_defaults before insert or update on public.file_removals
  for each row execute function app.tg_row_defaults();

create trigger flag_types_activity after insert or update on public.flag_types
  for each row execute function app.tg_activity_log('customers.flag_type');
create trigger customers_activity after insert or update on public.customers
  for each row execute function app.tg_activity_log('customers.customer', 'name,mobile,alternate_phone,date_of_birth');
create trigger customer_addresses_activity after insert or update on public.customer_addresses
  for each row execute function app.tg_activity_log('customers.address', 'address_text,map_link,landmark,label_text,pin_code,latitude,longitude');
create trigger customer_notes_activity after insert or update on public.customer_notes
  for each row execute function app.tg_activity_log('customers.note', 'body');
create trigger customer_flags_activity after insert or update on public.customer_flags
  for each row execute function app.tg_activity_log('customers.flag');
create trigger attachments_activity after insert or update on public.attachments
  for each row execute function app.tg_activity_log('customers.attachment', 'file_name,storage_path');
create trigger file_removals_activity after insert or update on public.file_removals
  for each row execute function app.tg_activity_log('customers.file_removal', 'storage_path,last_error');
