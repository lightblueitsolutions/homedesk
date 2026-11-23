-- P1 messaging: a sound for pending leads (DL-170, Ibrahim's request of 23 Nov 2026).
-- Tier C (schema of workspaces).
--
-- Per workspace, beside the Pending leads switch:
--   * is_pending_sound_on   - play a sound when a new pending lead arrives (default on)
--   * pending_sound         - which of HomeDesk's built-in sounds (made in the browser, no files
--                             from outside; the list lives in src/modules/messaging/sounds.ts)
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
  'Play a sound on HomeDesk screens when a new pending lead arrives, and with each reminder (DL-170).';
comment on column public.workspaces.pending_sound is
  'Which built-in sound plays for pending leads (DL-170).';
comment on column public.workspaces.pending_sound_volume is
  'Volume of the pending lead sound, 10 to 100 percent (DL-170).';
comment on column public.workspaces.pending_reminder_minutes is
  'Minutes between pending lead reminders and their sound, 1 to 120 (DL-136, DL-170).';
