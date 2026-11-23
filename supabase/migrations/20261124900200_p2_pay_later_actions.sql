-- P2 step 5, Pay Later 2/3: the actions. Tier C (money, permissions).
-- Phase 2 document section 7; cards TC-P2M2-51 to TC-P2M2-56; decisions DL-700 to DL-709.
--
-- Same design as the Phase 1 money actions: security definer functions in the app schema, called
-- only through a server-only door with the person's live session and verified visitor address.
-- Each checks, itself, who may do it and the money rules; refusals carry a short key in HINT.
--
--   record_payment (money_action, replaced): a final payment in the Pay Later mode charges the
--     customer's wallet in the same save, within their limit or with a manager's reason;
--   correct_payment (money_action, replaced): a minus correction of a Pay Later final lowers what the
--     customer owes; corrections of a settlement move the wallet back;
--   pay_later_action: set a customer's limit, record a settlement, write off (Owner only), open a
--     reminder, and the Owner's Pay Later settings.

-- ===========================================================================
-- Shared: insert a payment line at a given branch (a settlement is taken at the desk where the
-- customer pays, which need not be the branch of the job it is attached to).
-- ===========================================================================

create or replace function app.money_insert_payment_at(p_job public.jobs, p_branch_id uuid, p_kind text, p_mode_id uuid,
                                                       p_amount numeric, p_reference text,
                                                       p_collector app.money_collector_t, p_corrects uuid,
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
  -- Nothing in a switched-off mode (Phase 1 rule) and nothing at all in a locked one. One exception
  -- (DL-705): a minus correction of a Pay Later line after the Owner switched Pay Later off.
  if v_mode.is_locked
     or (not v_mode.is_active and not (p_kind = 'correction_minus' and v_mode.base_key = 'pay_later')) then
    perform app.jobs_fail('mode_inactive', 'This payment mode is switched off.');
  end if;
  perform 1 from public.payment_modes m
  where m.tenant_id = p_job.tenant_id and m.id = p_mode_id and m.first_used_at is null
  for no key update;
  if p_collector.driver_id is not null then
    v_before := app.money_driver_cash(p_job.tenant_id, p_collector.driver_id);
  end if;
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

  perform app.money_lock_branch(p_branch_id);
  insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                               reference, collected_by_staff_id, collected_by_external_driver_id, is_desk_collection,
                               corrects_payment_id, reason, business_date, request_key, created_by)
  values (p_job.tenant_id, p_branch_id, p_job.id, app.money_bill_id(p_job), p_kind, v_mode.id, v_mode.is_cash_like,
          p_amount, p_reference, p_collector.staff_id, p_collector.driver_id, coalesce(p_collector.is_desk, false),
          p_corrects, p_reason, app.money_open_date(p_job.tenant_id, p_branch_id), p_key, app.current_staff_id())
  returning id into v_id;

  if p_collector.driver_id is not null and v_mode.is_cash_like then
    v_limit := app.money_driver_limit(p_job.tenant_id);
    if v_before <= v_limit and app.money_driver_cash(p_job.tenant_id, p_collector.driver_id) > v_limit then
      perform app.notify(p_job.tenant_id, m, 'money.driver_cash_over_limit',
                         jsonb_build_object('job_number', p_job.job_number), 'external_drivers', p_collector.driver_id,
                         '/money/cash')
      from app.money_branch_managers(p_job.tenant_id, p_branch_id) m;
    end if;
  end if;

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

-- Phase 1's insert is now the same thing at the job's own branch.
create or replace function app.money_insert_payment(p_job public.jobs, p_kind text, p_mode_id uuid, p_amount numeric,
                                                    p_reference text, p_collector app.money_collector_t, p_corrects uuid,
                                                    p_reason text, p_key uuid) returns uuid
language sql
set search_path = ''
as $$
  select app.money_insert_payment_at(p_job, p_job.branch_id, p_kind, p_mode_id, p_amount, p_reference, p_collector,
                                     p_corrects, p_reason, p_key)
$$;

-- An amount that may be zero (a Pay Later limit of 0 blocks Pay Later for that customer).
create or replace function app.money_amount_or_zero(p_value text) returns numeric
language plpgsql immutable
set search_path = ''
as $$
begin
  if p_value is not null and p_value ~ '^0+(\.0{1,2})?$' then
    return 0;
  end if;
  return app.money_amount(p_value);
end;
$$;

-- ===========================================================================
-- Final payment in the Pay Later mode (section 7.2; DL-701). Phase 1's record_payment with the
-- Pay Later part added; every other rule is unchanged.
-- ===========================================================================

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
    select ts.is_completion_assigned_only into v_only from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id;
    if coalesce(v_only, false) and app.money_job_has_field_person(v_job) and not app.is_assigned_to_job(v_job.id) then
      perform app.jobs_fail('assigned_only', 'Only the assigned field person can take money while someone is on the job.', '42501');
    end if;
  elsif v_kind = 'final' then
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
    select ts.is_completion_assigned_only into v_only from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id;
    if coalesce(v_only, false) and app.money_job_has_field_person(v_job) and not app.is_assigned_to_job(v_job.id) then
      perform app.jobs_fail('assigned_only', 'Only the assigned field person can take the final payment.', '42501');
    end if;
  else
    if v_reason is null then
      perform app.jobs_fail('reason_required', 'Give the reason for the refund.');
    end if;
    if v_amount > -v_totals.balance_due_amount then
      perform app.jobs_fail('more_than_paid', 'A refund cannot be more than was paid above the bill.');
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
      if not coalesce(app.has_permission('money.set_pay_later_limits') and app.can_see_branch(v_job.branch_id), false) then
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
$$;

-- ===========================================================================
-- Corrections (DL-705). Phase 1's correct_payment, plus:
--   a correction of a Pay Later settlement goes to its own function (it is taken at its own desk
--   and moves the wallet back);
--   a minus correction of a Pay Later final lowers what the customer owes (not below zero: if they
--   already paid it off, the settlement is corrected first);
--   nothing is added in the Pay Later mode by a correction (a new charge is a final payment).
-- ===========================================================================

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
  v_orig_pl   boolean;
  v_wallet    public.wallets;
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
  if not coalesce(app.has_permission('money.make_correction') and app.can_see_branch(v_job.branch_id), false) then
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
$$;

-- A correction of a Pay Later settlement ("Make money corrections" in the branch where it was
-- taken). Less: the customer owes that much again (wallet + amount); the cash comes back out of
-- the hand that took it. More: the customer paid more off (wallet - amount, not below zero).
create or replace function app.pay_later_correct_settlement(p_args jsonb, p_orig public.payments, p_key uuid) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_job       public.jobs;
  v_amount    numeric;
  v_left      numeric;
  v_reason    text := app.money_text(p_args ->> 'reason', 300);
  v_collector app.money_collector_t;
  v_mode      uuid;
  v_kind      text;
  v_wallet    public.wallets;
  v_id        uuid;
begin
  if not coalesce(app.has_permission('money.make_correction') and app.can_see_branch(p_orig.branch_id), false) then
    perform app.jobs_fail('not_allowed', 'You cannot make money corrections.', '42501');
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  v_amount := app.money_amount(p_args ->> 'amount');
  select * into v_job from public.jobs j where j.tenant_id = p_orig.tenant_id and j.id = p_orig.job_id;
  v_collector := row(p_orig.collected_by_staff_id, p_orig.collected_by_external_driver_id,
                     p_orig.is_desk_collection)::app.money_collector_t;
  if p_args ->> 'direction' = 'minus' then
    v_kind := 'correction_minus';
    select p_orig.amount + coalesce(sum(case when c.kind = 'correction_plus' then c.amount else -c.amount end), 0)
      into v_left
    from public.payments c where c.tenant_id = p_orig.tenant_id and c.corrects_payment_id = p_orig.id;
    if v_amount > v_left then
      perform app.jobs_fail('correction_too_large', 'A correction cannot take back more than is left of this payment.');
    end if;
    v_mode := p_orig.payment_mode_id;
    if p_orig.collected_by_staff_id is not null and not p_orig.is_desk_collection then
      perform app.money_lock_holder(p_orig.collected_by_staff_id);
    end if;
    v_wallet := app.pay_later_wallet(v_job.tenant_id, v_job.customer_id, app.current_staff_id());
  elsif p_args ->> 'direction' = 'plus' then
    v_kind := 'correction_plus';
    v_mode := coalesce(nullif(p_args ->> 'payment_mode_id', '')::uuid, p_orig.payment_mode_id);
    if exists (select 1 from public.payment_modes m
               where m.tenant_id = p_orig.tenant_id and m.id = v_mode and m.base_key = 'pay_later') then
      perform app.jobs_fail('mode_invalid', 'A Pay Later settlement is paid in another mode.');
    end if;
    select * into v_wallet from public.wallets w
    where w.tenant_id = v_job.tenant_id and w.customer_id = v_job.customer_id
    for update;
    if v_wallet.id is null or v_wallet.pay_later_balance_amount < v_amount then
      perform app.jobs_fail('more_than_owed', 'This is more than the customer owes on Pay Later.');
    end if;
  else
    perform app.jobs_fail('value_invalid', 'Choose more or less.', '22023');
  end if;

  v_id := app.money_insert_payment_at(v_job, p_orig.branch_id, v_kind, v_mode, v_amount, null, v_collector, p_orig.id,
                                      v_reason, p_key);
  insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, entry_kind, amount, job_id, payment_id,
                                     corrects_entry_id, reason, business_date, request_key, created_by)
  values (v_job.tenant_id, p_orig.branch_id, v_wallet.id, v_wallet.customer_id,
          case when v_kind = 'correction_minus' then 'correction_plus' else 'correction_minus' end,
          v_amount, v_job.id, v_id,
          (select e.id from public.wallet_entries e where e.tenant_id = p_orig.tenant_id and e.payment_id = p_orig.id),
          v_reason, app.money_open_date(v_job.tenant_id, p_orig.branch_id), gen_random_uuid(), app.current_staff_id());
  return jsonb_build_object('id', v_id);
end;
$$;

-- ===========================================================================
-- Pay Later actions (section 7)
-- ===========================================================================

-- The active customer of the caller's company named in the arguments, or an error.
create or replace function app.pay_later_customer_arg(p_tenant_id uuid, p_value text) returns uuid
language plpgsql stable
set search_path = ''
as $$
declare
  v_id uuid := app.pay_later_active_customer(p_tenant_id, nullif(p_value, '')::uuid);
begin
  if v_id is null or not exists (select 1 from public.customers c
                                 where c.tenant_id = p_tenant_id and c.id = v_id and c.status = 'active') then
    perform app.jobs_fail('not_found', 'Customer not found.', 'P0002');
  end if;
  return v_id;
end;
$$;

-- The job a Pay Later movement of a customer is filed under: the job of the oldest amount still
-- owed, or else the customer's newest job with a Pay Later charge. Always a job of this customer.
create or replace function app.pay_later_anchor_job(p_tenant_id uuid, p_customer_id uuid) returns public.jobs
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_job public.jobs;
  v_id  uuid := (app.pay_later_oldest_unpaid(p_tenant_id, p_customer_id)).job_id;
begin
  select * into v_job from public.jobs j
  where j.tenant_id = p_tenant_id and j.id = v_id and j.customer_id = p_customer_id;
  if v_job.id is null then
    select j.* into v_job from public.wallet_entries e
    join public.jobs j on j.tenant_id = e.tenant_id and j.id = e.job_id
    where e.tenant_id = p_tenant_id and j.customer_id = p_customer_id and e.entry_kind = 'charge'
    order by e.created_at desc, e.id desc limit 1;
  end if;
  return v_job;
end;
$$;

-- Set a customer's own Pay Later limit, or clear it to use the company default ("Set Pay Later
-- limits": Owner, Branch Manager). A limit below what is owed only stops new Pay Later.
create or replace function app.pay_later_set_limit(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller   record;
  v_customer uuid;
  v_limit    numeric;
  v_wallet   public.wallets;
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.has_permission('money.set_pay_later_limits'), false) then
    perform app.jobs_fail('not_allowed', 'You cannot set Pay Later limits.', '42501');
  end if;
  v_customer := app.pay_later_customer_arg(v_caller.tenant_id, p_args ->> 'customer_id');
  if nullif(btrim(coalesce(p_args ->> 'limit', '')), '') is not null then
    v_limit := app.money_amount_or_zero(btrim(p_args ->> 'limit'));
  end if;
  v_wallet := app.pay_later_wallet(v_caller.tenant_id, v_customer, v_caller.staff_id);
  update public.wallets set pay_later_limit_amount = v_limit where id = v_wallet.id;
  return jsonb_build_object('customer_id', v_customer, 'limit', v_limit);
end;
$$;

-- Paying off (section 7.2): a "Pay Later settlement" payment line in any other mode, taken at the
-- desk of a branch the person can record payments in, by them or by a colleague of that branch who
-- collected it in the field (it then sits in that person's cash in hand until handed over).
create or replace function app.pay_later_record_settlement(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller    record;
  v_key       uuid := app.money_key(p_args ->> 'request_key');
  v_prev      jsonb;
  v_branch    uuid := nullif(p_args ->> 'branch_id', '')::uuid;
  v_customer  uuid;
  v_wallet    public.wallets;
  v_amount    numeric;
  v_mode      public.payment_modes;
  v_reference text;
  v_job       public.jobs;
  v_staff     uuid := nullif(p_args ->> 'collected_by_staff_id', '')::uuid;
  v_collector app.money_collector_t;
  v_id        uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_prev := app.money_repeat('payments', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  if v_branch is null or not exists (select 1 from public.branches b
                                     where b.tenant_id = v_caller.tenant_id and b.id = v_branch and b.is_active)
     or not coalesce(app.permission_scope('money.record_payment') = 'full' and app.can_see_branch(v_branch), false) then
    perform app.jobs_fail('not_allowed', 'You cannot record payments at this branch.', '42501');
  end if;
  v_customer := app.pay_later_customer_arg(v_caller.tenant_id, p_args ->> 'customer_id');
  v_amount := app.money_amount(p_args ->> 'amount');
  select * into v_mode from public.payment_modes m
  where m.tenant_id = v_caller.tenant_id and m.id = nullif(p_args ->> 'payment_mode_id', '')::uuid;
  if v_mode.id is null or v_mode.base_key = 'pay_later' then
    perform app.jobs_fail('mode_invalid', 'Choose the mode the customer paid in.');
  end if;
  if p_args ->> 'reference' is not null and btrim(p_args ->> 'reference') <> '' then
    v_reference := app.money_text(p_args ->> 'reference', 80);
    if v_reference is null or v_reference ~ '[[:cntrl:]]' then
      perform app.jobs_fail('reference_invalid', 'The reference is too long.');
    end if;
  end if;
  if v_staff is null or v_staff = v_caller.staff_id then
    v_collector := row(v_caller.staff_id, null, true)::app.money_collector_t;
  elsif exists (select 1 from public.staff_profiles s
                join public.staff_branches sb on sb.tenant_id = s.tenant_id and sb.staff_id = s.id
                where s.tenant_id = v_caller.tenant_id and s.id = v_staff and s.status = 'active'
                  and sb.branch_id = v_branch and sb.is_active) then
    v_collector := row(v_staff, null, false)::app.money_collector_t;
  else
    perform app.jobs_fail('collector_invalid', 'Choose yourself at the desk, or a colleague of this branch.');
  end if;

  select * into v_wallet from public.wallets w
  where w.tenant_id = v_caller.tenant_id and w.customer_id = v_customer
  for update;
  if v_wallet.id is null or v_wallet.pay_later_balance_amount <= 0 then
    perform app.jobs_fail('nothing_owed', 'This customer owes nothing on Pay Later.');
  end if;
  if v_amount > v_wallet.pay_later_balance_amount then
    perform app.jobs_fail('more_than_owed', 'This is more than the customer owes on Pay Later.');
  end if;
  v_job := app.pay_later_anchor_job(v_caller.tenant_id, v_customer);
  if v_job.id is null then
    perform app.jobs_fail('nothing_owed', 'This customer owes nothing on Pay Later.');
  end if;

  v_id := app.money_insert_payment_at(v_job, v_branch, 'pay_later_settlement', v_mode.id, v_amount, v_reference,
                                      v_collector, null, null, v_key);
  insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, entry_kind, amount, job_id, payment_id,
                                     business_date, request_key, created_by)
  values (v_caller.tenant_id, v_branch, v_wallet.id, v_customer, 'settlement', v_amount, v_job.id, v_id,
          app.money_open_date(v_caller.tenant_id, v_branch), gen_random_uuid(), v_caller.staff_id);
  return jsonb_build_object('id', v_id,
    'balance', (select w.pay_later_balance_amount from public.wallets w where w.id = v_wallet.id));
end;
$$;

-- Write-off (section 7.2): the Owner only (DL-212), with a reason; lowers what is owed by up to all
-- of it. Loyalty points earned on the job are reversed once loyalty exists (Phase 3).
create or replace function app.pay_later_write_off(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller   record;
  v_key      uuid := app.money_key(p_args ->> 'request_key');
  v_prev     jsonb;
  v_customer uuid;
  v_wallet   public.wallets;
  v_amount   numeric;
  v_reason   text := app.money_text(p_args ->> 'reason', 300);
  v_job      public.jobs;
  v_branch   uuid;
  v_id       uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_prev := app.money_repeat('wallet_entries', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  if not coalesce(app.is_owner(), false) then
    perform app.jobs_fail('not_allowed', 'Only the Owner can write off Pay Later.', '42501');
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  v_customer := app.pay_later_customer_arg(v_caller.tenant_id, p_args ->> 'customer_id');
  v_amount := app.money_amount(p_args ->> 'amount');
  select * into v_wallet from public.wallets w
  where w.tenant_id = v_caller.tenant_id and w.customer_id = v_customer
  for update;
  if v_wallet.id is null or v_wallet.pay_later_balance_amount <= 0 then
    perform app.jobs_fail('nothing_owed', 'This customer owes nothing on Pay Later.');
  end if;
  if v_amount > v_wallet.pay_later_balance_amount then
    perform app.jobs_fail('more_than_owed', 'This is more than the customer owes on Pay Later.');
  end if;
  v_job := app.pay_later_anchor_job(v_caller.tenant_id, v_customer);
  v_branch := coalesce(v_job.branch_id, (select e.branch_id from public.wallet_entries e
                                         where e.tenant_id = v_caller.tenant_id and e.wallet_id = v_wallet.id
                                         order by e.created_at desc, e.id desc limit 1));
  insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, entry_kind, amount, job_id, reason,
                                     business_date, request_key, created_by)
  values (v_caller.tenant_id, v_branch, v_wallet.id, v_customer, 'write_off', v_amount, v_job.id, v_reason,
          app.money_open_date(v_caller.tenant_id, v_branch), v_key, v_caller.staff_id)
  returning id into v_id;
  return jsonb_build_object('id', v_id,
    'balance', (select w.pay_later_balance_amount from public.wallets w where w.id = v_wallet.id));
end;
$$;

-- "Send reminder" (section 7.3): the message to open in WhatsApp, from the "Pay Later reminder"
-- template of the workspace of the oldest amount owed (or the server's plain text when there is
-- none), with {amount due} as what the customer owes on Pay Later. HomeDesk cannot know whether it
-- was sent, so the wallet keeps when it was last opened and by whom (logged).
create or replace function app.pay_later_open_reminder(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller   record;
  v_customer uuid;
  v_cust     public.customers;
  v_wallet   public.wallets;
  v_job      public.jobs;
  v_tpl      public.message_templates;
  v_values   jsonb;
  v_currency text;
  v_amount   text;
  v_fill     jsonb;
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.can_read_wallets(), false) then
    perform app.jobs_fail('not_allowed', 'You cannot see Pay Later balances.', '42501');
  end if;
  v_customer := app.pay_later_customer_arg(v_caller.tenant_id, p_args ->> 'customer_id');
  select * into v_cust from public.customers c where c.tenant_id = v_caller.tenant_id and c.id = v_customer;
  if v_cust.mobile is null then
    perform app.jobs_fail('no_mobile', 'This customer has no mobile number.');
  end if;
  select * into v_wallet from public.wallets w
  where w.tenant_id = v_caller.tenant_id and w.customer_id = v_customer
  for update;
  if v_wallet.id is null or v_wallet.pay_later_balance_amount <= 0 then
    perform app.jobs_fail('nothing_owed', 'This customer owes nothing on Pay Later.');
  end if;
  v_job := app.pay_later_anchor_job(v_caller.tenant_id, v_customer);
  select ts.currency_code into v_currency from public.tenant_settings ts where ts.tenant_id = v_caller.tenant_id;
  v_amount := case when coalesce(v_currency, 'INR') = 'INR'
                   then '₹' || to_char(v_wallet.pay_later_balance_amount, 'FM9,99,99,99,99,990.00')
                   else v_currency || ' ' || to_char(v_wallet.pay_later_balance_amount, 'FM999,999,999,990.00') end;
  if v_job.id is not null then
    select * into v_tpl from public.message_templates t
    where t.tenant_id = v_caller.tenant_id and t.workspace_id = v_job.workspace_id
      and t.when_used = 'pay_later_reminder' and t.is_active;
    v_values := app.msg_values(v_job) || jsonb_build_object('amount due', v_amount);
  end if;
  v_fill := case when v_tpl.id is null then jsonb_build_object('text', null, 'empty', '[]'::jsonb)
                 else app.msg_fill(v_tpl.message_text, v_values) end;
  update public.wallets set last_reminder_at = now(), last_reminder_by = v_caller.staff_id where id = v_wallet.id;
  return v_fill || jsonb_build_object(
    'number', regexp_replace(app.tenant_phone_country_code(v_caller.tenant_id), '[^0-9]', '', 'g') || v_cust.mobile,
    'customer_name', coalesce(v_cust.name, ''),
    'amount', v_amount,
    'trade_name', coalesce((select b.trade_name from public.branches b
                            where b.tenant_id = v_caller.tenant_id and b.id = v_job.branch_id), ''),
    'template_name', v_tpl.name);
end;
$$;

-- The Owner's Pay Later settings (section 7.1): the company switch and the default limit.
create or replace function app.pay_later_save_settings(p_args jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_on     boolean;
  v_limit  numeric;
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.is_owner(), false) then
    perform app.jobs_fail('not_allowed', 'Only the Owner can change the Pay Later settings.', '42501');
  end if;
  if jsonb_typeof(p_args -> 'is_on') is distinct from 'boolean' then
    perform app.jobs_fail('value_invalid', 'Switch Pay Later on or off.', '22023');
  end if;
  v_on := (p_args ->> 'is_on')::boolean;
  v_limit := app.money_amount_or_zero(btrim(coalesce(p_args ->> 'default_limit', '')));
  update public.tenant_settings
  set is_pay_later_on = v_on, pay_later_default_limit_amount = v_limit
  where tenant_id = v_caller.tenant_id;
  return jsonb_build_object('is_on', v_on, 'default_limit', v_limit);
end;
$$;

-- ===========================================================================
-- The server-only door for the Pay Later actions.
-- ===========================================================================

create or replace function public.pay_later_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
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
    when 'set_limit' then v_out := app.pay_later_set_limit(v);
    when 'record_settlement' then v_out := app.pay_later_record_settlement(v);
    when 'write_off' then v_out := app.pay_later_write_off(v);
    when 'open_reminder' then v_out := app.pay_later_open_reminder(v);
    when 'save_settings' then v_out := app.pay_later_save_settings(v);
    else
      perform app.jobs_fail('value_invalid', 'Unknown Pay Later action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  when invalid_text_representation or numeric_value_out_of_range or invalid_datetime_format then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$$;

comment on function public.pay_later_action(uuid, inet, text, jsonb) is
  'Server only: runs one Pay Later action as the person of a live session, logging the verified visitor address.';

-- ===========================================================================
-- Rights: every action is server-only.
-- ===========================================================================

revoke execute on function
  app.money_insert_payment_at(public.jobs, uuid, text, uuid, numeric, text, app.money_collector_t, uuid, text, uuid),
  app.money_insert_payment(public.jobs, text, uuid, numeric, text, app.money_collector_t, uuid, text, uuid),
  app.money_amount_or_zero(text), app.money_record_payment(jsonb), app.money_correct_payment(jsonb),
  app.pay_later_correct_settlement(jsonb, public.payments, uuid), app.pay_later_customer_arg(uuid, text),
  app.pay_later_anchor_job(uuid, uuid), app.pay_later_set_limit(jsonb), app.pay_later_record_settlement(jsonb),
  app.pay_later_write_off(jsonb), app.pay_later_open_reminder(jsonb), app.pay_later_save_settings(jsonb)
from public, anon, authenticated;
grant execute on all functions in schema app to service_role;

revoke execute on function public.pay_later_action(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.pay_later_action(uuid, inet, text, jsonb) to service_role;
