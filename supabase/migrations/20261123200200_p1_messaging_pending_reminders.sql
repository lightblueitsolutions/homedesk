-- P1 messaging 3/3: repeated reminders while a pending lead keeps waiting (DL-136, Ibrahim's
-- requirement 5; the lead's instruction of 23 Nov 2026 on DL-135).
-- Tier C (schema, notifications, a database schedule).
--
-- Each workspace has a switch "Remind while a pending lead waits" (on by default) and the
-- minutes between reminders (default 10, from 2 to 120). A scheduled database job runs every
-- minute: for every lead still pending in a workspace with the switch on, when the last
-- "pending lead" notification for that lead is at least that many minutes old, everyone who
-- watches the branch's job queue gets a new one, which also goes out as a push. So the bell does
-- not fill up, a new reminder marks that person's earlier unread notices for the same lead as
-- read: each person has at most one unread pending-lead notice per lead. Reminders stop when the
-- lead is confirmed or cancelled (by staff or the nightly auto-cancel). Each reminder keeps the
-- moment of its run in params.at (equal to its created_at when the schedule runs it), so a run
-- for a given moment is repeatable in tests.

alter table public.workspaces
  add column is_pending_reminder_on   boolean  not null default true,
  add column pending_reminder_minutes smallint not null default 10
    check (pending_reminder_minutes between 2 and 120);

comment on column public.workspaces.is_pending_reminder_on is
  'When on, staff are reminded again and again while a pending lead keeps waiting (DL-136).';
comment on column public.workspaces.pending_reminder_minutes is
  'Minutes between pending lead reminders, 2 to 120 (DL-136).';

-- Finds the latest pending-lead notice of a job quickly.
create index notifications_record_idx on public.notifications (tenant_id, record_id, created_at desc)
  where record_type is not null;

-- Sends the reminders that are due. Returns how many notifications it made. Safe to repeat: a
-- second run within the interval finds nothing due. Server-only (the scheduler and tests).
create or replace function app.run_pending_lead_reminders(p_now timestamptz default now()) returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_lead    record;
  v_watcher uuid;
  v_count   integer := 0;
begin
  for v_lead in
    select j.tenant_id, j.id, j.branch_id, j.job_number, j.created_at, w.display_name, w.pending_reminder_minutes
    from public.jobs j
    join public.workspaces w on w.tenant_id = j.tenant_id and w.id = j.workspace_id
    where j.is_pending_lead and j.cancelled_at is null
      and w.is_pending_leads_on and w.is_pending_reminder_on and w.is_active
      and coalesce((select max(coalesce((n.params ->> 'at')::timestamptz, n.created_at)) from public.notifications n
                    where n.tenant_id = j.tenant_id and n.record_type = 'jobs' and n.record_id = j.id
                      and n.event_key in ('jobs.pending_lead_waiting', 'jobs.pending_lead_reminder')),
                   j.created_at)
          <= p_now - make_interval(mins => w.pending_reminder_minutes)
    order by j.tenant_id, j.created_at
    for update of j skip locked
  loop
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
      v_count := v_count + 1;
    end loop;
  end loop;
  return v_count;
end;
$$;

comment on function app.run_pending_lead_reminders(timestamptz) is
  'Repeated pending lead reminders (DL-136). Run every minute by pg_cron; safe to repeat.';

revoke execute on function app.run_pending_lead_reminders(timestamptz) from public, anon, authenticated;
grant execute on function app.run_pending_lead_reminders(timestamptz) to service_role;

-- The reminder also goes out as a push (requirement 5).
create or replace function app.push_events() returns text[]
language sql immutable
set search_path = ''
as $$
  select array['access.account_locked', 'jobs.pending_lead_waiting', 'jobs.pending_lead_reminder',
               'jobs.verification_needed', 'jobs.job_assigned', 'jobs.job_dispatched', 'jobs.cancel_requested',
               'jobs.job_cancelled', 'money.cash_overdue', 'money.driver_cash_over_limit', 'messaging.low_rating']
$$;

-- The schedule: every minute. Re-running this migration replaces the job of the same name.
select cron.schedule('homedesk-pending-lead-reminders', '* * * * *',
                     $$select app.run_pending_lead_reminders()$$);
