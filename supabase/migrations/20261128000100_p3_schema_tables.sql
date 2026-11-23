-- P3 schema 2/5: the Phase 3 tables (Phase 3 section 17). Tier C (schema, money, compliance).
-- Card TC-P3M1-01; decisions DL-900 to DL-919.
--
-- Every tenant table: tenant_id required and pointing at tenants, unique (tenant_id, id), composite
-- foreign keys (tenant_id, x_id) so a row can never point at another tenant's record, every foreign
-- key indexed, an index starting with tenant_id, no cascade delete, money numeric(14,2). Users have
-- no direct write right on any of them (migration 4/5): every change goes through the reviewed
-- actions each later step builds behind its server-only door.
--
-- Which step fills each table (the step thread owns its logic, not its structure, DL-900):
--   2  SMS and credits         : sms_templates (platform list), sms_settings, sms_credit_entries, sms_log, sms_otps
--   3  loyalty points          : loyalty_settings (points part), point_entries
--   4  vouchers, VIP           : vouchers, voucher_codes, voucher_uses, vip_settings
--   5  membership, prepaid     : membership_packages, customer_memberships, membership_entries
--                                (the prepaid balance is a new bucket of the Phase 2 wallet_entries, DL-905)
--   6  referrals               : loyalty_settings (referral part), promoters, referrals
--   7  free delivery, urgent   : free_delivery_entitlements, compensation_settings, compensations
--   9  booking link            : booking_links, booking_requests, appointment_settings, appointment_slots
--   10 complaints              : choice_lists (complaint categories), complaints, complaint_updates, escalation_settings
--   11 field extras            : branch_pincodes, photo_checklist_items
--   12 staff documents         : choice_lists (document types), staff_documents, document_views
--   13 announcements           : announcements, announcement_reads
--   15 offline mode            : offline_conflicts
--   16 retention               : retention_settings
--
-- Columns the later steps need on Phase 1 and 2 tables (jobs: urgent, surcharge, booking and redo
-- sources; customers: VIP; staff: photo; payments: new kinds) are added by the step that uses them,
-- in its own migration, so this pull request changes no Phase 1 or 2 table while other Phase 2 work
-- is still landing (DL-901).

-- ===========================================================================
-- SMS (section 3). The templates are a platform list: in India every SMS text is registered on DLT
-- by Light Blue IT Solutions under its own sender, so a company cannot write its own (DL-902).
-- ===========================================================================

create table public.sms_templates (
  id                 uuid primary key default gen_random_uuid(),
  -- What the message is for. Each later step adds the events it sends.
  event_key          text not null check (event_key in ('otp_points_redeem', 'otp_booking', 'otp_cancel',
                                                         'otp_mobile_change', 'rating_link', 'tracking_link')),
  language           text not null default 'en' check (language in ('en', 'ml')),
  -- The template id DLT gave the registered text. Without it the gateway refuses the message.
  dlt_template_id    text not null check (dlt_template_id ~ '^[0-9]{6,30}$'),
  -- The registered text exactly as on DLT, with {#var#} where a value goes, in order.
  body               text not null check (char_length(body) between 10 and 640 and body ~ '\{#var#\}'),
  is_active          boolean not null default true,
  created_at         timestamptz not null default now(),
  created_by_user_id uuid references public.platform_admins (user_id) on delete restrict,
  updated_at         timestamptz
);

-- One active text per event and language.
create unique index sms_templates_active_uq on public.sms_templates (event_key, language) where is_active;
create index sms_templates_created_by_idx on public.sms_templates (created_by_user_id);

comment on table public.sms_templates is
  'Platform list of DLT-registered SMS texts. Managed by the super admin only; one active text per event and language.';

-- One row per company (made with the company): the credit balance and the SMS switches of section 14.
create table public.sms_settings (
  id                        uuid primary key default gen_random_uuid(),
  tenant_id                 uuid not null references public.tenants (id) on delete restrict,
  -- Always the sum of the company's credit entries (kept by the database, migration 3/5); never typed.
  balance_credits           integer not null default 0 check (balance_credits >= 0),
  -- Size of the newest top-up: the low-credit alert fires at 20% of it, once per top-up.
  last_top_up_credits       integer not null default 0 check (last_top_up_credits >= 0),
  low_alert_sent_at         timestamptz,
  -- Section 14 switches (built in step 14).
  is_rating_link_by_sms     boolean not null default false,
  is_tracking_link_by_sms   boolean not null default false,
  is_mobile_change_otp      boolean not null default true,
  created_at                timestamptz not null default now(),
  created_by                uuid,
  updated_at                timestamptz,
  unique (tenant_id, id),
  unique (tenant_id),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index sms_settings_created_by_idx on public.sms_settings (tenant_id, created_by);

comment on table public.sms_settings is 'SMS credit balance and SMS switches, one row per company.';

-- Every SMS that HomeDesk tried to send. The text is stored with any code hidden.
create table public.sms_log (
  id                   uuid primary key default gen_random_uuid(),
  tenant_id            uuid not null references public.tenants (id) on delete restrict,
  branch_id            uuid,
  template_id          uuid not null references public.sms_templates (id) on delete restrict,
  event_key            text not null,
  to_mobile            text not null check (to_mobile ~ '^[0-9]{10,15}$'),
  -- The text as sent, with a one-time code replaced by dots (codes are never stored readable).
  body_shown           text not null check (char_length(body_shown) between 1 and 1000),
  segments             smallint not null check (segments between 1 and 10),
  -- Credits taken: 1 per segment (assumption 03-1).
  credits              integer not null check (credits between 1 and 10),
  status               text not null default 'queued' check (status in ('queued', 'sent', 'failed')),
  provider             text check (char_length(provider) between 1 and 40),
  provider_message_id  text check (char_length(provider_message_id) between 1 and 200),
  failure_code         text check (failure_code ~ '^[a-z_]{1,60}$'),
  job_id               uuid,
  customer_id          uuid,
  request_key          uuid not null,
  sent_at              timestamptz,
  created_at           timestamptz not null default now(),
  created_by           uuid,
  updated_at           timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((status = 'sent') = (sent_at is not null)),
  check (status <> 'failed' or failure_code is not null)
);

create index sms_log_tenant_created_idx on public.sms_log (tenant_id, created_at desc);
create index sms_log_template_idx on public.sms_log (template_id);
create index sms_log_branch_idx on public.sms_log (tenant_id, branch_id);
create index sms_log_job_idx on public.sms_log (tenant_id, job_id);
create index sms_log_customer_idx on public.sms_log (tenant_id, customer_id);
create index sms_log_created_by_idx on public.sms_log (tenant_id, created_by);
-- Abuse limit: codes sent to one number in the last hour.
create index sms_log_mobile_idx on public.sms_log (tenant_id, to_mobile, created_at desc);

comment on table public.sms_log is 'Every SMS HomeDesk tried to send, with its credits. Codes are never stored readable.';

-- The credit ledger (section 3.2). Never changed or deleted.
--   top_up            : the super admin adds credits, with a note
--   used              : one SMS took credits (one per segment)
--   returned          : the gateway refused that SMS, so its credits come back
--   correction_plus / correction_minus : the super admin fixes a mistake, with a note
create table public.sms_credit_entries (
  id                  uuid primary key default gen_random_uuid(),
  tenant_id           uuid not null references public.tenants (id) on delete restrict,
  entry_kind          text not null check (entry_kind in ('top_up', 'used', 'returned', 'correction_plus', 'correction_minus')),
  credits             integer not null check (credits between 1 and 10000000),
  signed_credits      integer generated always as
                        (case when entry_kind in ('top_up', 'returned', 'correction_plus') then credits else -credits end) stored,
  sms_log_id          uuid,
  corrects_entry_id   uuid,
  note                text check (char_length(btrim(note)) between 1 and 300),
  -- The super admin who added or corrected credits (Phase 3: super admin only).
  platform_user_id    uuid references public.platform_admins (user_id) on delete restrict,
  request_key         uuid not null,
  created_at          timestamptz not null default now(),
  created_by          uuid,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, sms_log_id) references public.sms_log (tenant_id, id) on delete restrict,
  foreign key (tenant_id, corrects_entry_id) references public.sms_credit_entries (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((entry_kind in ('used', 'returned')) = (sms_log_id is not null)),
  check ((entry_kind in ('top_up', 'correction_plus', 'correction_minus')) = (platform_user_id is not null)),
  check ((entry_kind in ('top_up', 'correction_plus', 'correction_minus')) = (note is not null)),
  check ((entry_kind in ('correction_plus', 'correction_minus')) = (corrects_entry_id is not null))
);

create index sms_credit_entries_tenant_idx on public.sms_credit_entries (tenant_id, created_at desc);
create index sms_credit_entries_log_idx on public.sms_credit_entries (tenant_id, sms_log_id);
create index sms_credit_entries_corrects_idx on public.sms_credit_entries (tenant_id, corrects_entry_id);
create index sms_credit_entries_platform_user_idx on public.sms_credit_entries (platform_user_id);
create index sms_credit_entries_created_by_idx on public.sms_credit_entries (tenant_id, created_by);
-- One "used" and at most one "returned" per SMS.
create unique index sms_credit_entries_one_use_uq on public.sms_credit_entries (tenant_id, sms_log_id, entry_kind)
  where entry_kind in ('used', 'returned');

comment on table public.sms_credit_entries is 'SMS credit ledger per company. Append-only; the balance is their sum.';

-- One-time codes sent by SMS (points redeem, booking link sign-in, cancel and mobile change). Only a
-- one-way hash of the code is kept (DL-907).
create table public.sms_otps (
  id             uuid primary key default gen_random_uuid(),
  tenant_id      uuid not null references public.tenants (id) on delete restrict,
  purpose        text not null check (purpose in ('points_redeem', 'booking', 'cancel', 'mobile_change')),
  mobile         text not null check (mobile ~ '^[0-9]{10,15}$'),
  code_hash      text not null,
  expires_at     timestamptz not null,
  tries          smallint not null default 0 check (tries between 0 and 5),
  -- Checked right by the server's own call (public.sms_otp_verify), then used once by the step's
  -- door (app.sms_otp_consume): review B1 of PR 57.
  verified_at    timestamptz,
  consumed_at    timestamptz,
  -- What the code is for: a job, a customer, or a booking-link visit.
  job_id         uuid,
  customer_id    uuid,
  sms_log_id     uuid,
  request_key    uuid not null,
  created_at     timestamptz not null default now(),
  created_by     uuid,
  updated_at     timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, sms_log_id) references public.sms_log (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (expires_at > created_at),
  check (consumed_at is null or verified_at is not null)
);

create index sms_otps_mobile_idx on public.sms_otps (tenant_id, mobile, purpose, created_at desc);
create index sms_otps_job_idx on public.sms_otps (tenant_id, job_id);
create index sms_otps_customer_idx on public.sms_otps (tenant_id, customer_id);
create index sms_otps_log_idx on public.sms_otps (tenant_id, sms_log_id);
create index sms_otps_created_by_idx on public.sms_otps (tenant_id, created_by);

comment on table public.sms_otps is 'One-time codes sent by SMS. Only a hash of the code is kept; 5 tries; short validity.';

-- ===========================================================================
-- Loyalty points (section 4) and referral settings (section 7). One row per company.
-- ===========================================================================

create table public.loyalty_settings (
  id                          uuid primary key default gen_random_uuid(),
  tenant_id                   uuid not null references public.tenants (id) on delete restrict,
  is_loyalty_on               boolean not null default false,
  -- Points earned as a percentage of recorded sales (assumption 03-2). 1 point = 1 unit of currency.
  earn_percent                numeric(5, 2) not null default 1 check (earn_percent >= 0 and earn_percent <= 100),
  -- "Earn on workspaces: all on": the workspaces switched OFF (a new workspace earns by default).
  no_earn_workspace_ids       uuid[] not null default '{}',
  is_earn_on_pay_later        boolean not null default true,
  -- Null = points never expire; otherwise months (assumption 03-2).
  expiry_months               smallint default 12 check (expiry_months between 1 and 120),
  is_voucher_with_points      boolean not null default false,
  min_redeem_points           numeric(14, 2) not null default 0 check (min_redeem_points >= 0),
  -- Referrals (section 7).
  is_referrals_on             boolean not null default false,
  referrer_reward_points      numeric(14, 2) not null default 100 check (referrer_reward_points >= 0),
  new_customer_reward         text not null default 'none' check (new_customer_reward in ('none', 'points', 'voucher')),
  new_customer_reward_points  numeric(14, 2) check (new_customer_reward_points > 0),
  new_customer_voucher_id     uuid,
  promoter_pay_amount         numeric(14, 2) check (promoter_pay_amount >= 0),
  created_at                  timestamptz not null default now(),
  created_by                  uuid,
  updated_at                  timestamptz,
  unique (tenant_id, id),
  unique (tenant_id),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (new_customer_reward <> 'points' or new_customer_reward_points is not null),
  check (new_customer_reward <> 'voucher' or new_customer_voucher_id is not null)
);

create index loyalty_settings_created_by_idx on public.loyalty_settings (tenant_id, created_by);

comment on table public.loyalty_settings is 'Loyalty points and referral settings, one row per company.';

-- Every points movement (section 4.2). Never changed or deleted.
--   Batches (positive): earn (at Completed), advance (an advance turned into points; never expires),
--     referral, compensation, correction_plus
--   Movements (negative, each pointing at the batch it takes from): redeem, expire, reverse,
--     correction_minus
create table public.point_entries (
  id                  uuid primary key default gen_random_uuid(),
  tenant_id           uuid not null references public.tenants (id) on delete restrict,
  branch_id           uuid not null,
  customer_id         uuid not null,
  entry_kind          text not null check (entry_kind in ('earn', 'advance', 'referral', 'compensation', 'correction_plus',
                                                          'redeem', 'expire', 'reverse', 'correction_minus')),
  points              numeric(14, 2) not null check (points > 0),
  signed_points       numeric(14, 2) generated always as
                        (case when entry_kind in ('earn', 'advance', 'referral', 'compensation', 'correction_plus')
                              then points else -points end) stored,
  -- A batch's expiry day (null: never expires). Movements have none.
  expires_on          date,
  batch_id            uuid,
  job_id              uuid,
  payment_id          uuid,
  reason              text check (char_length(btrim(reason)) between 1 and 300),
  business_date       date not null,
  request_key         uuid not null,
  created_at          timestamptz not null default now(),
  created_by          uuid,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, batch_id) references public.point_entries (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, payment_id) references public.payments (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  -- Batches stand alone; every movement takes from one batch.
  check ((entry_kind in ('earn', 'advance', 'referral', 'compensation', 'correction_plus')) = (batch_id is null)),
  check (expires_on is null or batch_id is null),
  check (entry_kind <> 'advance' or expires_on is null),
  check (entry_kind not in ('earn', 'reverse') or job_id is not null),
  check (entry_kind <> 'redeem' or payment_id is not null),
  check (entry_kind not in ('correction_plus', 'correction_minus') or reason is not null)
);

create index point_entries_customer_idx on public.point_entries (tenant_id, customer_id, created_at);
-- Spending takes the batch with the nearest expiry first.
create index point_entries_batches_idx on public.point_entries (tenant_id, customer_id, expires_on) where batch_id is null;
create index point_entries_batch_idx on public.point_entries (tenant_id, batch_id);
create index point_entries_branch_idx on public.point_entries (tenant_id, branch_id);
create index point_entries_job_idx on public.point_entries (tenant_id, job_id);
create index point_entries_payment_idx on public.point_entries (tenant_id, payment_id);
create index point_entries_created_by_idx on public.point_entries (tenant_id, created_by);

comment on table public.point_entries is 'Loyalty points batches and movements. Append-only; never edited or deleted by any role.';

-- ===========================================================================
-- Vouchers, coupons, flash sales and VIP (section 5).
-- ===========================================================================

create table public.vouchers (
  id                     uuid primary key default gen_random_uuid(),
  tenant_id              uuid not null references public.tenants (id) on delete restrict,
  name                   text not null check (char_length(btrim(name)) between 1 and 120),
  kind                   text not null default 'flat_off' check (kind in ('percent_off', 'flat_off', 'free_delivery')),
  value_amount           numeric(14, 2) check (value_amount > 0),
  max_discount_amount    numeric(14, 2) check (max_discount_amount > 0),
  min_invoice_amount     numeric(14, 2) not null default 0 check (min_invoice_amount >= 0),
  -- Toggle lists: the ids switched ON. Checked against the company's own records (migration 3/5).
  workspace_ids          uuid[] not null,
  branch_ids             uuid[] not null,
  audience               text not null default 'everyone' check (audience in ('everyone', 'vip', 'new_customers', 'named')),
  named_customer_ids     uuid[] not null default '{}',
  how_applied            text not null default 'staff_picks' check (how_applied in ('code', 'staff_picks', 'automatic')),
  -- A typed code (one shared code). Coupons (single-use generated codes) live in voucher_codes.
  code                   text check (code ~ '^[A-Z0-9-]{3,30}$'),
  is_coupon              boolean not null default false,
  valid_from             timestamptz not null,
  valid_to               timestamptz not null,
  -- Flash sale: weekdays (1 Monday to 7 Sunday) and hours. Null: all days, all hours.
  weekdays               smallint[],
  time_from              time,
  time_to                time,
  budget_amount          numeric(14, 2) check (budget_amount > 0),
  uses_limit             integer check (uses_limit > 0),
  per_customer_limit     integer default 1 check (per_customer_limit > 0),
  -- Roles that may apply it (default Owner and Branch Manager, filled by step 4).
  apply_role_ids         uuid[] not null default '{}',
  is_active              boolean not null default true,
  created_at             timestamptz not null default now(),
  created_by             uuid,
  updated_at             timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (valid_to > valid_from),
  check ((kind = 'free_delivery') = (value_amount is null)),
  check (kind = 'percent_off' or max_discount_amount is null),
  check (kind <> 'percent_off' or value_amount <= 100),
  check ((how_applied = 'code' and not is_coupon) = (code is not null)),
  check (not is_coupon or how_applied = 'code'),
  check ((time_from is null) = (time_to is null) and (time_from is null or time_from < time_to)),
  check (weekdays is null or (weekdays <@ array[1, 2, 3, 4, 5, 6, 7]::smallint[] and cardinality(weekdays) between 1 and 7)),
  check (audience = 'named' or named_customer_ids = '{}')
);

-- A typed code is unique in the company while the voucher is active.
create unique index vouchers_code_uq on public.vouchers (tenant_id, code) where code is not null and is_active;
create index vouchers_active_idx on public.vouchers (tenant_id, is_active, valid_to);
create index vouchers_created_by_idx on public.vouchers (tenant_id, created_by);

comment on table public.vouchers is
  'Vouchers, coupons and flash sales. HomeDesk checks and records the discount; it is given in the billing software (assumption 03-5).';

-- The loyalty settings' "new customer gets a voucher" points at a voucher of the same company.
alter table public.loyalty_settings
  add foreign key (tenant_id, new_customer_voucher_id) references public.vouchers (tenant_id, id) on delete restrict;
create index loyalty_settings_voucher_idx on public.loyalty_settings (tenant_id, new_customer_voucher_id);

-- Coupon codes: generated single-use codes of a coupon voucher (downloadable list).
create table public.voucher_codes (
  id           uuid primary key default gen_random_uuid(),
  tenant_id    uuid not null references public.tenants (id) on delete restrict,
  voucher_id   uuid not null,
  code         text not null check (code ~ '^[A-Z0-9-]{6,30}$'),
  used_at      timestamptz,
  created_at   timestamptz not null default now(),
  created_by   uuid,
  updated_at   timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, code),
  foreign key (tenant_id, voucher_id) references public.vouchers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index voucher_codes_voucher_idx on public.voucher_codes (tenant_id, voucher_id);
create index voucher_codes_created_by_idx on public.voucher_codes (tenant_id, created_by);

comment on table public.voucher_codes is 'Single-use coupon codes. A used code stays used.';

-- Each use of a voucher on a job, and its release when the job is cancelled. Never changed or deleted:
-- a release is a new row pointing at the use.
create table public.voucher_uses (
  id                 uuid primary key default gen_random_uuid(),
  tenant_id          uuid not null references public.tenants (id) on delete restrict,
  branch_id          uuid not null,
  voucher_id         uuid not null,
  voucher_code_id    uuid,
  job_id             uuid not null,
  customer_id        uuid not null,
  entry_kind         text not null check (entry_kind in ('use', 'release')),
  -- The discount given (in the billing software); counts against the budget.
  discount_amount    numeric(14, 2) not null check (discount_amount >= 0),
  releases_use_id    uuid,
  reason             text check (char_length(btrim(reason)) between 1 and 300),
  request_key        uuid not null,
  created_at         timestamptz not null default now(),
  created_by         uuid,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, voucher_id) references public.vouchers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, voucher_code_id) references public.voucher_codes (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, releases_use_id) references public.voucher_uses (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((entry_kind = 'release') = (releases_use_id is not null))
);

create index voucher_uses_voucher_idx on public.voucher_uses (tenant_id, voucher_id, created_at);
create index voucher_uses_customer_idx on public.voucher_uses (tenant_id, voucher_id, customer_id);
create index voucher_uses_code_idx on public.voucher_uses (tenant_id, voucher_code_id);
create index voucher_uses_job_idx on public.voucher_uses (tenant_id, job_id);
create index voucher_uses_customer_only_idx on public.voucher_uses (tenant_id, customer_id);
create index voucher_uses_branch_idx on public.voucher_uses (tenant_id, branch_id);
create index voucher_uses_created_by_idx on public.voucher_uses (tenant_id, created_by);
-- A use is released at most once.
create unique index voucher_uses_release_uq on public.voucher_uses (tenant_id, releases_use_id) where releases_use_id is not null;
create index voucher_uses_releases_idx on public.voucher_uses (tenant_id, releases_use_id);

comment on table public.voucher_uses is 'Voucher uses and releases. Append-only.';

create table public.vip_settings (
  id                       uuid primary key default gen_random_uuid(),
  tenant_id                uuid not null references public.tenants (id) on delete restrict,
  -- Auto-VIP when recorded sales in the last 12 months exceed this. Null: VIP is set by hand only.
  auto_vip_sales_amount    numeric(14, 2) check (auto_vip_sales_amount > 0),
  created_at               timestamptz not null default now(),
  created_by               uuid,
  updated_at               timestamptz,
  unique (tenant_id, id),
  unique (tenant_id),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index vip_settings_created_by_idx on public.vip_settings (tenant_id, created_by);

comment on table public.vip_settings is 'VIP rule, one row per company.';

-- ===========================================================================
-- Membership packages (section 6). The prepaid balance is a bucket of the Phase 2 wallet (step 5).
-- ===========================================================================

create table public.membership_packages (
  id                    uuid primary key default gen_random_uuid(),
  tenant_id             uuid not null references public.tenants (id) on delete restrict,
  name                  text not null check (char_length(btrim(name)) between 1 and 120),
  kind                  text not null default 'visit_bundle' check (kind in ('visit_bundle', 'prepaid_balance', 'both')),
  visit_workspace_ids   uuid[] not null default '{}',
  visits                integer check (visits between 1 and 1000),
  prepaid_amount        numeric(14, 2) check (prepaid_amount > 0),
  price_amount          numeric(14, 2) not null check (price_amount >= 0),
  valid_days            integer not null default 365 check (valid_days between 1 and 3650),
  is_active             boolean not null default true,
  created_at            timestamptz not null default now(),
  created_by            uuid,
  updated_at            timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((kind in ('visit_bundle', 'both')) = (visits is not null)),
  check ((kind in ('visit_bundle', 'both')) = (cardinality(visit_workspace_ids) > 0)),
  check ((kind in ('prepaid_balance', 'both')) = (prepaid_amount is not null))
);

create index membership_packages_active_idx on public.membership_packages (tenant_id, is_active);
create index membership_packages_created_by_idx on public.membership_packages (tenant_id, created_by);

comment on table public.membership_packages is 'Membership packages a company sells: a visit bundle, a prepaid balance or both.';

-- A package sold to a customer: a job-free sale (section 6.2) with a copy of the package terms.
create table public.customer_memberships (
  id                    uuid primary key default gen_random_uuid(),
  tenant_id             uuid not null references public.tenants (id) on delete restrict,
  branch_id             uuid not null,
  customer_id           uuid not null,
  package_id            uuid not null,
  visit_workspace_ids   uuid[] not null default '{}',
  visits                integer check (visits between 1 and 1000),
  prepaid_amount        numeric(14, 2) check (prepaid_amount > 0),
  price_amount          numeric(14, 2) not null check (price_amount >= 0),
  starts_on             date not null,
  ends_on               date not null,
  request_key           uuid not null,
  created_at            timestamptz not null default now(),
  created_by            uuid,
  updated_at            timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, package_id) references public.membership_packages (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (ends_on >= starts_on)
);

create index customer_memberships_customer_idx on public.customer_memberships (tenant_id, customer_id, ends_on);
create index customer_memberships_package_idx on public.customer_memberships (tenant_id, package_id);
create index customer_memberships_branch_idx on public.customer_memberships (tenant_id, branch_id);
create index customer_memberships_created_by_idx on public.customer_memberships (tenant_id, created_by);

comment on table public.customer_memberships is 'Membership packages sold to customers. The end date moves only by an Owner extension entry.';

-- Membership movements (DL-904): visits used and given back, expiry, and the Owner's extensions.
-- Never changed or deleted.
create table public.membership_entries (
  id                uuid primary key default gen_random_uuid(),
  tenant_id         uuid not null references public.tenants (id) on delete restrict,
  branch_id         uuid not null,
  membership_id     uuid not null,
  entry_kind        text not null check (entry_kind in ('visit_used', 'visit_returned', 'expired', 'extended')),
  visits            integer check (visits between 1 and 1000),
  job_id            uuid,
  new_ends_on       date,
  reason            text check (char_length(btrim(reason)) between 1 and 300),
  request_key       uuid not null,
  created_at        timestamptz not null default now(),
  created_by        uuid,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, membership_id) references public.customer_memberships (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((entry_kind in ('visit_used', 'visit_returned')) = (job_id is not null and visits is not null)),
  check ((entry_kind = 'extended') = (new_ends_on is not null and reason is not null))
);

create index membership_entries_membership_idx on public.membership_entries (tenant_id, membership_id, created_at);
create index membership_entries_branch_idx on public.membership_entries (tenant_id, branch_id);
create index membership_entries_job_idx on public.membership_entries (tenant_id, job_id);
create index membership_entries_created_by_idx on public.membership_entries (tenant_id, created_by);

comment on table public.membership_entries is 'Membership visits used and returned, expiry and extensions. Append-only.';

-- ===========================================================================
-- Referrals and promoters (section 7).
-- ===========================================================================

-- Promoters: staff or outside people paid per new customer they bring.
create table public.promoters (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references public.tenants (id) on delete restrict,
  staff_id      uuid,
  name          text check (char_length(btrim(name)) between 1 and 120),
  mobile        text check (mobile ~ '^[0-9]{6,15}$'),
  is_active     boolean not null default true,
  created_at    timestamptz not null default now(),
  created_by    uuid,
  updated_at    timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  -- A staff promoter takes name and phone from their profile; an outside one needs both.
  check ((staff_id is null) = (name is not null and mobile is not null))
);

create unique index promoters_staff_uq on public.promoters (tenant_id, staff_id) where staff_id is not null;
create unique index promoters_mobile_uq on public.promoters (tenant_id, mobile) where mobile is not null;
create index promoters_created_by_idx on public.promoters (tenant_id, created_by);

comment on table public.promoters is 'Promoters (staff or outside people) paid through the incentive engine for new customers.';

-- "Referred by" at first entry: a customer or a promoter, once per new customer.
create table public.referrals (
  id                      uuid primary key default gen_random_uuid(),
  tenant_id               uuid not null references public.tenants (id) on delete restrict,
  branch_id               uuid not null,
  new_customer_id         uuid not null,
  referrer_customer_id    uuid,
  promoter_id             uuid,
  first_job_id            uuid not null,
  status                  text not null default 'waiting' check (status in ('waiting', 'rewarded', 'cancelled')),
  rewarded_at             timestamptz,
  created_at              timestamptz not null default now(),
  created_by              uuid,
  updated_at              timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, new_customer_id),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, new_customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, referrer_customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, promoter_id) references public.promoters (tenant_id, id) on delete restrict,
  foreign key (tenant_id, first_job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((referrer_customer_id is null) <> (promoter_id is null)),
  check (referrer_customer_id is distinct from new_customer_id),
  check ((status = 'rewarded') = (rewarded_at is not null))
);

create index referrals_referrer_idx on public.referrals (tenant_id, referrer_customer_id);
create index referrals_promoter_idx on public.referrals (tenant_id, promoter_id);
create index referrals_first_job_idx on public.referrals (tenant_id, first_job_id);
create index referrals_branch_idx on public.referrals (tenant_id, branch_id);
create index referrals_created_by_idx on public.referrals (tenant_id, created_by);

comment on table public.referrals is 'Who referred each new customer. Rewards are paid once, when their first job is Completed.';

-- ===========================================================================
-- Free delivery, urgent surcharge, late-delivery compensation (section 8).
-- ===========================================================================

create table public.free_delivery_entitlements (
  id               uuid primary key default gen_random_uuid(),
  tenant_id        uuid not null references public.tenants (id) on delete restrict,
  customer_id      uuid not null,
  workspace_ids    uuid[] not null check (cardinality(workspace_ids) > 0),
  -- Null: no end date.
  ends_at          timestamptz,
  reason           text not null check (char_length(btrim(reason)) between 1 and 300),
  removed_at       timestamptz,
  removed_by       uuid,
  removed_reason   text check (char_length(btrim(removed_reason)) between 1 and 300),
  ending_alert_at  timestamptz,
  created_at       timestamptz not null default now(),
  created_by       uuid,
  updated_at       timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, removed_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((removed_at is null) = (removed_by is null) and (removed_at is null) = (removed_reason is null))
);

create index free_delivery_customer_idx on public.free_delivery_entitlements (tenant_id, customer_id) where removed_at is null;
create index free_delivery_customer_all_idx on public.free_delivery_entitlements (tenant_id, customer_id);
create index free_delivery_removed_by_idx on public.free_delivery_entitlements (tenant_id, removed_by);
create index free_delivery_created_by_idx on public.free_delivery_entitlements (tenant_id, created_by);

comment on table public.free_delivery_entitlements is 'Free delivery given to a customer for some workspaces, with or without an end date.';

-- Per workspace: the late-delivery promise and compensation (section 8.3) and the urgent surcharge
-- amount (section 8.2, "Money in workspace settings"), DL-906.
create table public.compensation_settings (
  id                        uuid primary key default gen_random_uuid(),
  tenant_id                 uuid not null references public.tenants (id) on delete restrict,
  workspace_id              uuid not null,
  promised_minutes          integer not null default 120 check (promised_minutes between 5 and 10080),
  compensation_kind         text not null default 'none' check (compensation_kind in ('none', 'points', 'voucher')),
  compensation_points       numeric(14, 2) check (compensation_points > 0),
  compensation_voucher_id   uuid,
  needs_approval            boolean not null default true,
  urgent_surcharge_amount   numeric(14, 2) not null default 0 check (urgent_surcharge_amount >= 0),
  created_at                timestamptz not null default now(),
  created_by                uuid,
  updated_at                timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, workspace_id),
  foreign key (tenant_id, workspace_id) references public.workspaces (tenant_id, id) on delete restrict,
  foreign key (tenant_id, compensation_voucher_id) references public.vouchers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((compensation_kind = 'points') = (compensation_points is not null)),
  check ((compensation_kind = 'voucher') = (compensation_voucher_id is not null))
);

create index compensation_settings_voucher_idx on public.compensation_settings (tenant_id, compensation_voucher_id);
create index compensation_settings_created_by_idx on public.compensation_settings (tenant_id, created_by);

comment on table public.compensation_settings is 'Per workspace: promised delivery time, late compensation and urgent surcharge.';

-- A suggested compensation for a late job, and what happened to it.
create table public.compensations (
  id                 uuid primary key default gen_random_uuid(),
  tenant_id          uuid not null references public.tenants (id) on delete restrict,
  branch_id          uuid not null,
  job_id             uuid not null,
  customer_id        uuid not null,
  kind               text not null check (kind in ('points', 'voucher')),
  points             numeric(14, 2) check (points > 0),
  voucher_id         uuid,
  late_minutes       integer not null check (late_minutes > 0),
  status             text not null default 'suggested' check (status in ('suggested', 'approved', 'given', 'declined')),
  decided_by         uuid,
  decided_at         timestamptz,
  decline_reason     text check (char_length(btrim(decline_reason)) between 1 and 300),
  point_entry_id     uuid,
  created_at         timestamptz not null default now(),
  created_by         uuid,
  updated_at         timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, job_id),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, voucher_id) references public.vouchers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, decided_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, point_entry_id) references public.point_entries (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((kind = 'points') = (points is not null)),
  check ((kind = 'voucher') = (voucher_id is not null)),
  check ((status = 'suggested') = (decided_at is null)),
  check (status <> 'declined' or decline_reason is not null)
);

create index compensations_branch_status_idx on public.compensations (tenant_id, branch_id, status);
create index compensations_customer_idx on public.compensations (tenant_id, customer_id);
create index compensations_voucher_idx on public.compensations (tenant_id, voucher_id);
create index compensations_decided_by_idx on public.compensations (tenant_id, decided_by);
create index compensations_point_entry_idx on public.compensations (tenant_id, point_entry_id);
create index compensations_created_by_idx on public.compensations (tenant_id, created_by);

comment on table public.compensations is 'Late-delivery compensation per job: suggested, approved by a manager if needed, given or declined.';

-- ===========================================================================
-- Booking link and Appointments add-on (section 9).
-- ===========================================================================

-- One public "request a job" link per branch. The link code is random and can be changed.
create table public.booking_links (
  id                  uuid primary key default gen_random_uuid(),
  tenant_id           uuid not null references public.tenants (id) on delete restrict,
  branch_id           uuid not null,
  link_code           text not null check (link_code ~ '^[A-Za-z0-9_-]{16,64}$'),
  is_on               boolean not null default false,
  workspace_ids       uuid[] not null default '{}',
  booking_ahead_days  smallint not null default 14 check (booking_ahead_days between 0 and 90),
  daily_limit_per_mobile smallint not null default 3 check (daily_limit_per_mobile between 1 and 20),
  created_at          timestamptz not null default now(),
  created_by          uuid,
  updated_at          timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, branch_id),
  unique (link_code),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index booking_links_created_by_idx on public.booking_links (tenant_id, created_by);

comment on table public.booking_links is 'Public "request a job" link per branch (section 9.1).';

-- A request sent through the booking link. The job is made at once with stage New, source Booking link.
create table public.booking_requests (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references public.tenants (id) on delete restrict,
  branch_id       uuid not null,
  booking_link_id uuid not null,
  workspace_id    uuid not null,
  mobile          text not null check (mobile ~ '^[0-9]{10,15}$'),
  customer_id     uuid,
  job_id          uuid,
  otp_id          uuid,
  requested_on    date not null,
  slot_starts_at  timestamptz,
  pin_code        text check (pin_code ~ '^[0-9A-Za-z -]{3,10}$'),
  status          text not null default 'submitted' check (status in ('submitted', 'job_created', 'refused')),
  refused_reason  text check (refused_reason ~ '^[a-z_]{1,60}$'),
  ip_address      inet,
  request_key     uuid not null,
  created_at      timestamptz not null default now(),
  created_by      uuid,
  updated_at      timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, booking_link_id) references public.booking_links (tenant_id, id) on delete restrict,
  foreign key (tenant_id, workspace_id) references public.workspaces (tenant_id, id) on delete restrict,
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, otp_id) references public.sms_otps (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((status = 'job_created') = (job_id is not null)),
  check ((status = 'refused') = (refused_reason is not null))
);

-- Abuse limit: requests per mobile per day (assumption 03-9).
create index booking_requests_mobile_idx on public.booking_requests (tenant_id, mobile, created_at desc);
create index booking_requests_branch_idx on public.booking_requests (tenant_id, branch_id, created_at desc);
create index booking_requests_link_idx on public.booking_requests (tenant_id, booking_link_id);
create index booking_requests_workspace_idx on public.booking_requests (tenant_id, workspace_id);
create index booking_requests_customer_idx on public.booking_requests (tenant_id, customer_id);
create index booking_requests_job_idx on public.booking_requests (tenant_id, job_id);
create index booking_requests_otp_idx on public.booking_requests (tenant_id, otp_id);
create index booking_requests_created_by_idx on public.booking_requests (tenant_id, created_by);

comment on table public.booking_requests is 'Requests made through the public booking link.';

-- Appointments add-on (section 9.2), per workspace per branch. Off by default.
create table public.appointment_settings (
  id                  uuid primary key default gen_random_uuid(),
  tenant_id           uuid not null references public.tenants (id) on delete restrict,
  branch_id           uuid not null,
  workspace_id        uuid not null,
  is_slots_on         boolean not null default false,
  slot_minutes        smallint not null default 60 check (slot_minutes between 10 and 480),
  jobs_per_slot       smallint not null default 2 check (jobs_per_slot between 1 and 100),
  booking_ahead_days  smallint not null default 14 check (booking_ahead_days between 0 and 90),
  created_at          timestamptz not null default now(),
  created_by          uuid,
  updated_at          timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, branch_id, workspace_id),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, workspace_id) references public.workspaces (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index appointment_settings_workspace_idx on public.appointment_settings (tenant_id, workspace_id);
create index appointment_settings_created_by_idx on public.appointment_settings (tenant_id, created_by);

comment on table public.appointment_settings is 'Time slots per workspace per branch (Appointments add-on).';

-- A booked slot: one row per job in a slot. Full slots are those with jobs_per_slot rows.
create table public.appointment_slots (
  id               uuid primary key default gen_random_uuid(),
  tenant_id        uuid not null references public.tenants (id) on delete restrict,
  branch_id        uuid not null,
  workspace_id     uuid not null,
  slot_starts_at   timestamptz not null,
  slot_ends_at     timestamptz not null,
  job_id           uuid not null,
  released_at      timestamptz,
  created_at       timestamptz not null default now(),
  created_by       uuid,
  updated_at       timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, workspace_id) references public.workspaces (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (slot_ends_at > slot_starts_at)
);

-- One live slot per job.
create unique index appointment_slots_job_uq on public.appointment_slots (tenant_id, job_id) where released_at is null;
create index appointment_slots_job_idx on public.appointment_slots (tenant_id, job_id);
create index appointment_slots_calendar_idx on public.appointment_slots (tenant_id, branch_id, workspace_id, slot_starts_at)
  where released_at is null;
create index appointment_slots_workspace_idx on public.appointment_slots (tenant_id, workspace_id);
create index appointment_slots_created_by_idx on public.appointment_slots (tenant_id, created_by);

comment on table public.appointment_slots is 'Booked appointment slots, one per job. A cancelled job releases its slot.';

-- ===========================================================================
-- Tenant lists (DL-908): complaint categories (section 10.1) and staff document types (section 13).
-- ===========================================================================

create table public.choice_lists (
  id           uuid primary key default gen_random_uuid(),
  tenant_id    uuid not null references public.tenants (id) on delete restrict,
  list_key     text not null check (list_key in ('complaint_category', 'staff_document_type')),
  label        text not null check (char_length(btrim(label)) between 1 and 60),
  sort_order   smallint not null default 0,
  is_active    boolean not null default true,
  created_at   timestamptz not null default now(),
  created_by   uuid,
  updated_at   timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create unique index choice_lists_label_uq on public.choice_lists (tenant_id, list_key, lower(label));
create index choice_lists_created_by_idx on public.choice_lists (tenant_id, created_by);

comment on table public.choice_lists is 'Company-editable dropdown lists: complaint categories and staff document types.';

-- ===========================================================================
-- Complaints and escalation (section 10).
-- ===========================================================================

create table public.complaints (
  id                   uuid primary key default gen_random_uuid(),
  tenant_id            uuid not null references public.tenants (id) on delete restrict,
  branch_id            uuid not null,
  complaint_number     text not null check (complaint_number ~ '^[A-Z0-9-]{3,30}$'),
  customer_id          uuid not null,
  job_id               uuid,
  category_id          uuid not null,
  priority             text not null default 'normal' check (priority in ('low', 'normal', 'high')),
  description          text not null check (char_length(btrim(description)) between 1 and 4000),
  assigned_staff_id    uuid not null,
  status               text not null default 'open' check (status in ('open', 'in_progress', 'resolved', 'closed', 'reopened')),
  resolution_note      text check (char_length(btrim(resolution_note)) between 1 and 4000),
  rating_id            uuid,
  escalated_to_bm_at   timestamptz,
  escalated_to_ow_at   timestamptz,
  resolved_at          timestamptz,
  closed_at            timestamptz,
  created_at           timestamptz not null default now(),
  created_by           uuid,
  updated_at           timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, complaint_number),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, category_id) references public.choice_lists (tenant_id, id) on delete restrict,
  foreign key (tenant_id, assigned_staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, rating_id) references public.ratings (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (status not in ('resolved', 'closed') or resolution_note is not null)
);

create index complaints_open_idx on public.complaints (tenant_id, branch_id, status, created_at)
  where status in ('open', 'in_progress', 'reopened');
create index complaints_branch_idx on public.complaints (tenant_id, branch_id, created_at desc);
create index complaints_customer_idx on public.complaints (tenant_id, customer_id);
create index complaints_job_idx on public.complaints (tenant_id, job_id);
create index complaints_category_idx on public.complaints (tenant_id, category_id);
create index complaints_assigned_idx on public.complaints (tenant_id, assigned_staff_id);
create index complaints_rating_idx on public.complaints (tenant_id, rating_id);
create index complaints_created_by_idx on public.complaints (tenant_id, created_by);

comment on table public.complaints is 'Complaint tickets: Open, In progress, Resolved, Closed, Reopened; escalated when not resolved in time.';

-- Every change to a complaint, with notes. Never changed or deleted.
create table public.complaint_updates (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references public.tenants (id) on delete restrict,
  complaint_id    uuid not null,
  update_kind     text not null check (update_kind in ('note', 'status', 'assigned', 'escalated')),
  from_status     text,
  to_status       text,
  note            text check (char_length(btrim(note)) between 1 and 4000),
  request_key     uuid not null,
  created_at      timestamptz not null default now(),
  created_by      uuid,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, complaint_id) references public.complaints (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index complaint_updates_complaint_idx on public.complaint_updates (tenant_id, complaint_id, created_at);
create index complaint_updates_created_by_idx on public.complaint_updates (tenant_id, created_by);

comment on table public.complaint_updates is 'History of each complaint. Append-only.';

create table public.escalation_settings (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references public.tenants (id) on delete restrict,
  -- Assumption 03-12: 24 hours to the branch manager, 48 hours to the Owner.
  to_bm_hours     smallint not null default 24 check (to_bm_hours between 1 and 720),
  to_ow_hours     smallint not null default 48 check (to_ow_hours between 1 and 720),
  created_at      timestamptz not null default now(),
  created_by      uuid,
  updated_at      timestamptz,
  unique (tenant_id, id),
  unique (tenant_id),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (to_ow_hours >= to_bm_hours)
);

create index escalation_settings_created_by_idx on public.escalation_settings (tenant_id, created_by);

comment on table public.escalation_settings is 'Complaint escalation times, one row per company.';

-- ===========================================================================
-- Announcements (section 11).
-- ===========================================================================

create table public.announcements (
  id                  uuid primary key default gen_random_uuid(),
  tenant_id           uuid not null references public.tenants (id) on delete restrict,
  title               text not null check (char_length(btrim(title)) between 1 and 120),
  message             text not null check (char_length(btrim(message)) between 1 and 4000),
  -- Empty list = all branches / all roles.
  branch_ids          uuid[] not null default '{}',
  role_ids            uuid[] not null default '{}',
  must_acknowledge    boolean not null default false,
  show_from           timestamptz not null,
  show_until          timestamptz not null,
  withdrawn_at        timestamptz,
  created_at          timestamptz not null default now(),
  created_by          uuid,
  updated_at          timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (show_until > show_from)
);

create index announcements_showing_idx on public.announcements (tenant_id, show_until desc);
create index announcements_created_by_idx on public.announcements (tenant_id, created_by);

comment on table public.announcements is 'Staff announcements: banner and bell, optionally to be acknowledged.';

-- Who read (and acknowledged) each announcement. Never changed or deleted.
create table public.announcement_reads (
  id                uuid primary key default gen_random_uuid(),
  tenant_id         uuid not null references public.tenants (id) on delete restrict,
  announcement_id   uuid not null,
  staff_id          uuid not null,
  is_acknowledged   boolean not null default false,
  created_at        timestamptz not null default now(),
  created_by        uuid,
  unique (tenant_id, id),
  unique (tenant_id, announcement_id, staff_id),
  foreign key (tenant_id, announcement_id) references public.announcements (tenant_id, id) on delete restrict,
  foreign key (tenant_id, staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index announcement_reads_staff_idx on public.announcement_reads (tenant_id, staff_id);
create index announcement_reads_created_by_idx on public.announcement_reads (tenant_id, created_by);

comment on table public.announcement_reads is 'Read receipts of announcements ("I have read this"). Append-only.';

-- ===========================================================================
-- Field extras (section 12).
-- ===========================================================================

create table public.branch_pincodes (
  id           uuid primary key default gen_random_uuid(),
  tenant_id    uuid not null references public.tenants (id) on delete restrict,
  branch_id    uuid not null,
  pin_code     text not null check (pin_code ~ '^[0-9A-Za-z -]{3,10}$'),
  created_at   timestamptz not null default now(),
  created_by   uuid,
  updated_at   timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, branch_id, pin_code),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index branch_pincodes_pin_idx on public.branch_pincodes (tenant_id, pin_code);
create index branch_pincodes_created_by_idx on public.branch_pincodes (tenant_id, created_by);

comment on table public.branch_pincodes is 'Pin codes each branch serves. Empty list: no area check.';

-- Required photos per workspace, each at a stage ("Before" at In progress, "After" at Completed).
create table public.photo_checklist_items (
  id             uuid primary key default gen_random_uuid(),
  tenant_id      uuid not null references public.tenants (id) on delete restrict,
  workspace_id   uuid not null,
  label          text not null check (char_length(btrim(label)) between 1 and 60),
  stage_id       uuid not null,
  sort_order     smallint not null default 0,
  is_active      boolean not null default true,
  created_at     timestamptz not null default now(),
  created_by     uuid,
  updated_at     timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, workspace_id) references public.workspaces (tenant_id, id) on delete restrict,
  foreign key (tenant_id, stage_id) references public.workspace_stages (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index photo_checklist_items_workspace_idx on public.photo_checklist_items (tenant_id, workspace_id, sort_order);
create index photo_checklist_items_stage_idx on public.photo_checklist_items (tenant_id, stage_id);
create index photo_checklist_items_created_by_idx on public.photo_checklist_items (tenant_id, created_by);

comment on table public.photo_checklist_items is 'Photos a job must have before it can reach a stage.';

-- ===========================================================================
-- Staff documents (section 13). Compliance data: files in a separate private storage area; every
-- view is logged.
-- ===========================================================================

create table public.staff_documents (
  id                uuid primary key default gen_random_uuid(),
  tenant_id         uuid not null references public.tenants (id) on delete restrict,
  staff_id          uuid not null,
  document_type_id  uuid not null,
  storage_path      text not null check (char_length(storage_path) between 1 and 400),
  document_number   text check (char_length(btrim(document_number)) between 1 and 60),
  expires_on        date,
  expiry_alert_at   timestamptz,
  removed_at        timestamptz,
  removed_by        uuid,
  created_at        timestamptz not null default now(),
  created_by        uuid,
  updated_at        timestamptz,
  unique (tenant_id, id),
  unique (storage_path),
  foreign key (tenant_id, staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, document_type_id) references public.choice_lists (tenant_id, id) on delete restrict,
  foreign key (tenant_id, removed_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((removed_at is null) = (removed_by is null)),
  check (storage_path like tenant_id::text || '/%')
);

create index staff_documents_staff_idx on public.staff_documents (tenant_id, staff_id);
create index staff_documents_type_idx on public.staff_documents (tenant_id, document_type_id);
create index staff_documents_expiry_idx on public.staff_documents (tenant_id, expires_on) where removed_at is null;
create index staff_documents_removed_by_idx on public.staff_documents (tenant_id, removed_by);
create index staff_documents_created_by_idx on public.staff_documents (tenant_id, created_by);

comment on table public.staff_documents is 'Staff ID proofs, licences and vehicle papers. Owner and "View staff documents" only.';

-- Every opening of a staff document. Never changed or deleted.
create table public.document_views (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references public.tenants (id) on delete restrict,
  document_id   uuid not null,
  ip_address    inet,
  created_at    timestamptz not null default now(),
  created_by    uuid,
  unique (tenant_id, id),
  foreign key (tenant_id, document_id) references public.staff_documents (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index document_views_document_idx on public.document_views (tenant_id, document_id, created_at desc);
create index document_views_created_by_idx on public.document_views (tenant_id, created_by);

comment on table public.document_views is 'Log of every staff document view. Append-only.';

-- ===========================================================================
-- Offline mode (section 15): changes made offline that were overwritten by a later change.
-- ===========================================================================

create table public.offline_conflicts (
  id                  uuid primary key default gen_random_uuid(),
  tenant_id           uuid not null references public.tenants (id) on delete restrict,
  branch_id           uuid not null,
  job_id              uuid not null,
  -- The phone's own id for the change (so a resend is recognised).
  client_change_id    uuid not null,
  change_kind         text not null check (change_kind in ('stage', 'note', 'photo', 'payment')),
  overwritten_value   jsonb not null,
  winning_value       jsonb not null,
  changed_offline_at  timestamptz not null,
  synced_at           timestamptz not null,
  reviewed_at         timestamptz,
  reviewed_by         uuid,
  created_at          timestamptz not null default now(),
  created_by          uuid,
  updated_at          timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, client_change_id),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, reviewed_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((reviewed_at is null) = (reviewed_by is null))
);

create index offline_conflicts_review_idx on public.offline_conflicts (tenant_id, branch_id, synced_at desc) where reviewed_at is null;
create index offline_conflicts_branch_idx on public.offline_conflicts (tenant_id, branch_id);
create index offline_conflicts_job_idx on public.offline_conflicts (tenant_id, job_id);
create index offline_conflicts_reviewed_by_idx on public.offline_conflicts (tenant_id, reviewed_by);
create index offline_conflicts_created_by_idx on public.offline_conflicts (tenant_id, created_by);

comment on table public.offline_conflicts is 'Offline changes overwritten by a later change (latest wins), kept for the branch manager to review.';

-- ===========================================================================
-- Retention clean-up (section 16), one row per company.
-- ===========================================================================

create table public.retention_settings (
  id                         uuid primary key default gen_random_uuid(),
  tenant_id                  uuid not null references public.tenants (id) on delete restrict,
  -- Assumption 03-14: job and proof photos older than 12 months are deleted.
  photo_months               smallint not null default 12 check (photo_months between 3 and 120),
  location_history_days      smallint not null default 30 check (location_history_days between 7 and 3650),
  last_run_at                timestamptz,
  created_at                 timestamptz not null default now(),
  created_by                 uuid,
  updated_at                 timestamptz,
  unique (tenant_id, id),
  unique (tenant_id),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index retention_settings_created_by_idx on public.retention_settings (tenant_id, created_by);

comment on table public.retention_settings is 'How long job photos and location history are kept, one row per company.';
