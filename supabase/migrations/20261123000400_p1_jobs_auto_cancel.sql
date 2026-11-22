-- P1 jobs 5/5: the daily auto-cancel of pending leads (Ibrahim, DL-011).
-- Tier C (destructive: cancels requests automatically).
--
-- Every day at the company's "auto-cancel time" (tenant_settings.pending_auto_cancel_at, in the
-- company's time zone, default 3:00 AM), every first entry still waiting as a Pending lead is
-- cancelled with the reason "Not confirmed in time", and the stage history records it as a system
-- event.
--
-- How it stays reliable: a scheduled database job (pg_cron) runs every minute. Each run works out,
-- per company, the most recent auto-cancel moment that has passed, and cancels pending leads
-- entered before it. That is naturally safe to repeat: a second run finds nothing left to do, and
-- if the scheduler was down for a while the next run catches up. A lead entered after the moment
-- waits for the next day's moment.

create extension if not exists pg_cron;

-- The most recent auto-cancel moment at or before p_now for a company.
create or replace function app.last_auto_cancel_moment(p_tenant_id uuid, p_now timestamptz default now()) returns timestamptz
language sql stable
set search_path = ''
as $$
  select case
           when ((p_now at time zone ts.time_zone)::date + ts.pending_auto_cancel_at) at time zone ts.time_zone <= p_now
             then ((p_now at time zone ts.time_zone)::date + ts.pending_auto_cancel_at) at time zone ts.time_zone
           else (((p_now at time zone ts.time_zone)::date - 1) + ts.pending_auto_cancel_at) at time zone ts.time_zone
         end
  from public.tenant_settings ts
  where ts.tenant_id = p_tenant_id
$$;

comment on function app.last_auto_cancel_moment(uuid, timestamptz) is
  'The latest daily auto-cancel time (tenant time zone) that has already passed at p_now.';

-- Cancels every pending lead entered before its company's latest auto-cancel moment.
-- Returns how many were cancelled. Server-only (the scheduler and tests call it).
create or replace function app.run_pending_lead_auto_cancel(p_now timestamptz default now()) returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_job    public.jobs;
  v_count  integer := 0;
  v_stage  uuid;
begin
  for v_job in
    select j.* from public.jobs j
    where j.is_pending_lead and j.cancelled_at is null
      and j.created_at < app.last_auto_cancel_moment(j.tenant_id, p_now)
    order by j.tenant_id, j.created_at
    for update skip locked
  loop
    v_stage := app.jobs_tag_stage(v_job.tenant_id, v_job.workspace_id, 'cancelled');
    update public.jobs
    set is_pending_lead = false, stage_id = v_stage, stage_changed_at = p_now,
        cancelled_at = p_now, cancelled_by = null, cancel_reason = 'pending_not_confirmed', cancel_reason_text = null
    where tenant_id = v_job.tenant_id and id = v_job.id;
    insert into public.job_stage_history (tenant_id, job_id, branch_id, event, from_stage_id, to_stage_id, reason, created_by, created_at)
    values (v_job.tenant_id, v_job.id, v_job.branch_id, 'auto_cancelled', null, v_stage, 'pending_not_confirmed', null, p_now);
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

comment on function app.run_pending_lead_auto_cancel(timestamptz) is
  'Daily auto-cancel of pending leads (DL-011). Run every minute by pg_cron; safe to repeat.';

revoke execute on function app.last_auto_cancel_moment(uuid, timestamptz), app.run_pending_lead_auto_cancel(timestamptz)
from public, anon, authenticated;
grant execute on function app.last_auto_cancel_moment(uuid, timestamptz), app.run_pending_lead_auto_cancel(timestamptz)
to service_role;

-- The schedule: every minute. Re-running this migration replaces the job of the same name.
select cron.schedule('homedesk-pending-lead-auto-cancel', '* * * * *',
                     $$select app.run_pending_lead_auto_cancel()$$);
