-- P2 schema 2/5: the Phase 2 tables (Phase 2 section 13). Tier C (schema, money, compliance).
-- Card TC-P2M1-01; decisions DL-200 to DL-209.
--
-- Every table: tenant_id required and pointing at tenants, unique (tenant_id, id), composite
-- foreign keys (tenant_id, x_id) so a row can never point at another tenant's record, every
-- foreign key indexed, an index starting with tenant_id, no cascade delete, money numeric(14,2).
-- Users have no direct write right on any of them (migration 4/4): every change goes through the
-- reviewed actions each later step builds behind its server-only door.
--
-- Which step fills each table (the step thread owns its logic, not its structure):
--   2  branch hours and holidays : branch_hours, branch_holidays
--   3  leads and follow-ups      : leads, lead_calls, follow_up_items
--   4  recurring orders          : recurring_plans, recurring_plan_changes, recurring_plan_calls
--   5  Pay Later                 : wallets, wallet_entries
--   6  driver pay and tips       : payment_profiles, payment_profile_rules, driver_profile_assignments, driver_payouts
--   7  earnings                  : incentive_disputes, recurring_incentive_overrides (migration added
--                                  when the Phase 1 earnings tables are on main)
--   8  next-step panel           : next_step_rules, next_step_answers
--   9  scorecards                : scorecard_settings
--   10 delay alerts              : delay_alert_settings
--   11 insights                  : saved_reports
--   12 reconciliation, downloads : reconciliation_uploads, reconciliation_rows, export_jobs

-- ===========================================================================
-- Branch hours and holidays (section 3)
-- ===========================================================================

-- One row per branch per weekday (1 = Monday ... 7 = Sunday, ISO). Made for every branch with the
-- defaults of section 3.1 (Monday to Saturday 09:00 to 21:00, Sunday closed) by migration 3/4.
create table public.branch_hours (
  id          uuid primary key default gen_random_uuid(),
  tenant_id   uuid not null references public.tenants (id) on delete restrict,
  branch_id   uuid not null,
  weekday     smallint not null check (weekday between 1 and 7),
  is_open     boolean not null,
  opens_at    time,
  closes_at   time,
  created_at  timestamptz not null default now(),
  created_by  uuid,
  updated_at  timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, branch_id, weekday),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  -- An open day has both times, opening before closing; a closed day has neither.
  check ((is_open and opens_at is not null and closes_at is not null and opens_at < closes_at)
         or (not is_open and opens_at is null and closes_at is null))
);

create index branch_hours_created_by_idx on public.branch_hours (tenant_id, created_by);

comment on table public.branch_hours is
  'Opening days and times of each branch, one row per weekday (1 Monday to 7 Sunday).';

create table public.branch_holidays (
  id          uuid primary key default gen_random_uuid(),
  tenant_id   uuid not null references public.tenants (id) on delete restrict,
  branch_id   uuid not null,
  holiday_on  date not null,
  name        text not null check (char_length(btrim(name)) between 1 and 80),
  created_at  timestamptz not null default now(),
  created_by  uuid,
  updated_at  timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, branch_id, holiday_on),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index branch_holidays_created_by_idx on public.branch_holidays (tenant_id, created_by);

comment on table public.branch_holidays is 'Days a branch is closed on top of its weekly hours.';

-- ===========================================================================
-- Leads and follow-ups (section 4)
-- ===========================================================================

create table public.leads (
  id                       uuid primary key default gen_random_uuid(),
  tenant_id                uuid not null references public.tenants (id) on delete restrict,
  branch_id                uuid not null,
  owner_staff_id           uuid not null,
  mobile                   text not null check (mobile ~ '^[0-9]{6,15}$'),
  name                     text check (char_length(btrim(name)) between 1 and 120),
  area_text                text check (char_length(btrim(area_text)) between 1 and 120),
  pin_code                 text check (pin_code ~ '^[0-9A-Za-z -]{3,10}$'),
  interested_workspace_id  uuid,
  source                   text not null default 'import'
                             check (source in ('import', 'campaign', 'walk_in_enquiry', 'referral', 'other')),
  campaign_name            text check (char_length(btrim(campaign_name)) between 1 and 120),
  status                   text not null default 'new'
                             check (status in ('new', 'follow_up', 'converted', 'closed_not_interested',
                                               'closed_invalid', 'closed_existing_customer', 'closed_unreachable')),
  -- Unanswered calls so far (No answer, Switched off). At 5 the lead closes as unreachable (assumption 02-3).
  unanswered_attempts      smallint not null default 0 check (unanswered_attempts between 0 and 5),
  next_call_at             timestamptz,
  notes                    text check (char_length(btrim(notes)) between 1 and 2000),
  closed_reason            text check (char_length(btrim(closed_reason)) between 1 and 300),
  -- The existing customer with this mobile, when there is one ("Already a customer" note).
  customer_id              uuid,
  converted_job_id         uuid,
  converted_at             timestamptz,
  -- The import file a lead came from (no separate table: the file name is the campaign default).
  import_batch_id          uuid,
  created_at               timestamptz not null default now(),
  created_by               uuid,
  updated_at               timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, owner_staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, interested_workspace_id) references public.workspaces (tenant_id, id) on delete restrict,
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, converted_job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((status = 'converted') = (converted_job_id is not null and converted_at is not null)),
  check (status <> 'closed_not_interested' or closed_reason is not null),
  check (status <> 'closed_unreachable' or unanswered_attempts = 5)
);

-- One open lead per mobile per tenant (section 4.5: mobiles already leads are skipped on import).
create unique index leads_open_mobile_uq on public.leads (tenant_id, mobile) where status in ('new', 'follow_up');
-- "My leads": own leads, by next call date.
create index leads_owner_next_call_idx on public.leads (tenant_id, owner_staff_id, next_call_at) where status in ('new', 'follow_up');
create index leads_branch_status_idx on public.leads (tenant_id, branch_id, status, next_call_at);
create index leads_mobile_idx on public.leads (tenant_id, mobile);
create index leads_owner_idx on public.leads (tenant_id, owner_staff_id);
create index leads_workspace_idx on public.leads (tenant_id, interested_workspace_id);
create index leads_customer_idx on public.leads (tenant_id, customer_id);
create index leads_converted_job_idx on public.leads (tenant_id, converted_job_id);
create index leads_import_batch_idx on public.leads (tenant_id, import_batch_id);
create index leads_created_by_idx on public.leads (tenant_id, created_by);

comment on table public.leads is
  'People to call who are not yet customers (imports, campaigns, enquiries). Converted leads link to their first job.';

-- The to-do list behind the Follow-up list and the front-desk queue items that are not jobs or
-- leads: recurring confirm calls, reminder-plan calls, declined-recurring call-backs, win-back
-- calls, next-step follow-up calls and "Plan expired, send message". Lead calls and deferred first
-- entries are listed straight from leads and jobs, never copied here.
create table public.follow_up_items (
  id                 uuid primary key default gen_random_uuid(),
  tenant_id          uuid not null references public.tenants (id) on delete restrict,
  branch_id          uuid not null,
  kind               text not null check (kind in ('recurring_confirm', 'reminder_plan_call', 'declined_recurring_callback',
                                                   'win_back', 'next_step_call', 'plan_expired_message', 'plan_expiry_reminder')),
  customer_id        uuid not null,
  workspace_id       uuid,
  recurring_plan_id  uuid,
  job_id             uuid,
  -- Who should call. Null: anyone at the desk of the branch.
  assigned_staff_id  uuid,
  due_at             timestamptz not null,
  status             text not null default 'open' check (status in ('open', 'done', 'cancelled')),
  outcome            text check (char_length(btrim(outcome)) between 1 and 60),
  note               text check (char_length(btrim(note)) between 1 and 1000),
  done_at            timestamptz,
  done_by            uuid,
  -- Stops a scheduled run from adding the same item twice (for example plan id and date).
  dedupe_key         text not null check (char_length(dedupe_key) between 1 and 200),
  created_at         timestamptz not null default now(),
  created_by         uuid,
  updated_at         timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, kind, dedupe_key),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, workspace_id) references public.workspaces (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, assigned_staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, done_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((status = 'open') = (done_at is null)),
  check (status = 'open' or done_by is not null),
  check (kind not in ('recurring_confirm', 'reminder_plan_call', 'plan_expired_message', 'plan_expiry_reminder')
         or recurring_plan_id is not null)
);

-- The Follow-up list: open items due by a time, per branch, and per person.
create index follow_up_items_due_idx on public.follow_up_items (tenant_id, branch_id, due_at) where status = 'open';
create index follow_up_items_assigned_idx on public.follow_up_items (tenant_id, assigned_staff_id, due_at) where status = 'open';
create index follow_up_items_branch_idx on public.follow_up_items (tenant_id, branch_id);
create index follow_up_items_customer_idx on public.follow_up_items (tenant_id, customer_id);
create index follow_up_items_workspace_idx on public.follow_up_items (tenant_id, workspace_id);
create index follow_up_items_plan_idx on public.follow_up_items (tenant_id, recurring_plan_id);
create index follow_up_items_job_idx on public.follow_up_items (tenant_id, job_id);
create index follow_up_items_staff_idx on public.follow_up_items (tenant_id, assigned_staff_id);
create index follow_up_items_done_by_idx on public.follow_up_items (tenant_id, done_by);
create index follow_up_items_created_by_idx on public.follow_up_items (tenant_id, created_by);

comment on table public.follow_up_items is
  'Calls and one-tap messages due, other than lead calls and deferred first entries (those are read from leads and jobs).';

-- Every call made with the lead outcomes (section 4.3): on a lead, or on a follow-up item that uses
-- the same outcomes (win-back calls, declined-recurring call-backs). Never changed or deleted.
create table public.lead_calls (
  id                  uuid primary key default gen_random_uuid(),
  tenant_id           uuid not null references public.tenants (id) on delete restrict,
  branch_id           uuid not null,
  lead_id             uuid,
  follow_up_item_id   uuid,
  outcome             text not null check (outcome in ('interested_convert', 'interested_later', 'no_answer', 'not_reachable',
                                                       'not_interested', 'wrong_number', 'already_customer')),
  next_call_at        timestamptz,
  reason              text check (char_length(btrim(reason)) between 1 and 300),
  note                text check (char_length(btrim(note)) between 1 and 1000),
  converted_job_id    uuid,
  request_key         uuid not null,
  created_at          timestamptz not null default now(),
  created_by          uuid not null,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, lead_id) references public.leads (tenant_id, id) on delete restrict,
  foreign key (tenant_id, follow_up_item_id) references public.follow_up_items (tenant_id, id) on delete restrict,
  foreign key (tenant_id, converted_job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (num_nonnulls(lead_id, follow_up_item_id) = 1),
  check (outcome <> 'interested_later' or next_call_at is not null),
  check (outcome <> 'not_interested' or reason is not null),
  check (converted_job_id is null or outcome = 'interested_convert')
);

create index lead_calls_lead_idx on public.lead_calls (tenant_id, lead_id, created_at);
create index lead_calls_item_idx on public.lead_calls (tenant_id, follow_up_item_id, created_at);
create index lead_calls_branch_idx on public.lead_calls (tenant_id, branch_id, created_at);
create index lead_calls_converted_job_idx on public.lead_calls (tenant_id, converted_job_id);
create index lead_calls_created_by_idx on public.lead_calls (tenant_id, created_by, created_at);

comment on table public.lead_calls is 'Each call with its outcome, time and staff (section 4.3). Never changed or deleted.';

-- ===========================================================================
-- Recurring orders (section 5)
-- ===========================================================================

create table public.recurring_plans (
  id                       uuid primary key default gen_random_uuid(),
  tenant_id                uuid not null references public.tenants (id) on delete restrict,
  branch_id                uuid not null,
  workspace_id             uuid not null,
  customer_id              uuid not null,
  plan_type                text not null default 'standing_order' check (plan_type in ('reminder', 'standing_order')),
  -- Required for a standing order (a job needs an address); a reminder plan only makes calls.
  address_id               uuid,
  repeat_every             smallint not null default 1 check (repeat_every between 1 and 366),
  repeat_unit              text not null default 'month' check (repeat_unit in ('day', 'week', 'month')),
  -- Monthly plans: the day of the month (1 to 28, so every month has it).
  day_of_month             smallint check (day_of_month between 1 and 28),
  first_on                 date not null,
  -- Every recurring order has an end date (Build Brief 3.6, decided). Never later than the first
  -- date plus the company's maximum length (checked by migration 3/4).
  ends_on                  date not null,
  days_ahead               smallint not null default 2 check (days_ahead between 0 and 30),
  needs_text               text not null check (char_length(btrim(needs_text)) between 1 and 2000),
  expected_amount          numeric(14, 2) check (expected_amount >= 0),
  signed_by_staff_id       uuid not null,
  approval_note            text check (char_length(btrim(approval_note)) between 1 and 300),
  -- Photo of an approval document (customer attachment, purpose added by step 4).
  approval_attachment_id   uuid,
  status                   text not null default 'awaiting_confirmation'
                             check (status in ('awaiting_confirmation', 'active', 'paused', 'expired', 'cancelled', 'declined')),
  -- The next scheduled date (before any move to the next open day). Null when nothing is left.
  next_on                  date,
  -- "No answer" or "not reachable" calls in a row; at 3 the plan pauses (section 5.5 item 6).
  unreachable_in_row       smallint not null default 0 check (unreachable_in_row between 0 and 3),
  confirmed_at             timestamptz,
  ended_at                 timestamptz,
  end_reason               text check (char_length(btrim(end_reason)) between 1 and 300),
  declined_reason          text check (declined_reason in ('price', 'not_needed_regularly', 'prefers_to_call', 'other')),
  declined_reason_text     text check (char_length(btrim(declined_reason_text)) between 1 and 300),
  call_back_on             date,
  created_at               timestamptz not null default now(),
  created_by               uuid,
  updated_at               timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, workspace_id) references public.workspaces (tenant_id, id) on delete restrict,
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, address_id) references public.customer_addresses (tenant_id, id) on delete restrict,
  foreign key (tenant_id, signed_by_staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, approval_attachment_id) references public.attachments (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (ends_on >= first_on),
  check (plan_type <> 'standing_order' or address_id is not null),
  check ((repeat_unit = 'month') = (day_of_month is not null)),
  check ((status in ('expired', 'cancelled', 'declined')) = (ended_at is not null)),
  check (status <> 'cancelled' or end_reason is not null),
  check ((status = 'declined') = (declined_reason is not null)),
  check (declined_reason is distinct from 'other' or declined_reason_text is not null),
  check (status <> 'active' or confirmed_at is not null)
);

-- The hourly run: active plans by next date.
create index recurring_plans_due_idx on public.recurring_plans (tenant_id, next_on) where status = 'active';
create index recurring_plans_branch_idx on public.recurring_plans (tenant_id, branch_id, status, ends_on);
create index recurring_plans_workspace_idx on public.recurring_plans (tenant_id, workspace_id);
create index recurring_plans_customer_idx on public.recurring_plans (tenant_id, customer_id, workspace_id);
create index recurring_plans_address_idx on public.recurring_plans (tenant_id, address_id);
create index recurring_plans_signed_by_idx on public.recurring_plans (tenant_id, signed_by_staff_id);
create index recurring_plans_attachment_idx on public.recurring_plans (tenant_id, approval_attachment_id);
create index recurring_plans_created_by_idx on public.recurring_plans (tenant_id, created_by);

comment on table public.recurring_plans is
  'Reminder plans and standing orders. Always end on an end date; a job is made only after the confirm call says Confirmed.';

-- Jobs made by a plan: one job per plan date (the hourly run can never make it twice).
alter table public.jobs
  add constraint jobs_recurring_plan_fkey foreign key (tenant_id, recurring_plan_id)
    references public.recurring_plans (tenant_id, id) on delete restrict;
create unique index jobs_recurring_plan_date_uq on public.jobs (tenant_id, recurring_plan_id, recurring_for_on)
  where recurring_plan_id is not null;

-- follow_up_items.recurring_plan_id is created above; its key needs the plans table.
alter table public.follow_up_items
  add constraint follow_up_items_recurring_plan_fkey foreign key (tenant_id, recurring_plan_id)
    references public.recurring_plans (tenant_id, id) on delete restrict;

-- Every change staff make to a plan, with its reason (section 5.5 item 4). Never changed or deleted.
create table public.recurring_plan_changes (
  id             uuid primary key default gen_random_uuid(),
  tenant_id      uuid not null references public.tenants (id) on delete restrict,
  branch_id      uuid not null,
  plan_id        uuid not null,
  change_kind    text not null check (change_kind in ('created', 'confirmed', 'declined', 'skip_date', 'change_date', 'pause',
                                                      'resume', 'cancel', 'edit', 'unreachable_pause', 'expired')),
  affected_on    date,
  new_on         date,
  reason         text check (char_length(btrim(reason)) between 1 and 300),
  details        jsonb not null default '{}',
  request_key    uuid not null,
  created_at     timestamptz not null default now(),
  created_by     uuid,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, plan_id) references public.recurring_plans (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  -- Staff changes always carry a reason; the automatic ones (created, confirmed, expired,
  -- unreachable pause) are written by the system.
  check (change_kind not in ('skip_date', 'change_date', 'pause', 'cancel', 'edit') or reason is not null),
  check (change_kind not in ('skip_date', 'change_date') or affected_on is not null),
  check (change_kind <> 'change_date' or new_on is not null)
);

create index recurring_plan_changes_plan_idx on public.recurring_plan_changes (tenant_id, plan_id, created_at);
create index recurring_plan_changes_branch_idx on public.recurring_plan_changes (tenant_id, branch_id);
create index recurring_plan_changes_created_by_idx on public.recurring_plan_changes (tenant_id, created_by);

comment on table public.recurring_plan_changes is 'The changes log of each plan. Never changed or deleted.';

-- Confirm calls, calls before each job and reminder-plan calls (section 5.2). Never changed or deleted.
create table public.recurring_plan_calls (
  id                    uuid primary key default gen_random_uuid(),
  tenant_id             uuid not null references public.tenants (id) on delete restrict,
  branch_id             uuid not null,
  plan_id               uuid not null,
  follow_up_item_id     uuid,
  call_purpose          text not null check (call_purpose in ('confirm', 'before_job', 'reminder')),
  for_on                date,
  outcome               text not null check (outcome in ('confirmed', 'declined', 'call_later', 'no_answer', 'not_reachable')),
  declined_reason       text check (declined_reason in ('price', 'not_needed_regularly', 'prefers_to_call', 'other')),
  reason_text           text check (char_length(btrim(reason_text)) between 1 and 300),
  call_back_at          timestamptz,
  request_key           uuid not null,
  created_at            timestamptz not null default now(),
  created_by            uuid not null,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, plan_id) references public.recurring_plans (tenant_id, id) on delete restrict,
  foreign key (tenant_id, follow_up_item_id) references public.follow_up_items (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((outcome = 'declined') = (declined_reason is not null)),
  check (declined_reason is distinct from 'other' or reason_text is not null),
  check (outcome <> 'call_later' or call_back_at is not null)
);

create index recurring_plan_calls_plan_idx on public.recurring_plan_calls (tenant_id, plan_id, created_at);
create index recurring_plan_calls_item_idx on public.recurring_plan_calls (tenant_id, follow_up_item_id);
create index recurring_plan_calls_branch_idx on public.recurring_plan_calls (tenant_id, branch_id);
create index recurring_plan_calls_created_by_idx on public.recurring_plan_calls (tenant_id, created_by);

comment on table public.recurring_plan_calls is 'Calls made about a plan and their outcomes. Never changed or deleted.';

-- ===========================================================================
-- Next-step panel (section 6)
-- ===========================================================================

create table public.next_step_rules (
  id                       uuid primary key default gen_random_uuid(),
  tenant_id                uuid not null references public.tenants (id) on delete restrict,
  workspace_id             uuid not null,
  name                     text not null check (char_length(btrim(name)) between 2 and 80),
  shown_after              text not null default 'job_completed'
                             check (shown_after in ('first_entry_saved', 'job_completed', 'rating_received', 'plan_expired')),
  suggestion_text          text not null check (char_length(btrim(suggestion_text)) between 1 and 300),
  action                   text not null default 'none'
                             check (action in ('create_recurring_plan', 'new_first_entry', 'send_template', 'add_follow_up_call', 'none')),
  -- "New first entry in workspace ..." and "Send template ...": what the action points at.
  action_workspace_id      uuid,
  action_template_id       uuid,
  is_only_without_active_plan boolean not null default true,
  is_active                boolean not null default true,
  sort_order               integer not null default 0,
  created_at               timestamptz not null default now(),
  created_by               uuid,
  updated_at               timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, workspace_id) references public.workspaces (tenant_id, id) on delete restrict,
  foreign key (tenant_id, action_workspace_id) references public.workspaces (tenant_id, id) on delete restrict,
  foreign key (tenant_id, action_template_id) references public.message_templates (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((action = 'new_first_entry') = (action_workspace_id is not null)),
  check ((action = 'send_template') = (action_template_id is not null))
);

create index next_step_rules_workspace_idx on public.next_step_rules (tenant_id, workspace_id, shown_after) where is_active;
create index next_step_rules_workspace_all_idx on public.next_step_rules (tenant_id, workspace_id);
create index next_step_rules_action_workspace_idx on public.next_step_rules (tenant_id, action_workspace_id);
create index next_step_rules_template_idx on public.next_step_rules (tenant_id, action_template_id);
create index next_step_rules_created_by_idx on public.next_step_rules (tenant_id, created_by);

comment on table public.next_step_rules is 'Suggestions shown after an action (Settings, Next steps). Rules store workspace ids, never names.';

create table public.next_step_answers (
  id                 uuid primary key default gen_random_uuid(),
  tenant_id          uuid not null references public.tenants (id) on delete restrict,
  branch_id          uuid not null,
  rule_id            uuid not null,
  customer_id        uuid not null,
  job_id             uuid,
  recurring_plan_id  uuid,
  answer             text not null check (answer in ('done', 'not_now', 'customer_declined')),
  -- "Customer declined" is a Declined recurring entry (sections 5.6 and 6.2): the workspace offered,
  -- the reason (Other needs its text) and an optional call-back date. Offered by = created_by.
  workspace_id          uuid,
  declined_reason       text check (declined_reason in ('price', 'not_needed_regularly', 'prefers_to_call', 'other')),
  declined_reason_text  text check (char_length(btrim(declined_reason_text)) between 1 and 300),
  call_back_on          date,
  request_key        uuid not null,
  created_at         timestamptz not null default now(),
  created_by         uuid not null,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, rule_id) references public.next_step_rules (tenant_id, id) on delete restrict,
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, recurring_plan_id) references public.recurring_plans (tenant_id, id) on delete restrict,
  foreign key (tenant_id, workspace_id) references public.workspaces (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((answer = 'customer_declined') = (declined_reason is not null)),
  check (answer <> 'customer_declined' or workspace_id is not null),
  check (declined_reason is distinct from 'other' or declined_reason_text is not null),
  check (call_back_on is null or answer = 'customer_declined')
);

create index next_step_answers_workspace_idx on public.next_step_answers (tenant_id, workspace_id);
create index next_step_answers_declined_idx on public.next_step_answers (tenant_id, branch_id, created_at)
  where answer = 'customer_declined';
create index next_step_answers_rule_idx on public.next_step_answers (tenant_id, rule_id, created_at);
create index next_step_answers_branch_idx on public.next_step_answers (tenant_id, branch_id, created_at);
create index next_step_answers_customer_idx on public.next_step_answers (tenant_id, customer_id);
create index next_step_answers_job_idx on public.next_step_answers (tenant_id, job_id);
create index next_step_answers_plan_idx on public.next_step_answers (tenant_id, recurring_plan_id);
create index next_step_answers_created_by_idx on public.next_step_answers (tenant_id, created_by);

comment on table public.next_step_answers is 'Answers given on the next-step panel (Done, Not now, Customer declined). Never changed or deleted.';

-- ===========================================================================
-- Wallets and Pay Later (section 7; Phase 2 Tier C items 3 and 4)
-- ===========================================================================

-- One wallet per customer, and so one per mobile per tenant (Build Brief 3.6, decided). Holds the
-- Pay Later balance now; points and prepaid balance arrive in Phase 3 as further balances and
-- entry buckets, never as a second wallet.
create table public.wallets (
  id                          uuid primary key default gen_random_uuid(),
  tenant_id                   uuid not null references public.tenants (id) on delete restrict,
  customer_id                 uuid not null,
  -- The customer's own Pay Later limit. Null: the company default limit applies.
  pay_later_limit_amount      numeric(14, 2) check (pay_later_limit_amount >= 0),
  -- What the customer owes on Pay Later. Kept equal to the sum of the wallet's Pay Later entries
  -- by the database itself (migration 3/4); never typed; never below zero.
  pay_later_balance_amount    numeric(14, 2) not null default 0 check (pay_later_balance_amount >= 0),
  created_at                  timestamptz not null default now(),
  created_by                  uuid,
  updated_at                  timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, customer_id),
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index wallets_owing_idx on public.wallets (tenant_id, pay_later_balance_amount desc) where pay_later_balance_amount > 0;
create index wallets_created_by_idx on public.wallets (tenant_id, created_by);

comment on table public.wallets is
  'One wallet per customer (per mobile per tenant). Pay Later balance now; points and prepaid balance in Phase 3.';

-- Every movement of a wallet balance. Never changed or deleted: a mistake gets a correction entry.
--   charge            : Pay Later used on a final payment (the customer now owes more)
--   settlement        : the customer paid some of it off (with a "Pay Later settlement" payment)
--   cancel_reversal   : the job was cancelled, its Pay Later amount is taken back
--   write_off         : the Owner writes off what is owed, with a reason
--   correction_plus / correction_minus : fixes an earlier entry, with a reason
create table public.wallet_entries (
  id                  uuid primary key default gen_random_uuid(),
  tenant_id           uuid not null references public.tenants (id) on delete restrict,
  branch_id           uuid not null,
  wallet_id           uuid not null,
  customer_id         uuid not null,
  bucket              text not null default 'pay_later' check (bucket in ('pay_later')),
  entry_kind          text not null check (entry_kind in ('charge', 'settlement', 'cancel_reversal', 'write_off',
                                                          'correction_plus', 'correction_minus')),
  amount              numeric(14, 2) not null check (amount > 0),
  -- + raises what is owed, - lowers it. From the kind, never typed.
  signed_amount       numeric(14, 2) generated always as
                        (case when entry_kind in ('charge', 'correction_plus') then amount else -amount end) stored,
  job_id              uuid,
  payment_id          uuid,
  corrects_entry_id   uuid,
  -- A charge above the limit needs a manager's reason (section 7.2).
  is_over_limit       boolean not null default false,
  override_reason     text check (char_length(btrim(override_reason)) between 1 and 300),
  reason              text check (char_length(btrim(reason)) between 1 and 300),
  business_date       date not null,
  request_key         uuid not null,
  created_at          timestamptz not null default now(),
  created_by          uuid not null,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, wallet_id) references public.wallets (tenant_id, id) on delete restrict,
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, corrects_entry_id) references public.wallet_entries (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (entry_kind not in ('charge', 'cancel_reversal') or job_id is not null),
  check (entry_kind not in ('charge', 'settlement') or payment_id is not null),
  check ((entry_kind in ('correction_plus', 'correction_minus')) = (corrects_entry_id is not null)),
  check (entry_kind not in ('write_off', 'correction_plus', 'correction_minus') or reason is not null),
  check (is_over_limit = (override_reason is not null)),
  check (not is_over_limit or entry_kind = 'charge')
);

create index wallet_entries_wallet_idx on public.wallet_entries (tenant_id, wallet_id, created_at);
create index wallet_entries_customer_idx on public.wallet_entries (tenant_id, customer_id);
create index wallet_entries_job_idx on public.wallet_entries (tenant_id, job_id);
create index wallet_entries_payment_idx on public.wallet_entries (tenant_id, payment_id);
-- A payment is charged to, or settles, a wallet once at most.
create unique index wallet_entries_payment_once_uq on public.wallet_entries (tenant_id, payment_id)
  where entry_kind in ('charge', 'settlement');
create index wallet_entries_corrects_idx on public.wallet_entries (tenant_id, corrects_entry_id);
create index wallet_entries_branch_day_idx on public.wallet_entries (tenant_id, branch_id, business_date);
create index wallet_entries_created_by_idx on public.wallet_entries (tenant_id, created_by);

comment on table public.wallet_entries is 'Every change to a wallet balance. Never changed or deleted: corrections instead.';
-- wallet_entries.payment_id has no foreign key on purpose (as cash_handover_attempts.handover_id):
-- a key pointing at payments would stop the payments truncate guard from answering first. The
-- wallet rule in the rules migration checks instead that the payment exists in the same company,
-- is for the wallet customer's job (the same job or bill when a job is named), and for a charge or
-- settlement is the right kind of payment for the same amount, before the entry is accepted.

-- ===========================================================================
-- Payment profiles and driver payouts (section 8; Phase 2 Tier C items 5 and 6)
-- ===========================================================================

create table public.payment_profiles (
  id                        uuid primary key default gen_random_uuid(),
  tenant_id                 uuid not null references public.tenants (id) on delete restrict,
  name                      text not null check (char_length(btrim(name)) between 2 and 80),
  is_tips_pass_through      boolean not null default true,
  -- "Full-time driver (not incentive-based)" label on the profile (section 8.2, last row).
  is_full_time              boolean not null default false,
  is_active                 boolean not null default true,
  created_at                timestamptz not null default now(),
  created_by                uuid,
  updated_at                timestamptz,
  unique (tenant_id, id)
);

create unique index payment_profiles_name_uq on public.payment_profiles (tenant_id, lower(name));
create index payment_profiles_created_by_idx on public.payment_profiles (tenant_id, created_by);

alter table public.payment_profiles
  add constraint payment_profiles_created_by_fkey foreign key (tenant_id, created_by)
    references public.staff_profiles (tenant_id, id) on delete restrict;

comment on table public.payment_profiles is 'Driver pay rules (section 8). A driver has at most one active profile.';

-- The rules of a profile, all added together (section 8.2). Amounts in the tenant's currency.
--   flat_per_delivery : amount
--   distance_minimum  : minimum_amount up to included_km, then per_km_amount for each km after
--   distance_band     : from_km to to_km pays amount
--   order_value_band  : from_value to to_value pays amount, or percent of the order value
--   delivery_fee_share: percent of the delivery fee the customer paid
--   full_time_fixed   : amount per delivery for full-time drivers
create table public.payment_profile_rules (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references public.tenants (id) on delete restrict,
  profile_id      uuid not null,
  rule_type       text not null check (rule_type in ('flat_per_delivery', 'distance_minimum', 'distance_band',
                                                     'order_value_band', 'delivery_fee_share', 'full_time_fixed')),
  amount          numeric(14, 2) check (amount >= 0),
  percent         numeric(5, 2) check (percent > 0 and percent <= 100),
  minimum_amount  numeric(14, 2) check (minimum_amount >= 0),
  included_km     numeric(7, 2) check (included_km >= 0),
  per_km_amount   numeric(14, 2) check (per_km_amount >= 0),
  from_km         numeric(7, 2) check (from_km >= 0),
  to_km           numeric(7, 2),
  from_value      numeric(14, 2) check (from_value >= 0),
  to_value        numeric(14, 2),
  sort_order      integer not null default 0,
  created_at      timestamptz not null default now(),
  created_by      uuid,
  updated_at      timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, profile_id) references public.payment_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (to_km is null or to_km > from_km),
  check (to_value is null or to_value > from_value),
  check (rule_type <> 'flat_per_delivery' or (amount is not null and percent is null)),
  check (rule_type <> 'full_time_fixed' or (amount is not null and percent is null)),
  check (rule_type <> 'distance_minimum' or (minimum_amount is not null and included_km is not null and per_km_amount is not null)),
  check (rule_type <> 'distance_band' or (from_km is not null and amount is not null)),
  check (rule_type <> 'order_value_band' or (from_value is not null and num_nonnulls(amount, percent) = 1)),
  check (rule_type <> 'delivery_fee_share' or (percent is not null and amount is null))
);

create index payment_profile_rules_profile_idx on public.payment_profile_rules (tenant_id, profile_id, sort_order);
create index payment_profile_rules_created_by_idx on public.payment_profile_rules (tenant_id, created_by);

comment on table public.payment_profile_rules is 'The pay rules of a payment profile, added together for each delivery or trip.';

-- Which driver uses which profile: staff whose role is a driver, or external drivers (section 8.3,
-- last rule, checked by migration 3/4). One active profile per driver; old rows stay as history.
create table public.driver_profile_assignments (
  id                  uuid primary key default gen_random_uuid(),
  tenant_id           uuid not null references public.tenants (id) on delete restrict,
  profile_id          uuid not null,
  staff_id            uuid,
  external_driver_id  uuid,
  is_active           boolean not null default true,
  ended_at            timestamptz,
  created_at          timestamptz not null default now(),
  created_by          uuid,
  updated_at          timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, profile_id) references public.payment_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, external_driver_id) references public.external_drivers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (num_nonnulls(staff_id, external_driver_id) = 1),
  check (is_active = (ended_at is null))
);

create unique index driver_profile_assignments_staff_uq on public.driver_profile_assignments (tenant_id, staff_id) where is_active;
create unique index driver_profile_assignments_driver_uq on public.driver_profile_assignments (tenant_id, external_driver_id) where is_active;
create index driver_profile_assignments_profile_idx on public.driver_profile_assignments (tenant_id, profile_id);
create index driver_profile_assignments_staff_idx on public.driver_profile_assignments (tenant_id, staff_id);
create index driver_profile_assignments_external_idx on public.driver_profile_assignments (tenant_id, external_driver_id);
create index driver_profile_assignments_created_by_idx on public.driver_profile_assignments (tenant_id, created_by);

comment on table public.driver_profile_assignments is 'Drivers on each payment profile; one active profile per driver.';

-- What a driver is owed for a delivery or a trip (section 8.3). Once per trip (assumption 02-8),
-- otherwise once per job. Status moves Calculated -> Approved -> Settled and never back; the
-- amounts change only before approval (the desk override, with a reason); a settled line changes
-- only through a correction line. Enforced by migration 3/4.
create table public.driver_payouts (
  id                    uuid primary key default gen_random_uuid(),
  tenant_id             uuid not null references public.tenants (id) on delete restrict,
  branch_id             uuid not null,
  line_kind             text not null default 'payout' check (line_kind in ('payout', 'correction')),
  profile_id            uuid,
  staff_id              uuid,
  external_driver_id    uuid,
  trip_id               uuid,
  job_id                uuid,
  -- What the profile worked out, and the inputs it used (distance, order value, fee, tip), so the
  -- preview and the real line can always be compared (section 8.4).
  calculated_amount     numeric(14, 2) not null,
  calculation           jsonb not null default '{}',
  tip_amount            numeric(14, 2) not null default 0 check (tip_amount >= 0),
  override_amount       numeric(14, 2) check (override_amount >= 0),
  override_reason       text check (char_length(btrim(override_reason)) between 1 and 300),
  -- The amount owed: the override when there is one, else the calculation; plus tips passed through.
  payout_amount         numeric(14, 2) generated always as (coalesce(override_amount, calculated_amount) + tip_amount) stored,
  status                text not null default 'calculated' check (status in ('calculated', 'approved', 'settled')),
  approved_at           timestamptz,
  approved_by           uuid,
  settled_at            timestamptz,
  settled_by            uuid,
  corrects_payout_id    uuid,
  reason                text check (char_length(btrim(reason)) between 1 and 300),
  business_date         date not null,
  request_key           uuid not null,
  created_at            timestamptz not null default now(),
  created_by            uuid,
  updated_at            timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, profile_id) references public.payment_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, external_driver_id) references public.external_drivers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, trip_id) references public.trips (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, approved_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, settled_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, corrects_payout_id) references public.driver_payouts (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (num_nonnulls(staff_id, external_driver_id) = 1),
  check (line_kind <> 'payout' or (num_nonnulls(trip_id, job_id) >= 1 and calculated_amount >= 0 and corrects_payout_id is null)),
  check (line_kind <> 'correction' or (corrects_payout_id is not null and calculated_amount <> 0 and reason is not null)),
  check ((override_amount is null) = (override_reason is null)),
  check ((status in ('approved', 'settled')) = (approved_at is not null and approved_by is not null)),
  check ((status = 'settled') = (settled_at is not null and settled_by is not null))
);

-- Once per trip, otherwise once per job (a trip with two jobs makes one payout line, section 8.4).
create unique index driver_payouts_trip_uq on public.driver_payouts (tenant_id, trip_id)
  where line_kind = 'payout' and trip_id is not null;
create unique index driver_payouts_job_uq on public.driver_payouts (tenant_id, job_id)
  where line_kind = 'payout' and trip_id is null;
create index driver_payouts_staff_idx on public.driver_payouts (tenant_id, staff_id, status);
create index driver_payouts_external_idx on public.driver_payouts (tenant_id, external_driver_id, status);
create index driver_payouts_branch_idx on public.driver_payouts (tenant_id, branch_id, business_date);
create index driver_payouts_profile_idx on public.driver_payouts (tenant_id, profile_id);
create index driver_payouts_trip_idx on public.driver_payouts (tenant_id, trip_id);
create index driver_payouts_job_idx on public.driver_payouts (tenant_id, job_id);
create index driver_payouts_approved_by_idx on public.driver_payouts (tenant_id, approved_by);
create index driver_payouts_settled_by_idx on public.driver_payouts (tenant_id, settled_by);
create index driver_payouts_corrects_idx on public.driver_payouts (tenant_id, corrects_payout_id);
create index driver_payouts_created_by_idx on public.driver_payouts (tenant_id, created_by);

comment on table public.driver_payouts is
  'Driver pay per trip (or per job without a trip). Never deleted; status moves forward only; settled lines change only by correction.';

-- ===========================================================================
-- Scorecards and delay alerts (sections 9.3 and 10)
-- ===========================================================================

-- One row per company, made for every company by migration 3/4 (driver weights 50/50,
-- assumption 02-10; public leaderboard off).
create table public.scorecard_settings (
  id                              uuid primary key default gen_random_uuid(),
  tenant_id                       uuid not null references public.tenants (id) on delete restrict,
  driver_delivery_weight_percent  smallint not null default 50 check (driver_delivery_weight_percent between 0 and 100),
  driver_review_weight_percent    smallint not null default 50 check (driver_review_weight_percent between 0 and 100),
  is_public_leaderboard           boolean not null default false,
  created_at                      timestamptz not null default now(),
  created_by                      uuid,
  updated_at                      timestamptz,
  unique (tenant_id, id),
  unique (tenant_id),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (driver_delivery_weight_percent + driver_review_weight_percent = 100)
);

create index scorecard_settings_created_by_idx on public.scorecard_settings (tenant_id, created_by);

comment on table public.scorecard_settings is 'Scorecard and leaderboard settings of a company (one row).';

-- One row per workspace, made for every workspace by migration 3/4 (60 and 120 minutes,
-- assumption 02-11; branch manager and receptionists alerted).
create table public.delay_alert_settings (
  id                         uuid primary key default gen_random_uuid(),
  tenant_id                  uuid not null references public.tenants (id) on delete restrict,
  workspace_id               uuid not null,
  dispatch_within_minutes    smallint not null default 60 check (dispatch_within_minutes between 5 and 1440),
  complete_within_minutes    smallint not null default 120 check (complete_within_minutes between 5 and 2880),
  is_assigned_alerted        boolean not null default false,
  is_branch_manager_alerted  boolean not null default true,
  is_receptionist_alerted    boolean not null default true,
  created_at                 timestamptz not null default now(),
  created_by                 uuid,
  updated_at                 timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, workspace_id),
  foreign key (tenant_id, workspace_id) references public.workspaces (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index delay_alert_settings_created_by_idx on public.delay_alert_settings (tenant_id, created_by);

comment on table public.delay_alert_settings is 'Delay alert limits and who is alerted, per workspace (section 10).';

-- ===========================================================================
-- Insights (section 11; Phase 2 Tier C item 8)
-- ===========================================================================

-- A saved choice of columns and filters (section 11.3). Not a free-form report builder: the step
-- 11 thread checks the base, columns and filters against a fixed list.
create table public.saved_reports (
  id                uuid primary key default gen_random_uuid(),
  tenant_id         uuid not null references public.tenants (id) on delete restrict,
  owner_staff_id    uuid not null,
  name              text not null check (char_length(btrim(name)) between 2 and 80),
  base              text not null check (base in ('jobs', 'invoice_rows', 'payments', 'customers', 'incentive_lines')),
  columns           jsonb not null check (jsonb_typeof(columns) = 'array' and jsonb_array_length(columns) between 1 and 40),
  filters           jsonb not null default '{}' check (jsonb_typeof(filters) = 'object'),
  -- Roles the report is shared with (section 11.3 "Shared with").
  shared_role_ids   uuid[] not null default '{}',
  created_at        timestamptz not null default now(),
  created_by        uuid,
  updated_at        timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, owner_staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (cardinality(shared_role_ids) <= 50)
);

create unique index saved_reports_name_uq on public.saved_reports (tenant_id, owner_staff_id, lower(name));
create index saved_reports_owner_idx on public.saved_reports (tenant_id, owner_staff_id);
create index saved_reports_shared_idx on public.saved_reports using gin (shared_role_ids);
create index saved_reports_created_by_idx on public.saved_reports (tenant_id, created_by);

comment on table public.saved_reports is 'Custom-column reports: a saved base, columns, filters and the roles they are shared with.';

-- An uploaded export from the client's billing software and the result of comparing it with
-- HomeDesk's invoice rows (section 11.4). Nothing in HomeDesk changes because of it. Never changed.
create table public.reconciliation_uploads (
  id                     uuid primary key default gen_random_uuid(),
  tenant_id              uuid not null references public.tenants (id) on delete restrict,
  -- The branch compared; null compares every branch (needs "See all branches").
  branch_id              uuid,
  file_name              text not null check (char_length(btrim(file_name)) between 1 and 200),
  column_map             jsonb not null check (jsonb_typeof(column_map) = 'object'),
  compared_from          date not null,
  compared_to            date not null,
  row_count              integer not null check (row_count between 0 and 100000),
  matched_count          integer not null default 0 check (matched_count >= 0),
  amount_differs_count   integer not null default 0 check (amount_differs_count >= 0),
  billing_only_count     integer not null default 0 check (billing_only_count >= 0),
  homedesk_only_count    integer not null default 0 check (homedesk_only_count >= 0),
  request_key            uuid not null,
  created_at             timestamptz not null default now(),
  created_by             uuid not null,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (compared_to >= compared_from)
);

create index reconciliation_uploads_branch_idx on public.reconciliation_uploads (tenant_id, branch_id, created_at desc);
create index reconciliation_uploads_created_by_idx on public.reconciliation_uploads (tenant_id, created_by);

comment on table public.reconciliation_uploads is 'Invoice reconciliation runs: an uploaded billing export compared with HomeDesk. Never changed.';

create table public.reconciliation_rows (
  id                 uuid primary key default gen_random_uuid(),
  tenant_id          uuid not null references public.tenants (id) on delete restrict,
  upload_id          uuid not null,
  result             text not null check (result in ('matched', 'amount_differs', 'billing_only', 'homedesk_only')),
  invoice_number     text not null check (invoice_number ~ '^[^[:cntrl:]]{1,60}$'),
  -- From the uploaded file (row number, amount, date); null for "In HomeDesk only".
  file_row_number    integer check (file_row_number >= 1),
  billing_amount     numeric(14, 2),
  billing_on         date,
  -- What HomeDesk holds for that invoice number; null for "In billing only".
  homedesk_amount    numeric(14, 2),
  job_id             uuid,
  created_at         timestamptz not null default now(),
  created_by         uuid not null,
  unique (tenant_id, id),
  foreign key (tenant_id, upload_id) references public.reconciliation_uploads (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (result = 'homedesk_only' or (file_row_number is not null and billing_amount is not null)),
  check (result = 'billing_only' or homedesk_amount is not null)
);

create index reconciliation_rows_upload_idx on public.reconciliation_rows (tenant_id, upload_id, result);
create index reconciliation_rows_job_idx on public.reconciliation_rows (tenant_id, job_id);
create index reconciliation_rows_created_by_idx on public.reconciliation_rows (tenant_id, created_by);

comment on table public.reconciliation_rows is 'One line of a reconciliation result. Never changed.';

-- Downloads prepared in the background: report downloads and the Owner full download
-- (section 11.7: zip of CSV files, link valid 24 hours, assumption 02-13). Never deleted; the
-- status moves forward and the file is removed from storage when the link expires.
create table public.export_jobs (
  id               uuid primary key default gen_random_uuid(),
  tenant_id        uuid not null references public.tenants (id) on delete restrict,
  kind             text not null check (kind in ('report', 'owner_full_download')),
  report_key       text check (report_key ~ '^[a-z0-9_]{2,60}$'),
  file_format      text not null check (file_format in ('pdf', 'xlsx', 'csv', 'zip')),
  filters          jsonb not null default '{}' check (jsonb_typeof(filters) = 'object'),
  status           text not null default 'queued' check (status in ('queued', 'preparing', 'ready', 'failed', 'expired')),
  storage_path     text check (char_length(storage_path) between 10 and 400),
  row_count        integer check (row_count >= 0),
  error            text check (char_length(error) <= 300),
  ready_at         timestamptz,
  expires_at       timestamptz,
  downloaded_at    timestamptz,
  request_key      uuid not null,
  created_at       timestamptz not null default now(),
  created_by       uuid not null,
  updated_at       timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((kind = 'report') = (report_key is not null)),
  check (kind <> 'owner_full_download' or file_format = 'zip'),
  check ((status = 'ready') = (storage_path is not null and ready_at is not null and expires_at is not null)
         or status = 'expired'),
  check (expires_at is null or expires_at <= ready_at + interval '24 hours')
);

create index export_jobs_created_by_idx on public.export_jobs (tenant_id, created_by, created_at desc);
create index export_jobs_status_idx on public.export_jobs (tenant_id, status, expires_at);

comment on table public.export_jobs is 'Report downloads and Owner full downloads prepared in the background. Links valid 24 hours.';
