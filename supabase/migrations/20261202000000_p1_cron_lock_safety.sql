-- The every-minute background runs can no longer deadlock with a person's save (DL-1300 to DL-1306).
-- Tier C adjacent (changes three server-only functions that write jobs and notifications). Card
-- TC-P1M9-60.
--
-- What went wrong (CI, PR 57 and 92_order_uploads, "deadlock detected" at _fixtures.psql:480):
--   1. The test's transaction changed the login link of every staff member (a key change, so it
--      holds the strongest row lock on each staff row until it ends).
--   2. The pending-lead reminder run locked the pending lead PD-900001 with FOR UPDATE, then wrote
--      a bell notice for a staff member. The notice's foreign key needs a light "key share" lock on
--      that staff row, so the run waited for the test.
--   3. The test then wrote an incentive line for PD-900001. Its foreign key needs a key-share lock
--      on the job, which FOR UPDATE blocks, so the test waited for the run. A cycle: deadlock.
--
-- The same shape is possible with real people: a run holds a job, waits on any row a person's
-- open save holds, and that save then wants to point a new row at the job (a payment, an upload,
-- an assignment, a notice). Two changes remove it:
--
--   A. The runs lock a job with FOR NO KEY UPDATE instead of FOR UPDATE. That still stops two runs,
--      or a run and a person's change to the same job, from working on it at once, but it never
--      blocks a new row that merely points at the job (key share). Step 3 above can no longer wait.
--   B. Each job is handled in its own small sub-step with a short lock wait (200 ms, well below the
--      1 s deadlock check). If anything that step needs is held by someone else, the run gives up on
--      that job for this minute, undoes only that job's step (which also lets go of the job), and
--      moves on. The next minute's run picks it up again. All three runs were already safe to repeat.
--      So a run never waits long and never holds the job it is waiting about. In every ordinary case it
--      gives up before the deadlock check, so a person's save almost never fails (rare exception: locks
--      of jobs already finished are kept until the run ends; review S1 of PR 67, DL-1301).
--
-- Behaviour is otherwise unchanged: the same jobs are chosen in the same order, with the same
-- conditions, and the same rows are written.

-- ---------------------------------------------------------------------------
-- Daily auto-cancel of pending leads (first defined in 20261123000400).
-- ---------------------------------------------------------------------------
create or replace function app.run_pending_lead_auto_cancel(p_now timestamptz default now()) returns integer
language plpgsql
security definer
set search_path = ''
set lock_timeout = '200ms'
as $$
declare
  v_id     uuid;
  v_job    public.jobs;
  v_count  integer := 0;
  v_stage  uuid;
begin
  -- Candidates are read without a lock; each one is locked and checked again in its own step.
  for v_id in
    select j.id from public.jobs j
    where j.is_pending_lead and j.cancelled_at is null
      and j.created_at < app.last_auto_cancel_moment(j.tenant_id, p_now)
    order by j.tenant_id, j.created_at
  loop
    begin
      select j.* into v_job from public.jobs j
      where j.id = v_id and j.is_pending_lead and j.cancelled_at is null
        and j.created_at < app.last_auto_cancel_moment(j.tenant_id, p_now)
      for no key update skip locked;
      continue when not found;
      v_stage := app.jobs_tag_stage(v_job.tenant_id, v_job.workspace_id, 'cancelled');
      update public.jobs
      set is_pending_lead = false, stage_id = v_stage, stage_changed_at = p_now,
          cancelled_at = p_now, cancelled_by = null, cancel_reason = 'pending_not_confirmed', cancel_reason_text = null
      where tenant_id = v_job.tenant_id and id = v_job.id;
      insert into public.job_stage_history (tenant_id, job_id, branch_id, event, from_stage_id, to_stage_id, reason, created_by, created_at)
      values (v_job.tenant_id, v_job.id, v_job.branch_id, 'auto_cancelled', null, v_stage, 'pending_not_confirmed', null, p_now);
      v_count := v_count + 1;
    exception when lock_not_available or deadlock_detected then
      -- Someone else holds a row this job's cancel needs: leave it for the next minute.
      null;
    end;
  end loop;
  return v_count;
end;
$$;

comment on function app.run_pending_lead_auto_cancel(timestamptz) is
  'Daily auto-cancel of pending leads (DL-011). Run every minute by pg_cron; safe to repeat. Never waits more than 200 ms for a lock; a busy job waits for the next run (DL-1301).';

-- ---------------------------------------------------------------------------
-- Pending lead reminders (last defined in 20261123231000, review B2 grace kept).
-- ---------------------------------------------------------------------------
create or replace function app.run_pending_lead_reminders(p_now timestamptz default now()) returns integer
language plpgsql
security definer
set search_path = ''
set lock_timeout = '200ms'
as $$
declare
  v_id      uuid;
  v_lead    record;
  v_watcher uuid;
  v_count   integer := 0;
  v_n       integer;
begin
  for v_id in
    select j.id
    from public.jobs j
    join public.workspaces w on w.tenant_id = j.tenant_id and w.id = j.workspace_id
    where j.is_pending_lead and j.cancelled_at is null
      and w.is_pending_leads_on and w.is_pending_reminder_on and w.is_active
      and coalesce((select max(coalesce((n.params ->> 'at')::timestamptz, n.created_at)) from public.notifications n
                    where n.tenant_id = j.tenant_id and n.record_type = 'jobs' and n.record_id = j.id
                      and n.event_key in ('jobs.pending_lead_waiting', 'jobs.pending_lead_reminder')),
                   j.created_at)
          <= p_now - make_interval(mins => w.pending_reminder_minutes) + interval '20 seconds'
    order by j.tenant_id, j.created_at
  loop
    begin
      -- Lock and check again: a run that finished meanwhile has already reminded this lead.
      select j.tenant_id, j.id, j.branch_id, j.job_number, j.created_at, w.display_name, w.pending_reminder_minutes
      into v_lead
      from public.jobs j
      join public.workspaces w on w.tenant_id = j.tenant_id and w.id = j.workspace_id
      where j.id = v_id and j.is_pending_lead and j.cancelled_at is null
        and w.is_pending_leads_on and w.is_pending_reminder_on and w.is_active
        and coalesce((select max(coalesce((n.params ->> 'at')::timestamptz, n.created_at)) from public.notifications n
                      where n.tenant_id = j.tenant_id and n.record_type = 'jobs' and n.record_id = j.id
                        and n.event_key in ('jobs.pending_lead_waiting', 'jobs.pending_lead_reminder')),
                     j.created_at)
            <= p_now - make_interval(mins => w.pending_reminder_minutes) + interval '20 seconds'
      for no key update of j skip locked;
      continue when not found;
      v_n := 0;
      for v_watcher in select * from app.job_queue_watchers(v_lead.tenant_id, v_lead.branch_id) loop
        update public.notifications n set read_at = p_now
        where n.tenant_id = v_lead.tenant_id and n.recipient_staff_id = v_watcher
          and n.record_type = 'jobs' and n.record_id = v_lead.id and n.read_at is null
          and n.event_key in ('jobs.pending_lead_waiting', 'jobs.pending_lead_reminder');
        perform app.notify(v_lead.tenant_id, v_watcher, 'jobs.pending_lead_reminder',
                           jsonb_build_object('job_number', v_lead.job_number, 'workspace', v_lead.display_name,
                                              'at', p_now,
                                              'minutes', greatest(1, floor(extract(epoch from p_now - v_lead.created_at) / 60))::integer),
                           'jobs', v_lead.id, '/jobs/' || v_lead.id);
        v_n := v_n + 1;
      end loop;
      -- Counted only once the whole lead went through (a step given up is undone as a whole).
      v_count := v_count + v_n;
    exception when lock_not_available or deadlock_detected then
      -- A watcher's row or notice is held by someone else: this lead is reminded next minute,
      -- to every watcher at once (never to some of them twice).
      null;
    end;
  end loop;
  return v_count;
end;
$$;

comment on function app.run_pending_lead_reminders(timestamptz) is
  'Every minute: reminds the branch queue watchers of each pending lead waiting longer than its workspace interval (bell and push). Never waits more than 200 ms for a lock; a busy lead waits for the next run (DL-1302).';

-- ---------------------------------------------------------------------------
-- Delay alerts (first defined in 20261124900000). It takes no lock on jobs; its writes point at the
-- job and the recipients (key share). Each job's alert is now its own step with the short wait, so
-- the run cannot be part of a wait cycle either.
-- ---------------------------------------------------------------------------
create or replace function app.run_delay_alerts(p_now timestamptz default now()) returns integer
language plpgsql
security definer
set search_path = ''
set lock_timeout = '200ms'
as $$
declare
  v_count integer := 0;
  v_row   record;
  v_job   record;
  v_rcpt  uuid;
  v_n     integer;
begin
  for v_row in select * from app.delay_alert_due(p_now) loop
    begin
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
    exception when lock_not_available or deadlock_detected then
      -- The sent row is undone with the notices, so the job is alerted once, by the next run.
      null;
    end;
  end loop;
  return v_count;
end;
$$;

comment on function app.run_delay_alerts(timestamptz) is
  'Delay alerts (Phase 2 section 10): bell and push, once per job per kind, open time only. Run every minute by pg_cron; safe to repeat. Never waits more than 200 ms for a lock; a busy job is alerted by the next run (DL-1303).';
