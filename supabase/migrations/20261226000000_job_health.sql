-- Scheduled jobs that fail are written down and reported (audit finding MON-02, DL-5210..5213).
--
-- Before: a scheduled run caught its own errors, wrote a database warning nobody reads and ended as
-- "succeeded". Now each caught error is also counted in app.job_failures, a run that stops with an
-- error is picked up from the scheduler's own history, and a job that has not finished well within
-- its allowed gap counts as late. The app's /api/cron/job-health route reads this every 15 minutes
-- with the server key and reports job names and error codes only (never the message) to Sentry.

-- ---------------------------------------------------------------- what failed (DL-5210)
create table app.job_failures (
  id             uuid primary key default gen_random_uuid(),
  job            text not null check (char_length(job) between 1 and 80),
  part           text not null default '' check (char_length(part) <= 40),
  about_company  uuid,
  error_code     text not null,
  -- For the builder only: stays in this table, which no signed-in person can read.
  error_message  text not null default '',
  failed_on      date not null default current_date,
  times          integer not null default 1 check (times > 0),
  reported_times integer not null default 0,
  reported_at    timestamptz,
  first_at       timestamptz not null default clock_timestamp(),
  last_at        timestamptz not null default clock_timestamp(),
  unique nulls not distinct (job, part, about_company, error_code, failed_on)
);
comment on table app.job_failures is
  'One row per scheduled job, part, company, error code and day, with a count, kept 30 days (DL-5210). Server only.';
create index job_failures_unreported on app.job_failures (last_at) where reported_times < times;
alter table app.job_failures enable row level security;
revoke all on app.job_failures from public, anon, authenticated;

create function app.note_job_failure(
  p_job text, p_part text, p_company uuid, p_code text, p_message text) returns void
language sql
security definer
set search_path = ''
as $$
  insert into app.job_failures as f (job, part, about_company, error_code, error_message)
  values (p_job, coalesce(p_part, ''), p_company, coalesce(nullif(p_code, ''), 'unknown'), left(coalesce(p_message, ''), 500))
  on conflict (job, part, about_company, error_code, failed_on)
  do update set times = f.times + 1, last_at = clock_timestamp(), error_message = excluded.error_message;
$$;
revoke execute on function app.note_job_failure(text, text, uuid, text, text) from public, anon, authenticated;

-- ---------------------------------------------------------------- how late is late (DL-5212)
create table app.job_expectations (
  job     text primary key,
  max_gap interval not null check (max_gap > interval '0')
);
comment on table app.job_expectations is
  'Longest time allowed between two good runs of each scheduled job (DL-5212). A new job needs a row here (99_job_health test).';
alter table app.job_expectations enable row level security;
revoke all on app.job_expectations from public, anon, authenticated;
insert into app.job_expectations (job, max_gap) values
  ('homedesk-every-minute', '10 minutes'),
  ('homedesk-complaint-escalation', '20 minutes'),
  ('homedesk-sms-sweep', '40 minutes'),
  ('homedesk-money-reminders', '45 minutes'),
  ('homedesk-demo-refresh', '45 minutes'),
  ('homedesk-booking-cleanup', '3 hours'),
  ('homedesk-subscription-states', '3 hours'),
  ('homedesk-auto-vip', '26 hours'),
  ('homedesk-free-delivery-alerts', '26 hours'),
  ('homedesk-locate-retention', '26 hours'),
  ('homedesk-membership-expiry', '26 hours'),
  ('homedesk-notification-cleanup', '26 hours'),
  ('homedesk-points-expiry', '26 hours'),
  ('homedesk-retention-cleanup', '26 hours'),
  ('homedesk-staff-document-expiry', '26 hours'),
  ('homedesk-username-release', '26 hours');

-- When watching began, and when a report last went out in full.
create table app.job_health_state (
  id           boolean primary key default true check (id),
  first_runid  bigint not null default 0,
  watched_from timestamptz not null default now(),
  sent_at      timestamptz
);
-- Stopped runs already counted, by the scheduler's run number.
create table app.job_runs_counted (runid bigint primary key);
-- Standing problems already reported ("late:<job>", "push-setup"), so each goes out when it starts
-- and then once a day, not every 15 minutes.
create table app.job_notices (notice text primary key, reported_at timestamptz not null default now());
alter table app.job_health_state enable row level security;
alter table app.job_runs_counted enable row level security;
alter table app.job_notices enable row level security;
revoke all on app.job_health_state, app.job_runs_counted, app.job_notices from public, anon, authenticated;
insert into app.job_health_state (first_runid) select coalesce(max(d.runid), 0) from cron.job_run_details d;

-- Jobs with no good run inside their allowed gap, or not scheduled at all. A gap counts from the
-- moment watching began, so a job is never called late before it had its chance.
create function app.jobs_late(p_now timestamptz default now()) returns table (job text, last_good_at timestamptz)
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
  order by e.job
$$;
revoke execute on function app.jobs_late(timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------- what the app reads (DL-5213)
-- Server key only. Failures due to be reported, and standing problems due to be reported: late jobs
-- plus p_notices, the ones the app itself sees. Job names and error codes only: the message never
-- leaves the database. A failure that keeps happening goes out again after 6 hours.
create function public.job_health_report(p_notices text[] default '{}') returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_from bigint;
  v_now  text[];
  r      record;
begin
  -- One report at a time.
  select greatest(s.first_runid, (select coalesce(max(d.runid), 0) - 20000 from cron.job_run_details d))
    into v_from from app.job_health_state s where s.id for update;
  -- Runs that stopped with an error are known to the scheduler's own history only. Each is counted
  -- once by its number, whenever it ends, so a long or stuck run never hides a later one.
  for r in
    select d.runid, j.jobname, d.return_message
    from cron.job_run_details d join cron.job j on j.jobid = d.jobid
    where d.runid > v_from and d.status = 'failed' and j.jobname like 'homedesk-%'
      and not exists (select 1 from app.job_runs_counted c where c.runid = d.runid)
    order by d.runid
  loop
    insert into app.job_runs_counted (runid) values (r.runid);
    perform app.note_job_failure(r.jobname, 'whole_run', null, 'stopped', r.return_message);
  end loop;
  delete from app.job_runs_counted c where c.runid <= v_from;
  -- A message can quote a record, so nothing here outlives 30 days.
  delete from app.job_failures f where f.last_at < now() - interval '30 days';

  select coalesce(array_agg('late:' || l.job), '{}') || coalesce(p_notices, '{}') into v_now from app.jobs_late() l;
  delete from app.job_notices n where n.notice <> all (v_now);
  return jsonb_build_object(
    'failures', coalesce((
      select jsonb_agg(jsonb_build_object('id', f.id, 'job', f.job, 'part', f.part, 'code', f.error_code, 'times', f.times)
                       order by f.last_at)
      from (select * from app.job_failures x
            where x.reported_times < x.times and coalesce(x.reported_at, '-infinity') < now() - interval '6 hours'
            order by x.last_at limit 100) f), '[]'::jsonb),
    'notices', coalesce((
      select jsonb_agg(u.notice order by u.notice) from unnest(v_now) as u(notice)
      where not exists (select 1 from app.job_notices n
                        where n.notice = u.notice and n.reported_at > now() - interval '1 day')), '[]'::jsonb));
end;
$$;
revoke execute on function public.job_health_report(text[]) from public, anon, authenticated;
grant execute on function public.job_health_report(text[]) to service_role;

-- Called with what Sentry accepted: failures as [{"id": ..., "times": ...}] and notices. A failure
-- counted again in between stays unreported. p_all: nothing was refused, so the report is healthy.
create function public.job_health_reported(p_failures jsonb, p_notices text[], p_all boolean) returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  update app.job_failures f
  set reported_times = least(f.times, greatest(f.reported_times, x.times)), reported_at = now()
  from jsonb_to_recordset(coalesce(p_failures, '[]'::jsonb)) as x(id uuid, times integer)
  where f.id = x.id;
  insert into app.job_notices (notice) select distinct unnest(p_notices)
  on conflict (notice) do update set reported_at = now();
  if p_all then
    update app.job_health_state set sent_at = now() where id;
  end if;
end;
$$;
revoke execute on function public.job_health_reported(jsonb, text[], boolean) from public, anon, authenticated;
grant execute on function public.job_health_reported(jsonb, text[], boolean) to service_role;

-- The uptime check's one question: does the database answer, does the scheduler run, and do the
-- reports still reach Sentry? No names, no numbers.
create function public.service_health() returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'scheduler', not exists (select 1 from app.jobs_late() l where l.job = 'homedesk-every-minute'),
    'reports', coalesce(s.sent_at, s.watched_from) > now() - interval '2 hours')
  from app.job_health_state s where s.id
$$;
revoke execute on function public.service_health() from public, anon, authenticated;
grant execute on function public.service_health() to service_role;

-- ------------------------------------------------ the runs that carried on in silence (DL-5211)
-- Each is the version before it plus the app.note_job_failure lines; one part's or company's
-- failure still never stops the others.
CREATE OR REPLACE FUNCTION app.run_every_minute(p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_out     jsonb := '{}'::jsonb;
  v_st      app.every_minute_state;
  v_all     boolean;
  v_ceiling constant interval := interval '30 minutes';
begin
  select s.* into v_st from app.every_minute_state s where s.id;
  -- Everything runs in full: first run, the clock went backwards (tests), or something changed.
  v_all := v_st.checked_at is null
        or v_st.last_run_for is null or p_now < v_st.last_run_for
        or app.every_minute_changed(v_st.checked_at - interval '2 minutes');

  if v_all or v_st.pending_full_at is null
     or p_now >= v_st.pending_next or p_now >= v_st.pending_full_at + v_ceiling then
    if exists (select 1 from public.jobs j where j.is_pending_lead and j.cancelled_at is null) then
      begin
        v_out := v_out || jsonb_build_object('auto_cancel', app.run_pending_lead_auto_cancel(p_now));
      exception when others then
        raise warning 'run_pending_lead_auto_cancel failed: % (%)', sqlerrm, sqlstate;
        perform app.note_job_failure('homedesk-every-minute', 'auto_cancel', null, sqlstate, sqlerrm);
      end;
      begin
        v_out := v_out || jsonb_build_object('reminders', app.run_pending_lead_reminders(p_now));
      exception when others then
        raise warning 'run_pending_lead_reminders failed: % (%)', sqlerrm, sqlstate;
        perform app.note_job_failure('homedesk-every-minute', 'reminders', null, sqlstate, sqlerrm);
      end;
    end if;
    begin
      v_st.pending_next := app.pending_lead_next_due(p_now);
    exception when others then
      -- Not known: this part runs again next minute.
      v_st.pending_next := p_now;
      raise warning 'pending_next failed: % (%)', sqlerrm, sqlstate;
      perform app.note_job_failure('homedesk-every-minute', 'pending_next', null, sqlstate, sqlerrm);
    end;
    v_st.pending_full_at := p_now;
  end if;

  if v_all or v_st.delay_full_at is null
     or p_now >= v_st.delay_next or p_now >= v_st.delay_full_at + v_ceiling then
    if exists (select 1 from public.jobs j
               where j.completed_at is null and j.cancelled_at is null and not j.is_pending_lead) then
      begin
        v_out := v_out || jsonb_build_object('delay_alerts', app.run_delay_alerts(p_now));
      exception when others then
        raise warning 'run_delay_alerts failed: % (%)', sqlerrm, sqlstate;
        perform app.note_job_failure('homedesk-every-minute', 'delay_alerts', null, sqlstate, sqlerrm);
      end;
    end if;
    begin
      v_st.delay_next := app.delay_alert_next_due(p_now);
    exception when others then
      -- Not known: this part runs again next minute.
      v_st.delay_next := p_now;
      raise warning 'delay_next failed: % (%)', sqlerrm, sqlstate;
      perform app.note_job_failure('homedesk-every-minute', 'delay_next', null, sqlstate, sqlerrm);
    end;
    v_st.delay_full_at := p_now;
  end if;

  -- Day-end auto-close of orders (DL-2520, PR 129): only while some company has it switched on.
  if v_all or v_st.close_full_at is null
     or p_now >= v_st.close_next or p_now >= v_st.close_full_at + v_ceiling then
    if exists (select 1 from public.tenant_settings ts where ts.is_auto_close_on) then
      begin
        v_out := v_out || jsonb_build_object('auto_close', app.run_order_auto_close(p_now));
      exception when others then
        raise warning 'run_order_auto_close failed: % (%)', sqlerrm, sqlstate;
        perform app.note_job_failure('homedesk-every-minute', 'auto_close', null, sqlstate, sqlerrm);
      end;
    end if;
    begin
      v_st.close_next := app.order_auto_close_next_due(p_now);
    exception when others then
      -- Not known: this part runs again next minute.
      v_st.close_next := p_now;
      raise warning 'close_next failed: % (%)', sqlerrm, sqlstate;
      perform app.note_job_failure('homedesk-every-minute', 'close_next', null, sqlstate, sqlerrm);
    end;
    v_st.close_full_at := p_now;
  end if;

  update app.every_minute_state s
  set checked_at = now(), last_run_for = p_now,
      delay_next = v_st.delay_next, delay_full_at = v_st.delay_full_at,
      pending_next = v_st.pending_next, pending_full_at = v_st.pending_full_at,
      close_next = v_st.close_next, close_full_at = v_st.close_full_at
  where s.id;
  return v_out;
end;
$function$;

CREATE OR REPLACE FUNCTION app.run_points_expiry()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_b record;
  v_k integer;
  v_n integer := 0;
begin
  for v_b in
    select b.tenant_id, b.customer_id, b.id
    from public.point_entries b
    where b.batch_id is null and b.expires_on is not null and b.expires_on < app.tenant_today(b.tenant_id)
      -- Phase 4: nothing expires while Loyalty is off for the company or the company is not Active.
      and app.module_on(b.tenant_id, 'loyalty') and app.tenant_status(b.tenant_id) = 'active'
      and b.points + coalesce((select sum(x.signed_points) from public.point_entries x
                               where x.tenant_id = b.tenant_id and x.batch_id = b.id), 0) > 0
    order by b.tenant_id, b.customer_id
  loop
    begin
      perform app.points_lock(v_b.tenant_id, v_b.customer_id);
      insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, batch_id, business_date,
                                        request_key)
      select v_b.tenant_id, l.branch_id, l.customer_id, 'expire', l.left_points, l.batch_id,
             app.tenant_today(v_b.tenant_id), md5('expire:' || l.batch_id::text)::uuid
      from app.points_batches(v_b.tenant_id, v_b.customer_id) l
      where l.batch_id = v_b.id and l.left_points > 0
      on conflict do nothing;
      get diagnostics v_k = row_count;
      v_n := v_n + v_k;
    exception when others then
      raise warning 'Points expiry skipped batch %: %', v_b.id, sqlerrm;
      perform app.note_job_failure('homedesk-points-expiry', 'batch', v_b.tenant_id, sqlstate, sqlerrm);
    end;
  end loop;
  return v_n;
end;
$function$;

CREATE OR REPLACE FUNCTION app.run_subscription_states()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r       record;
  v_today date;
  v_count integer := 0;
  v_err   text;
  v_state text;
begin
  for r in select s.* from public.tenant_subscriptions s where s.status <> 'removed' order by s.tenant_id loop
    -- One company's problem never stops the others (review S3-6): it is rolled back on its own,
    -- written to the database log and to the company's activity log, and tried again next hour.
    begin
      v_today := app.tenant_today(r.tenant_id);
      if v_today is null then continue; end if;
      -- A downgrade waiting for its date.
      if r.pending_plan_id is not null and r.pending_plan_from <= v_today then
        update public.tenant_subscriptions set plan_id = r.pending_plan_id, pending_plan_id = null, pending_plan_from = null,
          updated_at = now() where tenant_id = r.tenant_id;
        v_count := v_count + 1;
      end if;
      -- Active -> read-only the day after "paid until"; read-only -> suspended 30 days later;
      -- suspended -> scheduled for removal after 90 days. Removal itself always waits for the Super admin.
      if r.status = 'active' and r.paid_until is not null and v_today > r.paid_until then
        perform app.p4_set_status(r.tenant_id, 'read_only', 'Paid until date passed');
        v_count := v_count + 1;
      elsif r.status = 'read_only' and r.paid_until is not null and v_today > r.paid_until + 30 then
        perform app.p4_set_status(r.tenant_id, 'suspended', '30 days after the paid until date');
        v_count := v_count + 1;
      elsif r.status = 'suspended' and r.suspended_at is not null and r.suspended_at <= now() - interval '90 days' then
        perform app.p4_set_status(r.tenant_id, 'scheduled_for_removal', '90 days after suspension');
        v_count := v_count + 1;
      end if;
    exception when others then
      get stacked diagnostics v_err = message_text, v_state = returned_sqlstate;
      raise warning 'homedesk-subscription-states: company % failed: %', r.tenant_id, v_err;
      perform app.note_job_failure('homedesk-subscription-states', 'company', r.tenant_id, v_state, v_err);
      begin
        perform app.log_activity(r.tenant_id, 'subscription.states.failed', 'tenant_subscriptions', null, null, null,
                                 jsonb_build_object('error', left(v_err, 300)));
      exception when others then
        null;
      end;
    end;
  end loop;
  return v_count;
end;
$function$;

CREATE OR REPLACE FUNCTION app.run_demo_refresh(p_now timestamp with time zone DEFAULT now())
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_t     record;
  v_count integer := 0;
  v_part  text;
begin
  for v_t in
    select b.tenant_id, ts.time_zone from public.demo_sandboxes b
    join public.tenant_settings ts on ts.tenant_id = b.tenant_id
    where b.is_on and app.tenant_status(b.tenant_id) = 'active'
      and (p_now at time zone ts.time_zone)::time >= time '00:05'
      and not exists (select 1 from public.demo_refresh_days r
                      where r.tenant_id = b.tenant_id and r.business_date = (p_now at time zone ts.time_zone)::date)
  loop
    begin
      perform app.demo_refresh(v_t.tenant_id, p_now);
      v_count := v_count + 1;
      -- The refresh skips single orders it cannot build and keeps the last reason (DL-5211).
      select b.last_error into v_part from public.demo_sandboxes b where b.tenant_id = v_t.tenant_id;
      if v_part is not null then
        perform app.note_job_failure('homedesk-demo-refresh', 'order', v_t.tenant_id, null, v_part);
      end if;
    exception when others then
      -- One company's failure never stops another's; the next run tries again.
      raise warning 'Demo refresh failed for %: %', v_t.tenant_id, sqlerrm;
      perform app.note_job_failure('homedesk-demo-refresh', 'company', v_t.tenant_id, sqlstate, sqlerrm);
      update public.demo_sandboxes set last_run_at = p_now, last_error = left(sqlerrm, 300) where tenant_id = v_t.tenant_id;
    end;
  end loop;
  -- The refresh back-dates what it adds, so the every-minute run is told to look again in full.
  if v_count > 0 then
    update app.every_minute_state set pending_full_at = null, delay_full_at = null where id;
  end if;
  return v_count;
end;
$function$;

CREATE OR REPLACE FUNCTION app.run_retention_cleanup(p_now timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET lock_timeout TO '2s'
AS $function$
declare
  v_tenant   uuid;
  v_limits   record;
  v_photos   integer;
  v_points   integer;
  v_total_ph integer := 0;
  v_total_lp integer := 0;
  v_failed   integer := 0;
begin
  -- Only one run at a time (a second start, by hand or a late schedule, does nothing).
  if not pg_try_advisory_xact_lock(hashtextextended('homedesk-retention-cleanup', 0)) then
    return jsonb_build_object('skipped', true);
  end if;
  for v_tenant in select t.id from public.tenants t order by t.created_at, t.id
  loop
    begin
      select * into v_limits from app.retention_limits(v_tenant);
      v_photos := app.retention_erase_photos(v_tenant, p_now - make_interval(months => v_limits.photo_months));
      v_points := app.retention_delete_locations(v_tenant, p_now - make_interval(days => v_limits.location_days));
      perform app.log_activity(v_tenant, 'platform.retention.run', 'retention_settings', null, null, null,
        jsonb_build_object('photos_erased', v_photos, 'location_rows_deleted', v_points,
                           'photo_months', v_limits.photo_months, 'location_days', v_limits.location_days));
      update public.retention_settings r set last_run_at = p_now where r.tenant_id = v_tenant;
      v_total_ph := v_total_ph + v_photos;
      v_total_lp := v_total_lp + v_points;
    exception when others then
      -- This company's step is undone; the failure is recorded for it and the run goes on.
      v_failed := v_failed + 1;
      perform app.note_job_failure('homedesk-retention-cleanup', 'company', v_tenant, sqlstate, sqlerrm);
      perform app.log_activity(v_tenant, 'platform.retention.failed', 'retention_settings', null, null, null,
        jsonb_build_object('error_code', sqlstate));
    end;
  end loop;
  -- Tracking-page records of unknown codes are kept one day (Phase 1, unchanged).
  delete from field_private.tracking_misses m where m.missed_at < p_now - interval '1 day';
  return jsonb_build_object('photos_erased', v_total_ph, 'location_rows_deleted', v_total_lp,
                            'companies_failed', v_failed);
end;
$function$;
revoke execute on function app.run_every_minute(timestamptz) from public, anon, authenticated;
revoke execute on function app.run_points_expiry() from public, anon, authenticated;
revoke execute on function app.run_subscription_states() from public, anon, authenticated;
revoke execute on function app.run_demo_refresh(timestamptz) from public, anon, authenticated;
revoke execute on function app.run_retention_cleanup(timestamptz) from public, anon, authenticated;
