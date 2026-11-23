-- P2 schema 1/5: settings, permission keys and the few changes to Phase 1 tables that Phase 2
-- needs. Tier C (schema, permissions, money). Phase 2 document sections 3 to 12; card TC-P2M1-01
-- and TC-P2M1-02; decisions DL-200 to DL-209.
--
-- This step adds structure only. No Phase 2 screen or action exists yet, so nothing here changes
-- what a Phase 1 user can do: every new setting starts at the value that keeps Phase 1 behaviour
-- (Pay Later off, next-step panel not compulsory), and the new payment kinds and job source are
-- only allowed, never written, until their own steps (5, 6 and 4) build the actions that use them.

-- ---------------------------------------------------------------------------
-- Company settings (Phase 2 sections 4.4, 5.3, 7.1). Changed later only through the reviewed
-- Owner settings action of each step.
-- ---------------------------------------------------------------------------

alter table public.tenant_settings
  -- Pay Later (section 7.1): off until the Owner switches it on; default limit 0 (assumption 02-7),
  -- so only a customer given their own limit can use it.
  add column is_pay_later_on                 boolean not null default false,
  add column pay_later_default_limit_amount  numeric(14, 2) not null default 0
    check (pay_later_default_limit_amount >= 0),
  -- Recurring orders (section 5.3): the longest plan allowed, in months (assumption 02-5).
  add column recurring_max_months            smallint not null default 12
    check (recurring_max_months between 1 and 60),
  -- Win-back (section 4.4): lapsed after this many days without a Completed job (assumption 02-4),
  -- one list across workspaces unless switched to one list per workspace.
  add column win_back_lapse_days             smallint not null default 60
    check (win_back_lapse_days between 7 and 730),
  add column is_win_back_per_workspace       boolean not null default false;

comment on column public.tenant_settings.recurring_max_months is
  'Longest recurring plan allowed, in months (Phase 2 section 5.3). A plan''s end date can never be later than its first date plus this.';
comment on column public.tenant_settings.pay_later_default_limit_amount is
  'Pay Later limit of a customer who has no limit of their own. 0 means Pay Later only for customers given a limit.';

-- Next-step panel (section 6.2): compulsory per workspace, off by default.
alter table public.workspaces
  add column is_next_step_compulsory boolean not null default false;

-- ---------------------------------------------------------------------------
-- Jobs made by a recurring plan (section 5.5 item 2): source "Recurring", linked to the plan and
-- to the scheduled date it was made for. The plan table is created in migration 2/4; the link's
-- foreign key and its "one job per plan date" rule are added there.
-- ---------------------------------------------------------------------------

alter table public.jobs drop constraint jobs_order_source_check;
alter table public.jobs add constraint jobs_order_source_check
  check (order_source in ('walk_in', 'phone', 'whatsapp', 'quick_entry', 'field_staff', 'other', 'recurring'));

alter table public.jobs
  add column recurring_plan_id uuid,
  add column recurring_for_on  date,
  add constraint jobs_recurring_link_check
    check ((recurring_plan_id is null) = (recurring_for_on is null)
           and (order_source = 'recurring') = (recurring_plan_id is not null));

comment on column public.jobs.recurring_for_on is
  'The plan date this job was made for (before any move to the next open day). One job per plan date.';

-- ---------------------------------------------------------------------------
-- Payment kinds (sections 7.2 and 8.3): "Pay Later settlement" (a customer paying off what they
-- owe) and "Tip". Both are money coming in, so their signed amount is positive like advance and
-- final. Neither needs a reason. Not written by anything until steps 5 and 6.
-- ---------------------------------------------------------------------------

alter table public.payments drop constraint payments_kind_check;
alter table public.payments add constraint payments_kind_check
  check (kind in ('advance', 'final', 'refund', 'correction_plus', 'correction_minus', 'pay_later_settlement', 'tip'));

alter table public.payments drop constraint payments_check3;
alter table public.payments add constraint payments_reason_needed_check
  check (kind in ('advance', 'final', 'pay_later_settlement', 'tip') or reason is not null);

-- ---------------------------------------------------------------------------
-- Permission keys (section 12). Owner-only items with no grant column ("Owner full download") are
-- not keys: they are checked as "is the Owner", so they can never be given to another role.
-- ---------------------------------------------------------------------------

insert into public.permission_keys (key, module, sort_order) values
  ('leads.work_own',                   'leads',    400),
  ('leads.import_assign',              'leads',    410),
  ('jobs.manage_recurring',            'jobs',     420),
  ('money.set_pay_later_limits',       'money',    440),
  ('earnings.manage_payment_profiles', 'earnings', 460),
  ('earnings.settle_driver_payouts',   'earnings', 470),
  ('insights.view_reports',            'insights', 480),
  ('insights.view_money_reports',      'insights', 490),
  ('insights.export_data',             'insights', 500),
  ('insights.reconciliation_upload',   'insights', 510)
on conflict (key) do nothing;

-- The default permission table, Phase 1 section 4.6 plus Phase 2 section 12. Same list as the core
-- migration with the Phase 2 rows added at the end.
create or replace function app.default_role_grants()
returns table (base_key text, permission_key text, scope text)
language sql immutable
set search_path = ''
as $$
  values
    -- Branch Manager
    ('branch_manager', 'jobs.create_first_entry', 'full'),
    ('branch_manager', 'jobs.view_queue', 'full'),
    ('branch_manager', 'jobs.move_stage', 'full'),
    ('branch_manager', 'jobs.approve_verification', 'full'),
    ('branch_manager', 'jobs.dispatch', 'full'),
    ('branch_manager', 'jobs.cancel', 'full'),
    ('branch_manager', 'jobs.approve_cancellation', 'full'),
    ('branch_manager', 'jobs.edit_completed', 'full'),
    ('branch_manager', 'money.record_payment', 'full'),
    ('branch_manager', 'money.make_correction', 'full'),
    ('branch_manager', 'money.receive_handover', 'full'),
    ('branch_manager', 'money.view_all_cash', 'full'),
    ('branch_manager', 'money.close_day', 'full'),
    ('branch_manager', 'customers.view', 'full'),
    ('branch_manager', 'customers.edit', 'full'),
    ('branch_manager', 'customers.remove_flag', 'full'),
    ('branch_manager', 'customers.change_mobile', 'full'),
    ('branch_manager', 'customers.merge', 'full'),
    ('branch_manager', 'customers.import', 'full'),
    ('branch_manager', 'access.manage_staff', 'full'),
    ('branch_manager', 'access.unblock_accounts', 'full'),
    ('branch_manager', 'access.issue_reset_links', 'full'),
    ('branch_manager', 'earnings.approve', 'full'),
    ('branch_manager', 'earnings.view_own', 'full'),
    ('branch_manager', 'field.manage_vehicles', 'full'),
    ('branch_manager', 'messaging.view_ratings', 'full'),
    ('branch_manager', 'access.view_activity_log', 'full'),
    ('branch_manager', 'jobs.restore_recycle_bin', 'full'),
    -- Receptionist
    ('receptionist', 'jobs.create_first_entry', 'full'),
    ('receptionist', 'jobs.view_queue', 'full'),
    ('receptionist', 'jobs.move_stage', 'full'),
    ('receptionist', 'jobs.dispatch', 'full'),
    ('receptionist', 'jobs.cancel', 'full'),
    ('receptionist', 'money.record_payment', 'full'),
    ('receptionist', 'money.receive_handover', 'full'),
    ('receptionist', 'customers.view', 'full'),
    ('receptionist', 'customers.edit', 'full'),
    ('receptionist', 'earnings.view_own', 'full'),
    -- Cashier
    ('cashier', 'jobs.create_first_entry', 'full'),
    ('cashier', 'jobs.view_queue', 'full'),
    ('cashier', 'jobs.cancel', 'full'),
    ('cashier', 'money.record_payment', 'full'),
    ('cashier', 'money.make_correction', 'full'),
    ('cashier', 'money.receive_handover', 'full'),
    ('cashier', 'money.view_all_cash', 'full'),
    ('cashier', 'money.close_day', 'full'),
    ('cashier', 'customers.view', 'full'),
    ('cashier', 'customers.edit', 'full'),
    ('cashier', 'earnings.mark_settled', 'full'),
    ('cashier', 'earnings.view_own', 'full'),
    -- Verifier
    ('verifier', 'jobs.view_queue', 'full'),
    ('verifier', 'jobs.move_stage', 'verification_only'),
    ('verifier', 'jobs.approve_verification', 'full'),
    ('verifier', 'customers.view', 'full'),
    ('verifier', 'earnings.view_own', 'full'),
    -- Field Staff
    ('field_staff', 'jobs.create_first_entry', 'full'),
    ('field_staff', 'jobs.move_stage', 'own'),
    ('field_staff', 'jobs.cancel', 'own'),
    ('field_staff', 'money.record_payment', 'own'),
    ('field_staff', 'customers.view', 'own'),
    ('field_staff', 'earnings.view_own', 'full'),
    -- Phase 2 section 12. "Branch" cells are 'full' (branch scope is enforced for everyone without
    -- "See all branches"). Rows the Owner may give away (payment profiles, export data) are granted to no built-in role: the Owner has them and can give them to a
    -- custom role. "Write off Pay Later" and "Leaver incentive override" are not keys at all
    -- (DL-212): only the Owner, checked as "is the Owner", never given to any role.
    ('branch_manager', 'leads.work_own', 'full'),
    ('branch_manager', 'leads.import_assign', 'full'),
    ('branch_manager', 'jobs.manage_recurring', 'full'),
    ('branch_manager', 'money.set_pay_later_limits', 'full'),
    ('branch_manager', 'earnings.settle_driver_payouts', 'full'),
    ('branch_manager', 'insights.view_reports', 'full'),
    ('branch_manager', 'insights.view_money_reports', 'full'),
    ('branch_manager', 'insights.reconciliation_upload', 'full'),
    ('receptionist', 'leads.work_own', 'full'),
    ('receptionist', 'jobs.manage_recurring', 'full'),
    ('cashier', 'earnings.settle_driver_payouts', 'full'),
    ('cashier', 'insights.view_money_reports', 'full'),
    ('cashier', 'insights.reconciliation_upload', 'full')
$$;

-- Existing tenants: the Owner role gets every new key (shown as granted), built-in roles get the
-- Phase 2 defaults. Custom roles get nothing new: the Owner switches keys on for them.
insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select r.tenant_id, r.id, pk.key, 'full'
from public.roles r cross join public.permission_keys pk
where r.is_built_in and r.base_key = 'owner' and pk.module in ('leads', 'jobs', 'money', 'earnings', 'insights')
on conflict (role_id, permission_key) do nothing;

insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select r.tenant_id, r.id, g.permission_key, g.scope
from app.default_role_grants() g
join public.roles r on r.is_built_in and r.base_key = g.base_key
on conflict (role_id, permission_key) do nothing;

revoke execute on function app.default_role_grants() from public, anon, authenticated;
grant execute on function app.default_role_grants() to service_role;
