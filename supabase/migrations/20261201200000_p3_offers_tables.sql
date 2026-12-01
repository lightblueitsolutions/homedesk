-- P3 step 7, 1/3: free delivery, urgent surcharge and late-delivery compensation (Phase 3 section 8).
-- Tier C (schema, money). Cards TC-P3M7-01 to TC-P3M7-06 in docs/tier-c/p3-m7-delivery-offers.md;
-- decisions DL-1420 to DL-1439.
--
-- Step 1 (PR 57) made free_delivery_entitlements, compensation_settings and compensations. This
-- step adds only what step 1 left to the step that uses it (DL-901):
--   1. jobs.is_urgent: the job is marked Urgent in the queue (top of the list, red). Kept by the
--      database from the newest urgent row of the job (below); nothing else may change it.
--   2. urgent_surcharges: the urgent surcharge of a job, stored separately like the delivery fee.
--      Append-only: a change adds a row, the newest row of a job is in force, nothing is edited.
--      The amount is copied from the workspace setting when the job is marked, so a later change
--      of the setting never changes a bill that is already open.
--   3. free_delivery_entitlements.request_key: a double tap adds one entitlement, not two.

-- ---------------------------------------------------------------------------
-- 1. The Urgent mark on the job
-- ---------------------------------------------------------------------------

alter table public.jobs add column is_urgent boolean not null default false;

comment on column public.jobs.is_urgent is
  'Urgent (Phase 3 section 8.2): shown first and in red in the queue. Kept from the newest urgent_surcharges row; never typed.';

-- Only the database rule that follows urgent_surcharges may set it (writer flag, same pattern as
-- the points and voucher writers).
create or replace function app.tg_jobs_urgent_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if current_setting('app.urgent_writer', true) is distinct from 'on'
     and ((tg_op = 'INSERT' and new.is_urgent) or (tg_op = 'UPDATE' and new.is_urgent is distinct from old.is_urgent)) then
    raise exception 'Urgent is set from the job''s urgent surcharge only.' using errcode = '42501', hint = 'urgent_via_action';
  end if;
  return new;
end;
$$;

create trigger jobs_urgent_guard before insert or update of is_urgent on public.jobs
  for each row execute function app.tg_jobs_urgent_guard();

-- The queue sorts urgent jobs first.
create index jobs_urgent_open_idx on public.jobs (tenant_id, workspace_id)
  where is_urgent and completed_at is null and cancelled_at is null;

-- ---------------------------------------------------------------------------
-- 2. The urgent surcharge of a job
-- ---------------------------------------------------------------------------

create table public.urgent_surcharges (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references public.tenants (id) on delete restrict,
  branch_id       uuid not null,
  job_id          uuid not null,
  bill_id         uuid not null,
  is_urgent       boolean not null,
  -- Copied from the workspace's urgent surcharge when the job was marked (may be 0: urgent with no charge).
  amount          numeric(14, 2) not null check (amount >= 0),
  reason          text check (char_length(btrim(reason)) between 1 and 300),
  business_date   date not null,
  request_key     uuid not null,
  created_at      timestamptz not null default now(),
  created_by      uuid,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  -- Not urgent means no surcharge.
  check (is_urgent or amount = 0)
);

create index urgent_surcharges_job_idx on public.urgent_surcharges (tenant_id, job_id, created_at desc);
create index urgent_surcharges_bill_idx on public.urgent_surcharges (tenant_id, bill_id);
create index urgent_surcharges_branch_day_idx on public.urgent_surcharges (tenant_id, branch_id, business_date);
create index urgent_surcharges_created_by_idx on public.urgent_surcharges (tenant_id, created_by);

comment on table public.urgent_surcharges is
  'Urgent surcharge per job, on top of the grand total like the delivery fee. Append-only; the newest row of a job is in force (DL-1421).';

create trigger urgent_surcharges_refuse_change before update or delete on public.urgent_surcharges
  for each row execute function app.tg_refuse_change();
create trigger urgent_surcharges_refuse_truncate before truncate on public.urgent_surcharges
  for each statement execute function app.tg_refuse_change();
create trigger urgent_surcharges_row_defaults before insert on public.urgent_surcharges
  for each row execute function app.tg_row_defaults('no_updated_at');
create trigger urgent_surcharges_activity after insert on public.urgent_surcharges
  for each row execute function app.tg_activity_log('money.urgent_surcharge', 'reason');

alter table public.urgent_surcharges enable row level security;
revoke all on public.urgent_surcharges from anon, authenticated, service_role, public;
-- Read only, for signed-in users and the server. Rows are written only by the reviewed action.
grant select on public.urgent_surcharges to authenticated, service_role;

-- Anyone who can see the job sees whether it is urgent and what it adds to the bill.
create policy urgent_surcharges_select on public.urgent_surcharges for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and app.can_see_job(branch_id, job_id))
         or (select app.is_super_admin()));

-- ---------------------------------------------------------------------------
-- 3. One entitlement per request
-- ---------------------------------------------------------------------------

alter table public.free_delivery_entitlements add column request_key uuid;
alter table public.free_delivery_entitlements
  add constraint free_delivery_entitlements_request_key_uq unique (tenant_id, request_key);
