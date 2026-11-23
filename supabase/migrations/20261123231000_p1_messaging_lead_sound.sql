-- P1 messaging: a sound for pending leads (DL-175, Ibrahim's request of 23 Nov 2026).
-- Tier C (schema of workspaces).
--
-- Per workspace, beside the Pending leads switch:
--   * is_pending_sound_on   - play a sound when a new pending lead arrives (default on)
--   * pending_sound         - which of HomeDesk's built-in sounds (made in the browser, no files
--                             from outside; the list lives in src/modules/messaging/sound/sounds.ts)
--   * pending_sound_volume  - 10 to 100 percent (default 80)
-- The repeating ping uses the reminder settings of DL-136 (is_pending_reminder_on and
-- pending_reminder_minutes): each reminder also plays the sound. Ibrahim asked for "every 1
-- minute" as a choice, so the interval now runs from 1 to 120 minutes.
-- Who may change them is unchanged: people with Manage settings (row level security on
-- workspaces and the settings door's column list).

alter table public.workspaces
  add column is_pending_sound_on  boolean  not null default true,
  add column pending_sound        text     not null default 'chime'
    check (pending_sound in ('chime', 'bell', 'ding', 'double_ping', 'marimba', 'xylophone',
                             'doorbell', 'rising', 'beacon', 'alarm', 'siren', 'soft_pulse')),
  add column pending_sound_volume smallint not null default 80
    check (pending_sound_volume between 10 and 100);

alter table public.workspaces drop constraint workspaces_pending_reminder_minutes_check;
alter table public.workspaces add constraint workspaces_pending_reminder_minutes_check
  check (pending_reminder_minutes between 1 and 120);

comment on column public.workspaces.is_pending_sound_on is
  'Play a sound on HomeDesk screens when a new pending lead arrives, and with each reminder (DL-175).';
comment on column public.workspaces.pending_sound is
  'Which built-in sound plays for pending leads (DL-175).';
comment on column public.workspaces.pending_sound_volume is
  'Volume of the pending lead sound, 10 to 100 percent (DL-175).';
comment on column public.workspaces.pending_reminder_minutes is
  'Minutes between pending lead reminders and their sound, 1 to 120 (DL-136, DL-175).';

-- Review B2: compare with a 20-second grace, so a run the scheduler starts a little early still
-- counts the interval as passed. Every 1 minute now rings every minute, not every 1 or 2.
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
          <= p_now - make_interval(mins => w.pending_reminder_minutes) + interval '20 seconds'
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
