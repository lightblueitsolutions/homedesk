-- P1 money 1/5: tables for money (Phase 1 section 9, step 8). Tier C (schema, money).
-- See docs/tier-c/p1-m4-money.md (cards TC-P1M4-01 to TC-P1M4-07) and DL-080 to DL-089.
--
-- HomeDesk RECORDS money; it never moves it, never bills, never invoices and never talks to a
-- payment gateway. Everything here is a record of what staff say happened.
--
-- Owned by the money module: invoice_rows, delivery_fees, payments, cash_handover_attempts,
-- cash_handovers, day_closes, cash_limit_overrides (and app.cash_handover_codes).
--
-- Rules carried by the structure:
--   money rows are append-only: the database refuses update, delete and truncate, for everyone,
--   including the database owner and the server key. Mistakes are corrected with new rows
--   (corrections, refunds, reverse handovers) that point at what they correct. The one exception is
--   the invoice NUMBER of an invoice row (Phase 1 section 7.8 lets it be fixed); its amount never;
--   amounts are numeric(14,2), positive; the direction comes from the kind (refund and correction
--   minus take money back), so a negative number can never be typed by mistake;
--   every row carries tenant_id with composite foreign keys (tenant_id, x_id), so a row can never
--   point at another tenant's job, staff member, payment mode or branch;
--   every row carries the branch and the "bill" it belongs to: the trip when the job is part of a
--   trip (several workspaces, one grand total, paid once, Phase 1 section 7.5), otherwise the job;
--   every row carries its business date (the branch's open day in the tenant's time zone): a closed
--   day never receives a new row (Phase 1 section 9.6);
--   every row that saves money carries the one-time key the screen sent, so a double tap or a
--   retried request saves once (Playbook 11.2 item 8);
--   users have no direct write right on any of these tables: every change goes through the reviewed
--   functions behind the server-only door public.money_action (migration 4/5).

-- ---------------------------------------------------------------------------
-- invoice_rows (Phase 1 section 9.2): the client's own invoice numbers and amounts, typed in.
-- kind 'invoice'    : an invoice from the client's billing software (number and amount > 0);
-- kind 'correction' : changes the amount of an earlier invoice row up or down, with a reason;
-- kind 'no_invoice' : "No invoice for this job", with a reason (Phase 1 section 7.6).
-- ---------------------------------------------------------------------------

create table public.invoice_rows (
  id                uuid primary key default gen_random_uuid(),
  tenant_id         uuid not null references public.tenants (id) on delete restrict,
  branch_id         uuid not null,
  job_id            uuid not null,
  -- The trip when the job is part of one, otherwise the job: one grand total per bill.
  bill_id           uuid not null,
  row_kind          text not null check (row_kind in ('invoice', 'correction', 'no_invoice')),
  invoice_number    text check (invoice_number ~ '^[^[:cntrl:]]{1,60}$' and btrim(invoice_number) = invoice_number),
  amount            numeric(14, 2) not null,
  corrects_row_id   uuid,
  reason            text check (char_length(btrim(reason)) between 1 and 300),
  business_date     date not null,
  request_key       uuid not null,
  created_at        timestamptz not null default now(),
  created_by        uuid not null,
  updated_at        timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, corrects_row_id) references public.invoice_rows (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (
    (row_kind = 'invoice' and amount > 0 and invoice_number is not null and corrects_row_id is null)
    or (row_kind = 'correction' and amount <> 0 and corrects_row_id is not null and reason is not null)
    or (row_kind = 'no_invoice' and amount = 0 and invoice_number is null and corrects_row_id is null and reason is not null)
  )
);

create index invoice_rows_job_idx on public.invoice_rows (tenant_id, job_id, created_at);
create index invoice_rows_bill_idx on public.invoice_rows (tenant_id, bill_id);
create index invoice_rows_branch_day_idx on public.invoice_rows (tenant_id, branch_id, business_date);
create index invoice_rows_corrects_idx on public.invoice_rows (tenant_id, corrects_row_id);
create index invoice_rows_created_by_idx on public.invoice_rows (tenant_id, created_by);
-- Global search by invoice number finds the job (Phase 1 section 6.5).
create index invoice_rows_number_idx on public.invoice_rows (tenant_id, lower(invoice_number)) where invoice_number is not null;

comment on table public.invoice_rows is
  'Invoice numbers and amounts typed from the client''s own billing software. Never deleted; amounts are corrected with correction rows.';
comment on column public.invoice_rows.bill_id is
  'The trip of the job when it has one, otherwise the job: invoice rows, delivery fee and payments of one bill share one grand total.';

-- ---------------------------------------------------------------------------
-- delivery_fees (Phase 1 section 9.2): "Customer pays a delivery fee" and its amount, per bill.
-- The latest row of a bill is the fee in force; an earlier one is never changed.
-- ---------------------------------------------------------------------------

create table public.delivery_fees (
  id                  uuid primary key default gen_random_uuid(),
  tenant_id           uuid not null references public.tenants (id) on delete restrict,
  branch_id           uuid not null,
  job_id              uuid not null,
  bill_id             uuid not null,
  is_customer_paying  boolean not null,
  amount              numeric(14, 2) not null check (amount >= 0),
  reason              text check (char_length(btrim(reason)) between 1 and 300),
  business_date       date not null,
  request_key         uuid not null,
  created_at          timestamptz not null default now(),
  created_by          uuid not null,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  -- When the customer does not pay a fee, its amount is zero; when they do, it is above zero.
  check ((is_customer_paying and amount > 0) or (not is_customer_paying and amount = 0))
);

create index delivery_fees_bill_idx on public.delivery_fees (tenant_id, bill_id, created_at desc);
create index delivery_fees_job_idx on public.delivery_fees (tenant_id, job_id);
create index delivery_fees_branch_day_idx on public.delivery_fees (tenant_id, branch_id, business_date);
create index delivery_fees_created_by_idx on public.delivery_fees (tenant_id, created_by);

comment on table public.delivery_fees is
  'Delivery fee the customer pays on top of the invoice amount, per bill. The newest row is in force; rows are never changed.';

-- ---------------------------------------------------------------------------
-- payments (Phase 1 section 9.3): advance, final, refund and corrections.
-- ---------------------------------------------------------------------------

create table public.payments (
  id                              uuid primary key default gen_random_uuid(),
  tenant_id                       uuid not null references public.tenants (id) on delete restrict,
  branch_id                       uuid not null,
  job_id                          uuid not null,
  bill_id                         uuid not null,
  kind                            text not null check (kind in ('advance', 'final', 'refund', 'correction_plus', 'correction_minus')),
  payment_mode_id                 uuid not null,
  -- Copied from the mode when recorded (a used mode's cash-like setting can never change).
  is_cash_like                    boolean not null,
  amount                          numeric(14, 2) not null check (amount > 0),
  -- Money in (+) or back out (-) of the business, from the kind. Never typed.
  signed_amount                   numeric(14, 2) generated always as
                                    (case when kind in ('refund', 'correction_minus') then -amount else amount end) stored,
  reference                       text check (char_length(btrim(reference)) between 1 and 80),
  -- Who has the money: a staff member, or an external driver (no login).
  collected_by_staff_id           uuid,
  collected_by_external_driver_id uuid,
  -- True when taken at the desk (goes straight to the desk's cash); false when taken by the job's
  -- team in the field (stays in the collector's cash in hand until handed over).
  is_desk_collection              boolean not null,
  corrects_payment_id             uuid,
  reason                          text check (char_length(btrim(reason)) between 1 and 300),
  business_date                   date not null,
  request_key                     uuid not null,
  created_at                      timestamptz not null default now(),
  created_by                      uuid not null,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  -- A mode that has payments can never be deleted (payment modes contract, PR 7).
  foreign key (tenant_id, payment_mode_id) references public.payment_modes (tenant_id, id) on delete restrict,
  foreign key (tenant_id, collected_by_staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, collected_by_external_driver_id) references public.external_drivers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, corrects_payment_id) references public.payments (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (num_nonnulls(collected_by_staff_id, collected_by_external_driver_id) = 1),
  check (collected_by_external_driver_id is null or not is_desk_collection),
  check ((kind in ('correction_plus', 'correction_minus')) = (corrects_payment_id is not null)),
  check (kind in ('advance', 'final') or reason is not null)
);

create index payments_bill_idx on public.payments (tenant_id, bill_id);
create index payments_job_idx on public.payments (tenant_id, job_id, created_at);
create index payments_mode_idx on public.payments (tenant_id, payment_mode_id);
create index payments_branch_day_idx on public.payments (tenant_id, branch_id, business_date);
-- Cash in hand: field cash per collector, newest first.
create index payments_cash_staff_idx on public.payments (tenant_id, collected_by_staff_id, created_at desc)
  where is_cash_like and not is_desk_collection;
create index payments_staff_idx on public.payments (tenant_id, collected_by_staff_id);
create index payments_driver_idx on public.payments (tenant_id, collected_by_external_driver_id);
create index payments_corrects_idx on public.payments (tenant_id, corrects_payment_id);
create index payments_created_by_idx on public.payments (tenant_id, created_by);

comment on table public.payments is
  'Payments recorded against a bill. Never changed or deleted: mistakes get a correction or refund line.';
comment on column public.payments.is_desk_collection is
  'Taken at the desk (counts in the desk''s cash) rather than by the job''s team in the field (counts in the collector''s cash in hand).';

-- Every table that records a payment mode marks the mode as used and refuses a locked or
-- switched-off mode (payment modes contract, PR 7, test 70).
create trigger payments_mode_used after insert on public.payments
  for each row execute function app.tg_payment_mode_used('payment_mode_id');

-- ---------------------------------------------------------------------------
-- cash_handover_attempts (Phase 1 section 9.5): a desk starts a handover; it waits for the field
-- person to type the desk's 6-digit code (2 minutes, 5 tries). This is the workflow state only;
-- the money record is the cash_handovers row written when the code is right. Attempts change
-- status but are never deleted. The code itself is kept only as a hash, away from every user
-- (app.cash_handover_codes).
-- ---------------------------------------------------------------------------

create table public.cash_handover_attempts (
  id                  uuid primary key default gen_random_uuid(),
  tenant_id           uuid not null references public.tenants (id) on delete restrict,
  branch_id           uuid not null,
  from_staff_id       uuid not null,
  received_by_staff_id uuid not null,
  expected_amount     numeric(14, 2) not null check (expected_amount > 0),
  counted_amount      numeric(14, 2) not null check (counted_amount > 0),
  status              text not null default 'waiting' check (status in ('waiting', 'confirmed', 'cancelled', 'expired', 'too_many_tries')),
  wrong_tries         integer not null default 0 check (wrong_tries between 0 and 5),
  expires_at          timestamptz not null,
  ended_at            timestamptz,
  handover_id         uuid,
  request_key         uuid not null,
  created_at          timestamptz not null default now(),
  created_by          uuid not null,
  updated_at          timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, from_staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, received_by_staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (from_staff_id <> received_by_staff_id),
  check (counted_amount <= expected_amount),
  check ((status = 'waiting') = (ended_at is null)),
  check ((status = 'confirmed') = (handover_id is not null))
);

-- One waiting attempt per field person at a time.
create unique index cash_handover_attempts_waiting_uq on public.cash_handover_attempts (tenant_id, from_staff_id)
  where status = 'waiting';
create index cash_handover_attempts_from_idx on public.cash_handover_attempts (tenant_id, from_staff_id, created_at desc);
create index cash_handover_attempts_to_idx on public.cash_handover_attempts (tenant_id, received_by_staff_id, created_at desc);
create index cash_handover_attempts_branch_idx on public.cash_handover_attempts (tenant_id, branch_id, created_at desc);
create index cash_handover_attempts_created_by_idx on public.cash_handover_attempts (tenant_id, created_by);

comment on table public.cash_handover_attempts is
  'A handover waiting for the field person to type the desk''s code. Status only; the money record is cash_handovers.';

-- The code of each attempt, as a salted hash. In the app schema: no signed-in user and no API
-- route can read it; only the reviewed handover functions can.
create table app.cash_handover_codes (
  attempt_id  uuid primary key references public.cash_handover_attempts (id) on delete restrict,
  salt        text not null,
  code_hash   text not null,
  created_at  timestamptz not null default now()
);

revoke all on app.cash_handover_codes from public, anon, authenticated, service_role;

comment on table app.cash_handover_codes is
  'Hash of each handover code (6 digits, valid 2 minutes). Readable only by the handover functions.';

-- ---------------------------------------------------------------------------
-- cash_handovers (Phase 1 sections 9.4, 9.5): the money record of cash moving to the desk.
-- kind 'staff'           : field staff to desk, confirmed with the desk's code;
-- kind 'external_driver' : recorded by the desk on behalf of an external driver (no login, no code,
--                          shown as "Driver not verified in app");
-- kind 'reverse'         : a Level 2 user reverses (part of) an earlier handover, with a reason.
-- ---------------------------------------------------------------------------

create table public.cash_handovers (
  id                        uuid primary key default gen_random_uuid(),
  tenant_id                 uuid not null references public.tenants (id) on delete restrict,
  branch_id                 uuid not null,
  kind                      text not null check (kind in ('staff', 'external_driver', 'reverse')),
  from_staff_id             uuid,
  from_external_driver_id   uuid,
  received_by_staff_id      uuid not null,
  amount                    numeric(14, 2) not null check (amount > 0),
  -- Cash in hand when the handover was made (what the desk expected).
  expected_amount           numeric(14, 2) check (expected_amount >= 0),
  attempt_id                uuid,
  reverses_handover_id      uuid,
  reason                    text check (char_length(btrim(reason)) between 1 and 300),
  business_date             date not null,
  request_key               uuid not null,
  created_at                timestamptz not null default now(),
  created_by                uuid not null,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  unique (tenant_id, attempt_id),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, from_staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, from_external_driver_id) references public.external_drivers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, received_by_staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, attempt_id) references public.cash_handover_attempts (tenant_id, id) on delete restrict,
  foreign key (tenant_id, reverses_handover_id) references public.cash_handovers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (num_nonnulls(from_staff_id, from_external_driver_id) = 1),
  check (kind <> 'staff' or (from_staff_id is not null and attempt_id is not null and reverses_handover_id is null)),
  check (kind <> 'external_driver' or (from_external_driver_id is not null and attempt_id is null and reverses_handover_id is null)),
  check (kind <> 'reverse' or (reverses_handover_id is not null and attempt_id is null and reason is not null))
);

create index cash_handovers_from_staff_idx on public.cash_handovers (tenant_id, from_staff_id, created_at desc);
create index cash_handovers_from_driver_idx on public.cash_handovers (tenant_id, from_external_driver_id);
create index cash_handovers_received_by_idx on public.cash_handovers (tenant_id, received_by_staff_id, business_date);
create index cash_handovers_branch_day_idx on public.cash_handovers (tenant_id, branch_id, business_date);
create index cash_handovers_reverses_idx on public.cash_handovers (tenant_id, reverses_handover_id);
create index cash_handovers_created_by_idx on public.cash_handovers (tenant_id, created_by);

comment on table public.cash_handovers is
  'Cash handed from field staff or an external driver to the desk, and reverse entries. Never changed or deleted.';

-- cash_handover_attempts.handover_id has no foreign key on purpose: the link is the other way round
-- (cash_handovers.attempt_id, unique), and a key pointing at cash_handovers would stop its
-- truncate guard from answering first. Only the handover function sets it, in the same transaction.

-- ---------------------------------------------------------------------------
-- day_closes (Phase 1 section 9.6): one close per branch per business day. Once closed, the day
-- stays closed: nothing new is dated to it.
-- ---------------------------------------------------------------------------

create table public.day_closes (
  id                          uuid primary key default gen_random_uuid(),
  tenant_id                   uuid not null references public.tenants (id) on delete restrict,
  branch_id                   uuid not null,
  business_date               date not null,
  expected_desk_cash_amount   numeric(14, 2) not null,
  counted_desk_cash_amount    numeric(14, 2) not null check (counted_desk_cash_amount >= 0),
  difference_amount           numeric(14, 2) generated always as (counted_desk_cash_amount - expected_desk_cash_amount) stored,
  difference_reason           text check (char_length(btrim(difference_reason)) between 1 and 300),
  -- What the closer saw: jobs carried over, pending jobs, field cash not handed over, corrections.
  checklist                   jsonb not null default '{}',
  request_key                 uuid not null,
  created_at                  timestamptz not null default now(),
  created_by                  uuid not null,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  unique (tenant_id, branch_id, business_date),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (counted_desk_cash_amount = expected_desk_cash_amount or difference_reason is not null)
);

create index day_closes_created_by_idx on public.day_closes (tenant_id, created_by);

comment on table public.day_closes is
  'The close of one branch''s business day. A closed day never receives a payment, handover or correction.';

-- ---------------------------------------------------------------------------
-- cash_limit_overrides (Phase 1 section 9.5): a branch manager lets a job go to an external
-- driver whose cash not yet handed over is above the company limit, with a reason.
-- ---------------------------------------------------------------------------

create table public.cash_limit_overrides (
  id                    uuid primary key default gen_random_uuid(),
  tenant_id             uuid not null references public.tenants (id) on delete restrict,
  branch_id             uuid not null,
  job_id                uuid not null,
  external_driver_id    uuid not null,
  pending_amount        numeric(14, 2) not null,
  limit_amount          numeric(14, 2) not null,
  reason                text not null check (char_length(btrim(reason)) between 1 and 300),
  created_at            timestamptz not null default now(),
  created_by            uuid not null,
  unique (tenant_id, id),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, external_driver_id) references public.external_drivers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index cash_limit_overrides_job_idx on public.cash_limit_overrides (tenant_id, job_id, external_driver_id);
create index cash_limit_overrides_driver_idx on public.cash_limit_overrides (tenant_id, external_driver_id);
create index cash_limit_overrides_branch_idx on public.cash_limit_overrides (tenant_id, branch_id);
create index cash_limit_overrides_created_by_idx on public.cash_limit_overrides (tenant_id, created_by);

comment on table public.cash_limit_overrides is
  'A branch manager''s reasoned permission to send a job to an external driver above the pending cash limit.';

-- ---------------------------------------------------------------------------
-- Append-only: refuse update, delete and truncate for everyone (Playbook 10.5 item 2, 11.2 item 5).
-- invoice_rows allows exactly one change: its invoice number, and only from the reviewed function.
-- cash_handover_attempts changes status but is never deleted.
-- ---------------------------------------------------------------------------

create or replace function app.tg_invoice_rows_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op <> 'UPDATE' then
    raise exception 'Money records can never be deleted.' using errcode = '42501';
  end if;
  -- Direct statements (signed-in users, the server key) never change a money row.
  if app.is_direct_api_role() then
    raise exception 'Money records can never be changed. Add a correction instead.' using errcode = '42501';
  end if;
  -- The reviewed function may change the invoice number of an invoice row, and nothing else.
  if old.row_kind <> 'invoice' or new.invoice_number is null
     or new.invoice_number is not distinct from old.invoice_number
     or (to_jsonb(new) - 'invoice_number' - 'updated_at') is distinct from (to_jsonb(old) - 'invoice_number' - 'updated_at') then
    raise exception 'Money records can never be changed. Add a correction instead.' using errcode = '42501';
  end if;
  new.updated_at := now();
  return new;
end;
$$;

create trigger invoice_rows_guard before update or delete on public.invoice_rows
  for each row execute function app.tg_invoice_rows_guard();
create trigger invoice_rows_refuse_truncate before truncate on public.invoice_rows
  for each statement execute function app.tg_refuse_change();

create trigger delivery_fees_refuse_change before update or delete on public.delivery_fees
  for each row execute function app.tg_refuse_change();
create trigger delivery_fees_refuse_truncate before truncate on public.delivery_fees
  for each statement execute function app.tg_refuse_change();
create trigger payments_refuse_change before update or delete on public.payments
  for each row execute function app.tg_refuse_change();
create trigger payments_refuse_truncate before truncate on public.payments
  for each statement execute function app.tg_refuse_change();
create trigger cash_handovers_refuse_change before update or delete on public.cash_handovers
  for each row execute function app.tg_refuse_change();
create trigger cash_handovers_refuse_truncate before truncate on public.cash_handovers
  for each statement execute function app.tg_refuse_change();
create trigger day_closes_refuse_change before update or delete on public.day_closes
  for each row execute function app.tg_refuse_change();
create trigger day_closes_refuse_truncate before truncate on public.day_closes
  for each statement execute function app.tg_refuse_change();
create trigger cash_limit_overrides_refuse_change before update or delete on public.cash_limit_overrides
  for each row execute function app.tg_refuse_change();
create trigger cash_limit_overrides_refuse_truncate before truncate on public.cash_limit_overrides
  for each statement execute function app.tg_refuse_change();

-- Attempts: never deleted; direct statements never change them; the reviewed functions change only
-- the status fields.
create or replace function app.tg_cash_handover_attempts_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op <> 'UPDATE' then
    raise exception 'Handover records can never be deleted.' using errcode = '42501';
  end if;
  if app.is_direct_api_role() then
    raise exception 'Handover records change only through HomeDesk.' using errcode = '42501';
  end if;
  if old.status <> 'waiting'
     or (to_jsonb(new) - 'status' - 'wrong_tries' - 'ended_at' - 'handover_id' - 'updated_at')
        is distinct from (to_jsonb(old) - 'status' - 'wrong_tries' - 'ended_at' - 'handover_id' - 'updated_at') then
    raise exception 'A finished handover attempt cannot change.' using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger cash_handover_attempts_guard before update or delete on public.cash_handover_attempts
  for each row execute function app.tg_cash_handover_attempts_guard();
create trigger cash_handover_attempts_refuse_truncate before truncate on public.cash_handover_attempts
  for each statement execute function app.tg_refuse_change();

-- ---------------------------------------------------------------------------
-- Row defaults and the activity log. Free-text reasons may carry personal details: logged as [hidden].
-- ---------------------------------------------------------------------------

create trigger invoice_rows_row_defaults before insert or update on public.invoice_rows
  for each row execute function app.tg_row_defaults();
create trigger delivery_fees_row_defaults before insert on public.delivery_fees
  for each row execute function app.tg_row_defaults('no_updated_at');
create trigger payments_row_defaults before insert on public.payments
  for each row execute function app.tg_row_defaults('no_updated_at');
create trigger cash_handover_attempts_row_defaults before insert or update on public.cash_handover_attempts
  for each row execute function app.tg_row_defaults();
create trigger cash_handovers_row_defaults before insert on public.cash_handovers
  for each row execute function app.tg_row_defaults('no_updated_at');
create trigger day_closes_row_defaults before insert on public.day_closes
  for each row execute function app.tg_row_defaults('no_updated_at');
create trigger cash_limit_overrides_row_defaults before insert on public.cash_limit_overrides
  for each row execute function app.tg_row_defaults('no_updated_at');

create trigger invoice_rows_activity after insert or update on public.invoice_rows
  for each row execute function app.tg_activity_log('money.invoice_row', 'reason');
create trigger delivery_fees_activity after insert on public.delivery_fees
  for each row execute function app.tg_activity_log('money.delivery_fee', 'reason');
create trigger payments_activity after insert on public.payments
  for each row execute function app.tg_activity_log('money.payment', 'reason');
create trigger cash_handover_attempts_activity after insert or update on public.cash_handover_attempts
  for each row execute function app.tg_activity_log('money.handover_attempt');
create trigger cash_handovers_activity after insert on public.cash_handovers
  for each row execute function app.tg_activity_log('money.handover', 'reason');
create trigger day_closes_activity after insert on public.day_closes
  for each row execute function app.tg_activity_log('money.day_close', 'difference_reason');
create trigger cash_limit_overrides_activity after insert on public.cash_limit_overrides
  for each row execute function app.tg_activity_log('money.cash_limit_override', 'reason');

revoke execute on function app.tg_invoice_rows_guard(), app.tg_cash_handover_attempts_guard() from public, anon;
grant execute on function app.tg_invoice_rows_guard(), app.tg_cash_handover_attempts_guard() to authenticated, service_role;
