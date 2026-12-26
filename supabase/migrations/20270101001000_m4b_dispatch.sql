-- M4B, card TC-P22M4-06 (DL-5926 to DL-5928). Outside drivers at dispatch (Phase 1 section 8.2).
-- 1. Who may send out an order can add an outside driver there: name, mobile and vehicle number, for the
--    location of the order. A mobile that is in the list already is said first.
-- 2. An outside driver without a pay profile got no pay line, so nothing could be recorded. The desk now
--    enters the pay of that order with a reason. It is a line like any other: it waits for approval.
-- 3. The answer to cash received from an outside driver says the time and both names (section 9.5).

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

-- ---------------------------------------------------------------- an outside driver, from the dispatch page
create function app.field_add_driver(p_job_id uuid, p jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_job     public.jobs := app.jobs_load(p_job_id);
  v_name    text := btrim(regexp_replace(coalesce(p ->> 'name', ''), '\s+', ' ', 'g'));
  v_phone   text := app.normalise_phone(p ->> 'phone', app.tenant_phone_country_code(app.current_tenant_id()));
  v_number  text := upper(btrim(regexp_replace(coalesce(p ->> 'vehicle_number', ''), '\s+', ' ', 'g')));
  v_there   public.external_drivers;
  v_new     public.external_drivers;
begin
  if not app.field_can_dispatch(v_job) then
    perform app.jobs_fail('not_allowed', 'You cannot dispatch jobs.', '42501');
  end if;
  if v_job.completed_at is not null or v_job.cancelled_at is not null then
    perform app.jobs_fail('job_ended', 'This job is closed.');
  end if;
  if char_length(v_name) not between 2 and 120 then
    perform app.jobs_fail('driver_name_invalid', 'Type the driver''s name.');
  end if;
  if v_phone is null or v_phone !~ '^\+[1-9][0-9]{6,14}$' then
    perform app.jobs_fail('phone_invalid', 'Type a full mobile number.');
  end if;
  if v_number !~ '^[A-Z0-9][A-Z0-9 -]{2,18}[A-Z0-9]$' then
    perform app.jobs_fail('vehicle_number_invalid', 'Type the vehicle number.');
  end if;
  -- Two desks adding the same driver at once: the second one is told.
  perform pg_advisory_xact_lock(hashtextextended('homedesk.external_driver:' || v_job.tenant_id || v_phone, 0));
  -- The cash limit counts by driver, so nobody gets a second record here. Whoever manages the list may add one there.
  if exists (select 1 from public.external_drivers d where d.tenant_id = v_job.tenant_id and d.phone = v_phone) then
    -- The name is told only of a driver this location can choose.
    select d.* into v_there from public.external_drivers d
    where d.tenant_id = v_job.tenant_id and d.phone = v_phone and d.is_active
      and (not exists (select 1 from public.external_driver_branches b where b.tenant_id = d.tenant_id and b.driver_id = d.id)
           or exists (select 1 from public.external_driver_branches b
                      where b.tenant_id = d.tenant_id and b.driver_id = d.id and b.branch_id = v_job.branch_id and b.is_enabled))
    order by d.name, d.id limit 1;
    raise exception 'A driver with this mobile is in the list already.' using errcode = '22023', hint = 'driver_exists',
      detail = case when v_there.id is null then ''
                    else jsonb_build_object('driver', jsonb_build_object('id', v_there.id, 'name', v_there.name, 'vehicle_number', v_there.vehicle_number))::text end;
  end if;
  insert into public.external_drivers (tenant_id, name, phone, vehicle_number, created_by)
  values (v_job.tenant_id, v_name, v_phone, v_number, app.current_staff_id())
  returning * into v_new;
  insert into public.external_driver_branches (tenant_id, driver_id, branch_id, is_enabled, created_by)
  values (v_job.tenant_id, v_new.id, v_job.branch_id, true, app.current_staff_id());
  return jsonb_build_object('driver', jsonb_build_object('id', v_new.id, 'name', v_new.name, 'vehicle_number', v_new.vehicle_number));
end;
$$;
revoke all on function app.field_add_driver(uuid, jsonb) from public, anon, authenticated;
select pg_temp.change_function('public.field_action(uuid, inet, text, jsonb)',
  $f$    when 'start' then
$f$,
  $f$    when 'add_driver' then
      return app.field_add_driver(v_job, p_payload);
    when 'start' then
$f$);

-- ---------------------------------------------------------------- the pay of a driver without a pay profile
-- The people who may change an outside driver's pay before it is approved (app.driver_pay_override) may enter it.
create function app.driver_pay_may_enter(p_job public.jobs) returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
begin
  return coalesce(app.driver_pay_can_settle(p_job.branch_id)
                  or (app.has_permission('jobs.dispatch') and app.can_see_branch_for(p_job.branch_id, 'jobs') and not app.is_hub_branch(p_job.branch_id)), false);
end;
$$;
revoke all on function app.driver_pay_may_enter(public.jobs) from public, anon, authenticated;

-- The outside driver an order left with, when no pay is recorded for that driver and that order (or trip).
create function app.driver_pay_unpaid_driver(p_job public.jobs) returns uuid
language sql stable security definer
set search_path = ''
as $$
  select w.external_driver_id
  from app.driver_pay_driver_of(p_job) w
  where w.external_driver_id is not null and p_job.dispatched_at is not null and p_job.cancelled_at is null
    and not exists (select 1 from public.driver_payouts d
                    where d.tenant_id = p_job.tenant_id and d.line_kind = 'payout' and d.external_driver_id = w.external_driver_id
                      and coalesce(d.trip_id, d.job_id) = app.money_bill_id(p_job))
$$;
revoke all on function app.driver_pay_unpaid_driver(public.jobs) from public, anon, authenticated;

create function app.driver_pay_enter(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_job    public.jobs := app.jobs_load(nullif(p_args ->> 'job_id', '')::uuid);
  v_key    uuid := nullif(p_args ->> 'request_key', '')::uuid;
  v_reason text := app.money_text(p_args ->> 'reason', 300);
  v_driver uuid;
  v_amount numeric;
  v_prev   jsonb;
  v_id     uuid;
begin
  select * into v_caller from app.jobs_caller();
  if v_key is null then
    perform app.jobs_fail('value_invalid', 'Refresh the page and try again.', '22023');
  end if;
  v_prev := app.money_repeat('driver_payouts', v_caller.tenant_id, v_key);
  if v_prev is not null then
    return v_prev;
  end if;
  if not app.driver_pay_may_enter(v_job) then
    perform app.jobs_fail('not_allowed', 'You cannot enter driver pay.', '42501');
  end if;
  if v_job.cancelled_at is not null then
    perform app.jobs_fail('pay_job_cancelled', 'This job is cancelled.');
  end if;
  if v_job.dispatched_at is null or (select w.external_driver_id from app.driver_pay_driver_of(v_job) w) is null then
    perform app.jobs_fail('no_outside_driver', 'This order did not leave with an outside driver.');
  end if;
  -- One maker at a time for a bill, as when the pay is worked out (app.driver_pay_make_line_core).
  perform pg_advisory_xact_lock(hashtextextended('homedesk.driver_pay.bill:' || app.money_bill_id(v_job)::text, 0));
  v_driver := app.driver_pay_unpaid_driver(v_job);
  if v_driver is null then
    perform app.jobs_fail('pay_exists', 'The pay of this driver is recorded already. Change that line.');
  end if;
  v_amount := app.money_amount(p_args ->> 'amount');
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  -- No rules in it, so a later bill does not work it out again; tips follow a pay profile only.
  insert into public.driver_payouts (tenant_id, branch_id, line_kind, external_driver_id, trip_id, job_id, calculated_amount, calculation, reason,
                                     business_date, request_key, created_by)
  values (v_job.tenant_id, v_job.branch_id, 'payout', v_driver, v_job.trip_id, case when v_job.trip_id is null then v_job.id end, v_amount,
          jsonb_build_object('entered', true, 'amount', v_amount), v_reason, app.money_open_date(v_job.tenant_id, v_job.branch_id), v_key, v_caller.staff_id)
  returning id into v_id;
  perform app.driver_pay_sync_tips(v_job.tenant_id, app.money_bill_id(v_job));
  return jsonb_build_object('id', v_id);
end;
$$;
revoke all on function app.driver_pay_enter(jsonb) from public, anon, authenticated;
select pg_temp.change_function('public.driver_pay_action(uuid, inet, text, jsonb)',
  $f$    when 'override' then$f$,
  $f$    when 'enter' then v_out := app.driver_pay_enter(v);
    when 'override' then$f$);
select pg_temp.change_function('public.driver_pay_job(uuid)',
  $f$    'can_record_tip',$f$,
  $f$    'can_enter_pay', app.driver_pay_may_enter(v_job) and app.driver_pay_unpaid_driver(v_job) is not null,
    'can_record_tip',$f$);
select pg_temp.change_function('app.driver_pay_line_json(public.driver_payouts)',
  $f$    'is_full_time',$f$,
  $f$    'is_entered', coalesce((p_line.calculation ->> 'entered')::boolean, false),
    'is_full_time',$f$);

-- ---------------------------------------------------------------- the full sentence of a handover
select pg_temp.change_function('app.money_record_driver_handover(jsonb)',
  $f$  return jsonb_build_object('id', v_id, 'left_pending', v_pending - v_amount);$f$,
  $f$  return jsonb_build_object('id', v_id, 'left_pending', v_pending - v_amount, 'received_at', now(),
                            'to_name', (select s.full_name from public.staff_profiles s where s.tenant_id = v_caller.tenant_id and s.id = v_caller.staff_id));$f$);

-- All files may run in one session: the helpers of this file end with it.
drop function pg_temp.change_function(regprocedure, text, text, integer);
