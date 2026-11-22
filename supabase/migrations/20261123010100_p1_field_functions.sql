-- P1 field 2/3: field work, dispatch, location and the tracking page (Phase 1 section 8).
-- Tier C (permissions; compliance data: location; public page; Ibrahim's completion rule DL-012).
--
-- Shape:
--   * Reads for screens (field_home, field_job, field_dispatch_options) are security definer and
--     check, themselves, that the caller is on the job's team (field) or may dispatch in the
--     job's branch. They return only the fields each screen needs. The customer's mobile reaches
--     field staff only when the company's "Show driver details to customer and customer number to
--     driver" switch is on (Phase 1 section 3.2).
--   * Every change goes through ONE server-only entry, public.field_action(session, address,
--     action, payload): it acts as the caller's live HomeDesk session, records the verified visitor
--     address for the activity log, then runs the action (PR 5 pattern, review rule V1). The
--     actions reuse the jobs module's reviewed functions (set_job_dispatch, move_job_stage,
--     update_job_request) so the stage rules and the completion rule exist in one place.
--   * The tracking page is served by public.tracking_page(code), server-only: it looks up the hash
--     of the code and returns only what Phase 1 section 8.3 allows.

-- ---------------------------------------------------------------------------
-- Small shared pieces
-- ---------------------------------------------------------------------------

-- The person whose phone is tracked for a job: the company driver, else the assigned staff.
-- External drivers have no login and are never tracked.
create or replace function app.field_tracked_staff(p_job public.jobs) returns uuid
language sql stable security definer
set search_path = ''
as $$
  select case when p_job.external_driver_id is not null then null
              else coalesce(p_job.driver_staff_id,
                            (select a.staff_id from public.job_assignments a
                             where a.tenant_id = p_job.tenant_id and a.job_id = p_job.id
                               and a.assignment_role = 'assigned' and a.removed_at is null))
         end
$$;

create or replace function app.field_stage_tag(p_job public.jobs) returns text
language sql stable security definer
set search_path = ''
as $$
  select s.tag from public.workspace_stages s where s.tenant_id = p_job.tenant_id and s.id = p_job.stage_id
$$;

-- Is the job's tracking link allowed to exist now (Phase 1 section 8.3)? Company staff or company
-- driver only (never an external driver); the job is open; and either the person is on the way to
-- this order now (In progress: "Start job" / "Deliver this order"), or the order was dispatched on
-- its own (Dispatched and not part of a multi-workspace trip, never a general run dispatch).
create or replace function app.field_link_allowed(p_job public.jobs) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce(p_job.completed_at is null and p_job.cancelled_at is null and not p_job.is_pending_lead
     and p_job.cancel_requested_at is null
     and app.field_tracked_staff(p_job) is not null
     and (app.field_stage_tag(p_job) = 'in_progress'
          or (app.field_stage_tag(p_job) = 'dispatched' and p_job.trip_id is null)), false)
$$;

-- Is the caller on the job's team (assigned, accompanying or its driver)?
create or replace function app.field_on_team(p_job public.jobs) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce(app.current_staff_id() is not null
     and (p_job.driver_staff_id is not distinct from app.current_staff_id()
          or exists (select 1 from public.job_assignments a
                     where a.tenant_id = p_job.tenant_id and a.job_id = p_job.id
                       and a.staff_id = app.current_staff_id() and a.removed_at is null)), false)
$$;

-- May the caller dispatch this job (jobs.dispatch in a branch they can see)?
create or replace function app.field_can_dispatch(p_job public.jobs) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce(app.has_permission('jobs.dispatch') and app.can_see_branch(p_job.branch_id), false)
$$;

-- Would the jobs module let the caller complete this job (same rule as move_job_stage, DL-012)?
create or replace function app.field_can_complete(p_job public.jobs) returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_only_assigned boolean;
begin
  select ts.is_completion_assigned_only into v_only_assigned from public.tenant_settings ts where ts.tenant_id = p_job.tenant_id;
  if v_only_assigned then
    return app.is_assigned_to_job(p_job.id);
  end if;
  return app.is_assigned_to_job(p_job.id)
      or app.permission_scope('jobs.move_stage') is not distinct from 'full'
      or app.permission_scope('money.record_payment') is not distinct from 'full';
end;
$$;

-- Counts one map load for a company today (tenant time zone).
create or replace function app.field_count_map(p_tenant_id uuid, p_kind text) returns void
language sql security definer
set search_path = ''
as $$
  insert into public.map_usage (tenant_id, used_on, kind, loads)
  values (p_tenant_id, coalesce(app.tenant_today(p_tenant_id), current_date), p_kind, 1)
  on conflict (tenant_id, used_on, kind) do update set loads = public.map_usage.loads + 1
$$;

-- Straight-line distance in km between two points (Phase 1 section 8.2 "Distance", 8.4 incentives).
create or replace function app.field_distance_km(p_lat1 numeric, p_lng1 numeric, p_lat2 numeric, p_lng2 numeric)
returns numeric
language sql immutable
set search_path = ''
as $$
  select case when p_lat1 is null or p_lng1 is null or p_lat2 is null or p_lng2 is null then null
    else round((2 * 6371.0088 * asin(sqrt(
      power(sin(radians((p_lat2 - p_lat1)::float8) / 2), 2)
      + cos(radians(p_lat1::float8)) * cos(radians(p_lat2::float8)) * power(sin(radians((p_lng2 - p_lng1)::float8) / 2), 2)
    )))::numeric, 1) end
$$;

-- ---------------------------------------------------------------------------
-- Reads for the field screens
-- ---------------------------------------------------------------------------

-- Field staff home (Phase 1 section 8.1; Ibrahim: current and upcoming services and the route).
-- Every open job the caller is on the team of, the one in progress first, then by requested day
-- and dispatch time; plus today's completed jobs. Ibrahim's requirement wins over "dispatched to
-- me": jobs assigned but not yet dispatched also show, marked by their stage (DL-080).
create or replace function public.field_home() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_me     uuid := app.current_staff_id();
  v_tz     text;
begin
  if v_tenant is null or v_me is null then
    perform app.jobs_fail('not_signed_in', 'Sign in first.', '42501');
  end if;
  select ts.time_zone into v_tz from public.tenant_settings ts where ts.tenant_id = v_tenant;
  return jsonb_build_object(
    'server_time', now(),
    'upcoming', coalesce((
      select jsonb_agg(x.card order by x.rank, x.requested_on, x.dispatched_at nulls last, x.created_at)
      from (
        select case s.tag when 'in_progress' then 0 when 'dispatched' then 1 when 'on_hold' then 2 else 3 end as rank,
               j.requested_on, j.dispatched_at, j.created_at,
               jsonb_build_object(
                 'id', j.id, 'job_number', j.job_number, 'workspace', w.display_name, 'workspace_type', w.workspace_type,
                 'stage_name', s.name, 'stage_tag', s.tag, 'stage_colour', s.colour,
                 'requested_on', j.requested_on, 'requested_window', j.requested_window,
                 'needs_text', left(j.needs_text, 140), 'customer_name', c.name,
                 'address_text', a.address_text, 'landmark', a.landmark,
                 'latitude', a.latitude, 'longitude', a.longitude,
                 'trip_id', j.trip_id, 'is_dispatched', j.dispatched_at is not null,
                 'entered_at', j.created_at, 'stage_changed_at', j.stage_changed_at) as card
        from public.jobs j
        join public.workspaces w on w.tenant_id = j.tenant_id and w.id = j.workspace_id
        join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id
        join public.customers c on c.tenant_id = j.tenant_id and c.id = j.customer_id
        left join public.customer_addresses a on a.tenant_id = j.tenant_id and a.id = j.address_id and a.erased_at is null
        where j.tenant_id = v_tenant and j.completed_at is null and j.cancelled_at is null and not j.is_pending_lead
          and (j.driver_staff_id = v_me
               or exists (select 1 from public.job_assignments x
                          where x.tenant_id = j.tenant_id and x.job_id = j.id and x.staff_id = v_me and x.removed_at is null))
        limit 200
      ) x), '[]'::jsonb),
    'completed_today', coalesce((
      select jsonb_agg(jsonb_build_object('id', j.id, 'job_number', j.job_number, 'workspace', w.display_name,
                                          'customer_name', c.name, 'completed_at', j.completed_at)
                       order by j.completed_at desc)
      from public.jobs j
      join public.workspaces w on w.tenant_id = j.tenant_id and w.id = j.workspace_id
      join public.customers c on c.tenant_id = j.tenant_id and c.id = j.customer_id
      where j.tenant_id = v_tenant and j.completed_at is not null
        and (j.completed_at at time zone v_tz)::date = (now() at time zone v_tz)::date
        and (j.driver_staff_id = v_me or j.completed_by = v_me
             or exists (select 1 from public.job_assignments x
                        where x.tenant_id = j.tenant_id and x.job_id = j.id and x.staff_id = v_me and x.removed_at is null))), '[]'::jsonb)
  );
end;
$$;

-- One job for the field job view (Phase 1 section 8.1), only for people on its team.
create or replace function public.field_job(p_job_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_job     public.jobs;
  v_tag     text;
  v_sharing boolean;
  v_next    public.workspace_stages;
begin
  if app.current_staff_id() is null then
    perform app.jobs_fail('not_signed_in', 'Sign in first.', '42501');
  end if;
  select * into v_job from public.jobs j where j.id = p_job_id and j.tenant_id = app.current_tenant_id();
  if v_job.id is null or not app.field_on_team(v_job) then
    perform app.jobs_fail('not_found', 'Job not found.', 'P0002');
  end if;
  v_tag := app.field_stage_tag(v_job);
  select ts.is_contact_sharing_on into v_sharing from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id;
  -- "Start job" / "Deliver this order" goes to the workspace's In progress stage, if it has one.
  select * into v_next from public.workspace_stages s
  where s.tenant_id = v_job.tenant_id and s.workspace_id = v_job.workspace_id and s.tag = 'in_progress' and not s.is_hidden;

  return jsonb_build_object(
    'id', v_job.id, 'job_number', v_job.job_number,
    'workspace', (select jsonb_build_object('name', w.display_name, 'type', w.workspace_type, 'proof_of_delivery', w.proof_of_delivery)
                  from public.workspaces w where w.tenant_id = v_job.tenant_id and w.id = v_job.workspace_id),
    'branch', (select jsonb_build_object('trade_name', b.trade_name, 'phone', b.phone)
               from public.branches b where b.tenant_id = v_job.tenant_id and b.id = v_job.branch_id),
    'stage', (select jsonb_build_object('name', s.name, 'tag', s.tag, 'colour', s.colour)
              from public.workspace_stages s where s.tenant_id = v_job.tenant_id and s.id = v_job.stage_id),
    'is_open', v_job.completed_at is null and v_job.cancelled_at is null,
    'completed_at', v_job.completed_at, 'cancelled_at', v_job.cancelled_at,
    'cancel_requested', v_job.cancel_requested_at is not null,
    'requested_on', v_job.requested_on, 'requested_window', v_job.requested_window,
    'needs_text', v_job.needs_text, 'proof_note', v_job.proof_note,
    'entered_at', v_job.created_at, 'stage_changed_at', v_job.stage_changed_at, 'started_at', v_job.started_at,
    'customer', (select jsonb_build_object('name', c.name,
                                           'mobile', case when v_sharing then c.mobile end)
                 from public.customers c where c.tenant_id = v_job.tenant_id and c.id = v_job.customer_id),
    'contact_sharing', v_sharing,
    'address', (select jsonb_build_object('address_text', a.address_text, 'landmark', a.landmark, 'pin_code', a.pin_code,
                                          'map_link', a.map_link, 'latitude', a.latitude, 'longitude', a.longitude)
                from public.customer_addresses a where a.tenant_id = v_job.tenant_id and a.id = v_job.address_id and a.erased_at is null),
    'is_at_customer_home', v_job.is_at_customer_home,
    'external_driver', v_job.external_driver_id is not null,
    'files', coalesce((select jsonb_agg(jsonb_build_object('id', f.id, 'purpose', f.purpose, 'storage_path', f.storage_path,
                                                           'mime_type', f.mime_type) order by f.created_at)
                       from public.attachments f where f.tenant_id = v_job.tenant_id and f.job_id = v_job.id
                         and f.purpose in ('job_photo', 'proof_of_delivery') and f.deleted_at is null and f.erased_at is null), '[]'::jsonb),
    'team', coalesce((select jsonb_agg(jsonb_build_object('name', sp.full_name, 'role', a.assignment_role, 'is_lead_worker', a.is_lead_worker)
                                       order by a.assignment_role, sp.full_name)
                      from public.job_assignments a join public.staff_profiles sp on sp.tenant_id = a.tenant_id and sp.id = a.staff_id
                      where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.removed_at is null), '[]'::jsonb),
    'can', jsonb_build_object(
      'start', coalesce(v_job.completed_at is null and v_job.cancelled_at is null and v_job.cancel_requested_at is null
               and v_next.id is not null and v_tag is distinct from 'in_progress' and v_tag is distinct from 'verification'
               and (select s.sort_order from public.workspace_stages s where s.tenant_id = v_job.tenant_id and s.id = v_job.stage_id) < v_next.sort_order
               and app.is_assigned_to_job(v_job.id), false),
      'complete', coalesce(v_job.completed_at is null and v_job.cancelled_at is null and v_job.cancel_requested_at is null
                  and v_tag is distinct from 'verification' and app.field_can_complete(v_job), false),
      'add_proof', coalesce(v_job.cancelled_at is null and (app.is_assigned_to_job(v_job.id) or app.is_owner() or app.manages_branch(v_job.branch_id)), false),
      'send_link', coalesce(v_sharing and app.field_link_allowed(v_job), false),
      'record_location', coalesce(v_tag = 'in_progress' and v_job.completed_at is null and v_job.cancelled_at is null
                         and app.field_tracked_staff(v_job) = app.current_staff_id(), false)),
    'completion_blockers', to_jsonb(app.job_completion_blockers(v_job.id)),
    'trip_count', (select count(*) from public.jobs t where t.tenant_id = v_job.tenant_id and v_job.trip_id is not null
                   and t.trip_id = v_job.trip_id)
  );
end;
$$;

-- What the dispatch panel offers for one job (Phase 1 section 8.2): branch staff, drivers,
-- transport, vehicles (with any clash), external drivers, the current choice and the distance.
create or replace function public.field_dispatch_options(p_job_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_job    public.jobs;
  v_branch public.branches;
  v_addr   public.customer_addresses;
begin
  if app.current_staff_id() is null then
    perform app.jobs_fail('not_signed_in', 'Sign in first.', '42501');
  end if;
  select * into v_job from public.jobs j where j.id = p_job_id and j.tenant_id = app.current_tenant_id();
  if v_job.id is null or not app.can_see_job(v_job.branch_id, v_job.id) then
    perform app.jobs_fail('not_found', 'Job not found.', 'P0002');
  end if;
  if not app.field_can_dispatch(v_job) then
    perform app.jobs_fail('not_allowed', 'You cannot dispatch jobs.', '42501');
  end if;
  select * into v_branch from public.branches b where b.tenant_id = v_job.tenant_id and b.id = v_job.branch_id;
  select * into v_addr from public.customer_addresses a where a.tenant_id = v_job.tenant_id and a.id = v_job.address_id and a.erased_at is null;

  return jsonb_build_object(
    'job', jsonb_build_object('id', v_job.id, 'job_number', v_job.job_number, 'trip_id', v_job.trip_id,
                              'stage_tag', app.field_stage_tag(v_job),
                              'is_open', v_job.completed_at is null and v_job.cancelled_at is null and not v_job.is_pending_lead,
                              'transport_option_id', v_job.transport_option_id, 'vehicle_id', v_job.vehicle_id,
                              'driver_staff_id', v_job.driver_staff_id, 'external_driver_id', v_job.external_driver_id,
                              'dispatched_at', v_job.dispatched_at),
    'workspace', (select jsonb_build_object('name', w.display_name, 'type', w.workspace_type,
                                            'is_team_allowed', w.is_team_allowed, 'is_lead_worker_used', w.is_lead_worker_used,
                                            'has_dispatched_stage', exists (select 1 from public.workspace_stages s
                                                                            where s.tenant_id = w.tenant_id and s.workspace_id = w.id
                                                                              and s.tag = 'dispatched' and not s.is_hidden))
                  from public.workspaces w where w.tenant_id = v_job.tenant_id and w.id = v_job.workspace_id),
    'team', coalesce((select jsonb_agg(jsonb_build_object('staff_id', a.staff_id, 'role', a.assignment_role, 'is_lead_worker', a.is_lead_worker))
                      from public.job_assignments a where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.removed_at is null), '[]'::jsonb),
    'staff', coalesce((select jsonb_agg(jsonb_build_object('id', sp.id, 'name', sp.full_name, 'is_driver', r.is_driver) order by sp.full_name)
                       from public.staff_profiles sp
                       join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id
                       join public.staff_branches sb on sb.tenant_id = sp.tenant_id and sb.staff_id = sp.id
                       where sp.tenant_id = v_job.tenant_id and sp.status = 'active'
                         and sb.branch_id = v_job.branch_id and sb.is_active), '[]'::jsonb),
    'drivers', coalesce((select jsonb_agg(jsonb_build_object('id', sp.id, 'name', sp.full_name) order by sp.full_name)
                         from public.staff_profiles sp join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id
                         where sp.tenant_id = v_job.tenant_id and sp.status = 'active' and r.is_driver), '[]'::jsonb),
    'transport', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'needs_driver', t.needs_driver,
                                                               'is_external', t.is_external) order by t.sort_order, t.name)
                           from public.transport_options t where t.tenant_id = v_job.tenant_id and t.is_active), '[]'::jsonb),
    'vehicles', coalesce((select jsonb_agg(jsonb_build_object(
                                  'id', v.id, 'name', v.name, 'vehicle_number', v.vehicle_number,
                                  'out_on_job', (select o.job_number from public.jobs o
                                                 join public.workspace_stages os on os.tenant_id = o.tenant_id and os.id = o.stage_id
                                                 where o.tenant_id = v.tenant_id and o.vehicle_id = v.id and o.id <> v_job.id
                                                   and (v_job.trip_id is null or o.trip_id is distinct from v_job.trip_id)
                                                   and o.completed_at is null and o.cancelled_at is null
                                                   and os.tag in ('dispatched', 'in_progress')
                                                 order by o.dispatched_at limit 1)) order by v.name)
                          from public.vehicles v
                          where v.tenant_id = v_job.tenant_id and v.is_active
                            and (not exists (select 1 from public.vehicle_branches vb where vb.tenant_id = v.tenant_id and vb.vehicle_id = v.id)
                                 or exists (select 1 from public.vehicle_branches vb where vb.tenant_id = v.tenant_id and vb.vehicle_id = v.id
                                            and vb.branch_id = v_job.branch_id and vb.is_enabled))), '[]'::jsonb),
    'external_drivers', coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name, 'vehicle_number', d.vehicle_number) order by d.name)
                                  from public.external_drivers d
                                  where d.tenant_id = v_job.tenant_id and d.is_active
                                    and (not exists (select 1 from public.external_driver_branches db where db.tenant_id = d.tenant_id and db.driver_id = d.id)
                                         or exists (select 1 from public.external_driver_branches db where db.tenant_id = d.tenant_id
                                                    and db.driver_id = d.id and db.branch_id = v_job.branch_id and db.is_enabled))), '[]'::jsonb),
    'distance_km', app.field_distance_km(v_branch.latitude, v_branch.longitude, v_addr.latitude, v_addr.longitude),
    'link', jsonb_build_object('allowed', app.field_link_allowed(v_job),
                               'live', exists (select 1 from public.tracking_links l where l.tenant_id = v_job.tenant_id
                                               and l.job_id = v_job.id and l.revoked_at is null)),
    'location', (select jsonb_build_object('latitude', p.latitude, 'longitude', p.longitude, 'recorded_at', p.recorded_at)
                 from public.location_points p where p.tenant_id = v_job.tenant_id and p.job_id = v_job.id and p.is_latest
                   and p.staff_id is not distinct from app.field_tracked_staff(v_job)),
    'destination', case when v_addr.latitude is not null
                        then jsonb_build_object('latitude', v_addr.latitude, 'longitude', v_addr.longitude) end
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Actions (called only through public.field_action below)
-- ---------------------------------------------------------------------------

-- Dispatch (Phase 1 section 8.2): checks the vehicle clash, logs an override with its reason and
-- tells the branch managers, saves the dispatch through the jobs module, and (when asked and the
-- workspace has a Dispatched stage ahead of the job) moves the job to Dispatched.
create or replace function app.field_dispatch(p_job_id uuid, p_dispatch jsonb, p_clash_reason text, p_move boolean)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_job     public.jobs;
  v_vehicle uuid := nullif(p_dispatch ->> 'vehicle_id', '')::uuid;
  v_clash   text;
  v_stage   public.workspace_stages;
  v_from    integer;
  v_reason  text := nullif(btrim(p_clash_reason), '');
begin
  v_job := app.jobs_load(p_job_id);
  if not app.field_can_dispatch(v_job) then
    perform app.jobs_fail('not_allowed', 'You cannot dispatch jobs.', '42501');
  end if;
  if v_vehicle is not null then
    select o.job_number into v_clash from public.jobs o
    join public.workspace_stages os on os.tenant_id = o.tenant_id and os.id = o.stage_id
    where o.tenant_id = v_job.tenant_id and o.vehicle_id = v_vehicle and o.id <> v_job.id
      and (v_job.trip_id is null or o.trip_id is distinct from v_job.trip_id)
      and o.completed_at is null and o.cancelled_at is null and os.tag in ('dispatched', 'in_progress')
    order by o.dispatched_at limit 1;
    if v_clash is not null and v_job.vehicle_id is distinct from v_vehicle then
      if v_reason is null then
        perform app.jobs_fail('vehicle_clash', 'This vehicle is already out on job ' || v_clash || '.');
      end if;
      if char_length(v_reason) > 300 then
        perform app.jobs_fail('reason_too_long', 'Keep the reason under 300 characters.');
      end if;
      perform app.log_activity(v_job.tenant_id, 'field.dispatch.vehicle_clash_overridden', 'jobs', v_job.id, v_job.branch_id,
                               null, jsonb_build_object('vehicle_id', v_vehicle, 'out_on_job', v_clash, 'reason', v_reason));
      perform app.notify(v_job.tenant_id, bm.staff_id, 'field.vehicle_clash_overridden',
                         jsonb_build_object('job_number', v_job.job_number, 'other_job_number', v_clash),
                         'jobs', v_job.id, '/jobs/' || v_job.id)
      from (select distinct m.staff_id from public.branch_managers m join public.branches b
              on b.tenant_id = m.tenant_id and b.id = v_job.branch_id
            where m.tenant_id = v_job.tenant_id and m.is_active
              and (m.branch_id = b.id or m.branch_id = b.parent_branch_id)) bm
      where bm.staff_id is distinct from app.current_staff_id();
    end if;
  end if;

  perform public.set_job_dispatch(v_job.id, p_dispatch);

  if p_move then
    select * into v_stage from public.workspace_stages s
    where s.tenant_id = v_job.tenant_id and s.workspace_id = v_job.workspace_id and s.tag = 'dispatched' and not s.is_hidden;
    select s.sort_order into v_from from public.workspace_stages s where s.tenant_id = v_job.tenant_id and s.id = v_job.stage_id;
    if v_stage.id is not null and v_from < v_stage.sort_order then
      perform public.move_job_stage(v_job.id, v_stage.id, null);
    end if;
  end if;
  select * into v_job from public.jobs j where j.tenant_id = v_job.tenant_id and j.id = v_job.id;
  return jsonb_build_object('stage_tag', app.field_stage_tag(v_job), 'link_allowed', app.field_link_allowed(v_job));
end;
$$;

-- "Start job" (service) / "Deliver this order" (product): to the In progress stage. Only the
-- assigned staff (the jobs module checks that again). Location recording starts from here.
create or replace function app.field_start(p_job_id uuid) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_job   public.jobs;
  v_stage uuid;
begin
  v_job := app.jobs_load(p_job_id);
  if not app.field_on_team(v_job) then
    perform app.jobs_fail('not_found', 'Job not found.', 'P0002');
  end if;
  select s.id into v_stage from public.workspace_stages s
  where s.tenant_id = v_job.tenant_id and s.workspace_id = v_job.workspace_id and s.tag = 'in_progress' and not s.is_hidden;
  if v_stage is null then
    perform app.jobs_fail('no_start_stage', 'This workspace has no In progress stage.');
  end if;
  perform public.move_job_stage(v_job.id, v_stage, null);
  select * into v_job from public.jobs j where j.tenant_id = v_job.tenant_id and j.id = v_job.id;
  return jsonb_build_object('stage_tag', app.field_stage_tag(v_job), 'link_allowed', app.field_link_allowed(v_job));
end;
$$;

-- "Complete" from the phone: an optional proof note, then the Completed stage. The jobs module
-- applies the company's rule (assigned only, or any permitted user) and the completion blockers.
create or replace function app.field_complete(p_job_id uuid, p_proof_note text) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_job   public.jobs;
  v_stage uuid;
begin
  v_job := app.jobs_load(p_job_id);
  if not app.field_on_team(v_job) then
    perform app.jobs_fail('not_found', 'Job not found.', 'P0002');
  end if;
  if nullif(btrim(p_proof_note), '') is not null then
    if char_length(btrim(p_proof_note)) > 1000 then
      perform app.jobs_fail('note_too_long', 'Keep the note under 1000 characters.');
    end if;
    perform public.update_job_request(v_job.id, jsonb_build_object('proof_note', btrim(p_proof_note)));
  end if;
  v_stage := app.jobs_tag_stage(v_job.tenant_id, v_job.workspace_id, 'completed');
  perform public.move_job_stage(v_job.id, v_stage, null);
  return jsonb_build_object('stage_tag', 'completed');
end;
$$;

-- A location point from the tracked person's phone (Phase 1 section 8.4). Stored only for jobs
-- In progress (after "Start job", before Completed or Cancelled) where the caller is the tracked
-- person. One latest row per job, overwritten; a history row too only with the company setting
-- AND the person's consent. Points closer than 8 seconds apart are skipped. Returns how many jobs
-- the point was stored for (0 tells the phone to stop sending).
create or replace function app.field_record_location(p_lat numeric, p_lng numeric, p_accuracy integer, p_at timestamptz)
returns integer
language plpgsql security definer
set search_path = ''
as $$
declare
  v_me      uuid := app.current_staff_id();
  v_tenant  uuid := app.current_tenant_id();
  v_history boolean;
  v_at      timestamptz := p_at;
  v_job     public.jobs;
  v_count   integer := 0;
  v_last    timestamptz;
begin
  if v_me is null then
    perform app.jobs_fail('not_signed_in', 'Sign in first.', '42501');
  end if;
  if p_lat is null or p_lng is null or p_lat not between -90 and 90 or p_lng not between -180 and 180
     or (p_accuracy is not null and p_accuracy not between 0 and 100000) then
    perform app.jobs_fail('location_invalid', 'The location could not be read.');
  end if;
  -- The phone's clock is not trusted beyond a small window.
  if v_at is null or v_at > now() + interval '1 minute' or v_at < now() - interval '2 minutes' then
    v_at := now();
  end if;
  select ts.is_location_history_kept and sp.has_location_history_consent into v_history
  from public.tenant_settings ts join public.staff_profiles sp on sp.tenant_id = ts.tenant_id and sp.id = v_me
  where ts.tenant_id = v_tenant;

  for v_job in
    select j.* from public.jobs j
    join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id and s.tag = 'in_progress'
    where j.tenant_id = v_tenant and j.completed_at is null and j.cancelled_at is null and j.started_at is not null
      and (j.driver_staff_id = v_me
           or (j.driver_staff_id is null and j.external_driver_id is null
               and exists (select 1 from public.job_assignments a where a.tenant_id = j.tenant_id and a.job_id = j.id
                           and a.staff_id = v_me and a.assignment_role = 'assigned' and a.removed_at is null)))
    for update of j
  loop
    select p.recorded_at into v_last from public.location_points p
    where p.tenant_id = v_job.tenant_id and p.job_id = v_job.id and p.is_latest;
    if v_last is not null and v_at < v_last + interval '8 seconds' then
      continue;
    end if;
    if coalesce(v_history, false) then
      insert into public.location_points (tenant_id, job_id, branch_id, staff_id, is_latest, latitude, longitude, accuracy_m, recorded_at)
      values (v_job.tenant_id, v_job.id, v_job.branch_id, v_me, false, round(p_lat, 6), round(p_lng, 6), p_accuracy, v_at);
    end if;
    insert into public.location_points (tenant_id, job_id, branch_id, staff_id, is_latest, latitude, longitude, accuracy_m, recorded_at)
    values (v_job.tenant_id, v_job.id, v_job.branch_id, v_me, true, round(p_lat, 6), round(p_lng, 6), p_accuracy, v_at)
    on conflict (tenant_id, job_id) where is_latest do update
      set staff_id = excluded.staff_id, latitude = excluded.latitude, longitude = excluded.longitude,
          accuracy_m = excluded.accuracy_m, recorded_at = excluded.recorded_at;
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

-- A new tracking link for one order (Phase 1 section 8.3). The dispatcher, or someone on the
-- job's team when the company shares the customer's number with field staff. A newer link
-- replaces the older one. Returns the code once (it is never stored) and the "Dispatched with
-- tracking link" message with every placeholder filled except {tracking link}.
create or replace function app.field_issue_tracking_link(p_job_id uuid) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_job      public.jobs;
  v_sharing  boolean;
  v_token    text;
  v_customer public.customers;
  v_branch   public.branches;
  v_template text;
  v_staff    text;
  v_cc       text;
begin
  v_job := app.jobs_load(p_job_id);
  select ts.is_contact_sharing_on into v_sharing from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id;
  if not (app.field_can_dispatch(v_job) or (app.field_on_team(v_job) and v_sharing)) then
    perform app.jobs_fail('not_allowed', 'You cannot send the tracking link for this job.', '42501');
  end if;
  if v_job.external_driver_id is not null then
    perform app.jobs_fail('external_driver', 'Orders with an external driver have no tracking link.');
  end if;
  if not app.field_link_allowed(v_job) then
    perform app.jobs_fail('link_not_ready', 'The link is ready once this order is dispatched on its own or started.');
  end if;

  update public.tracking_links set revoked_at = now(), revoked_by = app.current_staff_id()
  where tenant_id = v_job.tenant_id and job_id = v_job.id and revoked_at is null;
  -- 24 random bytes: a 32-character link code (Phase 1 section 8.3 asks for at least 22).
  v_token := translate(encode(extensions.gen_random_bytes(24), 'base64'), '+/', '-_');
  insert into public.tracking_links (tenant_id, job_id, branch_id, token_hash)
  values (v_job.tenant_id, v_job.id, v_job.branch_id, extensions.digest(v_token, 'sha256'));

  select * into v_customer from public.customers c where c.tenant_id = v_job.tenant_id and c.id = v_job.customer_id;
  select * into v_branch from public.branches b where b.tenant_id = v_job.tenant_id and b.id = v_job.branch_id;
  select sp.full_name into v_staff from public.staff_profiles sp where sp.tenant_id = v_job.tenant_id and sp.id = app.field_tracked_staff(v_job);
  select t.message_text into v_template from public.message_templates t
  where t.tenant_id = v_job.tenant_id and t.workspace_id = v_job.workspace_id and t.when_used = 'dispatched_tracking' and t.is_active;
  v_cc := regexp_replace(app.tenant_phone_country_code(v_job.tenant_id), '[^0-9]', '', 'g');

  return jsonb_build_object(
    'token', v_token,
    'whatsapp_number', case when v_customer.mobile is not null then v_cc || v_customer.mobile end,
    'message', case when v_template is null then null else
      replace(replace(replace(replace(replace(replace(v_template,
        '{customer name}', coalesce(v_customer.name, '')),
        '{job number}', v_job.job_number),
        '{staff name}', coalesce(v_staff, '')),
        '{branch trade name}', v_branch.trade_name),
        '{branch phone}', v_branch.phone),
        '{workspace}', (select w.display_name from public.workspaces w where w.tenant_id = v_job.tenant_id and w.id = v_job.workspace_id))
    end);
end;
$$;

-- ---------------------------------------------------------------------------
-- The one server-only entry for field changes (PR 5 pattern): act as the caller's live session,
-- record the verified visitor address, run the action.
-- ---------------------------------------------------------------------------

create or replace function public.field_action(p_session_id uuid, p_ip inet, p_action text, p_payload jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_job uuid;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if app.current_staff_id() is null then
    raise exception 'Not signed in.' using errcode = '42501', hint = 'not_signed_in';
  end if;
  if p_action <> 'location' then
    begin
      v_job := (p_payload ->> 'job_id')::uuid;
    exception when others then
      v_job := null;
    end;
    if v_job is null then
      raise exception 'Unknown job.' using errcode = '22023', hint = 'value_invalid';
    end if;
  end if;
  case p_action
    when 'dispatch' then
      return app.field_dispatch(v_job, coalesce(p_payload -> 'dispatch', '{}'::jsonb),
                                p_payload ->> 'clash_reason', coalesce((p_payload ->> 'move')::boolean, true));
    when 'start' then
      return app.field_start(v_job);
    when 'complete' then
      return app.field_complete(v_job, p_payload ->> 'proof_note');
    when 'tracking_link' then
      return app.field_issue_tracking_link(v_job);
    when 'location' then
      return jsonb_build_object('stored', app.field_record_location(
        (p_payload ->> 'latitude')::numeric, (p_payload ->> 'longitude')::numeric,
        nullif(p_payload ->> 'accuracy_m', '')::numeric::integer, nullif(p_payload ->> 'recorded_at', '')::timestamptz));
    else
      raise exception 'Unknown action.' using errcode = '22023', hint = 'value_invalid';
  end case;
end;
$$;

-- ---------------------------------------------------------------------------
-- The public tracking page (Phase 1 section 8.3; Playbook 10.1 item 6)
-- ---------------------------------------------------------------------------

-- Unknown codes are counted per visitor address; 30 misses in 15 minutes block that address for
-- 15 minutes (codes are 192-bit random, so this only slows down noise and scanners).
create schema if not exists field_private;
revoke all on schema field_private from public, anon, authenticated;

create table field_private.tracking_misses (
  ip_address inet not null,
  missed_at  timestamptz not null default now()
);
create index tracking_misses_ip_idx on field_private.tracking_misses (ip_address, missed_at);
alter table field_private.tracking_misses enable row level security;
revoke all on field_private.tracking_misses from public, anon, authenticated;

-- Server-only. Returns only what the page may show:
--   state 'not_found'  : unknown, replaced or blocked code (nothing else);
--   state 'completed' / 'cancelled' : the branch trade name only;
--   state 'unavailable': the order is open but has no live tracking now (e.g. external driver);
--   state 'live'       : the person is on the way to THIS order: address, destination, latest point;
--   state 'waiting'    : dispatched, the person is finishing N other orders first (a count only).
-- Driver name, phone and vehicle number only when the company's contact-sharing switch is on.
create or replace function public.tracking_page(p_token text, p_ip inet default null, p_count_map boolean default false)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_link    public.tracking_links;
  v_job     public.jobs;
  v_branch  public.branches;
  v_addr    public.customer_addresses;
  v_tag     text;
  v_person  uuid;
  v_sharing boolean;
  v_point   public.location_points;
  v_others  integer;
  v_vehicle text;
  v_ip      inet := coalesce(p_ip, '0.0.0.0'::inet);
begin
  if (select count(*) from field_private.tracking_misses m
      where m.ip_address = v_ip and m.missed_at > now() - interval '15 minutes') >= 30 then
    return jsonb_build_object('state', 'not_found');
  end if;
  if p_token is null or p_token !~ '^[A-Za-z0-9_-]{22,64}$' then
    insert into field_private.tracking_misses (ip_address) values (v_ip);
    return jsonb_build_object('state', 'not_found');
  end if;
  select * into v_link from public.tracking_links l where l.token_hash = extensions.digest(p_token, 'sha256');
  if v_link.id is null or v_link.revoked_at is not null then
    insert into field_private.tracking_misses (ip_address) values (v_ip);
    return jsonb_build_object('state', 'not_found');
  end if;

  select * into v_job from public.jobs j where j.tenant_id = v_link.tenant_id and j.id = v_link.job_id;
  select * into v_branch from public.branches b where b.tenant_id = v_job.tenant_id and b.id = v_job.branch_id;
  if v_job.cancelled_at is not null then
    return jsonb_build_object('state', 'cancelled', 'branch', v_branch.trade_name);
  end if;
  if v_job.completed_at is not null then
    return jsonb_build_object('state', 'completed', 'branch', v_branch.trade_name);
  end if;
  v_person := app.field_tracked_staff(v_job);
  v_tag := app.field_stage_tag(v_job);
  if v_person is null or v_tag not in ('dispatched', 'in_progress') then
    return jsonb_build_object('state', 'unavailable', 'branch', v_branch.trade_name);
  end if;

  select ts.is_contact_sharing_on into v_sharing from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id;
  select * into v_addr from public.customer_addresses a where a.tenant_id = v_job.tenant_id and a.id = v_job.address_id and a.erased_at is null;

  if v_tag = 'in_progress' then
    select * into v_point from public.location_points p
    where p.tenant_id = v_job.tenant_id and p.job_id = v_job.id and p.is_latest and p.staff_id = v_person;
    if p_count_map then
      perform app.field_count_map(v_job.tenant_id, 'tracking_page');
    end if;
  else
    -- Other open orders the same person is on the way to right now: a count, never their details.
    select count(*) into v_others from public.jobs o
    join public.workspace_stages os on os.tenant_id = o.tenant_id and os.id = o.stage_id and os.tag = 'in_progress'
    where o.tenant_id = v_job.tenant_id and o.id <> v_job.id and o.completed_at is null and o.cancelled_at is null
      and app.field_tracked_staff(o) = v_person;
  end if;
  if v_sharing and v_job.vehicle_id is not null then
    select v.vehicle_number into v_vehicle from public.vehicles v where v.tenant_id = v_job.tenant_id and v.id = v_job.vehicle_id;
  end if;

  return jsonb_build_object(
    'state', case when v_tag = 'in_progress' then 'live' else 'waiting' end,
    'branch', v_branch.trade_name,
    'job_number', v_job.job_number,
    'address', case when v_addr.id is not null then concat_ws(', ', v_addr.address_text, v_addr.landmark) end,
    'destination', case when v_tag = 'in_progress' and v_addr.latitude is not null
                        then jsonb_build_object('latitude', v_addr.latitude, 'longitude', v_addr.longitude) end,
    'point', case when v_point.id is not null
                  then jsonb_build_object('latitude', v_point.latitude, 'longitude', v_point.longitude,
                                          'recorded_at', v_point.recorded_at) end,
    'others', coalesce(v_others, 0),
    'driver', case when v_sharing then
      (select jsonb_build_object('name', sp.full_name, 'phone', sp.mobile, 'vehicle_number', v_vehicle)
       from public.staff_profiles sp where sp.tenant_id = v_job.tenant_id and sp.id = v_person) end
  );
end;
$$;

-- A map shown on a staff screen (job sheet / dispatch map): one load counted for the caller's company.
create or replace function public.field_count_job_map() returns void
language plpgsql security definer
set search_path = ''
as $$
begin
  if app.current_tenant_id() is null then
    perform app.jobs_fail('not_signed_in', 'Sign in first.', '42501');
  end if;
  perform app.field_count_map(app.current_tenant_id(), 'job_map');
end;
$$;

-- ---------------------------------------------------------------------------
-- Rights. Lock everything down, then grant back exactly what each caller uses.
-- ---------------------------------------------------------------------------

revoke execute on function
  app.field_tracked_staff(public.jobs), app.field_stage_tag(public.jobs), app.field_link_allowed(public.jobs),
  app.field_on_team(public.jobs), app.field_can_dispatch(public.jobs), app.field_can_complete(public.jobs),
  app.field_count_map(uuid, text), app.field_distance_km(numeric, numeric, numeric, numeric),
  app.field_dispatch(uuid, jsonb, text, boolean), app.field_start(uuid), app.field_complete(uuid, text),
  app.field_record_location(numeric, numeric, integer, timestamptz), app.field_issue_tracking_link(uuid)
from public, anon, authenticated;
grant execute on function
  app.field_tracked_staff(public.jobs), app.field_stage_tag(public.jobs), app.field_link_allowed(public.jobs),
  app.field_on_team(public.jobs), app.field_can_dispatch(public.jobs), app.field_can_complete(public.jobs),
  app.field_count_map(uuid, text), app.field_distance_km(numeric, numeric, numeric, numeric),
  app.field_dispatch(uuid, jsonb, text, boolean), app.field_start(uuid), app.field_complete(uuid, text),
  app.field_record_location(numeric, numeric, integer, timestamptz), app.field_issue_tracking_link(uuid)
to service_role;

-- Screen reads: signed-in staff.
revoke execute on function public.field_home(), public.field_job(uuid), public.field_dispatch_options(uuid),
  public.field_count_job_map()
from public, anon;
grant execute on function public.field_home(), public.field_job(uuid), public.field_dispatch_options(uuid),
  public.field_count_job_map()
to authenticated, service_role;

-- Server-only: changes and the public page.
revoke execute on function public.field_action(uuid, inet, text, jsonb), public.tracking_page(text, inet, boolean)
from public, anon, authenticated;
grant execute on function public.field_action(uuid, inet, text, jsonb), public.tracking_page(text, inet, boolean)
to service_role;

grant usage on schema field_private to service_role;
grant select, insert, delete on field_private.tracking_misses to service_role;
