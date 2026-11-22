-- P1 core 5/7: bell notifications and web push subscriptions (Phase 1 sections 4.7, 7.10, 11.4).
-- Tier C (schema). Sending web push is built by the messaging module; these are the shared tables.

create table public.notifications (
  id                  uuid primary key default gen_random_uuid(),
  tenant_id           uuid not null references public.tenants (id) on delete restrict,
  created_at          timestamptz not null default now(),
  -- The staff member whose action caused it (null for system events).
  created_by          uuid,
  recipient_staff_id  uuid not null,
  -- module.event, e.g. jobs.pending_lead_waiting. Text comes from the language files.
  event_key           text not null check (event_key ~ '^[a-z_]+\.[a-z_]+$'),
  params              jsonb not null default '{}' check (jsonb_typeof(params) = 'object'),
  record_type         text check (record_type ~ '^[a-z_]+$'),
  record_id           uuid,
  link_path           text check (link_path ~ '^/' and char_length(link_path) <= 300),
  read_at             timestamptz,
  pushed_at           timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, recipient_staff_id) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index notifications_recipient_idx on public.notifications (tenant_id, recipient_staff_id, created_at desc);
create index notifications_unread_idx on public.notifications (tenant_id, recipient_staff_id) where read_at is null;
create index notifications_created_by_idx on public.notifications (tenant_id, created_by);

comment on table public.notifications is
  'Bell notifications. Created only by trusted server code (app.notify); a user can read their own and mark them read.';

create trigger notifications_row_defaults before insert or update on public.notifications
  for each row execute function app.tg_row_defaults('no_updated_at');

-- A user may only mark their own notification read; nothing else may change.
create or replace function app.tg_notifications_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if app.is_untrusted() then
    if (to_jsonb(new) - 'read_at') is distinct from (to_jsonb(old) - 'read_at') then
      raise exception 'Only the read time of a notification can change.' using errcode = '42501';
    end if;
    if old.read_at is not null and new.read_at is distinct from old.read_at then
      raise exception 'A read notification stays read.' using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;

create trigger notifications_guard before update on public.notifications
  for each row execute function app.tg_notifications_guard();

-- Creates one bell notification. Called by trusted server code and other modules' functions.
create or replace function app.notify(
  p_tenant_id          uuid,
  p_recipient_staff_id uuid,
  p_event_key          text,
  p_params             jsonb default '{}',
  p_record_type        text default null,
  p_record_id          uuid default null,
  p_link_path          text default null
) returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  insert into public.notifications
    (tenant_id, created_by, recipient_staff_id, event_key, params, record_type, record_id, link_path)
  values
    (p_tenant_id,
     case when app.current_tenant_id() = p_tenant_id then app.current_staff_id() end,
     p_recipient_staff_id, p_event_key, coalesce(p_params, '{}'), p_record_type, p_record_id, p_link_path)
  returning id into v_id;
  return v_id;
end;
$$;

comment on function app.notify(uuid, uuid, text, jsonb, text, uuid, text) is
  'Creates a bell notification. Server-side only; not callable by signed-in users directly.';

create table public.push_subscriptions (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references public.tenants (id) on delete restrict,
  staff_id      uuid not null,
  -- Web push endpoint and the browser's public keys for this device.
  endpoint      text not null check (endpoint ~ '^https://' and char_length(endpoint) <= 1000),
  p256dh_key    text not null check (char_length(p256dh_key) between 20 and 200),
  auth_key      text not null check (char_length(auth_key) between 8 and 100),
  device_label  text check (char_length(device_label) <= 120),
  is_enabled    boolean not null default true,
  last_used_at  timestamptz,
  created_at    timestamptz not null default now(),
  created_by    uuid,
  updated_at    timestamptz,
  unique (tenant_id, id),
  unique (endpoint),
  foreign key (tenant_id, staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index push_subscriptions_staff_idx on public.push_subscriptions (tenant_id, staff_id);
create index push_subscriptions_created_by_idx on public.push_subscriptions (tenant_id, created_by);

comment on table public.push_subscriptions is
  'Web push per device. Each user manages only their own devices (toggle in My profile).';

create trigger push_subscriptions_row_defaults before insert or update on public.push_subscriptions
  for each row execute function app.tg_row_defaults();
