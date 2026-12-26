-- M7, recurring orders: the run that makes them (DL-6101 to DL-6103; card TC-P22M7-02). Tier C.
--
-- Called by the one every-minute job. For each company with a plan that is due it makes the order
-- (or, for a reminder plan, the call to make), once for each plan date, for the next day the
-- location is open; tells who should know that a plan ends; and ends it.
--
-- At most once an hour for each company, and at once for a plan somebody has just changed. In
-- pieces of a few seconds: the run holds the counter of the order numbers while it works, and
-- nobody at a desk should wait for that.
set local lock_timeout = '5s';

create table app.recurring_runs (
  tenant_id   uuid primary key references public.tenants (id) on delete restrict,
  finished_at timestamptz,
  finished_on date,
  after_plan  uuid,
  tally       jsonb not null default '{}',
  is_off      boolean not null default false,
  not_before  date
);
comment on table app.recurring_runs is
  'Where the run of the recurring orders stands for each company. not_before: dates before it passed while recurring orders were switched off, and are not made afterwards.';
alter table app.recurring_runs enable row level security;
revoke all on app.recurring_runs from public, anon, authenticated;

-- One order of a plan. The same steps as an order typed at the desk (app.jobs_create_entry): number,
-- first stage, history, the customer's last order; every rule of the orders table applies as well.
-- That function itself needs a signed-in person, asks about duplicates and stops at 14 days ahead.
create function app.recurring_place(p_plan public.recurring_plans, p_original date, p_on date) returns uuid
language plpgsql
set search_path = ''
as $$
declare
  v_job  public.jobs;
  v_link text := (select a.map_link from public.customer_addresses a where a.tenant_id = p_plan.tenant_id and a.id = p_plan.address_id);
begin
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, is_at_customer_home, is_number_pending, order_source,
                           requested_on, needs_text, is_pending_lead, stage_id, person_id, location_kind, location_link, recurring_plan_id, recurring_for_on)
  values (p_plan.tenant_id, p_plan.branch_id, p_plan.workspace_id, app.jobs_next_number(p_plan.tenant_id, p_plan.workspace_id), p_plan.customer_id, p_plan.address_id,
          true, false, 'recurring', p_on, p_plan.needs_text, false, app.jobs_tag_stage(p_plan.tenant_id, p_plan.workspace_id, 'new'),
          (select cp.id from public.customer_people cp where cp.tenant_id = p_plan.tenant_id and cp.id = p_plan.person_id and cp.erased_at is null),
          case when v_link is null then 'typed' else 'map_link' end, v_link, p_plan.id, p_original)
  returning * into v_job;
  perform app.jobs_history(v_job, 'entered', null, v_job.stage_id, 'recurring');
  update public.customers set last_job_at = now() where tenant_id = p_plan.tenant_id and id = p_plan.customer_id;
  return v_job.id;
end;
$$;

-- A date that was not made, with the reason; the desk gets it as a task unless nobody expected it.
create function app.recurring_miss(p_plan public.recurring_plans, p_original date, p_why text) returns void
language plpgsql
set search_path = ''
as $$
begin
  insert into public.recurring_plan_dates as x (tenant_id, plan_id, original_on, state, missed_why)
  values (p_plan.tenant_id, p_plan.id, p_original, 'missed', p_why)
  on conflict (tenant_id, plan_id, original_on) do update set state = 'missed', missed_why = excluded.missed_why, new_on = null, changed_by = null;
  if p_why <> 'switched_off' then
    perform app.recurring_log(p_plan, 'date_missed', p_original => p_original, p_details => jsonb_build_object('why', p_why));
    perform app.recurring_item(p_plan, 'recurring_problem', now(), 'missed:' || p_original, p_why);
  end if;
end;
$$;

-- Everything that is due for one plan.
create function app.recurring_work(p_plan_id uuid, p_today date, p_not_before date, out made integer, out missed integer)
language plpgsql
set search_path = ''
as $$
declare
  v_plan     public.recurring_plans;
  v_why      text;
  v_original date;
  v_target   date;
  v_on       date;
  v_waiting  boolean;
  v_person   uuid;
begin
  made := 0;
  missed := 0;
  -- Somebody is changing it right now: their change brings it back within a minute.
  select * into v_plan from public.recurring_plans p where p.id = p_plan_id for update skip locked;
  if v_plan.id is null or v_plan.due_on is null or v_plan.due_on > p_today then
    return;
  end if;
  if v_plan.status = 'active' then
    v_why := app.recurring_unfit(v_plan);
    if v_why is not null then
      perform app.recurring_auto_pause(array[v_plan.id], v_why);
      select * into v_plan from public.recurring_plans p where p.id = p_plan_id;
    end if;
  end if;

  while v_plan.status = 'active' loop
    -- The earliest that is due: the next planned date, or one a person moved.
    select d.original_on, d.target into v_original, v_target
    from (select v_plan.next_on as original_on, v_plan.next_on as target where v_plan.next_on is not null
          union all
          select x.original_on, x.new_on from public.recurring_plan_dates x
          where x.tenant_id = v_plan.tenant_id and x.plan_id = v_plan.id and x.state = 'moved' and not app.recurring_is_made(v_plan, x.original_on)) d
    where d.target - v_plan.days_ahead <= p_today
    order by d.target, d.original_on limit 1;
    exit when not found;
    if v_target < p_not_before then
      perform app.recurring_miss(v_plan, v_original, 'switched_off');
    elsif v_plan.plan_type = 'reminder' then
      -- A call can always still be made.
      perform app.recurring_item(v_plan, 'reminder_plan_call', now(), v_original::text);
    elsif v_target < p_today - 1 then
      perform app.recurring_miss(v_plan, v_original, 'late');
      missed := missed + 1;
    else
      -- Most days are open; the search for the next open one looks at a whole year.
      v_on := greatest(v_target, p_today);
      if not app.branch_is_open_on(v_plan.branch_id, v_on) then
        v_on := app.branch_next_open_day(v_plan.branch_id, v_on);
      end if;
      if v_on is null then
        perform app.recurring_miss(v_plan, v_original, 'no_open_day');
        missed := missed + 1;
      else
        perform app.recurring_place(v_plan, v_original, v_on);
        made := made + 1;
      end if;
    end if;
    v_plan := app.recurring_point(v_plan.id, v_plan.next_on);
  end loop;

  if v_plan.ends_on < p_today then
    v_waiting := v_plan.status = 'active' and exists (select 1 from public.recurring_plan_dates x
      where x.tenant_id = v_plan.tenant_id and x.plan_id = v_plan.id and x.state = 'moved' and not app.recurring_is_made(v_plan, x.original_on));
    if not v_waiting then
      update public.recurring_plans p set status = 'expired', pause_kind = null, ended_at = now(), next_on = null, due_on = null where p.id = v_plan.id returning * into v_plan;
      perform app.recurring_log(v_plan, 'expired');
      perform app.recurring_close_items(v_plan, array['recurring_confirm', 'plan_expiry_reminder'], 'cancelled');
      -- Why it stood still no longer matters; a date that was not made does, also the last one.
      update public.follow_up_items f set status = 'cancelled', done_at = now()
      where f.tenant_id = v_plan.tenant_id and f.recurring_plan_id = v_plan.id and f.kind = 'recurring_problem' and f.status = 'open'
        and f.dedupe_key like v_plan.id || ':problem:%';
      -- A message only to somebody who had a plan, and may be written to.
      if v_plan.confirmed_at is not null and app.recurring_unfit(v_plan) is distinct from 'no_contact' then
        perform app.recurring_item(v_plan, 'plan_expired_message', now(), 'ended');
      end if;
    end if;
  elsif v_plan.status in ('active', 'paused') and v_plan.confirmed_at is not null and v_plan.ends_on - 7 <= p_today and v_plan.ends_on - 7 > v_plan.began_on
        and app.recurring_unfit(v_plan) is distinct from 'no_contact' then
    if app.recurring_item(v_plan, 'plan_expiry_reminder', now(), v_plan.ends_on::text) then
      -- The person who signed the customer up; when they have left, the location's managers.
      for v_person in
        select sp.id from public.staff_profiles sp where sp.tenant_id = v_plan.tenant_id and sp.id = v_plan.signed_by_staff_id and sp.status = 'active'
        union all
        select x from app.recurring_people(v_plan.tenant_id, v_plan.branch_id, null) x
        where not exists (select 1 from public.staff_profiles sp where sp.tenant_id = v_plan.tenant_id and sp.id = v_plan.signed_by_staff_id and sp.status = 'active')
      loop
        perform app.notify(v_plan.tenant_id, v_person, 'jobs.recurring_ending', jsonb_build_object('day', v_plan.ends_on), 'recurring_plans', v_plan.id, '/recurring/' || v_plan.id);
      end loop;
    end if;
    perform app.recurring_point(v_plan.id, v_plan.next_on);
  end if;
end;
$$;

create function app.run_recurring_orders(p_now timestamptz default now(), p_most interval default '3 seconds') returns integer
language plpgsql security definer
set search_path = ''
as $$
declare
  v_co    record;
  v_state app.recurring_runs;
  v_plan  record;
  v_work  record;
  v_key   text;
  v_count integer := 0;
  v_until timestamptz := clock_timestamp() + p_most;
  v_more  boolean;
  v_who   uuid;
begin
  -- One run at a time: a second one at the same moment leaves the work to the first.
  if not pg_try_advisory_xact_lock(hashtextextended('homedesk-recurring-orders', 0)) then
    return 0;
  end if;
  for v_co in
    select ts.tenant_id, d.today
    from public.tenant_settings ts
    cross join lateral (select (p_now at time zone ts.time_zone)::date as today) d
    left join app.recurring_runs r on r.tenant_id = ts.tenant_id
    -- A company whose run stopped halfway is finished first of all: its alerts are still to come.
    where r.after_plan is not null
       or exists (select 1 from public.recurring_plans p where p.tenant_id = ts.tenant_id and p.due_on <= d.today)
      and (r.finished_at is null or r.finished_at not between p_now - interval '1 hour' and p_now or r.finished_on < d.today
           or exists (select 1 from public.recurring_plans p where p.tenant_id = ts.tenant_id and p.due_on <= d.today
                        and coalesce(p.updated_at, p.created_at) > r.finished_at - interval '1 minute'))
    order by r.finished_at nulls first
  loop
    exit when clock_timestamp() > v_until;
    insert into app.recurring_runs (tenant_id) values (v_co.tenant_id) on conflict do nothing;
    select * into v_state from app.recurring_runs r where r.tenant_id = v_co.tenant_id;
    if app.tenant_paused(v_co.tenant_id) or not app.module_on(v_co.tenant_id, 'recurring_orders') then
      update app.recurring_runs set is_off = true, finished_at = p_now, finished_on = v_co.today, after_plan = null, tally = '{}' where tenant_id = v_co.tenant_id;
      continue;
    end if;
    if v_state.is_off then
      v_state.is_off := false;
      v_state.not_before := v_co.today;
    end if;
    loop
      v_more := false;
      for v_plan in
        select p.id, p.branch_id from public.recurring_plans p
        where p.tenant_id = v_co.tenant_id and p.due_on <= v_co.today and (v_state.after_plan is null or p.id > v_state.after_plan)
        order by p.id limit 200
      loop
        begin
          select * into v_work from app.recurring_work(v_plan.id, v_co.today, v_state.not_before);
          v_count := v_count + v_work.made;
          foreach v_key in array array['made', 'missed'] loop
            if (to_jsonb(v_work) ->> v_key)::integer > 0 then
              v_state.tally := jsonb_set(v_state.tally, array[v_key || ':' || v_plan.branch_id],
                to_jsonb(coalesce((v_state.tally ->> (v_key || ':' || v_plan.branch_id))::integer, 0) + (to_jsonb(v_work) ->> v_key)::integer));
            end if;
          end loop;
        exception when others then
          -- This plan again in an hour; the others are not kept waiting.
          raise warning 'recurring order failed: % (%)', sqlerrm, sqlstate;
          perform app.note_job_failure('homedesk-every-minute', 'recurring_orders', v_co.tenant_id, sqlstate, sqlerrm);
        end;
        v_state.after_plan := v_plan.id;
        v_more := true;
        exit when clock_timestamp() > v_until;
      end loop;
      exit when not v_more or clock_timestamp() > v_until;
    end loop;
    if v_more then
      update app.recurring_runs set after_plan = v_state.after_plan, tally = v_state.tally, is_off = false, not_before = v_state.not_before where tenant_id = v_co.tenant_id;
      exit;
    end if;
    -- One alert for each location, however many orders: it is often just after midnight.
    for v_key in select jsonb_object_keys(v_state.tally) loop
      for v_who in
        select x from app.job_queue_watchers(v_co.tenant_id, split_part(v_key, ':', 2)::uuid) x where v_key like 'made:%'
        union
        select x from app.recurring_people(v_co.tenant_id, split_part(v_key, ':', 2)::uuid, null) x where v_key like 'missed:%'
      loop
        perform app.notify(v_co.tenant_id, v_who, case when v_key like 'made:%' then 'jobs.recurring_made' else 'jobs.recurring_missed' end,
          jsonb_build_object('count', (v_state.tally ->> v_key)::integer, 'branch', (select b.name from public.branches b where b.id = split_part(v_key, ':', 2)::uuid)),
          'branches', split_part(v_key, ':', 2)::uuid, case when v_key like 'made:%' then '/jobs' else '/follow-ups' end);
      end loop;
    end loop;
    update app.recurring_runs set finished_at = p_now, finished_on = v_co.today, after_plan = null, tally = '{}', is_off = false, not_before = v_state.not_before
    where tenant_id = v_co.tenant_id;
  end loop;
  return v_count;
end;
$$;

do $$
declare v_f regprocedure;
begin
  for v_f in select p.oid::regprocedure from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
             where n.nspname = 'app' and p.proname in ('recurring_place', 'recurring_miss', 'recurring_work', 'run_recurring_orders')
  loop
    execute format('revoke all on function %s from public, anon, authenticated', v_f);
    execute format('grant execute on function %s to service_role', v_f);
  end loop;
end;
$$;

-- Changes to the text of a function as it stands, so what other changes added to it is kept.
create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare v_def text := pg_get_functiondef(p_function);
begin
  if (length(v_def) - length(replace(v_def, p_from, ''))) <> length(p_from) then
    raise exception 'recurring orders: % does not have "%" exactly once', p_function, p_from;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;
select pg_temp.swap('app.run_every_minute(timestamptz)', '  update app.every_minute_state s
  set checked_at', '  -- Recurring orders (DL-6101): at most once an hour for each company, in short pieces.
  begin
    v_out := v_out || jsonb_strip_nulls(jsonb_build_object(''recurring_orders'', nullif(app.run_recurring_orders(p_now), 0)));
  exception when others then
    raise warning ''run_recurring_orders failed: % (%)'', sqlerrm, sqlstate;
    perform app.note_job_failure(''homedesk-every-minute'', ''recurring_orders'', null, sqlstate, sqlerrm);
  end;

  update app.every_minute_state s
  set checked_at');
-- A company that is removed takes its row with it.
select pg_temp.swap('app.p4_remove_tenant_data(uuid)', '  delete from app.delay_alerts_sent where tenant_id = p_tenant;',
  '  delete from app.recurring_runs where tenant_id = p_tenant;
  delete from app.delay_alerts_sent where tenant_id = p_tenant;');
-- To the phone: what somebody has to do something about. Not the orders that were made.
select pg_temp.swap('app.push_events()', '''insights.morning_briefing''',
  '''insights.morning_briefing'', ''jobs.recurring_paused'', ''jobs.recurring_paused_many'', ''jobs.recurring_missed'', ''jobs.recurring_ending''');
-- And to the list from which a company picks how, and to whom, each alert goes.
select pg_temp.swap('app.notification_catalogue()', $x$    ('insights.morning_briefing', $x$, $x$    ('jobs.recurring_ending', true, array['date']),
    ('jobs.recurring_made', false, array['count', 'branch']),
    ('jobs.recurring_missed', true, array['count', 'branch']),
    ('jobs.recurring_paused', true, array[]::text[]),
    ('jobs.recurring_paused_many', true, array['count', 'branch']),
    ('insights.morning_briefing', $x$);
drop function pg_temp.swap(regprocedure, text, text);
