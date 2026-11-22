-- P1 jobs: fixes from the independent review of PR 9 (22 Nov 2026, head 785d075). Tier C
-- (row level security, permissions, completion rule). Tests: supabase/tests/database/77.
--
-- B1  The workspace home and every jobs read stay fast as jobs pile up. The read rule of a job is
--     now two lists worked out ONCE per query (the branches whose queue the person may view, and
--     the person's own jobs), instead of three permission functions run for every row. Today's
--     completed count reads only today's rows through a new index.
-- B2  "Only the assigned field person" (DL-012) applies when someone is on the job. A job with
--     nobody on it (external driver, service at the branch, never dispatched) falls back to the
--     switch-off rule, so it can always be completed (DL-075).
-- S1  The 13 job change functions are no longer callable by signed-in users directly: only the
--     server-only door (jobs_action) runs them, so the activity log always has the real address.
-- S2  Duplicate guard (Phase 1 sections 6.4 and 7.3): the same mobile with an open job in the same
--     workspace from the last 24 hours gives a warning listing those jobs; staff may continue with
--     a reason, which is kept in the job's history.
-- S3  After Completed, files (proof, job photos, verification photos) follow the edit window:
--     the branch manager within the company's days, the Owner any time.
-- S4  The recycle bin list shows a job's items only to people who can see the job's branch.
-- N2  Two entries for the same new mobile at the same moment reuse one customer.
-- N3  Moving back from Dispatched clears when and by whom it was dispatched.
-- N7  Adding the mobile to a "number pending" job does the same for the other jobs of its trip.
-- N8  A job that needs an address (product delivery, service at home) cannot lose it.

-- ---------------------------------------------------------------------------
-- B1: read rules worked out once per query
-- ---------------------------------------------------------------------------

-- Branches whose job queue the signed-in user may view: their visible branches when their role
-- has "View queue", otherwise none. Use as: branch_id = any ((select app.queue_branch_ids())::uuid[]).
create or replace function app.queue_branch_ids() returns uuid[]
language sql stable security definer
set search_path = ''
as $$
  select case when app.has_permission('jobs.view_queue') then app.visible_branch_ids() else '{}'::uuid[] end
$$;

comment on function app.queue_branch_ids() is
  'Branches whose job queue the signed-in user may view. Use as: branch_id = any ((select app.queue_branch_ids())::uuid[]).';

revoke execute on function app.queue_branch_ids() from public, anon;
grant execute on function app.queue_branch_ids() to authenticated, service_role;

-- The person's own jobs, each part read through its own index, with the tenant and staff id
-- worked out once (they were worked out again for every job of the company).
create or replace function app.my_job_ids() returns uuid[]
language sql stable security definer
set search_path = ''
as $$
  with me as (select app.current_tenant_id() as tenant_id, app.current_staff_id() as staff_id)
  select coalesce(array_agg(distinct x.id), '{}')
  from (
    select j.id from public.jobs j join me on j.tenant_id = me.tenant_id and j.first_entry_by = me.staff_id
    union all
    select j.id from public.jobs j join me on j.tenant_id = me.tenant_id and j.created_by = me.staff_id
    union all
    select j.id from public.jobs j join me on j.tenant_id = me.tenant_id and j.driver_staff_id = me.staff_id
    union all
    select a.job_id from public.job_assignments a join me on a.tenant_id = me.tenant_id and a.staff_id = me.staff_id
    where a.removed_at is null
  ) x
$$;

create or replace function app.own_customer_ids() returns uuid[]
language sql stable security definer
set search_path = ''
as $$
  select coalesce(array_agg(distinct j.customer_id), '{}')
  from public.jobs j
  where j.tenant_id = (select app.current_tenant_id()) and j.id in (select unnest(app.my_job_ids()))
$$;

create or replace function app.can_see_job(p_branch_id uuid, p_job_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select p_branch_id = any (app.queue_branch_ids()) or p_job_id = any (app.my_job_ids())
$$;

-- Each "(select ...)" below is worked out once per query, not once per row: the queue branches as
-- a short list, the own jobs as a hashed set (looked up in constant time), built only when a row
-- is outside the person's queue branches.
drop policy jobs_select on public.jobs;
create policy jobs_select on public.jobs for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (branch_id = any ((select app.queue_branch_ids())::uuid[]) or id in (select unnest(app.my_job_ids()))))
         or (select app.is_super_admin()));

drop policy trips_select on public.trips;
create policy trips_select on public.trips for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (branch_id = any ((select app.queue_branch_ids())::uuid[])
               or exists (select 1 from public.jobs j where j.tenant_id = trips.tenant_id and j.trip_id = trips.id)))
         or (select app.is_super_admin()));

-- Stage history, assignments and custom values follow their job: their "exists" reads the jobs
-- table under the rule above, which is now cheap (an index lookup per row and two lists per query).

-- S4: a job's items only for people who can see the job's branch. Items without a job (customer
-- addresses, notes, photos) belong to the customer, who is shared by every branch of the company.
drop policy recycle_bin_select on public.recycle_bin;
create policy recycle_bin_select on public.recycle_bin for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (select app.has_permission('jobs.restore_recycle_bin'))
          and (job_id is null
               or exists (select 1 from public.jobs j
                          where j.tenant_id = recycle_bin.tenant_id and j.id = recycle_bin.job_id
                            and j.branch_id = any ((select app.visible_branch_ids())::uuid[]))))
         or (select app.is_super_admin()));

-- Today's completed count reads only today's rows.
create index jobs_completed_idx on public.jobs (tenant_id, workspace_id, completed_at) where completed_at is not null;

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
                                 join public.staff_profiles sp on sp.tenant_id = a.tenant_id and sp.id = a.staff_id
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


-- ---------------------------------------------------------------------------
-- N2: the same new mobile saved twice at the same moment
-- ---------------------------------------------------------------------------

create or replace function app.jobs_customer_for_entry(p_tenant_id uuid, p_mobile text, p_is_number_pending boolean,
                                                       p_name text, p_source text) returns uuid
language plpgsql
set search_path = ''
as $$
declare
  v_cc     text := app.tenant_phone_country_code(p_tenant_id);
  v_mobile text;
  v_id     uuid;
begin
  if not p_is_number_pending then
    v_mobile := app.normalise_phone(p_mobile, v_cc);
    if v_mobile is null or v_mobile !~ '^[0-9]{6,15}$'
       or (regexp_replace(coalesce(v_cc, ''), '[^0-9]', '', 'g') = '91' and char_length(v_mobile) <> 10) then
      perform app.jobs_fail('mobile_invalid', 'Enter a valid mobile number.');
    end if;
    select c.id into v_id from public.customers c where c.tenant_id = p_tenant_id and c.mobile = v_mobile;
    if v_id is not null then
      v_id := app.resolve_merged_customer(p_tenant_id, v_id);
      if app.customer_status(p_tenant_id, v_id) <> 'active' then
        perform app.jobs_fail('customer_removed', 'This customer was removed. Use another number.');
      end if;
      return v_id;
    end if;
  end if;
  if nullif(btrim(p_name), '') is null then
    perform app.jobs_fail('name_required', 'Enter the customer''s name.');
  end if;
  begin
    insert into public.customers (tenant_id, mobile, name, source, created_by)
    values (p_tenant_id, v_mobile, btrim(p_name),
            case when p_source in ('walk_in', 'phone', 'whatsapp') then p_source else 'other' end,
            app.current_staff_id())
    returning id into v_id;
  exception when unique_violation then
    -- Someone saved the same new mobile at the same moment: use the customer they added.
    select c.id into v_id from public.customers c where c.tenant_id = p_tenant_id and c.mobile = v_mobile;
    if v_mobile is null or v_id is null then
      raise;
    end if;
    v_id := app.resolve_merged_customer(p_tenant_id, v_id);
  end;
  return v_id;
end;
$$;


-- ---------------------------------------------------------------------------
-- S2: duplicate guard on first entries and Quick Entry
-- ---------------------------------------------------------------------------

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
  if not v_pending then
    select coalesce(jsonb_agg(jsonb_build_object('id', j.id, 'job_number', j.job_number) order by j.created_at), '[]')
    into v_dups
    from public.jobs j
    where j.tenant_id = v_caller.tenant_id and j.customer_id = v_customer and j.workspace_id = any (v_workspaces)
      and j.completed_at is null and j.cancelled_at is null and j.created_at > now() - interval '24 hours';
    if jsonb_array_length(v_dups) > 0 and v_dup_reason is null then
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
                             case when jsonb_array_length(v_dups) > 0 then 'duplicate_continued' end,
                             case when jsonb_array_length(v_dups) > 0 then v_dup_reason end);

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

drop function public.create_quick_entry(uuid, uuid, text, boolean, text);

create or replace function public.create_quick_entry(p_button_id uuid, p_branch_id uuid, p_mobile text,
                                                     p_is_number_pending boolean, p_customer_name text,
                                                     p_duplicate_reason text default null) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_button public.quick_entry_buttons;
begin
  select * into v_button from public.quick_entry_buttons b
  where b.id = p_button_id and b.tenant_id = app.current_tenant_id() and b.is_active;
  if v_button.id is null
     or not exists (select 1 from public.quick_entry_button_branches qb
                    where qb.tenant_id = v_button.tenant_id and qb.button_id = v_button.id
                      and qb.branch_id = p_branch_id and qb.is_enabled) then
    perform app.jobs_fail('button_invalid', 'This Quick Entry button is not shown in this branch.');
  end if;
  return app.jobs_create_entry(jsonb_build_object(
    'branch_id', p_branch_id, 'workspace_ids', jsonb_build_array(v_button.workspace_id),
    'mobile', p_mobile, 'is_number_pending', coalesce(p_is_number_pending, false),
    'customer_name', p_customer_name, 'order_source', 'quick_entry', 'duplicate_reason', p_duplicate_reason,
    'needs_text', coalesce(nullif(btrim(v_button.pre_filled_note), ''), v_button.label)), v_button.id);
end;
$$;

comment on function public.create_quick_entry(uuid, uuid, text, boolean, text, text) is
  'Quick Entry: a job in the button''s workspace from a mobile number alone (or number pending). Duplicate guard applies.';


-- ---------------------------------------------------------------------------
-- B2 and N3: completing a job nobody is on; moving back from Dispatched
-- ---------------------------------------------------------------------------

create or replace function public.move_job_stage(p_job_id uuid, p_to_stage_id uuid,
                                                 p_reason_text text default null) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller    record;
  v_job       public.jobs;
  v_from      public.workspace_stages;
  v_to        public.workspace_stages;
  v_verif     public.workspace_stages;
  v_prev      uuid;
  v_scope     text := coalesce(app.permission_scope('jobs.move_stage'), 'none');
  v_own       boolean;
  v_assigned  boolean;
  v_blockers  text[];
  v_only_assigned boolean;
  v_has_field boolean;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load(p_job_id);
  v_own := v_job.id = any (app.my_job_ids());
  v_assigned := app.is_assigned_to_job(v_job.id);

  if v_job.is_pending_lead then
    perform app.jobs_fail('pending_lead', 'Confirm the lead first.');
  end if;
  if v_job.completed_at is not null or v_job.cancelled_at is not null then
    perform app.jobs_fail('job_ended', 'This job is closed.');
  end if;
  if v_job.cancel_requested_at is not null then
    perform app.jobs_fail('cancel_pending', 'A cancellation is waiting for approval.');
  end if;

  v_from := app.jobs_stage(v_job.tenant_id, v_job.stage_id);
  select * into v_to from public.workspace_stages s
  where s.tenant_id = v_job.tenant_id and s.workspace_id = v_job.workspace_id and s.id = p_to_stage_id;
  if v_to.id is null or v_to.is_hidden or v_to.id = v_from.id then
    perform app.jobs_fail('stage_invalid', 'Choose another stage of this workspace.');
  end if;
  if v_to.tag = 'cancelled' then
    perform app.jobs_fail('use_cancel', 'Use Cancel to cancel a job.');
  end if;

  if v_to.sort_order < v_from.sort_order then
    -- Back one step only, by the branch manager or the Owner (Phase 1 section 5.2).
    select s.id into v_prev from public.workspace_stages s
    where s.tenant_id = v_job.tenant_id and s.workspace_id = v_job.workspace_id and not s.is_hidden
      and s.sort_order < v_from.sort_order
    order by s.sort_order desc limit 1;
    if v_prev is distinct from v_to.id then
      perform app.jobs_fail('back_one_step', 'A job can go back one stage at a time.');
    end if;
    if not (app.is_owner() or app.manages_branch(v_job.branch_id)) then
      perform app.jobs_fail('not_allowed', 'Only the branch manager or the Owner can move a job back.', '42501');
    end if;
  else
    -- Forward: the Verification stage cannot be skipped.
    select * into v_verif from public.workspace_stages s
    where s.tenant_id = v_job.tenant_id and s.workspace_id = v_job.workspace_id and s.tag = 'verification' and not s.is_hidden;
    if v_verif.id is not null and v_from.sort_order < v_verif.sort_order and v_to.sort_order > v_verif.sort_order then
      perform app.jobs_fail('verification_required', 'This job must pass Verification first.');
    end if;
    if v_from.tag = 'verification' then
      if not app.has_permission('jobs.approve_verification') then
        perform app.jobs_fail('not_allowed', 'Only a verifier, branch manager or Owner can move past Verification.', '42501');
      end if;
      if v_job.verification_decision is distinct from 'approved' then
        perform app.jobs_fail('verification_not_approved', 'Approve the verification first.');
      end if;
    end if;
    if app.job_missing_fields(v_job.id, v_to.id) > 0 then
      perform app.jobs_fail('fields_missing', 'Fill the required fields of this job first.');
    end if;

    if v_to.tag = 'completed' then
      -- DL-012: when the company says so, only the assigned on-field person (or the driver)
      -- completes. DL-075: a job with nobody on it (an external driver, a service at the branch,
      -- never dispatched) falls back to the switch-off rule, so it can always be completed.
      select ts.is_completion_assigned_only into v_only_assigned from public.tenant_settings ts
      where ts.tenant_id = v_job.tenant_id;
      v_has_field := v_job.driver_staff_id is not null
                     or exists (select 1 from public.job_assignments a
                                where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id
                                  and a.assignment_role = 'assigned' and a.removed_at is null);
      if v_only_assigned and v_has_field then
        if not v_assigned then
          perform app.jobs_fail('assigned_only', 'Only the assigned field person can complete this job.', '42501');
        end if;
      elsif not (v_assigned or v_scope = 'full' or app.permission_scope('money.record_payment') is not distinct from 'full') then
        perform app.jobs_fail('not_allowed', 'You cannot complete this job.', '42501');
      end if;
      v_blockers := app.job_completion_blockers(v_job.id);
      if cardinality(v_blockers) > 0 then
        perform app.jobs_fail(array_to_string(v_blockers, ','), 'This job is not ready to be completed.');
      end if;
    elsif v_to.tag = 'in_progress' then
      -- "Start job" is tapped by the assigned staff (Phase 1 section 7.6).
      if not v_assigned then
        perform app.jobs_fail('assigned_only', 'Only the assigned staff can start this job.', '42501');
      end if;
    elsif v_from.tag <> 'verification' then
      if not (v_scope = 'full' or (v_scope = 'own' and v_own)) then
        perform app.jobs_fail('not_allowed', 'You cannot move this job.', '42501');
      end if;
    end if;

    if v_to.tag = 'dispatched' then
      if not app.has_permission('jobs.dispatch') then
        perform app.jobs_fail('not_allowed', 'You cannot dispatch jobs.', '42501');
      end if;
      if v_job.transport_option_id is null
         or not (v_job.external_driver_id is not null
                 or exists (select 1 from public.job_assignments a
                            where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id
                              and a.assignment_role = 'assigned' and a.removed_at is null)) then
        perform app.jobs_fail('dispatch_incomplete', 'Choose the staff (or external driver) and the transport first.');
      end if;
    end if;
  end if;

  if v_to.tag = 'on_hold' and nullif(btrim(p_reason_text), '') is null then
    perform app.jobs_fail('reason_required', 'Give a reason.');
  end if;

  update public.jobs
  set stage_id = v_to.id,
      stage_changed_at = now(),
      -- Moving back from Dispatched clears it, so the next dispatch records its own time and person.
      dispatched_at = case when v_to.tag = 'dispatched' then coalesce(dispatched_at, now())
                           when v_from.tag = 'dispatched' and v_to.sort_order < v_from.sort_order then null
                           else dispatched_at end,
      dispatched_by = case when v_to.tag = 'dispatched' then coalesce(dispatched_by, v_caller.staff_id)
                           when v_from.tag = 'dispatched' and v_to.sort_order < v_from.sort_order then null
                           else dispatched_by end,
      started_at = case when v_to.tag = 'in_progress' then coalesce(started_at, now()) else started_at end,
      completed_at = case when v_to.tag = 'completed' then now() end,
      completed_by = case when v_to.tag = 'completed' then v_caller.staff_id end,
      -- Leaving Verification backwards clears the decision, so it is taken again.
      verification_decision = case when v_from.tag = 'verification' and v_to.sort_order < v_from.sort_order then null else verification_decision end,
      verification_note = case when v_from.tag = 'verification' and v_to.sort_order < v_from.sort_order then null else verification_note end,
      verified_by = case when v_from.tag = 'verification' and v_to.sort_order < v_from.sort_order then null else verified_by end,
      verified_at = case when v_from.tag = 'verification' and v_to.sort_order < v_from.sort_order then null else verified_at end
  where id = v_job.id;
  perform app.jobs_history(v_job, 'moved', v_from.id, v_to.id, null, p_reason_text);

  -- "Verification needed" (Phase 1 section 7.10): verifiers of the branch.
  if v_to.tag = 'verification' then
    perform app.notify(v_job.tenant_id, w, 'jobs.verification_needed', jsonb_build_object('job_number', v_job.job_number),
                       'jobs', v_job.id, '/jobs/' || v_job.id)
    from app.branch_staff_with(v_job.tenant_id, v_job.branch_id, 'jobs.approve_verification') w
    where w <> v_caller.staff_id;
  end if;
end;
$$;


-- ---------------------------------------------------------------------------
-- N8: a job that needs an address keeps one
-- ---------------------------------------------------------------------------

create or replace function public.update_job_request(p_job_id uuid, p_patch jsonb) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller  record;
  v_job     public.jobs;
  v_today   date;
  v_needs   text;
  v_on      date;
  v_address uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load(p_job_id);
  if not app.jobs_can_edit(v_job) then
    perform app.jobs_fail('edit_closed', 'This job can no longer be edited by you.', '42501');
  end if;
  if p_patch ? 'needs_text' then
    v_needs := nullif(btrim(p_patch ->> 'needs_text'), '');
    if v_needs is null then
      perform app.jobs_fail('needs_required', 'Write what is needed.');
    end if;
  end if;
  if p_patch ? 'requested_on' and v_job.completed_at is null then
    v_today := app.tenant_today(v_job.tenant_id);
    v_on := (p_patch ->> 'requested_on')::date;
    if v_on is null or v_on < v_today or v_on > v_today + 14 then
      perform app.jobs_fail('date_invalid', 'The requested date must be today or within 14 days.');
    end if;
  end if;
  if p_patch ? 'address_id' then
    v_address := app.jobs_address_for_entry(v_job.tenant_id, v_job.customer_id, nullif(p_patch ->> 'address_id', '')::uuid, null);
    if v_address is null
       and (v_job.is_at_customer_home
            or exists (select 1 from public.workspaces w where w.tenant_id = v_job.tenant_id and w.id = v_job.workspace_id
                         and w.workspace_type = 'product_delivery')) then
      perform app.jobs_fail('address_required', 'Choose or add the address.');
    end if;
  end if;
  update public.jobs set
    needs_text = coalesce(v_needs, needs_text),
    requested_on = coalesce(v_on, requested_on),
    requested_window = case when p_patch ? 'requested_window' then nullif(btrim(p_patch ->> 'requested_window'), '') else requested_window end,
    address_id = case when p_patch ? 'address_id' then v_address else address_id end,
    proof_note = case when p_patch ? 'proof_note' then nullif(btrim(p_patch ->> 'proof_note'), '') else proof_note end
  where id = v_job.id;
end;
$$;


-- ---------------------------------------------------------------------------
-- N7: number pending on a trip
-- ---------------------------------------------------------------------------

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
      and customer_id = v_job.customer_id and is_number_pending;
  end if;
  update public.customers set last_job_at = greatest(coalesce(last_job_at, v_job.created_at), v_job.created_at)
  where tenant_id = v_job.tenant_id and id = v_target;
  return v_target;
end;
$$;


-- ---------------------------------------------------------------------------
-- S3: files on a completed job follow the edit window
-- ---------------------------------------------------------------------------

create or replace function public.add_job_attachment(p_job_id uuid, p_purpose text, p_storage_path text,
                                                     p_file_name text, p_mime_type text, p_size_bytes integer) returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_job    public.jobs;
  v_id     uuid;
  v_prefix text;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load(p_job_id);
  if v_job.cancelled_at is not null then
    perform app.jobs_fail('job_ended', 'This job is cancelled.');
  end if;
  -- After Completed (Phase 1 section 7.8): the branch manager within the edit window, the Owner any time.
  if v_job.completed_at is not null and not app.jobs_can_edit(v_job) then
    perform app.jobs_fail('edit_closed', 'This job is completed. Only the branch manager (for a few days) or the Owner can add files.', '42501');
  end if;
  if p_purpose not in ('job_photo', 'verification_photo', 'proof_of_delivery') then
    perform app.jobs_fail('purpose_invalid', 'Choose what the file is for.');
  end if;
  if p_purpose = 'verification_photo' and not (app.has_permission('jobs.approve_verification') or app.jobs_can_edit(v_job)) then
    perform app.jobs_fail('not_allowed', 'You cannot add this file.', '42501');
  elsif p_purpose = 'proof_of_delivery'
        and not (app.is_assigned_to_job(v_job.id) or app.is_owner() or app.manages_branch(v_job.branch_id)) then
    perform app.jobs_fail('not_allowed', 'Only the assigned staff, the branch manager or the Owner add proof.', '42501');
  elsif p_purpose = 'job_photo' and not app.jobs_can_edit(v_job) then
    perform app.jobs_fail('not_allowed', 'You cannot add photos to this job.', '42501');
  end if;
  if p_purpose = 'job_photo' and (select count(*) from public.attachments a
                                  where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.purpose = 'job_photo'
                                    and a.deleted_at is null) >= 5 then
    perform app.jobs_fail('photo_limit', 'A job can have up to 5 photos.');
  end if;
  v_prefix := v_job.tenant_id::text || '/customers/' || v_job.customer_id::text || '/jobs/' || v_job.id::text || '/';
  if p_storage_path not like v_prefix || '%' or p_storage_path like '%..%' then
    perform app.jobs_fail('path_invalid', 'The file is not in this job''s folder.', '42501');
  end if;
  insert into public.attachments (tenant_id, customer_id, job_id, purpose, storage_path, file_name, mime_type, size_bytes, created_by)
  values (v_job.tenant_id, v_job.customer_id, v_job.id, p_purpose, p_storage_path, p_file_name, p_mime_type, p_size_bytes,
          v_caller.staff_id)
  returning id into v_id;
  return v_id;
end;
$$;


-- ---------------------------------------------------------------------------
-- The server door passes the duplicate reason to Quick Entry.
-- ---------------------------------------------------------------------------

create or replace function public.jobs_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v      jsonb := coalesce(p_args, '{}'::jsonb);
  v_job  uuid;
  v_out  jsonb;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  v_job := nullif(v ->> 'job_id', '')::uuid;

  case p_action
    when 'create_first_entry' then
      v_out := public.create_first_entry(v -> 'entry');
    when 'create_quick_entry' then
      v_out := public.create_quick_entry((v ->> 'button_id')::uuid, (v ->> 'branch_id')::uuid, v ->> 'mobile',
                                         coalesce((v ->> 'is_number_pending')::boolean, false), v ->> 'customer_name',
                                         v ->> 'duplicate_reason');
    when 'confirm_pending_lead' then
      perform public.confirm_pending_lead(v_job);
    when 'move_job_stage' then
      perform public.move_job_stage(v_job, (v ->> 'stage_id')::uuid, v ->> 'reason_text');
    when 'decide_verification' then
      perform public.decide_verification(v_job, (v ->> 'approve')::boolean, v ->> 'note',
                                         coalesce(v ->> 'reject_outcome', 'cancel'));
    when 'cancel_job' then
      v_out := to_jsonb(public.cancel_job(v_job, v ->> 'reason', v ->> 'reason_text'));
    when 'decide_cancellation' then
      perform public.decide_cancellation(v_job, (v ->> 'approve')::boolean, v ->> 'note');
    when 'set_job_dispatch' then
      perform public.set_job_dispatch(v_job, v -> 'dispatch');
    when 'update_job_request' then
      perform public.update_job_request(v_job, v -> 'patch');
    when 'set_job_mobile' then
      v_out := to_jsonb(public.set_job_mobile(v_job, v ->> 'mobile'));
    when 'set_job_custom_value' then
      perform public.set_job_custom_value(v_job, (v ->> 'field_id')::uuid, v -> 'value', v ->> 'reason');
    when 'add_job_attachment' then
      v_out := to_jsonb(public.add_job_attachment(v_job, v ->> 'purpose', v ->> 'storage_path', v ->> 'file_name',
                                                  v ->> 'mime_type', (v ->> 'size_bytes')::integer));
    when 'restore_recycle_bin_item' then
      perform public.restore_recycle_bin_item((v ->> 'item_id')::uuid);
    when 'save_job_settings' then
      -- Company job rules (DL-011, DL-012): the Owner only, as for every company setting.
      if not app.is_owner() then
        perform app.jobs_fail('not_allowed', 'Only the Owner can change the job rules.', '42501');
      end if;
      update public.tenant_settings
      set pending_auto_cancel_at = (v ->> 'auto_cancel_at')::time,
          is_completion_assigned_only = (v ->> 'is_completion_assigned_only')::boolean
      where tenant_id = app.current_tenant_id();
    else
      perform app.jobs_fail('value_invalid', 'Unknown job action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
end;
$$;


-- ---------------------------------------------------------------------------
-- S1: job changes only through the server door
-- ---------------------------------------------------------------------------

revoke execute on function
  app.jobs_customer_for_entry(uuid, text, boolean, text, text), app.jobs_create_entry(jsonb, uuid)
from public, anon, authenticated;

revoke execute on function
  public.create_first_entry(jsonb), public.create_quick_entry(uuid, uuid, text, boolean, text, text),
  public.confirm_pending_lead(uuid), public.move_job_stage(uuid, uuid, text),
  public.decide_verification(uuid, boolean, text, text), public.cancel_job(uuid, text, text),
  public.decide_cancellation(uuid, boolean, text), public.set_job_dispatch(uuid, jsonb),
  public.update_job_request(uuid, jsonb), public.set_job_mobile(uuid, text),
  public.set_job_custom_value(uuid, uuid, jsonb, text),
  public.add_job_attachment(uuid, text, text, text, text, integer), public.restore_recycle_bin_item(uuid)
from public, anon, authenticated;

grant execute on function
  public.create_first_entry(jsonb), public.create_quick_entry(uuid, uuid, text, boolean, text, text),
  public.confirm_pending_lead(uuid), public.move_job_stage(uuid, uuid, text),
  public.decide_verification(uuid, boolean, text, text), public.cancel_job(uuid, text, text),
  public.decide_cancellation(uuid, boolean, text), public.set_job_dispatch(uuid, jsonb),
  public.update_job_request(uuid, jsonb), public.set_job_mobile(uuid, text),
  public.set_job_custom_value(uuid, uuid, jsonb, text),
  public.add_job_attachment(uuid, text, text, text, text, integer), public.restore_recycle_bin_item(uuid)
to service_role;
