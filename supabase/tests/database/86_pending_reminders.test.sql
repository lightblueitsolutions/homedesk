-- Messaging: repeated reminders while a pending lead keeps waiting (DL-136, requirement 5).
begin;
\ir _fixtures.psql

select plan(23);

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''

create function pg_temp.try_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    perform set_config('request.jwt.claims', '', true);
    return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', '', true);
  return 'ok';
end;
$$;

-- A new pending lead made by reception through the jobs functions.
create function pg_temp.new_lead(p_mobile text) returns uuid
language plpgsql as $$
declare v_entry jsonb;
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000003');
  perform set_config('role', 'service_role', true);
  v_entry := public.create_first_entry(jsonb_build_object(
    'branch_id', 'd1b00000-0000-4000-8000-000000000001',
    'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000001'),
    'mobile', p_mobile, 'customer_name', 'Reminder Test', 'order_source', 'phone', 'needs_text', 'Reminder test',
    'new_address', jsonb_build_object('address_text', '4 Reminder Road', 'pin_code', '682020')));
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', '', true);
  return (v_entry -> 'jobs' -> 0 ->> 'id')::uuid;
end;
$$;

-- Notices of one kind for a job.
create function pg_temp.notices(p_job uuid, p_event text, p_unread_only boolean default false) returns integer
language sql as $$
  select count(*)::int from public.notifications n
  where n.record_type = 'jobs' and n.record_id = p_job and n.event_key = p_event
    and (not p_unread_only or n.read_at is null)
$$;

-- Runs the reminders for a moment and returns how many this job got (other leads, such as the
-- demo rows, may get theirs too).
create function pg_temp.run_count(p_job uuid, p_now timestamptz) returns integer
language plpgsql as $$
declare v_before integer := pg_temp.notices(p_job, 'jobs.pending_lead_reminder');
begin
  perform app.run_pending_lead_reminders(p_now);
  return pg_temp.notices(p_job, 'jobs.pending_lead_reminder') - v_before;
end;
$$;

create temp table t (name text primary key, id uuid);
insert into t values ('lead', pg_temp.new_lead('9811100861'));
create temp table watchers as
  select w as staff_id from app.job_queue_watchers(:tenant_a, :a_branch_parent) w
  where w <> :a_reception;
create temp table all_watchers as select w as staff_id from app.job_queue_watchers(:tenant_a, :a_branch_parent) w;

-- Settings
select is((select is_pending_reminder_on::text || ',' || pending_reminder_minutes from public.workspaces where id = :ws_pd),
  'true,10', 'reminders are on by default, every 10 minutes');
select throws_ok(format('update public.workspaces set pending_reminder_minutes = 0 where id = %L', :ws_pd),
  '23514', null, 'less than 1 minute is refused');
select throws_ok(format('update public.workspaces set pending_reminder_minutes = 121 where id = %L', :ws_pd),
  '23514', null, 'more than 120 minutes is refused');
select is(pg_temp.try_as(:a_owner, format('update public.workspaces set pending_reminder_minutes = 15 where id = %L', :ws_pd)),
  'ok', 'the Owner changes the interval');
select is((select pending_reminder_minutes::int from public.workspaces where id = :ws_pd), 15, 'and it is saved');
select is(pg_temp.try_as(:a_field1, format('update public.workspaces set pending_reminder_minutes = 5 where id = %L', :ws_pd)),
  'ok', 'field staff run the update without an error');
select is((select pending_reminder_minutes::int from public.workspaces where id = :ws_pd), 15,
  'but row level security leaves the interval unchanged for field staff');
update public.workspaces set pending_reminder_minutes = 10 where id = :ws_pd;

-- The first notice comes from the first entry.
select ok(pg_temp.notices((select id from t where name = 'lead'), 'jobs.pending_lead_waiting') > 0,
  'the new pending lead made its first notice');

-- Timing
select is(pg_temp.run_count((select id from t where name = 'lead'), now() + interval '9 minutes'), 0, 'nothing before the interval has passed');
select ok(pg_temp.run_count((select id from t where name = 'lead'), now() + interval '10 minutes') > 0, 'reminders go out after 10 minutes');
select is(pg_temp.notices((select id from t where name = 'lead'), 'jobs.pending_lead_reminder'),
  (select count(*)::int from all_watchers), 'every queue watcher gets one, the person who entered it too');
select is((select params ->> 'minutes' from public.notifications
           where record_id = (select id from t where name = 'lead') and event_key = 'jobs.pending_lead_reminder' limit 1),
  '10', 'the reminder says how long the lead has waited');
select is(pg_temp.notices((select id from t where name = 'lead'), 'jobs.pending_lead_waiting', true), 0,
  'the earlier notice is marked read, so the bell does not fill up');
select is(pg_temp.run_count((select id from t where name = 'lead'), now() + interval '10 minutes 30 seconds'), 0, 'running again changes nothing');
select is(pg_temp.run_count((select id from t where name = 'lead'), now() + interval '19 minutes'), 0, 'nothing until the next interval');
select ok(pg_temp.run_count((select id from t where name = 'lead'), now() + interval '20 minutes') > 0, 'the next reminder after another 10 minutes');
select is(pg_temp.notices((select id from t where name = 'lead'), 'jobs.pending_lead_reminder', true),
  (select count(*)::int from all_watchers), 'still one unread notice per person for the lead');

-- Switch off, then confirmation
update public.workspaces set is_pending_reminder_on = false where id = :ws_pd;
select is(pg_temp.run_count((select id from t where name = 'lead'), now() + interval '40 minutes'), 0, 'no reminders with the switch off');
update public.workspaces set is_pending_reminder_on = true where id = :ws_pd;
update public.jobs j set is_pending_lead = false,
  stage_id = (select s.id from public.workspace_stages s where s.workspace_id = j.workspace_id and s.tag = 'new')
where j.id = (select id from t where name = 'lead');
select ok(app.run_pending_lead_reminders(now() + interval '50 minutes') >= 0
  and pg_temp.notices((select id from t where name = 'lead'), 'jobs.pending_lead_reminder') = 2 * (select count(*)::int from all_watchers),
  'a confirmed lead gets no more reminders');

-- Who receives them, and who may run it
select is((select count(*)::int from public.notifications n join public.jobs j on j.id = n.record_id
           where n.event_key = 'jobs.pending_lead_reminder'
             and n.recipient_staff_id not in (select w from app.job_queue_watchers(j.tenant_id, j.branch_id) w)), 0,
  'reminders reach only the queue watchers of the lead''s own branch and company');
select ok(not has_function_privilege('authenticated', 'app.run_pending_lead_reminders(timestamptz)', 'execute')
  and not has_function_privilege('anon', 'app.run_pending_lead_reminders(timestamptz)', 'execute'),
  'signed-in people and visitors cannot run it');
select ok('jobs.pending_lead_reminder' = any(app.push_events()), 'the reminder also goes out as a push');
select ok((select count(*)::int from cron.job where jobname = 'homedesk-every-minute' and schedule = '* * * * *' and command ilike '%app.run_every_minute()%') = 1 and ((select p.prosrc from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'app' and p.proname = 'run_every_minute') ~ ('app\.' || 'run_pending_lead_reminders' || '\(')),
  'the database schedule runs every minute (inside the one every-minute run, DL-2832)');

select * from finish();
rollback;
