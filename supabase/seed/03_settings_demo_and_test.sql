-- Seed: settings rows (P1-M2). Tier C (Phase 1 Tier C list item 16). Safe to run more than once.
-- Stages, message templates and transport options come from the database defaults.
-- Demo Healthcare gets a company vehicle and an external driver; the separation test tenant gets
-- one row of each so the two-tenant tests have something to probe. Words like "Auto-rickshaw" are data.
-- Standard 6.1 §14 (DL-3662): the whole file runs in one transaction; an error leaves nothing half-loaded.
begin;

insert into public.vehicles (id, tenant_id, name, vehicle_number) values
  ('d1f00000-0000-4000-8000-000000000001', 'd1000000-0000-4000-8000-000000000000', 'Delivery van', 'KL 07 AB 1234'),
  ('e2f00000-0000-4000-8000-000000000001', 'e2000000-0000-4000-8000-000000000000', 'Test van', 'KL 01 ZZ 0001')
on conflict do nothing;

insert into public.vehicle_branches (tenant_id, vehicle_id, branch_id) values
  ('d1000000-0000-4000-8000-000000000000', 'd1f00000-0000-4000-8000-000000000001', 'd1b00000-0000-4000-8000-000000000001'),
  ('e2000000-0000-4000-8000-000000000000', 'e2f00000-0000-4000-8000-000000000001', 'e2b00000-0000-4000-8000-000000000001')
on conflict do nothing;

insert into public.external_drivers (id, tenant_id, name, phone, vehicle_number, vehicle_type, notes) values
  ('d1f10000-0000-4000-8000-000000000001', 'd1000000-0000-4000-8000-000000000000', 'Demo Auto Driver', '9000000100', 'KL 07 CD 5678', 'Auto-rickshaw', 'Sample driver for tests.'),
  ('e2f10000-0000-4000-8000-000000000001', 'e2000000-0000-4000-8000-000000000000', 'Test External Driver', '9000000200', 'KL 01 YY 0002', 'Van', null)
on conflict do nothing;

insert into public.external_driver_branches (tenant_id, driver_id, branch_id) values
  ('d1000000-0000-4000-8000-000000000000', 'd1f10000-0000-4000-8000-000000000001', 'd1b00000-0000-4000-8000-000000000001'),
  ('e2000000-0000-4000-8000-000000000000', 'e2f10000-0000-4000-8000-000000000001', 'e2b00000-0000-4000-8000-000000000001')
on conflict do nothing;

-- Quick Entry buttons (their branch rows come from the default trigger) and custom fields.
insert into public.quick_entry_buttons (id, tenant_id, workspace_id, label, colour, icon, pre_filled_note, sort_order) values
  ('d1f20000-0000-4000-8000-000000000001', 'd1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000001', 'Repeat order', 'green', 'package', 'Repeat of the last order.', 1),
  ('e2f20000-0000-4000-8000-000000000001', 'e2000000-0000-4000-8000-000000000000', 'e2a00000-0000-4000-8000-000000000001', 'Test button', 'blue', 'zap', null, 1)
on conflict do nothing;

insert into public.workspace_custom_fields (id, tenant_id, workspace_id, label, field_type, options, required_before_stage_id, sort_order)
select 'd1f30000-0000-4000-8000-000000000001', 'd1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000001',
       'Prescription received', 'toggle', null, s.id, 1
from public.workspace_stages s where s.workspace_id = 'd1a00000-0000-4000-8000-000000000001' and s.tag = 'dispatched'
on conflict do nothing;

insert into public.workspace_custom_fields (id, tenant_id, workspace_id, label, field_type, options, sort_order) values
  ('d1f30000-0000-4000-8000-000000000002', 'd1000000-0000-4000-8000-000000000000', 'd1a00000-0000-4000-8000-000000000001', 'Delivery slot', 'dropdown', array['Morning', 'Afternoon', 'Evening'], 2),
  ('e2f30000-0000-4000-8000-000000000001', 'e2000000-0000-4000-8000-000000000000', 'e2a00000-0000-4000-8000-000000000001', 'Test note', 'text', null, 1)
on conflict do nothing;

-- Standard step 7 (DL-2761): the demo and test companies keep the word their screens and tests use,
-- "Branch". Only while the words are still the new-company default, so a word the Owner chose stays.
update public.tenant_settings
set branch_label_singular = 'Branch', branch_label_plural = 'Branches', branch_head_label = 'Branch head'
where tenant_id in ('d1000000-0000-4000-8000-000000000000', 'e2000000-0000-4000-8000-000000000000')
  and branch_label_singular = 'Location' and branch_label_plural = 'Locations'
  and branch_head_label = 'Location head';

-- Standard step 8 (DL-2868): new companies start with an 8-hour idle sign-out. The demo and test
-- companies keep the 30 minutes their hosted sandbox and tests use, only while still the default.
update public.tenant_settings
set idle_sign_out_minutes = 30
where tenant_id in ('d1000000-0000-4000-8000-000000000000', 'e2000000-0000-4000-8000-000000000000')
  and idle_sign_out_minutes = 480;

commit;
