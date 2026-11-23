-- P2 delivery payment modes 1/2: when an order is paid (Ibrahim's brief of 23 Nov 2026, DL-850 to DL-862).
-- Tier C (schema, money). Cards TC-P2M6-01 to TC-P2M6-05 in docs/tier-c/p2-m6-payment-timing.md.
--
-- Two ways an order is paid:
--   * Pay on delivery (the default): nothing is asked before the last step. When the job is
--     completed, the person completing it enters the invoice (if it is not there yet) and takes the
--     whole balance in one or more of the company's payment modes, in one save.
--   * Advance payment: the money is taken before delivery (the "Take advance" button is the main
--     money action on the job sheet); at delivery only what is left is collected.
--
-- 1. workspaces.is_advance_payment_default: the company's default per workspace (off = Pay on
--    delivery). Changed on Settings, Workspaces by people with "Manage settings", like the other
--    workspace switches (row level security on workspaces and the settings door's column list).
-- 2. job_payment_choices: the choice for one order, when it differs from (or was set against) the
--    workspace default. Append-only: a change adds a row, the latest row wins, nothing is edited.
--    No money is stored here; payments stay in payments (append-only, corrections only).

-- ---------------------------------------------------------------------------
-- 1. The workspace default
-- ---------------------------------------------------------------------------

alter table public.workspaces
  add column is_advance_payment_default boolean not null default false;

comment on column public.workspaces.is_advance_payment_default is
  'Off (default): orders of this workspace are paid on delivery. On: orders are paid in advance. Each order can be changed (DL-850).';

-- ---------------------------------------------------------------------------
-- 2. The choice for one order
-- ---------------------------------------------------------------------------

create table public.job_payment_choices (
  id           uuid primary key default gen_random_uuid(),
  tenant_id    uuid not null references public.tenants (id) on delete restrict,
  branch_id    uuid not null,
  job_id       uuid not null,
  is_advance   boolean not null,
  created_at   timestamptz not null default now(),
  created_by   uuid,
  unique (tenant_id, id),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index job_payment_choices_job_idx on public.job_payment_choices (tenant_id, job_id, created_at desc);
create index job_payment_choices_branch_idx on public.job_payment_choices (tenant_id, branch_id);
create index job_payment_choices_created_by_idx on public.job_payment_choices (tenant_id, created_by);

comment on table public.job_payment_choices is
  'How one order is paid: advance or on delivery. Append-only; the latest row wins. No row: the workspace default (DL-851).';

create trigger job_payment_choices_refuse_change before update or delete on public.job_payment_choices
  for each row execute function app.tg_refuse_change();
create trigger job_payment_choices_refuse_truncate before truncate on public.job_payment_choices
  for each statement execute function app.tg_refuse_change();
create trigger job_payment_choices_row_defaults before insert on public.job_payment_choices
  for each row execute function app.tg_row_defaults('no_updated_at');
create trigger job_payment_choices_activity after insert on public.job_payment_choices
  for each row execute function app.tg_activity_log('money.payment_choice');

alter table public.job_payment_choices enable row level security;
revoke all on public.job_payment_choices from anon, authenticated, service_role, public;
-- Read only, for signed-in users and the server. Rows are written only by the reviewed action.
grant select on public.job_payment_choices to authenticated, service_role;

-- Same readers as the job's bill: money branches, or the person's own jobs.
create policy job_payment_choices_select on public.job_payment_choices for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (branch_id = any ((select app.money_branch_ids())::uuid[])
               or job_id in (select unnest(app.my_job_ids()))))
         or (select app.is_super_admin()));
