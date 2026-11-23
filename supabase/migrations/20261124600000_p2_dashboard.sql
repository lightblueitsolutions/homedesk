-- Dashboard (Ibrahim's request of 23 Nov 2026; an early, read-only part of Phase 2 section 11.1).
-- Tier C (permissions): cards TC-P2M4-51 and TC-P2M4-52, decisions DL-350 to DL-356.
--
-- What it adds:
--   1. Two permission keys: "View dashboard" and "Compare all locations".
--   2. One read, public.dashboard_day(day, branch): a day's orders, completed and cancelled jobs,
--      and recorded sales, per workspace of one branch or per branch over all locations, with the
--      day before for comparison, and the day's services of one branch (no customer details).
--   3. The Owner's dashboard access screen: a read of the roles and one server-only door,
--      public.dashboard_action(session, ip, action, args), that switches the dashboard keys of a
--      custom role on or off and creates a view-only dashboard role.
--
-- Nothing here writes a job, a payment or an invoice row. Recorded sales are worked out exactly as
-- the Today board does it (invoice rows, corrections included, of the jobs completed that day,
-- DL-351), so the two screens always show the same figure for the same branch and day.
--
-- Who sees the dashboard (DL-350):
--   the Owner                         every branch they can see
--   "View dashboard"                  the branches they can see (their own branches, or every
--                                     branch with "See all branches")
--   branch managers                   the branches they manage and their child branches (they
--                                     already see the day's sales on the Today board)
-- The all-locations view (branch comparison) only for the Owner, "Compare all locations" and branch
-- managers the Owner allowed to see comparisons (their own branches only, DL-356), and
-- it never adds up branches of different type labels (Phase 2 section 11.1, DL-352).

insert into public.permission_keys (key, module, sort_order) values
  ('insights.view_dashboard',   'insights', 520),
  ('insights.compare_branches', 'insights', 530)
on conflict (key) do nothing;

-- Existing companies: the Owner role shows the new keys as granted (the Owner has every key anyway).
-- No other built-in role gets them: built-in roles are fixed, and the Owner gives them to a custom
-- role on the dashboard access screen.
insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select r.tenant_id, r.id, pk.key, 'full'
from public.roles r
cross join public.permission_keys pk
where r.is_built_in and r.base_key = 'owner' and pk.key in ('insights.view_dashboard', 'insights.compare_branches')
on conflict (role_id, permission_key) do nothing;

-- Orders entered on a day, per branch (the dashboard's "Orders" count).
create index if not exists jobs_branch_created_idx on public.jobs (tenant_id, branch_id, created_at);

-- ---------------------------------------------------------------------------
-- Who may see what
-- ---------------------------------------------------------------------------

create or replace function app.dashboard_branch_ids() returns uuid[]
language sql stable security definer
set search_path = ''
as $$
  select case
    when app.current_tenant_id() is null then '{}'::uuid[]
    when app.is_owner() or app.has_permission('insights.view_dashboard') then app.visible_branch_ids()
    else app.field_manager_branch_ids()
  end
$$;

comment on function app.dashboard_branch_ids() is
  'Branches whose dashboard the signed-in person may see (DL-350): Owner and "View dashboard" their visible branches, branch managers the branches they manage.';

create or replace function app.can_compare_branches() returns boolean
language sql stable security definer
set search_path = ''
as $$
  select app.current_tenant_id() is not null
     and coalesce(app.is_owner() or app.has_permission('insights.compare_branches')
                  -- A branch manager the Owner allowed on the branch screen ("Managers who may see
                  -- branch comparisons", Phase 1 section 4.5; review of PR 33, S1). They compare only
                  -- the branches they manage and their child branches.
                  or exists (select 1 from public.branch_managers bm
                             join public.staff_profiles sp on sp.tenant_id = bm.tenant_id and sp.id = bm.staff_id
                             where sp.user_id = (select auth.uid()) and sp.status = 'active'
                               and bm.is_active and bm.may_see_comparisons), false)
$$;

comment on function app.can_compare_branches() is
  'True for the Owner, people with "Compare all locations", and branch managers allowed to see comparisons (Phase 2 section 11.1).';

revoke execute on function app.dashboard_branch_ids(), app.can_compare_branches() from public, anon;
grant execute on function app.dashboard_branch_ids(), app.can_compare_branches() to authenticated, service_role;

-- A lead that never became an order: auto-cancelled because nobody confirmed it, or cancelled by
-- staff while it was still a lead (its cancel moved it from no stage straight to Cancelled). Review
-- of PR 33, S2 (DL-353).
-- Plain SQL (not definer) so the planner inlines it into the dashboard's definer queries.
create or replace function app.dashboard_is_dropped_lead(p_job public.jobs) returns boolean
language sql stable
set search_path = ''
as $$
  select p_job.cancelled_at is not null
     and (p_job.cancel_reason = 'pending_not_confirmed'
          or exists (select 1 from public.job_stage_history h
                     where h.tenant_id = p_job.tenant_id and h.job_id = p_job.id
                       and h.from_stage_id is null and h.to_stage_id = p_job.stage_id))
$$;

revoke execute on function app.dashboard_is_dropped_lead(public.jobs) from public, anon, authenticated;
grant execute on function app.dashboard_is_dropped_lead(public.jobs) to service_role;

-- ---------------------------------------------------------------------------
-- The day's figures of a set of branches, one row per branch and workspace
-- ---------------------------------------------------------------------------

-- Orders: jobs entered that day, leaving out pending leads (still waiting, or auto-cancelled
-- because nobody confirmed them: those never became orders, DL-353).
-- Completed and cancelled: by the moment they happened. Recorded sales: the invoice rows of the jobs
-- completed that day (the Today board's rule, DL-351).
-- Trusted helper: callers pass only branches the person may see.
create or replace function app.dashboard_figures(p_tenant_id uuid, p_branch_ids uuid[], p_start timestamptz,
                                                 p_end timestamptz)
returns table (branch_id uuid, workspace_id uuid, orders bigint, completed bigint, cancelled bigint, sales numeric)
language sql stable security definer
set search_path = ''
as $$
  with entered as (
    select j.branch_id, j.workspace_id, count(*) as n
    from public.jobs j
    where j.tenant_id = p_tenant_id and j.branch_id = any (p_branch_ids)
      and j.created_at >= p_start and j.created_at < p_end
      and not j.is_pending_lead and not app.dashboard_is_dropped_lead(j)
    group by 1, 2
  ),
  done as (
    select j.branch_id, j.workspace_id, count(*) as n,
           coalesce(sum((select sum(r.amount) from public.invoice_rows r
                         where r.tenant_id = j.tenant_id and r.job_id = j.id)), 0) as sales
    from public.jobs j
    where j.tenant_id = p_tenant_id and j.branch_id = any (p_branch_ids)
      and j.completed_at >= p_start and j.completed_at < p_end
    group by 1, 2
  ),
  dropped as (
    select j.branch_id, j.workspace_id, count(*) as n
    from public.jobs j
    where j.tenant_id = p_tenant_id and j.branch_id = any (p_branch_ids)
      and j.cancelled_at >= p_start and j.cancelled_at < p_end
      and not app.dashboard_is_dropped_lead(j)
    group by 1, 2
  ),
  keys as (
    select e.branch_id, e.workspace_id from entered e
    union select d.branch_id, d.workspace_id from done d
    union select x.branch_id, x.workspace_id from dropped x
  )
  select k.branch_id, k.workspace_id, coalesce(e.n, 0), coalesce(d.n, 0), coalesce(x.n, 0),
         coalesce(d.sales, 0)::numeric(14, 2)
  from keys k
  left join entered e on e.branch_id = k.branch_id and e.workspace_id = k.workspace_id
  left join done d on d.branch_id = k.branch_id and d.workspace_id = k.workspace_id
  left join dropped x on x.branch_id = k.branch_id and x.workspace_id = k.workspace_id
$$;

revoke execute on function app.dashboard_figures(uuid, uuid[], timestamptz, timestamptz) from public, anon, authenticated;
grant execute on function app.dashboard_figures(uuid, uuid[], timestamptz, timestamptz) to service_role;

-- ---------------------------------------------------------------------------
-- The dashboard read
-- ---------------------------------------------------------------------------

-- One day of the dashboard for the signed-in person. p_branch_id null means "all locations", which
-- only people who may compare branches get; anyone else gets their first branch (DL-352).
-- Runs as definer because a view-only person has no right to read jobs or invoice rows: it hands out
-- counts and totals only, for the branches app.dashboard_branch_ids() allows, and the day's services
-- without customer name, mobile or address (DL-354).
create or replace function public.dashboard_day(p_day date default null, p_branch_id uuid default null)
returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant    uuid := app.current_tenant_id();
  v_allowed   uuid[];
  v_compare   boolean;
  v_tz        text;
  v_currency  text;
  v_today     date;
  v_day       date;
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
  v_day := least(coalesce(p_day, v_today), v_today);
  v_start := v_day::timestamp at time zone v_tz;
  v_end := (v_day + 1)::timestamp at time zone v_tz;
  v_prev := (v_day - 1)::timestamp at time zone v_tz;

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
                 'cancelled', coalesce(t.cancelled, 0), 'sales', coalesce(t.sales, 0)::numeric(14, 2),
                 'prev_orders', coalesce(t.prev_orders, 0), 'prev_sales', coalesce(t.prev_sales, 0)::numeric(14, 2)),
               'branches', (
                 select jsonb_agg(jsonb_build_object(
                          'id', b2.id, 'name', b2.name,
                          'orders', b2.orders, 'completed', b2.completed, 'cancelled', b2.cancelled,
                          'sales', b2.sales::numeric(14, 2), 'prev_orders', b2.prev_orders,
                          'prev_sales', b2.prev_sales::numeric(14, 2))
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
                          'sales', w2.sales::numeric(14, 2), 'prev_orders', w2.prev_orders,
                          'prev_sales', w2.prev_sales::numeric(14, 2))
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
  if v_branch is not null then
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
                           where r.tenant_id = j.tenant_id and r.job_id = j.id), 0)::numeric(14, 2) end as sales
        from public.jobs j
        join public.workspaces w on w.tenant_id = j.tenant_id and w.id = j.workspace_id
        left join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id
        where j.tenant_id = v_tenant and j.branch_id = v_branch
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
    'previous_day', v_day - 1,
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

comment on function public.dashboard_day(date, uuid) is
  'Dashboard of one day for the signed-in person: counts and recorded sales per workspace or branch, with the day before (DL-350 to DL-354).';

revoke execute on function public.dashboard_day(date, uuid) from public, anon;
grant execute on function public.dashboard_day(date, uuid) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Dashboard access: the Owner's screen
-- ---------------------------------------------------------------------------

-- The roles of the company with their dashboard keys, for the Owner only. "View only" means the
-- role grants nothing but the dashboard keys (and "See all branches").
create or replace function public.dashboard_access() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if v_tenant is null or not app.is_owner() then
    return null;
  end if;
  return jsonb_build_object('roles', coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', r.id, 'name', r.name, 'base_key', r.base_key, 'is_built_in', r.is_built_in,
             'is_driver', r.is_driver,
             'view_dashboard', r.base_key is not distinct from 'owner' or g.view_dashboard,
             'compare_branches', r.base_key is not distinct from 'owner' or g.compare_branches,
             'all_branches', r.base_key is not distinct from 'owner' or g.all_branches,
             'is_view_only', not r.is_built_in and g.view_dashboard and g.other_keys = 0,
             'staff_count', (select count(*) from public.staff_profiles sp
                             where sp.tenant_id = r.tenant_id and sp.role_id = r.id and sp.status <> 'disabled'))
             order by r.is_built_in desc, r.name)
    from public.roles r
    cross join lateral (
      select coalesce(bool_or(rp.permission_key = 'insights.view_dashboard'), false) as view_dashboard,
             coalesce(bool_or(rp.permission_key = 'insights.compare_branches'), false) as compare_branches,
             coalesce(bool_or(rp.permission_key = 'access.all_branches'), false) as all_branches,
             count(*) filter (where rp.permission_key not in
               ('insights.view_dashboard', 'insights.compare_branches', 'access.all_branches')) as other_keys
      from public.role_permissions rp
      where rp.tenant_id = r.tenant_id and rp.role_id = r.id and rp.is_granted) g
    where r.tenant_id = v_tenant and r.is_active), '[]'::jsonb));
end;
$$;

comment on function public.dashboard_access() is
  'Owner only: the company''s roles with their dashboard keys, for the dashboard access screen.';

revoke execute on function public.dashboard_access() from public, anon;
grant execute on function public.dashboard_access() to authenticated, service_role;

-- Switch one dashboard key of a custom role on or off. Owner only. Built-in roles are fixed (copy
-- them instead). "See all branches" is offered here because a view-only person usually needs it.
create or replace function app.dashboard_set_role_key(p_args jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_role   public.roles;
  v_key    text := p_args ->> 'key';
  v_on     boolean;
begin
  if v_tenant is null or not coalesce(app.is_owner(), false) then
    perform app.jobs_fail('not_allowed', 'Only the Owner can change dashboard access.', '42501');
  end if;
  if v_key is null or v_key not in ('insights.view_dashboard', 'insights.compare_branches', 'access.all_branches') then
    perform app.jobs_fail('value_invalid', 'Unknown dashboard setting.', '22023');
  end if;
  if jsonb_typeof(p_args -> 'on') is distinct from 'boolean' then
    perform app.jobs_fail('value_invalid', 'On or off is needed.', '22023');
  end if;
  v_on := (p_args ->> 'on')::boolean;
  select * into v_role from public.roles r
  where r.tenant_id = v_tenant and r.id = (p_args ->> 'role_id')::uuid and r.is_active
  for update;
  if v_role.id is null then
    perform app.jobs_fail('not_found', 'That role does not exist.', 'P0002');
  end if;
  if v_role.is_built_in then
    perform app.jobs_fail('built_in_role', 'Built-in roles cannot be changed. Copy the role instead.', '42501');
  end if;

  insert into public.role_permissions (tenant_id, role_id, permission_key, scope, is_granted, created_by)
  values (v_tenant, v_role.id, v_key, 'full', v_on, app.current_staff_id())
  on conflict (role_id, permission_key)
  do update set is_granted = excluded.is_granted, updated_at = now()
  where public.role_permissions.is_granted is distinct from excluded.is_granted;

  return jsonb_build_object('role_id', v_role.id, 'key', v_key, 'on', v_on);
end;
$$;

-- Create a view-only dashboard role: "View dashboard" and, when asked, "Compare all locations" and
-- "See all branches". Nothing else. Owner only.
create or replace function app.dashboard_create_viewer_role(p_args jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_name   text := btrim(coalesce(p_args ->> 'name', ''));
  v_id     uuid;
  v_key    text;
begin
  if v_tenant is null or not coalesce(app.is_owner(), false) then
    perform app.jobs_fail('not_allowed', 'Only the Owner can change dashboard access.', '42501');
  end if;
  if char_length(v_name) not between 2 and 60 or v_name ~ '[[:cntrl:]]' then
    perform app.jobs_fail('name_invalid', 'The role name needs 2 to 60 characters.', '22023');
  end if;
  if exists (select 1 from public.roles r where r.tenant_id = v_tenant and lower(r.name) = lower(v_name)) then
    perform app.jobs_fail('name_taken', 'A role with this name already exists.', '23505');
  end if;
  insert into public.roles (tenant_id, name, is_built_in, is_driver, created_by)
  values (v_tenant, v_name, false, false, app.current_staff_id())
  returning id into v_id;

  for v_key in
    select k from unnest(array['insights.view_dashboard', 'insights.compare_branches', 'access.all_branches']) k
    where k = 'insights.view_dashboard'
       or (k = 'insights.compare_branches' and coalesce((p_args ->> 'compare')::boolean, false))
       or (k = 'access.all_branches' and coalesce((p_args ->> 'all_branches')::boolean, false))
  loop
    insert into public.role_permissions (tenant_id, role_id, permission_key, scope, created_by)
    values (v_tenant, v_id, v_key, 'full', app.current_staff_id());
  end loop;

  return jsonb_build_object('role_id', v_id, 'name', v_name);
end;
$$;

create or replace function public.dashboard_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v     jsonb := coalesce(p_args, '{}'::jsonb);
  v_out jsonb;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  case p_action
    when 'set_role_key' then v_out := app.dashboard_set_role_key(v);
    when 'create_viewer_role' then v_out := app.dashboard_create_viewer_role(v);
    else
      perform app.jobs_fail('value_invalid', 'Unknown dashboard action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  when invalid_text_representation then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$$;

comment on function public.dashboard_action(uuid, inet, text, jsonb) is
  'Server only: runs one dashboard access change as the Owner of a live session, logging the verified visitor address.';

revoke execute on function app.dashboard_set_role_key(jsonb), app.dashboard_create_viewer_role(jsonb)
from public, anon, authenticated;
grant execute on function app.dashboard_set_role_key(jsonb), app.dashboard_create_viewer_role(jsonb) to service_role;
revoke execute on function public.dashboard_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.dashboard_action(uuid, inet, text, jsonb) to service_role;
