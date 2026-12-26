-- Nightly backup: what was copied, when, and whether it worked (audit DATA-01, DL-5230..5234).
-- The copies themselves are kept outside the database. No company's records are in these tables: file
-- places and counts only.

create table app.backup_runs (
  id            uuid primary key default gen_random_uuid(),
  started_at    timestamptz not null default clock_timestamp(),
  finished_at   timestamptz,
  ok            boolean not null default false,
  place         text not null default '' check (char_length(place) <= 200),
  -- The database part was saved, read back and counted. ok adds: and every stored file has a copy.
  database_saved boolean not null default false,
  size_bytes    bigint not null default 0 check (size_bytes >= 0),
  table_count   integer not null default 0 check (table_count >= 0),
  row_count     bigint not null default 0 check (row_count >= 0),
  files_copied  integer not null default 0 check (files_copied >= 0),
  files_waiting integer not null default 0 check (files_waiting >= 0),
  error_code    text not null default '' check (char_length(error_code) <= 100),
  -- The first stored file that could not be copied: bucket and number, no name.
  first_waiting text not null default '' check (char_length(first_waiting) <= 300)
);
comment on table app.backup_runs is 'One row for each nightly backup run (DL-5230). The backup outlives it by at most 30 days.';

-- Each stored file is copied once. When the file is gone from HomeDesk its copy stays 30 more days.
create table app.backup_files (
  place      text primary key check (char_length(place) between 1 and 300),
  copied_at  timestamptz not null default clock_timestamp(),
  -- Which passphrase locks the copy (a fingerprint). After a change every file is copied again.
  lock_id    text not null check (lock_id ~ '^[0-9a-f]{16}$'),
  gone_since timestamptz
);
comment on table app.backup_files is 'Copies of stored files kept outside the database, and since when the original is gone (DL-5232).';
create index backup_files_gone_idx on app.backup_files (gone_since) where gone_since is not null;

alter table app.backup_runs enable row level security;
alter table app.backup_files enable row level security;
revoke all on app.backup_runs, app.backup_files from public, anon, authenticated, service_role;

-- Backups are expected from the moment this migration is applied.
alter table app.job_health_state add column backup_expected_from timestamptz not null default now();

-- The nightly backup is started by the hosting service, not by the database's own scheduler, so its
-- gap is read from its own record. A night that fails or never starts is late after 26 hours.
create or replace function app.jobs_late(p_now timestamptz default now()) returns table (job text, last_good_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select e.job, g.end_time
  from app.job_expectations e
  cross join app.job_health_state s
  left join cron.job j on j.jobname = e.job and j.active
  left join lateral (
    -- Newest first by the primary key; 40,000 runs is more than two weeks of history.
    select d.end_time from cron.job_run_details d
    where d.jobid = j.jobid and d.status = 'succeeded'
      and d.runid > (select max(x.runid) - 40000 from cron.job_run_details x)
    order by d.runid desc limit 1
  ) g on true
  where j.jobid is null
     or greatest(coalesce(g.end_time, '-infinity'), s.watched_from) < p_now - e.max_gap
  union all
  -- Also when it never ran at all.
  select 'homedesk-nightly-backup', b.last_good
  from app.job_health_state s
  cross join (
    -- When the newest complete backup was taken, not when its last file was copied.
    select max(d.started_at) as last_good from app.backup_runs d
    where d.database_saved and exists (select 1 from app.backup_runs r where r.ok and r.place = d.place)
  ) b
  where greatest(b.last_good, s.backup_expected_from) < p_now - interval '26 hours'
  order by 1
$$;
revoke execute on function app.jobs_late(timestamptz) from public, anon, authenticated;
