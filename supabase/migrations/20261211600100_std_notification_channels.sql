-- Standard v4.1 step 14: notifications (section 11). Cards TC-P9M13-05 and TC-P9M13-06.
-- Decisions DL-2940 to DL-2942.
--
-- 1. A company switch per channel. HomeDesk sends staff alerts two ways: in the app (the bell,
--    always on, cannot be switched off) and browser push. The Owner may switch browser push off for
--    the whole company (default on, as today). Customer text messages keep their own switches (SMS
--    options) and are not staff notifications.
-- 2. Bell notifications older than 90 days are removed once a day.

-- ===========================================================================
-- 1. Browser push switch
-- ===========================================================================

alter table public.tenant_settings
  add column is_push_notifications_on boolean not null default true;

comment on column public.tenant_settings.is_push_notifications_on is
  'Company switch for browser push alerts to staff (standard 11). In-app notifications cannot be switched off.';

-- Same as before, but a company with browser push switched off gets none.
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
      and n.event_key = any (app.push_events())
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

-- The Owner switches a channel. Only browser push can be switched; in-app is always on.
create or replace function app.msg_save_channels(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_on     boolean;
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
  if jsonb_typeof(p_args -> 'push') is distinct from 'boolean' then
    perform app.jobs_fail('value_invalid', 'Switch browser push on or off.', '22023');
  end if;
  v_on := (p_args ->> 'push')::boolean;
  update public.tenant_settings set is_push_notifications_on = v_on where tenant_id = v_tenant;
  -- Alerts that were waiting while push was off are never pushed later (DL-2941, review S3): on
  -- either switch, everything not yet pushed counts as handled. The bell still shows them.
  update public.notifications set pushed_at = now()
  where tenant_id = v_tenant and pushed_at is null;
  return jsonb_build_object('is_push_on', v_on);
end;
$$;
revoke execute on function app.msg_save_channels(jsonb) from public, anon, authenticated;

-- The messaging door, plus "save_channels".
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
    else
      perform app.jobs_fail('value_invalid', 'Unknown messaging action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
end;
$$;
comment on function public.messaging_action(uuid, inet, text, jsonb) is
  'Server only: runs one messaging action as the person of a live session, logging the verified visitor address.';

-- ===========================================================================
-- 2. Bell notifications expire after 90 days
-- ===========================================================================

create index if not exists notifications_created_idx on public.notifications (created_at);

-- Removes bell notifications older than 90 days, in batches, at most 200,000 a run. Notifications
-- are reminders, not business records: what happened stays in the activity log and on the records.
create or replace function app.run_notification_cleanup(p_now timestamptz default now()) returns integer
language plpgsql security definer
set search_path = ''
as $$
declare
  v_total integer := 0;
  v_n     integer;
  v_round integer := 0;
begin
  loop
    v_round := v_round + 1;
    delete from public.notifications n
    where n.id in (select x.id from public.notifications x
                   where x.created_at < p_now - interval '90 days'
                   order by x.created_at
                   limit 10000
                   for update skip locked);
    get diagnostics v_n = row_count;
    v_total := v_total + v_n;
    exit when v_n < 10000 or v_round >= 20;
  end loop;
  return v_total;
end;
$$;
comment on function app.run_notification_cleanup(timestamptz) is
  'Daily (pg_cron homedesk-notification-cleanup): removes bell notifications older than 90 days (standard 11).';
revoke execute on function app.run_notification_cleanup(timestamptz) from public, anon, authenticated;

select cron.schedule('homedesk-notification-cleanup', '35 2 * * *', $$select app.run_notification_cleanup()$$);
