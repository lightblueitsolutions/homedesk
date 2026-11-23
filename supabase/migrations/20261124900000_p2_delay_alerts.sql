-- Phase 2 step 10: delay alerts (Phase 2 document section 10) and open-hours timers (section 3.2).
-- Decisions DL-510 to DL-519.
--
--   1. app.branch_open_cutoff(branch, at, seconds): the latest moment before `at` that leaves exactly
--      `seconds` of the branch's opening time up to `at`. One call per branch turns "more than N open
--      hours ago" into a plain time comparison, so long lists never count open time row by row.
--   2. Delay alert settings: the Owner and anyone with "Manage settings" change them on Settings, Delay
--      alerts, through a server-only door that checks the permission again (Owner or "Manage settings").
--   3. The alert run, every minute by pg_cron. Once per job per alert kind and start time, for clocks
--      started since this step went live and in the last 60 days:
--        not_dispatched  a confirmed job not dispatched within N open minutes after it entered New
--        not_completed   a dispatched job not Completed within M open minutes after dispatch
--      Bell and push to the people the workspace setting names (assigned staff, branch managers,
--      receptionists). Each alert row stores what its count covered: start, end and open seconds.
--   4. Cash overdue (Phase 1 section 9.7) counts open hours of the branch where the cash was taken
--      (section 3.2, assumption 02-2).

-- ---------------------------------------------------------------------------
-- 1. Open-time cut-off
-- ---------------------------------------------------------------------------

-- The latest moment c <= p_at such that the branch was open for p_seconds between c and p_at.
-- Null when the branch was not open that long in the 400 days before p_at (or is not visible):
-- callers then treat everything as still inside the window. Company time zone; holidays and
-- closed days count zero. Runs as the caller; only the owner-run alert run and cash read call it.
create or replace function app.branch_open_cutoff(p_branch_id uuid, p_at timestamptz, p_seconds bigint)
returns timestamptz
language plpgsql stable
set search_path = ''
as $$
declare
  v_tz    text;
  v_need  numeric := greatest(coalesce(p_seconds, 0), 0);
  v_day   date;
  v_last  date;
  v_open  timestamptz;
  v_close timestamptz;
  v_len   numeric;
  r       record;
begin
  select ts.time_zone into v_tz
  from public.branches b join public.tenant_settings ts on ts.tenant_id = b.tenant_id
  where b.id = p_branch_id;
  if v_tz is null or p_at is null then
    return null;
  end if;
  if v_need = 0 then
    return p_at;
  end if;
  v_day := (p_at at time zone v_tz)::date;
  v_last := v_day - 400;
  while v_day >= v_last loop
    select h.is_open, h.opens_at, h.closes_at into r
    from public.branch_hours h
    where h.branch_id = p_branch_id and h.weekday = extract(isodow from v_day)::smallint;
    if found and r.is_open
       and not exists (select 1 from public.branch_holidays x where x.branch_id = p_branch_id and x.holiday_on = v_day) then
      v_open := (v_day + r.opens_at) at time zone v_tz;
      v_close := least((v_day + r.closes_at) at time zone v_tz, p_at);
      if v_close > v_open then
        v_len := extract(epoch from (v_close - v_open));
        if v_len >= v_need then
          return v_close - make_interval(secs => v_need);
        end if;
        v_need := v_need - v_len;
      end if;
    end if;
    v_day := v_day - 1;
  end loop;
  return null;
end;
$$;

comment on function app.branch_open_cutoff(uuid, timestamptz, bigint) is
  'Latest moment that leaves the given seconds of the branch''s opening time up to the given moment; null when not reached in 400 days.';

-- ---------------------------------------------------------------------------
-- 2. Delay alert settings change through one server-only door (like every Phase 2 table: users keep
--    read rights only). Acts as the person's live session, records the verified address, checks
--    "Manage settings" and every rule again. The step 1 activity trigger logs the change.
-- ---------------------------------------------------------------------------

-- A whole number of minutes from the screen within a range, else the given refusal key.
create or replace function app.delay_minutes(p_args jsonb, p_key text, p_lo int, p_hi int, p_fail text) returns smallint
language plpgsql volatile
set search_path = ''
as $$
declare
  v text := p_args ->> p_key;
begin
  if jsonb_typeof(p_args -> p_key) is distinct from 'number' or v !~ '^[0-9]{1,5}$' or v::int < p_lo or v::int > p_hi then
    perform app.admin_fail(p_fail, 'Minutes are out of range.');
  end if;
  return v::smallint;
end;
$$;

-- A switch from the screen: true or false, nothing else.
create or replace function app.delay_switch(p_args jsonb, p_key text) returns boolean
language plpgsql volatile
set search_path = ''
as $$
begin
  if jsonb_typeof(p_args -> p_key) is distinct from 'boolean' then
    perform app.admin_fail('value_invalid', 'Not valid.', '22023');
  end if;
  return (p_args ->> p_key)::boolean;
end;
$$;

-- save_settings: args id, dispatch_within_minutes (5-1440), complete_within_minutes (5-2880),
-- is_assigned_alerted, is_branch_manager_alerted, is_receptionist_alerted. Returns the id.
create or replace function app.delay_save_settings(p_args jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_id       uuid := nullif(p_args ->> 'id', '')::uuid;
  v_dispatch smallint;
  v_complete smallint;
  v_assigned boolean;
  v_managers boolean;
  v_reception boolean;
begin
  if not (app.is_owner() or app.has_permission('access.manage_settings'))
     or v_id is null
     or not exists (select 1 from public.delay_alert_settings d
                    where d.id = v_id and d.tenant_id = app.current_tenant_id()) then
    perform app.admin_fail('not_allowed', 'You cannot change delay alerts.', '42501');
  end if;
  v_dispatch := app.delay_minutes(p_args, 'dispatch_within_minutes', 5, 1440, 'dispatch_invalid');
  v_complete := app.delay_minutes(p_args, 'complete_within_minutes', 5, 2880, 'complete_invalid');
  v_assigned := app.delay_switch(p_args, 'is_assigned_alerted');
  v_managers := app.delay_switch(p_args, 'is_branch_manager_alerted');
  v_reception := app.delay_switch(p_args, 'is_receptionist_alerted');
  update public.delay_alert_settings d
     set dispatch_within_minutes = v_dispatch, complete_within_minutes = v_complete,
         is_assigned_alerted = v_assigned, is_branch_manager_alerted = v_managers,
         is_receptionist_alerted = v_reception
   where d.id = v_id and d.tenant_id = app.current_tenant_id();
  return jsonb_build_object('id', v_id);
end;
$$;

create or replace function public.delay_alerts_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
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
    when 'save_settings' then v_out := app.delay_save_settings(v);
    else perform app.admin_fail('value_invalid', 'Unknown action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  -- A malformed id from the screen is a refusal, not a server error.
  when invalid_text_representation or numeric_value_out_of_range then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$$;

comment on function public.delay_alerts_action(uuid, inet, text, jsonb) is
  'Server only: change a workspace''s delay alert limits and who is alerted, as the person of a live session, with the verified visitor address.';

-- ---------------------------------------------------------------------------
-- 3. Delay alerts
-- ---------------------------------------------------------------------------

-- One row per alert sent (also when the workspace alerts nobody), so a job is alerted once per kind
-- and start. A job dispatched again gets a new dispatch time and so a new "not completed" alert.
-- What the count covered is kept: from started_at to counted_until, open_seconds of opening time.
create table app.delay_alerts_sent (
  tenant_id       uuid not null,
  job_id          uuid not null,
  kind            text not null check (kind in ('not_dispatched', 'not_completed')),
  started_at      timestamptz not null,
  branch_id       uuid not null,
  stage_id        uuid not null,
  limit_minutes   smallint not null,
  counted_until   timestamptz not null,
  open_seconds    bigint not null,
  recipients      integer not null,
  sent_at         timestamptz not null default now(),
  primary key (tenant_id, job_id, kind, started_at)
);

revoke all on app.delay_alerts_sent from public, anon, authenticated;
grant select on app.delay_alerts_sent to service_role;

-- When delay alerts went live in this database. Only clocks started from then on alert, so jobs
-- forgotten before this step do not flood the bell on its first run (DL-514). One row.
create table app.delay_alerts_live (
  is_single boolean primary key default true check (is_single),
  live_from timestamptz not null default now()
);
insert into app.delay_alerts_live default values;
revoke all on app.delay_alerts_live from public, anon, authenticated;
grant select on app.delay_alerts_live to service_role;

comment on table app.delay_alerts_sent is
  'Delay alerts sent: once per job, kind and start. Stores what the open-time count covered.';

-- When a job entered New: its confirmation (a pending lead) or its first entry.
create or replace function app.delay_new_at(p_tenant_id uuid, p_job_id uuid, p_created_at timestamptz)
returns timestamptz
language sql stable
set search_path = ''
as $$
  select coalesce(
    (select max(h.created_at) from public.job_stage_history h
     where h.tenant_id = p_tenant_id and h.job_id = p_job_id and h.event = 'confirmed'),
    (select min(h.created_at) from public.job_stage_history h
     where h.tenant_id = p_tenant_id and h.job_id = p_job_id and h.event = 'entered'),
    p_created_at)
$$;

-- Jobs that are late now and not yet alerted for this kind and start. Looks back 7 days (DL-514), so
-- old, forgotten jobs do not all alert at once.
create or replace function app.delay_alert_due(p_now timestamptz default now())
returns table (tenant_id uuid, job_id uuid, kind text, started_at timestamptz, branch_id uuid, stage_id uuid,
               limit_minutes smallint)
language sql stable
set search_path = ''
as $$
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
      -- Bounded by when the clock can have started, never by when the job was entered (a job booked
      -- months ahead alerts on its day): 60 days is longer than the largest limit (2,880 open
      -- minutes) takes at even 48 open minutes a day (DL-514).
      and (   (j.dispatched_at is null and j.requested_on >= (p_now at time zone ts.time_zone)::date - 60)
           or j.dispatched_at > p_now - interval '60 days')
  ),
  late as (
    -- Not dispatched: confirmed, at the customer's home, not deferred, due today or earlier; the clock
    -- starts when it entered New, or when its requested day began if that is later.
    select o.tenant_id, o.id as job_id, 'not_dispatched'::text as kind,
           greatest(app.delay_new_at(o.tenant_id, o.id, o.created_at),
                    coalesce((o.requested_on::timestamp at time zone o.time_zone), '-infinity'::timestamptz)) as started_at,
           o.branch_id, o.stage_id, o.dispatch_within_minutes as limit_minutes
    from open_jobs o
    where o.dispatched_at is null and o.is_at_customer_home and not o.is_deferred
      and o.tag in ('new', 'verification', 'ready', 'on_hold')
      and (o.requested_on is null or o.requested_on <= (p_now at time zone o.time_zone)::date)
    union all
    -- Not completed: the clock starts at dispatch.
    select o.tenant_id, o.id, 'not_completed', o.dispatched_at, o.branch_id, o.stage_id, o.complete_within_minutes
    from open_jobs o
    where o.dispatched_at is not null
  ),
  candidates as (
    select l.* from late l
    where l.started_at > p_now - interval '60 days'
      and l.started_at >= (select v.live_from from app.delay_alerts_live v)
      -- Open time is never more than wall time: only these can be late.
      and l.started_at <= p_now - make_interval(mins => l.limit_minutes)
      and not exists (select 1 from app.delay_alerts_sent a
                      where a.tenant_id = l.tenant_id and a.job_id = l.job_id and a.kind = l.kind
                        and a.started_at = l.started_at)
  ),
  cutoffs as (
    select c.branch_id, c.limit_minutes, app.branch_open_cutoff(c.branch_id, p_now, c.limit_minutes::bigint * 60) as cut
    from (select distinct branch_id, limit_minutes from candidates) c
  )
  select c.tenant_id, c.job_id, c.kind, c.started_at, c.branch_id, c.stage_id, c.limit_minutes
  from candidates c
  join cutoffs k on k.branch_id = c.branch_id and k.limit_minutes = c.limit_minutes
  where k.cut is not null and c.started_at <= k.cut
$$;

comment on function app.delay_alert_due(timestamptz) is
  'Jobs past their delay limit in open time and not yet alerted (Phase 2 section 10).';

-- Who the workspace's setting alerts for a job: assigned staff, branch managers, receptionists of
-- the branch. Active staff only.
create or replace function app.delay_alert_recipients(p_job_id uuid) returns setof uuid
language sql stable
set search_path = ''
as $$
  with j as (select * from public.jobs where id = p_job_id),
  d as (select s.* from public.delay_alert_settings s join j on s.tenant_id = j.tenant_id and s.workspace_id = j.workspace_id)
  select x.id from (
    select a.staff_id as id from public.job_assignments a join j on a.tenant_id = j.tenant_id and a.job_id = j.id
    where a.removed_at is null and (select is_assigned_alerted from d)
    union
    select j.driver_staff_id from j where j.driver_staff_id is not null and (select is_assigned_alerted from d)
    union
    select m from j cross join lateral app.money_branch_managers(j.tenant_id, j.branch_id) m
    where (select is_branch_manager_alerted from d)
    union
    select sp.id from j
    join public.staff_branches sb on sb.tenant_id = j.tenant_id and sb.branch_id = j.branch_id and sb.is_active
    join public.staff_profiles sp on sp.tenant_id = sb.tenant_id and sp.id = sb.staff_id
    join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id and r.is_active
    where r.base_key = 'receptionist' and (select is_receptionist_alerted from d)
  ) x
  join public.staff_profiles s on s.id = x.id and s.status = 'active'
$$;

-- The run. Safe to repeat: the sent row is written first, so a job is never alerted twice.
create or replace function app.run_delay_alerts(p_now timestamptz default now()) returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer := 0;
  v_row   record;
  v_job   record;
  v_rcpt  uuid;
  v_n     integer;
begin
  for v_row in select * from app.delay_alert_due(p_now) loop
    select j.job_number, w.display_name into v_job
    from public.jobs j join public.workspaces w on w.tenant_id = j.tenant_id and w.id = j.workspace_id
    where j.id = v_row.job_id;
    v_n := 0;
    insert into app.delay_alerts_sent (tenant_id, job_id, kind, started_at, branch_id, stage_id, limit_minutes,
                                       counted_until, open_seconds, recipients)
    values (v_row.tenant_id, v_row.job_id, v_row.kind, v_row.started_at, v_row.branch_id, v_row.stage_id,
            v_row.limit_minutes, p_now, coalesce(app.branch_open_seconds(v_row.branch_id, v_row.started_at, p_now), 0), 0)
    on conflict do nothing;
    continue when not found;
    for v_rcpt in select * from app.delay_alert_recipients(v_row.job_id) loop
      perform app.notify(v_row.tenant_id, v_rcpt,
                         case v_row.kind when 'not_dispatched' then 'jobs.delay_not_dispatched' else 'jobs.delay_not_completed' end,
                         jsonb_build_object('job_number', v_job.job_number, 'workspace', v_job.display_name,
                                            'minutes', v_row.limit_minutes),
                         'jobs', v_row.job_id, '/jobs/' || v_row.job_id);
      v_n := v_n + 1;
    end loop;
    update app.delay_alerts_sent set recipients = v_n
    where tenant_id = v_row.tenant_id and job_id = v_row.job_id and kind = v_row.kind and started_at = v_row.started_at;
    v_count := v_count + v_n;
  end loop;
  return v_count;
end;
$$;

comment on function app.run_delay_alerts(timestamptz) is
  'Delay alerts (Phase 2 section 10): bell and push, once per job per kind, open time only. Run every minute by pg_cron; safe to repeat.';

-- Delay alerts also go out as a push (section 10 "bell + push").
create or replace function app.push_events() returns text[]
language sql immutable
set search_path = ''
as $$
  select array['access.account_locked', 'jobs.pending_lead_waiting', 'jobs.pending_lead_reminder',
               'jobs.verification_needed', 'jobs.job_assigned', 'jobs.job_dispatched', 'jobs.cancel_requested',
               'jobs.job_cancelled', 'jobs.delay_not_dispatched', 'jobs.delay_not_completed',
               'money.cash_overdue', 'money.driver_cash_over_limit', 'messaging.low_rating']
$$;

-- ---------------------------------------------------------------------------
-- 4. Cash overdue counts open hours (section 3.2). Same result shape as Phase 1; only "recent"
--    changes: cash taken after the branch's open-time cut-off for the overdue hours.
-- ---------------------------------------------------------------------------

create or replace function app.money_staff_cash(p_tenant_id uuid, p_staff_id uuid, p_now timestamptz default now(),
  out cash_in_hand_amount numeric, out overdue_amount numeric, out oldest_collected_at timestamptz)
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_hours   integer;
  v_recent  numeric;
  v_running numeric := 0;
  v_row     record;
begin
  select ts.cash_overdue_after_hours into v_hours from public.tenant_settings ts where ts.tenant_id = p_tenant_id;
  with mine as (
    select p.branch_id, p.created_at, p.signed_amount from public.payments p
    where p.tenant_id = p_tenant_id and p.collected_by_staff_id = p_staff_id and p.is_cash_like and not p.is_desk_collection
  ),
  cut as (
    select b.branch_id, app.branch_open_cutoff(b.branch_id, p_now, coalesce(v_hours, 12)::bigint * 3600) as at
    from (select distinct branch_id from mine) b
  )
  select coalesce(sum(m.signed_amount), 0),
         coalesce(sum(m.signed_amount) filter (where m.created_at > coalesce(c.at, '-infinity'::timestamptz)), 0)
    into cash_in_hand_amount, v_recent
  from mine m left join cut c on c.branch_id = m.branch_id;
  cash_in_hand_amount := cash_in_hand_amount - coalesce((
    select sum(case when h.kind = 'reverse' then -h.amount else h.amount end)
    from public.cash_handovers h where h.tenant_id = p_tenant_id and h.from_staff_id = p_staff_id), 0);
  overdue_amount := greatest(0, cash_in_hand_amount - greatest(v_recent, 0));
  oldest_collected_at := null;
  if cash_in_hand_amount > 0 then
    -- Walk back from the newest cash until the amount in hand is covered: that payment is the oldest held.
    for v_row in
      select p.created_at, p.signed_amount from public.payments p
      where p.tenant_id = p_tenant_id and p.collected_by_staff_id = p_staff_id and p.is_cash_like and not p.is_desk_collection
      order by p.created_at desc, p.id desc
    loop
      v_running := v_running + v_row.signed_amount;
      oldest_collected_at := v_row.created_at;
      exit when v_running >= cash_in_hand_amount;
    end loop;
  end if;
end;
$$;

comment on function app.money_staff_cash(uuid, uuid, timestamptz) is
  'Cash in hand of a staff member, the overdue part of it (older than the overdue hours in the branch''s open time), and when the oldest cash still held was collected.';

-- ---------------------------------------------------------------------------
-- Rights and schedule
-- ---------------------------------------------------------------------------

revoke execute on function
  app.delay_new_at(uuid, uuid, timestamptz), app.delay_alert_due(timestamptz), app.delay_alert_recipients(uuid),
  app.run_delay_alerts(timestamptz), app.delay_minutes(jsonb, text, int, int, text), app.delay_switch(jsonb, text),
  app.delay_save_settings(jsonb)
from public, anon, authenticated;
-- The door is for the server only (it checks the live session itself).
revoke execute on function public.delay_alerts_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.delay_alerts_action(uuid, inet, text, jsonb) to service_role;
-- Only the alert run and the cash read (both owner-run) use the cut-off; signed-in people do not need it.
revoke execute on function app.branch_open_cutoff(uuid, timestamptz, bigint) from public, anon, authenticated;
grant execute on all functions in schema app to service_role;

select cron.schedule('homedesk-delay-alerts', '* * * * *', $$select app.run_delay_alerts()$$);
