-- An AI app never enters or changes money, whatever the person's role allows (DL-5257, card
-- TC-P22M4-19). The tools HomeDesk gives an AI app hold nothing about money; this lock is for the
-- same sign-in used without those tools. No existing row changes.
create or replace function app.tg_refuse_ai_money() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if app.session_is_ai_connector() then
    raise exception 'An AI assistant cannot enter or change money. Do it on the HomeDesk screen.'
      using errcode = '42501', hint = 'ai_no_money';
  end if;
  return coalesce(new, old);
end;
$$;
revoke all on function app.tg_refuse_ai_money() from public, anon, authenticated;

comment on function app.tg_refuse_ai_money() is
  'Refuses a write by an AI app''s sign-in on every table that records money or its worth (DL-5257).';

-- Records of money, and of what stands for money: points, prepaid balances, vouchers, extra charges,
-- who earns an incentive or a reward, and the ways a customer can pay. A money row that a trigger writes
-- is refused as well: whatever leads to one (sending an order out makes the driver's pay) is not for an
-- AI app either.
do $$
declare
  t text;
begin
  foreach t in array array[
    'payments', 'short_payments', 'invoice_rows', 'delivery_fees', 'urgent_surcharges', 'job_payment_choices',
    'cash_handovers', 'cash_handover_attempts', 'cash_limit_overrides', 'day_closes',
    'wallets', 'wallet_entries', 'customer_memberships', 'membership_entries',
    'point_entries', 'compensations', 'free_delivery_entitlements', 'vouchers', 'voucher_codes', 'voucher_uses',
    'incentive_lines', 'incentive_job_shares', 'incentive_disputes', 'driver_payouts', 'promoter_pay_lines',
    'reconciliation_uploads', 'reconciliation_rows', 'bill_photo_checks',
    'referrals', 'recurring_incentive_overrides', 'payment_modes'
  ] loop
    execute format(
      'create or replace trigger a0_no_ai_money before insert or update or delete on public.%I
         for each row execute function app.tg_refuse_ai_money()', t);
  end loop;
end $$;

-- "Merge" and "Remove" on a customer cannot be undone, and a merge moves money records to another
-- person. An AI app could do both until now, for a person whose role allows it.
create or replace function app.tg_customers_no_ai_removal() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if app.session_is_ai_connector() then
    raise exception 'An AI assistant cannot merge or remove customers. Do it on the HomeDesk screen.'
      using errcode = '42501', hint = 'ai_no_removal';
  end if;
  return new;
end;
$$;
revoke all on function app.tg_customers_no_ai_removal() from public, anon, authenticated;

comment on function app.tg_customers_no_ai_removal() is
  'Refuses a merge or a removal of a customer by an AI app''s sign-in (DL-5257).';

create or replace trigger a0_no_ai_removal before update on public.customers
  for each row
  when (new.merged_into_customer_id is distinct from old.merged_into_customer_id
        or new.anonymised_at is distinct from old.anonymised_at
        or new.status is distinct from old.status)
  execute function app.tg_customers_no_ai_removal();
