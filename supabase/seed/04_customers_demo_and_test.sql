-- Seed: customers module. Tier C (Phase 1 Tier C list item 16, seed script).
-- Safe to run more than once: fixed ids, "on conflict do nothing".
-- Demo rows for Demo Healthcare (tenant A), and rows for the separation test tenant (tenant B) so
-- the two-tenant tests have something to probe in every customer table.
-- Names and numbers are made up. The full India pin code list is loaded by
-- scripts/load-pincode-centres.mjs, not by this seed; a few Kochi pin codes are here for the demo.
-- Standard 6.1 §14 (DL-3662): the whole file runs in one transaction; an error leaves nothing half-loaded.
begin;

insert into public.pincode_centres (pin_code, latitude, longitude, district, state) values
  ('682001', 9.966700, 76.242700, 'Ernakulam', 'Kerala'),
  ('682002', 9.954500, 76.258900, 'Ernakulam', 'Kerala'),
  ('682011', 9.981700, 76.285200, 'Ernakulam', 'Kerala'),
  ('682016', 9.976400, 76.289300, 'Ernakulam', 'Kerala'),
  ('682017', 10.002400, 76.296800, 'Ernakulam', 'Kerala'),
  ('682020', 9.968100, 76.318700, 'Ernakulam', 'Kerala'),
  ('682024', 10.028100, 76.308600, 'Ernakulam', 'Kerala'),
  ('682025', 10.010600, 76.311800, 'Ernakulam', 'Kerala'),
  ('560001', 12.976600, 77.599300, 'Bengaluru Urban', 'Karnataka')
on conflict (pin_code) do nothing;

-- Tenant A: Demo Healthcare
insert into public.flag_types (id, tenant_id, name, tone, sort_order) values
  ('d1f10000-0000-4000-8000-000000000001', 'd1000000-0000-4000-8000-000000000000', 'VIP', 'brand', 1),
  ('d1f10000-0000-4000-8000-000000000002', 'd1000000-0000-4000-8000-000000000000', 'Difficult address', 'warn', 2),
  ('d1f10000-0000-4000-8000-000000000003', 'd1000000-0000-4000-8000-000000000000', 'Do not deliver after 8 PM', 'danger', 3)
on conflict do nothing;

insert into public.customers (id, tenant_id, mobile, name, gender, preferred_branch_id, source) values
  ('d1d00000-0000-4000-8000-000000000001', 'd1000000-0000-4000-8000-000000000000', '9811100001', 'Anita Varghese', 'female',
   'd1b00000-0000-4000-8000-000000000001', 'phone'),
  ('d1d00000-0000-4000-8000-000000000002', 'd1000000-0000-4000-8000-000000000000', '9811100002', 'Rahul Menon', 'male',
   'd1b00000-0000-4000-8000-000000000001', 'whatsapp'),
  ('d1d00000-0000-4000-8000-000000000003', 'd1000000-0000-4000-8000-000000000000', '9811100003', 'Fathima Rasheed', 'female',
   'd1b00000-0000-4000-8000-000000000002', 'walk_in')
on conflict do nothing;

insert into public.customer_addresses (id, tenant_id, customer_id, label, address_text, landmark, pin_code, map_link, is_default) values
  ('d1d10000-0000-4000-8000-000000000001', 'd1000000-0000-4000-8000-000000000000', 'd1d00000-0000-4000-8000-000000000001',
   'home', '22 Rose Lane, Kadavanthra', 'Near the temple', '682020', 'https://maps.google.com/?q=9.966210,76.299310', true),
  ('d1d10000-0000-4000-8000-000000000002', 'd1000000-0000-4000-8000-000000000000', 'd1d00000-0000-4000-8000-000000000002',
   'home', '5 Hill View Flats, Edappally', null, '682024', null, true),
  ('d1d10000-0000-4000-8000-000000000003', 'd1000000-0000-4000-8000-000000000000', 'd1d00000-0000-4000-8000-000000000003',
   'home', '14 Market Road', null, '682002', null, true)
on conflict do nothing;

insert into public.customer_notes (id, tenant_id, customer_id, body) values
  ('d1d20000-0000-4000-8000-000000000001', 'd1000000-0000-4000-8000-000000000000', 'd1d00000-0000-4000-8000-000000000001',
   'Prefers a call before the visit.')
on conflict do nothing;

insert into public.customer_flags (id, tenant_id, customer_id, flag_type_id) values
  ('d1d30000-0000-4000-8000-000000000001', 'd1000000-0000-4000-8000-000000000000', 'd1d00000-0000-4000-8000-000000000001',
   'd1f10000-0000-4000-8000-000000000001')
on conflict do nothing;

-- Tenant B: Separation Test (used only by the two-tenant tests)
insert into public.flag_types (id, tenant_id, name) values
  ('e2f10000-0000-4000-8000-000000000001', 'e2000000-0000-4000-8000-000000000000', 'Test flag')
on conflict do nothing;

insert into public.customers (id, tenant_id, mobile, name, preferred_branch_id, source) values
  -- Same mobile as a Demo Healthcare customer: allowed, because it is another tenant.
  ('e2d00000-0000-4000-8000-000000000001', 'e2000000-0000-4000-8000-000000000000', '9811100001', 'Test Customer B',
   'e2b00000-0000-4000-8000-000000000001', 'phone')
on conflict do nothing;

insert into public.customer_addresses (id, tenant_id, customer_id, address_text, pin_code, is_default) values
  ('e2d10000-0000-4000-8000-000000000001', 'e2000000-0000-4000-8000-000000000000', 'e2d00000-0000-4000-8000-000000000001',
   '1 Test Street', '560001', true)
on conflict do nothing;

insert into public.customer_notes (id, tenant_id, customer_id, body) values
  ('e2d20000-0000-4000-8000-000000000001', 'e2000000-0000-4000-8000-000000000000', 'e2d00000-0000-4000-8000-000000000001',
   'Test note B')
on conflict do nothing;

insert into public.customer_flags (id, tenant_id, customer_id, flag_type_id) values
  ('e2d30000-0000-4000-8000-000000000001', 'e2000000-0000-4000-8000-000000000000', 'e2d00000-0000-4000-8000-000000000001',
   'e2f10000-0000-4000-8000-000000000001')
on conflict do nothing;

commit;
