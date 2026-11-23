-- P1 Today board and daily job sheet (Phase 1 section 12, build step 11): two reads, four indexes,
-- and one read replaced (workspace_board, so a receptionist sees the assigned person's name; see
-- the end of this file). No table, policy, permission key or write is added or changed.
--
-- Both reads run as the signed-in person (security invoker), so every row still passes the row
-- level security of its table. On top of that, each tile is worked out only for the people the
-- section 12 table names, using existing permissions and helpers (DL-150):
--   Jobs today by stage, pending leads  "View queue", the branches whose queue they see
--   Out now, recorded sales today       the Owner, and branch managers for the branches they manage
--   Cash in hand                        Level 2 ("View all cash and overdue"), through the money read
--   Pending verification                "Approve verification", the branches whose queue they see
--   Ratings today                       people allowed to view ratings (app.can_view_ratings, messaging)
-- A tile the person may not see carries no data, not just a hidden flag.
--
-- Speed (review rule): every list is worked out once per call (no per-row permission function),
-- and open, completed-today and cancelled-today jobs are read through partial indexes. Tested at
-- 20,000 jobs in supabase/tests/database/89.

-- Open jobs of a branch (the stage counts, pending leads, out now and the verification count).
create index if not exists jobs_open_branch_idx on public.jobs (tenant_id, branch_id)
  where completed_at is null and cancelled_at is null;
-- Completed today and cancelled today, over every workspace.
create index if not exists jobs_completed_at_idx on public.jobs (tenant_id, completed_at) where completed_at is not null;
create index if not exists jobs_cancelled_at_idx on public.jobs (tenant_id, cancelled_at) where cancelled_at is not null;
-- The daily job sheet: one branch, one requested day.
create index if not exists jobs_branch_requested_idx on public.jobs (tenant_id, branch_id, requested_on);

-- ---------------------------------------------------------------------------
-- The Today board
-- ---------------------------------------------------------------------------

create or replace function public.today_board(p_branch_id uuid default null) returns jsonb
language plpgsql stable
security invoker
set search_path = ''
as $$
declare
  v_tenant    uuid := app.current_tenant_id();
  v_tz        text;
  v_currency  text;
  v_today     date;
  v_start     timestamptz;
  v_visible   uuid[];
  v_queue     uuid[] := '{}';
  v_mgr       uuid[] := '{}';
  v_can_queue boolean;
  v_can_mgr   boolean;
  v_can_cash  boolean;
  v_can_ver   boolean;
  v_can_rate  boolean;
  v_stages    jsonb;
  v_pending   jsonb;
  v_out       jsonb;
  v_sales     jsonb;
  v_ver       jsonb;
  v_rate      jsonb;
  v_cash      jsonb;
  v_overview  jsonb;
begin
  if v_tenant is null then
    return null;
  end if;

  select ts.time_zone, ts.currency_code into v_tz, v_currency
  from public.tenant_settings ts where ts.tenant_id = v_tenant;
  v_tz := coalesce(v_tz, 'Asia/Kolkata');
  v_today := (now() at time zone v_tz)::date;
  v_start := v_today::timestamp at time zone v_tz;

  v_visible := app.visible_branch_ids();
  if p_branch_id is not null then
    if not p_branch_id = any (v_visible) then
      return null;
    end if;
    v_visible := array[p_branch_id];
  end if;

  v_can_queue := app.has_permission('jobs.view_queue');
  v_can_ver   := app.has_permission('jobs.approve_verification');
  v_can_cash  := app.has_permission('money.view_all_cash');
  v_can_mgr   := cardinality(app.field_manager_branch_ids()) > 0;
  v_can_rate  := app.can_view_ratings();

  if v_can_queue then
    v_queue := array(select unnest(app.queue_branch_ids()) intersect select unnest(v_visible));
  end if;
  if v_can_mgr then
    v_mgr := array(select unnest(app.field_manager_branch_ids()) intersect select unnest(v_visible));
  end if;

  -- Jobs today by stage, per branch: open jobs by their stage tag (deferred ones on their own),
  -- pending leads, numbers still pending, and what was completed or cancelled today.
  if v_can_queue then
    with b as (
      select b.id, b.name from public.branches b where b.tenant_id = v_tenant and b.id = any (v_queue)
    ),
    open_jobs as (
      select j.branch_id, s.tag, j.is_deferred, j.is_pending_lead, j.is_number_pending
      from public.jobs j
      left join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id
      where j.tenant_id = v_tenant and j.branch_id = any (v_queue)
        and j.completed_at is null and j.cancelled_at is null
    ),
    per_branch as (
      select b.id as branch_id, b.name as branch_name,
             count(o.*) filter (where o.tag = 'new' and not o.is_deferred)           as n_new,
             count(o.*) filter (where o.tag = 'verification' and not o.is_deferred)  as n_verification,
             count(o.*) filter (where o.tag = 'ready' and not o.is_deferred)         as n_ready,
             count(o.*) filter (where o.tag = 'dispatched' and not o.is_deferred)    as n_dispatched,
             count(o.*) filter (where o.tag = 'in_progress' and not o.is_deferred)   as n_in_progress,
             count(o.*) filter (where o.tag = 'on_hold' and not o.is_deferred)       as n_on_hold,
             count(o.*) filter (where o.is_deferred)                                 as n_deferred,
             count(o.*) filter (where o.is_pending_lead)                             as n_pending,
             count(o.*) filter (where o.is_number_pending)                           as n_number_pending,
             (select count(*) from public.jobs j
              where j.tenant_id = v_tenant and j.branch_id = b.id and j.completed_at >= v_start) as n_completed,
             (select count(*) from public.jobs j
              where j.tenant_id = v_tenant and j.branch_id = b.id and j.cancelled_at >= v_start) as n_cancelled
      from b left join open_jobs o on o.branch_id = b.id
      group by b.id, b.name
    )
    select jsonb_build_object(
      'branches', coalesce(jsonb_agg(jsonb_build_object(
        'branch_id', p.branch_id, 'branch_name', p.branch_name,
        'counts', jsonb_build_object(
          'new', p.n_new, 'verification', p.n_verification, 'ready', p.n_ready, 'dispatched', p.n_dispatched,
          'in_progress', p.n_in_progress, 'on_hold', p.n_on_hold, 'deferred', p.n_deferred,
          'pending_leads', p.n_pending, 'number_pending', p.n_number_pending,
          'completed_today', p.n_completed, 'cancelled_today', p.n_cancelled))
        order by p.branch_name), '[]'::jsonb),
      'totals', jsonb_build_object(
        'new', coalesce(sum(p.n_new), 0), 'verification', coalesce(sum(p.n_verification), 0),
        'ready', coalesce(sum(p.n_ready), 0), 'dispatched', coalesce(sum(p.n_dispatched), 0),
        'in_progress', coalesce(sum(p.n_in_progress), 0), 'on_hold', coalesce(sum(p.n_on_hold), 0),
        'deferred', coalesce(sum(p.n_deferred), 0), 'pending_leads', coalesce(sum(p.n_pending), 0),
        'number_pending', coalesce(sum(p.n_number_pending), 0),
        'completed_today', coalesce(sum(p.n_completed), 0), 'cancelled_today', coalesce(sum(p.n_cancelled), 0)))
    into v_stages
    from per_branch p;

    -- Pending leads (Ibrahim's requirement 3): how many wait, and since when the oldest waits.
    select jsonb_build_object(
      'count', coalesce(sum(x.n), 0),
      'oldest_at', min(x.oldest_at),
      -- When the newest waiting lead came in: the screen alerts when a newer one appears, even if
      -- another lead was confirmed in the same refresh (review S4).
      'newest_at', max(x.newest_at),
      'workspaces', coalesce(jsonb_agg(jsonb_build_object(
        'workspace_id', x.workspace_id, 'name', w.display_name, 'count', x.n, 'oldest_at', x.oldest_at)
        order by x.oldest_at), '[]'::jsonb))
    into v_pending
    from (select j.workspace_id, count(*) as n, min(j.created_at) as oldest_at, max(j.created_at) as newest_at
          from public.jobs j
          where j.tenant_id = v_tenant and j.branch_id = any (v_queue)
            and j.completed_at is null and j.cancelled_at is null and j.is_pending_lead
          group by j.workspace_id) x
    join public.workspaces w on w.tenant_id = v_tenant and w.id = x.workspace_id;
  end if;

  -- Out now: jobs in progress, with who is on them and where the phone was last seen.
  if v_can_mgr then
    -- Names come from the staff directory (every staff member may see names, Phase 1 section 4.2),
    -- read once for the whole list.
    with dir as materialized (select d.id, d.full_name from public.staff_directory() d)
    select coalesce(jsonb_agg(x.o order by x.started_at nulls last, x.job_number), '[]'::jsonb)
    into v_out
    from (
      select j.started_at, j.job_number, jsonb_build_object(
               'id', j.id, 'job_number', j.job_number, 'branch_id', j.branch_id, 'branch_name', b.name,
               'workspace_id', j.workspace_id, 'workspace_name', w.display_name, 'stage_name', s.name,
               'customer_name', c.name, 'is_number_pending', j.is_number_pending,
               'person_name', coalesce(dsp.full_name, ed.name,
                                       (select sp.full_name from public.job_assignments a
                                        join dir sp on sp.id = a.staff_id
                                        where a.tenant_id = j.tenant_id and a.job_id = j.id and a.removed_at is null
                                          and a.assignment_role = 'assigned' limit 1)),
               'entered_at', j.created_at, 'stage_changed_at', j.stage_changed_at, 'started_at', j.started_at,
               'point', case when lp.id is not null then jsonb_build_object(
                          'latitude', lp.latitude, 'longitude', lp.longitude, 'recorded_at', lp.recorded_at) end) as o
      from public.jobs j
      join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id and s.tag = 'in_progress'
      join public.branches b on b.tenant_id = j.tenant_id and b.id = j.branch_id
      join public.workspaces w on w.tenant_id = j.tenant_id and w.id = j.workspace_id
      left join public.customers c on c.tenant_id = j.tenant_id and c.id = j.customer_id
      left join dir dsp on dsp.id = j.driver_staff_id
      left join public.external_drivers ed on ed.tenant_id = j.tenant_id and ed.id = j.external_driver_id
      left join public.location_points lp on lp.tenant_id = j.tenant_id and lp.job_id = j.id and lp.is_latest
      where j.tenant_id = v_tenant and j.branch_id = any (v_mgr)
        and j.completed_at is null and j.cancelled_at is null
      order by j.started_at nulls last, j.job_number
      limit 200
    ) x;

    -- Recorded sales today: invoice rows (corrections included) of jobs completed today.
    select jsonb_build_object(
      'total', coalesce(sum(x.total), 0)::numeric(14, 2),
      'jobs', coalesce(sum(x.jobs), 0),
      'workspaces', coalesce(jsonb_agg(jsonb_build_object(
        'workspace_id', x.workspace_id, 'name', w.display_name, 'total', x.total::numeric(14, 2), 'jobs', x.jobs)
        order by w.sort_order, w.display_name), '[]'::jsonb))
    into v_sales
    from (select j.workspace_id, count(distinct j.id) as jobs, coalesce(sum(r.amount), 0) as total
          from public.jobs j
          left join public.invoice_rows r on r.tenant_id = j.tenant_id and r.job_id = j.id
          where j.tenant_id = v_tenant and j.branch_id = any (v_mgr) and j.completed_at >= v_start
          group by j.workspace_id) x
    join public.workspaces w on w.tenant_id = v_tenant and w.id = x.workspace_id;
  end if;

  -- Pending verification: open jobs in a Verification stage, per workspace.
  if v_can_ver then
    select jsonb_build_object(
      'count', coalesce(sum(x.n), 0),
      'workspaces', coalesce(jsonb_agg(jsonb_build_object('workspace_id', x.workspace_id, 'name', w.display_name, 'count', x.n)
                                       order by w.sort_order, w.display_name), '[]'::jsonb))
    into v_ver
    from (select j.workspace_id, count(*) as n
          from public.jobs j
          join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id and s.tag = 'verification'
          where j.tenant_id = v_tenant and j.branch_id = any (v_queue)
            and j.completed_at is null and j.cancelled_at is null
          group by j.workspace_id) x
    join public.workspaces w on w.tenant_id = v_tenant and w.id = x.workspace_id;
  end if;

  -- Cash in hand (Level 2): the money module's own overview, summed up per staff member.
  if v_can_cash then
    v_overview := public.money_cash_overview(p_branch_id);
    if v_overview is not null then
      select jsonb_build_object(
        'total', coalesce(sum((s ->> 'cash_in_hand')::numeric), 0)::numeric(14, 2),
        'overdue', coalesce(sum((s ->> 'overdue')::numeric), 0)::numeric(14, 2),
        'staff_count', count(s),
        'staff', coalesce((select jsonb_agg(jsonb_build_object(
                             'staff_id', t.s ->> 'staff_id', 'name', t.s ->> 'name', 'branch_name', t.s ->> 'branch_name',
                             'cash_in_hand', (t.s ->> 'cash_in_hand')::numeric, 'overdue', (t.s ->> 'overdue')::numeric)
                             order by t.n)
                           from jsonb_array_elements(v_overview -> 'staff') with ordinality t(s, n)
                           where t.n <= 8), '[]'::jsonb),
        'drivers_pending', coalesce((select sum((d ->> 'pending')::numeric)
                                     from jsonb_array_elements(v_overview -> 'drivers') d), 0)::numeric(14, 2))
      into v_cash
      from jsonb_array_elements(v_overview -> 'staff') s;
    end if;
  end if;

  -- Ratings today (DL-152): average stars and count of today's ratings, for people allowed to view
  -- ratings (the messaging module's company setting: by role or named people). Each rating counts
  -- once, at the average of its star rows.
  if v_can_rate then
    select jsonb_build_object(
      'count', count(*),
      'average', round(avg((coalesce(r.product_stars, 0) + coalesce(r.driver_stars, 0) + coalesce(r.service_stars, 0))::numeric
                           / ((r.product_stars is not null)::int + (r.driver_stars is not null)::int
                              + (r.service_stars is not null)::int)), 1),
      'low', count(*) filter (where r.lowest_stars <= 2))
    into v_rate
    from public.ratings r
    where r.tenant_id = v_tenant and r.branch_id = any (v_visible) and r.created_at >= v_start;
  end if;

  return jsonb_build_object(
    'server_time', now(),
    'today', v_today,
    'time_zone', v_tz,
    'currency', coalesce(v_currency, 'INR'),
    'branches', case when v_can_queue or v_can_mgr or v_can_cash or v_can_ver or v_can_rate then coalesce((
                  select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by b.name)
                  from public.branches b where b.tenant_id = v_tenant and b.id = any (v_visible)), '[]'::jsonb)
                else '[]'::jsonb end,
    'can', jsonb_build_object('stages', v_can_queue, 'pending', v_can_queue, 'out_now', v_can_mgr,
                              'sales', v_can_mgr, 'cash', v_can_cash, 'verification', v_can_ver, 'ratings', v_can_rate),
    'stages', v_stages,
    'pending', v_pending,
    'out_now', v_out,
    'sales', v_sales,
    'cash', v_cash,
    'verification', v_ver,
    'ratings', v_rate
  );
end;
$$;

comment on function public.today_board(uuid) is
  'Today board tiles (Phase 1 section 12) for the signed-in person; each tile only for the people section 12 names (DL-150).';

-- ---------------------------------------------------------------------------
-- The daily job sheet
-- ---------------------------------------------------------------------------

-- A day's jobs of one branch (Phase 1 section 12): job number, customer, address, workspace,
-- staff and stage. A job is on the sheet of the day it is due (its requested day, or its call-back
-- day when deferred) and of the day it was completed; today's sheet also carries every open job
-- left from earlier days, marked as carried over and listed first (DL-151). Pending leads and
-- cancelled jobs are never on it.
create or replace function public.today_job_sheet(p_branch_id uuid, p_day date default null) returns jsonb
language plpgsql stable
security invoker
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_tz     text;
  v_today  date;
  v_day    date;
  v_start  timestamptz;
  v_end    timestamptz;
  v_jobs   jsonb;
  v_count  integer;
begin
  if v_tenant is null or p_branch_id is null or not p_branch_id = any (app.queue_branch_ids()) then
    return null;
  end if;
  select ts.time_zone into v_tz from public.tenant_settings ts where ts.tenant_id = v_tenant;
  v_tz := coalesce(v_tz, 'Asia/Kolkata');
  v_today := (now() at time zone v_tz)::date;
  v_day := coalesce(p_day, v_today);
  v_start := v_day::timestamp at time zone v_tz;
  v_end := (v_day + 1)::timestamp at time zone v_tz;

      -- Names come from the staff directory (Phase 1 section 4.2), read once for the whole sheet.
      with dir as materialized (select d.id, d.full_name from public.staff_directory() d)
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', x.id, 'job_number', x.job_number,
               'customer_name', x.customer_name, 'is_number_pending', x.is_number_pending,
               'address', x.address, 'workspace_name', x.workspace_name,
               'staff', x.staff, 'stage_name', x.stage_name, 'stage_tag', x.stage_tag,
               'requested_on', x.requested_on, 'requested_window', x.requested_window,
               'is_deferred', x.is_deferred, 'due_on', x.due_on, 'is_carried_over', x.due_on < v_day)
             order by x.due_on < v_day desc, x.ws_sort, x.workspace_name, x.due_on, x.job_number)
             filter (where x.rn <= 2000), '[]'::jsonb),
             count(*)
      into v_jobs, v_count
      from (
        select row_number() over (order by case when j.is_deferred then j.call_back_on else j.requested_on end,
                                           j.job_number) as rn,
               j.id, j.job_number, j.is_number_pending, j.requested_on, j.requested_window, j.is_deferred,
               case when j.is_deferred then j.call_back_on else j.requested_on end as due_on,
               c.name as customer_name,
               nullif(concat_ws(', ', a.address_text, a.landmark, a.pin_code), '') as address,
               w.display_name as workspace_name, w.sort_order as ws_sort,
               s.name as stage_name, s.tag as stage_tag,
               (select string_agg(p.name, ', ' order by p.ord, p.name)
                from (select q.name, min(q.ord) as ord
                      from (select sp.full_name as name,
                                   case ja.assignment_role when 'assigned' then 1 else 2 end as ord
                            from public.job_assignments ja
                            join dir sp on sp.id = ja.staff_id
                            where ja.tenant_id = j.tenant_id and ja.job_id = j.id and ja.removed_at is null
                            union all
                            select dsp.full_name, 3 from dir dsp where dsp.id = j.driver_staff_id
                            union all
                            select ed.name, 4 from public.external_drivers ed
                            where ed.tenant_id = j.tenant_id and ed.id = j.external_driver_id) q
                      group by q.name) p) as staff
        from public.jobs j
        join public.workspaces w on w.tenant_id = j.tenant_id and w.id = j.workspace_id
        join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id
        left join public.customers c on c.tenant_id = j.tenant_id and c.id = j.customer_id
        left join public.customer_addresses a on a.tenant_id = j.tenant_id and a.id = j.address_id and a.erased_at is null
        where j.tenant_id = v_tenant and j.branch_id = p_branch_id
          and not j.is_pending_lead and j.cancelled_at is null
          and (
            -- due that day (requested day, or call-back day when deferred)
            (not j.is_deferred and j.requested_on = v_day)
            or (j.is_deferred and j.call_back_on = v_day)
            -- completed that day
            or (j.completed_at >= v_start and j.completed_at < v_end)
            -- today only: open jobs left from earlier days
            or (v_day = v_today and j.completed_at is null
                and case when j.is_deferred then j.call_back_on else j.requested_on end < v_day)
          )
        -- Oldest due first, so a cut (over 2,000 jobs) keeps the oldest work; the sheet says so.
        order by case when j.is_deferred then j.call_back_on else j.requested_on end, j.job_number
        limit 2001
      ) x;

  return jsonb_build_object(
    'branch', (select jsonb_build_object('id', b.id, 'name', b.name, 'trade_name', b.trade_name)
               from public.branches b where b.tenant_id = v_tenant and b.id = p_branch_id),
    'day', v_day,
    'today', v_today,
    'time_zone', v_tz,
    'generated_at', now(),
    'jobs', v_jobs,
    'truncated', v_count > 2000
  );
end;
$$;

comment on function public.today_job_sheet(uuid, date) is
  'Daily job sheet of one branch (Phase 1 section 12) for people who see that branch''s queue (DL-151).';

revoke execute on function public.today_board(uuid), public.today_job_sheet(uuid, date) from public, anon;
grant execute on function public.today_board(uuid), public.today_job_sheet(uuid, date) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Workspace home: the assigned person's name for everyone who sees the queue
-- ---------------------------------------------------------------------------

-- The card's "assigned" name was read from staff_profiles, whose row level security shows other
-- staff only to people who manage staff, so receptionists and cashiers saw no name. Every staff
-- member may see colleagues' names (Phase 1 section 4.2): the names now come from the staff
-- directory, read once per board. Nothing else in the board changes (same as 20261123000600).
create or replace function public.workspace_board(p_workspace_id uuid, p_branch_id uuid default null) returns jsonb
language sql stable
security invoker
set search_path = ''
as $$
  select jsonb_build_object(
    'server_time', now(),
    'stages', coalesce((
      select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'tag', s.tag, 'colour', s.colour) order by s.sort_order)
      from public.workspace_stages s
      where s.tenant_id = (select app.current_tenant_id()) and s.workspace_id = p_workspace_id
        and not s.is_hidden and s.tag not in ('completed', 'cancelled')), '[]'::jsonb),
    'jobs', coalesce((
      with dir as materialized (select d.id, d.full_name from public.staff_directory() d)
      select jsonb_agg(jsonb_build_object(
               'id', j.id, 'job_number', j.job_number, 'branch_id', j.branch_id, 'stage_id', j.stage_id,
               'is_pending_lead', j.is_pending_lead, 'is_number_pending', j.is_number_pending,
               'is_deferred', j.is_deferred, 'call_back_on', j.call_back_on, 'trip_id', j.trip_id,
               'cancel_requested', j.cancel_requested_at is not null,
               'needs_text', left(j.needs_text, 140), 'requested_on', j.requested_on, 'requested_window', j.requested_window,
               'order_source', j.order_source,
               'entered_at', j.created_at, 'stage_changed_at', j.stage_changed_at,
               'customer_name', c.name,
               'assigned_name', (select sp.full_name from public.job_assignments a
                                 join dir sp on sp.id = a.staff_id
                                 where a.tenant_id = j.tenant_id and a.job_id = j.id and a.removed_at is null
                                   and a.assignment_role = 'assigned' limit 1))
             order by j.is_pending_lead desc, j.created_at, j.job_number)
      from public.jobs j
      left join public.customers c on c.tenant_id = j.tenant_id and c.id = j.customer_id
      where j.tenant_id = (select app.current_tenant_id()) and j.workspace_id = p_workspace_id
        and (p_branch_id is null or j.branch_id = p_branch_id)
        and j.completed_at is null and j.cancelled_at is null), '[]'::jsonb),
    'completed_today', (
      select count(*) from public.jobs j
      where j.tenant_id = (select app.current_tenant_id()) and j.workspace_id = p_workspace_id
        and (p_branch_id is null or j.branch_id = p_branch_id)
        and j.completed_at >= (select date_trunc('day', now() at time zone ts.time_zone) at time zone ts.time_zone
                               from public.tenant_settings ts where ts.tenant_id = (select app.current_tenant_id())))
  )
$$;
