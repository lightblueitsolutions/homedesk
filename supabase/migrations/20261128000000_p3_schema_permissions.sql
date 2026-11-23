-- P3 schema 1/5: Phase 3 permission keys and the default permission table. Tier C (permissions).
-- Phase 3 document section 16a; card TC-P3M1-02; decisions DL-900 to DL-919.
--
-- Ten new keys. Nothing uses them yet: each later Phase 3 step checks its key inside its own
-- server-only door. Owners get every new key; built-in roles get the defaults of section 16a; custom
-- roles get nothing new (the Owner switches keys on for them).

insert into public.permission_keys (key, module, sort_order) values
  ('loyalty.manage_settings',        'loyalty',   600),
  ('loyalty.redeem_points',          'loyalty',   610),
  ('loyalty.manage_vouchers',        'loyalty',   620),
  ('customers.set_vip',              'customers', 630),
  ('loyalty.sell_membership',        'loyalty',   640),
  ('customers.manage_free_delivery', 'customers', 650),
  ('loyalty.approve_compensation',   'loyalty',   660),
  ('jobs.manage_complaints',         'jobs',      670),
  ('access.view_staff_documents',    'access',    680),
  ('messaging.send_announcements',   'messaging', 690)
on conflict (key) do nothing;

-- The default permission table: Phase 1 section 4.6, Phase 2 section 12 and Phase 3 section 16a.
-- Same list as the Phase 2 migration with the Phase 3 rows added at the end.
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
    ('cashier', 'insights.reconciliation_upload', 'full'),
    -- Phase 3 section 16a (DL-903). "Branch" cells are 'full' (branch scope applies to everyone
    -- without "See all branches"). Owner-only rows ("Manage loyalty settings", "Create and change
    -- vouchers", "View staff documents") are granted to no built-in role: the Owner has them and may
    -- give them to a custom role. "Apply vouchers" is not a key: each voucher lists who may apply it.
    ('branch_manager', 'loyalty.redeem_points', 'full'),
    ('branch_manager', 'customers.set_vip', 'full'),
    ('branch_manager', 'loyalty.sell_membership', 'full'),
    ('branch_manager', 'customers.manage_free_delivery', 'full'),
    ('branch_manager', 'loyalty.approve_compensation', 'full'),
    ('branch_manager', 'jobs.manage_complaints', 'full'),
    ('branch_manager', 'messaging.send_announcements', 'full'),
    ('receptionist', 'loyalty.redeem_points', 'full'),
    ('receptionist', 'loyalty.sell_membership', 'full'),
    ('receptionist', 'jobs.manage_complaints', 'full'),
    ('cashier', 'loyalty.redeem_points', 'full'),
    ('cashier', 'loyalty.sell_membership', 'full'),
    ('field_staff', 'loyalty.redeem_points', 'own')
$$;

-- Existing companies: the Owner role gets the ten new keys, built-in roles get the Phase 3 defaults.
insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select r.tenant_id, r.id, pk.key, 'full'
from public.roles r cross join public.permission_keys pk
where r.is_built_in and r.base_key = 'owner' and pk.sort_order between 600 and 699
on conflict (role_id, permission_key) do nothing;

insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select r.tenant_id, r.id, g.permission_key, g.scope
from app.default_role_grants() g
join public.roles r on r.is_built_in and r.base_key = g.base_key
on conflict (role_id, permission_key) do nothing;

revoke execute on function app.default_role_grants() from public, anon, authenticated;
grant execute on function app.default_role_grants() to service_role;
