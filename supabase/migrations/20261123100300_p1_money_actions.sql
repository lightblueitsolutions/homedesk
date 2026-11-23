-- P1 money 4/5: every money action, and the one server-only door they go through.
-- Tier C (money, permissions). Phase 1 sections 9.2 to 9.6; decisions DL-090 to DL-098.
--
-- Every action is a security definer function in the app schema. Signed-in users cannot call any
-- of them: only public.money_action can, and only the HomeDesk server can call that (with the
-- person's live session and the visitor's verified internet address, the same design as PR 5's
-- access_action and the jobs door). Each action checks, itself: the person is signed in, the job,
-- branch or person belongs to their tenant and is visible to them, the permission and its scope,
-- and the money rules. Refusals carry a short key in HINT that the screen turns into words.
--
-- Every action that saves money takes the screen's one-time key (request_key): the same key again
-- returns the first result and saves nothing (a double tap, a retried request on a weak signal).

-- ---------------------------------------------------------------------------
-- Shared pieces
-- ---------------------------------------------------------------------------

create or replace function app.money_text(p_value text, p_max integer) returns text
language sql immutable
set search_path = ''
as $$ select case when char_length(btrim(p_value)) between 1 and p_max then btrim(p_value) end $$;

-- A money amount from the screen: a plain number with at most two decimals, above zero, below
-- 100 crore (9 digits). Anything else is refused (no negative numbers are ever typed: the kind gives the sign).
create or replace function app.money_amount(p_value text) returns numeric
language plpgsql immutable
set search_path = ''
as $$
begin
  if p_value is null or p_value !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' or p_value::numeric <= 0 then
    perform app.jobs_fail('amount_invalid', 'Type an amount above zero with at most two decimals.');
  end if;
  return p_value::numeric(14, 2);
end;
$$;

create or replace function app.money_key(p_value text) returns uuid
language plpgsql immutable
set search_path = ''
as $$
begin
  if p_value is null or p_value !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    perform app.jobs_fail('request_key_invalid', 'Refresh the page and try again.', '22023');
  end if;
  return p_value::uuid;
end;
$$;

-- Loads a job of the caller's tenant that the caller may see, locks it, and locks its bill so two
-- payments on one bill are worked out one after the other.
create or replace function app.money_load_job(p_job_id uuid) returns public.jobs
language plpgsql
set search_path = ''
as $$
declare
  v_job public.jobs;
begin
  v_job := app.jobs_load(p_job_id);
  perform app.money_lock_holder(app.money_bill_id(v_job));
  return v_job;
end;
$$;

-- May the caller record money on this job ("Record payments": full scope in a branch they can see,
-- or "own" on their own job)?
create or replace function app.money_may_record(p_job public.jobs) returns boolean
language plpgsql stable
set search_path = ''
as $$
declare
  v_scope text := app.permission_scope('money.record_payment');
begin
  -- Never null: a missing permission gives a null scope, and "if not null" would let the caller through.
  return coalesce((v_scope = 'full' and app.can_see_branch(p_job.branch_id))
               or (v_scope = 'own' and p_job.id = any (app.my_job_ids())), false);
end;
$$;

-- The job's team: assigned and accompanying staff, and the company driver.
create or replace function app.money_job_team(p_job public.jobs) returns uuid[]
language sql stable
set search_path = ''
as $$
  select coalesce(array_agg(distinct x), '{}')
  from (
    select a.staff_id as x from public.job_assignments a
    where a.tenant_id = p_job.tenant_id and a.job_id = p_job.id and a.removed_at is null
    union all
    select p_job.driver_staff_id where p_job.driver_staff_id is not null
  ) t
$$;

-- Is anyone on the job (assigned person or company driver)? DL-012 applies only then (DL-075).
create or replace function app.money_job_has_field_person(p_job public.jobs) returns boolean
language sql stable
set search_path = ''
as $$
  select p_job.driver_staff_id is not null
      or exists (select 1 from public.job_assignments a
                 where a.tenant_id = p_job.tenant_id and a.job_id = p_job.id and a.removed_at is null
                   and a.assignment_role = 'assigned')
$$;

-- Returns the earlier result of a repeated one-time key (or null). A key used by someone else is refused.
create or replace function app.money_repeat(p_table text, p_tenant_id uuid, p_key uuid) returns jsonb
language plpgsql stable
set search_path = ''
as $$
declare
  v_row jsonb;
begin
  execute format('select to_jsonb(t) from public.%I t where t.tenant_id = $1 and t.request_key = $2', p_table)
    into v_row using p_tenant_id, p_key;
  if v_row is null then
    return null;
  end if;
  if (v_row ->> 'created_by')::uuid is distinct from app.current_staff_id() then
    perform app.jobs_fail('request_key_used', 'Refresh the page and try again.', '22023');
  end if;
  return jsonb_build_object('id', v_row -> 'id', 'repeated', true);
end;
$$;

-- ---------------------------------------------------------------------------
-- Invoice rows (Phase 1 section 9.2) and "No invoice for this job" (section 7.6)
-- ---------------------------------------------------------------------------

create or replace function app.money_add_invoice_row(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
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
  if v_job.cancelled_at is not null then
    perform app.jobs_fail('job_ended', 'This job is cancelled.');
  end if;
  -- After Completed, a new invoice row is a money correction (Phase 1 section 7.8).
  if v_job.completed_at is not null then
    if not coalesce(app.has_permission('money.make_correction') and app.can_see_branch(v_job.branch_id), false) then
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
$$;

create or replace function app.money_correct_invoice_row(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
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
  if not coalesce(app.has_permission('money.make_correction') and app.can_see_branch(v_job.branch_id), false) then
    perform app.jobs_fail('not_allowed', 'You cannot make money corrections.', '42501');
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

  perform app.money_lock_branch(v_job.branch_id);
  insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount,
                                   corrects_row_id, reason, business_date, request_key, created_by)
  values (v_job.tenant_id, v_job.branch_id, v_job.id, v_row.bill_id, 'correction', null, v_delta, v_row.id, v_reason,
          app.money_open_date(v_job.tenant_id, v_job.branch_id), v_key, v_caller.staff_id)
  returning id into v_id;
  return jsonb_build_object('id', v_id);
end;
$$;

-- The invoice NUMBER of a row can be fixed (Phase 1 section 7.8): before Completed by whoever may
-- record money on the job; after Completed by the branch manager within 7 days, the Owner any time.
create or replace function app.money_set_invoice_number(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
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
  elsif not (app.jobs_can_edit(v_job) and (app.is_owner() or app.manages_branch(v_job.branch_id)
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
$$;

create or replace function app.money_mark_no_invoice(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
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
$$;

-- ---------------------------------------------------------------------------
-- Delivery fee (Phase 1 section 9.2): per bill; a change is a new row, with a reason once a fee was set.
-- ---------------------------------------------------------------------------

create or replace function app.money_set_delivery_fee(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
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
  -- Changing a fee that was set is a money change: it needs a reason. Once a job of the bill is
  -- Completed, it is a correction.
  if v_current.id is not null and v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason for changing the delivery fee.');
  end if;
  select exists (select 1 from public.jobs j where j.tenant_id = v_job.tenant_id and (j.id = v_bill or j.trip_id = v_bill)
                                               and j.completed_at is not null) into v_closed;
  if v_closed and not (app.has_permission('money.make_correction') and app.can_see_branch(v_job.branch_id)) then
    perform app.jobs_fail('not_allowed', 'After Completed, only money corrections can change the bill.', '42501');
  end if;
  if v_closed and v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;

  perform app.money_lock_branch(v_job.branch_id);
  insert into public.delivery_fees (tenant_id, branch_id, job_id, bill_id, is_customer_paying, amount, reason,
                                    business_date, request_key, created_by)
  values (v_job.tenant_id, v_job.branch_id, v_job.id, v_bill, v_paying, v_amount, v_reason,
          app.money_open_date(v_job.tenant_id, v_job.branch_id), v_key, v_caller.staff_id)
  returning id into v_id;
  return jsonb_build_object('id', v_id);
end;
$$;

-- ---------------------------------------------------------------------------
-- Payments (Phase 1 section 9.3): advance, final, refund.
-- ---------------------------------------------------------------------------

create type app.money_collector_t as (staff_id uuid, driver_id uuid, is_desk boolean);

-- Works out who has the money: a staff member of the job's team (field cash), the person recording
-- it at the desk (desk cash), or the job's external driver (driver cash).
create or replace function app.money_collector(p_job public.jobs, p_args jsonb) returns app.money_collector_t
language plpgsql stable
set search_path = ''
as $$
declare
  v_team    uuid[] := app.money_job_team(p_job);
  v_me      uuid := app.current_staff_id();
  staff_id  uuid;
  driver_id uuid;
  is_desk   boolean;
begin
  staff_id := nullif(p_args ->> 'collected_by_staff_id', '')::uuid;
  driver_id := nullif(p_args ->> 'collected_by_external_driver_id', '')::uuid;
  if driver_id is not null then
    if staff_id is not null or driver_id is distinct from p_job.external_driver_id then
      perform app.jobs_fail('collector_invalid', 'Choose who has the money.');
    end if;
    return row(null, driver_id, false)::app.money_collector_t;
  end if;
  staff_id := coalesce(staff_id, v_me);
  if staff_id = any (v_team) then
    is_desk := false;
  elsif staff_id = v_me then
    is_desk := true;
  else
    perform app.jobs_fail('collector_invalid', 'Choose someone on the job, or yourself at the desk.');
  end if;
  return row(staff_id, null, is_desk)::app.money_collector_t;
end;
$$;

create or replace function app.money_insert_payment(p_job public.jobs, p_kind text, p_mode_id uuid, p_amount numeric,
                                                    p_reference text, p_collector app.money_collector_t, p_corrects uuid,
                                                    p_reason text, p_key uuid) returns uuid
language plpgsql
set search_path = ''
as $$
declare
  v_mode     public.payment_modes;
  v_id       uuid;
  v_limit    numeric;
  v_before   numeric;
begin
  select * into v_mode from public.payment_modes m where m.tenant_id = p_job.tenant_id and m.id = p_mode_id;
  if v_mode.id is null then
    perform app.jobs_fail('mode_invalid', 'Choose a payment mode.');
  end if;
  if v_mode.is_locked or not v_mode.is_active then
    perform app.jobs_fail('mode_inactive', 'This payment mode is switched off.');
  end if;
  -- The first payment ever in a mode marks it used. Take that row's lock first, so two first
  -- payments at the same moment wait for each other instead of deadlocking (review of PR 7).
  perform 1 from public.payment_modes m
  where m.tenant_id = p_job.tenant_id and m.id = p_mode_id and m.first_used_at is null
  for no key update;
  if p_collector.driver_id is not null then
    v_before := app.money_driver_cash(p_job.tenant_id, p_collector.driver_id);
  end if;
  -- Cash going back out of someone's hand (refund, minus correction) cannot take more than they
  -- hold: if it was already handed over, a Level 2 user reverses that handover first.
  if p_kind in ('refund', 'correction_minus') and v_mode.is_cash_like and not coalesce(p_collector.is_desk, false) then
    if p_collector.staff_id is not null then
      perform app.money_lock_holder(p_collector.staff_id);
      if (select c.cash_in_hand_amount from app.money_staff_cash(p_job.tenant_id, p_collector.staff_id) c) < p_amount then
        perform app.jobs_fail('more_than_in_hand', 'This person does not hold that much cash. Reverse the handover first.');
      end if;
    elsif v_before < p_amount then
      perform app.jobs_fail('more_than_in_hand', 'This driver does not hold that much cash. Reverse the handover first.');
    end if;
  end if;

  perform app.money_lock_branch(p_job.branch_id);
  insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                               reference, collected_by_staff_id, collected_by_external_driver_id, is_desk_collection,
                               corrects_payment_id, reason, business_date, request_key, created_by)
  values (p_job.tenant_id, p_job.branch_id, p_job.id, app.money_bill_id(p_job), p_kind, v_mode.id, v_mode.is_cash_like,
          p_amount, p_reference, p_collector.staff_id, p_collector.driver_id, coalesce(p_collector.is_desk, false),
          p_corrects, p_reason, app.money_open_date(p_job.tenant_id, p_job.branch_id), p_key, app.current_staff_id())
  returning id into v_id;

  -- "External driver cash above limit": the branch managers, once, when this payment crosses it.
  if p_collector.driver_id is not null and v_mode.is_cash_like then
    v_limit := app.money_driver_limit(p_job.tenant_id);
    if v_before <= v_limit and app.money_driver_cash(p_job.tenant_id, p_collector.driver_id) > v_limit then
      perform app.notify(p_job.tenant_id, m, 'money.driver_cash_over_limit',
                         jsonb_build_object('job_number', p_job.job_number), 'external_drivers', p_collector.driver_id,
                         '/money/cash')
      from app.money_branch_managers(p_job.tenant_id, p_job.branch_id) m;
    end if;
  end if;

  -- Cash booked to someone else's hand: that person is told, with who recorded it, so nobody can
  -- park cash on a colleague unseen (review of PR 15, S3).
  if p_collector.staff_id is not null and not coalesce(p_collector.is_desk, false) and v_mode.is_cash_like
     and p_collector.staff_id is distinct from app.current_staff_id() then
    perform app.notify(p_job.tenant_id, p_collector.staff_id, 'money.cash_recorded_for_you',
                       jsonb_build_object('amount', p_amount, 'kind', p_kind, 'job_number', p_job.job_number,
                                          'by', (select s.full_name from public.staff_profiles s
                                                 where s.tenant_id = p_job.tenant_id and s.id = app.current_staff_id())),
                       'payments', v_id, '/field/cash');
  end if;
  return v_id;
end;
$$;

create or replace function app.money_record_payment(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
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
  v_amount := app.money_amount(p_args ->> 'amount');
  if p_args ->> 'reference' is not null and btrim(p_args ->> 'reference') <> '' then
    v_reference := app.money_text(p_args ->> 'reference', 80);
    if v_reference is null or v_reference ~ '[[:cntrl:]]' then
      perform app.jobs_fail('reference_invalid', 'The reference is too long.');
    end if;
  end if;
  v_collector := app.money_collector(v_job, p_args);
  select * into v_totals from app.money_bill_totals(v_job.tenant_id, app.money_bill_id(v_job));

  if v_kind = 'advance' then
    -- Advance: at first entry or any time before Completed (Phase 1 section 9.3).
    if v_job.completed_at is not null or v_job.cancelled_at is not null then
      perform app.jobs_fail('job_ended', 'An advance is taken before the job is completed.');
    end if;
    -- Once the bill is known (an invoice row or "No invoice" on any job of it), an advance cannot
    -- be more than the balance due (review of PR 15, S2). Before that the amount is open.
    if exists (select 1 from public.invoice_rows r where r.tenant_id = v_job.tenant_id
                                                    and r.bill_id = app.money_bill_id(v_job)) then
      if v_totals.balance_due_amount <= 0 then
        perform app.jobs_fail('nothing_due', 'Nothing is due on this bill.');
      end if;
      if v_amount > v_totals.balance_due_amount then
        perform app.jobs_fail('more_than_due', 'The amount is more than the balance due.');
      end if;
    end if;
    -- DL-098: with "Only the assigned field person" on, an advance while someone is on the job is
    -- that person's too, like the final payment (requirement 7; review of PR 15, S1).
    select ts.is_completion_assigned_only into v_only from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id;
    if coalesce(v_only, false) and app.money_job_has_field_person(v_job) and not app.is_assigned_to_job(v_job.id) then
      perform app.jobs_fail('assigned_only', 'Only the assigned field person can take money while someone is on the job.', '42501');
    end if;
  elsif v_kind = 'final' then
    -- Final: once, at completion, for the balance (split across modes as several final lines).
    if v_job.completed_at is not null or v_job.cancelled_at is not null then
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
    -- DL-012: with "Only the assigned field person" on, only that person takes the final payment,
    -- when someone is on the job (DL-075).
    select ts.is_completion_assigned_only into v_only from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id;
    if coalesce(v_only, false) and app.money_job_has_field_person(v_job) and not app.is_assigned_to_job(v_job.id) then
      perform app.jobs_fail('assigned_only', 'Only the assigned field person can take the final payment.', '42501');
    end if;
  else
    -- Refund: money given back, only of what was paid above the bill (a cancelled job's rows leave
    -- the bill, so its advance becomes refundable). Records only (Phase 1 section 9.3).
    if v_reason is null then
      perform app.jobs_fail('reason_required', 'Give the reason for the refund.');
    end if;
    if v_amount > -v_totals.balance_due_amount then
      perform app.jobs_fail('more_than_paid', 'A refund cannot be more than was paid above the bill.');
    end if;
    -- Cash going back out of a person's hand cannot take more than they hold.
    if v_collector.staff_id is not null and not v_collector.is_desk then
      perform app.money_lock_holder(v_collector.staff_id);
    end if;
  end if;

  return jsonb_build_object('id', app.money_insert_payment(v_job, v_kind, nullif(p_args ->> 'payment_mode_id', '')::uuid,
                                                           v_amount, v_reference, v_collector, null,
                                                           case when v_kind = 'refund' then v_reason end, v_key));
end;
$$;

-- ---------------------------------------------------------------------------
-- Payment corrections (Phase 1 sections 7.8, 9.3): a plus or minus line pointing at the payment it
-- corrects, with a reason. "Make money corrections" (OW, BM, CA). A minus line keeps the original
-- mode and collector and cannot take back more than is left of that payment.
-- ---------------------------------------------------------------------------

create or replace function app.money_correct_payment(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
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
  v_job := app.money_load_job(v_orig.job_id);
  if not coalesce(app.has_permission('money.make_correction') and app.can_see_branch(v_job.branch_id), false) then
    perform app.jobs_fail('not_allowed', 'You cannot make money corrections.', '42501');
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  v_amount := app.money_amount(p_args ->> 'amount');

  if p_args ->> 'direction' = 'minus' then
    v_kind := 'correction_minus';
    select v_orig.amount + coalesce(sum(case when c.kind = 'correction_plus' then c.amount else -c.amount end), 0)
      into v_left
    from public.payments c where c.tenant_id = v_orig.tenant_id and c.corrects_payment_id = v_orig.id;
    if v_amount > v_left then
      perform app.jobs_fail('correction_too_large', 'A correction cannot take back more than is left of this payment.');
    end if;
    v_mode := v_orig.payment_mode_id;
    v_collector := row(v_orig.collected_by_staff_id, v_orig.collected_by_external_driver_id,
                       v_orig.is_desk_collection)::app.money_collector_t;
    if v_orig.collected_by_staff_id is not null and not v_orig.is_desk_collection then
      perform app.money_lock_holder(v_orig.collected_by_staff_id);
    end if;
  elsif p_args ->> 'direction' = 'plus' then
    v_kind := 'correction_plus';
    v_mode := coalesce(nullif(p_args ->> 'payment_mode_id', '')::uuid, v_orig.payment_mode_id);
    if p_args ? 'collected_by_staff_id' or p_args ? 'collected_by_external_driver_id' then
      v_collector := app.money_collector(v_job, p_args);
    else
      v_collector := row(v_orig.collected_by_staff_id, v_orig.collected_by_external_driver_id,
                         v_orig.is_desk_collection)::app.money_collector_t;
    end if;
  else
    perform app.jobs_fail('value_invalid', 'Choose more or less.', '22023');
  end if;

  return jsonb_build_object('id', app.money_insert_payment(v_job, v_kind, v_mode, v_amount, null, v_collector,
                                                           v_orig.id, v_reason, v_key));
end;
$$;

-- ---------------------------------------------------------------------------
-- Cash handover with the shared code (Phase 1 section 9.5)
-- ---------------------------------------------------------------------------

-- Desk: picks the field person, types the amount counted; gets a 6-digit code valid 2 minutes.
create or replace function app.money_start_handover(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller   record;
  v_key      uuid := app.money_key(p_args ->> 'request_key');
  v_branch   uuid := nullif(p_args ->> 'branch_id', '')::uuid;
  v_from     uuid := nullif(p_args ->> 'from_staff_id', '')::uuid;
  v_counted  numeric;
  v_cash     record;
  v_code     text;
  v_salt     text;
  v_attempt  public.cash_handover_attempts;
begin
  select * into v_caller from app.jobs_caller();
  if exists (select 1 from public.cash_handover_attempts a where a.tenant_id = v_caller.tenant_id and a.request_key = v_key) then
    -- The code is never kept, so a repeated start cannot show it again: start a new one.
    perform app.jobs_fail('start_again', 'Start the handover again.');
  end if;
  if v_branch is null or not exists (select 1 from public.branches b where b.tenant_id = v_caller.tenant_id
                                                                      and b.id = v_branch and b.is_active)
     or not app.money_can_receive(v_branch) then
    perform app.jobs_fail('not_allowed', 'You cannot receive cash at this branch.', '42501');
  end if;
  if v_from is null or v_from = v_caller.staff_id
     or not exists (select 1 from public.staff_profiles s where s.tenant_id = v_caller.tenant_id and s.id = v_from
                                                            and s.status = 'active') then
    perform app.jobs_fail('staff_invalid', 'Choose the staff member handing over cash.');
  end if;
  v_counted := app.money_amount(p_args ->> 'counted_amount');

  perform app.money_lock_holder(v_from);
  select * into v_cash from app.money_staff_cash(v_caller.tenant_id, v_from);
  if v_cash.cash_in_hand_amount <= 0 then
    perform app.jobs_fail('nothing_in_hand', 'This person has no cash to hand over.');
  end if;
  if v_counted > v_cash.cash_in_hand_amount then
    perform app.jobs_fail('more_than_in_hand', 'The amount counted is more than this person''s cash in hand.');
  end if;

  -- A new start replaces an attempt still waiting for this person.
  update public.cash_handover_attempts set status = 'cancelled', ended_at = now()
  where tenant_id = v_caller.tenant_id and from_staff_id = v_from and status = 'waiting';

  insert into public.cash_handover_attempts (tenant_id, branch_id, from_staff_id, received_by_staff_id, expected_amount,
                                             counted_amount, expires_at, request_key, created_by)
  values (v_caller.tenant_id, v_branch, v_from, v_caller.staff_id, v_cash.cash_in_hand_amount, v_counted,
          now() + interval '2 minutes', v_key, v_caller.staff_id)
  returning * into v_attempt;

  -- 6 digits from a secure random source; only a salted hash is stored.
  v_code := lpad(((('x' || encode(extensions.gen_random_bytes(4), 'hex'))::bit(32)::bigint) % 1000000)::text, 6, '0');
  v_salt := encode(extensions.gen_random_bytes(16), 'hex');
  insert into app.cash_handover_codes (attempt_id, salt, code_hash)
  values (v_attempt.id, v_salt, encode(extensions.digest(v_salt || ':' || v_code, 'sha256'), 'hex'));

  return jsonb_build_object('attempt_id', v_attempt.id, 'code', v_code, 'expires_at', v_attempt.expires_at,
                            'expected_amount', v_attempt.expected_amount, 'counted_amount', v_attempt.counted_amount);
end;
$$;

-- Field person: types the desk's code. Wrong codes count (5 cancel the attempt) and are kept even
-- though the answer is "wrong", so this returns an outcome instead of raising an error.
create or replace function app.money_confirm_handover(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller   record;
  v_attempt  public.cash_handover_attempts;
  v_code     app.cash_handover_codes;
  v_typed    text := p_args ->> 'code';
  v_cash     record;
  v_id       uuid;
  v_at       timestamptz;
  v_names    record;
begin
  select * into v_caller from app.jobs_caller();
  -- Same lock order as a new start (the person's cash first, then the attempt), so the desk
  -- tapping "Show code" again while the code is typed waits instead of deadlocking (review of
  -- PR 15, S5). Only the person themselves can confirm, so locking their own cash is harmless.
  perform app.money_lock_holder(a.from_staff_id)
  from public.cash_handover_attempts a
  where a.tenant_id = v_caller.tenant_id and a.id = nullif(p_args ->> 'attempt_id', '')::uuid
    and a.from_staff_id = v_caller.staff_id;
  select * into v_attempt from public.cash_handover_attempts a
  where a.tenant_id = v_caller.tenant_id and a.id = nullif(p_args ->> 'attempt_id', '')::uuid
  for update;
  if v_attempt.id is null or v_attempt.from_staff_id <> v_caller.staff_id then
    perform app.jobs_fail('not_found', 'No handover is waiting for you.', 'P0002');
  end if;
  if v_attempt.status <> 'waiting' then
    return jsonb_build_object('outcome', v_attempt.status, 'handover_id', v_attempt.handover_id);
  end if;
  if v_attempt.expires_at <= now() then
    update public.cash_handover_attempts set status = 'expired', ended_at = now() where id = v_attempt.id;
    return jsonb_build_object('outcome', 'expired');
  end if;
  select * into v_code from app.cash_handover_codes c where c.attempt_id = v_attempt.id;
  if v_typed is null or v_typed !~ '^[0-9]{6}$'
     or encode(extensions.digest(v_code.salt || ':' || v_typed, 'sha256'), 'hex') <> v_code.code_hash then
    if v_attempt.wrong_tries + 1 >= 5 then
      update public.cash_handover_attempts set wrong_tries = 5, status = 'too_many_tries', ended_at = now()
      where id = v_attempt.id;
      return jsonb_build_object('outcome', 'too_many_tries', 'tries_left', 0);
    end if;
    update public.cash_handover_attempts set wrong_tries = wrong_tries + 1 where id = v_attempt.id;
    return jsonb_build_object('outcome', 'wrong_code', 'tries_left', 5 - (v_attempt.wrong_tries + 1));
  end if;

  select * into v_cash from app.money_staff_cash(v_attempt.tenant_id, v_attempt.from_staff_id);
  if v_attempt.counted_amount > v_cash.cash_in_hand_amount then
    update public.cash_handover_attempts set status = 'cancelled', ended_at = now() where id = v_attempt.id;
    return jsonb_build_object('outcome', 'amount_changed');
  end if;

  perform app.money_lock_branch(v_attempt.branch_id);
  insert into public.cash_handovers (tenant_id, branch_id, kind, from_staff_id, received_by_staff_id, amount,
                                     expected_amount, attempt_id, business_date, request_key, created_by)
  values (v_attempt.tenant_id, v_attempt.branch_id, 'staff', v_attempt.from_staff_id, v_attempt.received_by_staff_id,
          v_attempt.counted_amount, v_cash.cash_in_hand_amount, v_attempt.id,
          app.money_open_date(v_attempt.tenant_id, v_attempt.branch_id), v_attempt.request_key, v_caller.staff_id)
  returning id, created_at into v_id, v_at;
  update public.cash_handover_attempts set status = 'confirmed', ended_at = now(), handover_id = v_id
  where id = v_attempt.id;

  select f.full_name as from_name, r.full_name as to_name into v_names
  from public.staff_profiles f, public.staff_profiles r
  where f.tenant_id = v_attempt.tenant_id and f.id = v_attempt.from_staff_id
    and r.tenant_id = v_attempt.tenant_id and r.id = v_attempt.received_by_staff_id;
  -- "Handover confirmed" to both people (Phase 1 section 9.7).
  perform app.notify(v_attempt.tenant_id, x, 'money.handover_confirmed',
                     jsonb_build_object('amount', v_attempt.counted_amount, 'from', v_names.from_name, 'to', v_names.to_name),
                     'cash_handovers', v_id, case when x = v_attempt.from_staff_id then '/field/cash' else '/money/receive' end)
  from unnest(array[v_attempt.from_staff_id, v_attempt.received_by_staff_id]) x;

  return jsonb_build_object('outcome', 'confirmed', 'handover_id', v_id, 'amount', v_attempt.counted_amount,
                            'confirmed_at', v_at, 'from_name', v_names.from_name, 'to_name', v_names.to_name,
                            'left_in_hand', v_cash.cash_in_hand_amount - v_attempt.counted_amount);
end;
$$;

-- Either person can stop a waiting attempt (the desk counted wrong, the field person walked away).
create or replace function app.money_cancel_handover(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller  record;
  v_attempt public.cash_handover_attempts;
begin
  select * into v_caller from app.jobs_caller();
  select * into v_attempt from public.cash_handover_attempts a
  where a.tenant_id = v_caller.tenant_id and a.id = nullif(p_args ->> 'attempt_id', '')::uuid
  for update;
  if v_attempt.id is null or v_caller.staff_id not in (v_attempt.from_staff_id, v_attempt.received_by_staff_id) then
    perform app.jobs_fail('not_found', 'Handover not found.', 'P0002');
  end if;
  if v_attempt.status = 'waiting' then
    update public.cash_handover_attempts set status = 'cancelled', ended_at = now() where id = v_attempt.id;
    return jsonb_build_object('outcome', 'cancelled');
  end if;
  return jsonb_build_object('outcome', v_attempt.status);
end;
$$;

-- External driver: no login, so no code. The desk records the amount received on their behalf;
-- it is shown as "Driver not verified in app" and logged (Phase 1 section 9.5).
create or replace function app.money_record_driver_handover(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller   record;
  v_key      uuid := app.money_key(p_args ->> 'request_key');
  v_branch   uuid := nullif(p_args ->> 'branch_id', '')::uuid;
  v_driver   uuid := nullif(p_args ->> 'external_driver_id', '')::uuid;
  v_amount   numeric;
  v_pending  numeric;
  v_prev     jsonb;
  v_id       uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_prev := app.money_repeat('cash_handovers', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  if v_branch is null or not exists (select 1 from public.branches b where b.tenant_id = v_caller.tenant_id
                                                                      and b.id = v_branch and b.is_active)
     or not app.money_can_receive(v_branch) then
    perform app.jobs_fail('not_allowed', 'You cannot receive cash at this branch.', '42501');
  end if;
  if v_driver is null or not exists (select 1 from public.external_drivers d where d.tenant_id = v_caller.tenant_id
                                                                              and d.id = v_driver) then
    perform app.jobs_fail('driver_invalid', 'Choose the external driver.');
  end if;
  v_amount := app.money_amount(p_args ->> 'amount');
  perform app.money_lock_holder(v_driver);
  v_pending := app.money_driver_cash(v_caller.tenant_id, v_driver);
  if v_amount > v_pending then
    perform app.jobs_fail('more_than_in_hand', 'The amount is more than this driver''s cash not yet handed over.');
  end if;
  perform app.money_lock_branch(v_branch);
  insert into public.cash_handovers (tenant_id, branch_id, kind, from_external_driver_id, received_by_staff_id, amount,
                                     expected_amount, business_date, request_key, created_by)
  values (v_caller.tenant_id, v_branch, 'external_driver', v_driver, v_caller.staff_id, v_amount, v_pending,
          app.money_open_date(v_caller.tenant_id, v_branch), v_key, v_caller.staff_id)
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'left_pending', v_pending - v_amount);
end;
$$;

-- Level 2: a reverse entry with a reason puts (part of) a handover back in the person's hand.
create or replace function app.money_reverse_handover(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller  record;
  v_key     uuid := app.money_key(p_args ->> 'request_key');
  v_orig    public.cash_handovers;
  v_amount  numeric;
  v_left    numeric;
  v_reason  text := app.money_text(p_args ->> 'reason', 300);
  v_prev    jsonb;
  v_id      uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_prev := app.money_repeat('cash_handovers', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  select * into v_orig from public.cash_handovers h
  where h.tenant_id = v_caller.tenant_id and h.id = nullif(p_args ->> 'handover_id', '')::uuid;
  if v_orig.id is null or v_orig.kind = 'reverse' then
    perform app.jobs_fail('not_found', 'Handover not found.', 'P0002');
  end if;
  if not app.money_is_level2(v_orig.branch_id) then
    perform app.jobs_fail('not_allowed', 'Only a Level 2 cash user can reverse a handover.', '42501');
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  v_amount := app.money_amount(p_args ->> 'amount');
  perform app.money_lock_holder(v_orig.id);
  select v_orig.amount - coalesce(sum(r.amount), 0) into v_left
  from public.cash_handovers r where r.tenant_id = v_orig.tenant_id and r.reverses_handover_id = v_orig.id;
  if v_amount > v_left then
    perform app.jobs_fail('correction_too_large', 'A reverse entry cannot be more than is left of the handover.');
  end if;
  perform app.money_lock_branch(v_orig.branch_id);
  insert into public.cash_handovers (tenant_id, branch_id, kind, from_staff_id, from_external_driver_id,
                                     received_by_staff_id, amount, reverses_handover_id, reason, business_date,
                                     request_key, created_by)
  values (v_orig.tenant_id, v_orig.branch_id, 'reverse', v_orig.from_staff_id, v_orig.from_external_driver_id,
          v_orig.received_by_staff_id, v_amount, v_orig.id, v_reason,
          app.money_open_date(v_orig.tenant_id, v_orig.branch_id), v_key, v_caller.staff_id)
  returning id into v_id;
  return jsonb_build_object('id', v_id);
end;
$$;

-- ---------------------------------------------------------------------------
-- Day-end close (Phase 1 section 9.6), per branch per business day.
-- ---------------------------------------------------------------------------

-- What the closer sees before closing. Shared by the preview screen and the close itself.
create or replace function app.money_day_checklist(p_tenant_id uuid, p_branch_id uuid, p_day date) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tz      text;
  v_from    timestamptz;
  v_to      timestamptz;
  v_out     jsonb;
begin
  select ts.time_zone into v_tz from public.tenant_settings ts where ts.tenant_id = p_tenant_id;
  v_from := (p_day::timestamp) at time zone v_tz;
  v_to := ((p_day + 1)::timestamp) at time zone v_tz;
  select jsonb_build_object(
    'in_progress', coalesce((
      select jsonb_agg(jsonb_build_object('id', j.id, 'job_number', j.job_number) order by j.job_number)
      from public.jobs j join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id
      where j.tenant_id = p_tenant_id and j.branch_id = p_branch_id and j.completed_at is null and j.cancelled_at is null
        and s.tag = 'in_progress'), '[]'),
    'number_pending', coalesce((
      select jsonb_agg(jsonb_build_object('id', j.id, 'job_number', j.job_number) order by j.job_number)
      from public.jobs j
      where j.tenant_id = p_tenant_id and j.branch_id = p_branch_id and j.completed_at is null and j.cancelled_at is null
        and j.is_number_pending), '[]'),
    'field_cash', coalesce((
      select jsonb_agg(jsonb_build_object('staff_id', x.staff_id, 'name', sp.full_name, 'amount', c.cash_in_hand_amount,
                                          'overdue_amount', c.overdue_amount) order by sp.full_name)
      from (select distinct p.collected_by_staff_id as staff_id from public.payments p
            where p.tenant_id = p_tenant_id and p.branch_id = p_branch_id and p.is_cash_like and not p.is_desk_collection
              and p.collected_by_staff_id is not null) x
      join public.staff_profiles sp on sp.tenant_id = p_tenant_id and sp.id = x.staff_id
      cross join lateral app.money_staff_cash(p_tenant_id, x.staff_id) c
      where c.cash_in_hand_amount > 0), '[]'),
    'driver_cash', coalesce((
      select jsonb_agg(jsonb_build_object('driver_id', x.driver_id, 'name', d.name,
                                          'amount', app.money_driver_cash(p_tenant_id, x.driver_id)) order by d.name)
      from (select distinct p.collected_by_external_driver_id as driver_id from public.payments p
            where p.tenant_id = p_tenant_id and p.branch_id = p_branch_id and p.collected_by_external_driver_id is not null) x
      join public.external_drivers d on d.tenant_id = p_tenant_id and d.id = x.driver_id
      where app.money_driver_cash(p_tenant_id, x.driver_id) > 0), '[]'),
    'corrections', coalesce((
      select jsonb_agg(c order by c ->> 'at')
      from (
        select jsonb_build_object('type', 'payment', 'kind', p.kind, 'amount', p.amount, 'job_number', j.job_number,
                                  'at', p.created_at) as c
        from public.payments p join public.jobs j on j.tenant_id = p.tenant_id and j.id = p.job_id
        where p.tenant_id = p_tenant_id and p.branch_id = p_branch_id and p.business_date = p_day
          and p.kind in ('correction_plus', 'correction_minus', 'refund')
        union all
        select jsonb_build_object('type', 'invoice_row', 'kind', 'correction', 'amount', r.amount, 'job_number', j.job_number,
                                  'at', r.created_at)
        from public.invoice_rows r join public.jobs j on j.tenant_id = r.tenant_id and j.id = r.job_id
        where r.tenant_id = p_tenant_id and r.branch_id = p_branch_id and r.business_date = p_day and r.row_kind = 'correction'
        union all
        select jsonb_build_object('type', 'handover', 'kind', 'reverse', 'amount', h.amount, 'job_number', null, 'at', h.created_at)
        from public.cash_handovers h
        where h.tenant_id = p_tenant_id and h.branch_id = p_branch_id and h.business_date = p_day and h.kind = 'reverse'
      ) s), '[]'),
    'expected_desk_cash', app.money_expected_desk_cash(p_tenant_id, p_branch_id, p_day),
    'window_from', v_from, 'window_to', v_to
  ) into v_out;
  return v_out;
end;
$$;

create or replace function app.money_close_day(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller    record;
  v_key       uuid := app.money_key(p_args ->> 'request_key');
  v_branch    uuid := nullif(p_args ->> 'branch_id', '')::uuid;
  v_day       date;
  v_counted   numeric;
  v_expected  numeric;
  v_reason    text := app.money_text(p_args ->> 'difference_reason', 300);
  v_checklist jsonb;
  v_prev      jsonb;
  v_id        uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_prev := app.money_repeat('day_closes', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  if v_branch is null or not exists (select 1 from public.branches b where b.tenant_id = v_caller.tenant_id and b.id = v_branch)
     or not app.money_can_close(v_branch) then
    perform app.jobs_fail('not_allowed', 'You cannot close the day at this branch.', '42501');
  end if;
  if coalesce(p_args ->> 'business_date', '') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
    perform app.jobs_fail('date_invalid', 'Choose the day to close.');
  end if;
  v_day := (p_args ->> 'business_date')::date;
  -- Everything new of this branch waits while the day closes, so nothing slips into a closed day.
  perform app.money_lock_branch(v_branch, true);
  if exists (select 1 from public.day_closes d where d.tenant_id = v_caller.tenant_id and d.branch_id = v_branch
                                                 and d.business_date = v_day) then
    perform app.jobs_fail('day_closed', 'This day is already closed.');
  end if;
  -- Never a day still to come: after today is closed the open day is tomorrow, but tomorrow can
  -- only be closed once it has started (review of PR 15, B1). Closes are for ever.
  if v_day > app.money_open_date(v_caller.tenant_id, v_branch) or v_day > app.tenant_today(v_caller.tenant_id) then
    perform app.jobs_fail('day_not_started', 'This day has not started yet.');
  end if;
  if p_args ->> 'counted_amount' = '0' or p_args ->> 'counted_amount' ~ '^0(\.0{1,2})?$' then
    v_counted := 0;
  else
    v_counted := app.money_amount(p_args ->> 'counted_amount');
  end if;
  v_checklist := app.money_day_checklist(v_caller.tenant_id, v_branch, v_day);
  v_expected := (v_checklist ->> 'expected_desk_cash')::numeric;
  if v_counted <> v_expected and v_reason is null then
    perform app.jobs_fail('difference_reason_required', 'The cash counted differs from what is expected: give the reason.');
  end if;
  insert into public.day_closes (tenant_id, branch_id, business_date, expected_desk_cash_amount, counted_desk_cash_amount,
                                 difference_reason, checklist, request_key, created_by)
  values (v_caller.tenant_id, v_branch, v_day, v_expected, v_counted, case when v_counted <> v_expected then v_reason end,
          v_checklist - 'window_from' - 'window_to', v_key, v_caller.staff_id)
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'difference_amount', v_counted - v_expected);
end;
$$;

-- ---------------------------------------------------------------------------
-- Branch manager override of the external driver cash limit (Phase 1 section 9.5).
-- ---------------------------------------------------------------------------

create or replace function app.money_override_driver_limit(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller  record;
  v_job     public.jobs;
  v_driver  uuid := nullif(p_args ->> 'external_driver_id', '')::uuid;
  v_reason  text := app.money_text(p_args ->> 'reason', 300);
  v_limit   numeric;
  v_id      uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load(nullif(p_args ->> 'job_id', '')::uuid);
  if not (app.is_owner() or app.manages_branch(v_job.branch_id)) then
    perform app.jobs_fail('not_allowed', 'Only the branch manager can allow this.', '42501');
  end if;
  if v_job.completed_at is not null or v_job.cancelled_at is not null then
    perform app.jobs_fail('job_ended', 'This job is completed or cancelled.');
  end if;
  if v_driver is null or not exists (select 1 from public.external_drivers d where d.tenant_id = v_job.tenant_id
                                                                              and d.id = v_driver) then
    perform app.jobs_fail('driver_invalid', 'Choose the external driver.');
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  v_limit := app.money_driver_limit(v_job.tenant_id);
  insert into public.cash_limit_overrides (tenant_id, branch_id, job_id, external_driver_id, pending_amount, limit_amount,
                                           reason, created_by)
  values (v_job.tenant_id, v_job.branch_id, v_job.id, v_driver, app.money_driver_cash(v_job.tenant_id, v_driver), v_limit,
          v_reason, v_caller.staff_id)
  returning id into v_id;
  return jsonb_build_object('id', v_id);
end;
$$;

-- ---------------------------------------------------------------------------
-- The server-only door. Signed-in users cannot call it; only the HomeDesk server can, with the
-- person's live session and the verified visitor address.
-- ---------------------------------------------------------------------------

create or replace function public.money_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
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
    when 'add_invoice_row' then v_out := app.money_add_invoice_row(v);
    when 'correct_invoice_row' then v_out := app.money_correct_invoice_row(v);
    when 'set_invoice_number' then v_out := app.money_set_invoice_number(v);
    when 'mark_no_invoice' then v_out := app.money_mark_no_invoice(v);
    when 'set_delivery_fee' then v_out := app.money_set_delivery_fee(v);
    when 'record_payment' then v_out := app.money_record_payment(v);
    when 'correct_payment' then v_out := app.money_correct_payment(v);
    when 'start_handover' then v_out := app.money_start_handover(v);
    when 'confirm_handover' then v_out := app.money_confirm_handover(v);
    when 'cancel_handover' then v_out := app.money_cancel_handover(v);
    when 'record_driver_handover' then v_out := app.money_record_driver_handover(v);
    when 'reverse_handover' then v_out := app.money_reverse_handover(v);
    when 'close_day' then v_out := app.money_close_day(v);
    when 'override_driver_limit' then v_out := app.money_override_driver_limit(v);
    else
      perform app.jobs_fail('value_invalid', 'Unknown money action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  -- A malformed id or number from the screen is a refusal, not a server error.
  when invalid_text_representation or numeric_value_out_of_range or invalid_datetime_format then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$$;

comment on function public.money_action(uuid, inet, text, jsonb) is
  'Server only: runs one money action as the person of a live session, logging the verified visitor address.';

-- ---------------------------------------------------------------------------
-- Rights: every money action is server-only.
-- ---------------------------------------------------------------------------

revoke execute on function
  app.money_text(text, integer), app.money_amount(text), app.money_key(text), app.money_load_job(uuid),
  app.money_may_record(public.jobs), app.money_job_team(public.jobs), app.money_job_has_field_person(public.jobs),
  app.money_repeat(text, uuid, uuid), app.money_add_invoice_row(jsonb), app.money_correct_invoice_row(jsonb),
  app.money_set_invoice_number(jsonb), app.money_mark_no_invoice(jsonb), app.money_set_delivery_fee(jsonb),
  app.money_collector(public.jobs, jsonb),
  app.money_insert_payment(public.jobs, text, uuid, numeric, text, app.money_collector_t, uuid, text, uuid),
  app.money_record_payment(jsonb), app.money_correct_payment(jsonb), app.money_start_handover(jsonb),
  app.money_confirm_handover(jsonb), app.money_cancel_handover(jsonb), app.money_record_driver_handover(jsonb),
  app.money_reverse_handover(jsonb), app.money_day_checklist(uuid, uuid, date), app.money_close_day(jsonb),
  app.money_override_driver_limit(jsonb)
from public, anon, authenticated;
grant execute on all functions in schema app to service_role;

revoke execute on function public.money_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.money_action(uuid, inet, text, jsonb) to service_role;
