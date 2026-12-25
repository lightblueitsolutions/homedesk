-- Scheduled jobs that fail are written down and reported (audit MON-02, DL-5210..5213).
-- Proves that a caught failure is counted while the other parts still run, that a stopped run is
-- picked up from the scheduler's history once, that a missing or silent job is late, that every
-- scheduled job has an allowed gap, and that no signed-in person can read or call any of it.
begin;
\ir _fixtures.psql

select plan(26);

-- ---------------------------------------------------------------- every job is watched
select is_empty(
  $$ select j.jobname from cron.job j left join app.job_expectations e on e.job = j.jobname
     where j.jobname like 'homedesk-%' and e.job is null $$,
  'every scheduled HomeDesk job has an allowed gap');
select is_empty(
  $$ select e.job from app.job_expectations e left join cron.job j on j.jobname = e.job and j.active where j.jobid is null $$,
  'every watched job is scheduled');

select is_empty(
  $$ select p.proname from cron.job j join pg_proc p on j.command ~ ('app\.' || p.proname || '\(')
     join pg_namespace n on n.oid = p.pronamespace and n.nspname = 'app'
     where j.jobname like 'homedesk-%' and p.prosrc ~* 'when\s+others' and p.prosrc !~ 'note_job_failure' $$,
  'every scheduled run that catches its own errors writes them down');

-- ---------------------------------------------------------------- a caught failure is counted
delete from app.job_failures;
update app.job_health_state set first_runid = coalesce((select max(runid) from cron.job_run_details), 0), watched_from = now();
update public.tenant_settings set is_auto_close_on = true;
create or replace function app.run_order_auto_close(p_now timestamptz default now()) returns integer
language plpgsql set search_path = '' as $$ begin raise exception 'broken for PERSON 98765 43210' using errcode = 'P0001'; end; $$;
create or replace function app.run_delay_alerts(p_now timestamptz default now()) returns integer
language sql set search_path = '' as $$ select 7 $$;
update app.every_minute_state set checked_at = null;
select is((app.run_every_minute()) ->> 'delay_alerts', '7', 'the other parts still run');
select results_eq(
  $$ select job, part, error_code, times, reported_times from app.job_failures $$,
  $$ values ('homedesk-every-minute', 'auto_close', 'P0001', 1, 0) $$, 'the failed part is written down');
update app.every_minute_state set checked_at = null;
select lives_ok($$ select app.run_every_minute() $$, 'the next minute runs too');
select is((select times from app.job_failures), 2, 'the same failure on the same day is counted, not repeated');

-- ---------------------------------------------------------------- what leaves the database
select is(public.job_health_report() -> 'failures' -> 0 ->> 'times', '2', 'the report carries the count');
select is((public.job_health_report() -> 'failures' -> 0) - 'id',
  '{"job": "homedesk-every-minute", "part": "auto_close", "code": "P0001", "times": 2}'::jsonb,
  'the report carries names and codes only');
select unalike(public.job_health_report()::text, '%PERSON%', 'the message stays in the database');
select lives_ok($$ select public.job_health_reported(public.job_health_report() -> 'failures', '{}', false) $$, 'a report can be marked as sent');
select is(jsonb_array_length(public.job_health_report() -> 'failures'), 0, 'a sent failure is not sent again');
select app.note_job_failure('homedesk-every-minute', 'auto_close', null, 'P0001', 'again');
select is(jsonb_array_length(public.job_health_report() -> 'failures'), 0, 'one that keeps happening waits');
update app.job_failures set reported_at = now() - interval '7 hours';
select is(jsonb_array_length(public.job_health_report() -> 'failures'), 1, 'and goes out again after 6 hours');

-- ---------------------------------------------------------------- a run that stopped
-- One that never got going (no start time) sits before it and must not hide it.
insert into cron.job_run_details (jobid, runid, status)
select jobid, (select coalesce(max(runid), 0) + 1 from cron.job_run_details), 'connecting' from cron.job where jobname = 'homedesk-sms-sweep';
insert into cron.job_run_details (jobid, runid, status, return_message, start_time, end_time)
select jobid, (select coalesce(max(runid), 0) + 1 from cron.job_run_details), 'failed', 'boom', now(), now()
from cron.job where jobname = 'homedesk-money-reminders';
select public.job_health_report();
select public.job_health_report();
select is((select times from app.job_failures where job = 'homedesk-money-reminders' and part = 'whole_run'), 1,
  'a stopped run is picked up once');

-- ---------------------------------------------------------------- late
select is_empty($$ select * from app.jobs_late() $$, 'nothing is late before it had its chance');
insert into cron.job_run_details (jobid, runid, status, start_time, end_time)
select jobid, (select max(runid) + 1 from cron.job_run_details), 'succeeded', now() + interval '55 minutes', now() + interval '55 minutes'
from cron.job where jobname = 'homedesk-every-minute';
select ok('homedesk-complaint-escalation' in (select job from app.jobs_late(now() + interval '1 hour'))
  and 'homedesk-every-minute' not in (select job from app.jobs_late(now() + interval '1 hour'))
  and 'homedesk-auto-vip' not in (select job from app.jobs_late(now() + interval '1 hour')),
  'a silent job is late, one with a recent good run or a longer gap is not');
select cron.unschedule('homedesk-auto-vip');
select ok('homedesk-auto-vip' in (select job from app.jobs_late()), 'a job that is no longer scheduled is late at once');
select is(public.job_health_report('{push-setup}') -> 'notices', '["late:homedesk-auto-vip", "push-setup"]'::jsonb, 'late jobs and what the app saw are due once');
select public.job_health_reported('[]', '{late:homedesk-auto-vip,push-setup}', true);
select is(public.job_health_report('{push-setup}') -> 'notices', '[]'::jsonb, 'and not again the same day');
select is(public.service_health(), '{"scheduler": true, "reports": true}'::jsonb, 'the uptime check is well');
update app.job_health_state set sent_at = now() - interval '3 hours', watched_from = now() - interval '1 day';
delete from cron.job_run_details;
select is(public.service_health(), '{"scheduler": false, "reports": false}'::jsonb, 'and says so when it is not');

-- ---------------------------------------------------------------- nobody signed in
select is_empty(
  $$ select r.rolname, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     cross join (values ('anon'), ('authenticated')) r(rolname)
     where (n.nspname, p.proname) in (('public', 'job_health_report'), ('public', 'job_health_reported'), ('public', 'service_health'),
                                      ('app', 'note_job_failure'), ('app', 'jobs_late'), ('app', 'run_every_minute'),
                                      ('app', 'run_points_expiry'), ('app', 'run_subscription_states'), ('app', 'run_demo_refresh'), ('app', 'run_retention_cleanup'))
       and has_function_privilege(r.rolname, p.oid, 'execute') $$,
  'no signed-in or signed-out person can call them');
select is_empty(
  $$ select r.rolname, t.t from (values ('anon'), ('authenticated')) r(rolname)
     cross join (values ('app.job_failures'), ('app.job_expectations'), ('app.job_health_state'),
                       ('app.job_runs_counted'), ('app.job_notices')) t(t)
     where has_table_privilege(r.rolname, t.t, 'select, insert, update, delete') $$,
  'or read the tables');
select ok(has_function_privilege('service_role', 'public.job_health_report(text[])', 'execute')
  and has_function_privilege('service_role', 'public.job_health_reported(jsonb, text[], boolean)', 'execute')
  and has_function_privilege('service_role', 'public.service_health()', 'execute'), 'the server can');
select ok(bool_and(c.relrowsecurity), 'row rules are on') from pg_class c
  where c.oid in ('app.job_failures'::regclass, 'app.job_expectations'::regclass, 'app.job_health_state'::regclass,
                  'app.job_runs_counted'::regclass, 'app.job_notices'::regclass);

select * from finish();
rollback;
