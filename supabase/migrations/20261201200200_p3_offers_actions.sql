-- P3 step 7, 3/3: the actions and reads for free delivery, the urgent surcharge and late-delivery
-- compensation (Phase 3 section 8). Tier C (money, permissions). Cards TC-P3M7-02 to TC-P3M7-06.
--
-- One server-only door, public.offers_action(session, ip, action, args), like the money door:
--   set_urgent            mark one job (or every job of one first entry) Urgent or not
--   add_free_delivery     give a customer free delivery for some workspaces ("Manage free delivery")
--   remove_free_delivery  end it early, with a reason ("Manage free delivery")
--   approve_compensation  give a suggested compensation ("Approve compensation" in the branch)
--   decline_compensation  decline it, with a reason (same)
--   save_settings         a workspace's promised time, compensation and urgent surcharge
--                         ("Manage loyalty settings": the Owner unless given to a custom role)
-- Reads, as the signed-in person: offers_job_panel, offers_customer, offers_free_delivery_for,
-- offers_settings.

-- ===========================================================================
-- Shared pieces
-- ===========================================================================

-- A money amount that may be zero (the urgent surcharge "0" means urgent with no charge).
create or replace function app.offers_amount(p_value text) returns numeric
language plpgsql immutable
set search_path = ''
as $$
begin
  if p_value is null or p_value !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' then
    perform app.jobs_fail('amount_invalid', 'Type an amount of zero or more with at most two decimals.');
  end if;
  return p_value::numeric(14, 2);
end;
$$;

-- May the caller mark this job Urgent? The same people who choose how the order is paid: anyone who
-- records money on the job or records first entries in its branch (DL-1423).
create or replace function app.offers_may_set_urgent(p_job public.jobs) returns boolean
language sql stable
set search_path = ''
as $$ select coalesce(app.money_may_choose_payment(p_job), false) $$;

-- May the caller approve or decline compensations in this branch?
create or replace function app.offers_may_decide(p_branch_id uuid) returns boolean
language sql stable
set search_path = ''
as $$ select coalesce(app.has_permission('loyalty.approve_compensation') and app.can_see_branch(p_branch_id), false) $$;

-- ===========================================================================
-- Actions
-- ===========================================================================

-- p: job_id or job_ids[] (all jobs of one first entry, in one transaction), is_urgent, reason,
--    request_key. The amount is the workspace's urgent surcharge now; it is kept on the row, so a
--    later change of the setting never changes this bill.
create or replace function app.offers_set_urgent(p jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller  record;
  v_key     uuid := app.money_key(p ->> 'request_key');
  v_urgent  boolean;
  v_reason  text := app.money_text(p ->> 'reason', 300);
  v_job     public.jobs;
  v_cur     public.urgent_surcharges;
  v_amount  numeric;
  v_jobkey  uuid;
  v_id      text;
  v_out     jsonb := '[]';
begin
  select * into v_caller from app.jobs_caller();
  if jsonb_typeof(p -> 'is_urgent') is distinct from 'boolean' then
    perform app.jobs_fail('value_invalid', 'Say whether the job is urgent.', '22023');
  end if;
  v_urgent := (p ->> 'is_urgent')::boolean;
  if p ? 'job_ids' then
    if jsonb_typeof(p -> 'job_ids') is distinct from 'array' or jsonb_array_length(p -> 'job_ids') not between 1 and 10 then
      perform app.jobs_fail('value_invalid', 'Give between one and ten jobs.', '22023');
    end if;
  elsif nullif(p ->> 'job_id', '') is null then
    perform app.jobs_fail('not_found', 'Job not found.', 'P0002');
  end if;

  for v_id in
    -- Sorted, so two calls with the same jobs lock them in the same order (no deadlock).
    select distinct x from jsonb_array_elements_text(case when p ? 'job_ids' then p -> 'job_ids' else jsonb_build_array(p ->> 'job_id') end) x
    order by x
  loop
    v_job := app.money_load_job(v_id::uuid);
    -- One key per job of the entry, so a repeat of the whole call is a repeat for each job.
    v_jobkey := case when p ? 'job_ids' then md5(v_key::text || ':' || v_job.id::text)::uuid else v_key end;
    if exists (select 1 from public.urgent_surcharges u where u.tenant_id = v_job.tenant_id and u.request_key = v_jobkey) then
      if (select u.created_by from public.urgent_surcharges u
          where u.tenant_id = v_job.tenant_id and u.request_key = v_jobkey) is distinct from v_caller.staff_id then
        perform app.jobs_fail('request_key_used', 'Refresh the page and try again.', '22023');
      end if;
      v_out := v_out || jsonb_build_object('job_id', v_job.id, 'is_urgent', v_job.is_urgent, 'repeated', true);
      continue;
    end if;
    if not app.offers_may_set_urgent(v_job) then
      perform app.jobs_fail('not_allowed', 'You cannot change whether this job is urgent.', '42501');
    end if;
    if v_job.completed_at is not null or v_job.cancelled_at is not null then
      perform app.jobs_fail('job_ended', 'This job is closed.');
    end if;
    select * into v_cur from public.urgent_surcharges u
    where u.tenant_id = v_job.tenant_id and u.job_id = v_job.id order by u.created_at desc, u.id desc limit 1;
    if coalesce(v_cur.is_urgent, false) = v_urgent then
      v_out := v_out || jsonb_build_object('job_id', v_job.id, 'is_urgent', v_urgent, 'changed', false);
      continue;
    end if;
    -- Taking a surcharge off a bill is a money change: it needs money rights on the job and a reason
    -- (DL-1424, review S1).
    if not v_urgent and coalesce(v_cur.amount, 0) > 0 then
      if not app.money_may_record(v_job) then
        perform app.jobs_fail('not_allowed', 'You cannot take the urgent surcharge off this job.', '42501');
      end if;
      if v_reason is null then
        perform app.jobs_fail('reason_required', 'Give the reason for taking off the urgent surcharge.');
      end if;
    end if;
    -- Once another job of the same bill (a trip) is Completed, changing the bill is a correction,
    -- as for the delivery fee (review S2, DL-1439).
    if exists (select 1 from public.jobs j where j.tenant_id = v_job.tenant_id
               and (j.id = app.money_bill_id(v_job) or j.trip_id = app.money_bill_id(v_job))
               and j.completed_at is not null) then
      if not (app.has_permission('money.make_correction') and app.can_see_branch(v_job.branch_id)) then
        perform app.jobs_fail('not_allowed', 'After Completed, only money corrections can change the bill.', '42501');
      end if;
      if v_reason is null then
        perform app.jobs_fail('reason_required', 'Give the reason.');
      end if;
    end if;
    select coalesce(s.urgent_surcharge_amount, 0) into v_amount from public.compensation_settings s
    where s.tenant_id = v_job.tenant_id and s.workspace_id = v_job.workspace_id;
    perform app.money_lock_branch(v_job.branch_id);
    -- clock_timestamp: two changes in one transaction still have an order (the newest row wins).
    insert into public.urgent_surcharges (tenant_id, branch_id, job_id, bill_id, is_urgent, amount, reason, business_date,
                                          request_key, created_at, created_by)
    values (v_job.tenant_id, v_job.branch_id, v_job.id, app.money_bill_id(v_job), v_urgent,
            case when v_urgent then coalesce(v_amount, 0) else 0 end, v_reason,
            app.money_open_date(v_job.tenant_id, v_job.branch_id), v_jobkey, clock_timestamp(), v_caller.staff_id);
    v_out := v_out || jsonb_build_object('job_id', v_job.id, 'is_urgent', v_urgent, 'changed', true,
                                         'amount', case when v_urgent then coalesce(v_amount, 0) else 0 end);
  end loop;
  return jsonb_build_object('jobs', v_out);
end;
$$;

-- p: customer_id, workspace_ids[], ends_at (null or absent: no end date), reason, request_key.
create or replace function app.offers_add_free_delivery(p jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller  record;
  v_key     uuid := app.money_key(p ->> 'request_key');
  v_cust    public.customers;
  v_ws      uuid[];
  v_ends    timestamptz := nullif(p ->> 'ends_at', '')::timestamptz;
  v_reason  text := app.money_text(p ->> 'reason', 300);
  v_row     public.free_delivery_entitlements;
begin
  select * into v_caller from app.jobs_caller();
  if not app.has_permission('customers.manage_free_delivery') then
    perform app.jobs_fail('not_allowed', 'You cannot manage free delivery.', '42501');
  end if;
  select * into v_row from public.free_delivery_entitlements e where e.tenant_id = v_caller.tenant_id and e.request_key = v_key;
  if v_row.id is not null then
    if v_row.created_by is distinct from v_caller.staff_id then
      perform app.jobs_fail('request_key_used', 'Refresh the page and try again.', '22023');
    end if;
    return jsonb_build_object('id', v_row.id, 'repeated', true);
  end if;
  select * into v_cust from public.customers c
  where c.tenant_id = v_caller.tenant_id and c.id = nullif(p ->> 'customer_id', '')::uuid;
  if v_cust.id is null or v_cust.status <> 'active' then
    perform app.jobs_fail('not_found', 'Customer not found.', 'P0002');
  end if;
  if jsonb_typeof(p -> 'workspace_ids') is distinct from 'array' then
    perform app.jobs_fail('workspace_required', 'Switch on at least one workspace.');
  end if;
  select coalesce(array_agg(distinct x::uuid), '{}') into v_ws from jsonb_array_elements_text(p -> 'workspace_ids') x;
  if cardinality(v_ws) = 0 then
    perform app.jobs_fail('workspace_required', 'Switch on at least one workspace.');
  end if;
  if cardinality(v_ws) > 50 or exists (select 1 from unnest(v_ws) w
                                        where not exists (select 1 from public.workspaces s
                                                          where s.tenant_id = v_caller.tenant_id and s.id = w and s.is_active)) then
    perform app.jobs_fail('workspace_invalid', 'Choose the company''s own workspaces.');
  end if;
  if v_ends is not null and (v_ends <= now() or v_ends > now() + interval '5 years') then
    perform app.jobs_fail('ends_invalid', 'The end must be in the future and within five years.');
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  perform app.offers_lock_free_delivery(v_caller.tenant_id, v_cust.id);
  insert into public.free_delivery_entitlements (tenant_id, customer_id, workspace_ids, ends_at, reason, request_key, created_by)
  values (v_caller.tenant_id, v_cust.id, v_ws, v_ends, v_reason, v_key, v_caller.staff_id)
  returning * into v_row;
  return jsonb_build_object('id', v_row.id);
end;
$$;

-- p: entitlement_id, reason.
create or replace function app.offers_remove_free_delivery(p jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller  record;
  v_row     public.free_delivery_entitlements;
  v_reason  text := app.money_text(p ->> 'reason', 300);
begin
  select * into v_caller from app.jobs_caller();
  if not app.has_permission('customers.manage_free_delivery') then
    perform app.jobs_fail('not_allowed', 'You cannot manage free delivery.', '42501');
  end if;
  select * into v_row from public.free_delivery_entitlements e
  where e.tenant_id = v_caller.tenant_id and e.id = nullif(p ->> 'entitlement_id', '')::uuid
  for update;
  if v_row.id is null then
    perform app.jobs_fail('not_found', 'Free delivery not found.', 'P0002');
  end if;
  if v_row.removed_at is not null then
    return jsonb_build_object('id', v_row.id, 'changed', false);
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  update public.free_delivery_entitlements
  set removed_at = now(), removed_by = v_caller.staff_id, removed_reason = v_reason
  where tenant_id = v_row.tenant_id and id = v_row.id;
  return jsonb_build_object('id', v_row.id, 'changed', true);
end;
$$;

-- p: compensation_id. Two approvers at once: the row lock makes the second see it already decided.
create or replace function app.offers_decide_compensation(p jsonb, p_approve boolean) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller  record;
  v_comp    public.compensations;
  v_reason  text := app.money_text(p ->> 'reason', 300);
begin
  select * into v_caller from app.jobs_caller();
  select * into v_comp from public.compensations c
  where c.tenant_id = v_caller.tenant_id and c.id = nullif(p ->> 'compensation_id', '')::uuid
  for update;
  if v_comp.id is null or not (app.offers_may_decide(v_comp.branch_id) or app.can_see_branch(v_comp.branch_id)) then
    perform app.jobs_fail('not_found', 'Compensation not found.', 'P0002');
  end if;
  if not app.offers_may_decide(v_comp.branch_id) then
    perform app.jobs_fail('not_allowed', 'You cannot approve compensation.', '42501');
  end if;
  if v_comp.status <> 'suggested' then
    perform app.jobs_fail('already_decided', 'This compensation was already decided.');
  end if;
  if p_approve then
    -- Points are given only while loyalty points are on (DL-1428, review S4).
    if v_comp.kind = 'points' and not coalesce((select s.is_loyalty_on from public.loyalty_settings s
                                                 where s.tenant_id = v_comp.tenant_id), false) then
      perform app.jobs_fail('loyalty_off', 'Loyalty points are switched off.');
    end if;
    v_comp := app.offers_give_compensation(v_comp, v_caller.staff_id);
  else
    if v_reason is null then
      perform app.jobs_fail('reason_required', 'Give the reason.');
    end if;
    update public.compensations c
    set status = 'declined', decided_by = v_caller.staff_id, decided_at = clock_timestamp(), decline_reason = v_reason
    where c.tenant_id = v_comp.tenant_id and c.id = v_comp.id
    returning * into v_comp;
  end if;
  return jsonb_build_object('id', v_comp.id, 'status', v_comp.status);
end;
$$;

-- p: workspace_id, promised_minutes, compensation_kind, compensation_points, compensation_voucher_id,
--    needs_approval, urgent_surcharge_amount.
create or replace function app.offers_save_settings(p jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller   record;
  v_row      public.compensation_settings;
  v_kind     text := coalesce(nullif(p ->> 'compensation_kind', ''), 'none');
  v_minutes  integer;
  v_points   numeric;
  v_voucher  uuid;
  v_amount   numeric;
begin
  select * into v_caller from app.jobs_caller();
  if not app.has_permission('loyalty.manage_settings') then
    perform app.jobs_fail('not_allowed', 'You cannot change these settings.', '42501');
  end if;
  select * into v_row from public.compensation_settings s
  where s.tenant_id = v_caller.tenant_id and s.workspace_id = nullif(p ->> 'workspace_id', '')::uuid
  for update;
  if v_row.id is null then
    perform app.jobs_fail('not_found', 'Workspace not found.', 'P0002');
  end if;
  if coalesce(p ->> 'promised_minutes', '') !~ '^[0-9]{1,5}$' or (p ->> 'promised_minutes')::integer not between 5 and 10080 then
    perform app.jobs_fail('minutes_invalid', 'Promised time must be between 5 minutes and 7 days.');
  end if;
  v_minutes := (p ->> 'promised_minutes')::integer;
  if v_kind not in ('none', 'points', 'voucher') then
    perform app.jobs_fail('value_invalid', 'Choose None, Points or Voucher.', '22023');
  end if;
  if v_kind = 'points' then
    v_points := app.money_amount(p ->> 'compensation_points');
    if v_points > 100000 then
      perform app.jobs_fail('points_invalid', 'Give at most 100,000 points.');
    end if;
  elsif v_kind = 'voucher' then
    select v.id into v_voucher from public.vouchers v
    where v.tenant_id = v_caller.tenant_id and v.id = nullif(p ->> 'compensation_voucher_id', '')::uuid;
    if v_voucher is null then
      perform app.jobs_fail('voucher_invalid', 'Choose one of the company''s vouchers.');
    end if;
  end if;
  if jsonb_typeof(p -> 'needs_approval') is distinct from 'boolean' then
    perform app.jobs_fail('value_invalid', 'Say whether compensation needs approval.', '22023');
  end if;
  v_amount := app.offers_amount(p ->> 'urgent_surcharge_amount');
  update public.compensation_settings s
  set promised_minutes = v_minutes, compensation_kind = v_kind, compensation_points = v_points,
      compensation_voucher_id = v_voucher, needs_approval = (p ->> 'needs_approval')::boolean,
      urgent_surcharge_amount = v_amount
  where s.tenant_id = v_row.tenant_id and s.id = v_row.id
    and (s.promised_minutes, s.compensation_kind, s.compensation_points, s.compensation_voucher_id, s.needs_approval,
         s.urgent_surcharge_amount)
        is distinct from (v_minutes, v_kind, v_points, v_voucher, (p ->> 'needs_approval')::boolean, v_amount);
  return jsonb_build_object('workspace_id', v_row.workspace_id);
end;
$$;

-- ===========================================================================
-- The server-only door
-- ===========================================================================

create or replace function public.offers_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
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
    when 'set_urgent' then v_out := app.offers_set_urgent(v);
    when 'add_free_delivery' then v_out := app.offers_add_free_delivery(v);
    when 'remove_free_delivery' then v_out := app.offers_remove_free_delivery(v);
    when 'approve_compensation' then v_out := app.offers_decide_compensation(v, true);
    when 'decline_compensation' then v_out := app.offers_decide_compensation(v, false);
    when 'save_settings' then v_out := app.offers_save_settings(v);
    else
      perform app.jobs_fail('value_invalid', 'Unknown action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  when invalid_text_representation or invalid_datetime_format or datetime_field_overflow then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$$;

comment on function public.offers_action(uuid, inet, text, jsonb) is
  'Server only: free delivery, urgent surcharge and late-delivery compensation changes, as the person of a live session.';

-- ===========================================================================
-- Reads (as the signed-in person)
-- ===========================================================================

-- The job sheet: Urgent, the surcharge, free delivery on the bill, and the compensation if any.
create or replace function public.offers_job_panel(p_job_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_job   public.jobs;
  v_bill  uuid;
  v_cur   public.urgent_surcharges;
  v_set   public.compensation_settings;
  v_comp  public.compensations;
begin
  select * into v_job from public.jobs j where j.id = p_job_id and j.tenant_id = app.current_tenant_id();
  if v_job.id is null or not app.can_see_job(v_job.branch_id, v_job.id) then
    return null;
  end if;
  v_bill := app.money_bill_id(v_job);
  select * into v_cur from public.urgent_surcharges u
  where u.tenant_id = v_job.tenant_id and u.job_id = v_job.id order by u.created_at desc, u.id desc limit 1;
  select * into v_set from public.compensation_settings s where s.tenant_id = v_job.tenant_id and s.workspace_id = v_job.workspace_id;
  select * into v_comp from public.compensations c where c.tenant_id = v_job.tenant_id and c.job_id = v_job.id;
  return jsonb_build_object(
    'job_id', v_job.id,
    'is_urgent', v_job.is_urgent,
    'surcharge', coalesce(v_cur.amount, 0),
    'bill_surcharge', app.offers_bill_surcharge(v_job.tenant_id, v_bill),
    'workspace_surcharge', coalesce(v_set.urgent_surcharge_amount, 0),
    'is_open', v_job.completed_at is null and v_job.cancelled_at is null,
    'can_set_urgent', app.offers_may_set_urgent(v_job) and v_job.completed_at is null and v_job.cancelled_at is null,
    'free_delivery', app.offers_bill_free_delivery(v_job.tenant_id, v_bill),
    'promised_minutes', v_set.promised_minutes,
    'compensation', case when v_comp.id is not null then jsonb_build_object(
        'id', v_comp.id, 'kind', v_comp.kind, 'points', v_comp.points,
        'voucher_name', (select v.name from public.vouchers v where v.tenant_id = v_comp.tenant_id and v.id = v_comp.voucher_id),
        'late_minutes', v_comp.late_minutes, 'status', v_comp.status, 'decided_at', v_comp.decided_at,
        'decided_by_name', (select s.full_name from public.staff_profiles s where s.tenant_id = v_comp.tenant_id and s.id = v_comp.decided_by),
        'can_decide', v_comp.status = 'suggested' and app.offers_may_decide(v_comp.branch_id)) end);
end;
$$;

comment on function public.offers_job_panel(uuid) is 'Urgent, surcharge, free delivery and compensation of one job. Null when the job is not visible.';

-- Customer 360: the customer's free delivery, active first, then ended.
create or replace function public.offers_customer(p_customer_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if not ((select app.permission_scope('customers.view')) = 'full' or app.has_permission('customers.manage_free_delivery'))
     or not exists (select 1 from public.customers c where c.tenant_id = v_tenant and c.id = p_customer_id) then
    return null;
  end if;
  return jsonb_build_object(
    'can_manage', app.has_permission('customers.manage_free_delivery'),
    'workspaces', coalesce((select jsonb_agg(jsonb_build_object('id', w.id, 'name', w.display_name) order by w.sort_order, w.display_name)
                            from public.workspaces w where w.tenant_id = v_tenant and w.is_active), '[]'),
    'entitlements', coalesce((select jsonb_agg(jsonb_build_object(
        'id', e.id, 'workspace_ids', to_jsonb(e.workspace_ids),
        'workspace_names', (select coalesce(jsonb_agg(w.display_name order by w.sort_order, w.display_name), '[]')
                            from public.workspaces w where w.tenant_id = e.tenant_id and w.id = any (e.workspace_ids)),
        'ends_at', e.ends_at, 'reason', e.reason, 'created_at', e.created_at,
        'created_by_name', (select s.full_name from public.staff_profiles s where s.tenant_id = e.tenant_id and s.id = e.created_by),
        'removed_at', e.removed_at, 'removed_reason', e.removed_reason,
        'removed_by_name', (select s.full_name from public.staff_profiles s where s.tenant_id = e.tenant_id and s.id = e.removed_by),
        'is_active', e.removed_at is null and (e.ends_at is null or e.ends_at > now()))
        order by (e.removed_at is null and (e.ends_at is null or e.ends_at > now())) desc, e.created_at desc)
      from public.free_delivery_entitlements e where e.tenant_id = v_tenant and e.customer_id = p_customer_id), '[]'));
end;
$$;

comment on function public.offers_customer(uuid) is 'Free delivery of one customer for Customer 360. Null when not visible.';

-- First entry: the workspaces with free delivery in force for a customer, found by mobile.
create or replace function public.offers_free_delivery_for(p_mobile text) returns uuid[]
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_digits text := regexp_replace(coalesce(p_mobile, ''), '[^0-9]', '', 'g');
begin
  if not app.has_permission('jobs.create_first_entry') or char_length(v_digits) < 8 then
    return '{}';
  end if;
  return coalesce((select array_agg(distinct w)
                   from public.customers c
                   join public.free_delivery_entitlements e on e.tenant_id = c.tenant_id and e.customer_id = c.id
                   cross join unnest(e.workspace_ids) w
                   where c.tenant_id = v_tenant and c.status = 'active' and right(c.mobile, 10) = right(v_digits, 10)
                     and e.removed_at is null and (e.ends_at is null or e.ends_at > now())), '{}');
end;
$$;

comment on function public.offers_free_delivery_for(text) is
  'Workspaces with free delivery in force for the customer with this mobile (first entry). Empty without first-entry rights.';

-- Settings: one row per workspace, the company's vouchers to choose from, and whether loyalty is on.
create or replace function public.offers_settings() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if v_tenant is null then
    return null;
  end if;
  return jsonb_build_object(
    'can_edit', app.has_permission('loyalty.manage_settings'),
    'is_loyalty_on', coalesce((select s.is_loyalty_on from public.loyalty_settings s where s.tenant_id = v_tenant), false),
    'vouchers', coalesce((select jsonb_agg(jsonb_build_object('id', v.id, 'name', v.name) order by v.name)
                          from public.vouchers v where v.tenant_id = v_tenant), '[]'),
    'workspaces', coalesce((select jsonb_agg(jsonb_build_object(
        'workspace_id', w.id, 'name', w.display_name, 'promised_minutes', s.promised_minutes,
        'compensation_kind', s.compensation_kind, 'compensation_points', s.compensation_points,
        'compensation_voucher_id', s.compensation_voucher_id, 'needs_approval', s.needs_approval,
        'urgent_surcharge_amount', s.urgent_surcharge_amount) order by w.sort_order, w.display_name)
      from public.workspaces w
      join public.compensation_settings s on s.tenant_id = w.tenant_id and s.workspace_id = w.id
      where w.tenant_id = v_tenant and w.is_active), '[]'));
end;
$$;

comment on function public.offers_settings() is 'Urgent surcharge and late-delivery settings per workspace.';

-- ===========================================================================
-- Rights
-- ===========================================================================

revoke execute on function
  app.offers_amount(text), app.offers_may_set_urgent(public.jobs), app.offers_may_decide(uuid),
  app.offers_set_urgent(jsonb), app.offers_add_free_delivery(jsonb), app.offers_remove_free_delivery(jsonb),
  app.offers_decide_compensation(jsonb, boolean), app.offers_save_settings(jsonb)
from public, anon, authenticated;

-- The reads use the two permission helpers.
grant execute on function app.offers_may_set_urgent(public.jobs), app.offers_may_decide(uuid) to authenticated, service_role;
-- The actions: only through the door.
grant execute on function
  app.offers_amount(text), app.offers_set_urgent(jsonb), app.offers_add_free_delivery(jsonb),
  app.offers_remove_free_delivery(jsonb), app.offers_decide_compensation(jsonb, boolean), app.offers_save_settings(jsonb)
to service_role;

revoke execute on function public.offers_job_panel(uuid), public.offers_customer(uuid), public.offers_free_delivery_for(text),
  public.offers_settings()
from public, anon;
grant execute on function public.offers_job_panel(uuid), public.offers_customer(uuid), public.offers_free_delivery_for(text),
  public.offers_settings()
to authenticated, service_role;

revoke execute on function public.offers_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.offers_action(uuid, inet, text, jsonb) to service_role;
