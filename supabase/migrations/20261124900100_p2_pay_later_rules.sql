-- P2 step 5, Pay Later 1/3: database rules. Tier C (money, schema, destructive: customer merge).
-- Phase 2 document section 7; cards TC-P2M2-51 to TC-P2M2-56; decisions DL-700 to DL-709.
--
-- Step 1 (PR 27) made the wallets and their entries, with the rules that keep a balance equal to
-- its entries and never below zero. This step turns Pay Later on as a working feature:
--   * the Pay Later payment mode is unlocked; the Owner's company switch turns it on and off;
--   * a Pay Later payment line always has its wallet entry (checked when the change is saved);
--   * Pay Later is used only for the final payment; a settlement is paid in another mode;
--   * money read functions leave "Pay Later settlement" lines out of every bill (DL-215);
--   * cancelling a job reverses its Pay Later amount, whatever route cancels it;
--   * merging two customers moves the Pay Later balance to the kept record;
--   * a "Pay Later reminder" message event and the wallet's last reminder.
-- Nothing here lets a signed-in user write a money table: the actions are in migration 2/3.

-- ===========================================================================
-- 1. Wallet entries: two more kinds, for a customer merge (DL-707)
-- ===========================================================================

-- transfer_out : the balance leaves a record that is merged into another one
-- transfer_in  : the same amount arrives on the kept record's wallet
-- Both name the other wallet, so the two halves of a move are always found together.
alter table public.wallet_entries add column other_wallet_id uuid;
alter table public.wallet_entries
  add constraint wallet_entries_other_wallet_fk foreign key (tenant_id, other_wallet_id)
    references public.wallets (tenant_id, id) on delete restrict;
create index wallet_entries_other_wallet_idx on public.wallet_entries (tenant_id, other_wallet_id);

alter table public.wallet_entries drop constraint wallet_entries_entry_kind_check;
alter table public.wallet_entries add constraint wallet_entries_entry_kind_check
  check (entry_kind in ('charge', 'settlement', 'cancel_reversal', 'write_off', 'correction_plus', 'correction_minus',
                        'transfer_in', 'transfer_out'));
alter table public.wallet_entries add constraint wallet_entries_transfer_check
  check ((entry_kind in ('transfer_in', 'transfer_out')) = (other_wallet_id is not null)
         and (other_wallet_id is null or other_wallet_id <> wallet_id));
alter table public.wallet_entries alter column signed_amount set expression as
  (case when entry_kind in ('charge', 'correction_plus', 'transfer_in') then amount else -amount end);

-- A payment line has one wallet entry at most, whatever its kind (step 1 covered charge and
-- settlement; corrections and cancel reversals now name their payment line too).
drop index public.wallet_entries_payment_once_uq;
create unique index wallet_entries_payment_once_uq on public.wallet_entries (tenant_id, payment_id)
  where payment_id is not null;

-- The last Pay Later reminder sent from the Pay-later list or Customer 360 (section 7.3).
alter table public.wallets
  add column last_reminder_at timestamptz,
  add column last_reminder_by uuid,
  add constraint wallets_last_reminder_by_fk foreign key (tenant_id, last_reminder_by)
    references public.staff_profiles (tenant_id, id) on delete restrict;
create index wallets_last_reminder_by_idx on public.wallets (tenant_id, last_reminder_by);

-- ===========================================================================
-- 2. The Pay Later payment mode follows the Owner's company switch (DL-700)
-- ===========================================================================

-- Unlocked now (it stays off). Locking and unlocking is allowed only in a migration.
update public.payment_modes set is_locked = false, is_active = false where base_key = 'pay_later' and is_locked;
-- A company that switched Pay Later on is not possible before this step (the mode was locked), but
-- keep the two in line in case: the mode is on exactly when the company switch is on.
update public.payment_modes m set is_active = ts.is_pay_later_on
from public.tenant_settings ts
where ts.tenant_id = m.tenant_id and m.base_key = 'pay_later' and m.is_active is distinct from ts.is_pay_later_on;

-- New companies get the Pay Later mode unlocked and off.
create or replace function app.create_builtin_payment_modes(p_tenant_id uuid) returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.payment_modes (tenant_id, name, base_key, is_built_in, is_cash_like, is_active, is_locked, sort_order)
  values
    (p_tenant_id, 'Cash',           'cash',           true, true,  true,  false, 10),
    (p_tenant_id, 'UPI',            'upi',            true, false, true,  false, 20),
    (p_tenant_id, 'Card',           'card',           true, false, true,  false, 30),
    (p_tenant_id, 'Loyalty Points', 'loyalty_points', true, false, false, true,  40),
    (p_tenant_id, 'Pay Later',      'pay_later',      true, false, false, false, 50)
  on conflict do nothing;
end;
$$;

-- The Owner's switch moves the mode, in the same save, whoever changes the setting.
create or replace function app.tg_tenant_settings_pay_later_mode() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  perform set_config('app.pay_later_mode_writer', 'on', true);
  update public.payment_modes set is_active = new.is_pay_later_on
  where tenant_id = new.tenant_id and base_key = 'pay_later' and is_active is distinct from new.is_pay_later_on;
  perform set_config('app.pay_later_mode_writer', '', true);
  return null;
end;
$$;

create trigger tenant_settings_pay_later_mode after update of is_pay_later_on on public.tenant_settings
  for each row when (new.is_pay_later_on is distinct from old.is_pay_later_on)
  execute function app.tg_tenant_settings_pay_later_mode();

-- The payment modes screen cannot switch the Pay Later mode by itself: only the company switch.
create or replace function app.tg_payment_modes_pay_later_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.base_key = 'pay_later' and new.is_active is distinct from old.is_active
     and current_setting('app.pay_later_mode_writer', true) is distinct from 'on' then
    raise exception 'Pay Later is switched on and off in the Pay Later settings.'
      using errcode = '42501', hint = 'pay_later_switch';
  end if;
  return new;
end;
$$;

create trigger payment_modes_pay_later_guard before update of is_active on public.payment_modes
  for each row execute function app.tg_payment_modes_pay_later_guard();

-- A payment may be taken back (a minus correction or a cancel reversal) in the mode it was taken
-- in even after that mode was switched off; nothing new is ever recorded in a switched-off mode,
-- and nothing at all in a locked one (DL-705). Same function as PR 7 otherwise.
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
  -- Lock the mode row so it cannot be switched off between this check and the commit.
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
  -- Phase 1 rule (review P7-S1): nothing in a switched-off mode. One exception (DL-705): a minus
  -- correction of a Pay Later line, so a Pay Later amount can still be taken off after the Owner
  -- switches Pay Later off.
  if not v_mode.is_active
     and not (v_mode.base_key = 'pay_later' and coalesce(to_jsonb(new) ->> 'kind', '') = 'correction_minus') then
    raise exception 'This payment mode is switched off.' using errcode = '23514';
  end if;
  update public.payment_modes
     set first_used_at = now()
   where tenant_id = new.tenant_id and id = v_mode_id and first_used_at is null;
  return null;
end;
$$;

-- ===========================================================================
-- 3. Pay Later payment lines and their wallet entries (DL-701, DL-702, DL-705, DL-709)
-- ===========================================================================

-- Which wallet movement a payment line must have, by its kind and mode:
--   final in the Pay Later mode                    -> + amount (charge)
--   minus correction of a Pay Later final           -> - amount (correction or cancel reversal)
--   Pay Later settlement (in any other mode)        -> - amount (settlement)
--   minus correction of a settlement                -> + amount (the customer owes it again)
--   plus correction of a settlement                 -> - amount
-- Anything else in the Pay Later mode is refused. Returns null when the line has no wallet side.
create or replace function app.pay_later_expected_movement(p_pay public.payments) returns numeric
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_is_pl    boolean;
  v_orig     public.payments;
  v_orig_pl  boolean;
begin
  select m.base_key = 'pay_later' into v_is_pl from public.payment_modes m
  where m.tenant_id = p_pay.tenant_id and m.id = p_pay.payment_mode_id;
  v_is_pl := coalesce(v_is_pl, false);
  if p_pay.corrects_payment_id is not null then
    select * into v_orig from public.payments o where o.tenant_id = p_pay.tenant_id and o.id = p_pay.corrects_payment_id;
    select m.base_key = 'pay_later' into v_orig_pl from public.payment_modes m
    where m.tenant_id = v_orig.tenant_id and m.id = v_orig.payment_mode_id;
    v_orig_pl := coalesce(v_orig_pl, false);
  end if;

  if p_pay.kind = 'pay_later_settlement' then
    if v_is_pl then
      raise exception 'A Pay Later settlement is paid in another mode.' using errcode = '23514', hint = 'mode_invalid';
    end if;
    return -p_pay.amount;
  end if;
  if p_pay.kind = 'final' and v_is_pl then
    return p_pay.amount;
  end if;
  if p_pay.kind = 'correction_minus' and v_is_pl and v_orig_pl and v_orig.kind = 'final' then
    return -p_pay.amount;
  end if;
  if p_pay.kind in ('correction_plus', 'correction_minus') and v_orig.kind = 'pay_later_settlement' and not v_is_pl then
    return case when p_pay.kind = 'correction_minus' then p_pay.amount else -p_pay.amount end;
  end if;
  -- (A plus correction of a Pay Later final in another mode is money the customer paid on top:
  -- it has no wallet side.)
  if v_is_pl then
    raise exception 'Pay Later is used only for the final payment.' using errcode = '23514', hint = 'pay_later_final_only';
  end if;
  return null;
end;
$$;

-- Refused at once: a payment line in the Pay Later mode that is not a final (or a minus correction
-- of one), and a settlement in the Pay Later mode.
create or replace function app.tg_payments_pay_later_kind() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_move numeric := app.pay_later_expected_movement(new);
begin
  -- A charge needs a known customer: not a walk-in whose number is still pending, whose job can
  -- later move to the customer who owns that number (review B1).
  if new.kind = 'final' and v_move > 0
     and exists (select 1 from public.jobs j where j.tenant_id = new.tenant_id and j.id = new.job_id
                 and (j.is_number_pending or j.customer_id is null)) then
    raise exception 'Pay Later needs the customer''s mobile number first.'
      using errcode = '23514', hint = 'pay_later_number_pending';
  end if;
  return new;
end;
$$;

create trigger payments_pay_later_kind before insert on public.payments
  for each row execute function app.tg_payments_pay_later_kind();

-- Checked when the change is saved (end of the transaction): every Pay Later payment line has
-- exactly its wallet entry, for the customer of its job, moving the balance by the right amount.
-- So a Pay Later amount can never be recorded on a bill without the customer owing it, or the
-- other way round, whatever code writes the rows.
create or replace function app.tg_payments_pay_later_entry() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_expected numeric := app.pay_later_expected_movement(new);
begin
  if v_expected is null then
    return null;
  end if;
  if not exists (select 1 from public.wallet_entries e
                 join public.jobs j on j.tenant_id = new.tenant_id and j.id = new.job_id
                 where e.tenant_id = new.tenant_id and e.payment_id = new.id and e.signed_amount = v_expected
                   and e.customer_id = j.customer_id) then
    raise exception 'A Pay Later payment line must move the customer''s Pay Later balance by the same amount.'
      using errcode = '23514', hint = 'pay_later_entry_missing';
  end if;
  return null;
end;
$$;

create constraint trigger payments_pay_later_entry after insert on public.payments
  deferrable initially deferred
  for each row execute function app.tg_payments_pay_later_entry();

-- ===========================================================================
-- 4. Bills leave out Pay Later settlement lines (DL-703; plan DL-215)
-- ===========================================================================

-- A payment line that belongs to the bill: not a settlement (it pays off the wallet, not a bill,
-- and is only attached to a job of the customer because every payment line names one), nor a
-- correction of a settlement.
create or replace function app.money_is_bill_payment(p_pay public.payments) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select p_pay.kind <> 'pay_later_settlement'
     and not (p_pay.corrects_payment_id is not null
              and exists (select 1 from public.payments o
                          where o.tenant_id = p_pay.tenant_id and o.id = p_pay.corrects_payment_id
                            and o.kind = 'pay_later_settlement'))
$$;

create or replace function app.money_bill_totals(p_tenant_id uuid, p_bill_id uuid,
  out invoice_amount numeric, out delivery_fee_amount numeric, out grand_total_amount numeric,
  out paid_amount numeric, out balance_due_amount numeric, out has_live_job boolean)
language plpgsql stable security definer
set search_path = ''
as $$
begin
  select coalesce(sum(r.amount), 0) into invoice_amount
  from public.invoice_rows r
  join public.jobs j on j.tenant_id = r.tenant_id and j.id = r.job_id
  where r.tenant_id = p_tenant_id and r.bill_id = p_bill_id and j.cancelled_at is null;

  select exists (select 1 from public.jobs j
                 where j.tenant_id = p_tenant_id and coalesce(j.trip_id, j.id) = p_bill_id and j.cancelled_at is null
                   and (j.id = p_bill_id or j.trip_id = p_bill_id))
    into has_live_job;

  select case when has_live_job then coalesce((select f.amount from public.delivery_fees f
                                               where f.tenant_id = p_tenant_id and f.bill_id = p_bill_id
                                               order by f.created_at desc, f.id desc limit 1), 0)
              else 0 end
    into delivery_fee_amount;

  -- Pay Later settlement lines and their corrections pay off the customer's wallet, not this bill.
  select coalesce(sum(p.signed_amount), 0) into paid_amount
  from public.payments p
  where p.tenant_id = p_tenant_id and p.bill_id = p_bill_id
    and p.kind <> 'pay_later_settlement'
    and not exists (select 1 from public.payments o
                    where o.tenant_id = p.tenant_id and o.id = p.corrects_payment_id and o.kind = 'pay_later_settlement');

  grand_total_amount := invoice_amount + delivery_fee_amount;
  balance_due_amount := grand_total_amount - paid_amount;
end;
$$;

-- ===========================================================================
-- 5. The Pay Later balance of a customer: lock, find or make the wallet, oldest unpaid
-- ===========================================================================

-- The active record a customer id stands for (a merged record points at the record it went into).
create or replace function app.pay_later_active_customer(p_tenant_id uuid, p_customer_id uuid) returns uuid
language sql stable security definer
set search_path = ''
as $$
  select case when c.status = 'merged' then c.merged_into_customer_id else c.id end
  from public.customers c where c.tenant_id = p_tenant_id and c.id = p_customer_id
$$;

-- The customer's wallet, locked for the change; made (at zero) when the customer has none yet.
create or replace function app.pay_later_wallet(p_tenant_id uuid, p_customer_id uuid, p_staff_id uuid)
returns public.wallets
language plpgsql security definer
set search_path = ''
as $$
declare
  v_wallet public.wallets;
begin
  select * into v_wallet from public.wallets w
  where w.tenant_id = p_tenant_id and w.customer_id = p_customer_id
  for update;
  if v_wallet.id is null then
    insert into public.wallets (tenant_id, customer_id, created_by)
    values (p_tenant_id, p_customer_id, p_staff_id)
    on conflict (tenant_id, customer_id) do nothing;
    select * into v_wallet from public.wallets w
    where w.tenant_id = p_tenant_id and w.customer_id = p_customer_id
    for update;
  end if;
  return v_wallet;
end;
$$;

-- The limit that applies to a wallet: its own, or the company default.
create or replace function app.pay_later_limit(p_wallet public.wallets) returns numeric
language sql stable security definer
set search_path = ''
as $$
  select coalesce(p_wallet.pay_later_limit_amount,
                  (select ts.pay_later_default_limit_amount from public.tenant_settings ts
                   where ts.tenant_id = p_wallet.tenant_id), 0)::numeric(14, 2)
$$;

-- What the customer still owes, oldest first (section 7.3 "oldest unpaid date"). Paying off,
-- reversals and write-offs settle the oldest amounts first. Works over the customer and every
-- record merged into it (moves between them cancel out). Returns the date and job of the oldest
-- amount still owed, or nothing when nothing is owed.
create or replace function app.pay_later_oldest_unpaid(p_tenant_id uuid, p_customer_id uuid,
  out oldest_at timestamptz, out job_id uuid, out branch_id uuid)
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_family  uuid[] := app.customer_family_ids(p_tenant_id, p_customer_id);
  v_paid    numeric;
  v_running numeric := 0;
  v_row     record;
begin
  select coalesce(sum(e.amount), 0) into v_paid from public.wallet_entries e
  where e.tenant_id = p_tenant_id and e.customer_id = any (v_family) and e.bucket = 'pay_later'
    and e.entry_kind in ('settlement', 'cancel_reversal', 'write_off', 'correction_minus');
  for v_row in
    select e.created_at, coalesce(e.job_id, c.job_id) as job_id, e.branch_id, e.amount
    from public.wallet_entries e
    left join public.wallet_entries c on c.tenant_id = e.tenant_id and c.id = e.corrects_entry_id
    where e.tenant_id = p_tenant_id and e.customer_id = any (v_family) and e.bucket = 'pay_later'
      and e.entry_kind in ('charge', 'correction_plus')
    order by e.created_at, e.id
  loop
    v_running := v_running + v_row.amount;
    if v_running > v_paid then
      oldest_at := v_row.created_at;
      job_id := v_row.job_id;
      branch_id := v_row.branch_id;
      return;
    end if;
  end loop;
end;
$$;

-- ===========================================================================
-- 6. Cancelling a job reverses its Pay Later amount (section 7.2; DL-704)
-- ===========================================================================

-- Whatever route cancels a job (the Cancel button, an approved cancellation, a rejected
-- verification), the part of the bill's Pay Later amount that no live job covers any more is taken
-- back: a minus correction on the Pay Later payment line and a "cancel reversal" in the wallet, in
-- the same save. Only what the customer still owes is reversed; if they already paid some of it
-- off, the rest shows on the bill as paid above the bill, to be refunded in another mode.
create or replace function app.pay_later_reverse_on_cancel(p_job public.jobs) returns void
language plpgsql security definer
set search_path = ''
as $$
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

  for v_pay in
    select p.*, p.amount - coalesce((select sum(c.amount) from public.payments c
                                      where c.tenant_id = p.tenant_id and c.corrects_payment_id = p.id
                                        and c.kind = 'correction_minus'), 0) as left_amount
    from public.payments p
    join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
    where p.tenant_id = p_job.tenant_id and p.bill_id = v_bill and p.kind = 'final' and m.base_key = 'pay_later'
    order by p.created_at desc, p.id desc
  loop
    v_take := least(v_pay.left_amount, v_over, v_wallet.pay_later_balance_amount);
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
$$;

create or replace function app.tg_jobs_pay_later_cancel() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  perform app.pay_later_reverse_on_cancel(new);
  return null;
end;
$$;

create trigger jobs_pay_later_cancel after update of cancelled_at on public.jobs
  for each row when (old.cancelled_at is null and new.cancelled_at is not null)
  execute function app.tg_jobs_pay_later_cancel();

-- ===========================================================================
-- 7. Customer merge: the wallet stays with its record; the balance moves (DL-707)
-- ===========================================================================

-- Wallets are never moved to another customer (step 1 rule), so the merge leaves them on the record
-- they belong to, like money rows, and the merge preview lists them under "stays linked".
create or replace function app.stays_on_merge(p_table regclass) returns boolean
language sql stable
set search_path = ''
as $$ select app.is_append_only(p_table) or p_table = 'public.wallets'::regclass $$;

create or replace function app.customer_reference_columns()
returns table (table_name text, column_name text)
language sql stable
set search_path = ''
as $$
  select rel.relname::text, att.attname::text
  from pg_catalog.pg_constraint con
  join pg_catalog.pg_class rel on rel.oid = con.conrelid
  join pg_catalog.pg_namespace n on n.oid = rel.relnamespace
  cross join lateral unnest(con.conkey, con.confkey) as k(col, ref_col)
  join pg_catalog.pg_attribute att on att.attrelid = con.conrelid and att.attnum = k.col
  join pg_catalog.pg_attribute ref on ref.attrelid = con.confrelid and ref.attnum = k.ref_col
  where con.contype = 'f'
    and con.confrelid = 'public.customers'::regclass
    and con.conrelid <> 'public.customers'::regclass
    and n.nspname = 'public'
    and ref.attname = 'id'
    and not app.stays_on_merge(con.conrelid)
  order by 1, 2
$$;

create or replace function app.customer_append_only_columns()
returns table (table_name text, column_name text)
language sql stable
set search_path = ''
as $$
  select rel.relname::text, att.attname::text
  from pg_catalog.pg_constraint con
  join pg_catalog.pg_class rel on rel.oid = con.conrelid
  join pg_catalog.pg_namespace n on n.oid = rel.relnamespace
  cross join lateral unnest(con.conkey, con.confkey) as k(col, ref_col)
  join pg_catalog.pg_attribute att on att.attrelid = con.conrelid and att.attnum = k.col
  join pg_catalog.pg_attribute ref on ref.attrelid = con.confrelid and ref.attnum = k.ref_col
  where con.contype = 'f'
    and con.confrelid = 'public.customers'::regclass
    and con.conrelid <> 'public.customers'::regclass
    and n.nspname = 'public'
    and ref.attname = 'id'
    and app.stays_on_merge(con.conrelid)
  order by 1, 2
$$;

-- When a record is merged into another, what it owes on Pay Later moves to the kept record: a
-- "moved out" entry on its wallet and a "moved in" entry on the kept record's wallet (made when
-- needed), naming each other. No limit check: the amount is already owed. The kept record keeps its
-- own limit; when it has none and the merged record had one, it takes that limit.
create or replace function app.pay_later_move_on_merge(p_tenant_id uuid, p_from uuid, p_to uuid) returns void
language plpgsql security definer
set search_path = ''
as $$
declare
  v_from   public.wallets;
  v_to     public.wallets;
  v_staff  uuid := app.current_staff_id();
  v_branch uuid;
  v_reason text;
begin
  -- Lock both wallets in a fixed order, so two merges at once cannot deadlock.
  perform 1 from public.wallets w
  where w.tenant_id = p_tenant_id and w.customer_id in (p_from, p_to)
  order by w.id for update;
  select * into v_from from public.wallets w where w.tenant_id = p_tenant_id and w.customer_id = p_from;
  if v_from.id is null then
    return;
  end if;
  v_to := app.pay_later_wallet(p_tenant_id, p_to, coalesce(v_staff, v_from.created_by));
  if v_to.pay_later_limit_amount is null and v_from.pay_later_limit_amount is not null then
    update public.wallets set pay_later_limit_amount = v_from.pay_later_limit_amount where id = v_to.id;
  end if;
  if v_from.pay_later_balance_amount <= 0 then
    return;
  end if;
  select e.branch_id into v_branch from public.wallet_entries e
  where e.tenant_id = p_tenant_id and e.wallet_id = v_from.id
  order by e.created_at desc, e.id desc limit 1;
  v_reason := 'Customer records merged';
  insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, entry_kind, amount, other_wallet_id,
                                     reason, business_date, request_key, created_by)
  values (p_tenant_id, v_branch, v_from.id, p_from, 'transfer_out', v_from.pay_later_balance_amount, v_to.id,
          v_reason, app.money_open_date(p_tenant_id, v_branch), gen_random_uuid(), coalesce(v_staff, v_from.created_by)),
         (p_tenant_id, v_branch, v_to.id, p_to, 'transfer_in', v_from.pay_later_balance_amount, v_from.id,
          v_reason, app.money_open_date(p_tenant_id, v_branch), gen_random_uuid(), coalesce(v_staff, v_from.created_by));
end;
$$;

create or replace function app.tg_customers_pay_later_merge() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  perform app.pay_later_move_on_merge(new.tenant_id, new.id, new.merged_into_customer_id);
  return null;
end;
$$;

create trigger customers_pay_later_merge after update of status on public.customers
  for each row when (old.status = 'active' and new.status = 'merged')
  execute function app.tg_customers_pay_later_merge();

-- ===========================================================================
-- 7b. A job put on Pay Later keeps its customer (review B1)
-- ===========================================================================

-- The charge sits on the customer's account and the commit-time check, corrections and the cancel
-- reversal all follow the job's customer. So while a Pay Later final of the job (or of its trip's
-- bill) still has an amount left, the job's customer cannot change, by any route. Customer merge
-- is the one exception: it moves the balance with transfer entries (DL-707) and marks itself with
-- the transaction setting app.merging_customer.
create or replace function app.tg_jobs_pay_later_customer() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if old.customer_id is null
     or coalesce(current_setting('app.merging_customer', true), '') = old.customer_id::text then
    return new;
  end if;
  if exists (
    select 1 from public.payments p
    join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
    where p.tenant_id = old.tenant_id and (p.job_id = old.id or p.bill_id = coalesce(old.trip_id, old.id))
      and p.kind = 'final' and m.base_key = 'pay_later'
      and p.amount > coalesce((select sum(c.amount) from public.payments c
                               where c.tenant_id = p.tenant_id and c.corrects_payment_id = p.id
                                 and c.kind = 'correction_minus'), 0)) then
    raise exception 'This job is on the customer''s Pay Later account, so its customer cannot change.'
      using errcode = '23514', hint = 'pay_later_job_customer';
  end if;
  return new;
end;
$$;

create trigger jobs_pay_later_customer before update of customer_id on public.jobs
  for each row when (old.customer_id is distinct from new.customer_id)
  execute function app.tg_jobs_pay_later_customer();

-- Customer merge (Phase 1, unchanged except the first line of the body): it marks the merged record
-- so the guard above lets its jobs move with it.
create or replace function public.merge_customers(p_keep_id uuid, p_merge_id uuid, p_reason text) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.check_merge(p_keep_id, p_merge_id, coalesce(p_reason, ''));
  v_staff  uuid := app.current_staff_id();
  v_ref    record;
  v_count  bigint;
  v_moved  jsonb := '{}';
begin
  perform set_config('app.merging_customer', p_merge_id::text, true);
  -- Lock both records in a fixed order, so two merges at once cannot deadlock.
  perform 1 from public.customers c
  where c.tenant_id = v_tenant and c.id in (p_keep_id, p_merge_id)
  order by c.id for update;
  if exists (select 1 from public.customers c
             where c.tenant_id = v_tenant and c.id in (p_keep_id, p_merge_id) and c.status <> 'active') then
    raise exception 'Only active records can be merged.' using errcode = '42501';
  end if;

  -- A flag the kept record already has is closed on the other record (one active flag of a kind).
  update public.customer_flags f
  set removed_at = now(), removed_by = v_staff, remove_reason = 'Merged into another record'
  where f.tenant_id = v_tenant and f.customer_id = p_merge_id and f.removed_at is null
    and exists (select 1 from public.customer_flags k
                where k.tenant_id = v_tenant and k.customer_id = p_keep_id
                  and k.flag_type_id = f.flag_type_id and k.removed_at is null);
  -- The kept record's default address stays the default.
  update public.customer_addresses a set is_default = false
  where a.tenant_id = v_tenant and a.customer_id = p_merge_id and a.is_default;

  for v_ref in select * from app.customer_reference_columns() loop
    execute format('update public.%I set %I = $1 where tenant_id = $2 and %I = $3',
                   v_ref.table_name, v_ref.column_name, v_ref.column_name)
      using p_keep_id, v_tenant, p_merge_id;
    get diagnostics v_count = row_count;
    v_moved := v_moved || jsonb_build_object(v_ref.table_name,
      coalesce((v_moved ->> v_ref.table_name)::bigint, 0) + v_count);
  end loop;

  -- Records merged into the other record earlier now point straight at the kept record.
  update public.customers c set merged_into_customer_id = p_keep_id
  where c.tenant_id = v_tenant and c.merged_into_customer_id = p_merge_id;

  update public.customers k
  set last_job_at = greatest(k.last_job_at, (select m.last_job_at from public.customers m
                                             where m.tenant_id = v_tenant and m.id = p_merge_id))
  where k.tenant_id = v_tenant and k.id = p_keep_id;

  update public.customers c
  set status = 'merged', merged_into_customer_id = p_keep_id, merged_at = now(), merged_by = v_staff
  where c.tenant_id = v_tenant and c.id = p_merge_id;

  perform app.log_activity(v_tenant, 'customers.customer.merged', 'customers', p_merge_id, null,
    jsonb_build_object('customer_id', p_merge_id, 'status', 'active'),
    jsonb_build_object('customer_id', p_merge_id, 'merged_into_customer_id', p_keep_id,
                       'reason', btrim(p_reason), 'moved', v_moved));
  perform set_config('app.merging_customer', '', true);
  return v_moved;
end;
$$;
comment on function public.merge_customers(uuid, uuid, text) is
  'Merges a duplicate into the kept customer ("Merge customers", reason). Cannot be undone. Logged with both ids.';

-- ===========================================================================
-- 8. "Pay Later reminder" message event (section 7.3)
-- ===========================================================================

alter table public.message_templates drop constraint message_templates_when_used_check;
alter table public.message_templates add constraint message_templates_when_used_check
  check (when_used in ('job_received', 'dispatched_tracking', 'completed_rating', 'verification_needed', 'cancelled',
                       'pay_later_reminder', 'custom'));

-- ===========================================================================
-- Rights: all internal.
-- ===========================================================================

revoke execute on function
  app.tg_tenant_settings_pay_later_mode(), app.tg_payment_modes_pay_later_guard(),
  app.pay_later_expected_movement(public.payments), app.tg_payments_pay_later_kind(), app.tg_payments_pay_later_entry(),
  app.money_is_bill_payment(public.payments), app.pay_later_active_customer(uuid, uuid),
  app.pay_later_wallet(uuid, uuid, uuid), app.pay_later_limit(public.wallets),
  app.pay_later_oldest_unpaid(uuid, uuid), app.pay_later_reverse_on_cancel(public.jobs), app.tg_jobs_pay_later_cancel(),
  app.stays_on_merge(regclass), app.pay_later_move_on_merge(uuid, uuid, uuid), app.tg_customers_pay_later_merge(),
  app.tg_jobs_pay_later_customer()
from public, anon, authenticated;
grant execute on all functions in schema app to service_role;
