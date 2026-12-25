-- Standard 6.1 §13.3 (A24, B9, C7): scheduled jobs use 10% or less of database time (DL-3600..3605).
--
-- Before: the one every-minute run (DL-2832) still did the full delay-alert search every minute
-- whenever any order was open, and the day-end close search whenever any company had it on. On the
-- sandbox that was about 95 ms a minute on a fresh connection, about 80% of all database time,
-- while it found nothing to send on almost every minute.
--
-- Now each part remembers the earliest moment anything it watches could next be due, worked out
-- at the end of its last full run, and every other minute is one small read:
--   * delay alerts: for each open order not yet alerted, its limit counted from its clock start;
--     when the wall clock has passed that but open hours have not, the open seconds still missing
--     (open time grows at most one second a second, so it cannot be due earlier);
--   * pending leads: the next daily cancel moment after each lead, and each lead's next reminder;
--   * day-end close: the hour after today's close moment runs every minute, as before; otherwise
--     the next close moment.
-- A part also runs in full when anything it reads was changed since the last minute's check
-- (orders, workspaces, stages, company and branch settings, hours, holidays; two minutes of margin
-- for a save still in progress), when the clock went backwards (tests), and at least every 30
-- minutes whatever happens (a safety net, never the normal path).
-- The run functions themselves are unchanged: same alerts, same once-only rows, same lock rules.

-- ------------------------------------------------------------------ the remembered moments (DL-3600)
create table if not exists app.every_minute_state (
  id            boolean primary key default true check (id),
  checked_at    timestamptz,          -- wall clock (now()) of the last check
  last_run_for  timestamptz,          -- p_now of the last check
  delay_next    timestamptz,          -- earliest moment a delay alert could be due
  delay_full_at timestamptz,          -- p_now of the last full delay run
  pending_next  timestamptz,
  pending_full_at timestamptz,
  close_next    timestamptz,
  close_full_at timestamptz
);
comment on table app.every_minute_state is
  'One row: when each part of the every-minute run could next have work (standard 6.1 §13.3 C7, DL-3600). Written only by app.run_every_minute.';
alter table app.every_minute_state enable row level security;
revoke all on app.every_minute_state from public, anon, authenticated;
insert into app.every_minute_state (id) values (true) on conflict do nothing;

-- Index so the "changed since" probe on orders reads a few index entries, never the table (DL-3601).
create index if not exists jobs_updated_at_idx on public.jobs (updated_at);
-- Partial indexes for the "is there anything at all" probes (standard 6.1 §13.3 C7).
create index if not exists jobs_open_orders_idx on public.jobs (tenant_id)
  where completed_at is null and cancelled_at is null and not is_pending_lead;
create index if not exists jobs_waiting_leads_idx on public.jobs (tenant_id, created_at)
  where is_pending_lead and cancelled_at is null;

-- ------------------------------------------------------------------ delay alerts: next possible moment
create or replace function app.delay_alert_next_due(p_now timestamptz default now()) returns timestamptz
language plpgsql
stable
set search_path = ''
as $$
#variable_conflict use_column
begin
  -- The same open orders and clock starts as app.delay_alert_due, without the "already late"
  -- and "requested day has come" filters: a later requested day only starts the clock later.
  return (
    with open_jobs as (
      select j.*, s.tag, ts.time_zone, d.dispatch_within_minutes, d.complete_within_minutes
      from public.jobs j
      join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id
      join public.tenant_settings ts on ts.tenant_id = j.tenant_id
      join public.delay_alert_settings d on d.tenant_id = j.tenant_id and d.workspace_id = j.workspace_id
      join public.workspaces w on w.tenant_id = j.tenant_id and w.id = j.workspace_id and w.is_active
      join public.branches b on b.tenant_id = j.tenant_id and b.id = j.branch_id and b.is_active
      where j.completed_at is null and j.cancelled_at is null and not j.is_pending_lead
        and s.tag not in ('completed', 'cancelled')
        and (   (j.dispatched_at is null and j.requested_on >= (p_now at time zone ts.time_zone)::date - 60)
             or j.dispatched_at > p_now - interval '60 days')
    ),
    clocks as (
      select o.tenant_id, o.id as job_id, 'not_dispatched'::text as kind,
             greatest(app.delay_new_at(o.tenant_id, o.id, o.created_at),
                      coalesce((o.requested_on::timestamp at time zone o.time_zone), '-infinity'::timestamptz)) as started_at,
             o.branch_id, o.dispatch_within_minutes as limit_minutes
      from open_jobs o
      where o.dispatched_at is null and o.is_at_customer_home and not o.is_deferred
        and o.tag in ('new', 'verification', 'ready', 'on_hold')
      union all
      select o.tenant_id, o.id, 'not_completed', o.dispatched_at, o.branch_id, o.complete_within_minutes
      from open_jobs o
      where o.dispatched_at is not null
    ),
    waiting as (
      select c.* from clocks c
      where c.started_at > p_now - interval '60 days'
        and c.started_at >= (select v.live_from from app.delay_alerts_live v)
        and not exists (select 1 from app.delay_alerts_sent a
                        where a.tenant_id = c.tenant_id and a.job_id = c.job_id and a.kind = c.kind
                          and a.started_at = c.started_at)
    )
    select min(case
                 when c.started_at + make_interval(mins => c.limit_minutes) > p_now
                   then c.started_at + make_interval(mins => c.limit_minutes)
                 -- Late by the wall clock, not yet by open hours: the open seconds still missing.
                 else p_now + make_interval(secs => greatest(0, c.limit_minutes::bigint * 60
                        - coalesce(app.branch_open_seconds(c.branch_id, c.started_at, p_now), 0)))
               end)
    from waiting c
  );
end;
$$;
comment on function app.delay_alert_next_due(timestamptz) is
  'Earliest moment any delay alert could be due (never later than the real one); null when no order is waiting. Standard 6.1 §13.3 C7, DL-3602.';
revoke execute on function app.delay_alert_next_due(timestamptz) from public, anon, authenticated;

-- ------------------------------------------------------------------ pending leads: next possible moment
create or replace function app.pending_lead_next_due(p_now timestamptz default now()) returns timestamptz
language plpgsql
stable
set search_path = ''
as $$
#variable_conflict use_column
begin
  return (
    select min(x.at) from (
      -- Daily cancel: due now when the last moment is after the lead, else at the next moment.
      select case
               when j.created_at < app.last_auto_cancel_moment_ws(j.tenant_id, j.workspace_id, p_now) then p_now
               else app.last_auto_cancel_moment_ws(j.tenant_id, j.workspace_id, p_now + interval '1 day')
             end as at
      from public.jobs j
      where j.is_pending_lead and j.cancelled_at is null
      union all
      -- Reminder: the same moment app.run_pending_lead_reminders waits for.
      select coalesce((select max(coalesce((n.params ->> 'at')::timestamptz, n.created_at)) from public.notifications n
                       where n.tenant_id = j.tenant_id and n.record_type = 'jobs' and n.record_id = j.id
                         and n.event_key in ('jobs.pending_lead_waiting', 'jobs.pending_lead_reminder')),
                      j.created_at)
             + make_interval(mins => w.pending_reminder_minutes) - interval '20 seconds'
      from public.jobs j
      join public.workspaces w on w.tenant_id = j.tenant_id and w.id = j.workspace_id
      where j.is_pending_lead and j.cancelled_at is null
        and w.is_pending_leads_on and w.is_pending_reminder_on and w.is_active
    ) x
  );
end;
$$;
comment on function app.pending_lead_next_due(timestamptz) is
  'Earliest moment a pending lead could be cancelled or reminded; null when none is pending. Standard 6.1 §13.3 C7, DL-3602.';
revoke execute on function app.pending_lead_next_due(timestamptz) from public, anon, authenticated;

-- ------------------------------------------------------------------ day-end close: next possible moment
create or replace function app.order_auto_close_next_due(p_now timestamptz default now()) returns timestamptz
language plpgsql
stable
set search_path = ''
as $$
#variable_conflict use_column
begin
  return (
    select min(case
                 -- Inside the hour after today's moment the close runs every minute, as before.
                 when p_now < app.last_auto_close_moment(ts.tenant_id, p_now) + interval '1 hour' then p_now
                 else app.last_auto_close_moment(ts.tenant_id, p_now + interval '1 day')
               end)
    from public.tenant_settings ts
    where ts.is_auto_close_on
  );
end;
$$;
comment on function app.order_auto_close_next_due(timestamptz) is
  'Earliest moment the day-end close could have work; null when no company has it on. Standard 6.1 §13.3 C7, DL-3602.';
revoke execute on function app.order_auto_close_next_due(timestamptz) from public, anon, authenticated;

-- ------------------------------------------------------------------ anything the parts read changed?
create index if not exists jobs_created_at_idx on public.jobs (created_at);
create or replace function app.every_minute_changed(p_since timestamptz) returns boolean
language plpgsql
stable
set search_path = ''
as $$
begin
  -- A new row carries created_at only (updated_at stays empty until its first change), so both are
  -- asked. Deleted holidays are caught by app.tg_every_minute_wake.
  return exists (select 1 from public.jobs x where x.updated_at > p_since)
      or exists (select 1 from public.jobs x where x.created_at > p_since)
      or exists (select 1 from public.workspaces x where x.updated_at > p_since)
      or exists (select 1 from public.workspaces x where x.created_at > p_since)
      or exists (select 1 from public.workspace_stages x where x.updated_at > p_since)
      or exists (select 1 from public.workspace_stages x where x.created_at > p_since)
      or exists (select 1 from public.tenant_settings x where x.updated_at > p_since)
      or exists (select 1 from public.tenant_settings x where x.created_at > p_since)
      or exists (select 1 from public.delay_alert_settings x where x.updated_at > p_since)
      or exists (select 1 from public.delay_alert_settings x where x.created_at > p_since)
      or exists (select 1 from public.branches x where x.updated_at > p_since)
      or exists (select 1 from public.branches x where x.created_at > p_since)
      or exists (select 1 from public.branch_hours x where x.updated_at > p_since)
      or exists (select 1 from public.branch_hours x where x.created_at > p_since)
      or exists (select 1 from public.branch_holidays x where x.updated_at > p_since)
      or exists (select 1 from public.branch_holidays x where x.created_at > p_since);
end;
$$;
revoke execute on function app.every_minute_changed(timestamptz) from public, anon, authenticated;

-- A deleted holiday opens the branch for longer, so the next run looks again in full (DL-3603).
create or replace function app.tg_every_minute_wake() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update app.every_minute_state set delay_next = null, delay_full_at = null where id;
  return null;
end;
$$;
revoke execute on function app.tg_every_minute_wake() from public, anon, authenticated;
drop trigger if exists branch_holidays_every_minute_wake on public.branch_holidays;
create trigger branch_holidays_every_minute_wake after delete on public.branch_holidays
  for each statement execute function app.tg_every_minute_wake();

-- ------------------------------------------------------------------ the every-minute run (DL-3604)
create or replace function app.run_every_minute(p_now timestamptz default now()) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_out     jsonb := '{}'::jsonb;
  v_st      app.every_minute_state;
  v_all     boolean;
  v_ceiling constant interval := interval '30 minutes';
begin
  select s.* into v_st from app.every_minute_state s where s.id;
  -- Everything runs in full: first run, the clock went backwards (tests), or something changed.
  v_all := v_st.checked_at is null
        or v_st.last_run_for is null or p_now < v_st.last_run_for
        or app.every_minute_changed(v_st.checked_at - interval '2 minutes');

  if v_all or v_st.pending_full_at is null
     or p_now >= v_st.pending_next or p_now >= v_st.pending_full_at + v_ceiling then
    if exists (select 1 from public.jobs j where j.is_pending_lead and j.cancelled_at is null) then
      begin
        v_out := v_out || jsonb_build_object('auto_cancel', app.run_pending_lead_auto_cancel(p_now));
      exception when others then
        raise warning 'run_pending_lead_auto_cancel failed: % (%)', sqlerrm, sqlstate;
      end;
      begin
        v_out := v_out || jsonb_build_object('reminders', app.run_pending_lead_reminders(p_now));
      exception when others then
        raise warning 'run_pending_lead_reminders failed: % (%)', sqlerrm, sqlstate;
      end;
    end if;
    v_st.pending_next := app.pending_lead_next_due(p_now);
    v_st.pending_full_at := p_now;
  end if;

  if v_all or v_st.delay_full_at is null
     or p_now >= v_st.delay_next or p_now >= v_st.delay_full_at + v_ceiling then
    if exists (select 1 from public.jobs j
               where j.completed_at is null and j.cancelled_at is null and not j.is_pending_lead) then
      begin
        v_out := v_out || jsonb_build_object('delay_alerts', app.run_delay_alerts(p_now));
      exception when others then
        raise warning 'run_delay_alerts failed: % (%)', sqlerrm, sqlstate;
      end;
    end if;
    v_st.delay_next := app.delay_alert_next_due(p_now);
    v_st.delay_full_at := p_now;
  end if;

  -- Day-end auto-close of orders (DL-2520, PR 129): only while some company has it switched on.
  if v_all or v_st.close_full_at is null
     or p_now >= v_st.close_next or p_now >= v_st.close_full_at + v_ceiling then
    if exists (select 1 from public.tenant_settings ts where ts.is_auto_close_on) then
      begin
        v_out := v_out || jsonb_build_object('auto_close', app.run_order_auto_close(p_now));
      exception when others then
        raise warning 'run_order_auto_close failed: % (%)', sqlerrm, sqlstate;
      end;
    end if;
    v_st.close_next := app.order_auto_close_next_due(p_now);
    v_st.close_full_at := p_now;
  end if;

  update app.every_minute_state s
  set checked_at = now(), last_run_for = p_now,
      delay_next = v_st.delay_next, delay_full_at = v_st.delay_full_at,
      pending_next = v_st.pending_next, pending_full_at = v_st.pending_full_at,
      close_next = v_st.close_next, close_full_at = v_st.close_full_at
  where s.id;
  return v_out;
end;
$$;

comment on function app.run_every_minute(timestamptz) is
  'Every minute (pg_cron homedesk-every-minute): pending lead auto-cancel and reminders, delay alerts and the day-end close of orders in one connection; each part runs in full only when something could be due, something it reads changed, or 30 minutes passed (DL-2832, standard 6.1 §13.3 C7, DL-3604).';

revoke execute on function app.run_every_minute(timestamptz) from public, anon, authenticated;
