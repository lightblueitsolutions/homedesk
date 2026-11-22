-- P1 core 7/7: permission keys, the default permission table for built-in roles, and tenant creation.
-- Tier C (roles and default permission table: Phase 1 Tier C list item 5).

insert into public.permission_keys (key, module, sort_order) values
  ('jobs.create_first_entry',      'jobs',      10),
  ('jobs.view_queue',              'jobs',      20),
  ('jobs.move_stage',              'jobs',      30),
  ('jobs.approve_verification',    'jobs',      40),
  ('jobs.dispatch',                'jobs',      50),
  ('jobs.cancel',                  'jobs',      60),
  ('jobs.approve_cancellation',    'jobs',      70),
  ('jobs.edit_completed',          'jobs',      80),
  ('money.record_payment',         'money',     90),
  ('money.make_correction',        'money',    100),
  ('money.receive_handover',       'money',    110),
  ('money.view_all_cash',          'money',    120),
  ('money.close_day',              'money',    130),
  ('customers.view',               'customers', 140),
  ('customers.edit',               'customers', 150),
  ('customers.remove_flag',        'customers', 160),
  ('customers.change_mobile',      'customers', 170),
  ('customers.merge',              'customers', 180),
  ('customers.anonymise',          'customers', 190),
  ('customers.import',             'customers', 200),
  ('access.manage_staff',          'access',    210),
  ('access.unblock_accounts',      'access',    220),
  ('access.issue_reset_links',     'access',    230),
  ('earnings.manage_rules',        'earnings',  240),
  ('earnings.approve',             'earnings',  250),
  ('earnings.mark_settled',        'earnings',  260),
  ('earnings.view_own',            'earnings',  270),
  ('access.manage_settings',       'access',    280),
  ('field.manage_vehicles',        'field',     290),
  ('messaging.view_ratings',       'messaging', 300),
  ('access.view_activity_log',     'access',    310),
  ('jobs.restore_recycle_bin',     'jobs',      320),
  ('access.all_branches',          'access',    330)
on conflict (key) do nothing;

-- The default permission table (Phase 1 section 4.6) as data. The Owner is not listed: the Owner
-- always has everything. "Branch" cells are 'full' here because branch scope is enforced
-- separately for everyone without "See all branches" (access.all_branches).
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
    ('field_staff', 'earnings.view_own', 'full')
$$;

comment on function app.default_role_grants() is
  'Phase 1 section 4.6 default permission table for built-in roles (Owner has everything implicitly).';

-- Creates the built-in roles of a tenant with their default permissions. Safe to run twice.
create or replace function app.create_builtin_roles(p_tenant_id uuid) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role record;
begin
  for v_role in
    select * from (values
      ('owner', 'Owner', false),
      ('branch_manager', 'Branch Manager', false),
      ('receptionist', 'Receptionist', false),
      ('cashier', 'Cashier', false),
      ('verifier', 'Verifier', false),
      ('field_staff', 'Field Staff', false)
    ) as r(base_key, name, is_driver)
  loop
    insert into public.roles (tenant_id, name, base_key, is_built_in, is_driver)
    values (p_tenant_id, v_role.name, v_role.base_key, true, v_role.is_driver)
    on conflict do nothing;
  end loop;

  -- Owner: every key, shown as granted in the role screen.
  insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
  select p_tenant_id, r.id, pk.key, 'full'
  from public.roles r cross join public.permission_keys pk
  where r.tenant_id = p_tenant_id and r.is_built_in and r.base_key = 'owner'
  on conflict (role_id, permission_key) do nothing;

  insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
  select p_tenant_id, r.id, g.permission_key, g.scope
  from app.default_role_grants() g
  join public.roles r on r.tenant_id = p_tenant_id and r.is_built_in and r.base_key = g.base_key
  on conflict (role_id, permission_key) do nothing;
end;
$$;

comment on function app.create_builtin_roles(uuid) is 'Creates built-in roles and default permissions for a tenant. Idempotent.';

-- Creates a tenant with its settings and built-in roles. Used by the seed now and by tenant
-- onboarding in Phase 4. Server-side only. Safe to run twice with the same id.
create or replace function app.create_tenant(
  p_tenant_id               uuid,
  p_legal_name              text,
  p_display_name            text,
  p_currency_code           text default 'INR',
  p_time_zone               text default 'Asia/Kolkata',
  p_phone_country_code      text default '+91',
  p_customer_label_singular text default 'Customer',
  p_customer_label_plural   text default 'Customers'
) returns uuid
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.tenants (id, legal_name, display_name)
  values (p_tenant_id, p_legal_name, coalesce(p_display_name, p_legal_name))
  on conflict (id) do nothing;

  insert into public.tenant_settings
    (tenant_id, currency_code, time_zone, phone_country_code, customer_label_singular, customer_label_plural)
  values
    (p_tenant_id, p_currency_code, p_time_zone, p_phone_country_code, p_customer_label_singular, p_customer_label_plural)
  on conflict (tenant_id) do nothing;

  perform app.create_builtin_roles(p_tenant_id);
  return p_tenant_id;
end;
$$;

comment on function app.create_tenant(uuid, text, text, text, text, text, text, text) is
  'Creates a tenant, its settings and its built-in roles. Server-side only. Idempotent.';

-- ---------------------------------------------------------------------------
-- Lock down every app function (Postgres lets everyone run new functions by default), then grant
-- back only the helpers that policies and guards call as the signed-in user.
-- ---------------------------------------------------------------------------

revoke execute on all functions in schema app from public, anon, authenticated;
grant execute on function
  app.is_untrusted(),
  app.current_staff_id(),
  app.current_tenant_id(),
  app.is_super_admin(),
  app.is_owner(),
  app.permission_scope(text),
  app.has_permission(text),
  app.visible_branch_ids(),
  app.can_see_branch(uuid),
  app.manages_branch(uuid),
  app.can_see_staff(uuid),
  app.generate_organisation_id(),
  app.is_elevated_role(uuid)
to authenticated;
grant execute on all functions in schema app to service_role;
