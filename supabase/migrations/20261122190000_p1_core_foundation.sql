-- P1 core 1/7: the app schema, shared row triggers, tenants, platform admins, tenant settings.
-- Tier C (schema, tenant separation). See docs/tier-c/p1-m1-core-schema.md.
--
-- Conventions used by every core table (Playbook 11):
--   id uuid primary key, tenant_id uuid not null, created_at, created_by (staff profile), updated_at.
--   unique (tenant_id, id) on every tenant table so other tables can use composite foreign keys
--   (tenant_id, x_id) -> x (tenant_id, id). A row can then never point at another tenant's row.
--
-- "Trusted" writes: the guard triggers below only restrict statements run directly by the
-- signed-in user (current_user = authenticated or anon). Reviewed security-definer functions,
-- scheduled jobs and server admin tasks run as the function owner and are trusted; they do
-- their own checks.

create schema if not exists app;
comment on schema app is 'HomeDesk helper functions (RLS helpers, triggers). Not exposed through the Data API.';

revoke all on schema app from public;
grant usage on schema app to authenticated, service_role;
-- Functions in app are callable only where a migration grants it explicitly: the last core
-- migration revokes everything and grants back only the RLS helpers. The catalogue test (G5)
-- fails if a later migration leaves an app function open to signed-out visitors.

-- ---------------------------------------------------------------------------
-- Shared trigger: defaults and immutable columns
-- ---------------------------------------------------------------------------

create or replace function app.is_untrusted() returns boolean
language sql stable
set search_path = ''
as $$ select current_user in ('authenticated', 'anon') $$;

comment on function app.is_untrusted() is
  'True when the statement runs directly as the signed-in user (not inside a reviewed security-definer function).';

-- Fills created_at / created_by, keeps them and tenant_id unchangeable, stamps updated_at.
-- created_by is resolved later (after staff_profiles exists) through app.current_staff_id();
-- the call is dynamic so this function can be created first.
create or replace function app.tg_row_defaults() returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_has_updated_at boolean := tg_argv[0] is distinct from 'no_updated_at';
begin
  if tg_op = 'INSERT' then
    if app.is_untrusted() then
      new.created_at := now();
      execute 'select app.current_staff_id()' into new.created_by;
    else
      new.created_at := coalesce(new.created_at, now());
    end if;
    return new;
  end if;

  -- UPDATE. On tenants, tenant_id is generated from id (and still empty here), so check id instead.
  if tg_table_name = 'tenants' then
    if new.id is distinct from old.id then
      raise exception 'A tenant id cannot change.' using errcode = '42501';
    end if;
  elsif new.tenant_id is distinct from old.tenant_id then
    raise exception 'A record cannot move to another tenant.' using errcode = '42501';
  end if;
  new.created_at := old.created_at;
  new.created_by := old.created_by;
  if v_has_updated_at then
    new.updated_at := now();
  end if;
  return new;
end;
$$;

comment on function app.tg_row_defaults() is
  'Before insert/update on every tenant table: created_at/created_by filled and frozen, tenant_id frozen, updated_at stamped.';

-- Refuses any change to append-only tables (activity log; money tables use it later).
create or replace function app.tg_refuse_change() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'Rows in % can never be changed or deleted.', tg_table_name
    using errcode = '42501';
end;
$$;

comment on function app.tg_refuse_change() is 'Append-only guard: refuses update, delete and truncate.';

-- ---------------------------------------------------------------------------
-- tenants
-- ---------------------------------------------------------------------------

create table public.tenants (
  id            uuid primary key default gen_random_uuid(),
  -- The tenant's own id, so every tenant table (this one included) separates on tenant_id.
  tenant_id     uuid generated always as (id) stored not null,
  -- Ibrahim (DL-020): every tenant has an organisation ID of exactly 10 digits, random, never changed.
  organisation_id text not null unique check (organisation_id ~ '^[1-9][0-9]{9}$'),
  legal_name    text not null check (char_length(btrim(legal_name)) between 2 and 160),
  display_name  text not null check (char_length(btrim(display_name)) between 2 and 160),
  created_at    timestamptz not null default now(),
  created_by    uuid,
  updated_at    timestamptz,
  unique (tenant_id, id)
);

comment on table public.tenants is 'One row per client company. Legal name: super admin only. Display name: super admin or Owner.';

create trigger tenants_row_defaults before insert or update on public.tenants
  for each row execute function app.tg_row_defaults();

-- Organisation ID: 10 random digits (first digit 1-9), drawn from a secure random source so it
-- cannot be guessed from another tenant's ID. Generated by the database for every new tenant
-- (a value sent by a signed-in user is ignored) and never changed afterwards, by anyone.
create or replace function app.generate_organisation_id() returns text
language plpgsql volatile
security definer
set search_path = ''
as $$
declare
  v_bytes bytea;
  v_num   numeric := 0;
  v_id    text;
  i       int;
begin
  loop
    v_bytes := extensions.gen_random_bytes(8);
    v_num := 0;
    for i in 0..7 loop
      v_num := v_num * 256 + get_byte(v_bytes, i);
    end loop;
    -- 1000000000 .. 9999999999
    v_id := (1000000000 + mod(v_num, 9000000000))::bigint::text;
    exit when not exists (select 1 from public.tenants t where t.organisation_id = v_id);
  end loop;
  return v_id;
end;
$$;

comment on function app.generate_organisation_id() is 'Returns an unused random 10-digit organisation ID.';

-- Not security definer, so app.is_untrusted() sees who really runs the statement.
create or replace function app.tg_tenants_organisation_id() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    if new.organisation_id is null or app.is_untrusted() then
      new.organisation_id := app.generate_organisation_id();
    end if;
  elsif new.organisation_id is distinct from old.organisation_id then
    raise exception 'An organisation ID can never change.' using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger tenants_organisation_id before insert or update on public.tenants
  for each row execute function app.tg_tenants_organisation_id();

-- ---------------------------------------------------------------------------
-- platform_admins (super admin access path, Playbook 10.1 item 3). Platform table: no tenant.
-- ---------------------------------------------------------------------------

create table public.platform_admins (
  user_id       uuid primary key references auth.users (id) on delete restrict,
  full_name     text not null check (char_length(btrim(full_name)) between 2 and 120),
  is_active     boolean not null default true,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz
);

comment on table public.platform_admins is
  'Light Blue IT Solutions super admins. Platform table (no tenant_id). Managed only by trusted server code; '
  'sign-in rules (email OTP) are added by the login module.';

-- ---------------------------------------------------------------------------
-- tenant_settings (Phase 1 section 3.2, plus Ibrahim''s requirements DL-010..DL-013)
-- ---------------------------------------------------------------------------

create table public.tenant_settings (
  tenant_id                         uuid primary key references public.tenants (id) on delete restrict,
  -- Super admin only
  currency_code                     text not null default 'INR' check (currency_code ~ '^[A-Z]{3}$'),
  time_zone                         text not null default 'Asia/Kolkata' check (char_length(time_zone) between 1 and 64),
  phone_country_code                text not null default '+91' check (phone_country_code ~ '^\+[0-9]{1,4}$'),
  -- Owner
  customer_label_singular           text not null default 'Customer' check (char_length(btrim(customer_label_singular)) between 1 and 40),
  customer_label_plural             text not null default 'Customers' check (char_length(btrim(customer_label_plural)) between 1 and 40),
  front_desk_label                  text not null default 'Front desk' check (char_length(btrim(front_desk_label)) between 1 and 40),
  sign_in_method                    text not null default 'password'
                                      check (sign_in_method in ('password', 'password_email_otp', 'email_otp')),
  is_own_password_change_allowed    boolean not null default false,
  idle_sign_out_minutes             integer not null default 30 check (idle_sign_out_minutes between 5 and 480),
  is_front_desk_hub_tenant_wide     boolean not null default false,
  is_location_history_kept          boolean not null default false,
  is_contact_sharing_on             boolean not null default true,
  google_review_prompt_after        text not null default 'five_stars'
                                      check (google_review_prompt_after in ('five_stars', 'any_rating')),
  is_rating_request_sent            boolean not null default true,
  rating_visibility                 text not null default 'by_role'
                                      check (rating_visibility in ('by_role', 'by_named_users')),
  cash_overdue_after_hours          integer not null default 12 check (cash_overdue_after_hours between 1 and 72),
  external_driver_cash_limit_amount numeric(14, 2) not null default 5000.00 check (external_driver_cash_limit_amount >= 0),
  cancellation_control              text not null default 'any_staff_with_reason'
                                      check (cancellation_control in ('any_staff_with_reason', 'needs_approval')),
  -- Fixed at 7 (decided). Kept as a column so screens read it from one place.
  completed_edit_window_days        integer not null default 7 check (completed_edit_window_days = 7),
  -- Ibrahim (DL-011): time of day, in the tenant time zone, when still-pending first entries are cancelled.
  pending_auto_cancel_at            time not null default '03:00',
  -- Ibrahim (DL-012): when on, only the assigned field person may complete, mark delivered or take payment.
  is_completion_assigned_only       boolean not null default false,
  -- Future WhatsApp Business API (Phase 1 section 11.1): empty and hidden until that add-on.
  -- The key itself is never stored here; only the id of a Supabase Vault secret.
  whatsapp_api_provider             text check (char_length(whatsapp_api_provider) <= 60),
  whatsapp_api_number               text check (whatsapp_api_number ~ '^[0-9]{6,15}$'),
  whatsapp_api_key_secret_id        uuid,
  created_at                        timestamptz not null default now(),
  created_by                        uuid,
  updated_at                        timestamptz
);

comment on table public.tenant_settings is
  'One row per tenant. Currency, time zone and phone country code: super admin only; the rest: Owner. '
  'Every change is written to the activity log with old and new values.';
comment on column public.tenant_settings.pending_auto_cancel_at is
  'Local time (tenant time zone) of the daily run that cancels first entries still pending. Default 3:00 AM.';
comment on column public.tenant_settings.is_completion_assigned_only is
  'Off: any user whose role allows it may complete, mark delivered and record payment. On: only the assigned field person.';

create trigger tenant_settings_row_defaults before insert or update on public.tenant_settings
  for each row execute function app.tg_row_defaults();

-- Time zone must be a real one.
create or replace function app.tg_tenant_settings_validate() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if not exists (select 1 from pg_catalog.pg_timezone_names where name = new.time_zone) then
    raise exception 'Unknown time zone: %', new.time_zone using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger tenant_settings_validate before insert or update of time_zone on public.tenant_settings
  for each row execute function app.tg_tenant_settings_validate();
