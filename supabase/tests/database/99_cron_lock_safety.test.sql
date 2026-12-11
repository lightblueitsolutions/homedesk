-- The every-minute background runs never deadlock with a person's save (DL-1300 to DL-1306).
-- The two-connection proof is in scripts/db-race-test.mjs (races 16 and 17); these checks keep the
-- three rules in place for every later change to the runs.
begin;
\ir _fixtures.psql

select plan(16);

create temp table cron_runs (fn text primary key);
insert into cron_runs values ('run_pending_lead_auto_cancel'), ('run_pending_lead_reminders'), ('run_delay_alerts'),
  -- Day-end auto-close of orders (DL-2520).
  ('run_order_auto_close');

-- 1. Each run waits at most 200 ms for any lock (well below the 1 s deadlock check).
select is((select p.proconfig @> array['lock_timeout=200ms'] from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'app' and p.proname = r.fn), true, r.fn || ' waits at most 200 ms for a lock')
from cron_runs r order by r.fn;

-- 2. No run takes the strong job lock that blocks rows pointing at the job (FOR UPDATE).
select is((select p.prosrc ~* 'for\s+update' from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'app' and p.proname = r.fn), false, r.fn || ' never locks with FOR UPDATE')
from cron_runs r order by r.fn;

-- 3. A busy job is left for the next run instead of failing the whole run.
select is((select p.prosrc ~* 'exception\s+when\s+lock_not_available\s+or\s+deadlock_detected' from pg_proc p
           join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'app' and p.proname = r.fn),
          true, r.fn || ' leaves a busy job for the next run')
from cron_runs r order by r.fn;

-- 4. The schedules are unchanged: every minute, all three still active.
select is((select count(*)::int from cron.job where jobname in ('homedesk-pending-lead-auto-cancel',
           'homedesk-pending-lead-reminders', 'homedesk-delay-alerts') and schedule = '* * * * *' and active), 3,
          'the three runs are still scheduled every minute');

-- 5. Same behaviour as before inside one session: the daily cancel and the reminder still work.
select ok(app.run_pending_lead_auto_cancel('2030-01-01 03:00:30+05:30') >= 1, 'the daily run still cancels pending leads');
select is(app.run_pending_lead_auto_cancel('2030-01-01 03:01:30+05:30'), 0, 'and running it again changes nothing');
select is((select count(*)::int from public.jobs where is_pending_lead and cancelled_at is null
           and created_at < '2030-01-01 03:00+05:30'), 0, 'no pending lead entered before the moment is left');

select * from finish();
rollback;
