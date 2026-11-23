-- Phase 3 step 10: complaints, redo visits and escalation (Phase 3 document section 10).
-- Decisions DL-946 to DL-955. Step 1 (PR 57) made the complaint tables; this step adds the logic.
-- Migration 1/3: the few columns step 1 could not foresee, in this step's own tables and on jobs.
--
--   * escalation_settings gets the redo switches of section 10.2 (company level; incentive and invoice Off by default, driver pay On by default):
--     "Redo jobs earn incentives" and "Redo jobs need an invoice".
--   * jobs get the link to the job a redo visit repeats, and the reason. A job made as a redo visit
--     has the source "Redo". The two columns never change once the job exists.
--   * the bell and push list gets the two complaint events.

alter table public.escalation_settings
  add column is_redo_incentive boolean not null default false,
  add column is_redo_invoice_needed boolean not null default false,
  add column is_redo_driver_pay boolean not null default true;

comment on column public.escalation_settings.is_redo_incentive is
  'When on, a redo visit earns incentives like any job. Off by default (Phase 3 section 10.2).';
comment on column public.escalation_settings.is_redo_driver_pay is
  'When on (the default), the driver of a redo trip is paid as for any trip; when off, no driver payout line is made for a redo visit (DL-990).';
comment on column public.escalation_settings.is_redo_invoice_needed is
  'When on, a redo visit needs an invoice before it can be Completed. Off by default (Phase 3 section 10.2).';

-- The source list already holds Recurring (Phase 2); Redo joins it.
alter table public.jobs drop constraint jobs_order_source_check;
alter table public.jobs add constraint jobs_order_source_check
  check (order_source in ('walk_in', 'phone', 'whatsapp', 'quick_entry', 'field_staff', 'other', 'recurring', 'redo'));

alter table public.jobs
  add column redo_of_job_id uuid,
  add column redo_reason    text check (char_length(btrim(redo_reason)) between 1 and 300),
  add constraint jobs_redo_link_check
    check ((redo_of_job_id is null) = (redo_reason is null)
           and (order_source = 'redo') = (redo_of_job_id is not null)
           and redo_of_job_id is distinct from id),
  add constraint jobs_redo_of_fkey
    foreign key (tenant_id, redo_of_job_id) references public.jobs (tenant_id, id) on delete restrict;

create index jobs_redo_of_idx on public.jobs (tenant_id, redo_of_job_id) where redo_of_job_id is not null;

comment on column public.jobs.redo_of_job_id is 'The completed job this redo visit repeats (source Redo). Never changes.';
comment on column public.jobs.redo_reason is 'Why the visit is repeated. Required for a redo visit. Never changes.';

create trigger jobs_redo_frozen before update on public.jobs
  for each row execute function app.tg_p3_frozen('redo_of_job_id', 'redo_reason');

-- Complaint alerts go out as a push too (Phase 3 section 10.3 "notify").
create or replace function app.push_events() returns text[]
language sql immutable
set search_path = ''
as $$
  select array['access.account_locked', 'jobs.pending_lead_waiting', 'jobs.pending_lead_reminder',
               'jobs.verification_needed', 'jobs.job_assigned', 'jobs.job_dispatched', 'jobs.cancel_requested',
               'jobs.job_cancelled', 'jobs.delay_not_dispatched', 'jobs.delay_not_completed',
               'money.cash_overdue', 'money.driver_cash_over_limit', 'messaging.low_rating',
               'messaging.sms_credits_low', 'jobs.complaint_assigned', 'jobs.complaint_escalated_bm',
               'jobs.complaint_escalated_ow']
$$;
