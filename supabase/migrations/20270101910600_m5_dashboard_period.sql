-- M5, dashboard: any period, chosen workspaces, and the figures it lacked (docs/reports.md section 1,
-- DL-5830 to DL-5834). The day's dashboard keeps its name and its answer; both now come from one
-- function, so a day and a period can never count differently.

create function app.dashboard_board(p_from date, p_to date, p_branch_id uuid, p_workspace_ids uuid[]) returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_tenant    uuid := app.current_tenant_id();
  v_allowed   uuid[];
  v_compare   boolean;
  v_tz        text;
  v_currency  text;
  v_today     date;
  v_from      date;
  v_day       date;
  v_before    date;
  v_start     timestamptz;
  v_end       timestamptz;
  v_prev      timestamptz;
  v_branch    uuid;
  v_scope     uuid[];
  v_out       jsonb;
begin
  if v_tenant is null then
    return null;
  end if;
  v_allowed := coalesce(app.dashboard_branch_ids(), '{}'::uuid[]);
  if cardinality(v_allowed) = 0 then
    return null;
  end if;
  -- Only active branches are shown; history of a closed branch stays in reports (Phase 2 step 11).
  v_allowed := array(select b.id from public.branches b
                     where b.tenant_id = v_tenant and b.id = any (v_allowed) and b.is_active);
  if cardinality(v_allowed) = 0 then
    return null;
  end if;
  v_compare := app.can_compare_branches() and cardinality(v_allowed) > 1;

  select ts.time_zone, ts.currency_code into v_tz, v_currency
  from public.tenant_settings ts where ts.tenant_id = v_tenant;
  v_tz := coalesce(v_tz, 'Asia/Kolkata');
  v_today := (now() at time zone v_tz)::date;
  -- No future days.
  v_day := least(coalesce(p_to, v_today), v_today);
  v_from := least(coalesce(p_from, v_day), v_today);
  if v_from > v_day or v_day - v_from > 1826 then
    return null;
  end if;
  -- Compared with the same number of days just before.
  v_before := v_from - (v_day - v_from + 1);
  v_start := v_from::timestamp at time zone v_tz;
  v_end := (v_day + 1)::timestamp at time zone v_tz;
  v_prev := v_before::timestamp at time zone v_tz;

  if p_branch_id is not null then
    if not p_branch_id = any (v_allowed) then
      return null;
    end if;
    v_branch := p_branch_id;
  elsif not v_compare then
    v_branch := (select b.id from public.branches b where b.id = any (v_allowed) order by b.name, b.id limit 1);
  end if;
  v_scope := case when v_branch is null then v_allowed else array[v_branch] end;

  with cur as (select * from app.dashboard_figures(v_tenant, v_scope, v_start, v_end)),
       prv as (select * from app.dashboard_figures(v_tenant, v_scope, v_prev, v_start)),
       rows as (
         select coalesce(c.branch_id, p.branch_id) as branch_id, coalesce(c.workspace_id, p.workspace_id) as workspace_id,
                coalesce(c.orders, 0) as orders, coalesce(c.completed, 0) as completed,
                coalesce(c.cancelled, 0) as cancelled, coalesce(c.sales, 0) as sales,
                coalesce(p.orders, 0) as prev_orders, coalesce(p.sales, 0) as prev_sales
         from cur c full join prv p on p.branch_id = c.branch_id and p.workspace_id = c.workspace_id
         where p_workspace_ids is null or coalesce(c.workspace_id, p.workspace_id) = any (p_workspace_ids)
       ),
       br as (
         select b.id, b.name, b.type_label from public.branches b
         where b.tenant_id = v_tenant and b.id = any (v_scope)
       ),
       ws as (
         select w.id, w.display_name, w.sort_order from public.workspaces w where w.tenant_id = v_tenant
       ),
       -- Per type label (branches of different types are never added up together).
       by_type as (
         select br.type_label,
                sum(r.orders) as orders, sum(r.completed) as completed, sum(r.cancelled) as cancelled,
                sum(r.sales) as sales, sum(r.prev_orders) as prev_orders, sum(r.prev_sales) as prev_sales
         from br left join rows r on r.branch_id = br.id
         group by br.type_label
       )
  select jsonb_build_object(
    'groups', coalesce((
      select jsonb_agg(jsonb_build_object(
               'type_label', t.type_label,
               'totals', jsonb_build_object(
                 'orders', coalesce(t.orders, 0), 'completed', coalesce(t.completed, 0),
                 'cancelled', coalesce(t.cancelled, 0), 'sales', coalesce(t.sales, 0),
                 'prev_orders', coalesce(t.prev_orders, 0), 'prev_sales', coalesce(t.prev_sales, 0)),
               'branches', (
                 select jsonb_agg(jsonb_build_object(
                          'id', b2.id, 'name', b2.name,
                          'orders', b2.orders, 'completed', b2.completed, 'cancelled', b2.cancelled,
                          'sales', b2.sales, 'prev_orders', b2.prev_orders,
                          'prev_sales', b2.prev_sales)
                          order by b2.sales desc, b2.name)
                 from (select br.id, br.name,
                              coalesce(sum(r.orders), 0) as orders, coalesce(sum(r.completed), 0) as completed,
                              coalesce(sum(r.cancelled), 0) as cancelled, coalesce(sum(r.sales), 0) as sales,
                              coalesce(sum(r.prev_orders), 0) as prev_orders, coalesce(sum(r.prev_sales), 0) as prev_sales
                       from br left join rows r on r.branch_id = br.id
                       where br.type_label = t.type_label
                       group by br.id, br.name) b2),
               'workspaces', coalesce((
                 select jsonb_agg(jsonb_build_object(
                          'id', w2.id, 'name', w2.display_name,
                          'orders', w2.orders, 'completed', w2.completed, 'cancelled', w2.cancelled,
                          'sales', w2.sales, 'prev_orders', w2.prev_orders,
                          'prev_sales', w2.prev_sales)
                          order by w2.sort_order, w2.display_name)
                 from (select ws.id, ws.display_name, ws.sort_order,
                              sum(r.orders) as orders, sum(r.completed) as completed, sum(r.cancelled) as cancelled,
                              sum(r.sales) as sales, sum(r.prev_orders) as prev_orders, sum(r.prev_sales) as prev_sales
                       from rows r
                       join br on br.id = r.branch_id and br.type_label = t.type_label
                       join ws on ws.id = r.workspace_id
                       group by ws.id, ws.display_name, ws.sort_order) w2), '[]'::jsonb))
             order by t.type_label)
      from by_type t), '[]'::jsonb))
  into v_out;

  -- The day's services of one branch: due that day (requested day, or call-back day when deferred),
  -- entered that day, completed that day or cancelled that day. Job number, workspace, stage,
  -- time window and recorded sales only (DL-354). Pending leads are not services yet.
  if v_branch is not null and v_from = v_day then
    v_out := v_out || jsonb_build_object('services', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', x.id, 'job_number', x.job_number, 'workspace_name', x.display_name,
               'stage_name', x.stage_name, 'stage_tag', x.stage_tag, 'status', x.status,
               'requested_window', x.requested_window, 'sales', x.sales)
               order by x.ord, x.sort_order, x.display_name, x.job_number)
      from (
        select row_number() over (order by case when j.completed_at is not null then 2
                                                when j.cancelled_at is not null then 3 else 1 end, j.job_number) as rn,
               j.id, j.job_number, w.display_name, w.sort_order, s.name as stage_name, s.tag as stage_tag,
               j.requested_window,
               case when j.completed_at is not null then 'completed'
                    when j.cancelled_at is not null then 'cancelled' else 'open' end as status,
               case when j.completed_at is not null then 2 when j.cancelled_at is not null then 3 else 1 end as ord,
               case when j.completed_at >= v_start and j.completed_at < v_end then
                 coalesce((select sum(r.amount) from public.invoice_rows r
                           where r.tenant_id = j.tenant_id and r.job_id = j.id), 0) end as sales
        from public.jobs j
        join public.workspaces w on w.tenant_id = j.tenant_id and w.id = j.workspace_id
        left join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id
        where j.tenant_id = v_tenant and j.branch_id = v_branch
          and (p_workspace_ids is null or j.workspace_id = any (p_workspace_ids))
          and not j.is_pending_lead and not app.dashboard_is_dropped_lead(j)
          and (
            (not j.is_deferred and j.requested_on = v_day)
            or (j.is_deferred and j.call_back_on = v_day)
            or (j.created_at >= v_start and j.created_at < v_end)
            or (j.completed_at >= v_start and j.completed_at < v_end)
            or (j.cancelled_at >= v_start and j.cancelled_at < v_end)
          )
        order by case when j.completed_at is not null then 2 when j.cancelled_at is not null then 3 else 1 end,
                 j.job_number
        limit 501
      ) x where x.rn <= 500), '[]'::jsonb),
      'services_truncated', (select count(*) > 500 from (
        select 1 from public.jobs j
        where j.tenant_id = v_tenant and j.branch_id = v_branch
          and (p_workspace_ids is null or j.workspace_id = any (p_workspace_ids))
          and not j.is_pending_lead and not app.dashboard_is_dropped_lead(j)
          and ((not j.is_deferred and j.requested_on = v_day) or (j.is_deferred and j.call_back_on = v_day)
               or (j.created_at >= v_start and j.created_at < v_end)
               or (j.completed_at >= v_start and j.completed_at < v_end)
               or (j.cancelled_at >= v_start and j.cancelled_at < v_end))
        limit 501) t));
  end if;

  return v_out || jsonb_build_object(
    'server_time', now(),
    'day', v_day,
    'from', v_from,
    'to', v_day,
    'previous_from', v_before,
    'previous_day', v_from - 1,
    'workspaces', (select coalesce(jsonb_agg(jsonb_build_object('id', w.id, 'name', w.display_name) order by w.sort_order, w.display_name), '[]'::jsonb)
                   from public.workspaces w where w.tenant_id = v_tenant),
    'today', v_today,
    'time_zone', v_tz,
    'currency', coalesce(v_currency, 'INR'),
    'can_compare', v_compare,
    'branch_id', v_branch,
    'branches', (select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'type_label', b.type_label)
                                  order by b.type_label, b.name)
                 from public.branches b where b.tenant_id = v_tenant and b.id = any (v_allowed)));
end;
$$;

create or replace function public.dashboard_day(p_day date default null, p_branch_id uuid default null) returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select app.dashboard_board(p_day, p_day, p_branch_id, null)
$$;

create function public.dashboard_range(p_from date, p_to date, p_branch_id uuid default null, p_workspace_ids uuid[] default null) returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select app.dashboard_board(p_from, p_to, p_branch_id, p_workspace_ids)
$$;

-- The other figures of the same period and places. Each one that needs a right of its own is left out
-- for a person without it. One block for each type of location: types are never added up.
create function public.dashboard_more(p_from date, p_to date, p_branch_id uuid default null, p_workspace_ids uuid[] default null) returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_allowed uuid[];
  v_scope   uuid[];
  v_ids     uuid[];
  v_every   uuid[];
  v_money   uuid[];
  v_stands  uuid[];
  v_area    uuid[];
  v_held    jsonb;
  v_tz      text;
  v_today   date;
  v_to      date;
  v_from    date;
  v_start   timestamptz;
  v_end     timestamptz;
  v_type    text;
  v_one     jsonb;
  v_groups  jsonb := '[]'::jsonb;
  v_owed    jsonb;
  v_cash    boolean;
  v_ratings boolean;
  v_leads   boolean;
begin
  if v_tenant is null then
    return null;
  end if;
  v_every := coalesce(app.dashboard_branch_ids(), '{}'::uuid[]);
  v_allowed := array(select b.id from public.branches b where b.tenant_id = v_tenant and b.id = any (v_every) and b.is_active);
  -- Cash and Pay Later do not end when a location closes: a closed one still counts for them.
  v_money := array(select unnest(v_every) except select unnest(app.area_off_branch_ids('money')));
  if cardinality(v_allowed) = 0 or (p_branch_id is not null and not p_branch_id = any (v_allowed)) then
    return null;
  end if;
  if p_branch_id is not null then
    v_scope := array[p_branch_id];
  elsif app.can_compare_branches() then
    v_scope := v_allowed;
  else
    v_scope := array(select b.id from public.branches b where b.id = any (v_allowed) order by b.name, b.id limit 1);
  end if;
  select coalesce(ts.time_zone, 'Asia/Kolkata') into v_tz from public.tenant_settings ts where ts.tenant_id = v_tenant;
  v_today := (now() at time zone v_tz)::date;
  v_to := least(coalesce(p_to, v_today), v_today);
  v_from := least(coalesce(p_from, v_to), v_today);
  if v_from > v_to or v_to - v_from > 1826 then
    return null;
  end if;
  v_start := v_from::timestamp at time zone v_tz;
  v_end := (v_to + 1)::timestamp at time zone v_tz;
  v_cash := app.has_permission('money.view_all_cash');
  v_ratings := app.can_view_ratings();
  -- Lead figures need a right that opens all leads, or the leads report.
  v_leads := app.module_on(v_tenant, 'leads') and (app.has_permission('leads.import_assign') or app.report_may_open('leads'));

  for v_type, v_ids in
    select b.type_label, coalesce(array_agg(b.id) filter (where b.id = any (v_scope)), '{}'::uuid[]) from public.branches b
    where b.tenant_id = v_tenant and (b.id = any (v_scope) or (v_cash and cardinality(v_scope) = cardinality(v_allowed) and p_branch_id is null and b.id = any (v_money) and not b.is_active))
    group by b.type_label order by b.type_label
  loop
    v_held := null;
    if v_cash then
      -- As the cash reports: a person stands under the one location where they last collected, among those this reader sees.
      v_stands := array(select unnest(v_ids) intersect select unnest(v_money));
      if p_branch_id is null and cardinality(v_scope) = cardinality(v_allowed) then
        v_stands := v_stands || array(select b.id from public.branches b where b.tenant_id = v_tenant and b.type_label = v_type and b.id = any (v_money) and not b.is_active);
      end if;
      if cardinality(v_stands) > 0 then
        select jsonb_build_object('held', coalesce(sum(c.cash_in_hand_amount), 0), 'overdue', coalesce(sum(c.overdue_amount), 0),
                                  'drivers', coalesce(sum(case when pl.driver_id is not null then app.money_driver_cash(v_tenant, pl.driver_id) end), 0)) into v_held
        from app.fig_cash_places(v_tenant, v_money) pl left join lateral app.money_staff_cash(v_tenant, pl.staff_id) c on pl.staff_id is not null
        where pl.branch_id = any (v_stands);
      end if;
    end if;
    -- A type with closed locations only has a block while cash is still held from there.
    continue when cardinality(v_ids) = 0
      and coalesce((v_held ->> 'held')::numeric = 0 and (v_held ->> 'overdue')::numeric = 0 and (v_held ->> 'drivers')::numeric = 0, true);
    select jsonb_build_object(
      'type_label', v_type,
      'sales', (select jsonb_build_object('today', coalesce(sum(o.sales_amount) filter (where o.completed_at >= v_today::timestamp at time zone v_tz), 0),
                    'week', coalesce(sum(o.sales_amount) filter (where o.completed_at >= date_trunc('week', v_today::timestamp) at time zone v_tz), 0),
                    'month', coalesce(sum(o.sales_amount) filter (where o.completed_at >= date_trunc('month', v_today::timestamp) at time zone v_tz), 0))
                from app.fig_orders o
                where o.tenant_id = v_tenant and o.branch_id = any (v_ids) and (p_workspace_ids is null or o.workspace_id = any (p_workspace_ids)) and o.is_completed
                  and o.completed_at >= least(date_trunc('week', v_today::timestamp), date_trunc('month', v_today::timestamp)) at time zone v_tz
                  and o.completed_at < (v_today + 1)::timestamp at time zone v_tz),
      'stages', (select coalesce(jsonb_agg(jsonb_build_object('workspace', x.workspace, 'stage', x.stage, 'tag', x.tag, 'orders', x.n)
                                           order by x.ws_order, x.workspace, x.st_order, x.stage), '[]'::jsonb)
                 from (select w.display_name as workspace, w.sort_order as ws_order, s.name as stage, s.tag, s.sort_order as st_order, count(*) as n
                       from app.fig_orders o join public.workspaces w on w.id = o.workspace_id left join public.workspace_stages s on s.id = o.stage_id
                       where o.tenant_id = v_tenant and o.branch_id = any (v_ids) and (p_workspace_ids is null or o.workspace_id = any (p_workspace_ids)) and o.is_open
                       group by w.id, w.display_name, w.sort_order, s.id, s.name, s.tag, s.sort_order) x),
      'late', (select count(distinct a.job_id) from app.delay_alerts_sent a join app.fig_orders o on o.tenant_id = a.tenant_id and o.job_id = a.job_id
               where a.tenant_id = v_tenant and a.branch_id = any (v_ids) and o.branch_id = any (v_ids) and a.started_at >= v_start and a.started_at < v_end
                 and (p_workspace_ids is null or o.workspace_id = any (p_workspace_ids))),
      'cancelled', (select coalesce(jsonb_agg(jsonb_build_object('reason', x.reason, 'orders', x.n) order by x.n desc, x.reason), '[]'::jsonb)
                    from (select case when o.cancel_reason = 'category' then coalesce((select c.name from public.job_cancel_categories c where c.id = o.cancel_category_id), 'category')
                                      else coalesce(o.cancel_reason, 'other') end as reason, count(*) as n
                          from app.fig_orders o
                          where o.tenant_id = v_tenant and o.branch_id = any (v_ids) and (p_workspace_ids is null or o.workspace_id = any (p_workspace_ids))
                            and o.cancelled_at >= v_start and o.cancelled_at < v_end group by 1) x))
    into v_one;
    if v_held is not null then
      v_one := v_one || jsonb_build_object('cash', v_held);
    end if;
    v_area := array(select unnest(v_ids) except select unnest(app.area_off_branch_ids('leads')));
    if v_leads and cardinality(v_area) > 0 then
      v_one := v_one || jsonb_build_object('leads', (
        select jsonb_build_object('entered', x.entered, 'converted', x.converted, 'became', x.became,
                                  'rate', case when x.entered > 0 then round(100.0 * x.became / x.entered, 1) end)
        from (select count(*) filter (where l.created_at >= v_start and l.created_at < v_end) as entered,
                     count(*) filter (where l.converted_at >= v_start and l.converted_at < v_end) as converted,
                     count(*) filter (where l.created_at >= v_start and l.created_at < v_end and l.status = 'converted') as became
              from public.leads l where l.tenant_id = v_tenant and l.branch_id = any (v_area)
                and (p_workspace_ids is null or l.interested_workspace_id = any (p_workspace_ids))
                and ((l.created_at >= v_start and l.created_at < v_end) or (l.converted_at >= v_start and l.converted_at < v_end))) x));
    end if;
    v_area := array(select unnest(v_ids) except select unnest(app.area_off_branch_ids('messages')));
    if v_ratings and cardinality(v_area) > 0 then
      v_one := v_one || jsonb_build_object('ratings', (
        select jsonb_build_object('count', count(*), 'average', round(avg(r.lowest_stars), 2), 'low', count(*) filter (where r.lowest_stars <= 2))
        from public.ratings r join public.jobs j on j.tenant_id = r.tenant_id and j.id = r.job_id
        where r.tenant_id = v_tenant and r.branch_id = any (v_area) and r.created_at >= v_start and r.created_at < v_end
          and (p_workspace_ids is null or j.workspace_id = any (p_workspace_ids))));
    end if;
    v_groups := v_groups || v_one;
  end loop;

  -- A customer owes the company, not one location: one figure, not one for each block.
  if app.can_read_wallets() and cardinality(v_money) > 0 then
    select jsonb_build_object('owed', coalesce(sum(p.balance), 0), 'customers', count(*), 'oldest', min(p.oldest_unpaid)) into v_owed
    from app.fig_pay_later(v_tenant) p
    where not exists (select 1 from public.branches b where b.tenant_id = v_tenant and not b.id = any (v_money))
       or exists (select 1 from public.wallet_entries e where e.tenant_id = v_tenant and e.customer_id = p.customer_id and e.bucket = 'pay_later'
                  and e.branch_id = any (v_money));
  end if;
  return jsonb_build_object('from', v_from, 'to', v_to, 'today', v_today, 'groups', v_groups, 'pay_later', v_owed, 'server_time', now());
end;
$$;

revoke all on function app.dashboard_board(date, date, uuid, uuid[]) from public, anon, authenticated, service_role;
revoke all on function public.dashboard_range(date, date, uuid, uuid[]), public.dashboard_more(date, date, uuid, uuid[]) from public, anon;
grant execute on function public.dashboard_range(date, date, uuid, uuid[]), public.dashboard_more(date, date, uuid, uuid[]) to authenticated;
