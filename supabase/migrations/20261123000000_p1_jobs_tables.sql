-- P1 jobs 1/5: tables for jobs (Phase 1 section 7, step 6; Ibrahim's flow DL-010 to DL-012).
-- Tier C (schema). See docs/tier-c/p1-m3-jobs.md.
--
-- Owned by the jobs module: trips, jobs, job_stage_history, job_assignments, job_custom_values,
-- job_number_counters, recycle_bin.
--
-- The flow (Ibrahim's UX requirement 2): a first entry is recorded by reception. When the
-- workspace's "Pending leads" switch is on, it waits as a Pending lead (no stage yet) until staff
-- call the customer and confirm it; it then enters the workspace's first stage (New) and moves
-- through the company's own stages to Completed. Still-pending leads are cancelled every day at
-- the company's auto-cancel time.
--
-- Rules carried by the structure:
--   jobs are never deleted (they are cancelled); stage history is append-only;
--   no personal customer details are copied onto jobs: a job points at the customer and address;
--   no money is stored here (invoice rows and payments belong to the money module);
--   composite foreign keys (tenant_id, x_id) so a row never points at another tenant's row;
--   users have no direct write rights on these tables: every change goes through the reviewed
--   functions in migration 4/5, which check the permission, the branch and the stage rules.

-- ---------------------------------------------------------------------------
-- job_number_counters: one locked counter row per tenant and workspace (Playbook 11.2 item 7).
-- ---------------------------------------------------------------------------

create table public.job_number_counters (
  tenant_id     uuid not null references public.tenants (id) on delete restrict,
  workspace_id  uuid not null,
  last_number   integer not null default 0 check (last_number between 0 and 999999999),
  created_at    timestamptz not null default now(),
  created_by    uuid,
  updated_at    timestamptz,
  primary key (tenant_id, workspace_id),
  foreign key (tenant_id, workspace_id) references public.workspaces (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index job_number_counters_created_by_idx on public.job_number_counters (tenant_id, created_by);

comment on table public.job_number_counters is
  'Running job number per workspace. Taken under a row lock so two people saving at once never get the same number.';

-- ---------------------------------------------------------------------------
-- trips (Phase 1 section 7.5): several workspaces on one visit. One trip per multi-workspace
-- first entry; every job of the trip keeps its own stages.
-- ---------------------------------------------------------------------------

create table public.trips (
  id          uuid primary key default gen_random_uuid(),
  tenant_id   uuid not null references public.tenants (id) on delete restrict,
  branch_id   uuid not null,
  closed_at   timestamptz,
  created_at  timestamptz not null default now(),
  created_by  uuid,
  updated_at  timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index trips_branch_idx on public.trips (tenant_id, branch_id, created_at desc);
create index trips_created_by_idx on public.trips (tenant_id, created_by);

comment on table public.trips is
  'Jobs of several workspaces dispatched together on one visit. Closes when every job is Completed or Cancelled.';

-- ---------------------------------------------------------------------------
-- jobs
-- ---------------------------------------------------------------------------

create table public.jobs (
  id                        uuid primary key default gen_random_uuid(),
  tenant_id                 uuid not null references public.tenants (id) on delete restrict,
  branch_id                 uuid not null,
  workspace_id              uuid not null,
  trip_id                   uuid,
  -- Prefix plus running number per workspace, e.g. PD-000123 (Phase 1 section 7.2).
  job_number                text not null check (job_number ~ '^[A-Z]{2,4}-[0-9]{6,9}$'),
  customer_id               uuid not null,
  address_id                uuid,
  -- Service done at the customer's home (needs an address) or at the branch.
  is_at_customer_home       boolean not null default true,
  -- "Walk-in, number pending": the customer has no mobile yet. Must be filled before Completed.
  is_number_pending         boolean not null default false,
  order_source              text not null default 'phone'
                              check (order_source in ('walk_in', 'phone', 'whatsapp', 'quick_entry', 'field_staff', 'other')),
  quick_entry_button_id     uuid,
  requested_on              date not null,
  requested_window          text check (char_length(btrim(requested_window)) between 1 and 80),
  needs_text                text not null check (char_length(btrim(needs_text)) between 1 and 2000),
  -- Ibrahim's flow: a Pending lead has no stage yet; confirming it puts it in the New stage.
  is_pending_lead           boolean not null default false,
  stage_id                  uuid,
  -- Time of the last stage change (second live timer on every card).
  stage_changed_at          timestamptz not null default now(),
  -- Deliver later (Phase 1 section 7.2).
  is_deferred               boolean not null default false,
  defer_reason              text check (defer_reason in ('customer_not_ready', 'out_of_stock', 'will_call_back', 'price', 'other')),
  defer_reason_text         text check (char_length(btrim(defer_reason_text)) between 1 and 300),
  defer_offer               text check (char_length(btrim(defer_offer)) between 1 and 300),
  call_back_on              date,
  -- Verification (Phase 1 section 7.4, 7.6).
  verification_decision     text check (verification_decision in ('approved', 'rejected')),
  verification_note         text check (char_length(btrim(verification_note)) between 1 and 300),
  verified_by               uuid,
  verified_at               timestamptz,
  -- Dispatch (Phase 1 section 8.2). Staff are in job_assignments; the field module builds the panel.
  transport_option_id       uuid,
  vehicle_id                uuid,
  driver_staff_id           uuid,
  external_driver_id        uuid,
  dispatched_at             timestamptz,
  dispatched_by             uuid,
  started_at                timestamptz,
  -- Proof of delivery note (photos are attachments of the job).
  proof_note                text check (char_length(btrim(proof_note)) between 1 and 1000),
  -- Cancellation (Phase 1 section 7.7). A request waits for approval when the company requires it.
  cancel_requested_at       timestamptz,
  cancel_requested_by       uuid,
  cancel_reason             text check (cancel_reason in ('customer_cancelled', 'not_reachable', 'verification_rejected',
                                                          'duplicate', 'out_of_service_area', 'pending_not_confirmed', 'other')),
  cancel_reason_text        text check (char_length(btrim(cancel_reason_text)) between 1 and 300),
  completed_at              timestamptz,
  completed_by              uuid,
  cancelled_at              timestamptz,
  cancelled_by              uuid,
  -- The first-entry person (incentives use it later).
  first_entry_by            uuid not null,
  created_at                timestamptz not null default now(),
  created_by                uuid,
  updated_at                timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, job_number),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, workspace_id) references public.workspaces (tenant_id, id) on delete restrict,
  foreign key (tenant_id, trip_id) references public.trips (tenant_id, id) on delete restrict,
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, address_id) references public.customer_addresses (tenant_id, id) on delete restrict,
  foreign key (tenant_id, quick_entry_button_id) references public.quick_entry_buttons (tenant_id, id) on delete restrict,
  -- The stage must belong to the job's own workspace.
  foreign key (tenant_id, workspace_id, stage_id) references public.workspace_stages (tenant_id, workspace_id, id) on delete restrict,
  foreign key (tenant_id, verified_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, transport_option_id) references public.transport_options (tenant_id, id) on delete restrict,
  foreign key (tenant_id, vehicle_id) references public.vehicles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, driver_staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, external_driver_id) references public.external_drivers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, dispatched_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, cancel_requested_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, completed_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, cancelled_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, first_entry_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  -- A pending lead has no stage; every other job has one.
  check (is_pending_lead = (stage_id is null)),
  check (not is_deferred or (defer_reason is not null and call_back_on is not null)),
  check (defer_reason is distinct from 'other' or defer_reason_text is not null),
  check ((cancel_reason is null) = (cancel_requested_at is null and cancelled_at is null)),
  check (cancel_reason is distinct from 'other' or cancel_reason_text is not null),
  check ((verification_decision is null) = (verified_at is null)),
  check (completed_at is null or cancelled_at is null)
);

comment on table public.jobs is
  'One request in one workspace. Never deleted (cancelled instead). Holds no personal customer details and no money.';
comment on column public.jobs.is_pending_lead is
  'True while the first entry waits for the department to call and confirm it (workspace Pending leads switch on).';
comment on column public.jobs.stage_changed_at is 'When the job last changed stage (or was entered). Drives the second live timer.';

create index jobs_board_idx on public.jobs (tenant_id, workspace_id, branch_id, created_at)
  where completed_at is null and cancelled_at is null;
create index jobs_pending_idx on public.jobs (tenant_id, created_at) where is_pending_lead and cancelled_at is null;
create index jobs_branch_idx on public.jobs (tenant_id, branch_id, created_at desc);
create index jobs_workspace_stage_idx on public.jobs (tenant_id, workspace_id, stage_id);
create index jobs_trip_idx on public.jobs (tenant_id, trip_id);
create index jobs_customer_idx on public.jobs (tenant_id, customer_id, created_at desc);
create index jobs_address_idx on public.jobs (tenant_id, address_id);
create index jobs_quick_entry_idx on public.jobs (tenant_id, quick_entry_button_id);
create index jobs_verified_by_idx on public.jobs (tenant_id, verified_by);
create index jobs_transport_idx on public.jobs (tenant_id, transport_option_id);
create index jobs_vehicle_idx on public.jobs (tenant_id, vehicle_id);
create index jobs_driver_idx on public.jobs (tenant_id, driver_staff_id);
create index jobs_external_driver_idx on public.jobs (tenant_id, external_driver_id);
create index jobs_dispatched_by_idx on public.jobs (tenant_id, dispatched_by);
create index jobs_cancel_requested_by_idx on public.jobs (tenant_id, cancel_requested_by);
create index jobs_completed_by_idx on public.jobs (tenant_id, completed_by);
create index jobs_cancelled_by_idx on public.jobs (tenant_id, cancelled_by);
create index jobs_first_entry_by_idx on public.jobs (tenant_id, first_entry_by);
create index jobs_created_by_idx on public.jobs (tenant_id, created_by);

-- ---------------------------------------------------------------------------
-- job_stage_history: every entry, confirmation, stage move, cancel request and cancel.
-- Append-only: the database refuses update and delete, even for its owner.
-- ---------------------------------------------------------------------------

create table public.job_stage_history (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references public.tenants (id) on delete restrict,
  job_id          uuid not null,
  branch_id       uuid not null,
  event           text not null check (event in ('entered', 'pending_entered', 'confirmed', 'moved', 'cancel_requested',
                                                 'cancel_rejected', 'cancelled', 'auto_cancelled', 'verification_approved',
                                                 'verification_rejected')),
  from_stage_id   uuid,
  to_stage_id     uuid,
  reason          text check (char_length(reason) <= 60),
  reason_text     text check (char_length(btrim(reason_text)) between 1 and 300),
  -- Null for the scheduled auto-cancel (a system event).
  created_by      uuid,
  created_at      timestamptz not null default now(),
  unique (tenant_id, id),
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, from_stage_id) references public.workspace_stages (tenant_id, id) on delete restrict,
  foreign key (tenant_id, to_stage_id) references public.workspace_stages (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index job_stage_history_job_idx on public.job_stage_history (tenant_id, job_id, created_at);
create index job_stage_history_branch_idx on public.job_stage_history (tenant_id, branch_id, created_at desc);
create index job_stage_history_from_idx on public.job_stage_history (tenant_id, from_stage_id);
create index job_stage_history_to_idx on public.job_stage_history (tenant_id, to_stage_id);
create index job_stage_history_created_by_idx on public.job_stage_history (tenant_id, created_by);

comment on table public.job_stage_history is 'Every stage event of a job, with who and when. Can never be changed or deleted.';

create trigger job_stage_history_refuse_update before update or delete on public.job_stage_history
  for each row execute function app.tg_refuse_change();
create trigger job_stage_history_refuse_truncate before truncate on public.job_stage_history
  for each statement execute function app.tg_refuse_change();

-- ---------------------------------------------------------------------------
-- job_assignments: assigned staff and accompanying staff (team), with the lead worker.
-- Removing someone keeps the row (removed_at), so the history of who worked on a job stays.
-- ---------------------------------------------------------------------------

create table public.job_assignments (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references public.tenants (id) on delete restrict,
  job_id          uuid not null,
  staff_id        uuid not null,
  assignment_role text not null check (assignment_role in ('assigned', 'accompanying')),
  is_lead_worker  boolean not null default false,
  removed_at      timestamptz,
  removed_by      uuid,
  created_at      timestamptz not null default now(),
  created_by      uuid,
  updated_at      timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, removed_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((removed_at is null) = (removed_by is null))
);

create unique index job_assignments_active_uq on public.job_assignments (tenant_id, job_id, staff_id) where removed_at is null;
create unique index job_assignments_one_assigned_uq on public.job_assignments (tenant_id, job_id)
  where removed_at is null and assignment_role = 'assigned';
create index job_assignments_job_idx on public.job_assignments (tenant_id, job_id);
create index job_assignments_staff_idx on public.job_assignments (tenant_id, staff_id) where removed_at is null;
create index job_assignments_staff_all_idx on public.job_assignments (tenant_id, staff_id);
create index job_assignments_removed_by_idx on public.job_assignments (tenant_id, removed_by);
create index job_assignments_created_by_idx on public.job_assignments (tenant_id, created_by);

comment on table public.job_assignments is
  'Who works on a job: one assigned person and any accompanying staff. Removal is recorded, never deleted.';

-- ---------------------------------------------------------------------------
-- job_custom_values: values of the workspace's custom job-sheet fields (Phase 1 section 5.3).
-- One row per job and field. Clearing a value sends it to the recycle bin (soft delete).
-- ---------------------------------------------------------------------------

create table public.job_custom_values (
  id                  uuid primary key default gen_random_uuid(),
  tenant_id           uuid not null references public.tenants (id) on delete restrict,
  job_id              uuid not null,
  field_id            uuid not null,
  value_text          text check (char_length(value_text) <= 2000),
  value_number        numeric(14, 2),
  value_date          date,
  value_bool          boolean,
  value_attachment_id uuid,
  deleted_at          timestamptz,
  deleted_by          uuid,
  delete_reason       text check (char_length(btrim(delete_reason)) between 1 and 300),
  created_at          timestamptz not null default now(),
  created_by          uuid,
  updated_at          timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, job_id, field_id),
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, field_id) references public.workspace_custom_fields (tenant_id, id) on delete restrict,
  foreign key (tenant_id, value_attachment_id) references public.attachments (tenant_id, id) on delete restrict,
  foreign key (tenant_id, deleted_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((deleted_at is null) = (deleted_by is null)),
  check (num_nonnulls(value_text, value_number, value_date, value_bool, value_attachment_id) <= 1)
);

create index job_custom_values_field_idx on public.job_custom_values (tenant_id, field_id);
create index job_custom_values_attachment_idx on public.job_custom_values (tenant_id, value_attachment_id);
create index job_custom_values_deleted_by_idx on public.job_custom_values (tenant_id, deleted_by);
create index job_custom_values_created_by_idx on public.job_custom_values (tenant_id, created_by);

comment on table public.job_custom_values is 'Custom field values of a job. Cleared values go to the recycle bin.';

-- ---------------------------------------------------------------------------
-- recycle_bin (Phase 1 section 7.9): a register of soft-deleted notes, photos, addresses,
-- attachments and custom field values. The records themselves stay in their tables (marked
-- deleted); restoring clears the mark within 90 days. Money records never enter it.
-- ---------------------------------------------------------------------------

create table public.recycle_bin (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references public.tenants (id) on delete restrict,
  record_table    text not null check (record_table in ('customer_addresses', 'customer_notes', 'attachments', 'job_custom_values')),
  record_id       uuid not null,
  -- Where it belonged, for the list (no personal details are copied here).
  customer_id     uuid,
  job_id          uuid,
  deleted_at      timestamptz not null,
  deleted_by      uuid,
  delete_reason   text check (char_length(btrim(delete_reason)) between 1 and 300),
  restored_at     timestamptz,
  restored_by     uuid,
  created_at      timestamptz not null default now(),
  created_by      uuid,
  updated_at      timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, customer_id) references public.customers (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, deleted_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, restored_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((restored_at is null) = (restored_by is null))
);

create unique index recycle_bin_open_uq on public.recycle_bin (tenant_id, record_table, record_id) where restored_at is null;
create index recycle_bin_list_idx on public.recycle_bin (tenant_id, deleted_at desc);
create index recycle_bin_customer_idx on public.recycle_bin (tenant_id, customer_id);
create index recycle_bin_job_idx on public.recycle_bin (tenant_id, job_id);
create index recycle_bin_deleted_by_idx on public.recycle_bin (tenant_id, deleted_by);
create index recycle_bin_restored_by_idx on public.recycle_bin (tenant_id, restored_by);
create index recycle_bin_created_by_idx on public.recycle_bin (tenant_id, created_by);

comment on table public.recycle_bin is
  'Deleted notes, photos, addresses and custom field values, restorable for 90 days by Owner and branch managers. Never money.';

-- ---------------------------------------------------------------------------
-- Job files: the customers module's attachments table (its comment: "the jobs module adds job
-- files") gains a job link and three job purposes. Files stay under the customer's folder
-- (<tenant>/customers/<customer>/jobs/<job>/<file>), so the existing storage rule covers them.
-- ---------------------------------------------------------------------------

alter table public.attachments add column job_id uuid;
alter table public.attachments
  add constraint attachments_job_fk foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict;
alter table public.attachments drop constraint attachments_purpose_check;
alter table public.attachments
  add constraint attachments_purpose_check
  check (purpose in ('customer_photo', 'job_photo', 'verification_photo', 'proof_of_delivery'));
alter table public.attachments
  add constraint attachments_job_purpose_check check (purpose = 'customer_photo' or job_id is not null);
create index attachments_job_idx on public.attachments (tenant_id, job_id);

comment on column public.attachments.job_id is
  'The job a job photo, verification photo or proof of delivery belongs to (jobs module).';

-- ---------------------------------------------------------------------------
-- Row defaults and the activity log. Personal details are not on these tables; free text that
-- may carry them (what is needed, notes, reasons, custom values) is logged as [hidden].
-- ---------------------------------------------------------------------------

create trigger job_number_counters_row_defaults before insert or update on public.job_number_counters
  for each row execute function app.tg_row_defaults();
create trigger trips_row_defaults before insert or update on public.trips
  for each row execute function app.tg_row_defaults();
create trigger jobs_row_defaults before insert or update on public.jobs
  for each row execute function app.tg_row_defaults();
create trigger job_stage_history_row_defaults before insert on public.job_stage_history
  for each row execute function app.tg_row_defaults('no_updated_at');
create trigger job_assignments_row_defaults before insert or update on public.job_assignments
  for each row execute function app.tg_row_defaults();
create trigger job_custom_values_row_defaults before insert or update on public.job_custom_values
  for each row execute function app.tg_row_defaults();
create trigger recycle_bin_row_defaults before insert or update on public.recycle_bin
  for each row execute function app.tg_row_defaults();

create trigger trips_activity after insert or update on public.trips
  for each row execute function app.tg_activity_log('jobs.trip');
create trigger jobs_activity after insert or update on public.jobs
  for each row execute function app.tg_activity_log('jobs.job',
    'needs_text,requested_window,defer_reason_text,defer_offer,verification_note,proof_note,cancel_reason_text');
create trigger job_assignments_activity after insert or update on public.job_assignments
  for each row execute function app.tg_activity_log('jobs.assignment');
create trigger job_custom_values_activity after insert or update on public.job_custom_values
  for each row execute function app.tg_activity_log('jobs.custom_value', 'value_text,delete_reason');
create trigger recycle_bin_activity after insert or update on public.recycle_bin
  for each row execute function app.tg_activity_log('jobs.recycle_bin', 'delete_reason');
