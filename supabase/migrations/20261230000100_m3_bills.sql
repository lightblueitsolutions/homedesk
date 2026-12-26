-- Bills (M3, DL-5701 to DL-5708; docs/bills-and-day-close.md; cards TC-P22M3-01 to 03).
--
-- 1. Who enters the bill follows the kind of workspace. Products: the office, before the order leaves.
--    Services: the person who did the work, or the office earlier. (Replaces DL-855 and DL-856 for products.)
-- 2. A product does not leave without a bill, unless the order is marked "No invoice". An order already out
--    keeps going.
-- 3. A customer who pays less: the bill stays, the reason is recorded, the rest stays due. The office
--    receives it later.
-- 4. An order cancelled after money was taken tells the branch manager, and stays on "Money to give back"
--    until the money is returned.
-- 5. Driver pay follows a bill or delivery fee typed after the order left, while the line is still Calculated.
--
-- Nothing existing is changed: one new table, new functions, and new text for functions that already exist.

-- ---------------------------------------------------------------------------
-- 1. Who may enter the bill
-- ---------------------------------------------------------------------------

create or replace function app.money_is_product(p_job public.jobs) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce((select w.workspace_type = 'product_delivery' from public.workspaces w
                   where w.tenant_id = p_job.tenant_id and w.id = p_job.workspace_id), false)
$$;

-- The office: records money for the whole branch, not only for the orders they are on.
create or replace function app.money_is_office(p_job public.jobs) returns boolean
language sql stable
set search_path = ''
as $$
  select coalesce(app.permission_scope('money.record_payment') = 'full'
                  and app.can_see_branch_for(p_job.branch_id, 'money'), false)
$$;

create or replace function app.money_may_bill(p_job public.jobs) returns boolean
language sql stable
set search_path = ''
as $$
  select case when app.money_is_product(p_job) then app.money_is_office(p_job) else app.money_may_record(p_job) end
$$;

comment on function app.money_may_bill(public.jobs) is
  'DL-5701: who may enter the bill, "No invoice" and the delivery fee. Products: the office. Services: also the person on the order.';

-- What the whole bill carries, the delivery fee and the urgent surcharge, is for the office as soon as one order
-- of it is a product. On services the person on the order may also change what they put there themself, never what
-- somebody else ever put there (p_by_others). Null when allowed, otherwise the refusal.
create or replace function app.money_bill_extra_refusal(p_job public.jobs, p_by_others boolean) returns text
language sql stable security definer
set search_path = ''
as $$
  select case
    when app.money_is_office(p_job) then null
    when exists (select 1 from public.jobs j join public.workspaces w on w.tenant_id = j.tenant_id and w.id = j.workspace_id
                 where j.tenant_id = p_job.tenant_id and (j.id = app.money_bill_id(p_job) or j.trip_id = app.money_bill_id(p_job))
                   and w.workspace_type = 'product_delivery') then 'office_bills'
    when p_by_others then 'not_your_bill'
  end
$$;

-- Who may take the money on this order: the rule the payment window already follows (DL-098, DL-1903).
create or replace function app.money_may_collect(p_job public.jobs) returns boolean
language sql stable
set search_path = ''
as $$
  select coalesce(app.money_may_record(p_job)
     and not (coalesce(app.workspace_assigned_only(p_job.tenant_id, p_job.workspace_id), false)
              and app.money_job_has_field_person(p_job) and not app.is_assigned_to_job(p_job.id))
     and not (app.field_on_team(p_job) and not app.workspace_field_payment_allowed(p_job.tenant_id, p_job.workspace_id)), false)
$$;

-- Refuses a change to a bill row by someone it does not belong to.
create or replace function app.money_check_bill_change(p_job public.jobs, p_row public.invoice_rows, p_own_only boolean) returns void
language plpgsql stable
set search_path = ''
as $$
begin
  if not app.money_may_bill(p_job) then
    perform app.jobs_fail('office_bills', 'The office enters the bill in this workspace.', '42501');
  end if;
  if (p_own_only or not app.money_is_office(p_job)) and p_row.created_by is distinct from app.current_staff_id() then
    perform app.jobs_fail('not_your_bill', 'Someone else entered this bill. Ask them or the office.', '42501');
  end if;
end;
$$;

revoke execute on function app.money_is_product(public.jobs), app.money_is_office(public.jobs), app.money_may_bill(public.jobs),
  app.money_may_collect(public.jobs), app.money_check_bill_change(public.jobs, public.invoice_rows, boolean),
  app.money_bill_extra_refusal(public.jobs, boolean) from public, anon, authenticated;
grant execute on function app.money_is_product(public.jobs), app.money_is_office(public.jobs), app.money_may_bill(public.jobs),
  app.money_may_collect(public.jobs), app.money_check_bill_change(public.jobs, public.invoice_rows, boolean),
  app.money_bill_extra_refusal(public.jobs, boolean) to service_role;

create or replace function app.money_add_invoice_row(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller  record;
  v_key     uuid := app.money_key(p_args ->> 'request_key');
  v_job     public.jobs;
  v_number  text := app.money_text(p_args ->> 'invoice_number', 60);
  v_amount  numeric;
  v_reason  text := app.money_text(p_args ->> 'reason', 300);
  v_prev    jsonb;
  v_id      uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_prev := app.money_repeat('invoice_rows', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  v_job := app.money_load_job(nullif(p_args ->> 'job_id', '')::uuid);
  if not app.money_may_record(v_job) then
    perform app.jobs_fail('not_allowed', 'You cannot record money on this job.', '42501');
  end if;
  if not app.money_may_bill(v_job) then
    perform app.jobs_fail('office_bills', 'The office enters the bill in this workspace.', '42501');
  end if;
  if v_job.cancelled_at is not null then
    perform app.jobs_fail('job_ended', 'This job is cancelled.');
  end if;
  -- After Completed, a new invoice row is a money correction (Phase 1 section 7.8).
  if v_job.completed_at is not null then
    if not coalesce(app.has_permission('money.make_correction') and app.can_see_branch_for(v_job.branch_id, 'money'), false) then
      perform app.jobs_fail('not_allowed', 'After Completed, only money corrections can change the bill.', '42501');
    end if;
    if v_reason is null then
      perform app.jobs_fail('reason_required', 'Give the reason.');
    end if;
  end if;
  if v_number is null or v_number ~ '[[:cntrl:]]' then
    perform app.jobs_fail('invoice_number_required', 'Type the invoice number.');
  end if;
  v_amount := app.money_amount(p_args ->> 'amount');

  perform app.money_lock_branch(v_job.branch_id);
  insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount, reason,
                                   business_date, request_key, created_by)
  values (v_job.tenant_id, v_job.branch_id, v_job.id, app.money_bill_id(v_job), 'invoice', v_number, v_amount, v_reason,
          app.money_open_date(v_job.tenant_id, v_job.branch_id), v_key, v_caller.staff_id)
  returning id into v_id;
  return jsonb_build_object('id', v_id);
end;
$function$;

create or replace function app.money_mark_no_invoice(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller  record;
  v_key     uuid := app.money_key(p_args ->> 'request_key');
  v_job     public.jobs;
  v_reason  text := app.money_text(p_args ->> 'reason', 300);
  v_prev    jsonb;
  v_id      uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_prev := app.money_repeat('invoice_rows', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  v_job := app.money_load_job(nullif(p_args ->> 'job_id', '')::uuid);
  if not app.money_may_record(v_job) then
    perform app.jobs_fail('not_allowed', 'You cannot record money on this job.', '42501');
  end if;
  if not app.money_may_bill(v_job) then
    perform app.jobs_fail('office_bills', 'The office enters the bill in this workspace.', '42501');
  end if;
  if v_job.cancelled_at is not null or v_job.completed_at is not null then
    perform app.jobs_fail('job_ended', 'This job is closed.');
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  if app.money_job_invoice_amount(v_job.tenant_id, v_job.id) > 0 then
    perform app.jobs_fail('has_invoice', 'This job already has an invoice amount.');
  end if;
  if exists (select 1 from public.invoice_rows r where r.tenant_id = v_job.tenant_id and r.job_id = v_job.id
                                                   and r.row_kind = 'no_invoice') then
    return jsonb_build_object('id', null);
  end if;
  perform app.money_lock_branch(v_job.branch_id);
  insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, amount, reason, business_date,
                                   request_key, created_by)
  values (v_job.tenant_id, v_job.branch_id, v_job.id, app.money_bill_id(v_job), 'no_invoice', 0, v_reason,
          app.money_open_date(v_job.tenant_id, v_job.branch_id), v_key, v_caller.staff_id)
  returning id into v_id;
  return jsonb_build_object('id', v_id);
end;
$function$;

create or replace function app.money_set_delivery_fee(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller   record;
  v_key      uuid := app.money_key(p_args ->> 'request_key');
  v_job      public.jobs;
  v_bill     uuid;
  v_paying   boolean := coalesce((p_args ->> 'is_customer_paying')::boolean, false);
  v_amount   numeric := 0;
  v_reason   text := app.money_text(p_args ->> 'reason', 300);
  v_current  public.delivery_fees;
  v_closed   boolean;
  v_prev     jsonb;
  v_id       uuid;
  v_refusal  text;
begin
  select * into v_caller from app.jobs_caller();
  v_prev := app.money_repeat('delivery_fees', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  v_job := app.money_load_job(nullif(p_args ->> 'job_id', '')::uuid);
  v_bill := app.money_bill_id(v_job);
  if not app.money_may_record(v_job) then
    perform app.jobs_fail('not_allowed', 'You cannot record money on this job.', '42501');
  end if;
  if v_job.cancelled_at is not null then
    perform app.jobs_fail('job_ended', 'This job is cancelled.');
  end if;
  if v_paying then
    v_amount := app.money_amount(p_args ->> 'amount');
  end if;
  select * into v_current from public.delivery_fees f
  where f.tenant_id = v_job.tenant_id and f.bill_id = v_bill order by f.created_at desc, f.id desc limit 1;
  if v_current.id is null and not v_paying then
    return jsonb_build_object('id', null);
  end if;
  if v_current.id is not null and v_current.is_customer_paying = v_paying and v_current.amount = v_amount then
    return jsonb_build_object('id', v_current.id);
  end if;
  -- DL-5701: the fee belongs to the whole bill, whichever order of a trip it is asked for.
  v_refusal := app.money_bill_extra_refusal(v_job, exists (
    select 1 from public.delivery_fees f where f.tenant_id = v_job.tenant_id and f.bill_id = v_bill
                                           and f.created_by is distinct from v_caller.staff_id));
  if v_refusal is not null then
    perform app.jobs_fail(v_refusal, 'The office enters the delivery fee of this bill.', '42501');
  end if;
  -- Changing a fee that was set is a money change: it needs a reason. Once a job of the bill is
  -- Completed, it is a correction.
  if v_current.id is not null and v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason for changing the delivery fee.');
  end if;
  select exists (select 1 from public.jobs j where j.tenant_id = v_job.tenant_id and (j.id = v_bill or j.trip_id = v_bill)
                                               and j.completed_at is not null) into v_closed;
  if v_closed and not (app.has_permission('money.make_correction') and app.can_see_branch_for(v_job.branch_id, 'money')) then
    perform app.jobs_fail('not_allowed', 'After Completed, only money corrections can change the bill.', '42501');
  end if;
  if v_closed and v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;

  perform app.money_lock_branch(v_job.branch_id);
  -- DL-5702: money already taken is never made to disappear by someone outside the office.
  if v_amount < v_current.amount and not app.money_is_office(v_job)
     and v_current.amount - v_amount > (select t.balance_due_amount from app.money_bill_totals(v_job.tenant_id, v_bill) t) then
    perform app.jobs_fail('below_paid', 'The bill cannot go below what is already paid. Ask the office.');
  end if;
  -- clock_timestamp: of two people changing the fee at once, the later write is the one that counts.
  insert into public.delivery_fees (tenant_id, branch_id, job_id, bill_id, is_customer_paying, amount, reason,
                                    business_date, request_key, created_at, created_by)
  values (v_job.tenant_id, v_job.branch_id, v_job.id, v_bill, v_paying, v_amount, v_reason,
          app.money_open_date(v_job.tenant_id, v_job.branch_id), v_key, clock_timestamp(), v_caller.staff_id)
  returning id into v_id;
  return jsonb_build_object('id', v_id);
end;
$function$;

create or replace function app.offers_set_urgent_core(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  v_refusal text;
  v_by_others boolean;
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
    perform app.require_job_part(v_job, 'loyalty');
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
      -- DL-5701: as with the delivery fee.
      v_refusal := app.money_bill_extra_refusal(v_job, exists (
        select 1 from public.urgent_surcharges u where u.tenant_id = v_job.tenant_id and u.job_id = v_job.id
                                                   and u.created_by is distinct from v_caller.staff_id));
      if v_refusal is not null then
        perform app.jobs_fail(v_refusal, 'Ask the office to take the urgent surcharge off.', '42501');
      end if;
      if not app.money_is_office(v_job)
         and v_cur.amount > (select t.balance_due_amount from app.money_bill_totals(v_job.tenant_id, app.money_bill_id(v_job)) t) then
        perform app.jobs_fail('below_paid', 'The bill cannot go below what is already paid. Ask the office.');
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
      if not (app.has_permission('money.make_correction') and app.can_see_branch_for(v_job.branch_id, 'money')) then
        perform app.jobs_fail('not_allowed', 'After Completed, only money corrections can change the bill.', '42501');
      end if;
      if v_reason is null then
        perform app.jobs_fail('reason_required', 'Give the reason.');
      end if;
    end if;
    select coalesce(s.urgent_surcharge_amount, 0) into v_amount from public.compensation_settings s
    where s.tenant_id = v_job.tenant_id and s.workspace_id = v_job.workspace_id;
    v_by_others := exists (select 1 from public.urgent_surcharges u where u.tenant_id = v_job.tenant_id and u.job_id = v_job.id
                                                                      and u.created_by is distinct from v_caller.staff_id);
    -- DL-5701: someone out with a product does not put an amount on its bill. Whoever takes the order still can.
    if v_urgent and coalesce(v_amount, 0) > 0 and (app.field_on_team(v_job) or v_by_others) then
      -- Nor does anyone outside the office put back what somebody else took off.
      v_refusal := app.money_bill_extra_refusal(v_job, v_by_others);
      if v_refusal is not null then
        perform app.jobs_fail(v_refusal, 'Ask the office to add the urgent surcharge.', '42501');
      end if;
    end if;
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
$function$;

create or replace function app.money_set_invoice_number(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller  record;
  v_row     public.invoice_rows;
  v_job     public.jobs;
  v_number  text := app.money_text(p_args ->> 'invoice_number', 60);
begin
  select * into v_caller from app.jobs_caller();
  select * into v_row from public.invoice_rows r
  where r.tenant_id = v_caller.tenant_id and r.id = nullif(p_args ->> 'row_id', '')::uuid;
  if v_row.id is null or v_row.row_kind <> 'invoice' then
    perform app.jobs_fail('not_found', 'Invoice row not found.', 'P0002');
  end if;
  v_job := app.money_load_job(v_row.job_id);
  if v_job.completed_at is null then
    if not app.money_may_record(v_job) or v_job.cancelled_at is not null then
      perform app.jobs_fail('not_allowed', 'You cannot change this invoice row.', '42501');
    end if;
    perform app.money_check_bill_change(v_job, v_row, false);
  elsif not (app.jobs_can_edit(v_job) and app.can_see_job_part(v_job.branch_id, v_job.id, 'money') and (app.is_owner() or app.manages_branch(v_job.branch_id)
                                           or app.has_permission('jobs.edit_completed'))) then
    perform app.jobs_fail('edit_window_closed', 'This job can no longer be edited.', '42501');
  end if;
  if v_number is null or v_number ~ '[[:cntrl:]]' then
    perform app.jobs_fail('invoice_number_required', 'Type the invoice number.');
  end if;
  if v_number = v_row.invoice_number then
    return jsonb_build_object('id', v_row.id);
  end if;
  update public.invoice_rows set invoice_number = v_number where tenant_id = v_row.tenant_id and id = v_row.id;
  return jsonb_build_object('id', v_row.id);
end;
$function$;

create or replace function app.money_correct_invoice_row(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller  record;
  v_key     uuid := app.money_key(p_args ->> 'request_key');
  v_row     public.invoice_rows;
  v_job     public.jobs;
  v_delta   numeric;
  v_net     numeric;
  v_reason  text := app.money_text(p_args ->> 'reason', 300);
  v_prev    jsonb;
  v_id      uuid;
  v_own     boolean := false;
begin
  select * into v_caller from app.jobs_caller();
  v_prev := app.money_repeat('invoice_rows', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  select * into v_row from public.invoice_rows r
  where r.tenant_id = v_caller.tenant_id and r.id = nullif(p_args ->> 'row_id', '')::uuid;
  if v_row.id is null or v_row.row_kind <> 'invoice' then
    perform app.jobs_fail('not_found', 'Invoice row not found.', 'P0002');
  end if;
  v_job := app.money_load_job(v_row.job_id);
  if not coalesce(app.has_permission('money.make_correction') and app.can_see_branch_for(v_job.branch_id, 'money'), false) then
    -- DL-5702: the person doing a service may put right the bill they entered themself, until the order is
    -- completed. Everyone else needs the correction permission.
    if v_job.completed_at is not null or v_job.cancelled_at is not null
       or not app.money_may_record(v_job) or not app.field_on_team(v_job)
       or (app.money_is_product(v_job) and app.money_is_office(v_job)) then
      perform app.jobs_fail('not_allowed', 'You cannot make money corrections.', '42501');
    end if;
    perform app.money_check_bill_change(v_job, v_row, true);
    v_own := true;
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  v_delta := app.money_amount(p_args ->> 'amount');
  if p_args ->> 'direction' = 'minus' then
    v_delta := -v_delta;
  elsif p_args ->> 'direction' is distinct from 'plus' then
    perform app.jobs_fail('value_invalid', 'Choose more or less.', '22023');
  end if;
  select v_row.amount + coalesce(sum(c.amount), 0) into v_net
  from public.invoice_rows c where c.tenant_id = v_row.tenant_id and c.corrects_row_id = v_row.id;
  if v_net + v_delta < 0 then
    perform app.jobs_fail('correction_too_large', 'An invoice row cannot go below zero.');
  end if;
  -- Money already taken is never made to disappear by lowering one's own bill.
  if v_own and v_delta < 0 and -v_delta > (select t.balance_due_amount from app.money_bill_totals(v_job.tenant_id, v_row.bill_id) t) then
    perform app.jobs_fail('below_paid', 'The bill cannot go below what is already paid. Ask the office.');
  end if;

  perform app.money_lock_branch(v_job.branch_id);
  insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount,
                                   corrects_row_id, reason, business_date, request_key, created_by)
  values (v_job.tenant_id, v_job.branch_id, v_job.id, v_row.bill_id, 'correction', null, v_delta, v_row.id, v_reason,
          app.money_open_date(v_job.tenant_id, v_job.branch_id), v_key, v_caller.staff_id)
  returning id into v_id;
  return jsonb_build_object('id', v_id);
end;
$function$;

-- ---------------------------------------------------------------------------
-- 2. The customer paid less
-- ---------------------------------------------------------------------------

create table public.short_payments (
  id             uuid primary key default gen_random_uuid(),
  tenant_id      uuid not null references public.tenants (id) on delete restrict,
  branch_id      uuid not null,
  job_id         uuid not null,
  bill_id        uuid not null,
  amount         numeric(14, 2) not null check (amount > 0),
  reason         text not null check (char_length(btrim(reason)) between 1 and 300),
  business_date  date not null,
  request_key    uuid not null,
  created_at     timestamptz not null default now(),
  created_by     uuid not null,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index short_payments_bill_idx on public.short_payments (tenant_id, bill_id, created_at desc);
create index short_payments_branch_idx on public.short_payments (tenant_id, branch_id, business_date);
create index short_payments_job_idx on public.short_payments (tenant_id, job_id);
create index short_payments_created_by_idx on public.short_payments (tenant_id, created_by);

comment on table public.short_payments is
  'DL-5704: an order completed with money still due: how much was left at that moment and why. Never changed. What is due now comes from the bill.';
comment on column public.short_payments.bill_id is 'The trip when the order is on one, otherwise the order (same as payments.bill_id).';

alter table public.short_payments enable row level security;
revoke all on public.short_payments from public, anon, authenticated, service_role;
grant select on public.short_payments to authenticated, service_role;

create policy short_payments_select on public.short_payments for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (branch_id = any ((select app.money_branch_ids())::uuid[])
               or job_id in (select unnest((select app.my_job_ids_for('money'))))))
         or (select app.is_super_admin()));

create trigger short_payments_refuse_change before update or delete on public.short_payments
  for each row execute function app.tg_refuse_change();
create trigger short_payments_refuse_truncate before truncate on public.short_payments
  for each statement execute function app.tg_refuse_change();
create trigger short_payments_row_defaults before insert on public.short_payments
  for each row execute function app.tg_row_defaults('no_updated_at');
create trigger short_payments_activity after insert on public.short_payments
  for each row execute function app.tg_activity_log('money.short_payment', 'reason');
create trigger a0_p4_write_guard before insert or delete or update on public.short_payments
  for each row execute function app.tg_p4_write_guard();

-- A customer's Pay Later, order by order: of each Pay Later payment, what was paid off, what was written off and what
-- is still owed (DL-5709). The account is read again from its first entry, each entry as it happened: money that comes in
-- goes to the oldest order owed at that moment, and so does a write-off. Taking a received payment back opens the
-- orders it had paid, the newest first; adding to it goes to the oldest order owed by then. A correction or cancellation
-- lowers its own order. When two customers are merged the orders move with the balance. So the lines always add up to
-- the balance of the account. In the order they are paid off: the first with something unpaid is the oldest still owed.
create or replace function app.money_pay_later_lines(p_tenant_id uuid, p_customer_id uuid)
returns table (place integer, payment_id uuid, job_id uuid, branch_id uuid, charged_at timestamptz,
               settled numeric, written_off numeric, unpaid numeric)
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_root     uuid := (select coalesce(c.merged_into_customer_id, c.id) from public.customers c
                      where c.tenant_id = p_tenant_id and c.id = p_customer_id);
  -- The orders: their entry, the account they are owed on now, and what is unpaid.
  v_lines    uuid[] := '{}';
  v_wallets  uuid[] := '{}';
  v_unpaid   numeric[] := '{}';
  -- What was paid or written off: by which entry, on which account, for which order (0: for none yet), and how much.
  v_part_by  uuid[] := '{}';
  v_part_at  uuid[] := '{}';
  v_part_on  integer[] := '{}';
  v_part_off boolean[] := '{}';
  v_parts    numeric[] := '{}';
  v_free     integer[] := '{}';
  -- Accounts that were merged into another, and that other one.
  v_gone     uuid[] := '{}';
  v_went     uuid[] := '{}';
  v_wallet   uuid;
  v_row      record;
  v_line     integer;
  i          integer;
  v_left     numeric;
  v_take     numeric;
begin
  for v_row in
    select e.id, e.entry_kind as kind, e.wallet_id, e.other_wallet_id, e.amount, o.id as target_id, o.entry_kind as target_kind
    from public.wallet_entries e
    left join public.payments p on p.tenant_id = e.tenant_id and p.id = e.payment_id and p.corrects_payment_id is not null
    left join public.wallet_entries o on o.tenant_id = e.tenant_id and o.payment_id = p.corrects_payment_id and o.bucket = 'pay_later'
    where e.tenant_id = p_tenant_id and e.bucket = 'pay_later' and e.entry_kind <> 'transfer_in'
      and e.customer_id = any (app.customer_family_ids(p_tenant_id, v_root))
    -- A correction never comes before what it corrects, whichever save began first. Saved at the same instant: orders and
    -- their corrections before money, and by their number, so the answer is always the same.
    order by greatest(e.created_at, o.created_at),
             case when e.entry_kind = 'charge' then 1 when o.entry_kind = 'charge' then 2 when e.entry_kind = 'transfer_out' then 6
                  when o.id is null then 3 when e.entry_kind = 'correction_plus' then 5 else 4 end,
             (select j.job_number from public.jobs j where j.tenant_id = e.tenant_id and j.id = e.job_id), e.id
  loop
    v_left := v_row.amount;
    -- An entry on an account that was merged a moment before, by a save that began first, belongs to the other account.
    v_wallet := coalesce(v_went[array_position(v_gone, v_row.wallet_id)], v_row.wallet_id);
    if v_row.kind = 'transfer_out' then
      v_wallet := coalesce(v_went[array_position(v_gone, v_row.other_wallet_id)], v_row.other_wallet_id);
      v_wallets := array_replace(v_wallets, v_row.wallet_id, v_wallet);
      v_part_at := array_replace(v_part_at, v_row.wallet_id, v_wallet);
      v_went := array_replace(v_went, v_row.wallet_id, v_wallet) || v_wallet;
      v_gone := v_gone || v_row.wallet_id;
      v_left := 0;
    elsif v_row.kind = 'charge' then
      v_lines := v_lines || v_row.id;
      v_wallets := v_wallets || v_wallet;
      v_unpaid := v_unpaid || v_row.amount;
      v_left := 0;
    elsif v_row.target_kind = 'charge' then
      v_line := array_position(v_lines, v_row.target_id);
      v_take := least(v_left, v_unpaid[v_line]);
      v_unpaid[v_line] := v_unpaid[v_line] - v_take;
      v_left := v_left - v_take;
      -- Before this rule more could come off an order than was owed for it. What had paid it then counts for the others.
      for k in reverse cardinality(v_parts) .. 1 loop
        exit when v_left <= 0;
        continue when v_part_on[k] <> v_line or v_parts[k] <= 0;
        v_take := least(v_left, v_parts[k]);
        v_parts[k] := v_parts[k] - v_take;
        v_left := v_left - v_take;
        v_part_by := v_part_by || v_part_by[k];
        v_part_at := v_part_at || v_wallet;
        v_part_on := v_part_on || 0;
        v_part_off := v_part_off || v_part_off[k];
        v_parts := v_parts || v_take;
        v_free := v_free || cardinality(v_parts);
      end loop;
      -- And even more than the order itself: the account came down by it, so it paid for the others too.
    elsif v_row.kind = 'correction_plus' then
      -- Received money taken back: what had reached no order first, then the orders it paid, the newest first.
      for v_line in
        select x.i from unnest(v_part_by, v_part_at, v_part_on, v_part_off, v_parts) with ordinality x(by_id, at_id, on_line, is_off, amount, i)
        where x.amount > 0 and (x.by_id = v_row.target_id or x.at_id = v_wallet and not x.is_off)
        order by x.by_id = v_row.target_id desc, x.on_line = 0 desc, x.on_line desc, x.i desc
      loop
        exit when v_left <= 0;
        v_take := least(v_left, v_parts[v_line]);
        v_parts[v_line] := v_parts[v_line] - v_take;
        v_left := v_left - v_take;
        if v_part_on[v_line] > 0 then
          v_unpaid[v_part_on[v_line]] := v_unpaid[v_part_on[v_line]] + v_take;
          v_wallets[v_part_on[v_line]] := v_wallet;
        end if;
      end loop;
      v_left := 0;
    end if;
    if v_left > 0 then
      v_part_by := v_part_by || case when v_row.target_kind = 'charge' then v_row.id else coalesce(v_row.target_id, v_row.id) end;
      v_part_at := v_part_at || v_wallet;
      v_part_on := v_part_on || 0;
      v_part_off := v_part_off || (v_row.kind = 'write_off');
      v_parts := v_parts || v_left;
      v_free := v_free || cardinality(v_parts);
    end if;
    -- Whatever has no order yet goes to the oldest one owed on its account.
    foreach i in array v_free loop
      for k in 1 .. cardinality(v_lines) loop
        exit when v_parts[i] <= 0;
        continue when v_wallets[k] <> v_part_at[i] or v_unpaid[k] <= 0;
        v_take := least(v_parts[i], v_unpaid[k]);
        v_unpaid[k] := v_unpaid[k] - v_take;
        v_parts[i] := v_parts[i] - v_take;
        v_part_by := v_part_by || v_part_by[i];
        v_part_at := v_part_at || v_part_at[i];
        v_part_on := v_part_on || k;
        v_part_off := v_part_off || v_part_off[i];
        v_parts := v_parts || v_take;
      end loop;
      if v_parts[i] <= 0 then
        v_free := array_remove(v_free, i);
      end if;
    end loop;
  end loop;
  return query
    select x.place::integer, e.payment_id, e.job_id, e.branch_id, e.created_at,
           coalesce(a.settled, 0), coalesce(a.written_off, 0), x.unpaid
    from unnest(v_lines, v_unpaid) with ordinality x(id, unpaid, place)
    join public.wallet_entries e on e.tenant_id = p_tenant_id and e.id = x.id
    left join (select y.on_line, sum(y.amount) filter (where not y.is_off) as settled, sum(y.amount) filter (where y.is_off) as written_off
               from unnest(v_part_on, v_part_off, v_parts) y(on_line, is_off, amount) group by y.on_line) a on a.on_line = x.place
    order by x.place;
end;
$$;

-- The same for the Pay Later payments of one bill, added up. The orders of a trip are one bill of one customer.
create or replace function app.money_pay_later_not_paid(p_tenant_id uuid, p_bill_id uuid, out unpaid numeric, out written_off numeric)
language sql stable security definer
set search_path = ''
as $$
  with mine as (
    select p.id, coalesce(c.merged_into_customer_id, c.id) as customer_id
    from public.payments p
    join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id and m.base_key = 'pay_later'
    join public.jobs j on j.tenant_id = p.tenant_id and j.id = p.job_id
    join public.customers c on c.tenant_id = j.tenant_id and c.id = j.customer_id
    where p.tenant_id = p_tenant_id and p.bill_id = p_bill_id and p.kind = 'final'
  )
  select coalesce(sum(x.unpaid), 0), coalesce(sum(x.written_off), 0)
  from (select distinct m.customer_id from mine m) k
  cross join lateral app.money_pay_later_lines(p_tenant_id, k.customer_id) x
  where x.payment_id in (select m.id from mine m)
$$;

-- Of what was paid above a bill, the part that was only written off: nobody gives that back.
create or replace function app.money_written_off_over(p_tenant_id uuid, p_bill_id uuid, p_over numeric) returns numeric
language plpgsql stable security definer
set search_path = ''
as $$
begin
  if coalesce(p_over, 0) <= 0 then
    return 0;
  end if;
  return least(p_over, (select n.written_off from app.money_pay_later_not_paid(p_tenant_id, p_bill_id) n));
end;
$$;

-- What was paid above the bill (p_over), in two parts. money: goes back to the customer as money. other: goes back
-- where it came from, by correcting that payment: points and prepaid credit, as the refund itself insists, and
-- what is still owed on Pay Later. What was written off is in neither. This one is told what is owed and written off.
create or replace function app.money_give_back_parts(p_tenant_id uuid, p_bill_id uuid, p_over numeric, p_unpaid numeric, p_written_off numeric,
                                                     out money numeric, out other numeric)
language plpgsql stable security definer
set search_path = ''
as $$
begin
  money := greatest(coalesce(p_over, 0), 0);
  other := 0;
  if money = 0 then
    return;
  end if;
  select coalesce(sum(case m.base_key when 'loyalty_points' then app.points_line_left(p)
                                      else least(app.prepaid_line_left(p), app.prepaid_line_live_left(p)) end), 0) into other
  from public.payments p
  join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
  where p.tenant_id = p_tenant_id and p.bill_id = p_bill_id and p.kind = 'final'
    and m.base_key in ('loyalty_points', 'prepaid_balance');
  money := money - least(p_written_off, money);
  other := least(other + p_unpaid, money);
  money := money - other;
end;
$$;
create or replace function app.money_give_back_split(p_tenant_id uuid, p_bill_id uuid, p_over numeric, out money numeric, out other numeric)
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_pl record;
begin
  money := 0;
  other := 0;
  if coalesce(p_over, 0) > 0 then
    select * into v_pl from app.money_pay_later_not_paid(p_tenant_id, p_bill_id);
    select x.money, x.other into money, other
    from app.money_give_back_parts(p_tenant_id, p_bill_id, p_over, v_pl.unpaid, v_pl.written_off) x;
  end if;
end;
$$;
revoke execute on function app.money_pay_later_lines(uuid, uuid), app.money_pay_later_not_paid(uuid, uuid),
  app.money_written_off_over(uuid, uuid, numeric), app.money_give_back_split(uuid, uuid, numeric),
  app.money_give_back_parts(uuid, uuid, numeric, numeric, numeric) from public, anon, authenticated;
grant execute on function app.money_pay_later_lines(uuid, uuid), app.money_pay_later_not_paid(uuid, uuid),
  app.money_written_off_over(uuid, uuid, numeric), app.money_give_back_split(uuid, uuid, numeric),
  app.money_give_back_parts(uuid, uuid, numeric, numeric, numeric) to service_role;

-- DL-5708: what was written off goes back in no way, so the older rules that give something back by themselves
-- (points, prepaid credit, Pay Later of a cancelled order) and a correction by hand leave it out too.
create or replace function app.points_give_back_over_core(p_job jobs, p_reason text, p_key_text text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_bill   uuid := coalesce(p_job.trip_id, p_job.id);
  v_totals record;
  v_over   numeric;
  v_pay    public.payments;
  v_left   numeric;
  v_take   numeric;
begin
  if not exists (select 1 from public.payments p
                 join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
                 where p.tenant_id = p_job.tenant_id and p.bill_id = v_bill and p.kind = 'final'
                   and m.base_key = 'loyalty_points') then
    return;
  end if;
  perform app.points_lock(p_job.tenant_id, p_job.customer_id);
  perform app.money_lock_holder(v_bill);
  select * into v_totals from app.money_bill_totals(p_job.tenant_id, v_bill);
  v_over := -v_totals.balance_due_amount;
  v_over := v_over - app.money_written_off_over(p_job.tenant_id, v_bill, v_over);
  for v_pay in
    select p.* from public.payments p
    join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
    where p.tenant_id = p_job.tenant_id and p.bill_id = v_bill and p.kind = 'final' and m.base_key = 'loyalty_points'
    order by p.created_at desc, p.id desc
  loop
    exit when v_over <= 0;
    v_left := app.points_line_left(v_pay);
    v_take := least(v_left, v_over);
    continue when v_take <= 0;
    perform app.points_give_back(v_pay, v_take, p_reason, md5(p_key_text || ':' || v_pay.id::text)::uuid);
    v_over := v_over - v_take;
  end loop;
end;
$function$;
create or replace function app.prepaid_give_back_over(p_job jobs, p_reason text, p_key_text text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_bill   uuid := coalesce(p_job.trip_id, p_job.id);
  v_totals record;
  v_over   numeric;
  v_pay    public.payments;
  v_take   numeric;
begin
  if p_job.id is null or not exists (
       select 1 from public.payments p
       join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
       where p.tenant_id = p_job.tenant_id and p.bill_id = v_bill and p.kind = 'final' and m.base_key = 'prepaid_balance') then
    return;
  end if;
  perform app.money_lock_holder(v_bill);
  select * into v_totals from app.money_bill_totals(p_job.tenant_id, v_bill);
  v_over := -v_totals.balance_due_amount;
  v_over := v_over - app.money_written_off_over(p_job.tenant_id, v_bill, v_over);
  for v_pay in
    select p.* from public.payments p
    join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
    where p.tenant_id = p_job.tenant_id and p.bill_id = v_bill and p.kind = 'final' and m.base_key = 'prepaid_balance'
    order by p.created_at desc, p.id desc
  loop
    exit when v_over <= 0;
    v_take := least(app.prepaid_line_left(v_pay), app.prepaid_line_live_left(v_pay), v_over);
    continue when v_take <= 0;
    perform app.money_lock_branch(v_pay.branch_id);
    insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                                 collected_by_staff_id, collected_by_external_driver_id, is_desk_collection,
                                 corrects_payment_id, reason, business_date, request_key, created_by)
    values (v_pay.tenant_id, v_pay.branch_id, v_pay.job_id, v_pay.bill_id, 'correction_minus', v_pay.payment_mode_id,
            v_pay.is_cash_like, v_take, v_pay.collected_by_staff_id, v_pay.collected_by_external_driver_id,
            v_pay.is_desk_collection, v_pay.id, p_reason, app.money_open_date(v_pay.tenant_id, v_pay.branch_id),
            md5(p_key_text || ':' || v_pay.id::text)::uuid, coalesce(app.points_actor(v_pay.tenant_id), v_pay.created_by));
    v_over := v_over - v_take;
  end loop;
end;
$function$;
create or replace function app.pay_later_reverse_on_cancel(p_job jobs)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_bill    uuid := coalesce(p_job.trip_id, p_job.id);
  v_totals  record;
  v_over    numeric;
  v_wallet  public.wallets;
  v_staff   uuid;
  v_pay     record;
  v_take    numeric;
  v_corr    uuid;
  v_charge  uuid;
begin
  if p_job.customer_id is null then
    return;
  end if;
  -- Nothing to do unless the bill has a Pay Later payment line.
  if not exists (select 1 from public.payments p
                 join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
                 where p.tenant_id = p_job.tenant_id and p.bill_id = v_bill and p.kind = 'final' and m.base_key = 'pay_later') then
    return;
  end if;
  perform app.money_lock_holder(v_bill);
  select * into v_totals from app.money_bill_totals(p_job.tenant_id, v_bill);
  v_over := -v_totals.balance_due_amount;
  if v_over <= 0 then
    return;
  end if;
  v_staff := coalesce(app.current_staff_id(), p_job.cancelled_by);
  select * into v_wallet from public.wallets w
  where w.tenant_id = p_job.tenant_id and w.customer_id = p_job.customer_id
  for update;
  if v_wallet.id is null then
    return;
  end if;
  -- With the account locked: never what was written off. What was paid off is money, and goes back as money (DL-5709).
  v_over := v_over - app.money_written_off_over(p_job.tenant_id, v_bill, v_over);

  for v_pay in
    select p.*, p.amount - coalesce((select sum(c.amount) from public.payments c
                                      where c.tenant_id = p.tenant_id and c.corrects_payment_id = p.id
                                        and c.kind = 'correction_minus'), 0) as left_amount
    from public.payments p
    join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
    where p.tenant_id = p_job.tenant_id and p.bill_id = v_bill and p.kind = 'final' and m.base_key = 'pay_later'
    order by p.created_at desc, p.id desc
  loop
    v_take := least(coalesce((select l.unpaid from app.money_pay_later_lines(p_job.tenant_id, p_job.customer_id) l
                              where l.payment_id = v_pay.id), 0),
                    v_over, v_wallet.pay_later_balance_amount);
    continue when v_take <= 0;
    perform app.money_lock_branch(v_pay.branch_id);
    insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                                 collected_by_staff_id, collected_by_external_driver_id, is_desk_collection,
                                 corrects_payment_id, reason, business_date, request_key, created_by)
    values (v_pay.tenant_id, v_pay.branch_id, v_pay.job_id, v_pay.bill_id, 'correction_minus', v_pay.payment_mode_id,
            v_pay.is_cash_like, v_take, v_pay.collected_by_staff_id, v_pay.collected_by_external_driver_id,
            v_pay.is_desk_collection, v_pay.id, 'Job cancelled: Pay Later reversed',
            app.money_open_date(v_pay.tenant_id, v_pay.branch_id), gen_random_uuid(), coalesce(v_staff, v_pay.created_by))
    returning id into v_corr;
    insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, entry_kind, amount, job_id, payment_id,
                                       reason, business_date, request_key, created_by)
    values (p_job.tenant_id, p_job.branch_id, v_wallet.id, v_wallet.customer_id, 'cancel_reversal', v_take, p_job.id, v_corr,
            'Job cancelled', app.money_open_date(p_job.tenant_id, p_job.branch_id), gen_random_uuid(),
            coalesce(v_staff, v_pay.created_by));
    v_over := v_over - v_take;
    select * into v_wallet from public.wallets w where w.id = v_wallet.id;
    exit when v_over <= 0 or v_wallet.pay_later_balance_amount <= 0;
  end loop;
end;
$function$;
create or replace function app.money_correct_payment(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller    record;
  v_key       uuid := app.money_key(p_args ->> 'request_key');
  v_orig      public.payments;
  v_job       public.jobs;
  v_amount    numeric;
  v_left      numeric;
  v_reason    text := app.money_text(p_args ->> 'reason', 300);
  v_collector app.money_collector_t;
  v_mode      uuid;
  v_kind      text;
  v_prev      jsonb;
  v_orig_pl   boolean;
  v_wallet    public.wallets;
  v_line      record;
  v_id        uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_prev := app.money_repeat('payments', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  select * into v_orig from public.payments p
  where p.tenant_id = v_caller.tenant_id and p.id = nullif(p_args ->> 'payment_id', '')::uuid;
  if v_orig.id is null then
    perform app.jobs_fail('not_found', 'Payment not found.', 'P0002');
  end if;
  if v_orig.kind in ('correction_plus', 'correction_minus') then
    perform app.jobs_fail('correct_original', 'Correct the original payment line.');
  end if;
  if v_orig.kind = 'pay_later_settlement' then
    return app.pay_later_correct_settlement(p_args, v_orig, v_key);
  end if;
  v_job := app.money_load_job(v_orig.job_id);
  if not coalesce(app.has_permission('money.make_correction') and app.can_see_branch_for(v_job.branch_id, 'money'), false) then
    perform app.jobs_fail('not_allowed', 'You cannot make money corrections.', '42501');
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  v_amount := app.money_amount(p_args ->> 'amount');
  v_orig_pl := exists (select 1 from public.payment_modes m
                       where m.tenant_id = v_orig.tenant_id and m.id = v_orig.payment_mode_id and m.base_key = 'pay_later');

  if p_args ->> 'direction' = 'minus' then
    v_kind := 'correction_minus';
    select v_orig.amount + coalesce(sum(case when c.kind = 'correction_plus' then c.amount else -c.amount end), 0)
      into v_left
    from public.payments c where c.tenant_id = v_orig.tenant_id and c.corrects_payment_id = v_orig.id;
    -- Nothing is ever added back to a Pay Later line: a plus on it is in another mode, and is not left on Pay Later.
    if v_orig_pl then
      v_left := app.points_line_left(v_orig);
    end if;
    if v_amount > v_left then
      perform app.jobs_fail('correction_too_large', 'A correction cannot take back more than is left of this payment.');
    end if;
    v_mode := v_orig.payment_mode_id;
    v_collector := row(v_orig.collected_by_staff_id, v_orig.collected_by_external_driver_id,
                       v_orig.is_desk_collection)::app.money_collector_t;
    if v_orig.collected_by_staff_id is not null and not v_orig.is_desk_collection then
      perform app.money_lock_holder(v_orig.collected_by_staff_id);
    end if;
    if v_orig_pl then
      select * into v_wallet from public.wallets w
      where w.tenant_id = v_job.tenant_id and w.customer_id = v_job.customer_id
      for update;
      if v_wallet.id is null or v_wallet.pay_later_balance_amount < v_amount then
        perform app.jobs_fail('pay_later_already_paid',
                              'The customer has already paid off this Pay Later amount. Correct the settlement first.');
      end if;
      -- Only what is still owed of this very payment, not what is owed for another order (DL-5709).
      select l.unpaid, l.written_off into v_line from app.money_pay_later_lines(v_job.tenant_id, v_job.customer_id) l
      where l.payment_id = v_orig.id;
      if v_amount > coalesce(v_line.unpaid, 0) then
        if v_line.written_off > 0 then
          perform app.jobs_fail('pay_later_written_off', 'This Pay Later amount was written off. There is nothing left of it to take back.');
        end if;
        perform app.jobs_fail('pay_later_already_paid',
                              'The customer has already paid off this Pay Later amount. Correct the settlement first.');
      end if;
    end if;
  elsif p_args ->> 'direction' = 'plus' then
    v_kind := 'correction_plus';
    v_mode := coalesce(nullif(p_args ->> 'payment_mode_id', '')::uuid, v_orig.payment_mode_id);
    if exists (select 1 from public.payment_modes m
               where m.tenant_id = v_orig.tenant_id and m.id = v_mode and m.base_key = 'pay_later') then
      perform app.jobs_fail('pay_later_final_only', 'Pay Later cannot be added by a correction. Choose the mode the customer paid in.');
    end if;
    if p_args ? 'collected_by_staff_id' or p_args ? 'collected_by_external_driver_id' then
      v_collector := app.money_collector(v_job, p_args);
    else
      v_collector := row(v_orig.collected_by_staff_id, v_orig.collected_by_external_driver_id,
                         v_orig.is_desk_collection)::app.money_collector_t;
    end if;
  else
    perform app.jobs_fail('value_invalid', 'Choose more or less.', '22023');
  end if;

  v_id := app.money_insert_payment(v_job, v_kind, v_mode, v_amount, null, v_collector, v_orig.id, v_reason, v_key);
  if v_kind = 'correction_minus' and v_orig_pl then
    insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, entry_kind, amount, job_id, payment_id,
                                       corrects_entry_id, reason, business_date, request_key, created_by)
    values (v_job.tenant_id, v_job.branch_id, v_wallet.id, v_wallet.customer_id, 'correction_minus', v_amount, v_job.id, v_id,
            (select e.id from public.wallet_entries e where e.tenant_id = v_orig.tenant_id and e.payment_id = v_orig.id),
            v_reason, app.money_open_date(v_job.tenant_id, v_job.branch_id), gen_random_uuid(), v_caller.staff_id);
  end if;
  return jsonb_build_object('id', v_id);
end;
$function$;

-- The oldest order still owed is the same one everywhere: here for the customer page, the reminder, and the order a
-- payment or write-off is written on. Until now a cancelled order's reversal counted as paying the oldest one.
create or replace function app.pay_later_oldest_unpaid(p_tenant_id uuid, p_customer_id uuid,
                                                       out oldest_at timestamptz, out job_id uuid, out branch_id uuid)
language sql stable security definer
set search_path = ''
as $$
  select l.charged_at, l.job_id, l.branch_id
  from app.money_pay_later_lines(p_tenant_id, p_customer_id) l
  where l.unpaid > 0
  order by l.place
  limit 1
$$;
create or replace function public.pay_later_list(p_search text DEFAULT NULL::text, p_owing_only boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_search  text := nullif(btrim(coalesce(p_search, '')), '');
  v_default numeric;
  v_rows    jsonb;
begin
  if v_tenant is null or app.current_staff_id() is null or not coalesce(app.can_read_wallets(), false) then
    return null;
  end if;
  if v_search is not null and char_length(v_search) > 60 then
    v_search := left(v_search, 60);
  end if;
  select ts.pay_later_default_limit_amount into v_default from public.tenant_settings ts where ts.tenant_id = v_tenant;

  -- The oldest unpaid date of every listed customer in one pass (same rule as app.money_pay_later_lines, DL-5709: a
  -- correction or cancellation lowers its own order, then what was paid off or written off settles the oldest orders
  -- first). Set-based, so 5,000 owing customers stay well inside the 0.5 s budget (review S2). The few customers with
  -- records merged into them, or with a received payment corrected later, are read one by one: there it matters what was
  -- owed at that moment.
  with w as (
    select w.customer_id, w.pay_later_balance_amount as balance, w.pay_later_limit_amount, w.last_reminder_at,
           c.name, c.mobile
    from public.wallets w
    join public.customers c on c.tenant_id = w.tenant_id and c.id = w.customer_id and c.status = 'active'
    where w.tenant_id = v_tenant
      and (not coalesce(p_owing_only, true) or w.pay_later_balance_amount > 0)
      and (v_search is null
           or c.name ilike '%' || replace(replace(replace(v_search, '\', '\\'), '%', '\%'), '_', '\_') || '%'
           or c.mobile like '%' || regexp_replace(v_search, '[^0-9]', '', 'g') || '%' and v_search ~ '[0-9]{3,}')
  ),
  fam as (
    select w.customer_id as root, c.id as member
    from w join public.customers c
      on c.tenant_id = v_tenant and (c.id = w.customer_id or c.merged_into_customer_id = w.customer_id)
  ),
  alone as (
    select m.root from fam m where m.member <> m.root
    union
    select w.customer_id from w join public.wallet_entries x on x.tenant_id = v_tenant and x.customer_id = w.customer_id
      and x.bucket = 'pay_later' and x.entry_kind = 'correction_plus'
    union
    select w.customer_id from w join public.wallet_entries x on x.tenant_id = v_tenant and x.customer_id = w.customer_id
      and x.bucket = 'pay_later' and x.entry_kind = 'correction_minus'
    join public.payments k on k.tenant_id = v_tenant and k.id = x.payment_id
    join public.payments s on s.tenant_id = v_tenant and s.id = k.corrects_payment_id and s.kind = 'pay_later_settlement'
  ),
  e as (
    select f.root, x.entry_kind, x.amount, x.created_at, x.id, x.payment_id
    from fam f
    join public.wallet_entries x on x.tenant_id = v_tenant and x.customer_id = f.member and x.bucket = 'pay_later'
    where f.root not in (select a.root from alone a)
  ),
  corrected as (
    select c.corrects_payment_id as payment_id, sum(e.amount) as amount
    from e join public.payments c on c.tenant_id = v_tenant and c.id = e.payment_id
    where e.entry_kind in ('cancel_reversal', 'correction_minus')
    group by c.corrects_payment_id
  ),
  paid as (
    select e.root, sum(e.amount) as paid
    from e
    where e.entry_kind in ('settlement', 'write_off')
    group by e.root
  ),
  runs as (
    select e.root, e.created_at,
           sum(e.amount - coalesce(k.amount, 0)) over (partition by e.root order by e.created_at, e.id) as running
    from e left join corrected k on k.payment_id = e.payment_id
    where e.entry_kind = 'charge'
  ),
  oldest as (
    select r.root, min(r.created_at) as oldest_at
    from runs r left join paid p on p.root = r.root
    where r.running > coalesce(p.paid, 0)
    group by r.root
    union all
    select m.root, o.oldest_at
    from alone m
    cross join lateral app.pay_later_oldest_unpaid(v_tenant, m.root) o
  )
  select coalesce(jsonb_agg(jsonb_build_object('customer_id', w.customer_id, 'name', w.name, 'mobile', w.mobile,
                                               'balance', w.balance,
                                               'limit', coalesce(w.pay_later_limit_amount, v_default, 0),
                                               'has_own_limit', w.pay_later_limit_amount is not null,
                                               'oldest_unpaid_at', w.oldest_at, 'last_reminder_at', w.last_reminder_at)
                            order by w.oldest_at nulls last, w.balance desc, w.name), '[]')
    into v_rows
  from (select w.*, o.oldest_at from w left join oldest o on o.root = w.customer_id
        order by o.oldest_at nulls last, w.balance desc, w.name
        limit 500) w;

  return jsonb_build_object(
    'rows', v_rows,
    'total_owed', coalesce((select sum(w.pay_later_balance_amount) from public.wallets w where w.tenant_id = v_tenant), 0),
    'customers_owing', (select count(*) from public.wallets w where w.tenant_id = v_tenant and w.pay_later_balance_amount > 0),
    'is_on', coalesce((select ts.is_pay_later_on from public.tenant_settings ts where ts.tenant_id = v_tenant), false),
    'can_remind', true);
end;
$function$;
create or replace function app.job_money_blockers(p_job_id uuid)
 RETURNS text[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_job  public.jobs;
  v_out  text[] := '{}';
  v_bal  numeric;
begin
  select * into v_job from public.jobs where id = p_job_id;
  if v_job.id is null then
    return v_out;
  end if;
  if not (app.money_job_invoice_amount(v_job.tenant_id, v_job.id) > 0
          or exists (select 1 from public.invoice_rows r
                     where r.tenant_id = v_job.tenant_id and r.job_id = v_job.id and r.row_kind = 'no_invoice')
          or app.complaints_redo_without_invoice(v_job.id)) then
    v_out := v_out || 'invoice_missing'::text;
  end if;
  select t.balance_due_amount into v_bal from app.money_bill_totals(v_job.tenant_id, app.money_bill_id(v_job)) t;
  -- DL-5704: paid less, with the reason recorded for at least this much, no longer holds the order open.
  if v_bal > 0 and v_bal > coalesce((select sp.amount from public.short_payments sp
                                     where sp.tenant_id = v_job.tenant_id and sp.bill_id = app.money_bill_id(v_job)
                                     order by sp.created_at desc, sp.id desc limit 1), 0) then
    v_out := v_out || 'balance_due'::text;
  end if;
  return v_out;
end;
$function$;

create or replace function app.money_record_payment(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller    record;
  v_key       uuid := app.money_key(p_args ->> 'request_key');
  v_job       public.jobs;
  v_kind      text := p_args ->> 'kind';
  v_amount    numeric;
  v_totals    record;
  v_collector app.money_collector_t;
  v_reason    text := app.money_text(p_args ->> 'reason', 300);
  v_reference text;
  v_prev      jsonb;
  v_only      boolean;
  v_late      boolean := false;
  v_mode      public.payment_modes;
  v_is_pl     boolean;
  v_wallet    public.wallets;
  v_limit     numeric;
  v_override  text;
  v_id        uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_prev := app.money_repeat('payments', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  if v_kind is null or v_kind not in ('advance', 'final', 'refund') then
    perform app.jobs_fail('value_invalid', 'Choose advance, final or refund.', '22023');
  end if;
  v_job := app.money_load_job(nullif(p_args ->> 'job_id', '')::uuid);
  if not app.money_may_record(v_job) then
    perform app.jobs_fail('not_allowed', 'You cannot record money on this job.', '42501');
  end if;
  -- DL-5708: money goes back to a customer only through the office, never by the word of who took it.
  if v_kind = 'refund' and not app.money_is_office(v_job) then
    perform app.jobs_fail('office_refunds', 'The office records money given back.', '42501');
  end if;
  v_amount := app.money_amount(p_args ->> 'amount');
  if p_args ->> 'reference' is not null and btrim(p_args ->> 'reference') <> '' then
    v_reference := app.money_text(p_args ->> 'reference', 80);
    if v_reference is null or v_reference ~ '[[:cntrl:]]' then
      perform app.jobs_fail('reference_invalid', 'The reference is too long.');
    end if;
  end if;
  select * into v_mode from public.payment_modes m
  where m.tenant_id = v_job.tenant_id and m.id = nullif(p_args ->> 'payment_mode_id', '')::uuid;
  v_is_pl := coalesce(v_mode.base_key = 'pay_later', false);
  -- Pay Later is a mode of the final payment only (section 7.2).
  if v_is_pl and v_kind <> 'final' then
    perform app.jobs_fail('pay_later_final_only', 'Pay Later is used only for the final payment.');
  end if;
  v_collector := app.money_collector(v_job, p_args);
  -- DL-1903: a workspace can take payment at the desk only. Then money held by someone on the job
  -- (field cash) or by an external driver is refused; the desk records it as its own.
  -- Loyalty points are not money anyone holds, so they stay allowed (review N2, DL-1909).
  if v_kind in ('advance', 'final') and (v_collector.driver_id is not null or not coalesce(v_collector.is_desk, false))
     and coalesce(v_mode.base_key, '') <> 'loyalty_points'
     and not app.workspace_field_payment_allowed(v_job.tenant_id, v_job.workspace_id) then
    perform app.jobs_fail('field_payment_off', 'In this workspace payment is taken at the desk, not by field staff.', '42501');
  end if;
  select * into v_totals from app.money_bill_totals(v_job.tenant_id, app.money_bill_id(v_job));

  if v_kind = 'advance' then
    if v_job.completed_at is not null or v_job.cancelled_at is not null then
      perform app.jobs_fail('job_ended', 'An advance is taken before the job is completed.');
    end if;
    if exists (select 1 from public.invoice_rows r where r.tenant_id = v_job.tenant_id
                                                    and r.bill_id = app.money_bill_id(v_job)) then
      if v_totals.balance_due_amount <= 0 then
        perform app.jobs_fail('nothing_due', 'Nothing is due on this bill.');
      end if;
      if v_amount > v_totals.balance_due_amount then
        perform app.jobs_fail('more_than_due', 'The amount is more than the balance due.');
      end if;
    end if;
    v_only := app.workspace_assigned_only(v_job.tenant_id, v_job.workspace_id);
    if coalesce(v_only, false) and app.money_job_has_field_person(v_job) and not app.is_assigned_to_job(v_job.id) then
      perform app.jobs_fail('assigned_only', 'Only the assigned field person can take money while someone is on the job.', '42501');
    end if;
  elsif v_kind = 'final' then
    -- DL-5705: what a customer still owes on a completed order is received by the office, as its own payment.
    v_late := v_job.completed_at is not null and v_job.cancelled_at is null and v_totals.balance_due_amount > 0
              and app.money_is_office(v_job);
    if (v_job.completed_at is not null or v_job.cancelled_at is not null) and not v_late then
      perform app.jobs_fail('job_ended', 'This job is closed. Use a correction.');
    end if;
    if v_job.is_pending_lead then
      perform app.jobs_fail('pending_lead', 'Confirm the lead first.');
    end if;
    if v_totals.balance_due_amount <= 0 then
      perform app.jobs_fail('nothing_due', 'Nothing is due on this bill.');
    end if;
    if v_amount > v_totals.balance_due_amount then
      perform app.jobs_fail('more_than_due', 'The amount is more than the balance due.');
    end if;
    v_only := app.workspace_assigned_only(v_job.tenant_id, v_job.workspace_id);
    if coalesce(v_only, false) and not v_late and app.money_job_has_field_person(v_job) and not app.is_assigned_to_job(v_job.id) then
      perform app.jobs_fail('assigned_only', 'Only the assigned field person can take the final payment.', '42501');
    end if;
  else
    if v_reason is null then
      perform app.jobs_fail('reason_required', 'Give the reason for the refund.');
    end if;
    if v_amount > -v_totals.balance_due_amount then
      perform app.jobs_fail('more_than_paid', 'A refund cannot be more than was paid above the bill.');
    end if;
    -- What the customer still owes on Pay Later, or was let off, was never paid: it is not given back in money.
    if v_amount > (select g.money from app.money_give_back_split(v_job.tenant_id, app.money_bill_id(v_job), -v_totals.balance_due_amount) g)
       and exists (select 1 from app.money_pay_later_not_paid(v_job.tenant_id, app.money_bill_id(v_job)) n where n.unpaid > 0 or n.written_off > 0) then
      perform app.jobs_fail('pay_later_refund_first', 'Part of this bill is still owed on Pay Later. Correct that payment first.');
    end if;
    if v_collector.staff_id is not null and not v_collector.is_desk then
      perform app.money_lock_holder(v_collector.staff_id);
    end if;
  end if;

  if v_is_pl then
    -- The customer's balance + this amount may not pass their limit, unless a manager (Owner or
    -- "Set Pay Later limits" in this branch) allows it with a reason, which is kept on the charge.
    if v_job.customer_id is null then
      perform app.jobs_fail('pay_later_no_customer', 'Pay Later needs a customer on the job.');
    end if;
    -- A walk-in whose number is still pending may later turn out to be another customer (review B1).
    if v_job.is_number_pending then
      perform app.jobs_fail('pay_later_number_pending', 'Add the customer''s mobile number before Pay Later.');
    end if;
    if not coalesce((select ts.is_pay_later_on from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id), false) then
      perform app.jobs_fail('pay_later_off', 'Pay Later is switched off for this company.');
    end if;
    v_wallet := app.pay_later_wallet(v_job.tenant_id, v_job.customer_id, v_caller.staff_id);
    v_limit := app.pay_later_limit(v_wallet);
    if v_wallet.pay_later_balance_amount + v_amount > v_limit then
      v_override := app.money_text(p_args ->> 'pay_later_override_reason', 300);
      if v_override is null then
        perform app.jobs_fail('pay_later_over_limit', 'This takes the customer above their Pay Later limit.');
      end if;
      if not coalesce(app.has_permission('money.set_pay_later_limits') and app.can_see_branch_for(v_job.branch_id, 'money'), false) then
        perform app.jobs_fail('pay_later_override_not_allowed', 'Only a manager can allow Pay Later above the limit.', '42501');
      end if;
    end if;
  end if;

  v_id := app.money_insert_payment(v_job, v_kind, v_mode.id, v_amount, v_reference, v_collector,
                                   null, case when v_kind = 'refund' then v_reason end, v_key);

  if v_is_pl then
    insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, entry_kind, amount, job_id, payment_id,
                                       is_over_limit, override_reason, business_date, request_key, created_by)
    values (v_job.tenant_id, v_job.branch_id, v_wallet.id, v_wallet.customer_id, 'charge', v_amount, v_job.id, v_id,
            v_override is not null, v_override, app.money_open_date(v_job.tenant_id, v_job.branch_id), gen_random_uuid(),
            v_caller.staff_id);
  end if;
  return jsonb_build_object('id', v_id);
end;
$function$;

create or replace function app.money_complete_and_collect(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller   record;
  v_key      uuid := app.money_key(p_args ->> 'request_key');
  v_job      public.jobs;
  v_pays     jsonb := p_args -> 'payments';
  v_pay      jsonb;
  v_i        integer := 0;
  v_ids      jsonb := '[]'::jsonb;
  v_number   text := nullif(btrim(p_args ->> 'invoice_number'), '');
  v_amount   text := nullif(btrim(p_args ->> 'invoice_amount'), '');
  v_note     text := nullif(btrim(p_args ->> 'proof_note'), '');
  v_who      jsonb := '{}'::jsonb;
  v_out      jsonb;
  v_expected numeric;
  v_live     numeric;
  v_short    text := app.money_text(p_args ->> 'short_reason', 300);
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.money_load_job(nullif(p_args ->> 'job_id', '')::uuid);

  -- A repeat of this same save (same key: its parts are already there, or it had no parts) by the
  -- person who completed the job returns the same answer and writes nothing.
  if v_job.completed_at is not null then
    if v_job.completed_by = v_caller.staff_id
       and (exists (select 1 from public.payments p
                    where p.tenant_id = v_job.tenant_id and p.request_key = app.money_part_key(v_key, 'pay1'))
            or exists (select 1 from public.invoice_rows r
                       where r.tenant_id = v_job.tenant_id and r.request_key = app.money_part_key(v_key, 'invoice'))
            or exists (select 1 from public.short_payments sp
                       where sp.tenant_id = v_job.tenant_id and sp.request_key = app.money_part_key(v_key, 'short'))
            or (coalesce(jsonb_array_length(case when jsonb_typeof(v_pays) = 'array' then v_pays end), 0) = 0
                and v_number is null and v_amount is null)) then
      return jsonb_build_object('completed', true, 'repeated', true);
    end if;
    perform app.jobs_fail('job_ended', 'This job is closed.');
  end if;
  if v_job.cancelled_at is not null then
    perform app.jobs_fail('job_ended', 'This job is closed.');
  end if;
  if v_job.is_pending_lead then
    perform app.jobs_fail('pending_lead', 'Confirm the lead first.');
  end if;

  if v_pays is null or jsonb_typeof(v_pays) = 'null' then
    v_pays := '[]'::jsonb;
  end if;
  if jsonb_typeof(v_pays) <> 'array' or jsonb_array_length(v_pays) > 6 then
    perform app.jobs_fail('value_invalid', 'Give at most six payment lines.', '22023');
  end if;

  -- A window opened earlier must not save over what others did since (review B1): the balance it
  -- showed must still be the balance now, and it may add the invoice only while there is none.
  begin
    v_expected := (p_args ->> 'expected_balance')::numeric;
  exception when others then
    v_expected := null;
  end;
  if v_expected is null then
    perform app.jobs_fail('value_invalid', 'Open the window again.', '22023');
  end if;
  select t.balance_due_amount into v_live from app.money_bill_totals(v_job.tenant_id, app.money_bill_id(v_job)) t;
  if v_live is distinct from v_expected then
    perform app.jobs_fail('due_changed', 'The amount to collect has changed. Open the window again.');
  end if;
  if (v_number is not null or v_amount is not null)
     and not ('invoice_missing' = any (app.job_money_blockers(v_job.id))) then
    perform app.jobs_fail('invoice_exists', 'The invoice is already entered. Open the window again.');
  end if;

  -- Who has the money: the same choice for every line (the person themself by default).
  if p_args ? 'collected_by_staff_id' then
    v_who := v_who || jsonb_build_object('collected_by_staff_id', p_args -> 'collected_by_staff_id');
  end if;
  if p_args ? 'collected_by_external_driver_id' then
    v_who := v_who || jsonb_build_object('collected_by_external_driver_id', p_args -> 'collected_by_external_driver_id');
  end if;

  -- 1. The invoice (DL-855): asked for here when the bill has none and the job is not marked "No invoice".
  if v_number is not null or v_amount is not null then
    v_out := app.money_add_invoice_row(jsonb_build_object(
      'job_id', v_job.id, 'invoice_number', v_number, 'amount', v_amount,
      'request_key', app.money_part_key(v_key, 'invoice')));
  end if;

  -- 2. The balance, in one or more of the company's payment modes (DL-856). Each line is a final
  -- payment with every rule of record_payment (active mode, not more than the balance, Pay Later
  -- limit and override, "only the assigned person" switch).
  for v_pay in select value from jsonb_array_elements(v_pays)
  loop
    v_i := v_i + 1;
    if jsonb_typeof(v_pay) <> 'object' then
      perform app.jobs_fail('value_invalid', 'A payment line is not valid.', '22023');
    end if;
    v_out := app.money_record_payment(v_who || jsonb_build_object(
      'job_id', v_job.id, 'kind', 'final',
      'payment_mode_id', v_pay -> 'payment_mode_id',
      'amount', v_pay ->> 'amount',
      'reference', v_pay ->> 'reference',
      'pay_later_override_reason', v_pay ->> 'pay_later_override_reason',
      'request_key', app.money_part_key(v_key, 'pay' || v_i)));
    v_ids := v_ids || jsonb_build_array(v_out -> 'id');
  end loop;

  -- DL-5704: the customer paid less. The bill stays as it is; the rest is recorded with the reason and stays
  -- due. Only someone who may take the money here can say so.
  if v_short is not null then
    perform app.money_lock_branch(v_job.branch_id);
    select t.balance_due_amount into v_live from app.money_bill_totals(v_job.tenant_id, app.money_bill_id(v_job)) t;
    if v_live > 0 then
      if not app.money_may_collect(v_job) then
        perform app.jobs_fail('not_allowed', 'You cannot take the payment on this job.', '42501');
      end if;
      insert into public.short_payments (tenant_id, branch_id, job_id, bill_id, amount, reason, business_date,
                                         request_key, created_by)
      values (v_job.tenant_id, v_job.branch_id, v_job.id, app.money_bill_id(v_job), v_live, v_short,
              app.money_open_date(v_job.tenant_id, v_job.branch_id), app.money_part_key(v_key, 'short'), v_caller.staff_id);
    end if;
  end if;

  -- 3. Completed, through the same rules as the Completed button (a person on the job also leaves
  -- the delivery note). Unpaid balance or a missing invoice refuses it, and the whole save with it.
  if app.field_on_team(v_job) then
    perform app.field_complete(v_job.id, v_note);
  else
    perform public.move_job_stage(v_job.id, app.jobs_tag_stage(v_job.tenant_id, v_job.workspace_id, 'completed'), null);
  end if;
  return jsonb_build_object('completed', true, 'payment_ids', v_ids);
end;
$function$;

-- ---------------------------------------------------------------------------
-- 3. A product leaves only with its bill
-- ---------------------------------------------------------------------------

-- The same moments as "hold until the advance is paid" (DL-5340): leaving for Dispatched or In progress. An
-- order already out is not held, also after On hold; one brought back to Ready is checked when it leaves again.
create or replace function app.tg_jobs_bill_before_dispatch() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_to_tag   text;
  v_from_tag text;
begin
  if new.stage_id is null or new.stage_id is not distinct from old.stage_id or new.cancelled_at is not null then
    return new;
  end if;
  -- The daily demo loader builds a made-up day that already includes orders on the road.
  if coalesce(current_setting('app.demo_loading', true), '') = 'on' then
    return new;
  end if;
  select s.tag into v_to_tag from public.workspace_stages s where s.tenant_id = new.tenant_id and s.id = new.stage_id;
  if v_to_tag is null or v_to_tag not in ('dispatched', 'in_progress') then
    return new;
  end if;
  select s.tag into v_from_tag from public.workspace_stages s where s.tenant_id = old.tenant_id and s.id = old.stage_id;
  if v_from_tag in ('dispatched', 'in_progress') then
    return new;
  end if;
  if v_from_tag = 'on_hold' and exists (
       select 1
       from (select s.tag from public.job_stage_history h
             join public.workspace_stages s on s.tenant_id = h.tenant_id and s.id = h.from_stage_id
             where h.tenant_id = old.tenant_id and h.job_id = old.id and s.tag <> 'on_hold'
             order by h.created_at desc limit 1) hold_began
       where hold_began.tag in ('dispatched', 'in_progress')) then
    return new;
  end if;
  if app.money_is_product(new) and 'invoice_missing' = any (app.job_money_blockers(new.id)) then
    perform app.jobs_fail('bill_missing', 'Enter the bill before this order leaves, or mark it "No invoice".');
  end if;
  return new;
end;
$$;
revoke execute on function app.tg_jobs_bill_before_dispatch() from public, anon;
grant execute on function app.tg_jobs_bill_before_dispatch() to authenticated, service_role;

create trigger jobs_bill_before_dispatch before update of stage_id on public.jobs
  for each row execute function app.tg_jobs_bill_before_dispatch();

-- ---------------------------------------------------------------------------
-- 4. Balance due, and money to give back
-- ---------------------------------------------------------------------------

-- The few rows that can leave a finished bill uneven are found by these, not by adding up every bill.
create index invoice_rows_reason_idx on public.invoice_rows (tenant_id, branch_id, bill_id)
  where row_kind <> 'no_invoice' and reason is not null;
create index delivery_fees_reason_idx on public.delivery_fees (tenant_id, branch_id, bill_id) where reason is not null;
create index urgent_surcharges_reason_idx on public.urgent_surcharges (tenant_id, branch_id, bill_id) where reason is not null;
create index payments_changed_idx on public.payments (tenant_id, branch_id, bill_id)
  where corrects_payment_id is not null or kind = 'refund';
create index payments_advance_idx on public.payments (tenant_id, branch_id, bill_id) where kind = 'advance';
create index jobs_cancelled_branch_idx on public.jobs (tenant_id, branch_id) where cancelled_at is not null;

-- What is left to pay on many bills at once: the same sum as app.money_bill_totals gives for one bill. A test compares
-- the two on every kind of bill; whoever changes one changes both.
create or replace function app.money_bill_balances(p_tenant_id uuid, p_bill_ids uuid[]) returns table (bill_id uuid, balance numeric)
language sql stable security definer
set search_path = ''
as $$
  with b as (select distinct u.id from unnest(p_bill_ids) u(id)),
  -- The orders of a bill that are not cancelled: the order itself, or those of the trip.
  open_jobs as (
    select b.id as bill_id, j.id as job_id, coalesce(j.trip_id, j.id) = b.id as is_on_bill
    from b join public.jobs j on j.id = b.id and j.tenant_id = p_tenant_id and j.cancelled_at is null
    union
    select b.id, j.id, true
    from b join public.jobs j on j.trip_id = b.id and j.tenant_id = p_tenant_id and j.cancelled_at is null
  ),
  invoiced as (
    select b.id, sum(r.amount) as amount
    from b join public.invoice_rows r on r.tenant_id = p_tenant_id and r.bill_id = b.id
    join public.jobs j on j.tenant_id = r.tenant_id and j.id = r.job_id and j.cancelled_at is null
    group by b.id
  ),
  fees as (
    select distinct on (f.bill_id) f.bill_id as id, f.amount
    from b join public.delivery_fees f on f.tenant_id = p_tenant_id and f.bill_id = b.id
    where exists (select 1 from open_jobs o where o.bill_id = b.id and o.is_on_bill)
    order by f.bill_id, f.created_at desc, f.id desc
  ),
  surcharges as (
    select x.id, sum(x.amount) as amount
    from (select distinct on (o.bill_id, u.job_id) o.bill_id as id, u.amount
          from open_jobs o join public.urgent_surcharges u on u.tenant_id = p_tenant_id and u.job_id = o.job_id
          order by o.bill_id, u.job_id, u.created_at desc, u.id desc) x
    group by x.id
  ),
  -- Pay Later settlements and tips pay no bill, and neither do their corrections.
  paid as (
    select b.id, sum(p.signed_amount) as amount
    from b join public.payments p on p.tenant_id = p_tenant_id and p.bill_id = b.id
    left join public.payments o on o.tenant_id = p.tenant_id and o.id = p.corrects_payment_id
    where p.kind not in ('pay_later_settlement', 'tip') and (o.id is null or o.kind not in ('pay_later_settlement', 'tip'))
    group by b.id
  )
  select b.id, coalesce(i.amount, 0) + coalesce(f.amount, 0) + coalesce(s.amount, 0) - coalesce(p.amount, 0)
  from b
  left join invoiced i on i.id = b.id
  left join fees f on f.id = b.id
  left join surcharges s on s.id = b.id
  left join paid p on p.id = b.id
$$;
revoke execute on function app.money_bill_balances(uuid, uuid[]) from public, anon, authenticated;
grant execute on function app.money_bill_balances(uuid, uuid[]) to service_role;

-- Every finished bill of a branch that is not even: above zero the customer still owes, below zero money
-- goes back to the customer. A bill with an order still open is not finished. On completion a bill is even
-- unless a short payment was recorded or the advance was more than the bill came to; after that only a
-- correction, a refund, a changed fee, a bill added later or a cancellation can change it. Each of those
-- leaves a row found here.
create or replace function app.money_open_balances(p_tenant_id uuid, p_branch_id uuid)
returns table (bill_id uuid, job_id uuid, job_number text, customer_id uuid, balance numeric, reason text, recorded_by uuid,
               money_back numeric, other_back numeric, since timestamptz)
language sql stable security definer
set search_path = ''
as $$
  with touched as (
    select sp.bill_id from public.short_payments sp where sp.tenant_id = p_tenant_id and sp.branch_id = p_branch_id
    union
    select r.bill_id from public.invoice_rows r
    where r.tenant_id = p_tenant_id and r.branch_id = p_branch_id and r.row_kind <> 'no_invoice' and r.reason is not null
    union
    select f.bill_id from public.delivery_fees f
    where f.tenant_id = p_tenant_id and f.branch_id = p_branch_id and f.reason is not null
    union
    -- Taking a surcharge off a bill always has a reason.
    select u.bill_id from public.urgent_surcharges u
    where u.tenant_id = p_tenant_id and u.branch_id = p_branch_id and u.reason is not null
    union
    select p.bill_id from public.payments p
    where p.tenant_id = p_tenant_id and p.branch_id = p_branch_id and (p.corrects_payment_id is not null or p.kind = 'refund')
    union
    -- Advances above the bill itself; a delivery fee that covers the rest is counted below.
    select a.bill_id
    from (select p.bill_id, sum(p.signed_amount) as amount from public.payments p
          where p.tenant_id = p_tenant_id and p.branch_id = p_branch_id and p.kind = 'advance' group by p.bill_id) a
    left join (select r.bill_id, sum(r.amount) as amount from public.invoice_rows r
               where r.tenant_id = p_tenant_id group by r.bill_id) i on i.bill_id = a.bill_id
    where a.amount > coalesce(i.amount, 0)
    union
    select coalesce(j.trip_id, j.id) from public.jobs j
    where j.tenant_id = p_tenant_id and j.branch_id = p_branch_id and j.cancelled_at is not null
      and exists (select 1 from public.payments p where p.tenant_id = j.tenant_id and p.bill_id = coalesce(j.trip_id, j.id))
  ),
  finished as (
    select t.bill_id, x.job_id, x.job_number, x.customer_id, x.ended_at
    from touched t
    cross join lateral (
      select (array_agg(j.id order by j.cancelled_at is not null, j.job_number))[1] as job_id,
             (array_agg(j.job_number order by j.cancelled_at is not null, j.job_number))[1] as job_number,
             (array_agg(j.customer_id order by j.cancelled_at is not null, j.job_number))[1] as customer_id,
             max(coalesce(j.cancelled_at, j.completed_at)) as ended_at,
             bool_and(j.cancelled_at is not null or j.completed_at is not null) as is_finished
      from public.jobs j
      where j.tenant_id = p_tenant_id and (j.id = t.bill_id or j.trip_id = t.bill_id)) x
    where x.is_finished
  ),
  uneven as (
    select f.*, b.balance
    from finished f
    join app.money_bill_balances(p_tenant_id, (select array_agg(x.bill_id) from finished x)) b on b.bill_id = f.bill_id
    where b.balance <> 0
  ),
  -- Each customer's Pay Later is read once, however many of their bills are here.
  pay_later as (
    select p.id, p.bill_id, coalesce(c.merged_into_customer_id, c.id) as owner_id
    from uneven u
    join public.payments p on p.tenant_id = p_tenant_id and p.bill_id = u.bill_id and p.kind = 'final'
    join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id and m.base_key = 'pay_later'
    join public.jobs j on j.tenant_id = p.tenant_id and j.id = p.job_id
    join public.customers c on c.tenant_id = j.tenant_id and c.id = j.customer_id
    where u.balance < 0
  ),
  not_paid as (
    select p.bill_id, sum(l.unpaid) as unpaid, sum(l.written_off) as written_off
    from (select distinct y.owner_id from pay_later y) k
    cross join lateral app.money_pay_later_lines(p_tenant_id, k.owner_id) l
    join pay_later p on p.id = l.payment_id
    group by p.bill_id
  )
  select f.bill_id, f.job_id, f.job_number, f.customer_id, f.balance, s.reason, s.created_by,
         coalesce(g.money, 0), coalesce(g.other, 0), f.ended_at
  from uneven f
  left join not_paid n on n.bill_id = f.bill_id
  left join lateral (select sp.reason, sp.created_by from public.short_payments sp
                     where sp.tenant_id = p_tenant_id and sp.bill_id = f.bill_id
                     order by sp.created_at desc, sp.id desc limit 1) s on true
  left join lateral (select x.money, x.other from app.money_give_back_parts(p_tenant_id, f.bill_id, -f.balance, coalesce(n.unpaid, 0), coalesce(n.written_off, 0)) x
                     where f.balance < 0) g on true
  -- Paid above the bill only by Pay Later that was written off: nothing is owed either way.
  where f.balance > 0 or g.money > 0 or g.other > 0
$$;
revoke execute on function app.money_open_balances(uuid, uuid) from public, anon, authenticated;
grant execute on function app.money_open_balances(uuid, uuid) to service_role;

-- The branches whose balances a person works with (DL-5706): whoever may record payments for the whole branch, or
-- may see all its cash. Seeing the orders of a branch is not enough.
create or replace function app.money_balance_branch_ids() returns uuid[]
language sql stable
set search_path = ''
as $$
  select case when app.permission_scope('money.record_payment') = 'full' or app.has_permission('money.view_all_cash')
              then app.visible_branch_ids_for('money') else '{}'::uuid[] end
$$;
revoke execute on function app.money_balance_branch_ids() from public, anon, authenticated;
grant execute on function app.money_balance_branch_ids() to service_role;

-- The page "Balance due". Null for anyone who may not work with the branch's balances.
create or replace function public.money_balance_due(p_branch_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant   uuid := app.current_tenant_id();
  v_ids      uuid[] := app.money_balance_branch_ids();
  v_branches jsonb;
  v_branch   uuid;
begin
  select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by b.name, b.id) into v_branches
  from public.branches b where b.tenant_id = v_tenant and b.is_active and b.id = any (v_ids);
  v_branch := coalesce(p_branch_id, (v_branches -> 0 ->> 'id')::uuid);
  if v_tenant is null or v_branch is null or not coalesce(v_branch = any (v_ids), false)
     or not exists (select 1 from public.branches b where b.tenant_id = v_tenant and b.id = v_branch) then
    return null;
  end if;
  return (
    with b as (
      select o.*, c.name as customer_name, sp.full_name as by_name
      from app.money_open_balances(v_tenant, v_branch) o
      left join public.customers c on c.tenant_id = v_tenant and c.id = o.customer_id
      left join public.staff_profiles sp on sp.tenant_id = v_tenant and sp.id = o.recorded_by
    )
    select jsonb_build_object(
      'branches', coalesce(v_branches, '[]'), 'branch_id', v_branch,
      'due', coalesce((select jsonb_agg(jsonb_build_object('job_id', b.job_id, 'job_number', b.job_number,
                         'customer_name', b.customer_name, 'balance', b.balance, 'reason', b.reason, 'by', b.by_name, 'since', b.since)
                         order by b.since, b.job_number) from b where b.balance > 0), '[]'),
      -- 'other': paid above the bill, but not in money. It goes back by correcting that payment (DL-5708).
      'give_back', coalesce((select jsonb_agg(jsonb_build_object('job_id', b.job_id, 'job_number', b.job_number,
                         'customer_name', b.customer_name, 'amount', b.money_back, 'other', b.other_back, 'since', b.since)
                         order by b.since, b.job_number) from b where b.balance < 0), '[]')));
end;
$$;
revoke all on function public.money_balance_due(uuid) from public, anon;
grant execute on function public.money_balance_due(uuid) to authenticated, service_role;

-- Who closes a branch's day: whoever has that permission there, and the person in charge where they do it.
create or replace function app.money_closing_staff(p_tenant_id uuid, p_branch_id uuid) returns setof uuid
language sql stable security definer
set search_path = ''
as $$
  select w from app.branch_staff_with(p_tenant_id, p_branch_id, 'money.close_day') w
  union
  select b.in_charge_staff_id from public.branches b
  join public.staff_profiles sp on sp.tenant_id = b.tenant_id and sp.id = b.in_charge_staff_id and sp.status = 'active'
  where b.tenant_id = p_tenant_id and b.id = p_branch_id and b.is_active and b.is_in_charge_day_closer
    and not app.staff_area_off_at(p_tenant_id, b.in_charge_staff_id, b.id, 'money')
$$;

-- The company's owners who are active.
create or replace function app.money_owner_ids(p_tenant_id uuid) returns setof uuid
language sql stable security definer
set search_path = ''
as $$
  select sp.id from public.staff_profiles sp
  join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id
  where sp.tenant_id = p_tenant_id and sp.status = 'active' and r.is_built_in and r.base_key = 'owner'
$$;
revoke execute on function app.money_closing_staff(uuid, uuid), app.money_owner_ids(uuid) from public, anon, authenticated;
grant execute on function app.money_closing_staff(uuid, uuid), app.money_owner_ids(uuid) to service_role;

-- A cancelled order whose money was already taken (P1A-223). Runs after the triggers that put Pay Later,
-- prepaid credits, points and vouchers back, so only real money is left.
create or replace function app.tg_jobs_money_give_back() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_bill    uuid := app.money_bill_id(new);
  v_back    numeric;
  v_to      uuid;
  v_told    boolean := false;
begin
  -- The bill of a trip got smaller: pay still Calculated follows it (DL-5703). With no order left on the bill
  -- the pay of the trip already made stays as it was.
  if exists (select 1 from public.jobs j where j.tenant_id = new.tenant_id and (j.id = v_bill or j.trip_id = v_bill)
                                           and j.cancelled_at is null) then
    perform app.driver_pay_follow_bill(new.tenant_id, v_bill);
  end if;
  if exists (select 1 from public.jobs j where j.tenant_id = new.tenant_id and (j.id = v_bill or j.trip_id = v_bill)
                                           and j.completed_at is null and j.cancelled_at is null) then
    return null;
  end if;
  select g.money into v_back
  from app.money_bill_totals(new.tenant_id, v_bill) t, app.money_give_back_split(new.tenant_id, v_bill, -t.balance_due_amount) g;
  if v_back <= 0 then
    return null;
  end if;
  for v_to in
    select m from app.money_branch_managers(new.tenant_id, new.branch_id, 'money') m
    union
    select w from app.money_closing_staff(new.tenant_id, new.branch_id) w
  loop
    v_told := true;
    perform app.notify(new.tenant_id, v_to, 'money.give_back',
                       jsonb_build_object('job_number', new.job_number, 'amount', v_back),
                       'jobs', new.id, '/jobs/' || new.id);
  end loop;
  -- A branch with nobody to tell: the owner hears of it.
  if not v_told then
    for v_to in select o from app.money_owner_ids(new.tenant_id) o loop
      perform app.notify(new.tenant_id, v_to, 'money.give_back',
                         jsonb_build_object('job_number', new.job_number, 'amount', v_back),
                         'jobs', new.id, '/jobs/' || new.id);
    end loop;
  end if;
  return null;
end;
$$;
revoke execute on function app.tg_jobs_money_give_back() from public, anon;
grant execute on function app.tg_jobs_money_give_back() to authenticated, service_role;

create trigger jobs_zz_money_give_back after update of cancelled_at on public.jobs
  for each row when (old.cancelled_at is null and new.cancelled_at is not null)
  execute function app.tg_jobs_money_give_back();

-- ---------------------------------------------------------------------------
-- 5. Driver pay follows the bill while it is still Calculated
-- ---------------------------------------------------------------------------

create or replace function app.tg_driver_payouts_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  if tg_op = 'DELETE' then
    raise exception 'Driver payout lines are never deleted.' using errcode = '42501';
  end if;
  -- A new line starts Calculated (it is approved and settled by the payout actions, never made so),
  -- and a staff member on it is a driver.
  if tg_op = 'INSERT' then
    if new.status <> 'calculated' or new.approved_at is not null or new.settled_at is not null then
      raise exception 'A payout line starts as Calculated.' using errcode = '23514';
    end if;
    if new.staff_id is not null and not exists (
         select 1 from public.staff_profiles sp
         join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id
         where sp.tenant_id = new.tenant_id and sp.id = new.staff_id and r.is_driver) then
      raise exception 'Only drivers have payout lines.' using errcode = '23514';
    end if;
    return new;
  end if;
  if (new.branch_id, new.line_kind, new.profile_id, new.staff_id, new.external_driver_id, new.trip_id, new.job_id,
      new.corrects_payout_id, new.reason, new.business_date, new.request_key)
     is distinct from
     (old.branch_id, old.line_kind, old.profile_id, old.staff_id, old.external_driver_id, old.trip_id, old.job_id,
      old.corrects_payout_id, old.reason, old.business_date, old.request_key) then
    raise exception 'A payout line''s driver, job and calculation never change.' using errcode = '42501';
  end if;
  -- DL-5703: a bill or delivery fee typed after the order left is worked into a line that is still Calculated.
  -- Only app.driver_pay_follow_bill does this: the figures it replaces must be the first of the line's history.
  if (new.calculated_amount, new.calculation) is distinct from (old.calculated_amount, old.calculation)
     and (old.status <> 'calculated' or old.line_kind <> 'payout'
          or new.calculation -> 'earlier' -> 0 is distinct from
             jsonb_build_object('amount', old.calculated_amount, 'order_value', old.calculation -> 'order_value',
                                'delivery_fee', old.calculation -> 'delivery_fee')) then
    raise exception 'A payout line''s driver, job and calculation never change.' using errcode = '42501';
  end if;
  if old.status = 'settled' then
    raise exception 'A settled payout line never changes. Add a correction instead.' using errcode = '42501';
  end if;
  if (new.override_amount, new.override_reason, new.tip_amount) is distinct from (old.override_amount, old.override_reason, old.tip_amount)
     and old.status <> 'calculated' then
    raise exception 'The amount can be changed only before the line is approved.' using errcode = '42501';
  end if;
  if new.status is distinct from old.status
     and not ((old.status = 'calculated' and new.status = 'approved') or (old.status = 'approved' and new.status = 'settled')) then
    raise exception 'A payout line cannot move from % to %.', old.status, new.status using errcode = '42501';
  end if;
  if (new.approved_at, new.approved_by) is distinct from (old.approved_at, old.approved_by) and old.status <> 'calculated' then
    raise exception 'An approval cannot change.' using errcode = '42501';
  end if;
  return new;
end;
$function$;

-- Works the bill's present value and delivery fee into its Calculated lines, with the rules and the distance
-- the line was made with. The figures it replaces are kept in the line's history. A line someone set by
-- hand keeps their amount; an approved or settled line is never touched (P2-098, P2-099).
create or replace function app.driver_pay_follow_bill(p_tenant_id uuid, p_bill_id uuid) returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_line   public.driver_payouts;
  v_totals record;
  v_calc   jsonb;
begin
  if not exists (select 1 from public.driver_payouts d
                 where d.tenant_id = p_tenant_id and d.line_kind = 'payout' and d.status = 'calculated'
                   and coalesce(d.trip_id, d.job_id) = p_bill_id and d.calculation ? 'rules') then
    return;
  end if;
  select * into v_totals from app.money_bill_totals(p_tenant_id, p_bill_id);
  for v_line in
    select * from public.driver_payouts d
    where d.tenant_id = p_tenant_id and d.line_kind = 'payout' and d.status = 'calculated'
      and coalesce(d.trip_id, d.job_id) = p_bill_id and d.calculation ? 'rules'
    order by d.id
    for update
  loop
    continue when (v_line.calculation ->> 'order_value')::numeric is not distinct from v_totals.invoice_amount
              and (v_line.calculation ->> 'delivery_fee')::numeric is not distinct from v_totals.delivery_fee_amount;
    v_calc := v_line.calculation
              || app.driver_pay_math(v_line.calculation -> 'rules', (v_line.calculation ->> 'distance_km')::numeric,
                                     v_totals.invoice_amount, v_totals.delivery_fee_amount)
              || jsonb_build_object('earlier',
                   jsonb_build_array(jsonb_build_object('amount', v_line.calculated_amount,
                                                        'order_value', v_line.calculation -> 'order_value',
                                                        'delivery_fee', v_line.calculation -> 'delivery_fee'))
                   || coalesce(v_line.calculation -> 'earlier', '[]'));
    update public.driver_payouts set calculated_amount = (v_calc ->> 'amount')::numeric, calculation = v_calc
    where id = v_line.id;
  end loop;
end;
$$;

create or replace function app.tg_driver_pay_follow_bill() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  perform app.driver_pay_follow_bill(new.tenant_id, new.bill_id);
  return null;
end;
$$;
revoke execute on function app.driver_pay_follow_bill(uuid, uuid), app.tg_driver_pay_follow_bill() from public, anon;
grant execute on function app.tg_driver_pay_follow_bill() to authenticated, service_role;

create trigger invoice_rows_driver_pay after insert on public.invoice_rows
  for each row when (new.row_kind <> 'no_invoice') execute function app.tg_driver_pay_follow_bill();
create trigger delivery_fees_driver_pay after insert on public.delivery_fees
  for each row execute function app.tg_driver_pay_follow_bill();

-- ---------------------------------------------------------------------------
-- 6. The payment panel says who may do what
-- ---------------------------------------------------------------------------

create or replace function public.money_job_panel(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_job     public.jobs;
  v_bill    uuid;
  v_totals  record;
  v_me      uuid := app.current_staff_id();
  v_only    boolean;
  v_manager boolean;
  v_pl      jsonb;
  v_back    record;
begin
  select * into v_job from public.jobs j where j.id = p_job_id and j.tenant_id = app.current_tenant_id();
  if v_job.id is null or not app.can_see_job(v_job.branch_id, v_job.id)
     or not app.can_see_job_part(v_job.branch_id, v_job.id, 'money') then
    return null;
  end if;
  v_bill := app.money_bill_id(v_job);
  select * into v_totals from app.money_bill_totals(v_job.tenant_id, v_bill);
  select * into v_back from app.money_give_back_split(v_job.tenant_id, v_bill, -v_totals.balance_due_amount);
  v_only := app.workspace_assigned_only(v_job.tenant_id, v_job.workspace_id);
  v_only := coalesce(v_only, false);
  v_manager := coalesce(app.is_owner() or (app.manages_branch(v_job.branch_id) and app.can_see_branch_for(v_job.branch_id, 'money')), false);
  -- Pay Later at the final payment (DL-701): what this job's customer owes, their limit and what
  -- is still available, so the screen can warn before the database refuses. Only when the company
  -- has Pay Later on and the job has a customer.
  select case when coalesce(ts.is_pay_later_on, false) and v_job.customer_id is not null then
           jsonb_build_object('balance', coalesce(w.pay_later_balance_amount, 0),
                              'limit', coalesce(w.pay_later_limit_amount, ts.pay_later_default_limit_amount),
                              'available', greatest(coalesce(w.pay_later_limit_amount, ts.pay_later_default_limit_amount)
                                                    - coalesce(w.pay_later_balance_amount, 0), 0),
                              'may_override', coalesce(app.has_permission('money.set_pay_later_limits')
                                                       and app.can_see_branch_for(v_job.branch_id, 'money'), false))
         end
    into v_pl
  from public.tenant_settings ts
  left join public.wallets w on w.tenant_id = ts.tenant_id and w.customer_id = v_job.customer_id
  where ts.tenant_id = v_job.tenant_id;
  return jsonb_build_object(
    'job_id', v_job.id,
    'bill_id', v_bill,
    'is_trip', v_job.trip_id is not null,
    'job_status', case when v_job.cancelled_at is not null then 'cancelled'
                       when v_job.completed_at is not null then 'completed'
                       when v_job.is_pending_lead then 'pending_lead' else 'open' end,
    'totals', jsonb_build_object('invoice', v_totals.invoice_amount, 'delivery_fee', v_totals.delivery_fee_amount,
                                 'grand_total', v_totals.grand_total_amount, 'paid', v_totals.paid_amount,
                                 'balance_due', v_totals.balance_due_amount),
    'jobs', coalesce((select jsonb_agg(jsonb_build_object('id', j.id, 'job_number', j.job_number, 'workspace_id', j.workspace_id,
                                                          'workspace_name', w.display_name,
                                                          'is_cancelled', j.cancelled_at is not null,
                                                          'is_completed', j.completed_at is not null)
                                       order by j.job_number)
                      from public.jobs j join public.workspaces w on w.tenant_id = j.tenant_id and w.id = j.workspace_id
                      where j.tenant_id = v_job.tenant_id and (j.id = v_bill or j.trip_id = v_bill)), '[]'),
    'invoice_rows', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'job_id', r.job_id, 'kind', r.row_kind,
                                                                  'invoice_number', r.invoice_number, 'amount', r.amount,
                                                                  'corrects_row_id', r.corrects_row_id, 'reason', r.reason,
                                                                  'created_at', r.created_at, 'created_by_name', s.full_name,
                                                                  -- Entered by the person looking: a service's own bill (DL-5702).
                                                                  'is_mine', r.created_by is not distinct from v_me)
                                               order by r.created_at, r.id)
                              from public.invoice_rows r
                              left join public.staff_profiles s on s.tenant_id = r.tenant_id and s.id = r.created_by
                              where r.tenant_id = v_job.tenant_id and r.bill_id = v_bill), '[]'),
    'delivery_fee', (select jsonb_build_object('is_customer_paying', f.is_customer_paying, 'amount', f.amount,
                                               'created_at', f.created_at)
                     from public.delivery_fees f where f.tenant_id = v_job.tenant_id and f.bill_id = v_bill
                     order by f.created_at desc, f.id desc limit 1),
    'payments', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'job_id', p.job_id, 'kind', p.kind,
                                                              'mode_id', p.payment_mode_id, 'mode_name', m.name,
                                                              'is_cash_like', p.is_cash_like, 'amount', p.amount,
                                                              'signed_amount', p.signed_amount, 'reference', p.reference,
                                                              'collected_by_name', coalesce(cs.full_name, d.name),
                                                              'is_driver', p.collected_by_external_driver_id is not null,
                                                              'is_desk', p.is_desk_collection,
                                                              'corrects_payment_id', p.corrects_payment_id,
                                                              'reason', p.reason, 'business_date', p.business_date,
                                                              'created_at', p.created_at, 'created_by_name', cb.full_name)
                                           order by p.created_at, p.id)
                          from public.payments p
                          join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
                          left join public.staff_profiles cs on cs.tenant_id = p.tenant_id and cs.id = p.collected_by_staff_id
                          left join public.external_drivers d on d.tenant_id = p.tenant_id and d.id = p.collected_by_external_driver_id
                          left join public.staff_profiles cb on cb.tenant_id = p.tenant_id and cb.id = p.created_by
                          where p.tenant_id = v_job.tenant_id and p.bill_id = v_bill
                            and app.money_is_bill_payment(p)), '[]'),
    'modes', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'is_cash_like', m.is_cash_like,
                                                           'base_key', m.base_key) order by m.sort_order, m.name)
                       from public.payment_modes m
                       where m.tenant_id = v_job.tenant_id and m.is_active and not m.is_locked), '[]'),
    'collectors', coalesce((select jsonb_agg(jsonb_build_object('staff_id', s.id, 'name', s.full_name,
                                                                'is_me', s.id = v_me, 'on_job', true) order by s.full_name)
                            from public.staff_profiles s
                            where s.tenant_id = v_job.tenant_id and s.id = any (app.money_job_team(v_job))), '[]'),
    'external_driver', (select jsonb_build_object('id', d.id, 'name', d.name) from public.external_drivers d
                        where d.tenant_id = v_job.tenant_id and d.id = v_job.external_driver_id),
    'me', jsonb_build_object('staff_id', v_me, 'on_job', v_me = any (app.money_job_team(v_job))),
    -- For the branch manager's "Allow a driver above the cash limit" step (review of PR 15, S4):
    -- the company limit, the branch's external drivers with the cash they hold, and the overrides
    -- already recorded for this bill.
    'driver_limit', case when v_manager then jsonb_build_object(
      'limit', app.money_driver_limit(v_job.tenant_id),
      'drivers', coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name, 'pending', x.pending,
                                                               'is_over_limit', x.pending > app.money_driver_limit(v_job.tenant_id))
                                            order by d.name)
                           from public.external_drivers d
                           cross join lateral (select app.money_driver_cash(v_job.tenant_id, d.id) as pending) x
                           where d.tenant_id = v_job.tenant_id and d.is_active
                             and (not exists (select 1 from public.external_driver_branches eb
                                              where eb.tenant_id = d.tenant_id and eb.driver_id = d.id)
                                  or exists (select 1 from public.external_driver_branches eb
                                             where eb.tenant_id = d.tenant_id and eb.driver_id = d.id
                                               and eb.branch_id = v_job.branch_id and eb.is_enabled)
                                  or d.id = v_job.external_driver_id)), '[]'),
      'overrides', coalesce((select jsonb_agg(jsonb_build_object('driver_name', d.name, 'reason', o.reason,
                                                                 'by', s.full_name, 'at', o.created_at)
                                              order by o.created_at)
                             from public.cash_limit_overrides o
                             join public.jobs oj on oj.tenant_id = o.tenant_id and oj.id = o.job_id
                             join public.external_drivers d on d.tenant_id = o.tenant_id and d.id = o.external_driver_id
                             left join public.staff_profiles s on s.tenant_id = o.tenant_id and s.id = o.created_by
                             where o.tenant_id = v_job.tenant_id and coalesce(oj.trip_id, oj.id) = v_bill), '[]'))
    end,
    'pay_later', v_pl,
    -- How much of what was paid above the bill can go back as money (DL-5708).
    'money_back', v_back.money,
    'other_back', v_back.other,
    -- The last time this bill was completed with money still due (DL-5704).
    'short', (select jsonb_build_object('amount', sp.amount, 'reason', sp.reason, 'by', s.full_name, 'at', sp.created_at)
              from public.short_payments sp
              left join public.staff_profiles s on s.tenant_id = sp.tenant_id and s.id = sp.created_by
              where sp.tenant_id = v_job.tenant_id and sp.bill_id = v_bill
              order by sp.created_at desc, sp.id desc limit 1),
    'can', jsonb_build_object(
      'record', app.money_may_record(v_job),
      -- DL-5701: who may enter or change the bill, and the delivery fee.
      'bill', app.money_may_bill(v_job) and v_job.cancelled_at is null,
      'refund', app.money_may_record(v_job) and app.money_is_office(v_job),
      'fee', app.money_may_record(v_job) and v_job.cancelled_at is null
             and app.money_bill_extra_refusal(v_job, exists (
                   select 1 from public.delivery_fees d where d.tenant_id = v_job.tenant_id and d.bill_id = v_bill
                                                          and d.created_by is distinct from v_me)) is null,
      -- DL-5702: whether they may put right only the bill they entered.
      'correct_own', v_job.completed_at is null and v_job.cancelled_at is null and app.field_on_team(v_job)
                     and not app.money_is_product(v_job) and app.money_may_record(v_job),
      -- DL-5705: what is still due on a completed order.
      'late_payment', v_job.completed_at is not null and v_job.cancelled_at is null and v_totals.balance_due_amount > 0
                      and app.money_is_office(v_job),
      'correct', app.has_permission('money.make_correction') and app.can_see_branch_for(v_job.branch_id, 'money'),
      'final', app.money_may_record(v_job)
               and not (v_only and app.money_job_has_field_person(v_job) and not app.is_assigned_to_job(v_job.id))
               -- DL-1903 (review N1): a desk-only workspace does not offer collecting to its field people.
               and not (app.is_assigned_to_job(v_job.id) and not app.workspace_field_payment_allowed(v_job.tenant_id, v_job.workspace_id)),
      -- DL-098: the same rule for an advance.
      'advance', app.money_may_record(v_job)
                 and not (v_only and app.money_job_has_field_person(v_job) and not app.is_assigned_to_job(v_job.id))
                 and not (app.is_assigned_to_job(v_job.id) and not app.workspace_field_payment_allowed(v_job.tenant_id, v_job.workspace_id)),
      'override_driver_limit', v_manager and v_job.completed_at is null and v_job.cancelled_at is null,
      'edit_number', case when v_job.completed_at is null then app.money_may_bill(v_job) and v_job.cancelled_at is null
                          else app.jobs_can_edit(v_job) and app.can_see_job_part(v_job.branch_id, v_job.id, 'money') end)
  );
end;
$function$;

select app.p4_mirror_support_reads();
