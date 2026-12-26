-- M6, morning briefing (Phase 2 section 11.6; DL-6010 to DL-6014; card TC-P22M6-02). Tier C.
--
-- Every morning, at the company's own time, the Owner and each branch manager get one alert, and a
-- page with yesterday and today for their locations. Every number on the page is the number of the
-- list it opens: the orders and the money come from the shared figures of the reports (DL-5800).
--
-- 1. Two settings: on or off, and the time. Existing companies start with it on, at 8:00.
-- 2. app.briefing_days: which company had its briefing on which day, so nobody gets two.
-- 3. The figures, for the page and the alert alike.
-- 4. The page: public.morning_briefing(day). It only shows a line whose list the person may open.
-- 5. The alert: app.run_morning_briefings, called by the one every-minute job.
-- 6. Two lists that were missing: orders completed, orders planned.
set local lock_timeout = '5s';

-- --------------------------------------------------------------------------------- 1. the settings
alter table public.tenant_settings
  add column is_morning_briefing_on boolean not null default true,
  add column morning_briefing_at time not null default '08:00',
  add constraint tenant_settings_morning_briefing_at_morning check (morning_briefing_at between '04:00' and '11:59');
comment on column public.tenant_settings.is_morning_briefing_on is 'The Owner and the branch managers get a briefing every morning.';
comment on column public.tenant_settings.morning_briefing_at is 'When it goes out, by the company''s own clock.';

-- ------------------------------------------------------------------------------ 2. one for each day
create table app.briefing_days (
  tenant_id  uuid not null references public.tenants (id) on delete restrict,
  day        date not null,
  recipients integer,
  created_at timestamptz not null default now(),
  primary key (tenant_id, day)
);
comment on table app.briefing_days is
  'One row for each company and morning: the briefing of that day went out to so many people, or (recipients empty) was passed over because it was switched on, or moved, after its time.';
alter table app.briefing_days enable row level security;
revoke all on app.briefing_days from public, anon, authenticated;

-- Switched on, or moved to a time that has already passed today: the first one comes tomorrow, not
-- in the middle of the day. Moved again to a time still to come: today after all. Saved without a
-- change: nothing, so a briefing that failed is still tried again.
create function app.tg_briefing_from_tomorrow() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_now timestamp := now() at time zone new.time_zone;
begin
  if tg_op = 'UPDATE' and (new.is_morning_briefing_on, new.morning_briefing_at, new.time_zone)
                          is not distinct from (old.is_morning_briefing_on, old.morning_briefing_at, old.time_zone) then
    return null;
  end if;
  if v_now::time < new.morning_briefing_at then
    delete from app.briefing_days where tenant_id = new.tenant_id and day = v_now::date and recipients is null;
  elsif new.is_morning_briefing_on then
    insert into app.briefing_days (tenant_id, day) values (new.tenant_id, v_now::date) on conflict do nothing;
  end if;
  return null;
end;
$$;
revoke all on function app.tg_briefing_from_tomorrow() from public, anon, authenticated;
create trigger tenant_settings_briefing_from_tomorrow
  after insert or update of is_morning_briefing_on, morning_briefing_at, time_zone on public.tenant_settings
  for each row execute function app.tg_briefing_from_tomorrow();
-- The day this arrives counts as passed where its morning is over.
insert into app.briefing_days (tenant_id, day)
select ts.tenant_id, (now() at time zone ts.time_zone)::date from public.tenant_settings ts
where (now() at time zone ts.time_zone)::time >= ts.morning_briefing_at;

-- Late orders are counted by location and day; the table's own key starts with the order.
create index delay_alerts_sent_branch_started_idx on app.delay_alerts_sent (tenant_id, branch_id, started_at);

-- ---------------------------------------------------------------------------------- 3. the figures
-- Orders of the day before p_day, and those planned for p_day. Late as in the report Late orders.
create function app.briefing_orders(p_tenant_id uuid, p_branch_ids uuid[], p_day date)
returns table (branch_id uuid, completed bigint, late bigint, cancelled bigint, planned bigint)
language sql stable security definer
set search_path = ''
as $$
  with t as (
    select (p_day - 1)::timestamp at time zone ts.time_zone as from_at, p_day::timestamp at time zone ts.time_zone as to_at
    from public.tenant_settings ts where ts.tenant_id = p_tenant_id)
  select b.id,
    (select count(*) from t, app.fig_orders o where o.tenant_id = p_tenant_id and o.branch_id = b.id
       and o.is_completed and o.completed_at >= t.from_at and o.completed_at < t.to_at),
    (select count(distinct a.job_id) from t, app.delay_alerts_sent a join app.fig_orders o on o.tenant_id = a.tenant_id and o.job_id = a.job_id
       where a.tenant_id = p_tenant_id and a.branch_id = b.id and o.branch_id = b.id and a.started_at >= t.from_at and a.started_at < t.to_at),
    (select count(*) from t, app.fig_orders o where o.tenant_id = p_tenant_id and o.branch_id = b.id
       and o.cancelled_at >= t.from_at and o.cancelled_at < t.to_at),
    (select count(*) from app.fig_orders o where o.tenant_id = p_tenant_id and o.branch_id = b.id and o.is_open and o.due_on = p_day)
  from unnest(p_branch_ids) b(id)
$$;

-- Cash still held, now, where the person stands: the place the reports Cash with staff and Outside
-- drivers' cash give it (app.fig_cash_places). p_branch_ids is every location the reader may open
-- those reports for, never a part of them: so nobody's cash is counted twice, and none is missed.
create function app.briefing_cash(p_tenant_id uuid, p_branch_ids uuid[])
returns table (branch_id uuid, staff_id uuid, driver_id uuid, amount numeric)
language sql stable security definer
set search_path = ''
as $$
  select * from (
    select p.branch_id, p.staff_id, p.driver_id,
           case when p.staff_id is not null then (select c.cash_in_hand_amount from app.money_staff_cash(p_tenant_id, p.staff_id) c)
                else app.money_driver_cash(p_tenant_id, p.driver_id) end as amount
    from app.fig_cash_places(p_tenant_id, p_branch_ids) p) x
  where x.amount <> 0
$$;

-- Days with money that nobody closed, in the 31 days before p_day (a day can be closed that long after).
create function app.briefing_days_open(p_tenant_id uuid, p_branch_ids uuid[], p_day date)
returns table (branch_id uuid, business_date date)
language sql stable security definer
set search_path = ''
as $$
  select x.branch_id, x.business_date
  from (select p.branch_id, p.business_date from public.payments p
        where p.tenant_id = p_tenant_id and p.branch_id = any (p_branch_ids) and p.business_date between p_day - 31 and p_day - 1
        union
        select h.branch_id, h.business_date from public.cash_handovers h
        where h.tenant_id = p_tenant_id and h.branch_id = any (p_branch_ids) and h.business_date between p_day - 31 and p_day - 1) x
  where not exists (select 1 from public.day_closes d where d.tenant_id = p_tenant_id and d.branch_id = x.branch_id and d.business_date = x.business_date)
$$;
revoke all on function app.briefing_orders(uuid, uuid[], date), app.briefing_cash(uuid, uuid[]), app.briefing_days_open(uuid, uuid[], date)
  from public, anon, authenticated;
grant execute on function app.briefing_orders(uuid, uuid[], date), app.briefing_cash(uuid, uuid[]), app.briefing_days_open(uuid, uuid[], date)
  to service_role;

-- The locations each person is briefed about: all for the Owner; for a branch manager their own and
-- those under them, without the ones where Insights is switched off for them.
create function app.briefing_people(p_tenant_id uuid)
returns table (staff_id uuid, branch_id uuid, is_owner boolean)
language sql stable security definer
set search_path = ''
as $$
  select sp.id, b.id, true
  from public.staff_profiles sp
  join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id and r.is_built_in and r.base_key = 'owner'
  join public.branches b on b.tenant_id = sp.tenant_id and b.is_active
  where sp.tenant_id = p_tenant_id and sp.status = 'active'
  union
  select sp.id, b.id, false
  from public.branch_managers bm
  join public.staff_profiles sp on sp.tenant_id = bm.tenant_id and sp.id = bm.staff_id and sp.status = 'active'
  join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id and not (r.is_built_in and r.base_key = 'owner')
  join public.branches b on b.tenant_id = bm.tenant_id and b.is_active and (b.id = bm.branch_id or b.parent_branch_id = bm.branch_id)
  where bm.tenant_id = p_tenant_id and bm.is_active and not app.staff_area_off_at(p_tenant_id, sp.id, b.id, 'insights')
$$;
revoke all on function app.briefing_people(uuid) from public, anon, authenticated;
grant execute on function app.briefing_people(uuid) to service_role;

-- ------------------------------------------------------------------------------------- 4. the page
-- p_is_short: only what the card on Today shows, the orders and the days not closed.
create function app.briefing_page(p_day date, p_is_short boolean) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_today  date;
  v_day    date;
  v_mine   uuid[];
  v_orders uuid[] := '{}';
  v_money  uuid[] := '{}';
  v_seen   uuid[];
  v_close  uuid[];
  v_compl  uuid[];
  v_names  uuid[];
  v_out    jsonb;
begin
  if v_tenant is null or coalesce(app.session_is_ai_connector(), false) or not app.module_on(v_tenant, 'insights') then
    return null;
  end if;
  v_today := app.tenant_today(v_tenant);
  v_day := coalesce(p_day, v_today);
  if v_day > v_today or v_day < v_today - 31 then
    return null;
  end if;
  v_mine := array(select p.branch_id from app.briefing_people(v_tenant) p where p.staff_id = app.current_staff_id());
  if cardinality(v_mine) = 0 then
    return null;
  end if;
  -- A line is only there when its list opens for this person at that location.
  if app.report_may_open('jobs_completed') then
    v_orders := array(select unnest(v_mine) intersect select unnest(app.report_branch_ids('jobs_completed')));
  end if;
  if app.report_may_open('day_end') then
    v_money := array(select unnest(v_mine) intersect select unnest(app.report_branch_ids('day_end')));
  end if;
  v_close := array(select b from unnest(v_mine) b where app.money_can_close(b));
  v_seen := v_money;
  if p_is_short then
    v_money := '{}';
    v_compl := '{}';
  else
    v_compl := array(select b from unnest(v_mine) b where app.complaints_can_manage(b));
  end if;
  v_names := array(select unnest(v_money) intersect select unnest(app.branch_ids_with('money.view_all_cash')));

  with ord as (select * from app.briefing_orders(v_tenant, v_orders, v_day)),
  mon as (select f.branch_id, f.billed, f.received from app.money_day_figures(v_tenant, v_money, v_day - 1, v_day - 1) f),
  cash as (select c.* from app.briefing_cash(v_tenant, case when v_money = '{}' then v_money else app.report_branch_ids('cash_handover') end) c
           where c.branch_id = any (v_money)),
  com as (select c.branch_id, count(*) as n from public.complaints c
          where c.tenant_id = v_tenant and c.branch_id = any (v_compl) and c.status in ('open', 'in_progress', 'reopened') group by c.branch_id),
  open_days as (select * from app.briefing_days_open(v_tenant, array(select unnest(v_seen) union select unnest(v_close)), v_day))
  select jsonb_build_object(
    'day', v_day, 'today', v_today, 'server_time', now(),
    'is_on', ts.is_morning_briefing_on, 'at', to_char(ts.morning_briefing_at, 'HH24:MI'),
    'not_closed', coalesce((
      select jsonb_agg(jsonb_build_object('branch_id', b.id, 'branch_name', b.name, 'can_close', b.id = any (v_close), 'days', d.days)
                       order by d.first_day, b.name, b.id)
      from (select o.branch_id, min(o.business_date) as first_day, jsonb_agg(o.business_date order by o.business_date) as days
            from open_days o group by o.branch_id) d
      join public.branches b on b.id = d.branch_id), '[]'::jsonb),
    'branches', (
      select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name)
          || case when b.id = any (v_orders) then
               (select jsonb_build_object('completed', o.completed, 'late', o.late, 'cancelled', o.cancelled, 'planned', o.planned) from ord o where o.branch_id = b.id)
             else '{}'::jsonb end
          || case when b.id = any (v_money) then jsonb_build_object(
               'billed', coalesce((select m.billed from mon m where m.branch_id = b.id), 0),
               'received', coalesce((select m.received from mon m where m.branch_id = b.id), 0),
               'held', coalesce((select sum(c.amount) from cash c where c.branch_id = b.id and c.staff_id is not null), 0),
               'driver_held', coalesce((select sum(c.amount) from cash c where c.branch_id = b.id and c.driver_id is not null), 0))
             else '{}'::jsonb end
          || case when b.id = any (v_names) then jsonb_build_object('holders', coalesce((
               select jsonb_agg(jsonb_build_object('kind', case when c.staff_id is null then 'driver' else 'staff' end, 'amount', c.amount,
                        'name', coalesce((select e.name from public.external_drivers e where e.tenant_id = v_tenant and e.id = c.driver_id),
                                         (select d.full_name from public.staff_directory() d where d.id = c.staff_id)))
                        order by c.amount desc, c.staff_id, c.driver_id)
               from cash c where c.branch_id = b.id), '[]'::jsonb))
             else '{}'::jsonb end
          || case when b.id = any (v_compl) then jsonb_build_object('complaints', coalesce((select c.n from com c where c.branch_id = b.id), 0))
             else '{}'::jsonb end
        order by b.name, b.id)
      from public.branches b where b.tenant_id = v_tenant and b.id = any (v_mine)))
  into v_out
  from public.tenant_settings ts where ts.tenant_id = v_tenant;
  return v_out;
end;
$$;
revoke all on function app.briefing_page(date, boolean) from public, anon;
grant execute on function app.briefing_page(date, boolean) to authenticated, service_role;

-- As the person: follow-ups are counted from their own list, so the number is that list's.
create function public.morning_briefing(p_day date default null, p_is_short boolean default false) returns jsonb
language plpgsql stable
set search_path = ''
as $$
declare
  v_out jsonb := app.briefing_page(p_day, coalesce(p_is_short, false));
begin
  if v_out is null then
    return null;
  end if;
  if not coalesce(p_is_short, false) and v_out ->> 'day' = v_out ->> 'today'
     and (app.is_owner() or app.has_permission('leads.work_own') or app.has_permission('leads.import_assign') or app.has_permission('jobs.view_queue')) then
    v_out := v_out || jsonb_build_object('follow_ups', jsonb_array_length(public.follow_up_list('{}'::jsonb) -> 'rows'));
  end if;
  return v_out;
end;
$$;
revoke all on function public.morning_briefing(date, boolean) from public, anon;
grant execute on function public.morning_briefing(date, boolean) to authenticated;

-- ------------------------------------------------------------------------------------ 5. the alert
-- p_most: after so long no new company is begun; the next minute goes on with the others, so many large
-- companies at one hour never run into the time limit of the every-minute job.
create function app.run_morning_briefings(p_now timestamptz default now(), p_most interval default '20 seconds') returns integer
language plpgsql security definer
set search_path = ''
as $$
declare
  v_count integer := 0;
  v_sent  integer;
  v_row   record;
  v_one   record;
  v_until timestamptz;
begin
  for v_row in
    select ts.tenant_id, (p_now at time zone ts.time_zone)::date as day
    from public.tenant_settings ts
    where ts.is_morning_briefing_on and (p_now at time zone ts.time_zone)::time >= ts.morning_briefing_at
      and not exists (select 1 from app.briefing_days d where d.tenant_id = ts.tenant_id and d.day = (p_now at time zone ts.time_zone)::date)
  loop
    exit when clock_timestamp() > v_until;
    v_until := coalesce(v_until, clock_timestamp() + p_most);
    begin
      insert into app.briefing_days (tenant_id, day, recipients) values (v_row.tenant_id, v_row.day, 0) on conflict do nothing;
      continue when not found;
      continue when app.tenant_paused(v_row.tenant_id) or not app.module_on(v_row.tenant_id, 'insights');
      v_sent := 0;
      for v_one in
        with people as materialized (select * from app.briefing_people(v_row.tenant_id)),
        places as materialized (select distinct p.branch_id from people p),
        -- The same rights as the lists on the page.
        see as materialized (
          select p.staff_id, p.branch_id,
            p.is_owner or (p.staff_id in (select app.branch_staff_with(v_row.tenant_id, p.branch_id, 'insights.view_reports'))
                           and not app.staff_area_off_at(v_row.tenant_id, p.staff_id, p.branch_id, 'jobs')) as orders,
            p.is_owner or p.staff_id in (select app.branch_staff_with(v_row.tenant_id, p.branch_id, 'money.close_day'))
              or (not app.staff_area_off_at(v_row.tenant_id, p.staff_id, p.branch_id, 'money')
                  and (p.staff_id in (select app.branch_staff_with(v_row.tenant_id, p.branch_id, 'insights.view_money_reports'))
                       or exists (select 1 from public.branches b where b.id = p.branch_id and b.is_in_charge_day_closer and b.in_charge_staff_id = p.staff_id))) as money,
            exists (select 1 from unnest(array['jobs.manage_complaints', 'leads.work_own', 'leads.import_assign', 'jobs.view_queue']) k
                    where p.staff_id in (select app.branch_staff_with(v_row.tenant_id, p.branch_id, k))) as other
          from people p),
        ord as materialized (select * from app.briefing_orders(v_row.tenant_id, array(select branch_id from places), v_row.day)),
        shut as materialized (select o.branch_id, b.name, min(o.business_date) as first_day, count(*) as days
                              from app.briefing_days_open(v_row.tenant_id, array(select branch_id from places), v_row.day) o
                              join public.branches b on b.id = o.branch_id group by o.branch_id, b.name)
        select s.staff_id, bool_or(s.orders) as orders, bool_or(s.money) as money,
               coalesce(sum(o.completed) filter (where s.orders), 0) as completed, coalesce(sum(o.late) filter (where s.orders), 0) as late,
               coalesce(sum(o.cancelled) filter (where s.orders), 0) as cancelled, coalesce(sum(o.planned) filter (where s.orders), 0) as planned,
               count(c.branch_id) filter (where s.money) as not_closed,
               array_agg(c.name order by c.first_day, c.name) filter (where s.money and c.branch_id is not null) as places
        from see s
        left join ord o on o.branch_id = s.branch_id
        left join shut c on c.branch_id = s.branch_id
        group by s.staff_id
        having bool_or(s.orders or s.money or s.other)
      loop
        -- Counts, the day and names of locations. Never a customer, an amount or a staff name: a
        -- phone shows this on its locked screen.
        perform app.notify(v_row.tenant_id, v_one.staff_id, 'insights.morning_briefing', jsonb_strip_nulls(jsonb_build_object(
          'day', v_row.day, 'not_closed', case when v_one.money then v_one.not_closed end,
          'places', array_to_string(v_one.places[1:3], ', ') || case when cardinality(v_one.places) > 3 then ' +' || cardinality(v_one.places) - 3 else '' end,
          'variant', coalesce(nullif(concat_ws('_',
            case when not v_one.orders and not v_one.money then 'open' when not v_one.orders then 'no_orders' when v_one.completed + v_one.late + v_one.cancelled = 0 then 'quiet' end,
            case when v_one.not_closed > 0 then 'not_closed' end), ''), 'full'))
          || case when v_one.orders then jsonb_build_object('completed', v_one.completed, 'late', v_one.late, 'cancelled', v_one.cancelled, 'planned', v_one.planned)
             else '{}'::jsonb end),
          null, null, '/briefing?day=' || v_row.day);
        v_sent := v_sent + 1;
      end loop;
      update app.briefing_days set recipients = v_sent where tenant_id = v_row.tenant_id and day = v_row.day;
      v_count := v_count + v_sent;
    exception when others then
      -- This company again next minute; the others are not kept waiting.
      raise warning 'morning briefing failed: % (%)', sqlerrm, sqlstate;
      perform app.note_job_failure('homedesk-every-minute', 'morning_briefing', v_row.tenant_id, sqlstate, sqlerrm);
    end;
  end loop;
  return v_count;
end;
$$;
revoke all on function app.run_morning_briefings(timestamptz, interval) from public, anon, authenticated;
grant execute on function app.run_morning_briefings(timestamptz, interval) to service_role;

-- Changes to the text of a function as it stands, so what other changes added to it is kept.
create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare v_def text := pg_get_functiondef(p_function);
begin
  if (length(v_def) - length(replace(v_def, p_from, ''))) <> length(p_from) then
    raise exception 'morning briefing: % does not have "%" exactly once', p_function, p_from;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;
select pg_temp.swap('app.run_every_minute(timestamptz)', '  update app.every_minute_state s
  set checked_at', '  -- The morning briefing (DL-6010): once for each company and day.
  begin
    v_out := v_out || jsonb_strip_nulls(jsonb_build_object(''briefings'', nullif(app.run_morning_briefings(p_now), 0)));
  exception when others then
    raise warning ''run_morning_briefings failed: % (%)'', sqlerrm, sqlstate;
    perform app.note_job_failure(''homedesk-every-minute'', ''briefings'', null, sqlstate, sqlerrm);
  end;

  update app.every_minute_state s
  set checked_at');
-- A company that is removed takes its rows with it.
select pg_temp.swap('app.p4_remove_tenant_data(uuid)', '  delete from app.delay_alerts_sent where tenant_id = p_tenant;',
  '  delete from app.briefing_days where tenant_id = p_tenant;
  delete from app.delay_alerts_sent where tenant_id = p_tenant;');
-- In the list of staff alerts too, so a company can switch its push and email like any other. A text of the
-- company's own can name the day only: not everybody who gets the alert may see the figures.
select pg_temp.swap('app.notification_catalogue()', $x$    ('money.cash_overdue', $x$, $x$    ('insights.morning_briefing', true, array['date']),
    ('money.cash_overdue', $x$);
select pg_temp.swap('app.push_events()', '''jobs.complaint_escalated_ow''', '''jobs.complaint_escalated_ow'', ''insights.morning_briefing''');

-- The Owner's switch and time.
create function public.briefing_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_on boolean;
  v_at time;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if app.current_tenant_id() is null then
    perform app.jobs_fail('not_signed_in', 'Sign in first.', '42501');
  end if;
  if p_action is distinct from 'save' then
    perform app.jobs_fail('value_invalid', 'Unknown action.', '22023');
  end if;
  if not coalesce(app.is_owner(), false) then
    perform app.jobs_fail('not_allowed', 'Only the Owner can change the morning briefing.', '42501');
  end if;
  if jsonb_typeof(p_args -> 'is_on') is distinct from 'boolean' or coalesce(p_args ->> 'at', '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then
    perform app.jobs_fail('value_invalid', 'Give on or off and a time of day.', '22023');
  end if;
  v_on := (p_args ->> 'is_on')::boolean;
  v_at := (p_args ->> 'at')::time;
  if v_at not between '04:00' and '11:59' then
    perform app.jobs_fail('briefing_time_invalid', 'Choose a time between 4:00 AM and 11:59 AM.', '22023');
  end if;
  update public.tenant_settings set is_morning_briefing_on = v_on, morning_briefing_at = v_at where tenant_id = app.current_tenant_id();
  return jsonb_build_object('is_on', v_on, 'at', to_char(v_at, 'HH24:MI'));
end;
$$;
revoke all on function public.briefing_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.briefing_action(uuid, inet, text, jsonb) to service_role;
select pg_temp.swap('public.keyed_action(text,uuid,inet,text,jsonb,text)', '''branch_hours_action'',', '''branch_hours_action'', ''briefing_action'',');

-- ------------------------------------------------------------------------ 6. two lists of orders
insert into app.reports (report_key, sort_order, group_key, parent_key, kind, permission_keys, gate, area, module_key, branch_limit,
                         source, date_kind, base_where, is_company_wide, branch_expr, workspace_expr, staff_where, order_by)
values
  ('jobs_completed', 310, 'orders', 'jobs_by_workspace', 'table', '{insights.view_reports}', null, 'jobs', null, null,
   'app.fig_orders v left join public.customers c on c.tenant_id = v.tenant_id and c.id = v.customer_id', 'range',
   'v.tenant_id = $1 and v.is_completed and v.completed_at >= $5 and v.completed_at < $6',
   false, 'v.branch_id', 'v.workspace_id', 'v.completed_by = $8', 'v.completed_at desc, v.job_number'),
  ('jobs_planned', 110, 'orders', 'job_sheet', 'table', '{insights.view_reports}', null, 'jobs', null, null,
   'app.fig_orders v left join public.customers c on c.tenant_id = v.tenant_id and c.id = v.customer_id', 'range',
   'v.tenant_id = $1 and v.is_open and v.due_on between $3 and $4',
   false, 'v.branch_id', 'v.workspace_id', 'v.driver_staff_id = $8', 'v.due_on, v.job_number');
insert into app.report_columns (report_key, sort_order, column_key, value_type, expr, choice_key, total, is_group, guard) values
  ('jobs_completed', 1, 'finished_at', 'datetime', 'v.completed_at', null, null, false, null),
  ('jobs_completed', 2, 'order', 'order', 'v.job_number', null, null, false, null),
  ('jobs_completed', 3, 'branch', 'branch', 'v.branch_id', null, null, false, null),
  ('jobs_completed', 4, 'workspace', 'name', 'v.workspace_id', null, null, false, null),
  ('jobs_completed', 5, 'customer', 'customer', 'c.name', null, null, false, null),
  ('jobs_completed', 6, 'completed_by', 'person', 'v.completed_by', null, null, false, null),
  ('jobs_planned', 1, 'due', 'date', 'v.due_on', null, null, false, null),
  ('jobs_planned', 2, 'order', 'order', 'v.job_number', null, null, false, null),
  ('jobs_planned', 3, 'branch', 'branch', 'v.branch_id', null, null, false, null),
  ('jobs_planned', 4, 'workspace', 'name', 'v.workspace_id', null, null, false, null),
  ('jobs_planned', 5, 'customer', 'customer', 'c.name', null, null, false, null),
  ('jobs_planned', 6, 'stage', 'name', 'v.stage_id', null, null, false, null),
  ('jobs_planned', 7, 'window', 'text', 'v.requested_window', null, null, false, null);
drop function pg_temp.swap(regprocedure, text, text);
