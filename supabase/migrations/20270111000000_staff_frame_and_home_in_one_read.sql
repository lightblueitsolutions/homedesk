-- Two reads instead of about thirty (plan item M13.6, DL-5752, card TC-P22M3-14).
--
-- Every staff page asked the database about 13 small questions for its frame (menu, badges, top bar),
-- and Home about 20 more for its panels. These two functions answer them in one trip each. They only
-- read, and they run as the signed-in person (no security definer): every table keeps its own row rules,
-- so each person gets exactly the rows the single questions gave them. Nothing stored changes.

-- What the frame around every staff page shows. p_branch_id: the location picked in the top bar.
create function public.staff_frame(p_branch_id uuid default null)
returns jsonb
language sql stable
set search_path to ''
as $function$
  select case when me.tenant_id is null or me.staff_id is null then null else jsonb_build_object(
    'settings', (
      select jsonb_build_object(
        'customer_label_singular', s.customer_label_singular, 'customer_label_plural', s.customer_label_plural,
        'clock_show_date', s.clock_show_date, 'mask_phones', s.mask_phones,
        'is_setup_shown', s.is_setup_shown,
        'country_code', s.country_code, 'state_code', s.state_code,
        'phone_country_code', s.phone_country_code, 'time_zone', s.time_zone,
        'currency_code', s.currency_code, 'time_format', s.time_format, 'date_format', s.date_format,
        'number_format', s.number_format, 'support_name', s.support_name,
        'support_email', s.support_email, 'support_phone', s.support_phone)
      from public.tenant_settings s where s.tenant_id = me.tenant_id),
    -- The picked location's own formats.
    'branch_formats', (
      select jsonb_build_object(
        'uses_own_format', b.uses_own_format, 'override_country_code', b.override_country_code,
        'override_state_code', b.override_state_code,
        'override_phone_country_code', b.override_phone_country_code,
        'override_time_zone', b.override_time_zone, 'override_time_format', b.override_time_format,
        'override_date_format', b.override_date_format, 'override_number_format', b.override_number_format)
      from public.branches b where b.tenant_id = me.tenant_id and b.id = p_branch_id),
    'rail_tone', (select p.rail_tone from public.staff_profiles p where p.id = me.staff_id),
    'plan', public.my_company_plan(),
    'landing', public.my_landing_path(),
    'branches', coalesce((
      select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'short_name', b.short_name,
                                          'is_active', b.is_active))
      from public.branches b where b.tenant_id = me.tenant_id and b.is_active), '[]'::jsonb),
    'workspaces', coalesce((
      select jsonb_agg(jsonb_build_object('id', w.id, 'display_name', w.display_name, 'sort_order', w.sort_order)
                       order by w.sort_order, w.display_name)
      from public.workspaces w where w.tenant_id = me.tenant_id and w.is_active), '[]'::jsonb),
    'branch_workspaces', coalesce((
      select jsonb_agg(jsonb_build_object('branch_id', l.branch_id, 'workspace_id', l.workspace_id))
      from public.branch_workspaces l where l.tenant_id = me.tenant_id and l.is_enabled), '[]'::jsonb),
    'buttons', coalesce((
      select jsonb_agg(jsonb_build_object('id', q.id, 'workspace_id', q.workspace_id, 'label', q.label,
                                          'colour', q.colour, 'icon', q.icon, 'sort_order', q.sort_order))
      from public.quick_entry_buttons q where q.tenant_id = me.tenant_id and q.is_active), '[]'::jsonb),
    'button_branches', coalesce((
      select jsonb_agg(jsonb_build_object('button_id', l.button_id, 'branch_id', l.branch_id))
      from public.quick_entry_button_branches l where l.tenant_id = me.tenant_id and l.is_enabled), '[]'::jsonb),
    -- Pending leads per workspace, for the red numbers in the menu.
    'pending', coalesce((
      select jsonb_object_agg(x.workspace_id, x.n)
      from (select j.workspace_id, count(*) as n from public.jobs j
            where j.tenant_id = me.tenant_id and j.is_pending_lead
              and j.completed_at is null and j.cancelled_at is null
            group by j.workspace_id) x), '{}'::jsonb),
    'my_leads', (
      select count(*) from public.leads l
      where l.tenant_id = me.tenant_id and l.owner_staff_id = me.staff_id and l.status in ('new', 'follow_up')),
    'complaints', (
      select count(*) from public.complaints c
      where c.tenant_id = me.tenant_id and c.status in ('open', 'in_progress', 'reopened'))
  ) end
  from (select app.current_tenant_id() as tenant_id, app.current_staff_id() as staff_id) me;
$function$;

revoke all on function public.staff_frame(uuid) from public, anon;
grant execute on function public.staff_frame(uuid) to authenticated;

-- The cards of a workspace's board, now for several workspaces at once: what a person may see is then
-- worked out once and not once for every workspace. The text is app.board_jobs' own, with the
-- workspace of each card beside it; app.board_jobs gives the same answer as before from it.
create function app.board_rows(p_workspace_ids uuid[], p_branch_id uuid, p_delivered boolean)
returns table (workspace_id uuid, card jsonb, lead_first boolean, done_at timestamptz, created_at timestamptz, job_number text)
language sql stable
set search_path to ''
as $function$
  with dir as materialized (select d.id, d.full_name from public.staff_directory() d),
  day_start as (
    select date_trunc('day', now() at time zone ts.time_zone) at time zone ts.time_zone as t,
           (now() at time zone ts.time_zone)::date as today, ts.time_zone as tz
    from public.tenant_settings ts where ts.tenant_id = (select app.current_tenant_id())
  )
  select j.workspace_id,
    jsonb_build_object(
      'id', j.id, 'job_number', j.job_number, 'branch_id', j.branch_id, 'stage_id', j.stage_id,
      'is_pending_lead', j.is_pending_lead, 'is_number_pending', j.is_number_pending,
      'is_deferred', j.is_deferred, 'call_back_on', j.call_back_on, 'trip_id', j.trip_id,
      'cancel_requested', j.cancel_requested_at is not null,
      'needs_text', left(j.needs_text, 140), 'requested_on', j.requested_on, 'requested_window', j.requested_window,
      'order_source', j.order_source,
      'entered_at', j.created_at, 'stage_changed_at', j.stage_changed_at,
      'customer_name', coalesce(p.name, c.name),
      'holder_name', case when p.id is not null then c.name end,
      'customer_mobile', c.mobile,
      'location_kind', j.location_kind,
      'has_location_link', j.location_link is not null,
      'assigned_name', asg.full_name,
      'assigned_staff_id', asg.id,
      -- The delay clock, as the delay alerts set it (Phase 2 section 10), counted in plain wall time
      -- here: not yet sent out, from entering the stage (or the start of the booked day, if later);
      -- sent out, from dispatch. An order booked for a later day is not late yet.
      'delay_started_at', case
        when p_delivered or j.is_pending_lead or j.is_deferred or d.id is null then null
        when j.dispatched_at is not null then j.dispatched_at
        when s.tag in ('new', 'verification', 'ready', 'on_hold') and j.is_at_customer_home
             and (j.requested_on is null or j.requested_on <= (select today from day_start))
          then greatest(j.stage_changed_at,
                        coalesce(j.requested_on::timestamp at time zone (select tz from day_start), '-infinity'::timestamptz))
      end,
      'delay_limit_minutes', case
        when p_delivered or j.is_pending_lead or j.is_deferred or d.id is null then null
        when j.dispatched_at is not null then d.complete_within_minutes
        when s.tag in ('new', 'verification', 'ready', 'on_hold') and j.is_at_customer_home
             and (j.requested_on is null or j.requested_on <= (select today from day_start))
          then d.dispatch_within_minutes
      end
    ),
    case when p_delivered then null else j.is_pending_lead end,
    case when p_delivered then j.completed_at end,
    j.created_at, j.job_number
  from public.jobs j
  left join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id
  left join public.delay_alert_settings d on d.tenant_id = j.tenant_id and d.workspace_id = j.workspace_id
  left join public.customers c on c.tenant_id = j.tenant_id and c.id = j.customer_id
  left join public.customer_people p on p.tenant_id = j.tenant_id and p.id = j.person_id
  left join lateral (
    select sp.id, sp.full_name
    from public.job_assignments a join dir sp on sp.id = a.staff_id
    where a.tenant_id = j.tenant_id and a.job_id = j.id and a.removed_at is null
      and a.assignment_role = 'assigned' limit 1
  ) asg on true
  where j.tenant_id = (select app.current_tenant_id()) and j.workspace_id = any (p_workspace_ids)
    and (p_branch_id is null or j.branch_id = p_branch_id)
    and j.cancelled_at is null
    and case when p_delivered
             then j.completed_at >= (select t from day_start)
             else j.completed_at is null end
  order by case when p_delivered then null else j.is_pending_lead end desc nulls last,
           case when p_delivered then j.completed_at end desc nulls last,
           j.created_at, j.job_number
  limit case when p_delivered then 200 else null end
$function$;

create or replace function app.board_jobs(p_workspace_id uuid, p_branch_id uuid, p_delivered boolean)
returns jsonb
language sql stable
set search_path to ''
as $function$
  select coalesce(jsonb_agg(r.card order by r.lead_first desc nulls last, r.done_at desc nulls last,
                            r.created_at, r.job_number), '[]'::jsonb)
  from app.board_rows(array[p_workspace_id], p_branch_id, p_delivered) r
$function$;

revoke all on function app.board_rows(uuid[], uuid, boolean) from public, anon;
grant execute on function app.board_rows(uuid[], uuid, boolean) to authenticated, service_role;

-- What Home shows beside the Today board: the open orders and waiting leads per workspace, how many
-- orders came in on each of the last eight days, the reasons to cancel with, the locations the
-- person may see once one is picked (the page lists their own among them), and the Owner's set-up.
-- p_is_refresh: the page is open already, so only today is counted again and the last three stay away.
create function public.home_page(p_branch_id uuid default null, p_is_refresh boolean default false)
returns jsonb
language plpgsql stable
set search_path to ''
as $function$
declare
  v_tenant     uuid := app.current_tenant_id();
  v_mine       uuid[];
  v_open       uuid[];
  v_places     uuid[];
  v_today      date;
  v_tz         text;
  v_cancel_at  time;
  v_country    text;
  v_days       integer := case when p_is_refresh then 1 else 8 end;
  v_workspaces jsonb;
  v_counts     jsonb;
begin
  if v_tenant is null or app.current_staff_id() is null then
    return null;
  end if;
  select coalesce(s.time_zone, 'Asia/Kolkata'), s.pending_auto_cancel_at, s.phone_country_code
  into v_tz, v_cancel_at, v_country
  from public.tenant_settings s where s.tenant_id = v_tenant;
  v_tz := coalesce(v_tz, 'Asia/Kolkata');
  v_today := (now() at time zone v_tz)::date;

  if app.has_permission('jobs.view_queue') then
    -- The workspaces switched on where the person works, as the workspace home lists them.
    v_mine := app.visible_branch_ids_for('jobs');
    v_open := array(
      select w.id from public.workspaces w
      where w.tenant_id = v_tenant and w.is_active
        and exists (select 1 from public.branch_workspaces l
                    where l.tenant_id = v_tenant and l.workspace_id = w.id and l.is_enabled
                      and l.branch_id = any (v_mine) and (p_branch_id is null or l.branch_id = p_branch_id))
      order by w.sort_order, w.display_name
      limit 12);
    with cards as materialized (
      select r.workspace_id, jsonb_agg(r.card order by r.lead_first desc nulls last, r.created_at, r.job_number) as jobs
      from app.board_rows(v_open, p_branch_id, false) r
      group by r.workspace_id)
    select coalesce(jsonb_agg(jsonb_build_object(
             'id', w.id, 'name', w.display_name,
             'stages', coalesce((
               select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name))
               from public.workspace_stages s
               where s.tenant_id = v_tenant and s.workspace_id = w.id
                 and not s.is_hidden and s.tag not in ('completed', 'cancelled')), '[]'::jsonb),
             'jobs', coalesce(c.jobs, '[]'::jsonb)) order by o.place), '[]'::jsonb)
    into v_workspaces
    from unnest(v_open) with ordinality o(id, place)
    join public.workspaces w on w.tenant_id = v_tenant and w.id = o.id
    left join cards c on c.workspace_id = w.id;

    -- Orders of the locations on the Today board: the one asked for, else all the person's own. First
    -- entries that became orders: a lead that still waits and a cancelled order do not count.
    -- The row rule of the locations decides which ones, as it does for the board.
    v_places := array(select b.id from public.branches b
                      where b.tenant_id = v_tenant and (p_branch_id is null or b.id = p_branch_id));
    if cardinality(v_places) > 0 then
      select jsonb_agg(jsonb_build_object('day', d.day, 'count', coalesce(c.n, 0)) order by d.day)
      into v_counts
      from (select v_today - i as day from generate_series(0, v_days - 1) i) d
      left join (select (j.created_at at time zone v_tz)::date as day, count(*) as n
                 from public.jobs j
                 where j.tenant_id = v_tenant and j.branch_id = any (v_places)
                   and not j.is_pending_lead and j.cancelled_at is null
                   and j.created_at >= (v_today - (v_days - 1))::timestamp at time zone v_tz
                   and j.created_at < (v_today + 1)::timestamp at time zone v_tz
                 group by 1) c on c.day = d.day;
    end if;
  end if;

  return jsonb_build_object(
    'auto_cancel_at', coalesce(v_cancel_at, '03:00'::time),
    'country_code', coalesce(v_country, '+91'),
    'workspaces', v_workspaces,
    'order_days', v_counts,
    'cancel_categories', case when not p_is_refresh and app.has_permission('jobs.cancel') then coalesce((
      select jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'is_text_required', c.is_text_required,
                                          'is_active', c.is_active, 'sort_order', c.sort_order)
                       order by c.sort_order, c.name)
      from public.job_cancel_categories c where c.tenant_id = v_tenant), '[]'::jsonb) end,
    'locations', case when not p_is_refresh and p_branch_id is not null then coalesce((
      select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by b.name)
      from public.branches b
      where b.tenant_id = v_tenant and b.is_active), '[]'::jsonb) end,
    'setup', case when not p_is_refresh and app.is_owner() then (
      select jsonb_build_object('done_steps', s.done_steps, 'skipped_steps', s.skipped_steps, 'finished_at', s.finished_at)
      from public.tenant_setup s where s.tenant_id = v_tenant) end);
end;
$function$;

revoke all on function public.home_page(uuid, boolean) from public, anon;
grant execute on function public.home_page(uuid, boolean) to authenticated;
