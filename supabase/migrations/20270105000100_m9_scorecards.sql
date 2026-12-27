-- M9, scorecards and the leaderboard (docs/win-back-and-scorecards.md sections 4 and 5; DL-6320 to
-- DL-6331; card TC-P22M9-01). Tier C.
--
-- One function lists the work behind every number (app.scorecard_work). The numbers count its rows
-- and the page of orders behind a number lists the same rows, so the two can never differ.
set local lock_timeout = '5s';

create index jobs_dispatched_at_idx on public.jobs (tenant_id, dispatched_at) where dispatched_at is not null;

-- ------------------------------------------------------------------------ 1. the work, row by row
-- delivery, finished, sale: completed orders, on the day of completion. taken: orders entered.
-- sent: orders sent out (is_late: a late alert came first). lead: leads that became an order.
-- driver_rating, rating: the stars for the driver, and the stars for this person's own part.
create function app.scorecard_work(p_tenant_id uuid, p_branch_ids uuid[], p_from date, p_to date, p_staff_id uuid default null)
returns table (measure text, branch_id uuid, staff_id uuid, job_id uuid, happened_at timestamptz, stars smallint, amount numeric, is_late boolean)
language sql stable
set search_path = ''
as $$
  with span as (
    select (p_from::timestamp at time zone ts.time_zone) as t0, ((p_to + 1)::timestamp at time zone ts.time_zone) as t1
    from public.tenant_settings ts where ts.tenant_id = p_tenant_id
  ),
  done as (
    select o.* from app.fig_orders o, span
    where o.tenant_id = p_tenant_id and o.branch_id = any (p_branch_ids) and o.is_completed and o.completed_at >= span.t0 and o.completed_at < span.t1
  ),
  rated as (
    select r.branch_id, r.job_id, r.created_at, r.driver_stars, r.service_stars, j.driver_staff_id
    from public.ratings r join public.jobs j on j.tenant_id = r.tenant_id and j.id = r.job_id, span
    where r.tenant_id = p_tenant_id and r.branch_id = any (p_branch_ids) and r.created_at >= span.t0 and r.created_at < span.t1
  ),
  work as (
    select 'delivery' as measure, d.branch_id, d.driver_staff_id as staff_id, d.job_id, d.completed_at as happened_at, null::smallint as stars, null::numeric as amount, false as is_late from done d
    union all
    -- On the order in two ways is once.
    select 'finished', x.branch_id, x.staff_id, x.job_id, x.completed_at, null, null, false
    from (select d.branch_id, d.driver_staff_id as staff_id, d.job_id, d.completed_at from done d
          union
          select d.branch_id, a.staff_id, d.job_id, d.completed_at from done d
          join public.job_assignments a on a.tenant_id = p_tenant_id and a.job_id = d.job_id and a.removed_at is null) x
    union all
    select 'sale', d.branch_id, d.first_entry_by, d.job_id, d.completed_at, null, d.sales_amount, false from done d
    union all
    select 'taken', o.branch_id, o.first_entry_by, o.job_id, o.created_at, null, null, false
    from app.fig_orders o, span
    where o.tenant_id = p_tenant_id and o.branch_id = any (p_branch_ids) and o.created_at >= span.t0 and o.created_at < span.t1
      and not o.is_cancelled and o.redo_of_job_id is null
    union all
    select 'sent', j.branch_id, j.dispatched_by, j.id, j.dispatched_at, null, null,
           exists (select 1 from app.delay_alerts_sent s where s.tenant_id = j.tenant_id and s.job_id = j.id and s.kind = 'not_dispatched')
    from public.jobs j, span
    where j.tenant_id = p_tenant_id and j.branch_id = any (p_branch_ids) and j.dispatched_at >= span.t0 and j.dispatched_at < span.t1
    union all
    select 'lead', l.branch_id, l.owner_staff_id, j.id, l.converted_at, null, null, false
    from public.leads l join public.jobs j on j.tenant_id = l.tenant_id and j.id = l.converted_job_id and j.cancelled_at is null, span
    where l.tenant_id = p_tenant_id and l.branch_id = any (p_branch_ids) and l.converted_at >= span.t0 and l.converted_at < span.t1
    union all
    select 'driver_rating', r.branch_id, r.driver_staff_id, r.job_id, r.created_at, r.driver_stars, null, false from rated r where r.driver_stars is not null
    union all
    select 'rating', r.branch_id, r.driver_staff_id, r.job_id, r.created_at, r.driver_stars, null, false from rated r where r.driver_stars is not null
    union all
    select 'rating', r.branch_id, a.staff_id, r.job_id, r.created_at, r.service_stars, null, false
    from rated r
    join (select distinct x.job_id, x.staff_id from public.job_assignments x where x.tenant_id = p_tenant_id and x.removed_at is null and x.job_id in (select job_id from rated)) a on a.job_id = r.job_id
    where r.service_stars is not null and (r.driver_stars is null or a.staff_id is distinct from r.driver_staff_id)
  )
  select w.measure, w.branch_id, w.staff_id, w.job_id, w.happened_at, w.stars, w.amount, w.is_late
  from work w where w.staff_id is not null and (p_staff_id is null or w.staff_id = p_staff_id)
$$;

-- The days on which a person was told that their cash is overdue, at the location where they last
-- collected cash before the end of that day.
create function app.scorecard_cash(p_tenant_id uuid, p_from date, p_to date)
returns table (branch_id uuid, staff_id uuid, day date)
language sql stable
set search_path = ''
as $$
  select l.branch_id, d.staff_id, d.day
  from (select distinct m.subject_id as staff_id, m.sent_on as day from app.money_reminders_sent m
        where m.tenant_id = p_tenant_id and m.kind = 'cash_overdue' and m.sent_on between p_from and p_to) d
  join public.tenant_settings ts on ts.tenant_id = p_tenant_id
  -- What they collected decides; a refund or a correction only when there is nothing else. In two steps, so
  -- each reads one row of the index instead of sorting everything the person ever collected.
  cross join lateral (
    select x.branch_id from (
      (select 1 as step, p.branch_id from public.payments p
       where p.tenant_id = p_tenant_id and p.collected_by_staff_id = d.staff_id and p.is_cash_like and not p.is_desk_collection
         and p.created_at < ((d.day + 1)::timestamp at time zone ts.time_zone) and p.kind not in ('refund', 'correction_minus', 'correction_plus')
       order by p.created_at desc, p.id desc limit 1)
      union all
      (select 2, p.branch_id from public.payments p
       where p.tenant_id = p_tenant_id and p.collected_by_staff_id = d.staff_id and p.is_cash_like and not p.is_desk_collection
         and p.created_at < ((d.day + 1)::timestamp at time zone ts.time_zone)
       order by p.created_at desc, p.id desc limit 1)) x
    order by x.step limit 1) l
$$;

-- One row for each person at each location with something to count. Fewer than five ratings: the
-- average, the score and the place stay empty.
create function app.scorecard_rows(p_tenant_id uuid, p_branch_ids uuid[], p_from date, p_to date)
returns table (branch_id uuid, staff_id uuid, deliveries bigint, driver_ratings bigint, driver_average numeric, score numeric, score_place bigint, score_of bigint,
               finished bigint, finished_place bigint, finished_of bigint, ratings bigint, average numeric, overdue_days bigint,
               taken bigint, taken_place bigint, taken_of bigint, sent bigint, sent_on_time bigint, leads bigint, leads_place bigint, leads_of bigint, sales numeric)
language sql stable
set search_path = ''
as $$
  with counted as (
    select w.branch_id, w.staff_id,
           count(*) filter (where w.measure = 'delivery') as deliveries,
           count(*) filter (where w.measure = 'driver_rating') as driver_ratings,
           avg(w.stars) filter (where w.measure = 'driver_rating') as driver_average,
           count(*) filter (where w.measure = 'finished') as finished,
           count(*) filter (where w.measure = 'rating') as ratings,
           avg(w.stars) filter (where w.measure = 'rating') as average,
           count(*) filter (where w.measure = 'taken') as taken,
           count(*) filter (where w.measure = 'sent') as sent,
           count(*) filter (where w.measure = 'sent' and not w.is_late) as sent_on_time,
           count(*) filter (where w.measure = 'lead') as leads,
           coalesce(sum(w.amount) filter (where w.measure = 'sale'), 0) as sales,
           0::bigint as overdue_days
    from app.scorecard_work(p_tenant_id, p_branch_ids, p_from, p_to) w
    group by w.branch_id, w.staff_id
    union all
    select c.branch_id, c.staff_id, 0, 0, null, 0, 0, null, 0, 0, 0, 0, 0, count(*)
    from app.scorecard_cash(p_tenant_id, p_from, p_to) c where c.branch_id = any (p_branch_ids)
    group by c.branch_id, c.staff_id
  ),
  one as (
    select c.branch_id, c.staff_id, sum(c.deliveries)::bigint as deliveries, sum(c.driver_ratings)::bigint as driver_ratings, max(c.driver_average) as driver_average,
           sum(c.finished)::bigint as finished, sum(c.ratings)::bigint as ratings, max(c.average) as average, sum(c.taken)::bigint as taken, sum(c.sent)::bigint as sent,
           sum(c.sent_on_time)::bigint as sent_on_time, sum(c.leads)::bigint as leads, sum(c.sales) as sales, sum(c.overdue_days)::bigint as overdue_days
    from counted c group by c.branch_id, c.staff_id
  ),
  scored as (
    select o.*, case when o.deliveries > 0 and o.driver_ratings >= 5 then
             round((s.driver_delivery_weight_percent * o.deliveries::numeric / max(o.deliveries) over (partition by o.branch_id)
                    + s.driver_review_weight_percent * o.driver_average / 5)) end as score
    from one o left join public.scorecard_settings s on s.tenant_id = p_tenant_id
  )
  select s.branch_id, s.staff_id, s.deliveries, s.driver_ratings, case when s.driver_ratings >= 5 then round(s.driver_average, 1) end,
         s.score, case when s.score is not null then rank() over (partition by s.branch_id order by s.score desc nulls last) end, count(s.score) over (partition by s.branch_id),
         s.finished, case when s.finished > 0 then rank() over (partition by s.branch_id order by s.finished desc) end, count(*) filter (where s.finished > 0) over (partition by s.branch_id),
         s.ratings, case when s.ratings >= 5 then round(s.average, 1) end, s.overdue_days,
         s.taken, case when s.taken > 0 then rank() over (partition by s.branch_id order by s.taken desc) end, count(*) filter (where s.taken > 0) over (partition by s.branch_id),
         s.sent, s.sent_on_time,
         s.leads, case when s.leads > 0 then rank() over (partition by s.branch_id order by s.leads desc) end, count(*) filter (where s.leads > 0) over (partition by s.branch_id),
         s.sales
  from scored s
  -- A rating alone is not work: who did nothing in the period is left out.
  where s.deliveries + s.finished + s.taken + s.sent + s.leads + s.overdue_days > 0 or s.sales <> 0
$$;

-- ---------------------------------------------------------------------------- 2. who may see what
-- The first and last day of the day, week (Monday to Sunday) or month around a date.
create function app.scorecard_period(p jsonb, out period text, out first_day date, out last_day date, out today date)
language plpgsql stable security definer
set search_path = ''
as $$
declare v_on date;
begin
  today := app.tenant_today(app.current_tenant_id());
  period := coalesce(p ->> 'period', 'month');
  if coalesce(p ->> 'on', '') !~ '^(\d{4}-\d{2}-\d{2})?$' or period not in ('day', 'week', 'month') then
    period := null;
    return;
  end if;
  v_on := least(coalesce(nullif(p ->> 'on', '')::date, today), today);
  first_day := case period when 'day' then v_on else date_trunc(period, v_on)::date end;
  last_day := case period when 'day' then v_on when 'week' then first_day + 6 else (first_day + interval '1 month')::date - 1 end;
exception when invalid_datetime_format or datetime_field_overflow then
  period := null;
end;
$$;

-- Locations where the reader sees the cards of others, and of those where they see ratings or money.
create function app.scorecard_branch_ids() returns uuid[]
language sql stable security definer
set search_path = ''
as $$ select case when app.module_on(app.current_tenant_id(), 'insights') then app.branch_ids_with('insights.view_reports') else '{}'::uuid[] end $$;
create function app.scorecard_rating_branch_ids() returns uuid[]
language plpgsql stable security definer
set search_path = ''
as $$ begin return case when app.can_view_ratings() then app.visible_branch_ids_for('messages') else '{}'::uuid[] end; end $$;
create function app.scorecard_money_branch_ids() returns uuid[]
language sql stable security definer
set search_path = ''
as $$ select array(select unnest(app.branch_ids_with('insights.view_money_reports')) except select unnest(app.area_off_branch_ids('money'))) $$;

-- One card as the reader may see it. What they may not see is not in it at all. A person who may not see
-- which customer gave which stars reads their own averages and score for a month that is over, and "5 or more"
-- ratings, never how many: an average read before and after one rating, or for two times that overlap,
-- would give the stars of that one customer (DL-6327).
create function app.scorecard_json(r jsonb, p_own boolean, p_month_over boolean, p_ratings uuid[], p_money uuid[]) returns jsonb
language sql stable
set search_path = ''
as $$
  select (r
    - case when p_own or (r ->> 'branch_id')::uuid = any (p_ratings) then '{}'::text[]
           else array['driver_ratings', 'driver_average', 'score', 'score_place', 'score_of', 'ratings', 'average'] end
    - case when p_own and app.is_area_off_at((r ->> 'branch_id')::uuid, 'money') then array['sales', 'overdue_days']
           when p_own or (r ->> 'branch_id')::uuid = any (p_money) then '{}'::text[]
           else array['sales', 'overdue_days'] end)
    || case when not p_own or (r ->> 'branch_id')::uuid = any (p_ratings) then '{}'::jsonb
            when p_month_over then jsonb_build_object('driver_ratings', least((r ->> 'driver_ratings')::int, 5), 'ratings', least((r ->> 'ratings')::int, 5))
            else jsonb_build_object('ratings_later', true, 'driver_ratings', 0, 'driver_average', null, 'score', null, 'score_place', null, 'score_of', 0, 'ratings', 0, 'average', null) end
    || jsonb_build_object('branch_name', (select b.name from public.branches b where b.tenant_id = app.current_tenant_id() and b.id = (r ->> 'branch_id')::uuid),
                          'can_open_ratings', (r ->> 'branch_id')::uuid = any (p_ratings))
$$;

-- The card of one person: one for each location where they have something to count.
create function public.scorecard(p jsonb default '{}') returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant   uuid := app.current_tenant_id();
  v_me       uuid := app.current_staff_id();
  v_staff    uuid;
  v_own      boolean;
  v_p        record;
  v_branches uuid[];
  v_name     text;
begin
  if v_tenant is null or v_me is null or not app.module_on(v_tenant, 'insights') then
    return null;
  end if;
  v_staff := coalesce(nullif(p ->> 'staff_id', '')::uuid, v_me);
  v_own := v_staff = v_me;
  select * into v_p from app.scorecard_period(p);
  v_branches := case when v_own then array(select b.id from public.branches b where b.tenant_id = v_tenant) else app.scorecard_branch_ids() end;
  select s.full_name into v_name from public.staff_profiles s where s.tenant_id = v_tenant and s.id = v_staff;
  if v_p.period is null or v_name is null or cardinality(v_branches) = 0 then
    return null;
  end if;
  -- A colleague who does not work at a location of the reader is not named.
  if not v_own and not exists (select 1 from app.scorecard_rows(v_tenant, v_branches, v_p.first_day, v_p.last_day) r where r.staff_id = v_staff)
     and not exists (select 1 from public.staff_branches sb where sb.tenant_id = v_tenant and sb.staff_id = v_staff and sb.branch_id = any (v_branches)) then
    return null;
  end if;
  return jsonb_build_object(
    'period', v_p.period, 'from', v_p.first_day, 'to', v_p.last_day, 'today', v_p.today, 'staff_id', v_staff, 'name', v_name, 'is_me', v_own,
    'delivery_weight', (select s.driver_delivery_weight_percent from public.scorecard_settings s where s.tenant_id = v_tenant),
    'overdue_since', (select min(m.sent_on) from app.money_reminders_sent m where m.tenant_id = v_tenant and m.kind = 'cash_overdue'),
    'cards', coalesce((
      select jsonb_agg(app.scorecard_json(to_jsonb(r), v_own, v_p.period = 'month' and v_p.last_day < v_p.today, app.scorecard_rating_branch_ids(), app.scorecard_money_branch_ids()) order by r.finished + r.taken desc, r.branch_id)
      from app.scorecard_rows(v_tenant, v_branches, v_p.first_day, v_p.last_day) r where r.staff_id = v_staff), '[]'::jsonb));
exception when invalid_text_representation then
  return null;
end;
$$;

-- The cards of a location, for people with "View reports" there.
create function public.scorecard_team(p jsonb default '{}') returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_may    uuid[] := app.scorecard_branch_ids();
  v_branch uuid;
  v_p      record;
begin
  v_branch := nullif(p ->> 'branch_id', '')::uuid;
  select * into v_p from app.scorecard_period(p);
  if v_tenant is null or cardinality(v_may) = 0 or v_p.period is null then
    return null;
  end if;
  if v_branch is null then
    select b.id into v_branch from public.branches b where b.tenant_id = v_tenant and b.id = any (v_may) order by b.is_active desc, b.name, b.id limit 1;
  elsif not v_branch = any (v_may) then
    return null;
  end if;
  return jsonb_build_object(
    'period', v_p.period, 'from', v_p.first_day, 'to', v_p.last_day, 'today', v_p.today, 'branch_id', v_branch,
    'sees_ratings', v_branch = any (app.scorecard_rating_branch_ids()), 'sees_money', v_branch = any (app.scorecard_money_branch_ids()),
    'branches', (select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by b.name, b.id) from public.branches b where b.tenant_id = v_tenant and b.id = any (v_may)),
    'rows', coalesce((
      select jsonb_agg(app.scorecard_json(to_jsonb(r), false, false, app.scorecard_rating_branch_ids(), app.scorecard_money_branch_ids()) || jsonb_build_object('name', s.full_name)
                       order by r.finished + r.taken + r.sent desc, s.full_name, s.id)
      from app.scorecard_rows(v_tenant, array[v_branch], v_p.first_day, v_p.last_day) r
      join public.staff_profiles s on s.tenant_id = v_tenant and s.id = r.staff_id), '[]'::jsonb));
exception when invalid_text_representation then
  return null;
end;
$$;

-- The rows behind one number, for a reader who may see that number. Answers only order ids and what
-- was counted; which of those orders open is decided by the read rule of the orders (below).
create function app.scorecard_behind(p jsonb) returns table (job_id uuid, happened_at timestamptz, stars smallint, amount numeric, is_late boolean)
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_me      uuid := app.current_staff_id();
  v_staff   uuid := coalesce(nullif(p ->> 'staff_id', '')::uuid, v_me);
  v_branch  uuid := nullif(p ->> 'branch_id', '')::uuid;
  v_measure text := p ->> 'measure';
  v_p       record;
begin
  select * into v_p from app.scorecard_period(p);
  if v_tenant is null or v_me is null or v_branch is null or v_p.period is null or not app.module_on(v_tenant, 'insights')
     or v_measure is null or v_measure not in ('delivery', 'finished', 'sale', 'taken', 'sent', 'lead', 'driver_rating', 'rating')
     or (v_staff <> v_me and not v_branch = any (app.scorecard_branch_ids()))
     -- Which customer gave which stars: only for people who may see ratings, one's own included.
     or (v_measure in ('driver_rating', 'rating') and not v_branch = any (app.scorecard_rating_branch_ids()))
     or (v_measure = 'sale' and case when v_staff = v_me then app.is_area_off_at(v_branch, 'money') else not v_branch = any (app.scorecard_money_branch_ids()) end) then
    raise exception 'Not for this person.' using errcode = '42501', hint = 'not_allowed';
  end if;
  return query
    select w.job_id, w.happened_at, w.stars, w.amount, w.is_late
    from app.scorecard_work(v_tenant, array[v_branch], v_p.first_day, v_p.last_day, v_staff) w where w.measure = v_measure;
end;
$$;

create function public.scorecard_orders(p jsonb default '{}') returns jsonb
language plpgsql stable
set search_path = ''
as $$
declare
  v_offset integer;
  v_out    jsonb;
begin
  v_offset := greatest(0, coalesce((p ->> 'offset')::integer, 0));
  with behind as materialized (select * from app.scorecard_behind(p)),
  seen as (
    select b.*, j.job_number, j.workspace_id, j.tenant_id, row_number() over (order by b.happened_at desc, b.job_id) as n
    from behind b join public.jobs j on j.id = b.job_id and j.tenant_id = app.current_tenant_id()
  )
  select jsonb_build_object(
    'total', (select count(*) from behind), 'shown', (select count(*) from seen),
    'hidden', (select count(*) from behind) - (select count(*) from seen),
    'rows', coalesce((select jsonb_agg(jsonb_build_object('id', s.job_id, 'number', s.job_number, 'at', s.happened_at, 'late', s.is_late,
        'workspace', (select w.display_name from public.workspaces w where w.tenant_id = s.tenant_id and w.id = s.workspace_id))
        || jsonb_strip_nulls(jsonb_build_object('stars', s.stars, 'amount', s.amount)) order by s.n)
      from seen s where s.n > v_offset and s.n <= v_offset + 50), '[]'::jsonb))
  into v_out;
  return v_out;
exception when insufficient_privilege or invalid_text_representation then
  return null;
end;
$$;

-- ------------------------------------------------------------------------------ 3. the leaderboard
-- Nothing at all while the company has it switched off. The first five names at one location of
-- the reader. No money, no customers, no ids; people who have left are not on it. The board of the driver
-- score is only for people who may see ratings there: from a score or a place a rating could be worked out.
create function public.leaderboard(p jsonb default '{}') returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_me     uuid := app.current_staff_id();
  v_may    uuid[];
  v_branch uuid;
  v_p      record;
begin
  if v_tenant is null or v_me is null or not app.module_on(v_tenant, 'insights')
     or not coalesce((select s.is_public_leaderboard from public.scorecard_settings s where s.tenant_id = v_tenant), false) then
    return null;
  end if;
  v_branch := nullif(p ->> 'branch_id', '')::uuid;
  select * into v_p from app.scorecard_period(p);
  v_may := app.visible_branch_ids_for('insights');
  if v_p.period is null or cardinality(v_may) = 0 or (v_branch is not null and not v_branch = any (v_may)) then
    return null;
  end if;
  if v_branch is null then
    select b.id into v_branch from public.branches b where b.tenant_id = v_tenant and b.id = any (v_may)
    order by exists (select 1 from public.staff_branches sb where sb.tenant_id = v_tenant and sb.staff_id = v_me and sb.branch_id = b.id and sb.is_active) desc, b.is_active desc, b.name, b.id limit 1;
  end if;
  return (
    with board as (
      select m.key, m.value, s.id as staff_id, s.full_name
      from app.scorecard_rows(v_tenant, array[v_branch], v_p.first_day, v_p.last_day) r
      join public.staff_profiles s on s.tenant_id = v_tenant and s.id = r.staff_id and s.status = 'active'
      cross join lateral (values ('score', r.score), ('finished', r.finished), ('taken', r.taken), ('leads', r.leads)) m(key, value)
      where m.value > 0 and (m.key <> 'score' or v_branch = any (app.scorecard_rating_branch_ids()))
    ),
    placed as (
      select b.*, rank() over (partition by b.key order by b.value desc) as place, row_number() over (partition by b.key order by b.value desc, b.full_name, b.staff_id) as n from board b
    )
    select jsonb_build_object(
      'period', v_p.period, 'from', v_p.first_day, 'to', v_p.last_day, 'today', v_p.today, 'branch_id', v_branch,
      'branches', (select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by b.name, b.id) from public.branches b where b.tenant_id = v_tenant and b.id = any (v_may)),
      'boards', coalesce((select jsonb_object_agg(k.key, k.names) from (
        select x.key, jsonb_agg(jsonb_build_object('place', x.place, 'name', x.full_name, 'value', x.value, 'is_me', x.staff_id = v_me) order by x.n) as names
        from placed x where x.n <= 5 group by x.key) k), '{}'::jsonb)));
exception when invalid_text_representation then
  return null;
end;
$$;

-- --------------------------------------------------------------------------------- 4. the settings
create function public.scorecard_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v        jsonb := coalesce(p_args, '{}'::jsonb);
  v_weight smallint;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if not coalesce(app.is_owner(), false) then
    perform app.admin_fail('not_allowed', 'Only the Owner changes the scorecards.', '42501');
  end if;
  if p_action <> 'save_settings' or jsonb_typeof(v -> 'leaderboard') is distinct from 'boolean' then
    perform app.admin_fail('value_invalid', 'Not valid.', '22023');
  end if;
  if coalesce(v ->> 'delivery_weight', '') !~ '^\d{1,3}$' or (v ->> 'delivery_weight')::integer > 100 then
    perform app.admin_fail('weight_invalid', 'Choose 0 to 100.');
  end if;
  v_weight := (v ->> 'delivery_weight')::smallint;
  insert into public.scorecard_settings as s (tenant_id, driver_delivery_weight_percent, driver_review_weight_percent, is_public_leaderboard)
  values (app.current_tenant_id(), v_weight, 100 - v_weight, (v ->> 'leaderboard')::boolean)
  on conflict (tenant_id) do update
    set driver_delivery_weight_percent = excluded.driver_delivery_weight_percent, driver_review_weight_percent = excluded.driver_review_weight_percent,
        is_public_leaderboard = excluded.is_public_leaderboard
    where (s.driver_delivery_weight_percent, s.is_public_leaderboard) is distinct from (excluded.driver_delivery_weight_percent, excluded.is_public_leaderboard);
  return jsonb_build_object('ok', true, 'data', jsonb_build_object('delivery_weight', v_weight, 'leaderboard', (v ->> 'leaderboard')::boolean));
end;
$$;
comment on function public.scorecard_action(uuid, inet, text, jsonb) is 'The Owner''s settings of the scorecards. Server only.';

-- The one door for saves with a one-time key knows this one too. Its live text is kept.
do $$
declare v_def text := pg_get_functiondef('public.keyed_action(text, uuid, inet, text, jsonb, text)'::regprocedure);
begin
  if position('''scorecard_action''' in v_def) = 0 then
    if position('''referrals_action'',' in v_def) = 0 then
      raise exception 'keyed_action has a new shape: add scorecard_action by hand.';
    end if;
    execute replace(v_def, '''referrals_action'',', '''referrals_action'', ''scorecard_action'',');
  end if;
end;
$$;

-- ----------------------------------------------------------------------------------- 5. the report
insert into app.reports (report_key, sort_order, group_key, parent_key, kind, permission_keys, gate, area, module_key, branch_limit,
                         source, date_kind, base_where, is_company_wide, branch_expr, workspace_expr, staff_where, order_by) values
  ('scorecard', 2500, 'staff', null, 'table', '{insights.view_reports}', null, 'insights', null, null,
   'app.scorecard_rows($1, $2, $3, $4) v', 'range', null,
   false, 'v.branch_id', null, 'v.staff_id = $8', 'v.finished + v.taken + v.sent desc, v.staff_id, v.branch_id');

insert into app.report_columns (report_key, sort_order, column_key, value_type, expr, choice_key, total, is_group, guard) values
  ('scorecard', 1, 'person', 'person', 'v.staff_id', null, null, false, null),
  ('scorecard', 2, 'branch', 'branch', 'v.branch_id', null, null, false, null),
  ('scorecard', 3, 'deliveries', 'int', 'v.deliveries', null, 'sum', false, null),
  ('scorecard', 4, 'driver_average', 'decimal', 'case when v.branch_id = any ((select app.scorecard_rating_branch_ids())::uuid[]) then v.driver_average end', null, null, false, null),
  ('scorecard', 5, 'score', 'decimal', 'case when v.branch_id = any ((select app.scorecard_rating_branch_ids())::uuid[]) then v.score end', null, null, false, null),
  ('scorecard', 6, 'finished', 'int', 'v.finished', null, 'sum', false, null),
  ('scorecard', 7, 'average', 'decimal', 'case when v.branch_id = any ((select app.scorecard_rating_branch_ids())::uuid[]) then v.average end', null, null, false, null),
  ('scorecard', 8, 'overdue_days', 'int', 'case when v.branch_id = any ((select app.scorecard_money_branch_ids())::uuid[]) then v.overdue_days end', null, 'sum', false, 'money'),
  ('scorecard', 9, 'taken', 'int', 'v.taken', null, 'sum', false, null),
  ('scorecard', 10, 'sent', 'int', 'v.sent', null, 'sum', false, null),
  ('scorecard', 11, 'sent_on_time', 'int', 'v.sent_on_time', null, 'sum', false, null),
  ('scorecard', 12, 'leads_converted', 'int', 'v.leads', null, 'sum', false, null),
  ('scorecard', 13, 'sales', 'money', 'case when v.branch_id = any ((select app.scorecard_money_branch_ids())::uuid[]) then v.sales end', null, 'sum', false, 'money');

do $$
declare v_f regprocedure;
begin
  for v_f in select p.oid::regprocedure from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
             where (n.nspname = 'app' and p.proname ~ '^scorecard_') or (n.nspname = 'public' and p.proname in ('scorecard', 'scorecard_team', 'scorecard_orders', 'leaderboard', 'scorecard_action'))
  loop
    execute format('revoke all on function %s from public, anon, authenticated, service_role', v_f);
  end loop;
end;
$$;
grant execute on function public.scorecard(jsonb), public.scorecard_team(jsonb), public.scorecard_orders(jsonb), public.leaderboard(jsonb) to authenticated;
-- The page of orders runs with the reader's own rights and asks this for the rows of one number.
grant execute on function app.scorecard_behind(jsonb), app.scorecard_rating_branch_ids() to authenticated;
grant execute on function public.scorecard_action(uuid, inet, text, jsonb) to service_role;
