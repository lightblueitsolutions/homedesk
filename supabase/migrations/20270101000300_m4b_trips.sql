-- M4B, card TC-P22M4-02 (DL-5910..5912). A trip goes out as one (Phase 1 sections 7.1 and 7.5).
-- 1. Sending out one order of a trip sends out every order of it, or none: an order that may not go
--    yet is named, so the person can put it right.
-- 2. The trip has a page of its own: its orders, its crew and one total (public.trip_sheet).
-- No table changes and no existing row changes.

-- ---------------------------------------------------------------- where one order of a trip stands
-- 'ended'    completed or cancelled
-- 'out'      sent out already
-- 'stays'    not up for sending out: a lead to confirm, kept for later, a cancellation asked for,
--            on hold, or a workspace that has no such stage
-- 'verify'   the verification must be approved first
-- 'verified' approved, but only someone who may approve verifications moves it on, and the caller may not
-- 'details'  details that must be filled first
-- 'bill'     a product order whose bill is not entered yet (DL-5701)
-- 'ready'    may go
create function app.trip_order_state(p_job public.jobs) returns text
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_at     public.workspace_stages;
  v_out    public.workspace_stages;
  v_verify integer;
begin
  if p_job.completed_at is not null or p_job.cancelled_at is not null then
    return 'ended';
  end if;
  if p_job.is_pending_lead or p_job.is_deferred or p_job.cancel_requested_at is not null then
    return 'stays';
  end if;
  select * into v_at from public.workspace_stages s where s.tenant_id = p_job.tenant_id and s.id = p_job.stage_id;
  select * into v_out from public.workspace_stages s
  where s.tenant_id = p_job.tenant_id and s.workspace_id = p_job.workspace_id and s.tag = 'dispatched' and not s.is_hidden
  order by s.sort_order limit 1;
  if v_at.tag in ('dispatched', 'in_progress') or v_at.sort_order >= v_out.sort_order then
    return 'out';
  end if;
  if v_out.id is null or v_at.id is null or v_at.tag = 'on_hold' then
    return 'stays';
  end if;
  select s.sort_order into v_verify from public.workspace_stages s
  where s.tenant_id = p_job.tenant_id and s.workspace_id = p_job.workspace_id and s.tag = 'verification' and not s.is_hidden;
  if (v_at.tag = 'verification' and p_job.verification_decision is distinct from 'approved') or v_at.sort_order < v_verify then
    return 'verify';
  end if;
  if app.job_missing_fields(p_job.id, v_out.id) > 0 then
    return 'details';
  end if;
  if app.money_is_product(p_job) and 'invoice_missing' = any (app.job_money_blockers(p_job.id)) then
    return 'bill';
  end if;
  if v_at.tag = 'verification' and not coalesce(app.has_permission('jobs.approve_verification'), false) then
    return 'verified';
  end if;
  return 'ready';
end;
$$;

-- ---------------------------------------------------------------- one dispatch for the whole trip
-- Every order of a trip is held in one fixed sequence, so two people never wait for each other.
create function app.trip_lock(p_job_id uuid) returns void
language plpgsql security definer
set search_path = ''
as $$
begin
  perform 1 from public.jobs j
  where j.tenant_id = app.current_tenant_id()
    and (j.id = p_job_id
         or j.trip_id = (select o.trip_id from public.jobs o where o.tenant_id = app.current_tenant_id() and o.id = p_job_id))
  order by j.id
  for update;
end;
$$;

-- Sends out what is left of a trip after one of its orders went out. An order that may not go stops
-- everything: its number travels with the refusal.
create function app.trip_send_rest(p_job public.jobs) returns integer
language plpgsql security definer
set search_path = ''
as $$
declare
  v_other public.jobs;
  v_stage uuid;
  v_sent  integer := 0;
  v_state text;
  v_hint  text;
  v_text  text;
  v_at    text;
begin
  if p_job.trip_id is null or coalesce(current_setting('homedesk.trip_sending', true), '') = 'on' then
    return 0;
  end if;
  perform set_config('homedesk.trip_sending', 'on', true);
  for v_other in
    select j.* from public.jobs j
    where j.tenant_id = p_job.tenant_id and j.trip_id = p_job.trip_id and j.id <> p_job.id
    order by j.id
  loop
    v_at := app.trip_order_state(v_other);
    continue when v_at in ('ended', 'out', 'stays');
    select s.id into v_stage from public.workspace_stages s
    where s.tenant_id = v_other.tenant_id and s.workspace_id = v_other.workspace_id and s.tag = 'dispatched' and not s.is_hidden
    order by s.sort_order limit 1;
    -- An order this person may not open holds the trip up without its number.
    if not app.can_see_job(v_other.branch_id, v_other.id) then
      perform app.jobs_fail('trip_other_order', 'Another order of this trip is not ready, and it is not yours to open.');
    end if;
    begin
      if v_at = 'verified' then
        perform app.jobs_fail('verified_waits', 'This order is approved. Someone who approves verifications moves it on.', '42501');
      end if;
      perform public.move_job_stage(v_other.id, v_stage, null);
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate, v_hint = pg_exception_hint, v_text = message_text;
      if coalesce(v_hint, '') = '' then
        raise;
      end if;
      raise exception '%', v_text using errcode = v_state, hint = v_hint,
        detail = jsonb_build_object('trip_order', jsonb_build_object('id', v_other.id, 'job_number', v_other.job_number))::text;
    end;
    v_sent := v_sent + 1;
  end loop;
  perform set_config('homedesk.trip_sending', '', true);
  return v_sent;
end;
$$;

-- ---------------------------------------------------------------- the trip's own page
create function public.trip_sheet(p_trip_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_trip   public.trips;
  v_first  public.jobs;
  v_money  uuid;
  v_bill  jsonb;
begin
  if app.current_staff_id() is null then
    return null;
  end if;
  select * into v_trip from public.trips t where t.id = p_trip_id and t.tenant_id = app.current_tenant_id();
  select * into v_first from public.jobs j
  where j.tenant_id = v_trip.tenant_id and j.trip_id = v_trip.id and app.can_see_job(j.branch_id, j.id)
  order by j.cancelled_at is not null, j.job_number limit 1;
  if v_first.id is null then
    return null;
  end if;
  -- The bill is one for the whole trip, so one order whose money the person may see is enough,
  -- as on the order page itself.
  select j.id into v_money from public.jobs j
  where j.tenant_id = v_trip.tenant_id and j.trip_id = v_trip.id and app.can_see_job(j.branch_id, j.id)
    and app.can_see_job_part(j.branch_id, j.id, 'money')
  order by j.cancelled_at is not null, j.job_number limit 1;
  if v_money is not null then
    select jsonb_build_object('job_id', v_money, 'invoice', b.invoice_amount, 'delivery_fee', b.delivery_fee_amount,
                              'grand_total', b.grand_total_amount, 'paid', b.paid_amount, 'balance_due', b.balance_due_amount)
      into v_bill
    from app.money_bill_totals(v_trip.tenant_id, v_trip.id) b;
  end if;

  return jsonb_build_object(
    'id', v_trip.id,
    'branch_id', v_trip.branch_id,
    'branch_name', (select b.name from public.branches b where b.tenant_id = v_trip.tenant_id and b.id = v_trip.branch_id),
    'created_at', v_trip.created_at,
    'closed_at', v_trip.closed_at,
    'customer', (select jsonb_build_object('id', c.id, 'name', c.name, 'mobile', c.mobile)
                 from public.customers c where c.tenant_id = v_trip.tenant_id and c.id = v_first.customer_id
                   and (app.can_view_customer(c.id) or c.id = any (app.own_customer_ids()))),
    'address', (select jsonb_build_object('id', a.id, 'address_text', a.address_text, 'pin_code', a.pin_code, 'landmark', a.landmark)
                from public.customer_addresses a
                where a.tenant_id = v_trip.tenant_id and a.id = v_first.address_id and a.erased_at is null
                  and app.can_view_customer(a.customer_id)),
    'can_dispatch', app.field_can_dispatch(v_first),
    'orders', (
      select jsonb_agg(jsonb_build_object(
               'id', j.id, 'job_number', j.job_number, 'workspace_name', w.display_name,
               'stage_name', s.name, 'stage_tag', s.tag, 'state', app.trip_order_state(j),
               'is_pending_lead', j.is_pending_lead, 'is_deferred', j.is_deferred, 'call_back_on', j.call_back_on,
               'is_cancel_requested', j.cancel_requested_at is not null,
               'is_cancelled', j.cancelled_at is not null, 'is_completed', j.completed_at is not null,
               'needs_text', j.needs_text, 'requested_on', j.requested_on, 'requested_window', j.requested_window,
               'dispatched_at', j.dispatched_at,
               'transport', (select o.name from public.transport_options o where o.tenant_id = j.tenant_id and o.id = j.transport_option_id),
               'people', coalesce((select jsonb_agg(sp.full_name order by a.assignment_role = 'assigned' desc, sp.full_name)
                                   from public.job_assignments a
                                   join public.staff_profiles sp on sp.tenant_id = a.tenant_id and sp.id = a.staff_id
                                   where a.tenant_id = j.tenant_id and a.job_id = j.id and a.removed_at is null), '[]'),
               'driver', coalesce((select sp.full_name from public.staff_profiles sp where sp.tenant_id = j.tenant_id and sp.id = j.driver_staff_id),
                                  (select d.name from public.external_drivers d where d.tenant_id = j.tenant_id and d.id = j.external_driver_id))
             ) order by j.job_number)
      from public.jobs j
      join public.workspaces w on w.tenant_id = j.tenant_id and w.id = j.workspace_id
      left join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id
      where j.tenant_id = v_trip.tenant_id and j.trip_id = v_trip.id and app.can_see_job(j.branch_id, j.id)),
    'bill', v_bill
  );
end;
$$;
revoke all on function public.trip_sheet(uuid) from public, anon;
grant execute on function public.trip_sheet(uuid) to authenticated, service_role;
revoke all on function app.trip_order_state(public.jobs), app.trip_lock(uuid), app.trip_send_rest(public.jobs) from public, anon, authenticated;

-- ---------------------------------------------------------------- added to the functions as they stand
create function pg_temp.change_function(p_function regprocedure, p_find text, p_put text, p_times integer default 1) returns void
language plpgsql as $$
declare
  v_def text := pg_get_functiondef(p_function);
begin
  if array_length(string_to_array(v_def, p_find), 1) is distinct from p_times + 1 then
    raise exception 'The place to change was not found % time(s) in %', p_times, p_function;
  end if;
  execute replace(v_def, p_find, p_put);
end;
$$;

-- One tap on "Dispatch" at an order whose crew is chosen.
select pg_temp.change_function('public.move_job_stage(uuid, uuid, text)',
  $f$  select * into v_caller from app.jobs_caller();
$f$,
  $f$  select * into v_caller from app.jobs_caller();
  -- Only sending out touches the other orders. Taking them for every move would let two people who each
  -- start an order of one trip wait for each other.
  if exists (select 1 from public.workspace_stages s where s.tenant_id = v_caller.tenant_id and s.id = p_to_stage_id and s.tag = 'dispatched') then
    perform app.trip_lock(p_job_id);
  end if;
$f$);
select pg_temp.change_function('public.move_job_stage(uuid, uuid, text)',
  $f$  -- "Verification needed" (Phase 1 section 7.10): verifiers of the branch.$f$,
  $f$  -- A trip goes out as one (DL-5910).
  if v_to.tag = 'dispatched' and v_job.dispatched_at is null then
    perform app.trip_send_rest(v_job);
  end if;

  -- "Verification needed" (Phase 1 section 7.10): verifiers of the branch.$f$);

-- The dispatch page: also when the opened order is out already and another one is not.
select pg_temp.change_function('app.field_dispatch(uuid, jsonb, text, boolean)',
  $f$begin
  v_job := app.jobs_load(p_job_id);$f$,
  $f$begin
  perform app.trip_lock(p_job_id);
  v_job := app.jobs_load(p_job_id);$f$);
select pg_temp.change_function('app.field_dispatch(uuid, jsonb, text, boolean)',
  $f$      perform public.move_job_stage(v_job.id, v_stage.id, null);
    end if;$f$,
  $f$      perform public.move_job_stage(v_job.id, v_stage.id, null);
    end if;
    perform app.trip_send_rest(v_job);$f$);

-- One reason for a busy vehicle covers every order of the trip and is noted once for each order: the
-- marks of one trip are kept together ("trip,order:vehicle,order:vehicle"), others replace each other.
select pg_temp.change_function('app.tg_field_vehicle_clash()',
  $f$if coalesce(current_setting('homedesk.clash_checked', true), '') = v_mark then$f$,
  $f$if v_mark = any (string_to_array(coalesce(current_setting('homedesk.clash_checked', true), ''), ',')) then$f$);
select pg_temp.change_function('app.tg_field_vehicle_clash()',
  $f$perform set_config('homedesk.clash_checked', v_mark, true);$f$,
  $f$perform set_config('homedesk.clash_checked',
    case when new.trip_id is null then v_mark
         when split_part(coalesce(current_setting('homedesk.clash_checked', true), ''), ',', 1) = new.trip_id::text
           then current_setting('homedesk.clash_checked', true) || ',' || v_mark
         else new.trip_id::text || ',' || v_mark end, true);$f$, 2);
drop function pg_temp.change_function(regprocedure, text, text, integer);
