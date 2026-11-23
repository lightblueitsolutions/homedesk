-- Field module: fixes from the independent review of PR 11 (22 Nov 2026). Tier C.
--  B1 One live order per tracked person: a point is stored only for the order the person started
--     last; the other orders' pages show "waiting"; an order In progress for more than 12 hours is
--     no longer live; links expire 12 hours after they are made; an old point is marked stale.
--  B2 Location reads use helpers worked out once per query (no per-row permission calls).
--  S1 The vehicle clash is checked on every dispatch path by a trigger on jobs, with the van row
--     locked, so the jobs door and two dispatchers at once cannot skip it.
--  S2 Dispatchers see only the latest point of open orders; history is for the person, the Owner
--     and the branch managers.
--  S3 Consent and the company switch change through the server entry; switching either off deletes
--     the kept history at once (logged as a count). Supersedes the withdrawal part of DL-083.
--  N1 No shared bucket for page visits without an address; IPv6 counted per /64.
--  N2 Job map loads counted at most once a minute per person.
--  N7 The dispatch panel offers only drivers who work in the job's branch.
--  N8 Every placeholder of the tracking message is filled.

-- ---------------------------------------------------------------------------
-- Links expire
-- ---------------------------------------------------------------------------
alter table public.tracking_links add column expires_at timestamptz;
update public.tracking_links set expires_at = created_at + interval '12 hours' where expires_at is null;
alter table public.tracking_links alter column expires_at set default now() + interval '12 hours';
alter table public.tracking_links alter column expires_at set not null;
comment on column public.tracking_links.expires_at is 'The link shows nothing after this moment (12 hours after it was made).';
grant select (expires_at) on public.tracking_links to authenticated;

-- ---------------------------------------------------------------------------
-- B1: the one order a person is on the way to now
-- ---------------------------------------------------------------------------

-- The open In progress order the person started last, where they are the tracked person (the
-- company driver, else the assigned staff when there is no driver). Null when there is none.
create or replace function app.field_current_job(p_tenant_id uuid, p_staff_id uuid) returns uuid
language sql stable security definer
set search_path = ''
as $$
  select j.id from public.jobs j
  join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id and s.tag = 'in_progress'
  where j.tenant_id = p_tenant_id and j.completed_at is null and j.cancelled_at is null and j.started_at is not null
    and (j.driver_staff_id = p_staff_id
         or (j.driver_staff_id is null and j.external_driver_id is null
             and exists (select 1 from public.job_assignments a where a.tenant_id = j.tenant_id and a.job_id = j.id
                         and a.staff_id = p_staff_id and a.assignment_role = 'assigned' and a.removed_at is null)))
  order by j.started_at desc, j.id
  limit 1
$$;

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
  v_job_id  uuid;
  v_last    timestamptz;
begin
  if v_me is null then
    perform app.jobs_fail('not_signed_in', 'Sign in first.', '42501');
  end if;
  if p_lat is null or p_lng is null or p_lat not between -90 and 90 or p_lng not between -180 and 180
     or (p_accuracy is not null and p_accuracy not between 0 and 100000) then
    perform app.jobs_fail('location_invalid', 'The location could not be read.');
  end if;
  if v_at is null or v_at > now() + interval '1 minute' or v_at < now() - interval '2 minutes' then
    v_at := now();
  end if;
  -- Only the order the person is on the way to now (B1), and only within 12 hours of its start.
  v_job_id := app.field_current_job(v_tenant, v_me);
  if v_job_id is null then
    return 0;
  end if;
  select * into v_job from public.jobs j where j.tenant_id = v_tenant and j.id = v_job_id for update;
  if v_job.started_at < now() - interval '12 hours' then
    return 0;
  end if;
  select p.recorded_at into v_last from public.location_points p
  where p.tenant_id = v_job.tenant_id and p.job_id = v_job.id and p.is_latest;
  if v_last is not null and v_at < v_last + interval '8 seconds' then
    return 0;
  end if;
  select ts.is_location_history_kept and sp.has_location_history_consent into v_history
  from public.tenant_settings ts join public.staff_profiles sp on sp.tenant_id = ts.tenant_id and sp.id = v_me
  where ts.tenant_id = v_tenant;
  if coalesce(v_history, false) then
    insert into public.location_points (tenant_id, job_id, branch_id, staff_id, is_latest, latitude, longitude, accuracy_m, recorded_at)
    values (v_job.tenant_id, v_job.id, v_job.branch_id, v_me, false, round(p_lat, 6), round(p_lng, 6), p_accuracy, v_at);
  end if;
  insert into public.location_points (tenant_id, job_id, branch_id, staff_id, is_latest, latitude, longitude, accuracy_m, recorded_at)
  values (v_job.tenant_id, v_job.id, v_job.branch_id, v_me, true, round(p_lat, 6), round(p_lng, 6), p_accuracy, v_at)
  on conflict (tenant_id, job_id) where is_latest do update
    set staff_id = excluded.staff_id, latitude = excluded.latitude, longitude = excluded.longitude,
        accuracy_m = excluded.accuracy_m, recorded_at = excluded.recorded_at;
  return 1;
end;
$$;

-- ---------------------------------------------------------------------------
-- The public page (B1, N1)
-- ---------------------------------------------------------------------------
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
  v_live    boolean := false;
  -- Misses are counted per address (IPv6 per /64). Without an address nothing is counted (N1).
  v_ip      inet := case when p_ip is null then null
                         when family(p_ip) = 6 then network(set_masklen(p_ip, 64))::inet
                         else host(p_ip)::inet end;
begin
  if v_ip is not null and (select count(*) from field_private.tracking_misses m
      where m.ip_address = v_ip and m.missed_at > now() - interval '15 minutes') >= 30 then
    return jsonb_build_object('state', 'not_found');
  end if;
  if p_token is null or p_token !~ '^[A-Za-z0-9_-]{22,64}$' then
    if v_ip is not null then insert into field_private.tracking_misses (ip_address) values (v_ip); end if;
    return jsonb_build_object('state', 'not_found');
  end if;
  select * into v_link from public.tracking_links l where l.token_hash = extensions.digest(p_token, 'sha256');
  if v_link.id is null then
    if v_ip is not null then insert into field_private.tracking_misses (ip_address) values (v_ip); end if;
    return jsonb_build_object('state', 'not_found');
  end if;
  if v_link.revoked_at is not null or v_link.expires_at <= now() then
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
  if v_person is null or v_tag not in ('dispatched', 'in_progress')
     or (v_tag = 'in_progress' and v_job.started_at < now() - interval '12 hours') then
    return jsonb_build_object('state', 'unavailable', 'branch', v_branch.trade_name);
  end if;

  select ts.is_contact_sharing_on into v_sharing from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id;
  select * into v_addr from public.customer_addresses a where a.tenant_id = v_job.tenant_id and a.id = v_job.address_id and a.erased_at is null;

  -- N13: no live point while a cancellation waits for approval.
  v_live := v_tag = 'in_progress' and v_job.cancel_requested_at is null
            and app.field_current_job(v_job.tenant_id, v_person) = v_job.id;
  if v_live then
    select * into v_point from public.location_points p
    where p.tenant_id = v_job.tenant_id and p.job_id = v_job.id and p.is_latest and p.staff_id = v_person;
    if p_count_map then
      perform app.field_count_map(v_job.tenant_id, 'tracking_page');
    end if;
  else
    -- Other open orders the same person is on now: a count, never their details.
    select count(*) into v_others from public.jobs o
    join public.workspace_stages os on os.tenant_id = o.tenant_id and os.id = o.stage_id and os.tag = 'in_progress'
    where o.tenant_id = v_job.tenant_id and o.id <> v_job.id and o.completed_at is null and o.cancelled_at is null
      and app.field_tracked_staff(o) = v_person;
  end if;
  if v_sharing and v_job.vehicle_id is not null then
    select v.vehicle_number into v_vehicle from public.vehicles v where v.tenant_id = v_job.tenant_id and v.id = v_job.vehicle_id;
  end if;

  return jsonb_build_object(
    'state', case when v_live then 'live' else 'waiting' end,
    'branch', v_branch.trade_name,
    'job_number', v_job.job_number,
    'address', case when v_addr.id is not null then concat_ws(', ', v_addr.address_text, v_addr.landmark) end,
    'destination', case when v_live and v_addr.latitude is not null
                        then jsonb_build_object('latitude', v_addr.latitude, 'longitude', v_addr.longitude) end,
    'point', case when v_point.id is not null
                  then jsonb_build_object('latitude', v_point.latitude, 'longitude', v_point.longitude,
                                          'recorded_at', v_point.recorded_at,
                                          'is_stale', v_point.recorded_at < now() - interval '10 minutes') end,
    'others', coalesce(v_others, 0),
    'driver', case when v_sharing then
      (select jsonb_build_object('name', sp.full_name, 'phone', sp.mobile, 'vehicle_number', v_vehicle)
       from public.staff_profiles sp where sp.tenant_id = v_job.tenant_id and sp.id = v_person) end
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- S1: the vehicle clash on every dispatch path
-- ---------------------------------------------------------------------------

-- Runs whenever a job gets a (different) vehicle, and again when a job that has a vehicle goes out
-- (enters Dispatched or In progress), because a van saved on an order in its first stage is only
-- "out" from that moment (re-review B3). The van row is locked first, so a second dispatcher waits
-- and then sees the first one's dispatch. A busy van needs a reason, passed by the dispatch or
-- Start action for this transaction only (homedesk.clash_reason); the override is logged once per
-- job and van and the branch managers get a bell. Work done by the database itself (no signed-in
-- staff) is not checked.
create or replace function app.tg_field_vehicle_clash() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_clash  text;
  v_reason text := nullif(btrim(coalesce(current_setting('homedesk.clash_reason', true), '')), '');
  v_mark   text := new.id::text || ':' || new.vehicle_id::text;
  v_old    text;
  v_new    text;
begin
  if app.current_staff_id() is null then
    return new;
  end if;
  if new.vehicle_id is not distinct from old.vehicle_id then
    -- Same van: check only when the job goes out now.
    select s.tag into v_old from public.workspace_stages s where s.tenant_id = old.tenant_id and s.id = old.stage_id;
    select s.tag into v_new from public.workspace_stages s where s.tenant_id = new.tenant_id and s.id = new.stage_id;
    if v_new is null or v_new not in ('dispatched', 'in_progress') or v_old in ('dispatched', 'in_progress') then
      return new;
    end if;
  end if;
  -- Already checked (and, if busy, overridden with a reason) for this job and van in this transaction.
  if coalesce(current_setting('homedesk.clash_checked', true), '') = v_mark then
    return new;
  end if;
  perform 1 from public.vehicles v where v.tenant_id = new.tenant_id and v.id = new.vehicle_id for update;
  select o.job_number into v_clash from public.jobs o
  join public.workspace_stages os on os.tenant_id = o.tenant_id and os.id = o.stage_id
  where o.tenant_id = new.tenant_id and o.vehicle_id = new.vehicle_id and o.id <> new.id
    and (new.trip_id is null or o.trip_id is distinct from new.trip_id)
    and o.completed_at is null and o.cancelled_at is null and os.tag in ('dispatched', 'in_progress')
  order by o.dispatched_at
  limit 1;
  if v_clash is null then
    perform set_config('homedesk.clash_checked', v_mark, true);
    return new;
  end if;
  if v_reason is null then
    perform app.jobs_fail('vehicle_clash', 'This vehicle is already out on job ' || v_clash || '.');
  end if;
  if char_length(v_reason) > 300 then
    perform app.jobs_fail('reason_too_long', 'Keep the reason under 300 characters.');
  end if;
  perform app.log_activity(new.tenant_id, 'field.dispatch.vehicle_clash_overridden', 'jobs', new.id, new.branch_id,
                           null, jsonb_build_object('vehicle_id', new.vehicle_id, 'out_on_job', v_clash, 'reason', v_reason));
  perform app.notify(new.tenant_id, bm.staff_id, 'field.vehicle_clash_overridden',
                     jsonb_build_object('job_number', new.job_number, 'other_job_number', v_clash),
                     'jobs', new.id, '/jobs/' || new.id)
  from (select distinct m.staff_id from public.branch_managers m join public.branches b
          on b.tenant_id = m.tenant_id and b.id = new.branch_id
        where m.tenant_id = new.tenant_id and m.is_active
          and (m.branch_id = b.id or m.branch_id = b.parent_branch_id)) bm
  where bm.staff_id is distinct from app.current_staff_id();
  perform set_config('homedesk.clash_checked', v_mark, true);
  return new;
end;
$$;

create trigger jobs_field_vehicle_clash before update of vehicle_id, stage_id on public.jobs
  for each row when (new.vehicle_id is not null
                     and (new.vehicle_id is distinct from old.vehicle_id or new.stage_id is distinct from old.stage_id))
  execute function app.tg_field_vehicle_clash();

-- N7: a driver must be active staff of the job's branch, on every dispatch path. The trigger name
-- sorts before the vehicle clash check, so a wrong driver is reported first.
create or replace function app.tg_field_driver_branch() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (select 1 from public.staff_branches sb
                 where sb.tenant_id = new.tenant_id and sb.staff_id = new.driver_staff_id
                   and sb.branch_id = new.branch_id and sb.is_active) then
    perform app.jobs_fail('driver_required', 'Choose a driver who works at this branch.');
  end if;
  return new;
end;
$$;
revoke all on function app.tg_field_driver_branch() from public, anon, authenticated;

create trigger jobs_field_driver_branch before update of driver_staff_id on public.jobs
  for each row when (new.driver_staff_id is not null and new.driver_staff_id is distinct from old.driver_staff_id)
  execute function app.tg_field_driver_branch();

-- The field dispatch action now only passes the reason; the trigger does the check.
create or replace function app.field_dispatch(p_job_id uuid, p_dispatch jsonb, p_clash_reason text, p_move boolean)
returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_job   public.jobs;
  v_stage public.workspace_stages;
  v_from  integer;
begin
  v_job := app.jobs_load(p_job_id);
  if not app.field_can_dispatch(v_job) then
    perform app.jobs_fail('not_allowed', 'You cannot dispatch jobs.', '42501');
  end if;
  perform set_config('homedesk.clash_reason', coalesce(btrim(p_clash_reason), ''), true);
  perform public.set_job_dispatch(v_job.id, p_dispatch);

  if p_move then
    select * into v_stage from public.workspace_stages s
    where s.tenant_id = v_job.tenant_id and s.workspace_id = v_job.workspace_id and s.tag = 'dispatched' and not s.is_hidden;
    select s.sort_order into v_from from public.workspace_stages s where s.tenant_id = v_job.tenant_id and s.id = v_job.stage_id;
    if v_stage.id is not null and v_from < v_stage.sort_order then
      perform public.move_job_stage(v_job.id, v_stage.id, null);
    end if;
  end if;
  -- The reason stays set until the job has gone out, so the move is covered by the same reason.
  perform set_config('homedesk.clash_reason', '', true);
  select * into v_job from public.jobs j where j.tenant_id = v_job.tenant_id and j.id = v_job.id;
  return jsonb_build_object('stage_tag', app.field_stage_tag(v_job), 'link_allowed', app.field_link_allowed(v_job));
end;
$$;

-- ---------------------------------------------------------------------------
-- N8: every placeholder of the "Dispatched with tracking link" message
-- ---------------------------------------------------------------------------
create or replace function app.field_issue_tracking_link(p_job_id uuid) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_job      public.jobs;
  v_settings public.tenant_settings;
  v_token    text;
  v_customer public.customers;
  v_branch   public.branches;
  v_template text;
  v_staff    public.staff_profiles;
  v_vehicle  text;
  v_cc       text;
  v_now      timestamp;
begin
  v_job := app.jobs_load(p_job_id);
  select * into v_settings from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id;
  if not (app.field_can_dispatch(v_job) or (app.field_on_team(v_job) and v_settings.is_contact_sharing_on)) then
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
  v_token := translate(encode(extensions.gen_random_bytes(24), 'base64'), '+/', '-_');
  insert into public.tracking_links (tenant_id, job_id, branch_id, token_hash, expires_at)
  values (v_job.tenant_id, v_job.id, v_job.branch_id, extensions.digest(v_token, 'sha256'), now() + interval '12 hours');

  select * into v_customer from public.customers c where c.tenant_id = v_job.tenant_id and c.id = v_job.customer_id;
  select * into v_branch from public.branches b where b.tenant_id = v_job.tenant_id and b.id = v_job.branch_id;
  select * into v_staff from public.staff_profiles sp where sp.tenant_id = v_job.tenant_id and sp.id = app.field_tracked_staff(v_job);
  select v.vehicle_number into v_vehicle from public.vehicles v where v.tenant_id = v_job.tenant_id and v.id = v_job.vehicle_id;
  select t.message_text into v_template from public.message_templates t
  where t.tenant_id = v_job.tenant_id and t.workspace_id = v_job.workspace_id and t.when_used = 'dispatched_tracking' and t.is_active;
  v_cc := regexp_replace(app.tenant_phone_country_code(v_job.tenant_id), '[^0-9]', '', 'g');
  v_now := now() at time zone v_settings.time_zone;

  return jsonb_build_object(
    'token', v_token,
    'whatsapp_number', case when v_customer.mobile is not null then v_cc || v_customer.mobile end,
    'message', case when v_template is null then null else
      replace(replace(replace(replace(replace(replace(replace(replace(replace(replace(replace(replace(v_template,
        '{customer name}', coalesce(v_customer.name, '')),
        '{customer label}', v_settings.customer_label_singular),
        '{job number}', v_job.job_number),
        '{staff name}', coalesce(v_staff.full_name, '')),
        '{driver name}', coalesce(v_staff.full_name, '')),
        -- The driver's own number only when the company shares contacts; otherwise the branch's.
        '{driver phone}', coalesce(case when v_settings.is_contact_sharing_on then v_staff.mobile end, v_branch.phone, '')),
        '{vehicle number}', coalesce(v_vehicle, '')),
        '{branch trade name}', v_branch.trade_name),
        '{branch phone}', coalesce(v_branch.phone, '')),
        '{workspace}', (select w.display_name from public.workspaces w where w.tenant_id = v_job.tenant_id and w.id = v_job.workspace_id)),
        '{date}', to_char(v_now, 'FMDD Mon YYYY')),
        '{time}', to_char(v_now, 'FMHH12:MI AM'))
    end);
end;
$$;

-- ---------------------------------------------------------------------------
-- N7: drivers of the job's branch only
-- ---------------------------------------------------------------------------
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
                         join public.staff_branches sb on sb.tenant_id = sp.tenant_id and sb.staff_id = sp.id
                         where sp.tenant_id = v_job.tenant_id and sp.status = 'active' and r.is_driver
                           and sb.branch_id = v_job.branch_id and sb.is_active), '[]'::jsonb),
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
-- S3: consent and the company switch; switching off deletes kept history at once
-- ---------------------------------------------------------------------------

-- The person's own consent (only they may change it; the staff guard checks that again).
create or replace function app.field_set_consent(p_consent boolean) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
begin
  if p_consent is null then
    perform app.jobs_fail('value_invalid', 'Choose on or off.');
  end if;
  update public.staff_profiles set has_location_history_consent = p_consent
  where tenant_id = app.current_tenant_id() and id = app.current_staff_id();
  return jsonb_build_object('consent', p_consent);
end;
$$;

-- The company switch "Keep 30 days of location history": the Owner only.
create or replace function app.field_set_history_kept(p_keep boolean) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
begin
  if p_keep is null then
    perform app.jobs_fail('value_invalid', 'Choose on or off.');
  end if;
  if not app.is_owner() then
    perform app.jobs_fail('not_allowed', 'Only the Owner can change this.', '42501');
  end if;
  update public.tenant_settings set is_location_history_kept = p_keep where tenant_id = app.current_tenant_id();
  return jsonb_build_object('keep', p_keep);
end;
$$;

create or replace function app.tg_field_consent_withdrawn() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_rows integer;
begin
  with d as (delete from public.location_points p where p.tenant_id = new.tenant_id and p.staff_id = new.id and not p.is_latest
             returning 1)
  select count(*) into v_rows from d;
  perform app.log_activity(new.tenant_id, 'field.location.history_deleted', 'staff_profiles', new.id, null, null,
                           jsonb_build_object('reason', 'consent_withdrawn', 'rows', v_rows));
  return new;
end;
$$;

create trigger staff_profiles_field_consent_withdrawn after update of has_location_history_consent on public.staff_profiles
  for each row when (old.has_location_history_consent and not new.has_location_history_consent)
  execute function app.tg_field_consent_withdrawn();

create or replace function app.tg_field_history_switched_off() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_rows integer;
begin
  with d as (delete from public.location_points p where p.tenant_id = new.tenant_id and not p.is_latest returning 1)
  select count(*) into v_rows from d;
  perform app.log_activity(new.tenant_id, 'field.location.history_deleted', 'tenant_settings', new.tenant_id, null, null,
                           jsonb_build_object('reason', 'company_switched_off', 'rows', v_rows));
  return new;
end;
$$;

create trigger tenant_settings_field_history_off after update of is_location_history_kept on public.tenant_settings
  for each row when (old.is_location_history_kept and not new.is_location_history_kept)
  execute function app.tg_field_history_switched_off();

-- ---------------------------------------------------------------------------
-- The server entry gains the two switches
-- ---------------------------------------------------------------------------
create or replace function public.field_action(p_session_id uuid, p_ip inet, p_action text, p_payload jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_job uuid;
  v_out jsonb;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if app.current_staff_id() is null then
    raise exception 'Not signed in.' using errcode = '42501', hint = 'not_signed_in';
  end if;
  if p_action not in ('location', 'consent', 'history_setting') then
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
      -- A van already out on another order needs a reason here too (re-review B3).
      perform set_config('homedesk.clash_reason', coalesce(btrim(p_payload ->> 'clash_reason'), ''), true);
      v_out := app.field_start(v_job);
      perform set_config('homedesk.clash_reason', '', true);
      return v_out;
    when 'complete' then
      return app.field_complete(v_job, p_payload ->> 'proof_note');
    when 'tracking_link' then
      return app.field_issue_tracking_link(v_job);
    when 'location' then
      return jsonb_build_object('stored', app.field_record_location(
        (p_payload ->> 'latitude')::numeric, (p_payload ->> 'longitude')::numeric,
        nullif(p_payload ->> 'accuracy_m', '')::numeric::integer, nullif(p_payload ->> 'recorded_at', '')::timestamptz));
    when 'consent' then
      return app.field_set_consent((p_payload ->> 'consent')::boolean);
    when 'history_setting' then
      return app.field_set_history_kept((p_payload ->> 'keep')::boolean);
    else
      raise exception 'Unknown action.' using errcode = '22023', hint = 'value_invalid';
  end case;
end;
$$;

-- ---------------------------------------------------------------------------
-- N2: job map loads at most once a minute per person
-- ---------------------------------------------------------------------------
create table field_private.job_map_counts (
  tenant_id  uuid not null,
  staff_id   uuid not null,
  counted_at timestamptz not null default now(),
  primary key (tenant_id, staff_id)
);
alter table field_private.job_map_counts enable row level security;
revoke all on field_private.job_map_counts from public, anon, authenticated;

create or replace function public.field_count_job_map() returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_rows integer;
begin
  if app.current_tenant_id() is null or app.current_staff_id() is null then
    perform app.jobs_fail('not_signed_in', 'Sign in first.', '42501');
  end if;
  insert into field_private.job_map_counts as c (tenant_id, staff_id) values (app.current_tenant_id(), app.current_staff_id())
  on conflict (tenant_id, staff_id) do update set counted_at = now() where c.counted_at < now() - interval '1 minute';
  get diagnostics v_rows = row_count;
  if v_rows > 0 then
    perform app.field_count_map(app.current_tenant_id(), 'job_map');
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- B2 and S2: location reads with helpers worked out once per query
-- ---------------------------------------------------------------------------

-- Branches whose full location (history included) the caller may read: every visible branch for
-- the Owner; the branches a branch manager manages and their child branches.
create or replace function app.field_manager_branch_ids() returns uuid[]
language sql stable security definer
set search_path = ''
as $$
  select case when app.is_owner() then app.visible_branch_ids() else
    (select coalesce(array_agg(distinct b.id), '{}')
     from public.staff_profiles sp
     join public.branch_managers bm on bm.tenant_id = sp.tenant_id and bm.staff_id = sp.id and bm.is_active
     join public.branches b on b.tenant_id = sp.tenant_id and (b.id = bm.branch_id or b.parent_branch_id = bm.branch_id)
     where sp.user_id = (select auth.uid()) and sp.status = 'active')
  end
$$;

-- Branches where the caller dispatches.
create or replace function app.field_dispatch_branch_ids() returns uuid[]
language sql stable security definer
set search_path = ''
as $$
  select case when app.has_permission('jobs.dispatch') then app.visible_branch_ids() else '{}'::uuid[] end
$$;

-- Open, started orders in the branches where the caller dispatches: their latest point is the
-- job sheet / dispatch map.
create or replace function app.field_dispatch_open_job_ids() returns uuid[]
language sql stable security definer
set search_path = ''
as $$
  select coalesce(array_agg(j.id), '{}')
  from public.jobs j
  where j.tenant_id = app.current_tenant_id() and j.completed_at is null and j.cancelled_at is null
    and j.started_at is not null and j.branch_id = any (app.field_dispatch_branch_ids())
$$;

create index if not exists jobs_open_started_idx on public.jobs (tenant_id, branch_id)
  where completed_at is null and cancelled_at is null and started_at is not null;

drop policy location_points_select on public.location_points;
create policy location_points_select on public.location_points for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (staff_id = (select app.current_staff_id())
               or branch_id = any ((select app.field_manager_branch_ids())::uuid[])
               or (is_latest and job_id = any ((select app.field_dispatch_open_job_ids())::uuid[]))))
         or (select app.is_super_admin()));

drop policy tracking_links_select on public.tracking_links;
create policy tracking_links_select on public.tracking_links for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (branch_id = any ((select app.field_dispatch_branch_ids())::uuid[])
               or job_id = any ((select app.my_job_ids())::uuid[])))
         or (select app.is_super_admin()));

-- ---------------------------------------------------------------------------
-- Rights
-- ---------------------------------------------------------------------------
revoke execute on function
  app.field_current_job(uuid, uuid), app.tg_field_vehicle_clash(), app.field_set_consent(boolean),
  app.field_set_history_kept(boolean), app.tg_field_consent_withdrawn(), app.tg_field_history_switched_off()
from public, anon, authenticated;
grant execute on function
  app.field_current_job(uuid, uuid), app.field_set_consent(boolean), app.field_set_history_kept(boolean)
to service_role;

revoke execute on function app.field_manager_branch_ids(), app.field_dispatch_branch_ids(), app.field_dispatch_open_job_ids()
from public, anon;
grant execute on function app.field_manager_branch_ids(), app.field_dispatch_branch_ids(), app.field_dispatch_open_job_ids()
to authenticated, service_role;

grant select, insert, update on field_private.job_map_counts to service_role;
