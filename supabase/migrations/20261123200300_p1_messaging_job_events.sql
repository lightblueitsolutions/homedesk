-- P1 messaging 4/4: notifications that follow the job (review of PR 20, S2 and S4).
-- Tier C (notifications).
--
-- 1. A pending lead's notices ("Pending lead waiting" and the reminders, DL-136) are marked read
--    for everyone as soon as the lead stops being pending: confirmed by staff, cancelled, or
--    cancelled by the nightly auto-cancel. So the bell count, the large alert on every screen and
--    a push opened later only ever point at leads that are still waiting (requirement 5).
-- 2. "Job dispatched to you" (Phase 1 section 11.4, Bell + push): when a job moves into the
--    workspace's Dispatched stage, the assigned person, the accompanying team and the staff
--    driver are told, except the person who dispatched it.

create or replace function app.tg_jobs_lead_notices_read() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.is_pending_lead and old.cancelled_at is null
     and (not new.is_pending_lead or new.cancelled_at is not null) then
    update public.notifications n set read_at = now()
    where n.tenant_id = new.tenant_id and n.record_type = 'jobs' and n.record_id = new.id and n.read_at is null
      and n.event_key in ('jobs.pending_lead_waiting', 'jobs.pending_lead_reminder');
  end if;
  return null;
end;
$$;

create trigger jobs_lead_notices_read after update of is_pending_lead, cancelled_at on public.jobs
  for each row execute function app.tg_jobs_lead_notices_read();

create or replace function app.tg_jobs_dispatched_notify() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_who uuid;
  v_me  uuid := app.current_staff_id();
begin
  if new.stage_id is not distinct from old.stage_id or new.cancelled_at is not null then
    return null;
  end if;
  if not exists (select 1 from public.workspace_stages s
                 where s.tenant_id = new.tenant_id and s.id = new.stage_id and s.tag = 'dispatched') then
    return null;
  end if;
  for v_who in
    select distinct x.staff_id from (
      select a.staff_id from public.job_assignments a
      where a.tenant_id = new.tenant_id and a.job_id = new.id and a.removed_at is null
      union
      select new.driver_staff_id) x
    join public.staff_profiles sp on sp.tenant_id = new.tenant_id and sp.id = x.staff_id and sp.status = 'active'
    where x.staff_id is not null and x.staff_id is distinct from v_me
  loop
    perform app.notify(new.tenant_id, v_who, 'jobs.job_dispatched', jsonb_build_object('job_number', new.job_number),
                       'jobs', new.id, '/field/jobs/' || new.id);
  end loop;
  return null;
end;
$$;

create trigger jobs_dispatched_notify after update of stage_id on public.jobs
  for each row execute function app.tg_jobs_dispatched_notify();

revoke execute on function app.tg_jobs_lead_notices_read(), app.tg_jobs_dispatched_notify()
from public, anon, authenticated;

-- Notices of leads that already stopped waiting (before this change) are marked read now.
update public.notifications n set read_at = now()
from public.jobs j
where n.tenant_id = j.tenant_id and n.record_type = 'jobs' and n.record_id = j.id and n.read_at is null
  and n.event_key in ('jobs.pending_lead_waiting', 'jobs.pending_lead_reminder')
  and (not j.is_pending_lead or j.cancelled_at is not null);
