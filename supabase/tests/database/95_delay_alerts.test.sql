-- Phase 2 step 10: delay alerts (section 10) and open-hours timers (section 3.2). Decisions DL-510 to
-- DL-519. Covers: the open-time cut-off maths, who changes the settings (through the server-only
-- door, with the activity log), when a job is late (open time only, not before its requested day, not
-- pending leads or deferred ones), once per job and kind, who is alerted, what the alert row records,
-- two-company separation, push, and cash overdue counted in open hours.
begin;
\ir _fixtures.psql

select plan(52);

create function pg_temp.door(p_session uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform public.delay_alerts_action(p_session, '198.51.100.50'::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
end;
$$;

create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;

-- The Home Lab workspace's settings as the screen sends them, with the given dispatch limit.
create function pg_temp.setting(p_dispatch int) returns jsonb
language plpgsql as $$
begin
  return jsonb_build_object('id', (select id from ls_setting), 'dispatch_within_minutes', p_dispatch,
    'complete_within_minutes', 120, 'is_assigned_alerted', false, 'is_branch_manager_alerted', true,
    'is_receptionist_alerted', true);
end;
$$;

create function pg_temp.err_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
    v := 'ok';
  exception when others then
    v := sqlstate;
  end;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

create function pg_temp.rows_as(p_user uuid, p_sql text) returns bigint
language plpgsql as $$
declare v bigint;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute 'with x as (' || p_sql || ' returning 1) select count(*) from x' into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

create function pg_temp.val_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

-- Every day of a branch open between two times (direct, as the database owner, for the test).
create function pg_temp.hours(p_branch uuid, p_opens time, p_closes time) returns void
language sql as $$
  update public.branch_hours set is_open = true, opens_at = p_opens, closes_at = p_closes where branch_id = p_branch
$$;

create function pg_temp.alerts(p_event text, p_job text) returns bigint
language sql as $$
  select count(*) from public.notifications n join public.jobs j on j.id = n.record_id
  where n.event_key = p_event and j.job_number = p_job
$$;

create function pg_temp.alerted(p_event text, p_job text, p_staff uuid) returns boolean
language sql as $$
  select exists (select 1 from public.notifications n join public.jobs j on j.id = n.record_id
                 where n.event_key = p_event and j.job_number = p_job and n.recipient_staff_id = p_staff)
$$;

create function pg_temp.job(p_number text) returns uuid
language sql as $$ select id from public.jobs where job_number = p_number $$;

\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''

-- ---------------------------------------------------------------- rights (4)
select ok(not has_function_privilege('authenticated', 'app.run_delay_alerts(timestamptz)', 'execute'),
  'signed-in people cannot run the alert run');
select ok(not has_table_privilege('authenticated', 'app.delay_alerts_sent', 'select'),
  'signed-in people cannot read the sent-alert store');
select ok((select count(*)::int from cron.job where jobname = 'homedesk-every-minute' and schedule = '* * * * *' and command ilike '%app.run_every_minute()%') = 1 and ((select p.prosrc from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'app' and p.proname = 'run_every_minute') ~ ('app\.' || 'run_delay_alerts' || '\(')),
  'the alert run is scheduled every minute (inside the one every-minute run, DL-2832)');
select ok('jobs.delay_not_dispatched' = any (app.push_events()) and 'jobs.delay_not_completed' = any (app.push_events()),
  'delay alerts also go out as a push');

-- ---------------------------------------------------------------- open-time cut-off (6)
-- Child branch keeps the defaults: Monday to Saturday 09:00 to 21:00, Sunday closed. Asia/Kolkata.
-- 2030-01-05 is a Saturday, 2030-01-07 a Monday.
select is(app.branch_open_cutoff(:a_branch_child, '2030-01-07 12:00+05:30', 7200), '2030-01-07 10:00+05:30'::timestamptz,
  'two open hours before Monday noon is Monday 10 AM');
select is(app.branch_open_cutoff(:a_branch_child, '2030-01-07 10:00+05:30', 4 * 3600), '2030-01-05 18:00+05:30'::timestamptz,
  'four open hours before Monday 10 AM reach back over the closed Sunday to Saturday 6 PM');
select is(app.branch_open_cutoff(:a_branch_child, '2030-01-07 10:00+05:30', 0), '2030-01-07 10:00+05:30'::timestamptz,
  'zero open time is the moment itself');
insert into public.branch_holidays (tenant_id, branch_id, holiday_on, name) values (:tenant_a, :a_branch_child, '2030-01-05', 'Saturday off');
select is(app.branch_open_cutoff(:a_branch_child, '2030-01-07 10:00+05:30', 4 * 3600), '2030-01-04 18:00+05:30'::timestamptz,
  'a Saturday holiday pushes it back to Friday 6 PM');
select is(app.branch_open_seconds(:a_branch_child, app.branch_open_cutoff(:a_branch_child, '2030-01-09 15:30+05:30', 30 * 3600),
                                  '2030-01-09 15:30+05:30'), (30 * 3600)::bigint,
  'the cut-off and the open-time count agree');
select ok(not has_function_privilege('authenticated', 'app.branch_open_cutoff(uuid, timestamptz, bigint)', 'execute'),
  'signed-in people cannot use the cut-off (only the owner-run alert run and cash read do)');

-- ---------------------------------------------------------------- settings (9)
create temp table ls_setting as select id from public.delay_alert_settings where workspace_id = :ws_ls;
select is(pg_temp.door(pg_temp.session_of(:a_owner), 'save_settings', pg_temp.setting(45)), 'ok',
  'the Owner changes a workspace''s delay limit through the door');
select is(pg_temp.door(pg_temp.session_of(:a_reception), 'save_settings', pg_temp.setting(30)), 'not_allowed',
  'a receptionist cannot change delay alerts');
select is(pg_temp.door(pg_temp.session_of(:b_owner), 'save_settings', pg_temp.setting(30)), 'not_allowed',
  'another company''s Owner cannot change them');
select is(pg_temp.door(pg_temp.session_of(:a_owner), 'save_settings', pg_temp.setting(4)), 'dispatch_invalid',
  'a limit under 5 minutes is refused');
select is(pg_temp.door(pg_temp.session_of(:a_owner), 'save_settings', pg_temp.setting(30) || '{"is_receptionist_alerted": "yes"}'),
  'value_invalid', 'a switch must be on or off');
select is(pg_temp.door(pg_temp.session_of(:a_owner), 'save_settings', pg_temp.setting(30) - 'dispatch_within_minutes'),
  'dispatch_invalid', 'a missing limit is refused as a rule, not a server error');
select is(pg_temp.err_as(:a_owner, format('update public.delay_alert_settings set dispatch_within_minutes = 30 where workspace_id = %L', :ws_ls)),
  '42501', 'nobody writes the settings table directly, not even the Owner');
select is((select dispatch_within_minutes from public.delay_alert_settings where workspace_id = :ws_ls), 45::smallint,
  'only the Owner''s change was saved');
select is((select count(*) from public.activity_log
           where record_id = (select id from ls_setting) and actor_user_id = :a_owner
             and ip_address = '198.51.100.50'::inet and new_values ->> 'dispatch_within_minutes' = '45'),
  1::bigint, 'the change is in the activity log with the person and verified address');
update public.delay_alert_settings set dispatch_within_minutes = 60 where workspace_id = :ws_ls;

-- ---------------------------------------------------------------- not dispatched (12)
-- LS-000001 (tenant A, New, at the customer's home, entered now, assigned to field staff 2).
-- Branch open only one minute a day: two wall-clock hours are not two open hours.
-- Company B stays (almost) closed until its own section below.
select pg_temp.hours(:a_branch_parent, '00:00', '00:01');
select pg_temp.hours(:b_branch, '00:00', '00:01');
select app.run_delay_alerts(now() + interval '2 hours');
select is(pg_temp.alerts('jobs.delay_not_dispatched', 'LS-000001'), 0::bigint,
  'no alert while the branch was closed for most of the time');
-- Open all day: the same two hours are now late.
select pg_temp.hours(:a_branch_parent, '00:00', '23:59');
select app.run_delay_alerts(now() + interval '30 minutes');
select is(pg_temp.alerts('jobs.delay_not_dispatched', 'LS-000001'), 0::bigint, 'no alert before 60 open minutes');
select ok(app.run_delay_alerts(now() + interval '2 hours') > 0, 'the run sends alerts after 60 open minutes');
select ok(pg_temp.alerted('jobs.delay_not_dispatched', 'LS-000001', :a_manager), 'to the branch manager');
select ok(pg_temp.alerted('jobs.delay_not_dispatched', 'LS-000001', :a_reception), 'and the receptionist');
select ok(not pg_temp.alerted('jobs.delay_not_dispatched', 'LS-000001', :a_field2),
  'not the assigned staff, whose switch is off by default');
select is((select params ->> 'minutes' from public.notifications n where n.event_key = 'jobs.delay_not_dispatched'
           and n.record_id = pg_temp.job('LS-000001') limit 1), '60', 'the alert says the limit');
select is((select link_path from public.notifications n where n.event_key = 'jobs.delay_not_dispatched'
           and n.record_id = pg_temp.job('LS-000001') limit 1), '/jobs/' || pg_temp.job('LS-000001'), 'and opens the job');
select ok((select s.open_seconds between 7000 and 7200 and s.counted_until = now() + interval '2 hours'
                  and s.limit_minutes = 60 and s.recipients >= 2 and s.started_at <= now()
           from app.delay_alerts_sent s where s.job_id = pg_temp.job('LS-000001') and s.kind = 'not_dispatched'),
  'the alert row records what was counted: from, until, open seconds, limit and recipients');
select app.run_delay_alerts(now() + interval '3 hours');
select is(pg_temp.alerts('jobs.delay_not_dispatched', 'LS-000001'),
  (select recipients::bigint from app.delay_alerts_sent where job_id = pg_temp.job('LS-000001') and kind = 'not_dispatched'),
  'a later run does not alert the same job again');
select is(pg_temp.alerts('jobs.delay_not_dispatched', 'PD-000001'), 0::bigint, 'a pending lead is never a delayed job');

-- ---------------------------------------------------------------- requested day, deferred, other company (6)
select pg_temp.hours(:b_branch, '00:00', '23:59');
update public.jobs set requested_on = app.tenant_today(:tenant_b) + 2 where job_number = 'TD-000001';
select app.run_delay_alerts(now() + interval '2 hours');
select is(pg_temp.alerts('jobs.delay_not_dispatched', 'TD-000001'), 0::bigint, 'a job requested for a later day is not late yet');
update public.jobs set requested_on = app.tenant_today(:tenant_b), is_deferred = true, call_back_on = app.tenant_today(:tenant_b) + 1,
                       defer_reason = 'customer_not_ready' where job_number = 'TD-000001';
select app.run_delay_alerts(now() + interval '2 hours');
select is(pg_temp.alerts('jobs.delay_not_dispatched', 'TD-000001'), 0::bigint, 'a deferred job is not late');
update public.jobs set is_deferred = false, call_back_on = null, defer_reason = null where job_number = 'TD-000001';
select app.run_delay_alerts(now() + interval '2 hours');
select ok(pg_temp.alerts('jobs.delay_not_dispatched', 'TD-000001') > 0, 'the other company''s late job is alerted');
select is((select count(*) from public.notifications n join public.staff_profiles s on s.id = n.recipient_staff_id
           where n.record_id = pg_temp.job('TD-000001') and n.event_key like 'jobs.delay_%' and s.tenant_id <> :tenant_b),
  0::bigint, 'only to its own company''s people');
select is((select count(*) from public.notifications n join public.staff_profiles s on s.id = n.recipient_staff_id
           where n.record_id = pg_temp.job('LS-000001') and n.event_key like 'jobs.delay_%' and s.tenant_id <> :tenant_a),
  0::bigint, 'and company A''s alerts went to company A only');
select is(pg_temp.val_as(:a_manager, format('select count(*) from public.notifications where record_id = %L', pg_temp.job('TD-000001'))),
  '0', 'company A''s manager cannot read company B''s alerts');

-- ---------------------------------------------------------------- not completed (5)
update public.delay_alert_settings set is_assigned_alerted = true where workspace_id = :ws_ls;
update public.jobs set dispatched_at = now() + interval '3 hours',
       stage_id = (select s.id from public.workspace_stages s where s.workspace_id = :ws_ls and s.tag = 'dispatched')
where job_number = 'LS-000001';
select app.run_delay_alerts(now() + interval '4 hours');
select is(pg_temp.alerts('jobs.delay_not_completed', 'LS-000001'), 0::bigint, 'no alert one hour after dispatch (limit 120)');
select app.run_delay_alerts(now() + interval '5 hours 30 minutes');
select ok(pg_temp.alerted('jobs.delay_not_completed', 'LS-000001', :a_field2),
  'past 120 open minutes after dispatch, the assigned staff is alerted once switched on');
select ok(pg_temp.alerted('jobs.delay_not_completed', 'LS-000001', :a_manager), 'and the branch manager');
select is((select started_at from app.delay_alerts_sent where job_id = pg_temp.job('LS-000001') and kind = 'not_completed'),
  now() + interval '3 hours', 'the count started at dispatch');
update public.jobs set completed_at = now() + interval '6 hours' where job_number = 'TD-000001';
select is((select count(*) from app.delay_alert_due(now() + interval '9 hours') d where d.job_id = pg_temp.job('TD-000001')),
  0::bigint, 'a completed job is never late');

-- ---------------------------------------------------------------- settings switch people off (1)
update public.delay_alert_settings set is_assigned_alerted = false, is_branch_manager_alerted = false,
                                       is_receptionist_alerted = false where workspace_id = :ws_ls;
select is((select count(*) from app.delay_alert_recipients(pg_temp.job('LS-000001'))), 0::bigint,
  'with every switch off nobody is alerted');

-- ---------------------------------------------------------------- long bookings, long limits, go-live, switched off (6)
-- LS-000001 back to New, not dispatched, requested today, entered 40 days ago (booked far ahead).
-- Its branch open all day; nothing sent for it yet.
delete from app.delay_alerts_sent where job_id = pg_temp.job('LS-000001');
update public.jobs set dispatched_at = null, completed_at = null, created_at = now() - interval '40 days',
       requested_on = app.tenant_today(:tenant_a),
       stage_id = (select s.id from public.workspace_stages s where s.workspace_id = :ws_ls and s.tag = 'new')
where job_number = 'LS-000001';
select pg_temp.hours((select branch_id from public.jobs where job_number = 'LS-000001'), '00:00', '23:59');
select is((select count(*) from app.delay_alert_due(now() + interval '6 hours') d
           where d.job_id = pg_temp.job('LS-000001') and d.kind = 'not_dispatched'),
  1::bigint, 'a job entered 40 days ago for today alerts on its day (review B1)');
update app.delay_alerts_live set live_from = now() + interval '1 day';
select is((select count(*) from app.delay_alert_due(now() + interval '6 hours') d where d.job_id = pg_temp.job('LS-000001')),
  0::bigint, 'a clock started before delay alerts went live never alerts (no flood at go-live)');
update app.delay_alerts_live set live_from = now() - interval '1 day';
update public.workspaces set is_active = false where id = :ws_ls;
select is((select count(*) from app.delay_alert_due(now() + interval '6 hours') d where d.job_id = pg_temp.job('LS-000001')),
  0::bigint, 'a switched-off workspace does not alert');
update public.workspaces set is_active = true where id = :ws_ls;
-- Dispatched now; branch open 09:00 to 13:00 every day (4 open hours); finish within 2,880 open
-- minutes (48 open hours) is reached on the 12th or 13th day (review B2).
update public.jobs set dispatched_at = now(),
       stage_id = (select s.id from public.workspace_stages s where s.workspace_id = :ws_ls and s.tag = 'dispatched')
where job_number = 'LS-000001';
update public.delay_alert_settings set complete_within_minutes = 2880 where workspace_id = :ws_ls;
select pg_temp.hours((select branch_id from public.jobs where job_number = 'LS-000001'), '09:00', '13:00');
select is((select count(*) from app.delay_alert_due(now() + interval '10 days') d
           where d.job_id = pg_temp.job('LS-000001') and d.kind = 'not_completed'),
  0::bigint, 'short hours: 40 open hours after 10 days are not yet 48');
select is((select count(*) from app.delay_alert_due(now() + interval '16 days') d
           where d.job_id = pg_temp.job('LS-000001') and d.kind = 'not_completed'),
  1::bigint, 'short hours: past 48 open hours on day 16 the job alerts (no 7-day cut)');
select is((select count(*) from app.delay_alert_due(now() + interval '70 days') d
           where d.job_id = pg_temp.job('LS-000001') and d.kind = 'not_completed'),
  0::bigint, 'after 60 days a forgotten job stops being checked');
update public.delay_alert_settings set complete_within_minutes = 120 where workspace_id = :ws_ls;
select pg_temp.hours(:a_branch_parent, '00:00', '23:59');

-- ---------------------------------------------------------------- cash overdue in open hours (4)
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                             collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
values (:tenant_a, :a_branch_parent, pg_temp.job('LS-000001'), pg_temp.job('LS-000001'), 'advance',
        (select id from public.payment_modes where tenant_id = :tenant_a and base_key = 'cash'), true, 500,
        :a_field1, false, app.tenant_today(:tenant_a), gen_random_uuid(), :a_manager);
select is((select overdue_amount from app.money_staff_cash(:tenant_a, :a_field1, now() + interval '13 hours')), 500::numeric,
  'open all day: cash held 13 hours is overdue after 12');
select is((select overdue_amount from app.money_staff_cash(:tenant_a, :a_field1, now() + interval '11 hours')), 0::numeric,
  'but not after 11');
select pg_temp.hours(:a_branch_parent, '00:00', '00:01');
select is((select overdue_amount from app.money_staff_cash(:tenant_a, :a_field1, now() + interval '13 hours')), 0::numeric,
  'open one minute a day: 13 wall-clock hours are not 12 open hours, so not overdue (section 3.2)');
select is((select cash_in_hand_amount from app.money_staff_cash(:tenant_a, :a_field1, now() + interval '13 hours')), 500::numeric,
  'the cash in hand is unchanged');

select * from finish();
rollback;
