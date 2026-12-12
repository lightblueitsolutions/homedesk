-- Seed: Demo Healthcare Private Limited (Build Brief section 5 step 5). Tier C (Phase 1 Tier C list item 16).
-- Disposable sandbox tenant. Safe to run more than once: fixed ids, "on conflict do nothing".
-- Industry words ("Patient", "Pharmacy") live only here, never in the product code.
-- Staff are created without a sign-in; the login module links sign-ins (no passwords in git).
-- The company vehicle and the external driver are seeded by the settings module that owns those tables.
-- Standard 6.1 §14 (DL-3662): the whole file runs in one transaction; an error leaves nothing half-loaded.
begin;

select app.create_tenant(
  'd1000000-0000-4000-8000-000000000000',
  'Demo Healthcare Private Limited',
  'Demo Healthcare',
  'INR', 'Asia/Kolkata', '+91',
  'Patient', 'Patients');

-- Two branches: one parent, one child collection centre.
insert into public.branches (id, tenant_id, name, trade_name, type_label, parent_branch_id, address, pin_code, phone) values
  ('d1b00000-0000-4000-8000-000000000001', 'd1000000-0000-4000-8000-000000000000',
   'Central Clinic', 'Demo Healthcare', 'Clinic', null,
   '12 Demo Road, Kochi', '682001', '4840000001'),
  ('d1b00000-0000-4000-8000-000000000002', 'd1000000-0000-4000-8000-000000000000',
   'North Collection Centre', 'Demo Healthcare', 'Collection centre', 'd1b00000-0000-4000-8000-000000000001',
   '4 Sample Street, Kochi', '682002', '4840000002')
on conflict do nothing;

-- Three workspaces. Pending leads is switched on for Pharmacy delivery so the stage can be tried.
insert into public.workspaces (id, tenant_id, display_name, workspace_type, job_number_prefix, is_pending_leads_on, sort_order) values
  ('d1a00000-0000-4000-8000-000000000001', 'd1000000-0000-4000-8000-000000000000', 'Pharmacy delivery',      'product_delivery', 'PD', true,  1),
  ('d1a00000-0000-4000-8000-000000000002', 'd1000000-0000-4000-8000-000000000000', 'Lab sample collection',  'service',          'LS', false, 2),
  ('d1a00000-0000-4000-8000-000000000003', 'd1000000-0000-4000-8000-000000000000', 'Injection visit',        'service',          'IV', false, 3)
on conflict do nothing;

-- The clinic offers all three; the collection centre offers lab sample collection.
insert into public.branch_workspaces (tenant_id, branch_id, workspace_id) values
  ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', 'd1a00000-0000-4000-8000-000000000001'),
  ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', 'd1a00000-0000-4000-8000-000000000002'),
  ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', 'd1a00000-0000-4000-8000-000000000003'),
  ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000002', 'd1a00000-0000-4000-8000-000000000002')
on conflict do nothing;

-- A custom driver role, copied from Field Staff with "Role is a driver" on, to exercise driver rules.
insert into public.roles (id, tenant_id, name, is_built_in, is_driver, copied_from_role_id)
select 'd1e00000-0000-4000-8000-000000000001', r.tenant_id, 'Delivery driver', false, true, r.id
from public.roles r
where r.tenant_id = 'd1000000-0000-4000-8000-000000000000' and r.is_built_in and r.base_key = 'field_staff'
on conflict do nothing;

insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select rp.tenant_id, 'd1e00000-0000-4000-8000-000000000001', rp.permission_key, rp.scope
from public.role_permissions rp
join public.roles r on r.id = rp.role_id
where r.tenant_id = 'd1000000-0000-4000-8000-000000000000' and r.is_built_in and r.base_key = 'field_staff'
on conflict do nothing;

-- One user of each built-in role, plus two field staff (one of them a driver).
insert into public.staff_profiles (id, tenant_id, full_name, username, mobile, role_id)
select s.id::uuid, 'd1000000-0000-4000-8000-000000000000', s.full_name, s.username, s.mobile,
       coalesce(s.role_id::uuid, r.id)
from (values
  ('d1c00000-0000-4000-8000-000000000001', 'Demo Owner',        'demo.owner',     '9000000001', 'owner',          null),
  ('d1c00000-0000-4000-8000-000000000002', 'Demo Manager',      'demo.manager',   '9000000002', 'branch_manager', null),
  ('d1c00000-0000-4000-8000-000000000003', 'Demo Receptionist', 'demo.reception', '9000000003', 'receptionist',   null),
  ('d1c00000-0000-4000-8000-000000000004', 'Demo Cashier',      'demo.cashier',   '9000000004', 'cashier',        null),
  ('d1c00000-0000-4000-8000-000000000005', 'Demo Verifier',     'demo.verifier',  '9000000005', 'verifier',       null),
  ('d1c00000-0000-4000-8000-000000000006', 'Demo Field One',    'demo.field1',    '9000000006', 'field_staff',    null),
  ('d1c00000-0000-4000-8000-000000000007', 'Demo Driver Two',   'demo.field2',    '9000000007', null,             'd1e00000-0000-4000-8000-000000000001')
) as s(id, full_name, username, mobile, base_key, role_id)
left join public.roles r
  on r.tenant_id = 'd1000000-0000-4000-8000-000000000000' and r.is_built_in and r.base_key = s.base_key
on conflict do nothing;

-- Branches: owner and manager at the clinic (the manager also manages the child centre through
-- the parent); the field staff work from both.
insert into public.staff_branches (tenant_id, staff_id, branch_id) values
  ('d1000000-0000-4000-8000-000000000000', 'd1c00000-0000-4000-8000-000000000001', 'd1b00000-0000-4000-8000-000000000001'),
  ('d1000000-0000-4000-8000-000000000000', 'd1c00000-0000-4000-8000-000000000002', 'd1b00000-0000-4000-8000-000000000001'),
  ('d1000000-0000-4000-8000-000000000000', 'd1c00000-0000-4000-8000-000000000003', 'd1b00000-0000-4000-8000-000000000001'),
  ('d1000000-0000-4000-8000-000000000000', 'd1c00000-0000-4000-8000-000000000004', 'd1b00000-0000-4000-8000-000000000001'),
  ('d1000000-0000-4000-8000-000000000000', 'd1c00000-0000-4000-8000-000000000005', 'd1b00000-0000-4000-8000-000000000001'),
  ('d1000000-0000-4000-8000-000000000000', 'd1c00000-0000-4000-8000-000000000006', 'd1b00000-0000-4000-8000-000000000001'),
  ('d1000000-0000-4000-8000-000000000000', 'd1c00000-0000-4000-8000-000000000006', 'd1b00000-0000-4000-8000-000000000002'),
  ('d1000000-0000-4000-8000-000000000000', 'd1c00000-0000-4000-8000-000000000007', 'd1b00000-0000-4000-8000-000000000001')
on conflict do nothing;

insert into public.branch_managers (tenant_id, branch_id, staff_id) values
  ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', 'd1c00000-0000-4000-8000-000000000002')
on conflict do nothing;

-- Incentive approver defaults to the branch manager of the first branch (Phase 1 section 4.2).
update public.staff_profiles
set incentive_approver_staff_id = 'd1c00000-0000-4000-8000-000000000002'
where tenant_id = 'd1000000-0000-4000-8000-000000000000'
  and incentive_approver_staff_id is null
  and id not in ('d1c00000-0000-4000-8000-000000000001', 'd1c00000-0000-4000-8000-000000000002');

commit;
