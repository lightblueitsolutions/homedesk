-- P3 step 3, loyalty points 2/3: the actions. Tier C (money, points, customer codes).
-- Phase 3 document section 4; cards TC-P3M2-01 to TC-P3M2-06; decisions DL-927 to DL-940, DL-1030 to DL-1036.
--
-- Same design as the money and Pay Later actions: security definer functions called only through a
-- server-only door (points_action) with the person's live session and verified visitor address.
--   save_settings : the loyalty settings ("Manage loyalty settings")
--   send_code     : sends the customer a one-time code to use points on a job
--   redeem        : uses points as (part of) the final payment, with the customer's code; when no SMS
--                   can be sent, a manager uses them without a code (assumption 03-4)
--   give_back     : takes back (part of) a points payment line and gives the points back
--   correct       : adds or takes away points by hand, with a reason ("Manage loyalty settings")
--   advance_to_points : gives money paid above the bill back as points that never expire

-- May the caller use points on this job? "Use points": full in a branch they can see, or "own" on
-- their own job (DL-931).
create or replace function app.points_may_redeem(p_job public.jobs) returns boolean
language plpgsql stable
set search_path = ''
as $$
declare
  v_scope text := app.permission_scope('loyalty.redeem_points');
begin
  return coalesce((v_scope = 'full' and app.can_see_branch(p_job.branch_id))
               or (v_scope = 'own' and p_job.id = any (app.my_job_ids())), false);
end;
$$;

-- A manager for the no-SMS route: the Owner, or "Approve compensation" in the job's branch (the
-- branch manager's loyalty approval key, DL-931).
create or replace function app.points_is_manager(p_job public.jobs) returns boolean
language sql stable
set search_path = ''
as $$
  select coalesce(app.is_owner(), false)
      or coalesce(app.has_permission('loyalty.approve_compensation') and app.can_see_branch(p_job.branch_id), false)
$$;

-- The checks shared by send_code and redeem. Returns the job, locked.
create or replace function app.points_redeem_job(p_args jsonb) returns public.jobs
language plpgsql
set search_path = ''
as $$
declare
  v_job public.jobs;
begin
  v_job := app.money_load_job(nullif(p_args ->> 'job_id', '')::uuid);
  if not coalesce((select s.is_loyalty_on from public.loyalty_settings s where s.tenant_id = v_job.tenant_id), false) then
    perform app.jobs_fail('loyalty_off', 'Loyalty points are switched off for this company.');
  end if;
  if not app.points_may_redeem(v_job) or not app.money_may_record(v_job) then
    perform app.jobs_fail('not_allowed', 'You cannot use points on this job.', '42501');
  end if;
  if v_job.is_number_pending then
    perform app.jobs_fail('points_number_pending', 'Add the customer''s mobile number before using points.');
  end if;
  if v_job.completed_at is not null or v_job.cancelled_at is not null then
    perform app.jobs_fail('job_ended', 'This job is closed.');
  end if;
  return v_job;
end;
$$;

-- ---------------------------------------------------------------------------
-- Settings (section 4.1)
-- ---------------------------------------------------------------------------

create or replace function app.points_save_settings(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller  record;
  v_pct     numeric;
  v_months  smallint;
  v_min     numeric;
  v_ws      uuid[];
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.has_permission('loyalty.manage_settings'), false) then
    perform app.jobs_fail('not_allowed', 'You cannot change the loyalty settings.', '42501');
  end if;
  if jsonb_typeof(p_args -> 'is_loyalty_on') is distinct from 'boolean'
     or jsonb_typeof(p_args -> 'is_earn_on_pay_later') is distinct from 'boolean'
     or jsonb_typeof(p_args -> 'is_voucher_with_points') is distinct from 'boolean'
     or jsonb_typeof(p_args -> 'no_earn_workspace_ids') is distinct from 'array' then
    perform app.jobs_fail('value_invalid', 'Something in the form is not valid.', '22023');
  end if;
  if coalesce(p_args ->> 'earn_percent', '') !~ '^[0-9]{1,3}(\.[0-9]{1,2})?$'
     or (p_args ->> 'earn_percent')::numeric > 100 then
    perform app.jobs_fail('earn_percent_invalid', 'Give a percentage from 0 to 100, at most two decimals.');
  end if;
  v_pct := (p_args ->> 'earn_percent')::numeric;
  if p_args -> 'expiry_months' is null or jsonb_typeof(p_args -> 'expiry_months') = 'null' then
    v_months := null;
  elsif coalesce(p_args ->> 'expiry_months', '') !~ '^[0-9]{1,3}$'
        or (p_args ->> 'expiry_months')::integer not between 1 and 120 then
    perform app.jobs_fail('expiry_months_invalid', 'Give the months from 1 to 120, or choose Never.');
  else
    v_months := (p_args ->> 'expiry_months')::smallint;
  end if;
  v_min := app.money_amount_or_zero(btrim(coalesce(p_args ->> 'min_redeem_points', '')));
  select coalesce(array_agg(distinct x::uuid), '{}') into v_ws from jsonb_array_elements_text(p_args -> 'no_earn_workspace_ids') x;
  -- Every id must be a workspace of this company (also checked by the table's own trigger).
  if exists (select 1 from unnest(v_ws) w
             where not exists (select 1 from public.workspaces ws where ws.tenant_id = v_caller.tenant_id and ws.id = w)) then
    perform app.jobs_fail('value_invalid', 'A workspace is not valid.', '22023');
  end if;
  update public.loyalty_settings
  set is_loyalty_on = (p_args ->> 'is_loyalty_on')::boolean,
      earn_percent = v_pct,
      no_earn_workspace_ids = v_ws,
      is_earn_on_pay_later = (p_args ->> 'is_earn_on_pay_later')::boolean,
      expiry_months = v_months,
      is_voucher_with_points = (p_args ->> 'is_voucher_with_points')::boolean,
      min_redeem_points = v_min
  where tenant_id = v_caller.tenant_id;
  return jsonb_build_object('saved', true);
end;
$$;

-- ---------------------------------------------------------------------------
-- The customer's code (section 4.2 "OTP")
-- ---------------------------------------------------------------------------

-- Sends the code to the job's customer. Returns the queued SMS for the server to hand to the
-- gateway (the server never passes its text to the browser). When no SMS can be sent (no credits,
-- or no registered text), refuses with points_sms_unavailable: a manager can then use the points
-- without a code.
create or replace function app.points_send_code(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_key    uuid := app.money_key(p_args ->> 'request_key');
  v_job    public.jobs;
  v_mobile text;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.points_redeem_job(p_args);
  if app.points_available(v_job.tenant_id, v_job.customer_id) <= 0 then
    perform app.jobs_fail('points_not_enough', 'The customer has no points to use.');
  end if;
  if not app.sms_can_send(v_job.tenant_id, 'otp_points_redeem') then
    perform app.jobs_fail('points_sms_unavailable', 'SMS cannot be sent now. A manager can use the points without a code.');
  end if;
  select c.mobile into v_mobile from public.customers c where c.tenant_id = v_job.tenant_id and c.id = v_job.customer_id;
  return app.sms_otp_start(v_job.tenant_id, 'points_redeem', v_mobile, v_key, v_job.branch_id, v_job.id, v_job.customer_id);
end;
$$;

-- ---------------------------------------------------------------------------
-- Using points (section 4.2 "Spending", "OTP"; DL-931)
-- ---------------------------------------------------------------------------

-- A final payment in the Loyalty Points mode and the matching "redeem" entries, nearest expiry
-- first. With a code: the code must be the one sent for this job and customer. A wrong, expired,
-- used or worn-out code is answered as {"code": "<answer>"} without saving anything but the counted
-- try, so the 5-try limit holds. Without a code: only when no SMS can be sent, and only by a manager.
create or replace function app.points_redeem(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller  record;
  v_key     uuid := app.money_key(p_args ->> 'request_key');
  v_prev    jsonb;
  v_job     public.jobs;
  v_points  numeric;
  v_set     public.loyalty_settings;
  v_mode    uuid;
  v_pay     jsonb;
  v_reason  text;
begin
  select * into v_caller from app.jobs_caller();
  -- The customer's points lock comes first and the repeat check after it, so a second copy of the
  -- same request (a double tap) waits for the first and then answers with its result (review B1).
  v_job := app.money_load_job(nullif(p_args ->> 'job_id', '')::uuid);
  perform app.points_lock(v_job.tenant_id, v_job.customer_id);
  v_prev := app.money_repeat('payments', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  v_job := app.points_redeem_job(p_args);
  v_points := app.money_amount(p_args ->> 'points');
  select * into v_set from public.loyalty_settings s where s.tenant_id = v_job.tenant_id;
  if v_points < v_set.min_redeem_points then
    perform app.jobs_fail('points_below_minimum', 'This is below the minimum points that can be used.');
  end if;
  perform app.points_lock(v_job.tenant_id, v_job.customer_id);
  if app.points_available(v_job.tenant_id, v_job.customer_id) < v_points then
    perform app.jobs_fail('points_not_enough', 'The customer does not have that many points.');
  end if;

  if nullif(p_args ->> 'otp_id', '') is not null then
    -- The server checked the typed code in its own call first (public.sms_otp_verify, DL-973), so
    -- a wrong try is already saved. Here the checked code is used once, for this job and customer.
    perform app.sms_otp_consume(v_job.tenant_id, (p_args ->> 'otp_id')::uuid, 'points_redeem', v_job.customer_id, v_job.id);
  else
    -- Without a code only when SMS cannot be sent: the database's own answer (credits, texts,
    -- country), or the server's word that the gateway is not set up (no_sms; the server-only door
    -- is called by this app's server alone, never by a browser).
    if app.sms_can_send(v_job.tenant_id, 'otp_points_redeem') and coalesce(p_args ->> 'no_sms', '') <> 'true' then
      perform app.jobs_fail('points_code_missing', 'Send the customer a code first.');
    end if;
    if not app.points_is_manager(v_job) then
      perform app.jobs_fail('points_need_manager', 'SMS cannot be sent now. Ask a manager to use the points.', '42501');
    end if;
    v_reason := 'Used without a code by a manager (no SMS)';
  end if;

  select m.id into v_mode from public.payment_modes m where m.tenant_id = v_job.tenant_id and m.base_key = 'loyalty_points';
  perform set_config('app.points_writer', 'on', true);
  v_pay := app.money_record_payment(jsonb_build_object('kind', 'final', 'job_id', v_job.id, 'amount', v_points::text,
                                                       'payment_mode_id', v_mode, 'request_key', v_key));
  perform set_config('app.points_writer', '', true);
  if coalesce((v_pay ->> 'repeated')::boolean, false) then
    return v_pay;
  end if;
  perform app.points_take(v_job.tenant_id, v_job.customer_id, v_points, 'redeem', v_job.branch_id, v_job.id,
                          (v_pay ->> 'id')::uuid, v_reason, v_key);
  return jsonb_build_object('id', v_pay ->> 'id', 'points', v_points,
                            'left', app.points_available(v_job.tenant_id, v_job.customer_id));
end;
$$;

-- ---------------------------------------------------------------------------
-- Giving points back from a points payment line ("Make corrections")
-- ---------------------------------------------------------------------------

create or replace function app.points_give_back_action(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_key    uuid := app.money_key(p_args ->> 'request_key');
  v_prev   jsonb;
  v_pay    public.payments;
  v_job    public.jobs;
  v_points numeric;
  v_reason text := app.money_text(p_args ->> 'reason', 300);
  v_id     uuid;
begin
  select * into v_caller from app.jobs_caller();
  select p.* into v_pay from public.payments p
  join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
  where p.tenant_id = v_caller.tenant_id and p.id = nullif(p_args ->> 'payment_id', '')::uuid
    and p.kind = 'final' and m.base_key = 'loyalty_points';
  if v_pay.id is null then
    perform app.jobs_fail('not_found', 'Points payment not found.', 'P0002');
  end if;
  v_job := app.money_load_job(v_pay.job_id);
  if not coalesce(app.has_permission('money.make_correction') and app.can_see_branch(v_job.branch_id), false) then
    perform app.jobs_fail('not_allowed', 'You cannot correct payments in this branch.', '42501');
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  v_points := app.money_amount(p_args ->> 'points');
  perform app.points_lock(v_job.tenant_id, v_job.customer_id);
  v_prev := app.money_repeat('payments', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  if v_points > app.points_line_left(v_pay) then
    perform app.jobs_fail('more_than_paid', 'This is more than is left of this points payment.');
  end if;
  v_id := app.points_give_back(v_pay, v_points, v_reason, v_key);
  return jsonb_build_object('id', v_id);
end;
$$;

-- ---------------------------------------------------------------------------
-- Advance to points (section 4.2 "Advance points", assumption 03-3, DL-940, DL-1034): instead of
-- handing back cash, the money advance of a cancelled job is given back as points that never
-- expire. Only on a cancelled job, and only the part paid in money (points paid on the bill go
-- back as points first, never as new points: rule payments_points_refund). Recorded as a refund
-- line in the Loyalty Points mode plus an "advance" batch; the other refund rules (who may, how
-- much, reason) are the money door's own.
-- ---------------------------------------------------------------------------

create or replace function app.points_advance_to_points(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_key    uuid := app.money_key(p_args ->> 'request_key');
  v_prev   jsonb;
  v_job    public.jobs;
  v_points numeric;
  v_reason text := app.money_text(p_args ->> 'reason', 300);
  v_mode   uuid;
  v_pay    jsonb;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.money_load_job(nullif(p_args ->> 'job_id', '')::uuid);
  perform app.points_lock(v_job.tenant_id, v_job.customer_id);
  v_prev := app.money_repeat('payments', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  if v_job.cancelled_at is null then
    perform app.jobs_fail('points_advance_cancelled_only', 'An advance becomes points only when the job is cancelled.');
  end if;
  if not coalesce((select s.is_loyalty_on from public.loyalty_settings s where s.tenant_id = v_job.tenant_id), false) then
    perform app.jobs_fail('loyalty_off', 'Loyalty points are switched off for this company.');
  end if;
  if v_job.is_number_pending then
    perform app.jobs_fail('points_number_pending', 'Add the customer''s mobile number before giving points.');
  end if;
  v_points := app.money_amount(p_args ->> 'points');
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  select m.id into v_mode from public.payment_modes m where m.tenant_id = v_job.tenant_id and m.base_key = 'loyalty_points';
  perform set_config('app.points_writer', 'on', true);
  v_pay := app.money_record_payment(jsonb_build_object('kind', 'refund', 'job_id', v_job.id, 'amount', v_points::text,
                                                       'payment_mode_id', v_mode, 'reason', v_reason,
                                                       'request_key', v_key));
  perform set_config('app.points_writer', '', true);
  if coalesce((v_pay ->> 'repeated')::boolean, false) then
    return v_pay;
  end if;
  insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, expires_on, job_id, payment_id,
                                    reason, business_date, request_key, created_by)
  values (v_job.tenant_id, v_job.branch_id, v_job.customer_id, 'advance', v_points, null, v_job.id, (v_pay ->> 'id')::uuid,
          v_reason, app.money_open_date(v_job.tenant_id, v_job.branch_id), md5(v_key::text || ':advance')::uuid,
          app.points_actor(v_job.tenant_id));
  return jsonb_build_object('id', v_pay ->> 'id', 'points', v_points,
                            'balance', app.points_available(v_job.tenant_id, v_job.customer_id));
end;
$$;

-- ---------------------------------------------------------------------------
-- Corrections by hand (DL-935)
-- ---------------------------------------------------------------------------

-- Plus: a new batch, expiring like earned points. Minus: taken from the batches, nearest expiry
-- first, never more than the customer can spend. Always with a reason, logged.
create or replace function app.points_correct(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_key    uuid := app.money_key(p_args ->> 'request_key');
  v_cust   public.customers;
  v_points numeric;
  v_reason text := app.money_text(p_args ->> 'reason', 300);
  v_months smallint;
  v_branch uuid;
  v_date   date;
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.has_permission('loyalty.manage_settings'), false) then
    perform app.jobs_fail('not_allowed', 'You cannot correct points.', '42501');
  end if;
  -- Lock first, then the repeat check (review B1): a doubled correction waits and then repeats.
  perform app.points_lock(v_caller.tenant_id, nullif(p_args ->> 'customer_id', '')::uuid);
  if exists (select 1 from public.point_entries e where e.tenant_id = v_caller.tenant_id and e.request_key = v_key)
     or exists (select 1 from public.point_entries e where e.tenant_id = v_caller.tenant_id
                and e.request_key in (select md5(v_key::text || ':' || b.id::text)::uuid from public.point_entries b
                                      where b.tenant_id = v_caller.tenant_id and b.batch_id is null
                                        and b.customer_id = nullif(p_args ->> 'customer_id', '')::uuid)) then
    return jsonb_build_object('repeated', true);
  end if;
  select * into v_cust from public.customers c
  where c.tenant_id = v_caller.tenant_id and c.id = nullif(p_args ->> 'customer_id', '')::uuid and c.status = 'active';
  if v_cust.id is null then
    perform app.jobs_fail('not_found', 'Customer not found.', 'P0002');
  end if;
  if p_args ->> 'direction' is null or p_args ->> 'direction' not in ('plus', 'minus') then
    perform app.jobs_fail('value_invalid', 'Choose add or take away.', '22023');
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  v_points := app.money_amount(p_args ->> 'points');
  -- The branch of the record: the branch of the customer's latest job that the person can see,
  -- else the person's first visible branch (review N2).
  select j.branch_id into v_branch from public.jobs j
  where j.tenant_id = v_caller.tenant_id and j.customer_id = any (app.customer_family_ids(v_caller.tenant_id, v_cust.id))
    and j.branch_id = any (app.visible_branch_ids())
  order by j.created_at desc, j.id desc limit 1;
  if v_branch is null then
    select b into v_branch from unnest(app.visible_branch_ids()) b order by b limit 1;
  end if;
  if v_branch is null then
    perform app.jobs_fail('not_allowed', 'You have no branch.', '42501');
  end if;
  if p_args ->> 'direction' = 'plus' then
    select s.expiry_months into v_months from public.loyalty_settings s where s.tenant_id = v_caller.tenant_id;
    v_date := app.money_open_date(v_caller.tenant_id, v_branch);
    insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, expires_on, reason,
                                      business_date, request_key, created_by)
    values (v_caller.tenant_id, v_branch, v_cust.id, 'correction_plus', v_points,
            case when v_months is not null then (v_date + make_interval(months => v_months))::date end,
            v_reason, v_date, v_key, v_caller.staff_id);
  else
    perform app.points_take(v_caller.tenant_id, v_cust.id, v_points, 'correction_minus', v_branch, null, null,
                            v_reason, v_key);
  end if;
  return jsonb_build_object('balance', app.points_balance(v_caller.tenant_id, v_cust.id));
end;
$$;

-- ---------------------------------------------------------------------------
-- The server-only door
-- ---------------------------------------------------------------------------

create or replace function public.points_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v      jsonb := coalesce(p_args, '{}'::jsonb);
  v_out  jsonb;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  case p_action
    when 'save_settings' then v_out := app.points_save_settings(v);
    when 'send_code' then v_out := app.points_send_code(v);
    when 'redeem' then v_out := app.points_redeem(v);
    when 'give_back' then v_out := app.points_give_back_action(v);
    when 'correct' then v_out := app.points_correct(v);
    when 'advance_to_points' then v_out := app.points_advance_to_points(v);
    else
      perform app.jobs_fail('value_invalid', 'Unknown points action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  when invalid_text_representation or numeric_value_out_of_range or invalid_datetime_format then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$$;

comment on function public.points_action(uuid, inet, text, jsonb) is
  'Server only: runs one loyalty points action as the person of a live session, logging the verified visitor address.';

revoke execute on function
  app.points_may_redeem(public.jobs), app.points_is_manager(public.jobs), app.points_redeem_job(jsonb),
  app.points_save_settings(jsonb), app.points_send_code(jsonb), app.points_redeem(jsonb),
  app.points_give_back_action(jsonb), app.points_correct(jsonb), app.points_advance_to_points(jsonb)
from public, anon, authenticated;
grant execute on all functions in schema app to service_role;

revoke execute on function public.points_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.points_action(uuid, inet, text, jsonb) to service_role;
