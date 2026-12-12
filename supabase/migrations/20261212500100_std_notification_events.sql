-- Standard 6.1 section 11 (notifications and message templates), thread E. Cards TC-P10M11-01 to 04.
-- Decisions DL-3520 to DL-3531.
--
-- 1. The event catalogue's staff events, mirrored from src/core/notifications/catalogue.ts (11.3).
-- 2. Per event, browser push and email switched on or off separately (11.3); a company email
--    switch beside the push switch (11.2).
-- 3. One text per event per channel, editable, reset to default, named placeholders only (11.4).
-- 4. app.notify is the one dispatcher (11.1): the bell always; push and email by the switches; a
--    problem with push or email never fails the save that raised the alert.
-- 5. Email waits in an outbox, sent after the save by the server (nothing is sent until the email
--    provider is set up; DL-029).

-- ===========================================================================
-- 1. Catalogue mirror
-- ===========================================================================

-- Staff events: key, browser push on by default, placeholders their texts may use.
create or replace function app.notification_catalogue()
returns table (event_key text, push_default boolean, placeholders text[])
language sql immutable
set search_path = ''
as $$
  select * from (values
    ('access.account_locked', true, array['staff_name']),
    ('access.contact_changed', false, array[]::text[]),
    ('access.role_changed', false, array['locs', 'role']),
    ('access.staff_document_expiring', false, array['date', 'name', 'type']),
    ('access.owner_handover_waiting', false, array['staff_name']),
    ('access.owner_handover_done', false, array['from_name', 'to_name']),
    ('access.owner_handover_cancelled', false, array['staff_name']),
    ('access.owner_handover_declined', false, array['staff_name']),
    ('jobs.new_job', false, array['job_number']),
    ('jobs.booking_request', false, array['job_number', 'workspace']),
    ('jobs.pending_lead_waiting', true, array['job_number', 'workspace']),
    ('jobs.pending_lead_reminder', true, array['job_number', 'minutes', 'workspace']),
    ('jobs.verification_needed', true, array['job_number']),
    ('jobs.job_assigned', true, array['job_number']),
    ('jobs.job_dispatched', true, array['job_number']),
    ('jobs.cancel_requested', true, array['job_number']),
    ('jobs.job_cancelled', true, array['job_number']),
    ('jobs.delay_not_dispatched', true, array['job_number', 'minutes', 'workspace']),
    ('jobs.delay_not_completed', true, array['job_number', 'minutes', 'workspace']),
    ('jobs.complaint_assigned', true, array['complaint_number']),
    ('jobs.complaint_escalated_bm', true, array['complaint_number', 'hours']),
    ('jobs.complaint_escalated_ow', true, array['complaint_number', 'hours']),
    ('field.vehicle_clash_overridden', false, array['job_number']),
    ('money.cash_overdue', true, array[]::text[]),
    ('money.cash_recorded_for_you', false, array[]::text[]),
    ('money.day_not_closed', false, array[]::text[]),
    ('money.driver_cash_over_limit', true, array[]::text[]),
    ('money.handover_confirmed', false, array[]::text[]),
    ('messaging.announcement', false, array['title']),
    ('messaging.low_rating', true, array['job_number']),
    ('messaging.sms_credits_low', true, array['balance']),
    ('customers.free_delivery_ending', false, array['customer', 'ends_on']),
    ('loyalty.compensation_waiting', false, array['job_number', 'minutes'])  ) as c (event_key, push_default, placeholders)
$$;
comment on function app.notification_catalogue() is
  'Mirror of the staff events in src/core/notifications/catalogue.ts (standard 11.3; DL-3520). A unit test keeps them equal.';
revoke execute on function app.notification_catalogue() from public, anon, authenticated;

-- Browser push on by default for exactly the events that pushed before (app.push_events stays as
-- the list of defaults, DL-3522).

-- ===========================================================================
-- 2. Switches
-- ===========================================================================

alter table public.tenant_settings
  add column is_email_notifications_on boolean not null default true;
comment on column public.tenant_settings.is_email_notifications_on is
  'Company switch for email alerts to staff (standard 11.2). Off: no alert email at all, whatever the event switches say.';

-- A company's choice for one event and channel. No row = the catalogue default.
create table public.notification_rules (
  tenant_id  uuid not null references public.tenants (id) on delete restrict,
  event_key  text not null check (event_key ~ '^[a-z_]+\.[a-z_]+$'),
  channel    text not null check (channel in ('push', 'email')),
  is_on      boolean not null,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz,
  updated_by uuid,
  primary key (tenant_id, event_key, channel),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, updated_by) references public.staff_profiles (tenant_id, id) on delete restrict
);
create index notification_rules_created_by_idx on public.notification_rules (tenant_id, created_by);
create index notification_rules_updated_by_idx on public.notification_rules (tenant_id, updated_by);
comment on table public.notification_rules is
  'Per company, per staff event: browser push and email on or off (standard 11.3; DL-3521). Written only by the messaging door.';
alter table public.notification_rules enable row level security;
revoke all on public.notification_rules from anon, authenticated;
grant select on public.notification_rules to authenticated;
-- Everyone in the company reads them: a device woken by a push shows the newest alert whose push
-- is on for the company (DL-3522).
create policy notification_rules_select on public.notification_rules for select to authenticated
  using (tenant_id = (select app.current_tenant_id()) or (select app.is_super_admin()));
create trigger notification_rules_defaults before insert or update on public.notification_rules
  for each row execute function app.tg_row_defaults();

-- Is a channel on for an event in a company? Company switch first, then the event's switch, then
-- the catalogue default. In-app is always on.
create or replace function app.notification_channel_on(p_tenant_id uuid, p_event_key text, p_channel text)
returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_rule boolean;
begin
  if p_channel = 'in_app' then
    return true;
  end if;
  if p_channel = 'push' and not coalesce((select ts.is_push_notifications_on from public.tenant_settings ts
                                          where ts.tenant_id = p_tenant_id), true) then
    return false;
  end if;
  if p_channel = 'email' and not coalesce((select ts.is_email_notifications_on from public.tenant_settings ts
                                           where ts.tenant_id = p_tenant_id), true) then
    return false;
  end if;
  select r.is_on into v_rule from public.notification_rules r
  where r.tenant_id = p_tenant_id and r.event_key = p_event_key and r.channel = p_channel;
  if found then
    return v_rule;
  end if;
  if p_channel = 'push' then
    return p_event_key = any (app.push_events());
  end if;
  return false; -- email: off unless switched on
end;
$$;
revoke execute on function app.notification_channel_on(uuid, text, text) from public, anon, authenticated;

-- ===========================================================================
-- 3. Texts
-- ===========================================================================

-- A company's own text for one event and channel. body null = the default text (after a reset).
create table public.notification_templates (
  tenant_id  uuid not null references public.tenants (id) on delete restrict,
  event_key  text not null check (event_key ~ '^[a-z_]+\.[a-z_]+$'),
  channel    text not null check (channel in ('in_app', 'email')),
  subject    text check (char_length(subject) between 1 and 150),
  body       text check (char_length(body) between 1 and 2000),
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz,
  updated_by uuid,
  primary key (tenant_id, event_key, channel),
  check (channel = 'email' or subject is null),
  check (channel <> 'in_app' or char_length(body) <= 300),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, updated_by) references public.staff_profiles (tenant_id, id) on delete restrict
);
create index notification_templates_created_by_idx on public.notification_templates (tenant_id, created_by);
create index notification_templates_updated_by_idx on public.notification_templates (tenant_id, updated_by);
comment on table public.notification_templates is
  'Company texts per staff event and channel (standard 11.4; DL-3525). Null body = default text. Written only by the messaging door.';
alter table public.notification_templates enable row level security;
revoke all on public.notification_templates from anon, authenticated;
grant select on public.notification_templates to authenticated;
-- Everyone in the company reads them: the bell shows each person's alerts in the company's words.
create policy notification_templates_select on public.notification_templates for select to authenticated
  using (tenant_id = (select app.current_tenant_id()) or (select app.is_super_admin()));
create trigger notification_templates_defaults before insert or update on public.notification_templates
  for each row execute function app.tg_row_defaults();

-- The placeholders a text uses that its event does not offer (named {like_this}).
create or replace function app.notification_unknown_placeholders(p_event_key text, p_text text) returns text[]
language sql stable
set search_path = ''
as $$
  select coalesce(array_agg(distinct m[1]) filter (where not (m[1] = any (c.placeholders))), array[]::text[])
  from app.notification_catalogue() c
  cross join lateral regexp_matches(coalesce(p_text, ''), '\{([^{}]*)\}', 'g') as m
  where c.event_key = p_event_key;
$$;
revoke execute on function app.notification_unknown_placeholders(text, text) from public, anon, authenticated;

-- ===========================================================================
-- 4. Email outbox
-- ===========================================================================

create table public.notification_outbox (
  id                 uuid primary key default gen_random_uuid(),
  tenant_id          uuid not null references public.tenants (id) on delete restrict,
  notification_id    uuid not null,
  channel            text not null default 'email' check (channel = 'email'),
  recipient_staff_id uuid not null,
  created_at         timestamptz not null default now(),
  taken_at           timestamptz,
  done_at            timestamptz,
  outcome            text check (outcome in ('sent', 'not_configured', 'failed', 'no_address')),
  created_by         uuid,
  unique (tenant_id, id),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, notification_id) references public.notifications (tenant_id, id) on delete cascade,
  foreign key (tenant_id, recipient_staff_id) references public.staff_profiles (tenant_id, id) on delete restrict
);
create index notification_outbox_due_idx on public.notification_outbox (created_at) where taken_at is null;
create index notification_outbox_tenant_idx on public.notification_outbox (tenant_id, created_at desc);
create index notification_outbox_notification_idx on public.notification_outbox (tenant_id, notification_id);
create index notification_outbox_recipient_idx on public.notification_outbox (tenant_id, recipient_staff_id);
create index notification_outbox_created_by_idx on public.notification_outbox (tenant_id, created_by);
create trigger notification_outbox_defaults before insert or update on public.notification_outbox
  for each row execute function app.tg_row_defaults('no_updated_at');
comment on table public.notification_outbox is
  'Alert emails waiting to be sent after the save (standard 11.1; DL-3527). Removed with their bell notification after 90 days.';
alter table public.notification_outbox enable row level security;
revoke all on public.notification_outbox from anon, authenticated;
grant select on public.notification_outbox to authenticated;
create policy notification_outbox_select on public.notification_outbox for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()));

-- ===========================================================================
-- 5. The dispatcher
-- ===========================================================================

-- Same signature and bell row as before. Push: a notification whose push is off is marked handled
-- at once, so the push run only ever sees alerts to push. Email: one outbox row when the company
-- and the event have email on. Push and email decisions never fail the save (DL-3526).
create or replace function app.notify(
  p_tenant_id          uuid,
  p_recipient_staff_id uuid,
  p_event_key          text,
  p_params             jsonb default '{}',
  p_record_type        text default null,
  p_record_id          uuid default null,
  p_link_path          text default null
) returns uuid
language plpgsql security definer
set search_path = ''
as $$
declare
  v_id      uuid;
  v_push_on boolean;
  v_mail_on boolean;
begin
  begin
    v_push_on := app.notification_channel_on(p_tenant_id, p_event_key, 'push');
    v_mail_on := app.notification_channel_on(p_tenant_id, p_event_key, 'email');
  exception when others then
    v_push_on := p_event_key = any (app.push_events());
    v_mail_on := false;
  end;
  insert into public.notifications
    (tenant_id, created_by, recipient_staff_id, event_key, params, record_type, record_id, link_path, pushed_at)
  values
    (p_tenant_id,
     case when app.current_tenant_id() = p_tenant_id then app.current_staff_id() end,
     p_recipient_staff_id, p_event_key, coalesce(p_params, '{}'), p_record_type, p_record_id, p_link_path,
     case when not v_push_on then now() end)
  returning id into v_id;
  if v_mail_on then
    begin
      insert into public.notification_outbox (tenant_id, notification_id, recipient_staff_id)
      values (p_tenant_id, v_id, p_recipient_staff_id);
    exception when others then
      null; -- an email problem never fails the save (11.1)
    end;
  end if;
  return v_id;
end;
$$;
comment on function app.notify(uuid, uuid, text, jsonb, text, uuid, text) is
  'The one notification dispatcher (standard 11.1; DL-3526): bell always, push and email by the company''s switches. Server-side only.';
revoke execute on function app.notify(uuid, uuid, text, jsonb, text, uuid, text) from public, anon, authenticated;

-- Alerts made in the last day before this change whose event never pushed are marked handled, so
-- the push run below (which no longer filters by event) does not push them now.
update public.notifications set pushed_at = created_at
where pushed_at is null and created_at > now() - interval '25 hours' and not (event_key = any (app.push_events()));

-- The push run: as before, minus the event filter (the dispatcher decided already).
create or replace function public.push_take_due(p_tenant_id uuid default null, p_limit integer default 200)
returns table (notification_id uuid, subscription_id uuid, endpoint text)
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  return query
  with due as (
    select n.id, n.tenant_id, n.recipient_staff_id from public.notifications n
    where n.pushed_at is null and n.created_at > now() - interval '24 hours'
      and (p_tenant_id is null or n.tenant_id = p_tenant_id)
      and exists (select 1 from public.push_subscriptions s
                  where s.tenant_id = n.tenant_id and s.staff_id = n.recipient_staff_id and s.is_enabled)
      and coalesce((select ts.is_push_notifications_on from public.tenant_settings ts
                    where ts.tenant_id = n.tenant_id), true)
    order by n.created_at
    limit greatest(1, least(coalesce(p_limit, 200), 1000))
    for update of n skip locked
  ), marked as (
    update public.notifications n set pushed_at = now() from due where n.id = due.id
    returning n.id, n.tenant_id, n.recipient_staff_id
  )
  select m.id, s.id, s.endpoint from marked m
  join public.push_subscriptions s on s.tenant_id = m.tenant_id and s.staff_id = m.recipient_staff_id and s.is_enabled;
end;
$$;

-- The email run (server only, after a save and from the every-minute call): takes up to p_limit
-- waiting emails, with what the server needs to write them. Each is taken once.
create or replace function public.notification_email_take_due(p_tenant_id uuid default null, p_limit integer default 50)
returns table (outbox_id uuid, tenant_id uuid, event_key text, params jsonb, link_path text,
               to_email text, to_name text, subject text, body text)
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  return query
  with due as (
    select o.id from public.notification_outbox o
    where o.taken_at is null and o.created_at > now() - interval '24 hours'
      and (p_tenant_id is null or o.tenant_id = p_tenant_id)
    order by o.created_at
    limit greatest(1, least(coalesce(p_limit, 50), 200))
    for update skip locked
  ), taken as (
    update public.notification_outbox o set taken_at = now() from due where o.id = due.id
    returning o.id, o.tenant_id, o.notification_id, o.recipient_staff_id
  )
  select t.id, t.tenant_id, n.event_key, n.params, n.link_path, sp.email, sp.full_name, nt.subject, nt.body
  from taken t
  join public.notifications n on n.tenant_id = t.tenant_id and n.id = t.notification_id
  join public.staff_profiles sp on sp.tenant_id = t.tenant_id and sp.id = t.recipient_staff_id
  left join public.notification_templates nt
    on nt.tenant_id = t.tenant_id and nt.event_key = n.event_key and nt.channel = 'email';
end;
$$;
revoke execute on function public.notification_email_take_due(uuid, integer) from public, anon, authenticated;
grant execute on function public.notification_email_take_due(uuid, integer) to service_role;

create or replace function public.notification_email_done(p_outbox_id uuid, p_outcome text) returns void
language plpgsql volatile security definer
set search_path = ''
as $$
begin
  if p_outcome not in ('sent', 'not_configured', 'failed', 'no_address') then
    raise exception 'Unknown outcome.' using errcode = '22023';
  end if;
  update public.notification_outbox set done_at = now(), outcome = p_outcome
  where id = p_outbox_id and done_at is null;
end;
$$;
revoke execute on function public.notification_email_done(uuid, text) from public, anon, authenticated;
grant execute on function public.notification_email_done(uuid, text) to service_role;

-- ===========================================================================
-- 6. The door: event switches and texts (Owner, or the manage-settings right)
-- ===========================================================================

create or replace function app.msg_may_manage_notifications() returns boolean
language sql stable security definer
set search_path = ''
as $$
  select (coalesce(app.is_owner(), false) or coalesce(app.has_permission('access.manage_settings'), false))
         and not coalesce(app.session_is_ai_connector(), false)
$$;
revoke execute on function app.msg_may_manage_notifications() from public, anon, authenticated;

-- {event_key, channel ('push'|'email'), is_on}
create or replace function app.msg_save_event_channel(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_event  text := p_args ->> 'event_key';
  v_ch     text := p_args ->> 'channel';
  v_on     boolean;
  v_old    boolean;
begin
  if v_tenant is null then
    perform app.jobs_fail('not_signed_in', 'Not signed in.', '42501');
  end if;
  if not app.msg_may_manage_notifications() then
    perform app.jobs_fail('not_allowed', 'You cannot change notification settings.', '42501');
  end if;
  if not exists (select 1 from app.notification_catalogue() c where c.event_key = v_event) then
    perform app.jobs_fail('value_invalid', 'Unknown event.', '22023');
  end if;
  if v_ch = 'in_app' then
    perform app.jobs_fail('in_app_always_on', 'In-app notifications cannot be switched off.', '22023');
  end if;
  if v_ch not in ('push', 'email') or jsonb_typeof(p_args -> 'is_on') is distinct from 'boolean' then
    perform app.jobs_fail('value_invalid', 'Switch the channel on or off.', '22023');
  end if;
  v_on := (p_args ->> 'is_on')::boolean;
  v_old := app.notification_channel_on(v_tenant, v_event, v_ch);
  insert into public.notification_rules (tenant_id, event_key, channel, is_on, created_by)
  values (v_tenant, v_event, v_ch, v_on, app.current_staff_id())
  on conflict (tenant_id, event_key, channel)
  do update set is_on = excluded.is_on, updated_at = now(), updated_by = app.current_staff_id();
  perform app.log_activity(v_tenant, 'settings.notification_rule.updated', 'notification_rules', null, null,
                           jsonb_build_object('event', v_event, 'channel', v_ch, 'is_on', v_old),
                           jsonb_build_object('event', v_event, 'channel', v_ch, 'is_on', v_on));
  return jsonb_build_object('event_key', v_event, 'channel', v_ch, 'is_on', v_on);
end;
$$;
revoke execute on function app.msg_save_event_channel(jsonb) from public, anon, authenticated;

-- {event_key, channel ('in_app'|'email'), subject (email), body}; body null or "reset": true =
-- back to the default text.
create or replace function app.msg_save_template(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_event   text := p_args ->> 'event_key';
  v_ch      text := p_args ->> 'channel';
  v_reset   boolean := coalesce((p_args ->> 'reset')::boolean, false);
  v_subject text := nullif(btrim(p_args ->> 'subject'), '');
  v_body    text := nullif(btrim(p_args ->> 'body'), '');
  v_unknown text[];
  v_old     public.notification_templates%rowtype;
begin
  if v_tenant is null then
    perform app.jobs_fail('not_signed_in', 'Not signed in.', '42501');
  end if;
  if not app.msg_may_manage_notifications() then
    perform app.jobs_fail('not_allowed', 'You cannot change notification texts.', '42501');
  end if;
  if not exists (select 1 from app.notification_catalogue() c where c.event_key = v_event) then
    perform app.jobs_fail('value_invalid', 'Unknown event.', '22023');
  end if;
  if v_ch not in ('in_app', 'email') then
    perform app.jobs_fail('value_invalid', 'This channel has no company text.', '22023');
  end if;
  if v_reset then
    v_subject := null; v_body := null;
  else
    if v_body is null then
      perform app.jobs_fail('text_required', 'Write the text, or reset it to the default.', '22023');
    end if;
    if v_ch = 'in_app' and v_subject is not null then
      perform app.jobs_fail('value_invalid', 'In-app texts have no subject.', '22023');
    end if;
    if char_length(v_body) > (case v_ch when 'in_app' then 300 else 2000 end)
       or char_length(coalesce(v_subject, '')) > 150 then
      perform app.jobs_fail('text_too_long', 'The text is too long.', '22023');
    end if;
    v_unknown := app.notification_unknown_placeholders(v_event, coalesce(v_subject, '') || ' ' || v_body);
    if cardinality(v_unknown) > 0 then
      perform app.jobs_fail('unknown_placeholder',
        format('Unknown placeholder: {%s}.', array_to_string(v_unknown, '}, {')), '22023');
    end if;
  end if;
  select * into v_old from public.notification_templates t
  where t.tenant_id = v_tenant and t.event_key = v_event and t.channel = v_ch;
  insert into public.notification_templates (tenant_id, event_key, channel, subject, body, created_by)
  values (v_tenant, v_event, v_ch, v_subject, v_body, app.current_staff_id())
  on conflict (tenant_id, event_key, channel)
  do update set subject = excluded.subject, body = excluded.body, updated_at = now(), updated_by = app.current_staff_id();
  perform app.log_activity(v_tenant,
    case when v_reset then 'settings.notification_template.reset' else 'settings.notification_template.updated' end,
    'notification_templates', null, null,
    jsonb_build_object('event', v_event, 'channel', v_ch, 'subject', v_old.subject, 'body', v_old.body),
    jsonb_build_object('event', v_event, 'channel', v_ch, 'subject', v_subject, 'body', v_body));
  return jsonb_build_object('event_key', v_event, 'channel', v_ch, 'is_default', v_body is null);
end;
$$;
revoke execute on function app.msg_save_template(jsonb) from public, anon, authenticated;

-- The Owner's company switches: browser push (as before) and now email too. Either may be sent.
create or replace function app.msg_save_channels(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_push   boolean;
  v_mail   boolean;
begin
  if v_tenant is null then
    perform app.jobs_fail('not_signed_in', 'Not signed in.', '42501');
  end if;
  if not coalesce(app.is_owner(), false) or app.session_is_ai_connector() then
    perform app.jobs_fail('not_allowed', 'Only the Owner can switch notification channels.', '42501');
  end if;
  if jsonb_typeof(p_args -> 'in_app') = 'boolean' and not (p_args ->> 'in_app')::boolean then
    perform app.jobs_fail('in_app_always_on', 'In-app notifications cannot be switched off.', '22023');
  end if;
  if jsonb_typeof(p_args -> 'push') not in ('boolean') and p_args ? 'push'
     or jsonb_typeof(p_args -> 'email') not in ('boolean') and p_args ? 'email'
     or not (p_args ? 'push' or p_args ? 'email') then
    perform app.jobs_fail('value_invalid', 'Switch a channel on or off.', '22023');
  end if;
  if p_args ? 'push' then
    v_push := (p_args ->> 'push')::boolean;
    update public.tenant_settings set is_push_notifications_on = v_push where tenant_id = v_tenant;
    -- Alerts waiting while push was off are never pushed later (DL-2941).
    update public.notifications set pushed_at = now() where tenant_id = v_tenant and pushed_at is null;
  end if;
  if p_args ? 'email' then
    v_mail := (p_args ->> 'email')::boolean;
    update public.tenant_settings set is_email_notifications_on = v_mail where tenant_id = v_tenant;
    -- Likewise, emails waiting while email was off are never sent later.
    update public.notification_outbox set taken_at = now(), done_at = now(), outcome = 'not_configured'
    where tenant_id = v_tenant and taken_at is null and not v_mail;
  end if;
  select ts.is_push_notifications_on, ts.is_email_notifications_on into v_push, v_mail
  from public.tenant_settings ts where ts.tenant_id = v_tenant;
  return jsonb_build_object('is_push_on', v_push, 'is_email_on', v_mail);
end;
$$;
revoke execute on function app.msg_save_channels(jsonb) from public, anon, authenticated;

-- The messaging door, plus "save_event_channel" and "save_template".
create or replace function public.messaging_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v     jsonb := coalesce(p_args, '{}'::jsonb);
  v_out jsonb;
  v_job uuid;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  begin
    v_job := nullif(v ->> 'job_id', '')::uuid;
  exception when others then
    perform app.jobs_fail('value_invalid', 'Job not valid.', '22023');
  end;

  case p_action
    when 'open_template' then
      v_out := app.msg_open_template(v_job, (v ->> 'template_id')::uuid);
    when 'send_rating_link' then
      v_out := app.msg_send_rating_link(v_job);
    when 'open_google_review' then
      v_out := app.msg_open_google_review(v_job);
    when 'save_rating_settings' then
      perform app.msg_save_settings(v -> 'settings');
    when 'set_review_link' then
      perform app.msg_set_review_link((v ->> 'branch_id')::uuid, v ->> 'link');
    when 'save_channels' then
      v_out := app.msg_save_channels(v);
    when 'save_event_channel' then
      v_out := app.msg_save_event_channel(v);
    when 'save_template' then
      v_out := app.msg_save_template(v);
    else
      perform app.jobs_fail('value_invalid', 'Unknown messaging action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
end;
$$;
comment on function public.messaging_action(uuid, inet, text, jsonb) is
  'Server only: runs one messaging action as the person of a live session, logging the verified visitor address.';

-- The platform Support role reads what a super admin reads (Phase 4 step 2).
select app.p4_mirror_support_reads();
