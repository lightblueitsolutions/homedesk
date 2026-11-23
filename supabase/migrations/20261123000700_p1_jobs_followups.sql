-- P1 jobs: follow-ups from the independent re-review of PR 9 (22 Nov 2026, notes R1 to R4).
-- Tests: supabase/tests/database/78.
--
-- R1  With "Only the assigned field person" on, a job that is already Dispatched (or further)
--     cannot be re-dispatched so that nobody is on it. Otherwise handing it to an external
--     driver would let the office complete it (DL-075).
-- R2  The duplicate warning still warns, but names only the open jobs the person may see.
-- R3  The duplicate check holds a lock for the customer until the save ends, so two identical
--     entries saved at the same moment cannot both pass it.
-- R4  Adding the mobile on a trip ("number pending") leaves cancelled jobs of the trip as they were.

create or replace function app.jobs_create_entry(p_entry jsonb, p_quick_button_id uuid) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_caller       record;
  v_branch       uuid := nullif(p_entry ->> 'branch_id', '')::uuid;
  v_workspaces   uuid[];
  v_ws           public.workspaces;
  v_pending      boolean := coalesce((p_entry ->> 'is_number_pending')::boolean, false);
  v_deferred     boolean := coalesce((p_entry ->> 'is_deferred')::boolean, false);
  v_at_home      boolean := coalesce((p_entry ->> 'is_at_customer_home')::boolean, true);
  v_source       text := coalesce(nullif(p_entry ->> 'order_source', ''), 'phone');
  v_requested    date;
  v_today        date;
  v_needs        text := nullif(btrim(p_entry ->> 'needs_text'), '');
  v_customer     uuid;
  v_address      uuid;
  v_trip         uuid;
  v_job          public.jobs;
  v_jobs         jsonb := '[]';
  v_is_lead      boolean;
  v_watcher      uuid;
  v_dups         jsonb := '[]';
  v_dup_count    integer := 0;
  v_dup_reason   text := left(nullif(btrim(p_entry ->> 'duplicate_reason'), ''), 300);
begin
  select * into v_caller from app.jobs_caller();
  if not app.has_permission('jobs.create_first_entry') then
    perform app.jobs_fail('not_allowed', 'You cannot record new requests.', '42501');
  end if;
  if v_branch is null or not app.can_see_branch(v_branch)
     or not exists (select 1 from public.branches b where b.tenant_id = v_caller.tenant_id and b.id = v_branch and b.is_active) then
    perform app.jobs_fail('branch_invalid', 'Choose one of your branches.');
  end if;

  select coalesce(array_agg(distinct x::uuid), '{}') into v_workspaces
  from jsonb_array_elements_text(coalesce(p_entry -> 'workspace_ids', '[]')) x;
  if cardinality(v_workspaces) = 0 then
    perform app.jobs_fail('workspace_required', 'Switch on at least one workspace.');
  end if;
  if p_quick_button_id is not null and cardinality(v_workspaces) <> 1 then
    perform app.jobs_fail('workspace_invalid', 'A Quick Entry button belongs to one workspace.');
  end if;

  if v_source not in ('walk_in', 'phone', 'whatsapp', 'quick_entry', 'field_staff', 'other')
     or (v_source = 'quick_entry') <> (p_quick_button_id is not null) then
    perform app.jobs_fail('source_invalid', 'Choose where the request came from.');
  end if;

  v_today := app.tenant_today(v_caller.tenant_id);
  v_requested := coalesce(nullif(p_entry ->> 'requested_on', '')::date, v_today);
  if v_requested < v_today or v_requested > v_today + 14 then
    perform app.jobs_fail('date_invalid', 'The requested date must be today or within 14 days.');
  end if;
  if v_needs is null then
    perform app.jobs_fail('needs_required', 'Write what is needed.');
  end if;
  if v_deferred then
    if nullif(p_entry ->> 'defer_reason', '') is null or nullif(p_entry ->> 'call_back_on', '') is null then
      perform app.jobs_fail('defer_invalid', 'Give the reason and the call-back date.');
    end if;
    if (p_entry ->> 'call_back_on')::date < v_today then
      perform app.jobs_fail('defer_invalid', 'The call-back date cannot be in the past.');
    end if;
  end if;

  v_customer := app.jobs_customer_for_entry(v_caller.tenant_id, p_entry ->> 'mobile', v_pending,
                                            p_entry ->> 'customer_name', v_source);
  v_address := app.jobs_address_for_entry(v_caller.tenant_id, v_customer,
                                          nullif(p_entry ->> 'address_id', '')::uuid, p_entry -> 'new_address');

  -- Duplicate guard (Phase 1 sections 6.4, 7.3): an open job of this customer in the same workspace
  -- from the last 24 hours. The screen shows the jobs and may send the entry again with a reason.
  -- R3: one save at a time per customer, so two identical entries at the same moment cannot both
  -- pass. R2: the warning names only the jobs this person may open.
  if not v_pending then
    perform pg_advisory_xact_lock(hashtextextended('homedesk.jobs.entry:' || v_caller.tenant_id || ':' || v_customer, 0));
    select count(*),
           coalesce(jsonb_agg(jsonb_build_object('id', j.id, 'job_number', j.job_number) order by j.created_at)
                      filter (where app.can_see_job(j.branch_id, j.id)), '[]')
    into v_dup_count, v_dups
    from public.jobs j
    where j.tenant_id = v_caller.tenant_id and j.customer_id = v_customer and j.workspace_id = any (v_workspaces)
      and j.completed_at is null and j.cancelled_at is null and j.created_at > now() - interval '24 hours';
    if v_dup_count > 0 and v_dup_reason is null then
      raise exception 'This customer already has an open job here from the last 24 hours.'
        using errcode = '23514', hint = 'duplicate_open_job', detail = v_dups::text;
    end if;
  end if;

  if cardinality(v_workspaces) > 1 then
    insert into public.trips (tenant_id, branch_id, created_by) values (v_caller.tenant_id, v_branch, v_caller.staff_id)
    returning id into v_trip;
  end if;

  for v_ws in
    select w.* from public.workspaces w
    where w.tenant_id = v_caller.tenant_id and w.id = any (v_workspaces)
    order by w.sort_order, w.display_name
  loop
    if not v_ws.is_active
       or not exists (select 1 from public.branch_workspaces bw
                      where bw.tenant_id = v_ws.tenant_id and bw.branch_id = v_branch
                        and bw.workspace_id = v_ws.id and bw.is_enabled) then
      perform app.jobs_fail('workspace_invalid', 'This branch does not offer that workspace.');
    end if;
    -- Product delivery, and a service at the customer's home, need an address (Phase 1 7.2).
    -- Quick Entry asks only for the mobile; the job sheet fills the rest.
    if p_quick_button_id is null and v_address is null
       and (v_ws.workspace_type = 'product_delivery' or v_at_home) then
      perform app.jobs_fail('address_required', 'Choose or add the address.');
    end if;

    v_is_lead := v_ws.is_pending_leads_on and not v_deferred;

    insert into public.jobs (tenant_id, branch_id, workspace_id, trip_id, job_number, customer_id, address_id,
                             is_at_customer_home, is_number_pending, order_source, quick_entry_button_id,
                             requested_on, requested_window, needs_text, is_pending_lead, stage_id,
                             is_deferred, defer_reason, defer_reason_text, defer_offer, call_back_on,
                             first_entry_by, created_by)
    values (v_caller.tenant_id, v_branch, v_ws.id, v_trip, app.jobs_next_number(v_caller.tenant_id, v_ws.id),
            v_customer, v_address, v_ws.workspace_type = 'product_delivery' or v_at_home, v_pending, v_source,
            p_quick_button_id, v_requested, nullif(btrim(p_entry ->> 'requested_window'), ''), v_needs,
            v_is_lead, case when v_is_lead then null else app.jobs_tag_stage(v_caller.tenant_id, v_ws.id, 'new') end,
            v_deferred,
            case when v_deferred then p_entry ->> 'defer_reason' end,
            case when v_deferred then nullif(btrim(p_entry ->> 'defer_reason_text'), '') end,
            case when v_deferred then nullif(btrim(p_entry ->> 'defer_offer'), '') end,
            case when v_deferred then (p_entry ->> 'call_back_on')::date end,
            v_caller.staff_id, v_caller.staff_id)
    returning * into v_job;

    perform app.jobs_history(v_job, case when v_is_lead then 'pending_entered' else 'entered' end, null, v_job.stage_id,
                             case when v_dup_count > 0 then 'duplicate_continued' end,
                             case when v_dup_count > 0 then v_dup_reason end);

    -- Ibrahim: a notification whenever a pending lead is waiting; otherwise "New job in queue".
    for v_watcher in select * from app.job_queue_watchers(v_caller.tenant_id, v_branch) loop
      if v_watcher <> v_caller.staff_id and not v_deferred then
        perform app.notify(v_caller.tenant_id, v_watcher,
                           case when v_is_lead then 'jobs.pending_lead_waiting' else 'jobs.new_job' end,
                           jsonb_build_object('job_number', v_job.job_number, 'workspace', v_ws.display_name),
                           'jobs', v_job.id, '/jobs/' || v_job.id);
      end if;
    end loop;

    v_jobs := v_jobs || jsonb_build_object('id', v_job.id, 'job_number', v_job.job_number,
                                           'workspace_id', v_ws.id, 'is_pending_lead', v_is_lead);
  end loop;

  -- Trusted code keeps the customer's "last job" date (T5 note).
  update public.customers set last_job_at = now() where tenant_id = v_caller.tenant_id and id = v_customer;

  return jsonb_build_object('customer_id', v_customer, 'trip_id', v_trip, 'jobs', v_jobs);
end;
$$;

create or replace function public.set_job_dispatch(p_job_id uuid, p_dispatch jsonb) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller     record;
  v_job        public.jobs;
  v_target     public.jobs;
  v_ws         public.workspaces;
  v_assigned   uuid := nullif(p_dispatch ->> 'assigned_staff_id', '')::uuid;
  v_lead       uuid := nullif(p_dispatch ->> 'lead_worker_id', '')::uuid;
  v_transport  public.transport_options;
  v_vehicle    uuid := nullif(p_dispatch ->> 'vehicle_id', '')::uuid;
  v_driver     uuid := nullif(p_dispatch ->> 'driver_staff_id', '')::uuid;
  v_external   uuid := nullif(p_dispatch ->> 'external_driver_id', '')::uuid;
  v_team       uuid[];
  v_member     uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load(p_job_id);
  if not app.has_permission('jobs.dispatch') or not app.can_see_branch(v_job.branch_id) then
    perform app.jobs_fail('not_allowed', 'You cannot dispatch jobs.', '42501');
  end if;
  if v_job.completed_at is not null or v_job.cancelled_at is not null or v_job.is_pending_lead then
    perform app.jobs_fail('job_ended', 'This job cannot be dispatched now.');
  end if;

  select coalesce(array_agg(distinct x::uuid), '{}') into v_team
  from jsonb_array_elements_text(coalesce(p_dispatch -> 'accompanying_staff_ids', '[]')) x;
  v_team := array_remove(v_team, v_assigned);

  select * into v_transport from public.transport_options t
  where t.tenant_id = v_job.tenant_id and t.id = nullif(p_dispatch ->> 'transport_option_id', '')::uuid and t.is_active;
  if v_transport.id is null then
    perform app.jobs_fail('transport_required', 'Choose the transport.');
  end if;
  if v_transport.is_external then
    if v_external is null or not exists (select 1 from public.external_drivers d
                                         where d.tenant_id = v_job.tenant_id and d.id = v_external and d.is_active) then
      perform app.jobs_fail('external_driver_required', 'Choose the external driver.');
    end if;
  else
    v_external := null;
    if v_assigned is null then
      perform app.jobs_fail('staff_required', 'Choose the assigned staff.');
    end if;
  end if;
  if v_transport.needs_driver then
    if v_vehicle is null or v_driver is null
       or not exists (select 1 from public.vehicles v where v.tenant_id = v_job.tenant_id and v.id = v_vehicle and v.is_active)
       or not exists (select 1 from public.staff_profiles sp join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id
                      where sp.tenant_id = v_job.tenant_id and sp.id = v_driver and sp.status = 'active' and r.is_driver) then
      perform app.jobs_fail('driver_required', 'Choose the vehicle and a driver.');
    end if;
  else
    v_vehicle := null;
    v_driver := null;
  end if;

  -- Staff must be active staff of the job's branch.
  foreach v_member in array (case when v_assigned is null then v_team else v_team || v_assigned end) loop
    if not exists (select 1 from public.staff_profiles sp
                   join public.staff_branches sb on sb.tenant_id = sp.tenant_id and sb.staff_id = sp.id
                   where sp.tenant_id = v_job.tenant_id and sp.id = v_member and sp.status = 'active'
                     and sb.branch_id = v_job.branch_id and sb.is_active) then
      perform app.jobs_fail('staff_invalid', 'Choose active staff of this branch.');
    end if;
  end loop;

  for v_target in
    select j.* from public.jobs j
    where j.tenant_id = v_job.tenant_id
      and (j.id = v_job.id or (v_job.trip_id is not null and j.trip_id = v_job.trip_id))
      and j.completed_at is null and j.cancelled_at is null and not j.is_pending_lead
    for update
  loop
    select * into v_ws from public.workspaces w where w.tenant_id = v_target.tenant_id and w.id = v_target.workspace_id;
    -- R1 (DL-075): with "Only the assigned field person" on, a job already Dispatched or further
    -- keeps someone on it (assigned staff or a driver).
    if v_assigned is null and v_driver is null
       and coalesce((select ts.is_completion_assigned_only from public.tenant_settings ts
                     where ts.tenant_id = v_target.tenant_id), false)
       and exists (select 1 from public.workspace_stages s
                   join public.workspace_stages d on d.tenant_id = s.tenant_id and d.workspace_id = s.workspace_id
                                                 and d.tag = 'dispatched'
                   where s.tenant_id = v_target.tenant_id and s.id = v_target.stage_id and s.sort_order >= d.sort_order) then
      perform app.jobs_fail('field_person_required', 'This job is on its way: hand it to another field person, not only an external driver.');
    end if;
    if cardinality(v_team) > 0 and not v_ws.is_team_allowed then
      perform app.jobs_fail('team_not_allowed', 'This workspace does not allow accompanying staff.');
    end if;
    if v_lead is not null and (not v_ws.is_lead_worker_used or not (v_lead = v_assigned or v_lead = any (v_team))) then
      perform app.jobs_fail('lead_invalid', 'The lead worker must be one of the team.');
    end if;

    update public.job_assignments a set removed_at = now(), removed_by = v_caller.staff_id
    where a.tenant_id = v_target.tenant_id and a.job_id = v_target.id and a.removed_at is null
      and not ((a.assignment_role = 'assigned' and a.staff_id is not distinct from v_assigned)
               or (a.assignment_role = 'accompanying' and a.staff_id = any (v_team)));
    if v_assigned is not null then
      insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
      values (v_target.tenant_id, v_target.id, v_assigned, 'assigned', v_caller.staff_id)
      on conflict do nothing;
    end if;
    insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
    select v_target.tenant_id, v_target.id, m, 'accompanying', v_caller.staff_id from unnest(v_team) m
    on conflict do nothing;
    update public.job_assignments a set is_lead_worker = (a.staff_id = v_lead and v_ws.is_lead_worker_used)
    where a.tenant_id = v_target.tenant_id and a.job_id = v_target.id and a.removed_at is null;

    update public.jobs set transport_option_id = v_transport.id, vehicle_id = v_vehicle,
                           driver_staff_id = v_driver, external_driver_id = v_external
    where tenant_id = v_target.tenant_id and id = v_target.id;

    perform app.notify(v_target.tenant_id, m, 'jobs.job_assigned', jsonb_build_object('job_number', v_target.job_number),
                       'jobs', v_target.id, '/field')
    from unnest(case when v_assigned is null then v_team else v_team || v_assigned end) m
    where m <> v_caller.staff_id;
  end loop;
end;
$$;

create or replace function public.set_job_mobile(p_job_id uuid, p_mobile text) returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller   record;
  v_job      public.jobs;
  v_cc       text;
  v_mobile   text;
  v_existing uuid;
  v_target   uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load(p_job_id);
  if not v_job.is_number_pending then
    perform app.jobs_fail('not_number_pending', 'This job already has a mobile number.');
  end if;
  if not app.jobs_can_edit(v_job) then
    perform app.jobs_fail('edit_closed', 'This job can no longer be edited by you.', '42501');
  end if;
  v_cc := app.tenant_phone_country_code(v_job.tenant_id);
  v_mobile := app.normalise_phone(p_mobile, v_cc);
  if v_mobile is null or v_mobile !~ '^[0-9]{6,15}$'
     or (regexp_replace(coalesce(v_cc, ''), '[^0-9]', '', 'g') = '91' and char_length(v_mobile) <> 10) then
    perform app.jobs_fail('mobile_invalid', 'Enter a valid mobile number.');
  end if;
  select c.id into v_existing from public.customers c where c.tenant_id = v_job.tenant_id and c.mobile = v_mobile;
  if v_existing is not null then
    v_target := app.resolve_merged_customer(v_job.tenant_id, v_existing);
    if app.customer_status(v_job.tenant_id, v_target) <> 'active' then
      perform app.jobs_fail('customer_removed', 'This number belongs to a removed customer.');
    end if;
    -- The job's address belonged to the walk-in record; it is kept only if it is the same customer.
    update public.jobs set customer_id = v_target, is_number_pending = false,
                           address_id = case when v_target = customer_id then address_id end
    where id = v_job.id;
  else
    v_target := v_job.customer_id;
    if (select c.mobile from public.customers c where c.tenant_id = v_job.tenant_id and c.id = v_target) is not null then
      perform app.jobs_fail('not_number_pending', 'This customer already has a mobile number.');
    end if;
    update public.customers set mobile = v_mobile where tenant_id = v_job.tenant_id and id = v_target;
    update public.jobs set is_number_pending = false where id = v_job.id;
  end if;
  -- The other jobs of the same trip were for the same walk-in: they get the number too.
  if v_job.trip_id is not null then
    update public.jobs set customer_id = v_target, is_number_pending = false,
                           address_id = case when v_target = customer_id then address_id end
    where tenant_id = v_job.tenant_id and trip_id = v_job.trip_id and id <> v_job.id
      and customer_id = v_job.customer_id and is_number_pending and cancelled_at is null;
  end if;
  update public.customers set last_job_at = greatest(coalesce(last_job_at, v_job.created_at), v_job.created_at)
  where tenant_id = v_job.tenant_id and id = v_target;
  return v_target;
end;
$$;
