-- P3 step 5, membership packages and prepaid balance 1/3: the rules. Tier C (money without a job,
-- a new payment mode, a balance customers spend).
-- Phase 3 document section 6; cards TC-P3M2-12 to TC-P3M2-16; decisions DL-987 to DL-989, DL-991 to DL-999.
--
--   1. The Prepaid Balance payment mode (built in, not cash-like) (DL-987)
--   2. A membership sale is a payment with no job (DL-988)
--   3. The prepaid bucket of the wallet (DL-905, DL-989)
--   4. Prepaid lines on a bill: spent, given back, given back when the job is cancelled (DL-991)
--   5. Visits used on completed jobs (DL-992)
--   6. The end date moves only by an Owner extension (DL-993)
--   7. Nightly expiry (DL-994)
--   8. Wallet share links (DL-995)

-- ===========================================================================
-- 1. The Prepaid Balance payment mode
-- ===========================================================================

alter table public.payment_modes drop constraint payment_modes_base_key_check;
alter table public.payment_modes add constraint payment_modes_base_key_check
  check (base_key in ('cash', 'upi', 'card', 'loyalty_points', 'pay_later', 'prepaid_balance'));

-- Every company gets it, off until its first prepaid package is saved (then on; the Owner can switch
-- it off and on like any mode afterwards).
create or replace function app.create_builtin_payment_modes(p_tenant_id uuid) returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.payment_modes (tenant_id, name, base_key, is_built_in, is_cash_like, is_active, is_locked, sort_order)
  values
    (p_tenant_id, 'Cash',            'cash',            true, true,  true,  false, 10),
    (p_tenant_id, 'UPI',             'upi',             true, false, true,  false, 20),
    (p_tenant_id, 'Card',            'card',            true, false, true,  false, 30),
    (p_tenant_id, 'Loyalty Points',  'loyalty_points',  true, false, false, false, 40),
    (p_tenant_id, 'Prepaid Balance', 'prepaid_balance', true, false, false, false, 45),
    (p_tenant_id, 'Pay Later',       'pay_later',       true, false, false, false, 50)
  on conflict do nothing;
end;
$$;

insert into public.payment_modes (tenant_id, name, base_key, is_built_in, is_cash_like, is_active, is_locked, sort_order)
select t.id, 'Prepaid Balance', 'prepaid_balance', true, false, false, false, 45
from public.tenants t
where exists (select 1 from public.payment_modes m where m.tenant_id = t.id and m.is_built_in)
  and not exists (select 1 from public.payment_modes m where m.tenant_id = t.id and m.base_key = 'prepaid_balance')
on conflict do nothing;

-- The mode is never cash-like (a balance is not money in a drawer).
create or replace function app.tg_payment_modes_prepaid_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.base_key = 'prepaid_balance' and new.is_cash_like then
    raise exception 'The Prepaid Balance mode is never cash-like.' using errcode = '23514', hint = 'value_invalid';
  end if;
  return new;
end;
$$;

create trigger payment_modes_prepaid_guard before insert or update on public.payment_modes
  for each row execute function app.tg_payment_modes_prepaid_guard();

-- Phase 1 rule (nothing in a switched-off mode) with one more exception: the minus correction of a
-- prepaid line, so a balance can still go back after the Owner switches the mode off.
create or replace function app.tg_payment_mode_used() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_mode_id uuid := (to_jsonb(new) ->> tg_argv[0])::uuid;
  v_mode    record;
begin
  if v_mode_id is null then
    return null;
  end if;
  select pm.is_active, pm.is_locked, pm.base_key into v_mode
  from public.payment_modes pm
  where pm.tenant_id = new.tenant_id and pm.id = v_mode_id
  for share;
  if not found then
    raise exception 'This payment mode does not exist for this company.' using errcode = '23503';
  end if;
  if v_mode.is_locked then
    raise exception 'This payment mode is available in a later update.' using errcode = '23514';
  end if;
  if not v_mode.is_active
     and not (v_mode.base_key in ('pay_later', 'loyalty_points', 'prepaid_balance')
              and coalesce(to_jsonb(new) ->> 'kind', '') = 'correction_minus') then
    raise exception 'This payment mode is switched off.' using errcode = '23514';
  end if;
  update public.payment_modes
     set first_used_at = now()
   where tenant_id = new.tenant_id and id = v_mode_id and first_used_at is null;
  return null;
end;
$$;

-- ===========================================================================
-- 2. A membership sale is a payment with no job (DL-988)
-- ===========================================================================

-- Selling a package is money in, like any payment, so cash in hand, the desk statement and the day
-- close count it with no change. It has no job and no bill; it names the sold package instead.
-- Screens built on jobs join payments to jobs and so leave it out.
alter table public.payments add column customer_membership_id uuid;
alter table public.payments add constraint payments_membership_fk
  foreign key (tenant_id, customer_membership_id) references public.customer_memberships (tenant_id, id) on delete restrict;
create index payments_membership_idx on public.payments (tenant_id, customer_membership_id)
  where customer_membership_id is not null;

alter table public.payments alter column job_id drop not null;
alter table public.payments alter column bill_id drop not null;

alter table public.payments drop constraint payments_kind_check;
alter table public.payments add constraint payments_kind_check
  check (kind in ('advance', 'final', 'refund', 'correction_plus', 'correction_minus', 'pay_later_settlement', 'tip',
                  'membership_sale'));
alter table public.payments drop constraint payments_reason_needed_check;
alter table public.payments add constraint payments_reason_needed_check
  check (kind in ('advance', 'final', 'pay_later_settlement', 'tip', 'membership_sale') or reason is not null);
alter table public.payments add constraint payments_membership_sale_check
  check ((kind = 'membership_sale') = (customer_membership_id is not null)
         and (kind = 'membership_sale') = (job_id is null)
         and (job_id is null) = (bill_id is null));

comment on column public.payments.customer_membership_id is
  'For a membership sale only: the package sold. A sale has no job and no bill.';

-- Sale lines are written only by "Sell membership", in a mode that is money now (not Pay Later,
-- points or a prepaid balance), and a sale line is never corrected (DL-988: a wrong sale is
-- answered by the Owner, see the decision log). No other line may point at a sold package.
create or replace function app.tg_payments_membership_sale() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if new.kind = 'membership_sale' then
    if current_setting('app.membership_writer', true) is distinct from 'on' then
      raise exception 'A membership is sold from the customer''s page.' using errcode = '23514', hint = 'membership_sell_here';
    end if;
    if exists (select 1 from public.payment_modes m where m.tenant_id = new.tenant_id and m.id = new.payment_mode_id
               and m.base_key in ('pay_later', 'loyalty_points', 'prepaid_balance')) then
      raise exception 'A membership is paid now: cash, UPI, card or another mode of yours.'
        using errcode = '23514', hint = 'membership_mode_invalid';
    end if;
    return new;
  end if;
  if new.corrects_payment_id is not null
     and exists (select 1 from public.payments o where o.tenant_id = new.tenant_id and o.id = new.corrects_payment_id
                 and o.kind = 'membership_sale') then
    raise exception 'A membership sale line cannot be corrected.' using errcode = '23514', hint = 'membership_sale_fixed';
  end if;
  return new;
end;
$$;

create trigger payments_membership_sale before insert on public.payments
  for each row execute function app.tg_payments_membership_sale();

-- When the sale is saved, its lines add up to the price (a free package has no line).
create or replace function app.tg_customer_memberships_paid() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if coalesce((select sum(p.amount) from public.payments p
               where p.tenant_id = new.tenant_id and p.customer_membership_id = new.id and p.kind = 'membership_sale'), 0)
     <> new.price_amount then
    raise exception 'The payment lines must add up to the package price.' using errcode = '23514', hint = 'membership_lines_total';
  end if;
  return null;
end;
$$;

create constraint trigger customer_memberships_paid after insert on public.customer_memberships
  deferrable initially deferred
  for each row execute function app.tg_customer_memberships_paid();

-- A sold package is written only by "Sell membership".
create or replace function app.tg_customer_memberships_writer() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' and current_setting('app.membership_writer', true) is distinct from 'on' then
    raise exception 'A membership is sold from the customer''s page.' using errcode = '42501', hint = 'membership_sell_here';
  end if;
  -- The end date moves only with an extension entry (section 6).
  if tg_op = 'UPDATE' and new.ends_on is distinct from old.ends_on
     and current_setting('app.membership_extend_writer', true) is distinct from 'on' then
    raise exception 'A membership''s end date changes only by an Owner extension.' using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger customer_memberships_writer before insert or update on public.customer_memberships
  for each row execute function app.tg_customer_memberships_writer();

-- The cash list of a holder shows sale lines too (it named only jobs before).
create or replace function app.money_held_payments(p_tenant_id uuid, p_staff_id uuid, p_driver_id uuid, p_in_hand numeric)
returns jsonb
language plpgsql
stable security definer
set search_path = ''
as $$
declare
  v_out     jsonb := '[]';
  v_running numeric := 0;
  v_row     record;
begin
  if coalesce(p_in_hand, 0) <= 0 then
    return v_out;
  end if;
  for v_row in
    select p.id, p.job_id, j.job_number, p.signed_amount, p.created_at, p.kind,
           case when p.created_by is distinct from p.collected_by_staff_id then rb.full_name end as recorded_by
    from public.payments p left join public.jobs j on j.tenant_id = p.tenant_id and j.id = p.job_id
    left join public.staff_profiles rb on rb.tenant_id = p.tenant_id and rb.id = p.created_by
    where p.tenant_id = p_tenant_id and p.is_cash_like and not p.is_desk_collection
      and ((p_staff_id is not null and p.collected_by_staff_id = p_staff_id)
           or (p_driver_id is not null and p.collected_by_external_driver_id = p_driver_id))
    order by p.created_at desc, p.id desc
  loop
    v_running := v_running + v_row.signed_amount;
    v_out := v_out || jsonb_build_object('payment_id', v_row.id, 'job_id', v_row.job_id, 'job_number', v_row.job_number,
                                         'amount', v_row.signed_amount, 'kind', v_row.kind, 'collected_at', v_row.created_at,
                                         'recorded_by', v_row.recorded_by);
    exit when v_running >= p_in_hand;
  end loop;
  return v_out;
end;
$$;

-- ===========================================================================
-- 3. The prepaid bucket of the wallet (DL-905, DL-989)
-- ===========================================================================

-- The prepaid balance sits on the wallet of the customer the package was sold to, per package (each
-- package expires on its own date). Entries:
--   prepaid_credit : the package's prepaid amount, when it is sold
--   prepaid_spend  : a prepaid line on a bill (a final payment in the Prepaid Balance mode)
--   prepaid_return : a minus correction of such a line (by staff, or when the job is cancelled)
--   prepaid_expire : what is left when the package ends
alter table public.wallets add column prepaid_balance_amount numeric(14, 2) not null default 0
  check (prepaid_balance_amount >= 0);
comment on column public.wallets.prepaid_balance_amount is
  'Prepaid balance of all live packages sold to this customer record. Moves only with prepaid wallet entries.';

alter table public.wallet_entries add column customer_membership_id uuid;
alter table public.wallet_entries add constraint wallet_entries_membership_fk
  foreign key (tenant_id, customer_membership_id) references public.customer_memberships (tenant_id, id) on delete restrict;
create index wallet_entries_membership_idx on public.wallet_entries (tenant_id, customer_membership_id)
  where customer_membership_id is not null;

alter table public.wallet_entries drop constraint wallet_entries_bucket_check;
alter table public.wallet_entries add constraint wallet_entries_bucket_check check (bucket in ('pay_later', 'prepaid'));
alter table public.wallet_entries drop constraint wallet_entries_entry_kind_check;
alter table public.wallet_entries add constraint wallet_entries_entry_kind_check
  check (entry_kind in ('charge', 'settlement', 'cancel_reversal', 'write_off', 'correction_plus', 'correction_minus',
                        'transfer_in', 'transfer_out', 'prepaid_credit', 'prepaid_spend', 'prepaid_return', 'prepaid_expire'));
alter table public.wallet_entries add constraint wallet_entries_prepaid_check
  check ((bucket = 'prepaid') = (entry_kind like 'prepaid\_%')
         and (bucket = 'prepaid') = (customer_membership_id is not null)
         and (entry_kind not in ('prepaid_spend', 'prepaid_return') or payment_id is not null));
alter table public.wallet_entries alter column signed_amount set expression as
  (case when entry_kind in ('charge', 'correction_plus', 'transfer_in', 'prepaid_credit', 'prepaid_return') then amount
        else -amount end);
-- A payment line has one wallet entry, except a prepaid line spread over two packages.
drop index public.wallet_entries_payment_once_uq;
create unique index wallet_entries_payment_once_uq on public.wallet_entries (tenant_id, payment_id)
  where payment_id is not null and bucket = 'pay_later';
create unique index wallet_entries_prepaid_once_uq on public.wallet_entries (tenant_id, payment_id, customer_membership_id)
  where payment_id is not null and bucket = 'prepaid';
create unique index wallet_entries_prepaid_credit_uq on public.wallet_entries (tenant_id, customer_membership_id)
  where entry_kind = 'prepaid_credit';

create or replace function app.tg_wallets_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'Wallets are never deleted.' using errcode = '42501';
  end if;
  if new.customer_id is distinct from old.customer_id then
    raise exception 'A wallet belongs to one customer for good.' using errcode = '42501';
  end if;
  if (new.pay_later_balance_amount is distinct from old.pay_later_balance_amount
      or new.prepaid_balance_amount is distinct from old.prepaid_balance_amount)
     and current_setting('app.wallet_balance_writer', true) is distinct from 'on' then
    raise exception 'A wallet balance changes only by adding a wallet entry.' using errcode = '42501';
  end if;
  return new;
end;
$$;

-- What is left of one sold package's prepaid amount.
create or replace function app.prepaid_left(p_tenant_id uuid, p_membership_id uuid) returns numeric
language sql stable security definer
set search_path = ''
as $$
  select coalesce(sum(e.signed_amount), 0) from public.wallet_entries e
  where e.tenant_id = p_tenant_id and e.customer_membership_id = p_membership_id and e.bucket = 'prepaid'
$$;

-- A package is live from its start date up to and including its end date, in the company's time.
create or replace function app.membership_is_live(p_m public.customer_memberships) returns boolean
language sql stable
set search_path = ''
as $$ select app.tenant_today(p_m.tenant_id) between p_m.starts_on and p_m.ends_on $$;

-- Prepaid entries: checked against the package and its own balance, then the wallet total moves.
-- Pay Later entries keep the Phase 2 rules unchanged.
create or replace function app.prepaid_entry_apply(p_new public.wallet_entries, p_wallet public.wallets) returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_m    public.customer_memberships;
  v_pay  public.payments;
  v_left numeric;
begin
  select * into v_m from public.customer_memberships cm
  where cm.tenant_id = p_new.tenant_id and cm.id = p_new.customer_membership_id;
  if v_m.customer_id is distinct from p_wallet.customer_id or v_m.prepaid_amount is null then
    raise exception 'A prepaid entry must be for a prepaid package of the wallet''s own customer.' using errcode = '23514';
  end if;
  if p_new.entry_kind = 'prepaid_credit' and p_new.amount <> v_m.prepaid_amount then
    raise exception 'A package is credited with its prepaid amount.' using errcode = '23514';
  end if;
  if p_new.entry_kind = 'prepaid_spend' and not app.membership_is_live(v_m) then
    raise exception 'This package has ended.' using errcode = '23514', hint = 'membership_expired';
  end if;
  if p_new.entry_kind = 'prepaid_expire' and app.tenant_today(v_m.tenant_id) <= v_m.ends_on then
    raise exception 'This package has not ended yet.' using errcode = '23514';
  end if;
  if p_new.payment_id is not null then
    select * into v_pay from public.payments p where p.tenant_id = p_new.tenant_id and p.id = p_new.payment_id for share;
    if v_pay.id is null
       or not exists (select 1 from public.payment_modes m where m.tenant_id = v_pay.tenant_id
                      and m.id = v_pay.payment_mode_id and m.base_key = 'prepaid_balance')
       or (p_new.entry_kind = 'prepaid_spend' and v_pay.kind <> 'final')
       or (p_new.entry_kind = 'prepaid_return' and v_pay.kind <> 'correction_minus') then
    raise exception 'A prepaid entry must match a prepaid payment line.' using errcode = '23514';
    end if;
  end if;
  v_left := app.prepaid_left(p_new.tenant_id, v_m.id);
  if v_left < 0 or v_left > v_m.prepaid_amount then
    raise exception 'This is more than the package''s prepaid balance.' using errcode = '23514', hint = 'prepaid_not_enough';
  end if;
  if p_wallet.prepaid_balance_amount + p_new.signed_amount < 0 then
    raise exception 'This is more than the customer''s prepaid balance.' using errcode = '23514', hint = 'prepaid_not_enough';
  end if;
  perform set_config('app.wallet_balance_writer', 'on', true);
  update public.wallets set prepaid_balance_amount = prepaid_balance_amount + p_new.signed_amount where id = p_wallet.id;
  perform set_config('app.wallet_balance_writer', '', true);
end;
$$;

create or replace function app.tg_wallet_entries_apply() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_wallet  public.wallets%rowtype;
  v_limit   numeric(14, 2);
  v_on      boolean;
  v_after   numeric(14, 2);
  v_pay     public.payments%rowtype;
begin
  select * into v_wallet from public.wallets w
  where w.tenant_id = new.tenant_id and w.id = new.wallet_id
  for update;
  if v_wallet.customer_id is distinct from new.customer_id then
    raise exception 'A wallet entry must be for the wallet''s own customer.' using errcode = '23514';
  end if;

  if new.bucket = 'prepaid' then
    perform app.prepaid_entry_apply(new, v_wallet);
    return null;
  end if;

  -- The job, when named, is the wallet customer's own job.
  if new.job_id is not null and not exists (
       select 1 from public.jobs j
       where j.tenant_id = new.tenant_id and j.id = new.job_id and j.customer_id = new.customer_id) then
    raise exception 'A wallet entry can only name a job of the wallet''s own customer.' using errcode = '23514';
  end if;

  -- The payment, when named, is of the same company, for the wallet customer's job (the same job or
  -- bill when a job is named), read with a share lock so it cannot change under the entry. A charge
  -- is the final payment taken in the Pay Later mode; a settlement is a Pay Later settlement
  -- payment; both for exactly the entry's amount.
  if new.payment_id is not null then
    select p.* into v_pay from public.payments p
    where p.tenant_id = new.tenant_id and p.id = new.payment_id
    for share;
    if not found then
      raise exception 'A wallet entry can only point at a payment of the same company.' using errcode = '23503';
    end if;
    if not exists (select 1 from public.jobs j
                   where j.tenant_id = new.tenant_id and j.id = v_pay.job_id and j.customer_id = new.customer_id)
       or (new.job_id is not null and v_pay.job_id <> new.job_id
           and v_pay.bill_id <> (select coalesce(j.trip_id, j.id) from public.jobs j
                                 where j.tenant_id = new.tenant_id and j.id = new.job_id)) then
      raise exception 'A wallet entry can only point at a payment for the wallet customer''s same job.' using errcode = '23514';
    end if;
    if new.entry_kind = 'charge' and not (
         v_pay.kind = 'final' and v_pay.amount = new.amount
         and exists (select 1 from public.payment_modes m
                     where m.tenant_id = new.tenant_id and m.id = v_pay.payment_mode_id and m.base_key = 'pay_later')) then
      raise exception 'A Pay Later charge must be the final payment taken in the Pay Later mode, for the same amount.'
        using errcode = '23514';
    end if;
    if new.entry_kind = 'settlement' and not (v_pay.kind = 'pay_later_settlement' and v_pay.amount = new.amount) then
      raise exception 'A Pay Later settlement must be a Pay Later settlement payment for the same amount.'
        using errcode = '23514';
    end if;
  end if;

  v_after := v_wallet.pay_later_balance_amount + new.signed_amount;
  if v_after < 0 then
    raise exception 'This is more than the customer owes on Pay Later.' using errcode = '23514';
  end if;

  if new.entry_kind = 'charge' then
    select ts.is_pay_later_on, coalesce(v_wallet.pay_later_limit_amount, ts.pay_later_default_limit_amount)
      into v_on, v_limit
    from public.tenant_settings ts where ts.tenant_id = new.tenant_id;
    if not coalesce(v_on, false) then
      raise exception 'Pay Later is switched off for this company.' using errcode = '23514';
    end if;
    if v_after > v_limit and not new.is_over_limit then
      raise exception 'This takes the customer above their Pay Later limit. A manager must allow it with a reason.'
        using errcode = '23514';
    end if;
  end if;

  perform set_config('app.wallet_balance_writer', 'on', true);
  update public.wallets set pay_later_balance_amount = v_after where id = v_wallet.id;
  perform set_config('app.wallet_balance_writer', '', true);
  return null;
end;
$$;

-- ===========================================================================
-- 4. Prepaid lines on a bill (DL-991)
-- ===========================================================================

-- Like points and Pay Later, the prepaid balance pays the final payment only; a minus correction
-- gives it back. Lines are spread over the customer's live packages, the one ending first first.
-- Locks every wallet of the customer and the records merged into it, in a fixed order.
create or replace function app.prepaid_lock(p_tenant_id uuid, p_customer_id uuid) returns void
language sql security definer
set search_path = ''
as $$
  select null::void from (
    select 1 from public.wallets w
    where w.tenant_id = p_tenant_id and w.customer_id = any (app.customer_family_ids(p_tenant_id, p_customer_id))
    order by w.id for update) x
$$;

create or replace function app.tg_payments_prepaid() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_job    public.jobs;
  v_need   numeric := new.amount;
  v_take   numeric;
  v_m      record;
  v_wallet uuid;
begin
  if not exists (select 1 from public.payment_modes m where m.tenant_id = new.tenant_id and m.id = new.payment_mode_id
                 and m.base_key = 'prepaid_balance') then
    return null;
  end if;
  if new.kind not in ('final', 'correction_minus') then
    raise exception 'The prepaid balance pays the final payment only.' using errcode = '23514', hint = 'prepaid_final_only';
  end if;
  select * into v_job from public.jobs j where j.tenant_id = new.tenant_id and j.id = new.job_id;

  if new.kind = 'final' then
    if v_job.customer_id is null or v_job.is_number_pending then
      raise exception 'The prepaid balance needs the customer''s mobile number first.'
        using errcode = '23514', hint = 'prepaid_no_customer';
    end if;
    perform app.prepaid_lock(new.tenant_id, v_job.customer_id);
    for v_m in
      select cm.id, cm.customer_id, app.prepaid_left(cm.tenant_id, cm.id) as left_amount
      from public.customer_memberships cm
      where cm.tenant_id = new.tenant_id and cm.customer_id = any (app.customer_family_ids(new.tenant_id, v_job.customer_id))
        and cm.prepaid_amount is not null and app.membership_is_live(cm)
      order by cm.ends_on, cm.created_at, cm.id
    loop
      exit when v_need <= 0;
      v_take := least(v_need, v_m.left_amount);
      continue when v_take <= 0;
      select w.id into v_wallet from public.wallets w where w.tenant_id = new.tenant_id and w.customer_id = v_m.customer_id;
      insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, bucket, entry_kind, amount, job_id,
                                         payment_id, customer_membership_id, business_date, request_key, created_by)
      values (new.tenant_id, new.branch_id, v_wallet, v_m.customer_id, 'prepaid', 'prepaid_spend', v_take, null, new.id,
              v_m.id, new.business_date, md5(new.request_key::text || ':' || v_m.id::text)::uuid, new.created_by);
      v_need := v_need - v_take;
    end loop;
    if v_need > 0 then
      raise exception 'The customer''s prepaid balance is not enough.' using errcode = '23514', hint = 'prepaid_not_enough';
    end if;
    return null;
  end if;

  -- A minus correction gives back to the packages the line came from, the one ending last first.
  perform 1 from public.wallets w
  where w.tenant_id = new.tenant_id
    and w.id in (select e.wallet_id from public.wallet_entries e
                 where e.tenant_id = new.tenant_id and e.payment_id = new.corrects_payment_id and e.bucket = 'prepaid')
  order by w.id for update;
  for v_m in
    select s.customer_membership_id as id, s.wallet_id, s.customer_id,
           s.amount - coalesce((select sum(r.amount) from public.wallet_entries r
                                join public.payments c on c.tenant_id = r.tenant_id and c.id = r.payment_id
                                where r.tenant_id = new.tenant_id and r.entry_kind = 'prepaid_return'
                                  and r.customer_membership_id = s.customer_membership_id
                                  and c.corrects_payment_id = new.corrects_payment_id), 0) as left_amount
    from public.wallet_entries s
    join public.customer_memberships cm on cm.tenant_id = s.tenant_id and cm.id = s.customer_membership_id
    where s.tenant_id = new.tenant_id and s.payment_id = new.corrects_payment_id and s.entry_kind = 'prepaid_spend'
      -- Never back into a package that has ended: it could not be spent and would expire (DL-1730).
      and app.membership_is_live(cm)
    order by cm.ends_on desc, cm.id desc
  loop
    exit when v_need <= 0;
    v_take := least(v_need, v_m.left_amount);
    continue when v_take <= 0;
    insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, bucket, entry_kind, amount, payment_id,
                                       customer_membership_id, reason, business_date, request_key, created_by)
    values (new.tenant_id, new.branch_id, v_m.wallet_id, v_m.customer_id, 'prepaid', 'prepaid_return', v_take, new.id, v_m.id,
            new.reason, new.business_date, md5(new.request_key::text || ':' || v_m.id::text)::uuid, new.created_by);
    v_need := v_need - v_take;
  end loop;
  if v_need > 0 then
    if exists (select 1 from public.wallet_entries e
               join public.customer_memberships cm on cm.tenant_id = e.tenant_id and cm.id = e.customer_membership_id
               where e.tenant_id = new.tenant_id and e.payment_id = new.corrects_payment_id and e.entry_kind = 'prepaid_spend'
                 and not app.membership_is_live(cm)) then
      raise exception 'The package this was paid from has ended. Refund the money instead.'
        using errcode = '23514', hint = 'prepaid_package_ended';
    end if;
    raise exception 'This gives back more than the prepaid line took.' using errcode = '23514', hint = 'correction_too_large';
  end if;
  return null;
end;
$$;

create trigger payments_prepaid after insert on public.payments
  for each row execute function app.tg_payments_prepaid();

-- A tip is paid now, never from a prepaid balance.
create or replace function app.tg_payments_tip_mode() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if (new.kind = 'tip'
      or (new.corrects_payment_id is not null
          and exists (select 1 from public.payments o
                      where o.tenant_id = new.tenant_id and o.id = new.corrects_payment_id and o.kind = 'tip')))
     and exists (select 1 from public.payment_modes m
                 where m.tenant_id = new.tenant_id and m.id = new.payment_mode_id
                   and m.base_key in ('pay_later', 'loyalty_points', 'prepaid_balance')) then
    raise exception 'A tip is paid now, not on Pay Later, with points or from a prepaid balance.'
      using errcode = '23514', hint = 'tip_mode_invalid';
  end if;
  return new;
end;
$$;

-- What is still in a prepaid line (amount less what was given back).
create or replace function app.prepaid_line_left(p_pay public.payments) returns numeric
language sql stable security definer
set search_path = ''
as $$
  select p_pay.amount - coalesce((select sum(c.amount) from public.payments c
                                  where c.tenant_id = p_pay.tenant_id and c.corrects_payment_id = p_pay.id
                                    and c.kind = 'correction_minus'), 0)
$$;

-- What of a prepaid line can still go back to a package: its spends from packages that are still
-- live, less what was already given back to them. The part spent from a package that has since
-- ended is refunded as money like any other payment (DL-1730).
create or replace function app.prepaid_line_live_left(p_pay public.payments) returns numeric
language sql stable security definer
set search_path = ''
as $$
  select greatest(coalesce(sum(s.amount - coalesce((select sum(r.amount) from public.wallet_entries r
                                                    join public.payments c on c.tenant_id = r.tenant_id and c.id = r.payment_id
                                                    where r.tenant_id = s.tenant_id and r.entry_kind = 'prepaid_return'
                                                      and r.customer_membership_id = s.customer_membership_id
                                                      and c.corrects_payment_id = p_pay.id), 0)), 0), 0)
  from public.wallet_entries s
  join public.customer_memberships cm on cm.tenant_id = s.tenant_id and cm.id = s.customer_membership_id
  where s.tenant_id = p_pay.tenant_id and s.payment_id = p_pay.id and s.entry_kind = 'prepaid_spend'
    and app.membership_is_live(cm)
$$;

-- Prepaid money paid on a bill above what its live jobs now come to goes back to the packages,
-- newest line first, before any money is refunded: when a job is cancelled, and when an invoice
-- correction or a lower delivery fee leaves the bill over-paid (as for points, DL-1031). A prepaid
-- balance never leaves as cash.
create or replace function app.prepaid_give_back_over(p_job public.jobs, p_reason text, p_key_text text) returns void
language plpgsql security definer
set search_path = ''
as $$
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
$$;

create or replace function app.prepaid_on_cancel(p_job public.jobs) returns void
language plpgsql security definer
set search_path = ''
as $$
begin
  perform app.prepaid_give_back_over(p_job, 'Job cancelled: prepaid balance given back', 'prepaid-cancel:' || p_job.id::text);
end;
$$;

create or replace function app.tg_jobs_prepaid_cancel() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  perform app.prepaid_on_cancel(new);
  return null;
end;
$$;

create trigger jobs_prepaid_cancel after update of cancelled_at on public.jobs
  for each row when (old.cancelled_at is null and new.cancelled_at is not null)
  execute function app.tg_jobs_prepaid_cancel();

create or replace function app.tg_invoice_rows_prepaid() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_job public.jobs;
begin
  select * into v_job from public.jobs j where j.tenant_id = new.tenant_id and j.id = new.job_id;
  perform app.prepaid_give_back_over(v_job, 'Invoice corrected: prepaid balance given back', 'prepaid-invoice:' || new.id::text);
  return null;
end;
$$;

create trigger invoice_rows_prepaid after insert on public.invoice_rows
  for each row when (new.row_kind = 'correction' and new.amount < 0)
  execute function app.tg_invoice_rows_prepaid();

create or replace function app.tg_delivery_fees_prepaid() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_job public.jobs;
begin
  select * into v_job from public.jobs j where j.tenant_id = new.tenant_id and j.id = new.job_id;
  perform app.prepaid_give_back_over(v_job, 'Delivery fee lowered: prepaid balance given back', 'prepaid-fee:' || new.id::text);
  return null;
end;
$$;

create trigger delivery_fees_prepaid after insert on public.delivery_fees
  for each row execute function app.tg_delivery_fees_prepaid();

-- A refund of a bill still partly paid from a prepaid balance is only the part paid above the bill
-- in money (what is over, less what still stands in prepaid and points lines).
create or replace function app.tg_payments_prepaid_refund() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_pre    numeric;
  v_pts    numeric;
  v_totals record;
begin
  if new.kind <> 'refund' or new.bill_id is null then
    return new;
  end if;
  -- Only what can still go back to a live package; an ended package's part refunds as money (DL-1730).
  select coalesce(sum(least(app.prepaid_line_left(p), app.prepaid_line_live_left(p))), 0) into v_pre
  from public.payments p
  join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
  where p.tenant_id = new.tenant_id and p.bill_id = new.bill_id and p.kind = 'final' and m.base_key = 'prepaid_balance';
  if v_pre <= 0 then
    return new;
  end if;
  select coalesce(sum(app.points_line_left(p)), 0) into v_pts
  from public.payments p
  join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
  where p.tenant_id = new.tenant_id and p.bill_id = new.bill_id and p.kind = 'final' and m.base_key = 'loyalty_points';
  select * into v_totals from app.money_bill_totals(new.tenant_id, new.bill_id);
  if new.amount > greatest(-v_totals.balance_due_amount - v_pre - v_pts, 0) then
    raise exception 'Part of this bill was paid from a prepaid balance. It goes back to the balance first, never as money.'
      using errcode = '23514', hint = 'prepaid_refund_first';
  end if;
  return new;
end;
$$;

create trigger payments_prepaid_refund before insert on public.payments
  for each row execute function app.tg_payments_prepaid_refund();

-- ===========================================================================
-- 5. Visits (DL-992)
-- ===========================================================================

-- Visits left on a sold package: its visits, less used, plus given back, less expired.
create or replace function app.membership_visits_left(p_tenant_id uuid, p_membership_id uuid) returns integer
language sql stable security definer
set search_path = ''
as $$
  select cm.visits - coalesce((select sum(case e.entry_kind when 'visit_used' then e.visits
                                                            when 'visit_returned' then -e.visits
                                                            when 'expired' then coalesce(e.visits, 0)
                                                            else 0 end)
                               from public.membership_entries e
                               where e.tenant_id = p_tenant_id and e.membership_id = p_membership_id), 0)::integer
  from public.customer_memberships cm where cm.tenant_id = p_tenant_id and cm.id = p_membership_id
$$;

-- The package a job's visit was taken from and not given back (a job uses one visit at most).
create or replace function app.membership_visit_on_job(p_tenant_id uuid, p_job_id uuid) returns uuid
language sql stable security definer
set search_path = ''
as $$
  select e.membership_id from public.membership_entries e
  where e.tenant_id = p_tenant_id and e.job_id = p_job_id and e.entry_kind in ('visit_used', 'visit_returned')
  group by e.membership_id
  having sum(case when e.entry_kind = 'visit_used' then 1 else -1 end) > 0
  limit 1
$$;

-- Entries are written only by the membership actions and the nightly expiry, and each is checked
-- here with its package locked: a visit is used on a completed job of a covered workspace, for the
-- package's customer, while the package is live and has a visit left, once per job; a visit goes
-- back only from the job it was used on; an extension moves the end date later, before the end.
create or replace function app.tg_membership_entries_rules() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_m   public.customer_memberships;
  v_job public.jobs;
begin
  if current_setting('app.membership_writer', true) is distinct from 'on' then
    raise exception 'Membership visits are used from the job.' using errcode = '42501', hint = 'membership_sell_here';
  end if;
  select * into v_m from public.customer_memberships cm
  where cm.tenant_id = new.tenant_id and cm.id = new.membership_id for update;
  if new.entry_kind in ('visit_used', 'visit_returned') then
    select * into v_job from public.jobs j where j.tenant_id = new.tenant_id and j.id = new.job_id;
    if new.visits <> 1 then
      raise exception 'One visit at a time.' using errcode = '23514';
    end if;
  end if;
  if new.entry_kind = 'visit_used' then
    if v_m.visits is null then
      raise exception 'This package has no visits.' using errcode = '23514', hint = 'visit_not_covered';
    end if;
    if v_job.completed_at is null or v_job.cancelled_at is not null then
      raise exception 'A visit is used when the job is completed.' using errcode = '23514', hint = 'visit_job_not_completed';
    end if;
    if not (v_job.workspace_id = any (v_m.visit_workspace_ids))
       or not (v_m.customer_id = any (app.customer_family_ids(new.tenant_id, v_job.customer_id))) then
      raise exception 'This package does not cover this job.' using errcode = '23514', hint = 'visit_not_covered';
    end if;
    if not app.membership_is_live(v_m) then
      raise exception 'This package has ended.' using errcode = '23514', hint = 'membership_expired';
    end if;
    if app.membership_visit_on_job(new.tenant_id, new.job_id) is not null then
      raise exception 'A visit is already used on this job.' using errcode = '23514', hint = 'visit_already_used';
    end if;
    if app.membership_visits_left(new.tenant_id, v_m.id) < 1 then
      raise exception 'No visits are left on this package.' using errcode = '23514', hint = 'visit_none_left';
    end if;
  elsif new.entry_kind = 'visit_returned' then
    if app.membership_visit_on_job(new.tenant_id, new.job_id) is distinct from v_m.id then
      raise exception 'No visit of this package is used on this job.' using errcode = '23514', hint = 'visit_not_used';
    end if;
    if exists (select 1 from public.membership_entries e where e.tenant_id = new.tenant_id and e.membership_id = v_m.id
               and e.entry_kind = 'expired') then
      raise exception 'This package has ended.' using errcode = '23514', hint = 'membership_expired';
    end if;
  elsif new.entry_kind = 'extended' then
    if new.new_ends_on <= v_m.ends_on then
      raise exception 'The new end date must be later than the current one.' using errcode = '23514',
        hint = 'extend_date_invalid';
    end if;
    if app.tenant_today(v_m.tenant_id) > v_m.ends_on
       or exists (select 1 from public.membership_entries e where e.tenant_id = new.tenant_id and e.membership_id = v_m.id
                  and e.entry_kind = 'expired') then
      raise exception 'This package has ended.' using errcode = '23514', hint = 'membership_expired';
    end if;
  elsif new.entry_kind = 'expired' then
    if app.tenant_today(v_m.tenant_id) <= v_m.ends_on then
      raise exception 'This package has not ended yet.' using errcode = '23514';
    end if;
    if coalesce(new.visits, 0) <> greatest(coalesce(app.membership_visits_left(new.tenant_id, v_m.id), 0), 0) then
      raise exception 'Expiry takes exactly the visits left.' using errcode = '23514';
    end if;
  end if;
  return new;
end;
$$;

create trigger membership_entries_rules before insert on public.membership_entries
  for each row execute function app.tg_membership_entries_rules();

create unique index membership_entries_expired_uq on public.membership_entries (tenant_id, membership_id)
  where entry_kind = 'expired';

-- ===========================================================================
-- 6. Extension moves the end date (DL-993)
-- ===========================================================================

create or replace function app.tg_membership_entries_extend() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  perform set_config('app.membership_extend_writer', 'on', true);
  update public.customer_memberships set ends_on = new.new_ends_on, updated_at = now()
  where tenant_id = new.tenant_id and id = new.membership_id;
  perform set_config('app.membership_extend_writer', '', true);
  return null;
end;
$$;

create trigger membership_entries_extend after insert on public.membership_entries
  for each row when (new.entry_kind = 'extended')
  execute function app.tg_membership_entries_extend();

-- ===========================================================================
-- 7. Nightly expiry (DL-994)
-- ===========================================================================

-- After a package's end date: its unused visits expire (one "expired" entry, once) and whatever
-- prepaid balance is left expires (again on a later night if a correction gave some back after).
create or replace function app.run_membership_expiry() returns integer
language plpgsql security definer
set search_path = ''
as $$
declare
  v_m      public.customer_memberships;
  v_left   numeric;
  v_wallet uuid;
  v_n      integer := 0;
begin
  for v_m in
    select cm.* from public.customer_memberships cm
    where cm.ends_on < app.tenant_today(cm.tenant_id)
      and (not exists (select 1 from public.membership_entries e where e.tenant_id = cm.tenant_id
                       and e.membership_id = cm.id and e.entry_kind = 'expired')
           or (cm.prepaid_amount is not null and app.prepaid_left(cm.tenant_id, cm.id) > 0))
    order by cm.tenant_id, cm.id
  loop
    perform app.prepaid_lock(v_m.tenant_id, v_m.customer_id);
    perform set_config('app.membership_writer', 'on', true);
    if not exists (select 1 from public.membership_entries e where e.tenant_id = v_m.tenant_id
                   and e.membership_id = v_m.id and e.entry_kind = 'expired') then
      insert into public.membership_entries (tenant_id, branch_id, membership_id, entry_kind, visits, request_key, created_by)
      values (v_m.tenant_id, v_m.branch_id, v_m.id, 'expired',
              nullif(greatest(coalesce(app.membership_visits_left(v_m.tenant_id, v_m.id), 0), 0), 0),
              md5('membership-expired:' || v_m.id::text)::uuid, v_m.created_by);
    end if;
    perform set_config('app.membership_writer', '', true);
    v_left := case when v_m.prepaid_amount is null then 0 else app.prepaid_left(v_m.tenant_id, v_m.id) end;
    if v_left > 0 then
      select w.id into v_wallet from public.wallets w where w.tenant_id = v_m.tenant_id and w.customer_id = v_m.customer_id;
      insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, bucket, entry_kind, amount,
                                         customer_membership_id, reason, business_date, request_key, created_by)
      values (v_m.tenant_id, v_m.branch_id, v_wallet, v_m.customer_id, 'prepaid', 'prepaid_expire', v_left, v_m.id,
              'Package ended', app.money_open_date(v_m.tenant_id, v_m.branch_id), gen_random_uuid(), v_m.created_by);
    end if;
    v_n := v_n + 1;
  end loop;
  return v_n;
end;
$$;

select cron.schedule('homedesk-membership-expiry', '45 19 * * *', $$select app.run_membership_expiry()$$);

-- ===========================================================================
-- 8. Wallet share links (DL-995)
-- ===========================================================================

-- "Share wallet" makes a link to a read-only page with the customer's wallet, valid 7 days. Only a
-- fingerprint of the code is kept; the code itself is shown once, in the link.
create table public.wallet_share_links (
  id           uuid primary key default gen_random_uuid(),
  tenant_id    uuid not null references public.tenants (id) on delete restrict,
  customer_id  uuid not null,
  token_hash   text not null check (token_hash ~ '^[0-9a-f]{64}$'),
  expires_at   timestamptz not null,
  request_key  uuid not null,
  created_at   timestamptz not null default now(),
  created_by   uuid not null,
  unique (tenant_id, id),
  unique (token_hash),
  unique (tenant_id, request_key),
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index wallet_share_links_customer_idx on public.wallet_share_links (tenant_id, customer_id);
create index wallet_share_links_created_by_idx on public.wallet_share_links (tenant_id, created_by);

comment on table public.wallet_share_links is 'Links to a customer''s read-only wallet page (7 days). Only the code''s fingerprint is kept.';

create trigger wallet_share_links_row_defaults before insert on public.wallet_share_links
  for each row execute function app.tg_row_defaults();
create trigger wallet_share_links_refuse_change before update or delete on public.wallet_share_links
  for each row execute function app.tg_refuse_change();
create trigger wallet_share_links_refuse_truncate before truncate on public.wallet_share_links
  for each statement execute function app.tg_refuse_change();

alter table public.wallet_share_links enable row level security;
revoke all on public.wallet_share_links from public, anon, authenticated, service_role;
-- Who shared which customer's wallet and when: the Owner (and the super admin). The code's
-- fingerprint is never readable by anyone signed in (column right withheld), as for sms_otps.
grant select (id, tenant_id, customer_id, expires_at, request_key, created_at, created_by)
  on public.wallet_share_links to authenticated;
grant select on public.wallet_share_links to service_role;
create policy wallet_share_links_select on public.wallet_share_links for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.is_owner())) or (select app.is_super_admin()));

revoke execute on function
  app.tg_payment_modes_prepaid_guard(), app.tg_payments_membership_sale(), app.tg_customer_memberships_paid(),
  app.tg_customer_memberships_writer(), app.prepaid_left(uuid, uuid), app.membership_is_live(public.customer_memberships),
  app.prepaid_entry_apply(public.wallet_entries, public.wallets), app.prepaid_lock(uuid, uuid), app.tg_payments_prepaid(),
  app.prepaid_line_left(public.payments), app.prepaid_line_live_left(public.payments), app.prepaid_on_cancel(public.jobs), app.tg_jobs_prepaid_cancel(),
  app.prepaid_give_back_over(public.jobs, text, text), app.tg_invoice_rows_prepaid(), app.tg_delivery_fees_prepaid(),
  app.tg_payments_prepaid_refund(),
  app.membership_visits_left(uuid, uuid), app.membership_visit_on_job(uuid, uuid), app.tg_membership_entries_rules(),
  app.tg_membership_entries_extend(), app.run_membership_expiry()
from public, anon, authenticated;
grant execute on all functions in schema app to service_role;
