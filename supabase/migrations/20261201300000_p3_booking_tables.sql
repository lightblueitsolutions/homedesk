-- Phase 3 step 9, 1/2: booking link and Appointments add-on (Phase 3 section 9). Tier C (schema, a
-- public sign-in by one-time code, abuse limits). Cards TC-P3M9-01 to TC-P3M9-06, decisions DL-1440 to
-- DL-1469.
--
-- Step 1 (PR 57) made the four tables of this step: booking_links, booking_requests,
-- appointment_settings, appointment_slots. This migration adds only what they did not foresee:
--   1. Two company switches on tenant_settings, both off by default: the booking link and the
--      Appointments add-on (section 9.2 "tenant toggle, default Off"). The Owner changes them.
--   2. jobs.order_source gains 'booking_link'. A booking-link job has no first-entry person (nobody on
--      the staff typed it), so jobs.first_entry_by may be empty for those jobs only (DL-1443). Every
--      use of first_entry_by is an equality test, so such a job simply earns nobody a first-entry
--      incentive. The value list keeps 'recurring' (Phase 2) and 'redo' (PR 61, complaints) so the
--      order in which this and PR 61 land does not matter.
--   3. booking_private: a schema the data API does not expose, with no rights for anyone signed in or
--      signed out. It holds the customer's short booking sessions (only a SHA-256 of the session
--      token is kept) and the counters behind the abuse limits (per internet address and per link).
--   4. A cancelled job frees its appointment slot.

-- ---------------------------------------------------------------------------
-- 1. Company switches
-- ---------------------------------------------------------------------------

alter table public.tenant_settings
  add column is_booking_link_on   boolean not null default false,
  add column is_appointments_on   boolean not null default false;

comment on column public.tenant_settings.is_booking_link_on is
  'Booking link (Phase 3 section 9.1): customers may request a job through each branch''s public link. Owner switch, off by default.';
comment on column public.tenant_settings.is_appointments_on is
  'Appointments add-on (Phase 3 section 9.2): time slots per workspace per branch. Owner switch, off by default.';

-- ---------------------------------------------------------------------------
-- 2. Booking-link jobs
-- ---------------------------------------------------------------------------

alter table public.jobs drop constraint jobs_order_source_check;
alter table public.jobs add constraint jobs_order_source_check
  check (order_source in ('walk_in', 'phone', 'whatsapp', 'quick_entry', 'field_staff', 'other', 'recurring', 'redo',
                          'booking_link'));

alter table public.jobs alter column first_entry_by drop not null;
alter table public.jobs add constraint jobs_first_entry_by_booking
  check (first_entry_by is not null or order_source = 'booking_link');

comment on column public.jobs.first_entry_by is
  'The staff member who made the first entry (incentives use it). Empty only for a job the customer requested through the booking link.';

-- ---------------------------------------------------------------------------
-- 3. Private booking sessions and abuse counters
-- ---------------------------------------------------------------------------

create schema booking_private;
revoke all on schema booking_private from public, anon, authenticated;
grant usage on schema booking_private to service_role;

-- A customer who proved their mobile with a one-time code gets a short session (30 minutes). Only a
-- SHA-256 of the random token is kept; the token itself lives in the customer's browser cookie.
create table booking_private.sessions (
  id               uuid primary key default gen_random_uuid(),
  tenant_id        uuid not null references public.tenants (id) on delete restrict,
  booking_link_id  uuid not null,
  mobile           text not null check (mobile ~ '^[0-9]{6,15}$'),
  otp_id           uuid not null,
  token_hash       bytea not null check (octet_length(token_hash) = 32),
  expires_at       timestamptz not null,
  ip_address       inet,
  created_at       timestamptz not null default now(),
  unique (token_hash),
  unique (tenant_id, otp_id),
  foreign key (tenant_id, booking_link_id) references public.booking_links (tenant_id, id) on delete restrict,
  foreign key (tenant_id, otp_id) references public.sms_otps (tenant_id, id) on delete restrict,
  check (expires_at > created_at)
);

create index sessions_link_idx on booking_private.sessions (tenant_id, booking_link_id);
create index sessions_expires_idx on booking_private.sessions (expires_at);

comment on table booking_private.sessions is
  'Booking-link sessions after a one-time code (30 minutes). Token kept as SHA-256 only. Server-only.';

-- Events counted for the abuse limits: a wrong link code (miss), a code sent (send), a code check
-- (check). Kept two days.
create table booking_private.events (
  kind             text not null check (kind in ('miss', 'send', 'check')),
  ip_address       inet,
  booking_link_id  uuid,
  at               timestamptz not null default now()
);

create index events_ip_idx on booking_private.events (kind, ip_address, at);
create index events_link_idx on booking_private.events (kind, booking_link_id, at);
create index events_at_idx on booking_private.events (at);

comment on table booking_private.events is
  'Counters behind the booking link''s abuse limits (wrong codes, codes sent, code checks). Kept two days. Server-only.';

alter table booking_private.sessions enable row level security;
alter table booking_private.events enable row level security;
revoke all on all tables in schema booking_private from public, anon, authenticated;
grant select, insert, delete on booking_private.sessions to service_role;
grant select, insert, delete on booking_private.events to service_role;

-- ---------------------------------------------------------------------------
-- 4. A cancelled job frees its slot
-- ---------------------------------------------------------------------------

create or replace function app.tg_jobs_release_slot() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if new.cancelled_at is not null and old.cancelled_at is null then
    update public.appointment_slots s set released_at = now()
    where s.tenant_id = new.tenant_id and s.job_id = new.id and s.released_at is null;
  end if;
  return null;
end;
$$;

create trigger jobs_release_slot after update of cancelled_at on public.jobs
  for each row execute function app.tg_jobs_release_slot();

-- A freed slot stays freed; the slot's time, job and place never change.
create or replace function app.tg_appointment_slots_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if (new.branch_id, new.workspace_id, new.slot_starts_at, new.slot_ends_at, new.job_id)
       is distinct from (old.branch_id, old.workspace_id, old.slot_starts_at, old.slot_ends_at, old.job_id) then
    raise exception 'A booked slot cannot move. Free it and book another.' using errcode = '42501';
  end if;
  if old.released_at is not null and new.released_at is distinct from old.released_at then
    raise exception 'A freed slot stays freed.' using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger appointment_slots_guard before update on public.appointment_slots
  for each row execute function app.tg_appointment_slots_guard();

revoke execute on function app.tg_jobs_release_slot(), app.tg_appointment_slots_guard() from public, anon;
grant execute on function app.tg_jobs_release_slot(), app.tg_appointment_slots_guard() to authenticated, service_role;
