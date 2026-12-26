-- Two people who correct the same Pay Later settlement in the same moment (DL-5710, card TC-P22M3-07).
-- What is left of the settlement was read before the customer's account was locked, so the second person
-- could take back money the first had just taken back. Now the locks come first, then the reading.
-- Only the order inside the function changes; no row does.
create or replace function app.pay_later_correct_settlement(p_args jsonb, p_orig payments, p_key uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  if not coalesce(app.has_permission('money.make_correction') and app.can_see_branch_for(p_orig.branch_id, 'money'), false) then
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
    v_mode := p_orig.payment_mode_id;
    if p_orig.collected_by_staff_id is not null and not p_orig.is_desk_collection then
      perform app.money_lock_holder(p_orig.collected_by_staff_id);
    end if;
    v_wallet := app.pay_later_wallet(v_job.tenant_id, v_job.customer_id, app.current_staff_id());
    -- Read only now: a correction saved a moment ago by someone else counts (DL-5710).
    select p_orig.amount + coalesce(sum(case when c.kind = 'correction_plus' then c.amount else -c.amount end), 0)
      into v_left
    from public.payments c where c.tenant_id = p_orig.tenant_id and c.corrects_payment_id = p_orig.id;
    if v_amount > v_left then
      perform app.jobs_fail('correction_too_large', 'A correction cannot take back more than is left of this payment.');
    end if;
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
$function$;
