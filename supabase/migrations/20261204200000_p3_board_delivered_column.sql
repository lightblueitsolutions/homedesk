-- Workspace board (Ibrahim, 1 Dec 2026): a Delivered column the Owner can switch off per workspace,
-- and the facts the new board needs on every card (who it is assigned to, and when a delay clock
-- started). Decisions DL-1950 to DL-1957, cards TC-P3M42-01 and 02.
--
-- 1. workspaces.is_delivered_column_on: on by default. Off only hides the column on the board; the
--    delivered orders stay as they are and remain in lists, search and reports.
-- 2. public.set_workspace_delivered_column: the Owner only; writes the activity log.
-- 3. workspace_board: same answer as before plus new keys. 'stages' and 'jobs' are unchanged (open
--    work only), so nothing that reads them changes. New keys: 'is_delivered_column_on', 'delivered'
--    (the Delivered column's stages), 'delivered_jobs' (today's delivered orders, newest first, at
--    most 200), 'me_staff_id'; each job also carries 'assigned_staff_id', 'delay_started_at' and
--    'delay_limit_minutes'.

alter table public.workspaces
  add column is_delivered_column_on boolean not null default true;
comment on column public.workspaces.is_delivered_column_on is
  'Shows the Delivered column on the workspace board (today''s delivered orders). Off only hides it.';

create or replace function public.set_workspace_delivered_column(p_workspace_id uuid, p_on boolean) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_old    boolean;
begin
  if v_tenant is null or not app.is_owner() then
    raise exception 'Only the Owner can change this.' using errcode = '42501', hint = 'not_allowed';
  end if;
  if p_on is null then
    raise exception 'Choose on or off.' using errcode = '22023', hint = 'value_invalid';
  end if;
  select w.is_delivered_column_on into v_old
  from public.workspaces w where w.tenant_id = v_tenant and w.id = p_workspace_id for update;
  if not found then
    raise exception 'Workspace not found.' using errcode = '42501', hint = 'not_allowed';
  end if;
  if v_old is distinct from p_on then
    update public.workspaces set is_delivered_column_on = p_on, updated_at = now()
    where tenant_id = v_tenant and id = p_workspace_id;
    perform app.log_activity(v_tenant, 'jobs.workspace.delivered_column', 'workspace', p_workspace_id, null,
                             jsonb_build_object('is_delivered_column_on', v_old),
                             jsonb_build_object('is_delivered_column_on', p_on));
  end if;
end;
$$;

revoke execute on function public.set_workspace_delivered_column(uuid, boolean) from public, anon;
grant execute on function public.set_workspace_delivered_column(uuid, boolean) to authenticated, service_role;

-- The cards of one board read: open work (p_delivered false) or today's delivered orders (true).
-- security invoker, so the person's own access rules decide which orders they see.
create or replace function app.board_jobs(p_workspace_id uuid, p_branch_id uuid, p_delivered boolean) returns jsonb
language sql stable
security invoker
set search_path = ''
as $$
  with dir as materialized (select d.id, d.full_name from public.staff_directory() d),
  day_start as (
    select date_trunc('day', now() at time zone ts.time_zone) at time zone ts.time_zone as t,
           (now() at time zone ts.time_zone)::date as today, ts.time_zone as tz
    from public.tenant_settings ts where ts.tenant_id = (select app.current_tenant_id())
  )
  select coalesce(jsonb_agg(x.o order by x.lead_first desc nulls last, x.done_at desc nulls last,
                            x.created_at, x.job_number), '[]'::jsonb) from (
    select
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
      ) as o,
      case when p_delivered then null else j.is_pending_lead end as lead_first,
      case when p_delivered then j.completed_at end as done_at,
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
    where j.tenant_id = (select app.current_tenant_id()) and j.workspace_id = p_workspace_id
      and (p_branch_id is null or j.branch_id = p_branch_id)
      and j.cancelled_at is null
      and case when p_delivered
               then j.completed_at >= (select t from day_start)
               else j.completed_at is null end
    order by case when p_delivered then null else j.is_pending_lead end desc nulls last,
             case when p_delivered then j.completed_at end desc nulls last,
             j.created_at, j.job_number
    limit case when p_delivered then 200 else null end
  ) x
$$;

revoke execute on function app.board_jobs(uuid, uuid, boolean) from public, anon;
grant execute on function app.board_jobs(uuid, uuid, boolean) to authenticated, service_role;

create or replace function public.workspace_board(p_workspace_id uuid, p_branch_id uuid default null) returns jsonb
language sql stable
security invoker
set search_path = ''
as $$
  select jsonb_build_object(
    'server_time', now(),
    'me_staff_id', (select app.current_staff_id()),
    'is_delivered_column_on', coalesce((
      select w.is_delivered_column_on from public.workspaces w
      where w.tenant_id = (select app.current_tenant_id()) and w.id = p_workspace_id), true),
    'stages', coalesce((
      select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'tag', s.tag, 'colour', s.colour) order by s.sort_order)
      from public.workspace_stages s
      where s.tenant_id = (select app.current_tenant_id()) and s.workspace_id = p_workspace_id
        and not s.is_hidden and s.tag not in ('completed', 'cancelled')), '[]'::jsonb),
    'delivered', coalesce((
      select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'tag', s.tag, 'colour', s.colour) order by s.sort_order)
      from public.workspace_stages s
      where s.tenant_id = (select app.current_tenant_id()) and s.workspace_id = p_workspace_id
        and not s.is_hidden and s.tag = 'completed'), '[]'::jsonb),
    'jobs', app.board_jobs(p_workspace_id, p_branch_id, false),
    'delivered_jobs', case
      when coalesce((select w.is_delivered_column_on from public.workspaces w
                     where w.tenant_id = (select app.current_tenant_id()) and w.id = p_workspace_id), true)
      then app.board_jobs(p_workspace_id, p_branch_id, true)
      else '[]'::jsonb end,
    'completed_today', (
      select count(*) from public.jobs j
      where j.tenant_id = (select app.current_tenant_id()) and j.workspace_id = p_workspace_id
        and (p_branch_id is null or j.branch_id = p_branch_id)
        and j.completed_at >= (select date_trunc('day', now() at time zone ts.time_zone) at time zone ts.time_zone
                               from public.tenant_settings ts where ts.tenant_id = (select app.current_tenant_id())))
  )
$$;


-- Only the Owner changes the Delivered switch, whichever door is used (review B2): a person with
-- "Manage settings" can update other workspace columns, but not this one.
create or replace function app.tg_workspaces_delivered_owner() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.is_delivered_column_on is distinct from old.is_delivered_column_on
     and app.is_untrusted() and not app.is_super_admin() and not app.is_owner() then
    raise exception 'Only the Owner can change the Delivered column.' using errcode = '42501', hint = 'not_allowed';
  end if;
  return new;
end;
$$;

create trigger workspaces_delivered_owner before update of is_delivered_column_on on public.workspaces
  for each row execute function app.tg_workspaces_delivered_owner();

revoke execute on function app.tg_workspaces_delivered_owner() from public, anon;
