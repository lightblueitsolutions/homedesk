-- Standard 6.1 §13.3 C7 (DL-3600..3605): the every-minute run skips minutes when nothing can be due.
-- Proves, on the two-company fixtures with mixed opening hours, over four days of minutes:
--   * the remembered "next possible moment" is never later than the real first due moment, for
--     delay alerts (app.delay_alert_due) and pending leads (the real run functions, undone);
--   * a quiet minute does nothing; a due minute, a changed record, a deleted holiday, the clock going
--     backwards or 30 quiet minutes make the next run go in full;
--   * nobody signed in can read the remembered moments or call the new functions.
begin;
\ir _fixtures.psql

select plan(19);

-- Mixed hours: company A's main branch 09:00-13:00, its child branch the defaults, company B
-- open only one minute a day (open-time limits stretch over days).
update public.branch_hours set is_open = true, opens_at = '09:00', closes_at = '13:00' where branch_id = :a_branch_parent;
update public.branch_hours set is_open = true, opens_at = '00:00', closes_at = '00:01' where branch_id = :b_branch;
-- The morning briefing goes out at a fixed hour. Off here, or the minute after "now" is not a quiet one when this file
-- runs at that hour (seen on 27 Dec 2026 at 07:59).
update public.tenant_settings set is_morning_briefing_on = false;
update app.delay_alerts_live set live_from = now() - interval '1 day';
-- One order dispatched (not-completed clock), the rest waiting to be dispatched.
update public.jobs set dispatched_at = now() + interval '50 minutes',
       stage_id = (select s.id from public.workspace_stages s where s.workspace_id = jobs.workspace_id and s.tag = 'dispatched')
where job_number = 'LS-000001';

-- Real number of delay alerts due at a moment.
create function pg_temp.delay_due(p_at timestamptz) returns bigint
language sql as $$ select count(*) from app.delay_alert_due(p_at) $$;

-- Real pending lead work at a moment: runs both pending runs, then undoes them.
create function pg_temp.pending_work(p_at timestamptz) returns integer
language plpgsql as $$
declare v integer;
begin
  begin
    v := app.run_pending_lead_auto_cancel(p_at) + app.run_pending_lead_reminders(p_at);
    raise exception using errcode = 'P0001', message = 'undo', hint = v::text;
  exception when raise_exception then
    get stacked diagnostics v = pg_exception_hint;
  end;
  return v;
end;
$$;

-- ------------------------------------------------------------ never later than the real moment (4)
create temp table grid as
select now() + make_interval(mins => 37 * k) as t from generate_series(0, 150) k;

select ok((select count(*) from app.delay_alert_due(now() + interval '4 days')) > 0,
  'the four-day window does contain delay alerts (the check below is not empty)');
select is((select count(*) from grid g
           where (pg_temp.delay_due(g.t) > 0 and coalesce(app.delay_alert_next_due(g.t), 'infinity') > g.t)
              or (app.delay_alert_next_due(g.t) > g.t and pg_temp.delay_due(app.delay_alert_next_due(g.t) - interval '1 second') > 0)),
  0::bigint, 'over four days, no delay alert falls due before the remembered moment');
select ok(exists (select 1 from grid g where pg_temp.pending_work(g.t) > 0), 'pending leads do fall due in the window');
select is((select count(*) from grid g
           where (pg_temp.pending_work(g.t) > 0 and coalesce(app.pending_lead_next_due(g.t), 'infinity') > g.t)
              or (app.pending_lead_next_due(g.t) > g.t and pg_temp.pending_work(app.pending_lead_next_due(g.t) - interval '1 second') > 0)),
  0::bigint, 'over four days, no pending lead cancel or reminder falls due before the remembered moment');

-- ------------------------------------------------------------ quiet minutes are skipped (6)
-- Pretend nothing changed since the fixtures: the change probe looks after the transaction's time.
create function pg_temp.quiet() returns void language sql as $$
  update app.every_minute_state set checked_at = now() + interval '1 hour' where id
$$;
select app.run_every_minute(now() + interval '10 days');            -- a full run (clock went forward, state empty)
select pg_temp.quiet();
select ok((select delay_full_at = now() + interval '10 days' from app.every_minute_state), 'a full run remembers when it ran');
select is(app.run_every_minute(now() + interval '10 days 1 minute'), '{}'::jsonb,
  'the next quiet minute does nothing');
select is((select delay_full_at from app.every_minute_state), now() + interval '10 days',
  'and runs no part in full');
select pg_temp.quiet();
select ok(app.run_every_minute(now() + interval '10 days 31 minutes') ? 'delay_alerts',
  'after 30 quiet minutes the delay part runs in full anyway (safety net)');
select pg_temp.quiet();
update app.every_minute_state set delay_next = now() + interval '10 days 33 minutes', delay_full_at = now() + interval '10 days 31 minutes';
select is(app.run_every_minute(now() + interval '10 days 32 minutes') ? 'delay_alerts', false, 'before the remembered moment it waits');
select pg_temp.quiet();
select ok(app.run_every_minute(now() + interval '10 days 33 minutes') ? 'delay_alerts', 'at the remembered moment it runs');

-- ------------------------------------------------------------ what wakes it early (4)
update app.every_minute_state set checked_at = now() - interval '1 minute', delay_next = 'infinity',
       delay_full_at = now() + interval '10 days 33 minutes', close_next = 'infinity', close_full_at = now() + interval '10 days 33 minutes',
       pending_next = 'infinity', pending_full_at = now() + interval '10 days 33 minutes';
select ok(app.run_every_minute(now() + interval '10 days 34 minutes') ? 'delay_alerts',
  'a record changed since the last check makes the next run go in full');
select pg_temp.quiet();
update app.every_minute_state set delay_next = 'infinity';
insert into public.branch_holidays (tenant_id, branch_id, holiday_on, name)
values (:tenant_a, :a_branch_parent, app.tenant_today(:tenant_a) + 300, 'Far ahead');
select pg_temp.quiet();
update app.every_minute_state set delay_next = 'infinity';
delete from public.branch_holidays where name = 'Far ahead';
select is((select delay_full_at from app.every_minute_state), null::timestamptz,
  'a deleted holiday wipes the remembered delay moment');
select pg_temp.quiet();
select ok(app.run_every_minute(now() + interval '10 days 35 minutes') ? 'delay_alerts', 'so the next run goes in full');
select pg_temp.quiet();
update app.every_minute_state set delay_next = 'infinity';
select ok(app.run_every_minute(now() + interval '1 day') ? 'delay_alerts', 'the clock going backwards makes a full run');

-- ------------------------------------------------------------ a new row wakes it too (3)
-- A new row has created_at only; updated_at stays empty until its first change (audit review B1).
select is(app.every_minute_changed(now() + interval '30 minutes'), false, 'nothing is newer than half an hour from now');
insert into public.branch_holidays (tenant_id, branch_id, holiday_on, name, created_at)
values (:tenant_a, :a_branch_parent, app.tenant_today(:tenant_a) + 301, 'Seen', now() + interval '1 hour');
select ok(app.every_minute_changed(now() + interval '30 minutes')
          and (select updated_at is null from public.branch_holidays where name = 'Seen'), 'a new row nobody has changed yet is seen');
delete from public.branch_holidays where name = 'Seen';
select is((select string_agg(t, ',') from unnest(array['jobs', 'workspaces', 'workspace_stages', 'tenant_settings',
             'delay_alert_settings', 'branches', 'branch_hours', 'branch_holidays']) t
           where (select p.prosrc from pg_proc p where p.oid = 'app.every_minute_changed(timestamptz)'::regprocedure)
                 not like '%public.' || t || ' x where x.created_at > p_since%'), null, 'in every table the parts read');

-- ------------------------------------------------------------ locked down (2)
select ok(not has_table_privilege('authenticated', 'app.every_minute_state', 'select')
          and not has_table_privilege('anon', 'app.every_minute_state', 'select'),
  'nobody signed in reads the remembered moments');
select ok(not has_function_privilege('authenticated', 'app.delay_alert_next_due(timestamptz)', 'execute')
          and not has_function_privilege('authenticated', 'app.pending_lead_next_due(timestamptz)', 'execute')
          and not has_function_privilege('authenticated', 'app.order_auto_close_next_due(timestamptz)', 'execute')
          and not has_function_privilege('authenticated', 'app.every_minute_changed(timestamptz)', 'execute'),
  'nobody signed in calls the new functions');

select * from finish();
rollback;
