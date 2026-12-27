-- M9, the win-back list (docs/win-back-and-scorecards.md sections 1 to 3; DL-6300 to DL-6311; card
-- TC-P22M9-01). Tier C.
--
-- The every-minute job makes one call for each customer who has had no finished order for the
-- company's number of days, once for each lapse. The list, the page of one call, the results and
-- the report read those calls.
set local lock_timeout = '5s';

-- A flag that means: do not call this customer. Recurring orders add the same column; whichever
-- comes first makes it.
alter table public.flag_types add column if not exists stops_contact boolean not null default false;
comment on column public.flag_types.stops_contact is 'A customer with this flag gets no recurring order and is not on the win-back list.';

-- HomeDesk may take a call off the list by itself (nobody is named then). A finished call still
-- names who finished it. The same words as in recurring orders.
alter table public.follow_up_items
  drop constraint if exists follow_up_items_check1,
  add constraint follow_up_items_check1 check (status <> 'done' or done_by is not null);

create table app.win_back_runs (
  tenant_id   uuid primary key references public.tenants (id) on delete restrict,
  finished_on date
);
comment on table app.win_back_runs is 'The last day, in the company''s own days, on which its win-back list was made in full.';
alter table app.win_back_runs enable row level security;
revoke all on app.win_back_runs from public, anon, authenticated;

-- The changes below are to the text of a function as it stands, so what other changes added is kept.
create function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare v_def text := pg_get_functiondef(p_function);
begin
  if (length(v_def) - length(replace(v_def, p_from, ''))) <> length(p_from) then
    raise exception 'win-back list: % does not have "%" exactly once', p_function, p_from;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

-- ------------------------------------------------------------------------ 1. does a call still stand
-- Every open win-back call, and why it no longer stands: null while it does. A call that a person
-- made stays until it is answered, unless the customer may not be called at all.
create view app.win_back_state as
select f.id, f.tenant_id, f.branch_id, f.customer_id, f.workspace_id, f.created_by is null as is_lapse,
  case
    when not exists (select 1 from public.customers c where c.tenant_id = f.tenant_id and c.id = f.customer_id and c.status = 'active') then 'customer_gone'
    when exists (select 1 from public.customer_flags x join public.flag_types t on t.tenant_id = x.tenant_id and t.id = x.flag_type_id
                 where x.tenant_id = f.tenant_id and x.customer_id = f.customer_id and x.removed_at is null and t.stops_contact) then 'no_contact'
    when f.created_by is not null then null
    when exists (select 1 from public.jobs j
                 where j.tenant_id = f.tenant_id and j.customer_id = f.customer_id and (f.workspace_id is null or j.workspace_id = f.workspace_id)
                   and not j.is_pending_lead
                   and (j.created_at > f.created_at or (j.completed_at is null and j.cancelled_at is null)
                        -- Finished on a later day than the order this lapse counts from: also an order that came
                        -- with another record of the same customer, and that same order taken up and finished again.
                        or (j.cancelled_at is null and j.completed_at >= ((nullif(split_part(f.dedupe_key, ':', 4), '')::date + 1)::timestamp at time zone ts.time_zone)))) then 'new_order'
    when exists (select 1 from public.recurring_plans p
                 where p.tenant_id = f.tenant_id and p.customer_id = f.customer_id and (f.workspace_id is null or p.workspace_id = f.workspace_id)
                   and p.status in ('awaiting_confirmation', 'active')) then 'has_plan'
  end as gone
from public.follow_up_items f join public.tenant_settings ts on ts.tenant_id = f.tenant_id
where f.kind = 'win_back' and f.status = 'open';
revoke all on app.win_back_state from public, anon, authenticated;

-- A customer of this company who may not be called, whatever became of the calls: also in the list of
-- finished calls, on the page of one call and in the report.
create function app.win_back_no_contact(p_customer_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (select 1 from public.customer_flags x join public.flag_types t on t.tenant_id = x.tenant_id and t.id = x.flag_type_id
                 where x.tenant_id = app.current_tenant_id() and x.removed_at is null and t.stops_contact
                   and x.customer_id = (select coalesce(c.merged_into_customer_id, c.id) from public.customers c
                                        where c.tenant_id = app.current_tenant_id() and c.id = p_customer_id))
$$;

-- Why a call was closed, as far as this reader may know it (DL-6358). The row holds only "closed" for an order, a
-- recurring order or a later lapse, because the row itself and the activity log can be read by people who may not
-- see the location of that order. The reason is worked out here, from what stood at that moment at locations this
-- reader may see; when there is nothing there, it stays "closed".
-- p_places: the locations of orders this reader may see. Not for signed-in people: win_back_said below is.
create function app.win_back_reason(p_tenant_id uuid, p_item_id uuid, p_reason text, p_places uuid[]) returns text
language sql stable security definer
set search_path = ''
as $$
  select case
    when p_reason is null or p_reason not in ('closed', 'new_order', 'has_plan') then p_reason
    when exists (
      select 1 from public.jobs j
      where j.tenant_id = f.tenant_id and j.customer_id = any (x.family) and (f.workspace_id is null or j.workspace_id = f.workspace_id)
        and not j.is_pending_lead and j.created_at <= x.closed_at and j.branch_id = any (p_places)
        and (j.created_at > f.created_at or coalesce(j.completed_at, j.cancelled_at, 'infinity') > x.closed_at
             or j.completed_at >= ((nullif(split_part(f.dedupe_key, ':', 4), '')::date + 1)::timestamp at time zone ts.time_zone))) then 'new_order'
    -- One that ended or was paused since then is not told from one that was over before, so it gives no reason.
    when exists (
      select 1 from public.recurring_plans p
      where p.tenant_id = f.tenant_id and p.customer_id = any (x.family) and (f.workspace_id is null or p.workspace_id = f.workspace_id)
        and p.status in ('awaiting_confirmation', 'active') and p.created_at <= x.closed_at and p.branch_id = any (p_places)) then 'has_plan'
    when f.status <> 'open' and exists (
      select 1 from public.follow_up_items i join public.jobs j on j.tenant_id = i.tenant_id and j.id = i.job_id
      where i.tenant_id = f.tenant_id and i.kind = 'win_back' and i.created_by is null and i.id <> f.id and i.customer_id = any (x.family)
        and i.created_at <= x.closed_at and split_part(i.dedupe_key, ':', 4) >= split_part(f.dedupe_key, ':', 4)
        and (i.workspace_id is null or f.workspace_id is null or i.workspace_id = f.workspace_id)
        and j.branch_id = any (p_places)) then 'replaced'
    else 'closed' end
  from public.follow_up_items f join public.tenant_settings ts on ts.tenant_id = f.tenant_id
  cross join lateral (select app.customer_family_ids(f.tenant_id, app.resolve_merged_customer(f.tenant_id, f.customer_id)) as family, coalesce(f.done_at, now()) as closed_at) x
  where f.id = p_item_id and f.tenant_id = p_tenant_id and f.kind = 'win_back'
$$;

create function app.win_back_said(p_item_id uuid, p_reason text) returns text
language sql stable security definer
set search_path = ''
as $$
  select app.win_back_reason(app.current_tenant_id(), p_item_id, p_reason, app.visible_branch_ids_for('jobs'))
$$;

create function app.win_back_gone(p_item_id uuid) returns text
language sql stable security definer
set search_path = ''
as $$
  select case when f.status = 'open' then (select app.win_back_said(s.id, s.gone) from app.win_back_state s where s.id = f.id)
              when app.win_back_no_contact(f.customer_id) then 'no_contact' end
  from public.follow_up_items f
  where f.id = p_item_id and f.tenant_id = app.current_tenant_id() and f.kind = 'win_back'
$$;

-- The locations where the reader works these calls. Being named as the caller is not enough: a person
-- who moved away, or for whom the location is switched off, no longer sees the customer (DL-6303).
create function app.win_back_places() returns uuid[]
language plpgsql stable security definer
set search_path = ''
as $$
begin
  return array(select unnest(app.branch_ids_with('jobs.view_queue')) union select unnest(app.leads_manage_branch_ids())
               union select unnest(app.branch_ids_with('leads.work_own')));
end;
$$;

-- The win-back calls that belong among the calls of a day: they stand, and somebody has called and set
-- a time, or a person made them. A lapse nobody has called yet waits on the Win-back list, so hundreds
-- of them never hide the calls of the day.
create function app.win_back_due(p_before timestamptz) returns setof uuid
language sql stable security definer
set search_path = ''
as $$
  with called as materialized (
    select f.id from public.follow_up_items f
    where f.tenant_id = app.current_tenant_id() and f.kind = 'win_back' and f.status = 'open' and f.due_at < p_before
      and f.branch_id = any ((select app.win_back_places())::uuid[])
      and (f.created_by is not null or exists (select 1 from public.lead_calls c where c.tenant_id = f.tenant_id and c.follow_up_item_id = f.id))
  )
  select s.id from called c join app.win_back_state s on s.id = c.id where s.gone is null
$$;

-- ------------------------------------------------------------------------------------ 2. the daily run
-- p_most: how many calls one run makes at most, so one long list never holds up the minute.
create function app.run_win_back(p_now timestamptz default now(), p_most integer default 500) returns integer
language plpgsql security definer
set search_path = ''
set lock_timeout = '200ms'
as $$
declare
  v_co    record;
  v_made  integer := 0;
  v_n     integer;
begin
  -- One run at a time: a second one at the same moment leaves the work to the first.
  if not pg_try_advisory_xact_lock(hashtextextended('homedesk-win-back', 0)) then
    return 0;
  end if;
  for v_co in
    select ts.tenant_id, ts.win_back_lapse_days as days, ts.is_win_back_per_workspace as per_workspace, ts.time_zone, d.today
    from public.tenant_settings ts
    cross join lateral (select (p_now at time zone ts.time_zone)::date as today) d
    left join app.win_back_runs r on r.tenant_id = ts.tenant_id
    where r.finished_on is distinct from d.today
    order by r.finished_on nulls first, ts.tenant_id
  loop
    exit when v_made >= p_most;
    begin
      insert into app.win_back_runs (tenant_id) values (v_co.tenant_id) on conflict do nothing;
      if app.tenant_paused(v_co.tenant_id) or not app.module_on(v_co.tenant_id, 'leads') then
        update app.win_back_runs set finished_on = v_co.today where tenant_id = v_co.tenant_id;
        continue;
      end if;

      -- What no longer stands. Why is not written down where it tells of an order (app.win_back_reason). A call
      -- somebody is saving at this moment is left for the next run.
      with s as materialized (
        select x.id, x.gone from app.win_back_state x
        join public.follow_up_items i on i.id = x.id
        where x.tenant_id = v_co.tenant_id and x.gone is not null
        for no key update of i skip locked
      )
      update public.follow_up_items f set status = 'cancelled', outcome = case when s.gone in ('new_order', 'has_plan') then 'closed' else s.gone end, done_at = clock_timestamp()
      from s where f.id = s.id;

      -- Who may no longer work leads there is no longer named.
      with w as materialized (
        select b.id as branch_id, array(select k from app.branch_staff_with(v_co.tenant_id, b.id, 'leads.work_own') k) as staff
        from (select distinct x.branch_id as id from public.follow_up_items x
              where x.tenant_id = v_co.tenant_id and x.kind = 'win_back' and x.status = 'open' and x.assigned_staff_id is not null) b
      ),
      s as materialized (
        select i.id from w join public.follow_up_items i on i.branch_id = w.branch_id and not i.assigned_staff_id = any (w.staff)
        where i.tenant_id = v_co.tenant_id and i.kind = 'win_back' and i.status = 'open' and i.created_by is null
        for no key update of i skip locked
      )
      update public.follow_up_items f set assigned_staff_id = null from s where f.id = s.id;

      with last_order as (
        select distinct on (j.customer_id, case when v_co.per_workspace then j.workspace_id end)
               j.customer_id, case when v_co.per_workspace then j.workspace_id end as workspace_id,
               j.id as job_id, j.branch_id, j.first_entry_by, (j.completed_at at time zone v_co.time_zone)::date as day
        from public.jobs j
        where j.tenant_id = v_co.tenant_id and j.completed_at is not null and j.cancelled_at is null
        order by j.customer_id, case when v_co.per_workspace then j.workspace_id end, j.completed_at desc, j.id desc
      ),
      -- Every lapse there has been, under the record that stayed when two became one.
      listed as (
        select coalesce(c.merged_into_customer_id, c.id) as customer_id, i.workspace_id, split_part(i.dedupe_key, ':', 4)::date as day
        from public.follow_up_items i join public.customers c on c.tenant_id = i.tenant_id and c.id = i.customer_id
        where i.tenant_id = v_co.tenant_id and i.kind = 'win_back' and i.created_by is null
      ),
      lapsed as (
        select l.*, c.name,
               -- The location of that order; when it is closed, the customer's own location.
               (select b.id from public.branches b where b.tenant_id = v_co.tenant_id and b.is_active and b.id in (l.branch_id, c.preferred_branch_id)
                order by b.id = l.branch_id desc limit 1) as calls_from
        from last_order l
        join public.customers c on c.tenant_id = v_co.tenant_id and c.id = l.customer_id and c.status = 'active'
        where l.day <= v_co.today - v_co.days
          and (l.workspace_id is null or exists (select 1 from public.workspaces w where w.tenant_id = v_co.tenant_id and w.id = l.workspace_id and w.is_active))
          and not exists (select 1 from public.customer_flags x join public.flag_types t on t.tenant_id = x.tenant_id and t.id = x.flag_type_id
                          where x.tenant_id = v_co.tenant_id and x.customer_id = l.customer_id and x.removed_at is null and t.stops_contact)
          and not exists (select 1 from public.jobs j
                          where j.tenant_id = v_co.tenant_id and j.customer_id = l.customer_id and (l.workspace_id is null or j.workspace_id = l.workspace_id)
                            and j.completed_at is null and j.cancelled_at is null and not j.is_pending_lead)
          and not exists (select 1 from public.recurring_plans p
                          where p.tenant_id = v_co.tenant_id and p.customer_id = l.customer_id and (l.workspace_id is null or p.workspace_id = l.workspace_id)
                            and p.status in ('awaiting_confirmation', 'active'))
          -- This lapse, or a later one, is on the list already, answered or not; also when the company
          -- changed from one list to one for each workspace, or back.
          and not exists (select 1 from listed i
                          where i.customer_id = l.customer_id and (i.workspace_id is null or l.workspace_id is null or i.workspace_id = l.workspace_id)
                            and i.day >= l.day)
      ),
      callers as (
        select b.id as branch_id, s.staff_id
        from (select distinct calls_from as id from lapsed where calls_from is not null) b
        cross join lateral app.branch_staff_with(v_co.tenant_id, b.id, 'leads.work_own') s(staff_id)
      )
      insert into public.follow_up_items (tenant_id, branch_id, kind, customer_id, workspace_id, job_id, assigned_staff_id, due_at, dedupe_key)
      select v_co.tenant_id, l.calls_from, 'win_back', l.customer_id, l.workspace_id, l.job_id,
             (select k.staff_id from callers k where k.branch_id = l.calls_from and k.staff_id = l.first_entry_by),
             (v_co.today::timestamp at time zone v_co.time_zone),
             'lapse:' || l.customer_id || ':' || coalesce(l.workspace_id::text, 'all') || ':' || l.day
      from lapsed l
      where l.calls_from is not null
      order by l.day desc, l.customer_id
      limit p_most - v_made
      on conflict do nothing;
      get diagnostics v_n = row_count;
      v_made := v_made + v_n;

      -- One customer, one call: after a change of the lists, or two records joined, the newest lapse stays.
      with several as materialized (
        select * from (select i.id, i.customer_id, i.workspace_id, split_part(i.dedupe_key, ':', 4) as day, count(*) over (partition by i.customer_id) as n
                       from public.follow_up_items i
                       where i.tenant_id = v_co.tenant_id and i.kind = 'win_back' and i.status = 'open' and i.created_by is null) o
        where o.n > 1
      ),
      s as materialized (
        select i.id from public.follow_up_items i
        where i.id in (select a.id from several a join several b on b.customer_id = a.customer_id and (b.day, b.id) > (a.day, a.id)
                         and (b.workspace_id is null or a.workspace_id is null or b.workspace_id = a.workspace_id))
        for no key update of i skip locked
      )
      update public.follow_up_items f set status = 'cancelled', outcome = 'closed', done_at = now() from s where f.id = s.id;

      -- Fewer than asked for: this company's list is complete for today.
      if v_made < p_most then
        update app.win_back_runs set finished_on = v_co.today where tenant_id = v_co.tenant_id;
      end if;
    exception
      when lock_not_available or deadlock_detected then
        -- Somebody is working on one of these rows: this company again in a minute.
        null;
      when others then
        -- This company again tomorrow; the others are not kept waiting.
        raise warning 'win-back list failed: % (%)', sqlerrm, sqlstate;
        perform app.note_job_failure('homedesk-every-minute', 'win_back', v_co.tenant_id, sqlstate, sqlerrm);
        insert into app.win_back_runs (tenant_id, finished_on) values (v_co.tenant_id, v_co.today)
        on conflict (tenant_id) do update set finished_on = excluded.finished_on;
    end;
  end loop;
  return v_made;
end;
$$;

select pg_temp.swap('app.run_every_minute(timestamptz)', '  update app.every_minute_state s
  set checked_at', '  -- The win-back list (DL-6301): once a day for each company, in pieces.
  begin
    v_out := v_out || jsonb_strip_nulls(jsonb_build_object(''win_back'', nullif(app.run_win_back(p_now), 0)));
  exception when others then
    raise warning ''run_win_back failed: % (%)'', sqlerrm, sqlstate;
    perform app.note_job_failure(''homedesk-every-minute'', ''win_back'', null, sqlstate, sqlerrm);
  end;

  update app.every_minute_state s
  set checked_at');
-- A company that is removed takes its row with it.
select pg_temp.swap('app.p4_remove_tenant_data(uuid)', '  delete from app.delay_alerts_sent where tenant_id = p_tenant;',
  '  delete from app.win_back_runs where tenant_id = p_tenant;
  delete from app.delay_alerts_sent where tenant_id = p_tenant;');

-- ------------------------------------------------------------------------------------ 3. reading it
-- Which of the open calls still stand, at these locations and only where the reader works them.
create function app.win_back_standing(p_branch_ids uuid[]) returns setof uuid
language sql stable security definer
set search_path = ''
as $$
  select s.id from app.win_back_state s
  where s.tenant_id = app.current_tenant_id() and s.gone is null and s.branch_id = any ((select app.win_back_places())::uuid[])
    and (p_branch_ids is null or s.branch_id = any (p_branch_ids))
$$;

-- What these customers ordered and spent, at the locations the reader may see (money: where they
-- may see money). Sales are the shared figure (docs/reports.md section 1). Only the function below asks it.
create function app.win_back_history(p_customer_ids uuid[]) returns table (customer_id uuid, orders bigint, spent numeric)
language sql stable security definer
set search_path = ''
as $$
  select o.customer_id, count(*) filter (where o.branch_id = any ((select app.visible_branch_ids_for('jobs'))::uuid[])),
         coalesce(sum(o.sales_amount) filter (where o.branch_id = any ((select app.money_branch_ids())::uuid[])), 0)
  from app.fig_orders o
  where o.tenant_id = app.current_tenant_id() and o.customer_id = any (p_customer_ids) and o.is_completed
  group by o.customer_id
$$;

-- The facts beside one win-back call, for a reader who works the calls of its location.
create function app.win_back_facts(p_item_id uuid) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'last_order', j.job_number,
    'last_order_id', case when j.branch_id = any (app.branch_ids_with('jobs.view_queue')) then j.id end,
    'last_on', split_part(p_item.dedupe_key, ':', 4),
    'days', app.tenant_today(p_item.tenant_id) - split_part(p_item.dedupe_key, ':', 4)::date,
    'orders', coalesce(h.orders, 0),
    'spent', case when p_item.branch_id = any (app.money_branch_ids()) then coalesce(h.spent, 0) end,
    'caller_id', p_item.assigned_staff_id,
    'caller', (select s.full_name from public.staff_profiles s where s.tenant_id = p_item.tenant_id and s.id = p_item.assigned_staff_id),
    'can_assign', p_item.status = 'open' and p_item.branch_id = any (app.leads_manage_branch_ids()))
  from public.follow_up_items p_item
  left join public.jobs j on j.tenant_id = p_item.tenant_id and j.id = p_item.job_id
  left join app.win_back_history(array[app.resolve_merged_customer(p_item.tenant_id, p_item.customer_id)]) h on true
  where p_item.id = p_item_id and p_item.kind = 'win_back' and p_item.tenant_id = app.current_tenant_id() and p_item.dedupe_key like 'lapse:%'
    and p_item.branch_id = any (app.win_back_places())
$$;

-- The list. It runs with the reader's own rights: the read rule of the calls decides which show.
-- state: open (all), new (nobody has called), again (called, to call again), done (last 30 days).
create function public.win_back_list(p jsonb default '{}') returns jsonb
language plpgsql stable
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_me     uuid := app.current_staff_id();
  v_state  text := coalesce(p ->> 'state', 'open');
  v_places uuid[] := app.win_back_places();
  v_branch uuid;
  v_ws     uuid;
  v_mine   boolean;
  v_offset integer;
  v_out    jsonb;
begin
  v_branch := nullif(p ->> 'branch_id', '')::uuid;
  v_ws := nullif(p ->> 'workspace_id', '')::uuid;
  v_mine := coalesce((p ->> 'mine')::boolean, false);
  v_offset := greatest(0, coalesce((p ->> 'offset')::integer, 0));
  if v_tenant is null or v_me is null or v_state not in ('open', 'new', 'again', 'done')
     or not app.module_on(v_tenant, 'leads') then
    return jsonb_build_object('rows', '[]'::jsonb, 'total', 0);
  end if;
  with mine as (
    select f.* from public.follow_up_items f
    where f.tenant_id = v_tenant and f.kind = 'win_back' and f.dedupe_key like 'lapse:%'
      and f.branch_id = any (v_places) and (v_branch is null or f.branch_id = v_branch)
      and (v_ws is null or f.workspace_id = v_ws)
      and (not v_mine or f.assigned_staff_id = v_me)
      and case when v_state = 'done' then f.status = 'done' and f.done_at > now() - interval '30 days' and not app.win_back_no_contact(f.customer_id)
               else f.status = 'open' and f.id in (select app.win_back_standing(case when v_branch is not null then array[v_branch] end)) end
  ),
  listed as (
    select m.*, c.name, c.mobile, k.calls, k.last_outcome
    from mine m
    left join public.customers c on c.tenant_id = m.tenant_id and c.id = m.customer_id
    cross join lateral (select count(*) as calls, (array_agg(x.outcome order by x.created_at desc, x.id))[1] as last_outcome
                        from public.lead_calls x where x.tenant_id = m.tenant_id and x.follow_up_item_id = m.id) k
    where v_state in ('open', 'done') or (v_state = 'new') = (k.calls = 0)
  ),
  page as (
    select l.*, row_number() over (order by case when v_state = 'again' then l.due_at end, split_part(l.dedupe_key, ':', 4) desc, l.name, l.id) as n from listed l
  )
  select jsonb_build_object(
    'total', (select count(*) from listed),
    'rows', coalesce((
      select jsonb_agg(jsonb_build_object(
          'id', g.id, 'name', g.name, 'mobile', g.mobile, 'branch_id', g.branch_id, 'workspace_id', g.workspace_id,
          'branch_name', (select b.name from public.branches b where b.tenant_id = g.tenant_id and b.id = g.branch_id),
          'workspace_name', (select w.display_name from public.workspaces w where w.tenant_id = g.tenant_id and w.id = g.workspace_id),
          'calls', g.calls, 'last_outcome', coalesce(g.outcome, g.last_outcome),
          'call_at', case when g.status = 'open' and g.calls > 0 then g.due_at end, 'done_at', g.done_at)
        || app.win_back_facts(g.id) order by g.n)
      from page g
      where g.n > v_offset and g.n <= v_offset + 50), '[]'::jsonb))
  into v_out;
  return v_out;
exception when invalid_text_representation then
  return jsonb_build_object('rows', '[]'::jsonb, 'total', 0);
end;
$$;
comment on function public.win_back_list(jsonb) is 'Customers without a finished order for the company''s number of days, as far as this person may work their calls.';
revoke all on function public.win_back_list(jsonb) from public, anon;
grant execute on function public.win_back_list(jsonb) to authenticated;

-- The page of one call shows the same facts. For a customer who may not be called it gives no number and
-- takes no answer, and a win-back call opens only for people who work the calls of its location.
select pg_temp.swap('public.follow_up_item_detail(uuid)', '  if v_item.id is null then',
  '  if v_item.id is null or (v_item.kind = ''win_back'' and not v_item.branch_id = any (app.win_back_places())) then');
select pg_temp.swap('public.follow_up_item_detail(uuid)', '(select c.mobile from public.customers c where c.tenant_id = v_item.tenant_id and c.id = v_item.customer_id)',
  '(select c.mobile from public.customers c where c.tenant_id = v_item.tenant_id and c.id = v_item.customer_id
                 and coalesce(app.win_back_gone(v_item.id), '''') not in (''no_contact'', ''customer_gone''))');
select pg_temp.swap('public.follow_up_item_detail(uuid)', '''outcome'', v_item.outcome,',
  '''outcome'', case when v_item.kind = ''win_back'' then app.win_back_said(v_item.id, v_item.outcome) else v_item.outcome end,');
select pg_temp.swap('public.follow_up_item_detail(uuid)', '''can_call'', v_item.status = ''open'' and',
  '''win_back'', app.win_back_facts(v_item.id), ''gone'', app.win_back_gone(v_item.id),
    ''can_call'', v_item.status = ''open'' and coalesce(app.win_back_gone(v_item.id), '''') not in (''no_contact'', ''customer_gone'') and');
select pg_temp.swap('public.follow_up_list(jsonb)', 'where f.tenant_id = v_tenant and f.status = ''open'' and f.due_at < v_eod',
  'where f.tenant_id = v_tenant and f.status = ''open'' and f.due_at < v_eod
      and (f.kind <> ''win_back'' or f.id in (select app.win_back_due(v_eod)))');

-- An item given to nobody made this answer empty instead of no, and an empty answer let everybody in.
-- Two other changes repair the same line; whichever comes first does it.
do $$
begin
  if pg_get_functiondef('app.leads_can_work_item(public.follow_up_items)'::regprocedure) !~ 'coalesce\(p_item' then
    perform pg_temp.swap('app.leads_can_work_item(public.follow_up_items)', '(p_item.assigned_staff_id = app.current_staff_id()',
      '(coalesce(p_item.assigned_staff_id = app.current_staff_id(), false)');
  end if;
end;
$$;

-- The rows themselves follow the same rule: being named as the caller is not enough for a win-back call. The
-- rule is narrowed as it stands without the part for Support, which is then made anew from it.
do $$
declare v_rule text := coalesce(
  (select f.source_qual from app.p4_support_folds f join pg_catalog.pg_policies p on p.schemaname = 'public' and p.tablename = f.tablename and p.policyname = f.policyname and p.qual = f.folded_qual
   where f.tablename = 'follow_up_items' and f.policyname = 'follow_up_items_select'),
  (select p.qual from pg_catalog.pg_policies p where p.schemaname = 'public' and p.tablename = 'follow_up_items' and p.policyname = 'follow_up_items_select'));
begin
  execute format('alter policy follow_up_items_select on public.follow_up_items using ((%s)
    and (kind <> ''win_back'' or branch_id = any ((select app.win_back_places())::uuid[]) or (select app.is_super_admin())))', v_rule);
end;
$$;
select app.p4_mirror_support_reads();

-- ------------------------------------------------------------------------------------ 4. working it
-- Every save of a call loads it here first: answering it, closing it with an order, naming the caller.
select pg_temp.swap('app.leads_load_item(uuid)', 'if v_item.id is null or not app.leads_can_work_item(v_item) then',
  'if v_item.id is null or not app.leads_can_work_item(v_item)
     or (v_item.kind = ''win_back'' and not v_item.branch_id = any (app.win_back_places())) then');
select pg_temp.swap('app.leads_item_call(jsonb)', '  if v_outcome is null or v_outcome not in (',
  '  if v_item.kind = ''win_back'' and app.win_back_gone(v_item.id) in (''no_contact'', ''customer_gone'') then
    perform app.jobs_fail(''no_contact'', ''This customer asked not to be contacted.'');
  end if;
  if v_outcome is null or v_outcome not in (');

-- Who should call: a person who works leads at that location, or nobody.
create function app.win_back_assign(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_item  public.follow_up_items;
  v_staff uuid := nullif(p ->> 'staff_id', '')::uuid;
begin
  v_item := app.leads_load_item(nullif(p ->> 'item_id', '')::uuid);
  if not v_item.branch_id = any (app.leads_manage_branch_ids()) then
    perform app.jobs_fail('not_allowed', 'You may not say who should call.', '42501');
  end if;
  if v_staff is not null and not exists (select 1 from app.branch_staff_with(v_item.tenant_id, v_item.branch_id, 'leads.work_own') s where s = v_staff) then
    perform app.jobs_fail('owner_invalid', 'Choose a person who works leads at this location.');
  end if;
  update public.follow_up_items set assigned_staff_id = v_staff where id = v_item.id and assigned_staff_id is distinct from v_staff;
  return jsonb_build_object('staff_id', v_staff);
end;
$$;

-- The company's rule: the Owner alone.
create function app.win_back_save(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_days integer;
  v_each boolean;
begin
  if not coalesce(app.is_owner(), false) then
    perform app.jobs_fail('not_allowed', 'Only the Owner changes the win-back list.', '42501');
  end if;
  if coalesce(p ->> 'lapse_days', '') !~ '^\d{1,3}$' or (p ->> 'lapse_days')::integer not between 7 and 730 then
    perform app.jobs_fail('lapse_days_invalid', 'Choose 7 to 730 days.');
  end if;
  v_days := (p ->> 'lapse_days')::integer;
  if jsonb_typeof(p -> 'per_workspace') is distinct from 'boolean' then
    perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
  end if;
  v_each := (p ->> 'per_workspace')::boolean;
  update public.tenant_settings ts set win_back_lapse_days = v_days, is_win_back_per_workspace = v_each
  where ts.tenant_id = app.current_tenant_id() and (ts.win_back_lapse_days, ts.is_win_back_per_workspace) is distinct from (v_days::smallint, v_each);
  return jsonb_build_object('lapse_days', v_days, 'per_workspace', v_each);
end;
$$;
select pg_temp.swap('public.leads_action(uuid, inet, text, jsonb)', '    when ''convert_item'' then v_out := app.leads_item_convert(v);',
  '    when ''convert_item'' then v_out := app.leads_item_convert(v);
    when ''assign_item'' then v_out := app.win_back_assign(v);
    when ''save_win_back'' then v_out := app.win_back_save(v);');

-- --------------------------------------------------------------------------------- 5. who came back
-- The first finished order after a call on this lapse, finished within 60 days after that call. With calls
-- on two lapses (the company changed from one list to one for each workspace, or back) an order counts for
-- the last call before it, so it never counts twice. p_customer_id is the record that stayed. p_places: only orders
-- and calls at these locations count (null: all), so the answer tells nothing about any other (DL-6358).
create function app.win_back_return(p_tenant_id uuid, p_item_id uuid, p_customer_id uuid, p_workspace_id uuid, p_places uuid[] default null)
returns table (job_id uuid, completed_at timestamptz, branch_id uuid, sales_amount numeric)
language sql stable
set search_path = ''
as $$
  select o.job_id, o.completed_at, o.branch_id, o.sales_amount
  from (select min(c.created_at) as first_call from public.lead_calls c where c.tenant_id = p_tenant_id and c.follow_up_item_id = p_item_id) k
  cross join lateral (select x.* from app.fig_orders x
                      where x.tenant_id = p_tenant_id and x.customer_id = p_customer_id and (p_workspace_id is null or x.workspace_id = p_workspace_id)
                        and x.is_completed and x.completed_at > k.first_call and (p_places is null or x.branch_id = any (p_places))
                      order by x.completed_at, x.job_id limit 1) o
  where exists (select 1 from public.lead_calls c where c.tenant_id = p_tenant_id and c.follow_up_item_id = p_item_id
                  and o.completed_at > c.created_at and o.completed_at <= c.created_at + interval '60 days')
    and not exists (
      select 1 from public.follow_up_items i join public.lead_calls c on c.tenant_id = i.tenant_id and c.follow_up_item_id = i.id and c.created_at < o.completed_at
      where i.tenant_id = p_tenant_id and i.kind = 'win_back' and i.created_by is null and i.id <> p_item_id and (p_places is null or i.branch_id = any (p_places))
        and i.customer_id = any (app.customer_family_ids(p_tenant_id, p_customer_id)) and (i.workspace_id is null or i.workspace_id = o.workspace_id)
        and (c.created_at, i.id) > (select max(m.created_at), p_item_id from public.lead_calls m
                                    where m.tenant_id = p_tenant_id and m.follow_up_item_id = p_item_id and m.created_at < o.completed_at))
$$;

insert into app.reports (report_key, sort_order, group_key, parent_key, kind, permission_keys, gate, area, module_key, branch_limit,
                         source, date_kind, base_where, is_company_wide, branch_expr, workspace_expr, staff_where, order_by) values
  ('win_back', 1900, 'customers', null, 'table', '{insights.view_reports}', null, 'leads', 'leads', null,
   '(select f.tenant_id, f.branch_id, f.workspace_id, f.id, w.customer_id, f.assigned_staff_id, f.created_at, f.status, j.job_number, j.workspace_id as job_workspace_id,
            split_part(f.dedupe_key, '':'', 4)::date as last_on, k.calls, k.last_call,
            case when f.outcome = ''closed'' then app.win_back_reason(f.tenant_id, f.id, f.outcome, (select app.visible_branch_ids_for(''jobs''))::uuid[])
                 -- Removed or joined while the call was open: closed at that moment, by nobody''s answer.
                 when f.status = ''cancelled'' and f.outcome is null then ''customer_gone''
                 else coalesce(f.outcome, k.last_outcome, ''waiting'') end as result, r.completed_at as back_at, r.branch_id as back_branch, r.sales_amount as back_amount
     from public.follow_up_items f
     join public.jobs j on j.tenant_id = f.tenant_id and j.id = f.job_id
     cross join lateral (select count(*) as calls, max(x.created_at) as last_call, (array_agg(x.outcome order by x.created_at desc, x.id))[1] as last_outcome
                         from public.lead_calls x where x.tenant_id = f.tenant_id and x.follow_up_item_id = f.id) k
     cross join lateral (select coalesce(m.merged_into_customer_id, m.id) as customer_id from public.customers m where m.tenant_id = f.tenant_id and m.id = f.customer_id) w
     left join lateral (select b.* from app.win_back_return(f.tenant_id, f.id, w.customer_id, f.workspace_id, (select app.visible_branch_ids_for(''jobs''))::uuid[]) b where k.calls > 0) r on true
     where f.tenant_id = $1 and f.kind = ''win_back'' and f.created_by is null and f.dedupe_key like ''lapse:%''
       and f.branch_id = any ($2) and f.created_at >= $5 and f.created_at < $6
       and not exists (select 1 from public.customer_flags x join public.flag_types t on t.tenant_id = x.tenant_id and t.id = x.flag_type_id
                       where x.tenant_id = f.tenant_id and x.customer_id = w.customer_id and x.removed_at is null and t.stops_contact)) v
    left join public.customers c on c.tenant_id = v.tenant_id and c.id = v.customer_id', 'range', null,
   false, 'v.branch_id', 'v.job_workspace_id', 'v.assigned_staff_id = $8', 'v.created_at desc, v.last_on desc, v.id');

insert into app.report_columns (report_key, sort_order, column_key, value_type, expr, choice_key, total, is_group, guard) values
  ('win_back', 1, 'listed_on', 'datetime', 'v.created_at', null, null, false, null),
  ('win_back', 2, 'customer', 'customer', 'c.name', null, null, false, null),
  ('win_back', 3, 'phone', 'phone', 'c.mobile', null, null, false, null),
  ('win_back', 4, 'branch', 'branch', 'v.branch_id', null, null, false, null),
  ('win_back', 5, 'workspace', 'name', 'v.workspace_id', null, null, false, null),
  ('win_back', 6, 'last_order', 'order', 'v.job_number', null, null, false, null),
  ('win_back', 7, 'last_on', 'date', 'v.last_on', null, null, false, null),
  ('win_back', 8, 'spent', 'money', 'case when not v.branch_id = any ((select app.area_off_branch_ids(''money''))::uuid[]) then
     (select coalesce(sum(o.sales_amount), 0) from app.fig_orders o where o.tenant_id = $1 and o.customer_id = v.customer_id and o.branch_id = any ($2)
        and not o.branch_id = any ((select app.area_off_branch_ids(''money''))::uuid[]) and o.is_completed and o.completed_at < v.created_at) end', null, null, false, 'money'),
  ('win_back', 9, 'caller', 'person', 'v.assigned_staff_id', null, null, false, null),
  ('win_back', 10, 'calls', 'int', 'v.calls', null, 'sum', false, null),
  ('win_back', 11, 'result', 'choice', 'v.result', 'win_back_result', null, false, null),
  ('win_back', 12, 'came_back_on', 'datetime', 'v.back_at', null, null, false, null),
  ('win_back', 13, 'came_back', 'int', 'case when v.back_at is not null then 1 when v.result <> ''closed'' then 0 end', null, 'sum', false, null),
  ('win_back', 14, 'came_back_spent', 'money', 'case when not v.back_branch = any ((select app.area_off_branch_ids(''money'') || app.far_branch_ids())::uuid[]) then v.back_amount end', null, 'sum', false, 'money');

do $$
declare v_f regprocedure;
begin
  for v_f in select p.oid::regprocedure from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
             where n.nspname = 'app' and p.proname in ('run_win_back', 'win_back_reason', 'win_back_said', 'win_back_gone', 'win_back_no_contact', 'win_back_places', 'win_back_due', 'win_back_standing', 'win_back_history', 'win_back_facts',
                                                       'win_back_assign', 'win_back_save', 'win_back_return')
  loop
    execute format('revoke all on function %s from public, anon, authenticated, service_role', v_f);
  end loop;
end;
$$;
-- The list and the page of one call run with the reader's own rights and ask these; each answers
-- only about the reader's own company.
grant execute on function app.win_back_said(uuid, text), app.win_back_gone(uuid), app.win_back_no_contact(uuid), app.win_back_places(), app.win_back_due(timestamptz), app.win_back_standing(uuid[]), app.win_back_facts(uuid) to authenticated;
grant execute on function app.run_win_back(timestamptz, integer) to service_role;
drop function pg_temp.swap(regprocedure, text, text);
