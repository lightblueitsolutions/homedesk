-- Seed: the second tenant, used only for tenant separation tests (Build Brief section 5 step 5).
-- Preview and test databases only; never released to production with real tenants.
-- Safe to run more than once.
-- Standard 6.1 §14 (DL-3662): the whole file runs in one transaction; an error leaves nothing half-loaded.
begin;

select app.create_tenant(
  'e2000000-0000-4000-8000-000000000000',
  'Separation Test Tenant Private Limited',
  'Separation Test',
  'INR', 'Asia/Kolkata', '+91',
  'Customer', 'Customers');

insert into public.branches (id, tenant_id, name, trade_name, type_label, address, pin_code, phone) values
  ('e2b00000-0000-4000-8000-000000000001', 'e2000000-0000-4000-8000-000000000000',
   'Test Branch', 'Separation Test', 'Branch', '1 Test Lane, Kochi', '682003', '4840000009')
on conflict do nothing;

insert into public.workspaces (id, tenant_id, display_name, workspace_type, job_number_prefix, sort_order) values
  ('e2a00000-0000-4000-8000-000000000001', 'e2000000-0000-4000-8000-000000000000', 'Test deliveries', 'product_delivery', 'TD', 1)
on conflict do nothing;

insert into public.branch_workspaces (tenant_id, branch_id, workspace_id) values
  ('e2000000-0000-4000-8000-000000000000', 'e2b00000-0000-4000-8000-000000000001', 'e2a00000-0000-4000-8000-000000000001')
on conflict do nothing;

insert into public.staff_profiles (id, tenant_id, full_name, username, mobile, role_id)
select s.id::uuid, 'e2000000-0000-4000-8000-000000000000', s.full_name, s.username, s.mobile, r.id
from (values
  ('e2c00000-0000-4000-8000-000000000001', 'Test Owner',  'sept.owner',  '9100000001', 'owner'),
  ('e2c00000-0000-4000-8000-000000000002', 'Test Field',  'sept.field1', '9100000002', 'field_staff'),
  ('e2c00000-0000-4000-8000-000000000003', 'Test Manager', 'sept.manager', '9100000003', 'branch_manager')
) as s(id, full_name, username, mobile, base_key)
join public.roles r
  on r.tenant_id = 'e2000000-0000-4000-8000-000000000000' and r.is_built_in and r.base_key = s.base_key
on conflict do nothing;

insert into public.staff_branches (tenant_id, staff_id, branch_id) values
  ('e2000000-0000-4000-8000-000000000000', 'e2c00000-0000-4000-8000-000000000001', 'e2b00000-0000-4000-8000-000000000001'),
  ('e2000000-0000-4000-8000-000000000000', 'e2c00000-0000-4000-8000-000000000002', 'e2b00000-0000-4000-8000-000000000001'),
  ('e2000000-0000-4000-8000-000000000000', 'e2c00000-0000-4000-8000-000000000003', 'e2b00000-0000-4000-8000-000000000001')
on conflict do nothing;

insert into public.branch_managers (tenant_id, branch_id, staff_id) values
  ('e2000000-0000-4000-8000-000000000000', 'e2b00000-0000-4000-8000-000000000001', 'e2c00000-0000-4000-8000-000000000003')
on conflict do nothing;

commit;
