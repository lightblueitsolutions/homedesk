-- P1 jobs 4/5: the actions on jobs (Phase 1 sections 7.2 to 7.9; Ibrahim's flow DL-010 to DL-012).
-- Tier C (permissions, stage rules, cancellation, edits after Completed, recycle bin).
--
-- Every function that changes a job is security definer: it checks, itself, that the caller is a
-- signed-in staff member of the job's tenant, holds the permission (with its scope), can see the
-- branch, and that the stage rules allow the change. Then it writes the job and the stage history
-- in the same transaction. Errors carry a short key in HINT (e.g. verification_required) that the
-- screen turns into words from the language file.

-- ---------------------------------------------------------------------------
-- Small shared pieces
-- ---------------------------------------------------------------------------

create or replace function app.jobs_fail(p_key text, p_message text, p_code text default '23514') returns void
language plpgsql
set search_path = ''
as $$
begin
  raise exception '%', p_message using errcode = p_code, hint = p_key;
end;
$$;

-- The caller's tenant and staff id, or an error.
create or replace function app.jobs_caller(out tenant_id uuid, out staff_id uuid)
language plpgsql stable
set search_path = ''
as $$
begin
  tenant_id := app.current_tenant_id();
  staff_id := app.current_staff_id();
  if tenant_id is null or staff_id is null then
    perform app.jobs_fail('not_signed_in', 'Sign in first.', '42501');
  end if;
end;
$$;

-- Loads a job of the caller's tenant that the caller may see, locked for the change.
create or replace function app.jobs_load(p_job_id uuid) returns public.jobs
language plpgsql
set search_path = ''
as $$
declare
  v_job public.jobs;
begin
  select * into v_job from public.jobs j
  where j.id = p_job_id and j.tenant_id = app.current_tenant_id()
  for update;
  if v_job.id is null or not app.can_see_job(v_job.branch_id, v_job.id) then
    perform app.jobs_fail('not_found', 'Job not found.', 'P0002');
  end if;
  return v_job;
end;
$$;

create or replace function app.jobs_stage(p_tenant_id uuid, p_stage_id uuid) returns public.workspace_stages
language sql stable
set search_path = ''
as $$
  select * from public.workspace_stages s where s.tenant_id = p_tenant_id and s.id = p_stage_id
$$;

create or replace function app.jobs_tag_stage(p_tenant_id uuid, p_workspace_id uuid, p_tag text) returns uuid
language sql stable
set search_path = ''
as $$
  select s.id from public.workspace_stages s
  where s.tenant_id = p_tenant_id and s.workspace_id = p_workspace_id and s.tag = p_tag
$$;

create or replace function app.jobs_history(p_job public.jobs, p_event text, p_from uuid, p_to uuid,
                                            p_reason text default null, p_reason_text text default null) returns void
language sql
set search_path = ''
as $$
  insert into public.job_stage_history (tenant_id, job_id, branch_id, event, from_stage_id, to_stage_id, reason, reason_text, created_by)
  values (p_job.tenant_id, p_job.id, p_job.branch_id, p_event, p_from, p_to, p_reason,
          nullif(btrim(p_reason_text), ''), app.current_staff_id())
$$;

-- Today's date in the tenant's time zone.
create or replace function app.tenant_today(p_tenant_id uuid) returns date
language sql stable
set search_path = ''
as $$
  select (now() at time zone ts.time_zone)::date from public.tenant_settings ts where ts.tenant_id = p_tenant_id
$$;

-- May the caller edit the request details of this job (Phase 1 sections 7.4 and 7.8)?
-- Before Completed: OW, BM, RC, CA (create first entries in full) or the own job's people.
-- After Completed: the Owner any time; "Edit completed jobs" within 7 days. Cancelled: never.
create or replace function app.jobs_can_edit(p_job public.jobs) returns boolean
language plpgsql stable
set search_path = ''
as $$
declare
  v_days integer;
begin
  if p_job.cancelled_at is not null then
    return false;
  end if;
  if p_job.completed_at is null then
    return app.permission_scope('jobs.create_first_entry') is not distinct from 'full'
        or app.permission_scope('jobs.move_stage') is not distinct from 'full'
        or p_job.id = any (app.my_job_ids());
  end if;
  if app.is_owner() then
    return true;
  end if;
  select ts.completed_edit_window_days into v_days from public.tenant_settings ts where ts.tenant_id = p_job.tenant_id;
  return app.has_permission('jobs.edit_completed')
     and app.can_see_branch(p_job.branch_id)
     and p_job.completed_at > now() - make_interval(days => coalesce(v_days, 7));
end;
$$;

-- ---------------------------------------------------------------------------
-- First entry and Quick Entry (Phase 1 sections 7.2, 7.3)
-- ---------------------------------------------------------------------------

-- Finds the customer for a mobile (following merges) or adds one. Number pending: always a new
-- customer without a mobile. Runs inside the reviewed first-entry function (trusted), so a field
-- staff member can add the customer of their own request (T5 note).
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
  insert into public.customers (tenant_id, mobile, name, source, created_by)
  values (p_tenant_id, v_mobile, btrim(p_name),
          case when p_source in ('walk_in', 'phone', 'whatsapp') then p_source else 'other' end,
          app.current_staff_id())
  returning id into v_id;
  return v_id;
end;
$$;

-- The address for the job: an existing address of the customer, or a new one added to them.
create or replace function app.jobs_address_for_entry(p_tenant_id uuid, p_customer_id uuid, p_address_id uuid,
                                                      p_new jsonb) returns uuid
language plpgsql
set search_path = ''
as $$
declare
  v_id uuid;
begin
  if p_address_id is not null then
    select a.id into v_id from public.customer_addresses a
    where a.tenant_id = p_tenant_id and a.id = p_address_id
      and a.customer_id = p_customer_id and a.deleted_at is null and a.erased_at is null;
    if v_id is null then
      perform app.jobs_fail('address_invalid', 'Choose one of this customer''s addresses.');
    end if;
    return v_id;
  end if;
  if p_new is null or nullif(btrim(p_new ->> 'address_text'), '') is null then
    return null;
  end if;
  insert into public.customer_addresses
    (tenant_id, customer_id, label, label_text, address_text, map_link, landmark, pin_code, latitude, longitude, is_default, created_by)
  values
    (p_tenant_id, p_customer_id, coalesce(nullif(p_new ->> 'label', ''), 'home'), nullif(btrim(p_new ->> 'label_text'), ''),
     btrim(p_new ->> 'address_text'), nullif(btrim(p_new ->> 'map_link'), ''),
     nullif(btrim(p_new ->> 'landmark'), ''), nullif(btrim(p_new ->> 'pin_code'), ''),
     nullif(p_new ->> 'latitude', '')::numeric, nullif(p_new ->> 'longitude', '')::numeric,
     not exists (select 1 from public.customer_addresses x
                 where x.tenant_id = p_tenant_id and x.customer_id = p_customer_id and x.is_default),
     app.current_staff_id())
  returning id into v_id;
  return v_id;
end;
$$;

-- Next job number of a workspace: prefix plus 6 digits, taken under a row lock.
create or replace function app.jobs_next_number(p_tenant_id uuid, p_workspace_id uuid) returns text
language plpgsql
set search_path = ''
as $$
declare
  v_next   integer;
  v_prefix text;
begin
  insert into public.job_number_counters (tenant_id, workspace_id, last_number)
  values (p_tenant_id, p_workspace_id, 1)
  on conflict (tenant_id, workspace_id) do update set last_number = public.job_number_counters.last_number + 1
  returning last_number into v_next;
  select w.job_number_prefix into v_prefix from public.workspaces w where w.tenant_id = p_tenant_id and w.id = p_workspace_id;
  return v_prefix || '-' || lpad(v_next::text, 6, '0');
end;
$$;

-- The shared body of First entry and Quick Entry. p_entry fields:
--   branch_id, workspace_ids[], mobile, is_number_pending, customer_name, address_id, new_address{},
--   is_at_customer_home, order_source, requested_on, requested_window, needs_text,
--   is_deferred, defer_reason, defer_reason_text, defer_offer, call_back_on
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

    perform app.jobs_history(v_job, case when v_is_lead then 'pending_entered' else 'entered' end, null, v_job.stage_id);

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

create or replace function public.create_first_entry(p_entry jsonb) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(p_entry ->> 'order_source', '') = 'quick_entry' then
    perform app.jobs_fail('source_invalid', 'Use the Quick Entry button for a Quick Entry.');
  end if;
  return app.jobs_create_entry(p_entry, null);
end;
$$;

comment on function public.create_first_entry(jsonb) is
  'Records a new request: one job per workspace switched on (a trip when more than one). Pending lead when the workspace asks for it.';

create or replace function public.create_quick_entry(p_button_id uuid, p_branch_id uuid, p_mobile text,
                                                     p_is_number_pending boolean, p_customer_name text) returns jsonb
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
    'customer_name', p_customer_name, 'order_source', 'quick_entry',
    'needs_text', coalesce(nullif(btrim(v_button.pre_filled_note), ''), v_button.label)), v_button.id);
end;
$$;

comment on function public.create_quick_entry(uuid, uuid, text, boolean, text) is
  'Quick Entry: a job in the button''s workspace from a mobile number alone (or number pending).';

-- ---------------------------------------------------------------------------
-- Pending lead -> order (Ibrahim's flow): staff called the customer and confirmed.
-- ---------------------------------------------------------------------------

create or replace function public.confirm_pending_lead(p_job_id uuid) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_job    public.jobs;
  v_scope     text := coalesce(app.permission_scope('jobs.move_stage'), 'none');
  v_new    uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load(p_job_id);
  if not v_job.is_pending_lead or v_job.cancelled_at is not null then
    perform app.jobs_fail('not_pending', 'This request is no longer a pending lead.');
  end if;
  if not (v_scope = 'full' or (v_scope = 'own' and v_job.id = any (app.my_job_ids()))) then
    perform app.jobs_fail('not_allowed', 'You cannot confirm this lead.', '42501');
  end if;
  v_new := app.jobs_tag_stage(v_job.tenant_id, v_job.workspace_id, 'new');
  update public.jobs set is_pending_lead = false, stage_id = v_new, stage_changed_at = now()
  where id = v_job.id;
  perform app.jobs_history(v_job, 'confirmed', null, v_new);
end;
$$;

-- ---------------------------------------------------------------------------
-- Stage moves (Phase 1 sections 5.2 and 7.6)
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
      -- DL-012: when the company says so, only the assigned on-field person completes.
      select ts.is_completion_assigned_only into v_only_assigned from public.tenant_settings ts
      where ts.tenant_id = v_job.tenant_id;
      if v_only_assigned then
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
      dispatched_at = case when v_to.tag = 'dispatched' then coalesce(dispatched_at, now()) else dispatched_at end,
      dispatched_by = case when v_to.tag = 'dispatched' then coalesce(dispatched_by, v_caller.staff_id) else dispatched_by end,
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

-- Verifier decision (Phase 1 section 7.6). Approve needs a verification photo. Reject either
-- cancels the job ("Verification rejected") or sends it back to New, as staff choose.
create or replace function public.decide_verification(p_job_id uuid, p_approve boolean, p_note text default null,
                                                      p_reject_outcome text default 'cancel') returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_job    public.jobs;
  v_stage  public.workspace_stages;
  v_new    uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load(p_job_id);
  if not app.has_permission('jobs.approve_verification') then
    perform app.jobs_fail('not_allowed', 'Only a verifier, branch manager or Owner can decide.', '42501');
  end if;
  v_stage := app.jobs_stage(v_job.tenant_id, v_job.stage_id);
  if v_stage.tag is distinct from 'verification' or v_job.cancelled_at is not null or v_job.completed_at is not null then
    perform app.jobs_fail('not_in_verification', 'This job is not waiting for verification.');
  end if;
  if p_approve then
    if not exists (select 1 from public.attachments a
                   where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.purpose = 'verification_photo'
                     and a.deleted_at is null and a.erased_at is null) then
      perform app.jobs_fail('photo_required', 'Add the verification photo first.');
    end if;
    update public.jobs set verification_decision = 'approved', verification_note = nullif(btrim(p_note), ''),
                           verified_by = v_caller.staff_id, verified_at = now()
    where id = v_job.id;
    perform app.jobs_history(v_job, 'verification_approved', v_stage.id, v_stage.id, null, p_note);
    return;
  end if;

  if nullif(btrim(p_note), '') is null then
    perform app.jobs_fail('reason_required', 'Give the reason for rejecting.');
  end if;
  perform app.jobs_history(v_job, 'verification_rejected', v_stage.id, v_stage.id, null, p_note);
  if p_reject_outcome = 'back_to_new' then
    v_new := app.jobs_tag_stage(v_job.tenant_id, v_job.workspace_id, 'new');
    update public.jobs set stage_id = v_new, stage_changed_at = now(),
                           verification_decision = null, verification_note = null, verified_by = null, verified_at = null
    where id = v_job.id;
    perform app.jobs_history(v_job, 'moved', v_stage.id, v_new, 'verification_rejected', p_note);
  elsif p_reject_outcome = 'cancel' then
    perform app.jobs_do_cancel(v_job, 'verification_rejected', p_note, 'cancelled');
  else
    perform app.jobs_fail('outcome_invalid', 'Choose Cancel or Back to New.');
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- Cancellation (Phase 1 section 7.7) and the daily auto-cancel (Ibrahim, DL-011)
-- ---------------------------------------------------------------------------

create or replace function app.jobs_do_cancel(p_job public.jobs, p_reason text, p_reason_text text, p_event text) returns void
language plpgsql
set search_path = ''
as $$
declare
  v_cancelled uuid := app.jobs_tag_stage(p_job.tenant_id, p_job.workspace_id, 'cancelled');
begin
  update public.jobs
  set stage_id = v_cancelled, is_pending_lead = false, stage_changed_at = now(),
      cancelled_at = now(), cancelled_by = app.current_staff_id(),
      cancel_reason = p_reason, cancel_reason_text = nullif(btrim(p_reason_text), '')
  where tenant_id = p_job.tenant_id and id = p_job.id;
  perform app.jobs_history(p_job, p_event, p_job.stage_id, v_cancelled, p_reason, p_reason_text);
  -- "Job cancelled" to the assigned and accompanying staff (Phase 1 section 7.10).
  perform app.notify(p_job.tenant_id, a.staff_id, 'jobs.job_cancelled', jsonb_build_object('job_number', p_job.job_number),
                     'jobs', p_job.id, '/jobs/' || p_job.id)
  from public.job_assignments a
  where a.tenant_id = p_job.tenant_id and a.job_id = p_job.id and a.removed_at is null
    and a.staff_id is distinct from app.current_staff_id();
end;
$$;

create or replace function public.cancel_job(p_job_id uuid, p_reason text, p_reason_text text default null) returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller  record;
  v_job     public.jobs;
  v_scope   text := coalesce(app.permission_scope('jobs.cancel'), 'none');
  v_control text;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load(p_job_id);
  if not (v_scope = 'full' or (v_scope = 'own' and v_job.id = any (app.my_job_ids()))) then
    perform app.jobs_fail('not_allowed', 'You cannot cancel this job.', '42501');
  end if;
  if v_job.completed_at is not null or v_job.cancelled_at is not null then
    perform app.jobs_fail('job_ended', 'This job is closed.');
  end if;
  if v_job.cancel_requested_at is not null then
    perform app.jobs_fail('cancel_pending', 'A cancellation is already waiting for approval.');
  end if;
  if p_reason is null or p_reason not in ('customer_cancelled', 'not_reachable', 'verification_rejected', 'duplicate',
                                          'out_of_service_area', 'other') then
    perform app.jobs_fail('reason_required', 'Choose a reason.');
  end if;
  if p_reason = 'other' and nullif(btrim(p_reason_text), '') is null then
    perform app.jobs_fail('reason_required', 'Write the reason.');
  end if;

  select ts.cancellation_control into v_control from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id;
  -- A pending lead was never an order: it is cancelled straight away. Otherwise, when the company
  -- needs in-app approval and the caller is not an approver, the job waits as "Cancel requested".
  if v_control = 'needs_approval' and not v_job.is_pending_lead and not app.has_permission('jobs.approve_cancellation') then
    update public.jobs set cancel_requested_at = now(), cancel_requested_by = v_caller.staff_id,
                           cancel_reason = p_reason, cancel_reason_text = nullif(btrim(p_reason_text), '')
    where id = v_job.id;
    perform app.jobs_history(v_job, 'cancel_requested', v_job.stage_id, v_job.stage_id, p_reason, p_reason_text);
    perform app.notify(v_job.tenant_id, w, 'jobs.cancel_requested', jsonb_build_object('job_number', v_job.job_number),
                       'jobs', v_job.id, '/jobs/' || v_job.id)
    from app.branch_staff_with(v_job.tenant_id, v_job.branch_id, 'jobs.approve_cancellation') w
    where w <> v_caller.staff_id;
    return 'requested';
  end if;
  perform app.jobs_do_cancel(v_job, p_reason, p_reason_text, 'cancelled');
  return 'cancelled';
end;
$$;

create or replace function public.decide_cancellation(p_job_id uuid, p_approve boolean, p_note text default null) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_job    public.jobs;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load(p_job_id);
  if not app.has_permission('jobs.approve_cancellation') or not app.can_see_branch(v_job.branch_id) then
    perform app.jobs_fail('not_allowed', 'You cannot decide cancellations.', '42501');
  end if;
  if v_job.cancel_requested_at is null or v_job.cancelled_at is not null then
    perform app.jobs_fail('no_request', 'No cancellation is waiting for this job.');
  end if;
  if p_approve then
    perform app.jobs_do_cancel(v_job, v_job.cancel_reason, v_job.cancel_reason_text, 'cancelled');
  else
    update public.jobs set cancel_requested_at = null, cancel_requested_by = null, cancel_reason = null, cancel_reason_text = null
    where id = v_job.id;
    perform app.jobs_history(v_job, 'cancel_rejected', v_job.stage_id, v_job.stage_id, null, p_note);
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- Dispatch details (Phase 1 section 8.2): staff, team, lead worker and transport. The field
-- module builds the dispatch panel on this. For a trip, every job of the trip gets the same.
-- ---------------------------------------------------------------------------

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

-- ---------------------------------------------------------------------------
-- Request details, mobile for "number pending", custom values, job files (sections 7.3, 7.4, 7.8)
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

-- "Walk-in, number pending": add the mobile. If the number already belongs to a customer, the job
-- moves to that customer (one customer per mobile); otherwise the walk-in customer gets it.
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
  update public.customers set last_job_at = greatest(coalesce(last_job_at, v_job.created_at), v_job.created_at)
  where tenant_id = v_job.tenant_id and id = v_target;
  return v_target;
end;
$$;

-- Sets (or clears, with a reason) one custom field value. A cleared value goes to the recycle bin.
create or replace function public.set_job_custom_value(p_job_id uuid, p_field_id uuid, p_value jsonb,
                                                       p_reason text default null) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_job    public.jobs;
  v_field  public.workspace_custom_fields;
  v_row    public.job_custom_values;
  v_text   text;
  v_number numeric;
  v_date   date;
  v_bool   boolean;
  v_attach uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load(p_job_id);
  if not app.jobs_can_edit(v_job) then
    perform app.jobs_fail('edit_closed', 'This job can no longer be edited by you.', '42501');
  end if;
  select * into v_field from public.workspace_custom_fields f
  where f.tenant_id = v_job.tenant_id and f.id = p_field_id and f.workspace_id = v_job.workspace_id and f.is_active;
  if v_field.id is null then
    perform app.jobs_fail('field_invalid', 'This field is not on this job sheet.');
  end if;
  if not app.has_permission('jobs.view_queue') and not v_field.is_visible_to_field then
    perform app.jobs_fail('not_allowed', 'You cannot change this field.', '42501');
  end if;
  select * into v_row from public.job_custom_values v
  where v.tenant_id = v_job.tenant_id and v.job_id = v_job.id and v.field_id = v_field.id for update;

  if p_value is null or p_value = 'null'::jsonb or (jsonb_typeof(p_value) = 'string' and btrim(p_value #>> '{}') = '') then
    if v_row.id is null or v_row.deleted_at is not null then
      return;
    end if;
    if nullif(btrim(p_reason), '') is null then
      perform app.jobs_fail('reason_required', 'Give a reason to clear this value.');
    end if;
    update public.job_custom_values set deleted_at = now(), deleted_by = v_caller.staff_id, delete_reason = btrim(p_reason)
    where id = v_row.id;
    return;
  end if;

  begin
    case v_field.field_type
      when 'text' then v_text := left(btrim(p_value #>> '{}'), 200);
      when 'long_text' then v_text := btrim(p_value #>> '{}');
      when 'number' then v_number := (p_value #>> '{}')::numeric;
      when 'money' then
        v_number := (p_value #>> '{}')::numeric;
        if v_number < 0 or v_number <> round(v_number, 2) then raise exception 'bad'; end if;
      when 'date' then v_date := (p_value #>> '{}')::date;
      when 'toggle' then v_bool := (p_value #>> '{}')::boolean;
      when 'dropdown' then
        v_text := p_value #>> '{}';
        if not (v_text = any (v_field.options)) then raise exception 'bad'; end if;
      when 'photo' then
        v_attach := (p_value #>> '{}')::uuid;
        if not exists (select 1 from public.attachments a where a.tenant_id = v_job.tenant_id and a.id = v_attach
                       and a.job_id = v_job.id and a.deleted_at is null and a.erased_at is null) then
          raise exception 'bad';
        end if;
    end case;
  exception when others then
    perform app.jobs_fail('value_invalid', 'This value does not fit the field.');
  end;

  if v_row.id is null then
    insert into public.job_custom_values (tenant_id, job_id, field_id, value_text, value_number, value_date, value_bool,
                                          value_attachment_id, created_by)
    values (v_job.tenant_id, v_job.id, v_field.id, v_text, v_number, v_date, v_bool, v_attach, v_caller.staff_id);
  else
    update public.job_custom_values set value_text = v_text, value_number = v_number, value_date = v_date,
                                        value_bool = v_bool, value_attachment_id = v_attach,
                                        deleted_at = null, deleted_by = null, delete_reason = null
    where id = v_row.id;
  end if;
end;
$$;

-- Records a file already uploaded to the job's folder: a job photo (up to 5 at first entry), the
-- verification photo or a proof of delivery photo.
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
-- Recycle bin restore (Phase 1 section 7.9): Owner and branch managers, within 90 days.
-- ---------------------------------------------------------------------------

create or replace function public.restore_recycle_bin_item(p_item_id uuid) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_item   public.recycle_bin;
  v_erased timestamptz;
  v_count  integer;
begin
  select * into v_caller from app.jobs_caller();
  if not app.has_permission('jobs.restore_recycle_bin') then
    perform app.jobs_fail('not_allowed', 'You cannot restore deleted items.', '42501');
  end if;
  select * into v_item from public.recycle_bin rb where rb.id = p_item_id and rb.tenant_id = v_caller.tenant_id for update;
  if v_item.id is null or v_item.restored_at is not null then
    perform app.jobs_fail('not_found', 'Item not found.', 'P0002');
  end if;
  if v_item.job_id is not null
     and not exists (select 1 from public.jobs j where j.tenant_id = v_item.tenant_id and j.id = v_item.job_id
                     and app.can_see_branch(j.branch_id)) then
    perform app.jobs_fail('not_found', 'Item not found.', 'P0002');
  end if;
  if v_item.deleted_at < now() - interval '90 days' then
    perform app.jobs_fail('too_old', 'Items can be restored for 90 days only.');
  end if;
  if v_item.customer_id is not null and app.customer_status(v_item.tenant_id, v_item.customer_id) is distinct from 'active' then
    perform app.jobs_fail('customer_removed', 'This customer was merged or removed.');
  end if;
  if v_item.record_table = 'job_custom_values' then
    update public.job_custom_values set deleted_at = null, deleted_by = null, delete_reason = null
    where tenant_id = v_item.tenant_id and id = v_item.record_id and deleted_at is not null;
  else
    execute format('select erased_at from public.%I where tenant_id = $1 and id = $2', v_item.record_table)
      into v_erased using v_item.tenant_id, v_item.record_id;
    if v_erased is not null then
      perform app.jobs_fail('erased', 'This item was erased and cannot come back.');
    end if;
    execute format('update public.%I set deleted_at = null, deleted_by = null, delete_reason = null
                    where tenant_id = $1 and id = $2 and deleted_at is not null', v_item.record_table)
      using v_item.tenant_id, v_item.record_id;
  end if;
  get diagnostics v_count = row_count;
  if v_count = 0 then
    perform app.jobs_fail('not_found', 'Item not found.', 'P0002');
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- Reads for the screens. Security invoker: they run as the signed-in user, so row level
-- security decides what they contain.
-- ---------------------------------------------------------------------------

-- The workspace home (Ibrahim's requirement 3 and 4): pending leads (oldest first), every other
-- open stage, and each job with its two clock starts (first entry and last stage change).
-- Completed and cancelled jobs are not on it; only today's completed count.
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
      join public.tenant_settings ts on ts.tenant_id = j.tenant_id
      where j.tenant_id = (select app.current_tenant_id()) and j.workspace_id = p_workspace_id
        and (p_branch_id is null or j.branch_id = p_branch_id)
        and j.completed_at is not null
        and (j.completed_at at time zone ts.time_zone)::date = (now() at time zone ts.time_zone)::date)
  )
$$;

-- One job sheet: the job, its stages, history, team, custom fields and what still blocks Completed.
create or replace function public.job_sheet(p_job_id uuid) returns jsonb
language sql stable
security invoker
set search_path = ''
as $$
  select jsonb_build_object(
    'job', to_jsonb(j) - 'tenant_id',
    'workspace', (select jsonb_build_object('id', w.id, 'name', w.display_name, 'type', w.workspace_type,
                                            'proof_of_delivery', w.proof_of_delivery, 'is_team_allowed', w.is_team_allowed,
                                            'is_lead_worker_used', w.is_lead_worker_used)
                  from public.workspaces w where w.tenant_id = j.tenant_id and w.id = j.workspace_id),
    'branch_name', (select b.name from public.branches b where b.tenant_id = j.tenant_id and b.id = j.branch_id),
    'customer', (select jsonb_build_object('id', c.id, 'name', c.name, 'mobile', c.mobile, 'status', c.status)
                 from public.customers c where c.tenant_id = j.tenant_id and c.id = j.customer_id),
    'address', (select jsonb_build_object('id', a.id, 'address_text', a.address_text, 'landmark', a.landmark,
                                          'pin_code', a.pin_code, 'map_link', a.map_link,
                                          'latitude', a.latitude, 'longitude', a.longitude)
                from public.customer_addresses a where a.tenant_id = j.tenant_id and a.id = j.address_id and a.erased_at is null),
    'stages', (select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'tag', s.tag, 'colour', s.colour,
                                                   'sort_order', s.sort_order, 'is_hidden', s.is_hidden) order by s.sort_order)
               from public.workspace_stages s where s.tenant_id = j.tenant_id and s.workspace_id = j.workspace_id),
    'history', coalesce((select jsonb_agg(jsonb_build_object('event', h.event, 'from_stage_id', h.from_stage_id,
                                                              'to_stage_id', h.to_stage_id, 'reason', h.reason,
                                                              'reason_text', h.reason_text, 'at', h.created_at,
                                                              'by', (select sp.full_name from public.staff_profiles sp
                                                                     where sp.tenant_id = h.tenant_id and sp.id = h.created_by))
                                           order by h.created_at, h.id)
                         from public.job_stage_history h where h.tenant_id = j.tenant_id and h.job_id = j.id), '[]'::jsonb),
    'team', coalesce((select jsonb_agg(jsonb_build_object('staff_id', a.staff_id, 'role', a.assignment_role,
                                                          'is_lead_worker', a.is_lead_worker,
                                                          'name', (select sp.full_name from public.staff_profiles sp
                                                                   where sp.tenant_id = a.tenant_id and sp.id = a.staff_id))
                                       order by a.assignment_role, a.created_at)
                      from public.job_assignments a where a.tenant_id = j.tenant_id and a.job_id = j.id and a.removed_at is null), '[]'::jsonb),
    'fields', coalesce((select jsonb_agg(jsonb_build_object('id', f.id, 'label', f.label, 'type', f.field_type, 'options', f.options,
                                                            'required_before_stage_id', f.required_before_stage_id,
                                                            'value', (select coalesce(to_jsonb(v.value_text), to_jsonb(v.value_number),
                                                                                      to_jsonb(v.value_date), to_jsonb(v.value_bool),
                                                                                      to_jsonb(v.value_attachment_id))
                                                                      from public.job_custom_values v
                                                                      where v.tenant_id = j.tenant_id and v.job_id = j.id
                                                                        and v.field_id = f.id and v.deleted_at is null))
                                         order by f.sort_order, f.label)
                        from public.workspace_custom_fields f
                        where f.tenant_id = j.tenant_id and f.workspace_id = j.workspace_id and f.is_active
                          and ((select app.has_permission('jobs.view_queue')) or f.is_visible_to_field)), '[]'::jsonb),
    'files', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'purpose', a.purpose, 'file_name', a.file_name,
                                                           'storage_path', a.storage_path, 'at', a.created_at) order by a.created_at)
                       from public.attachments a where a.tenant_id = j.tenant_id and a.job_id = j.id
                         and a.deleted_at is null and a.erased_at is null), '[]'::jsonb),
    'trip_jobs', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'job_number', t.job_number) order by t.job_number)
                           from public.jobs t where t.tenant_id = j.tenant_id and t.trip_id = j.trip_id and t.id <> j.id), '[]'::jsonb),
    'completion_blockers', to_jsonb(app.job_completion_blockers(j.id)),
    'can_edit', app.jobs_can_edit(j)
  )
  from public.jobs j
  where j.tenant_id = (select app.current_tenant_id()) and j.id = p_job_id
$$;

-- ---------------------------------------------------------------------------
-- Rights. Lock everything down, then grant back what signed-in users call.
-- ---------------------------------------------------------------------------

revoke execute on function
  app.my_job_ids(), app.own_customer_ids(), app.can_see_job(uuid, uuid), app.is_assigned_to_job(uuid),
  app.job_queue_watchers(uuid, uuid), app.branch_staff_with(uuid, uuid, text),
  app.job_missing_fields(uuid, uuid), app.job_money_blockers(uuid), app.job_completion_blockers(uuid),
  app.tg_workspaces_type_locked(), app.tg_workspace_stages_open_jobs(), app.tg_recycle_bin_register(),
  app.tg_jobs_close_trip(), app.tg_attachments_job_guard(),
  app.jobs_fail(text, text, text), app.jobs_caller(), app.jobs_load(uuid), app.jobs_stage(uuid, uuid),
  app.jobs_tag_stage(uuid, uuid, text), app.jobs_history(public.jobs, text, uuid, uuid, text, text),
  app.tenant_today(uuid), app.jobs_can_edit(public.jobs),
  app.jobs_customer_for_entry(uuid, text, boolean, text, text), app.jobs_address_for_entry(uuid, uuid, uuid, jsonb),
  app.jobs_next_number(uuid, uuid), app.jobs_create_entry(jsonb, uuid), app.jobs_do_cancel(public.jobs, text, text, text)
from public, anon, authenticated;

-- Called by row level security, guards and the screen reads as the signed-in user.
grant execute on function
  app.my_job_ids(), app.own_customer_ids(), app.can_see_job(uuid, uuid), app.is_assigned_to_job(uuid),
  app.job_missing_fields(uuid, uuid), app.job_money_blockers(uuid), app.job_completion_blockers(uuid),
  app.jobs_can_edit(public.jobs), app.tg_attachments_job_guard()
to authenticated;
grant execute on all functions in schema app to service_role;

revoke execute on function
  public.create_first_entry(jsonb), public.create_quick_entry(uuid, uuid, text, boolean, text),
  public.confirm_pending_lead(uuid), public.move_job_stage(uuid, uuid, text),
  public.decide_verification(uuid, boolean, text, text), public.cancel_job(uuid, text, text),
  public.decide_cancellation(uuid, boolean, text), public.set_job_dispatch(uuid, jsonb),
  public.update_job_request(uuid, jsonb), public.set_job_mobile(uuid, text),
  public.set_job_custom_value(uuid, uuid, jsonb, text),
  public.add_job_attachment(uuid, text, text, text, text, integer), public.restore_recycle_bin_item(uuid),
  public.workspace_board(uuid, uuid), public.job_sheet(uuid)
from public, anon;

grant execute on function
  public.create_first_entry(jsonb), public.create_quick_entry(uuid, uuid, text, boolean, text),
  public.confirm_pending_lead(uuid), public.move_job_stage(uuid, uuid, text),
  public.decide_verification(uuid, boolean, text, text), public.cancel_job(uuid, text, text),
  public.decide_cancellation(uuid, boolean, text), public.set_job_dispatch(uuid, jsonb),
  public.update_job_request(uuid, jsonb), public.set_job_mobile(uuid, text),
  public.set_job_custom_value(uuid, uuid, jsonb, text),
  public.add_job_attachment(uuid, text, text, text, text, integer), public.restore_recycle_bin_item(uuid),
  public.workspace_board(uuid, uuid), public.job_sheet(uuid)
to authenticated, service_role;
