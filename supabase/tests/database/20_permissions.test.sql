-- Gate G7 (database half): the default permission table of Phase 1 section 4.6 is a fixture.
-- For every permission key and every built-in role, the permission must be granted (with the right
-- scope) or refused exactly as the table says. Also branch scope (section 4.8).
-- The server-route half of G7 arrives with the login module, once users can sign in.
begin;
\ir _fixtures.psql

-- Section 4.6, typed in independently of the migration. Columns: BM, RC, CA, VE, FS.
-- Y = yes, B = branch (yes, limited to the user's branches), O = own jobs, V = verification stage only, - = no.
-- The Owner has every permission.
create temp table expected_matrix (permission_key text primary key, cells text not null);
insert into expected_matrix values
  ('jobs.create_first_entry',   'YYY-Y'),
  ('jobs.view_queue',           'YYYY-'),
  ('jobs.move_stage',           'YY-VO'),
  ('jobs.approve_verification', 'Y--Y-'),
  ('jobs.dispatch',             'YY---'),
  ('jobs.cancel',               'YYY-O'),
  ('jobs.approve_cancellation', 'Y----'),
  ('jobs.edit_completed',       'Y----'),
  ('money.record_payment',      'YYY-O'),
  ('money.make_correction',     'Y-Y--'),
  ('money.receive_handover',    'YYY--'),
  ('money.view_all_cash',       'Y-Y--'),
  ('money.close_day',           'Y-Y--'),
  ('customers.view',            'YYYYO'),
  ('customers.edit',            'YYY--'),
  ('customers.remove_flag',     'Y----'),
  ('customers.change_mobile',   'Y----'),
  ('customers.merge',           'Y----'),
  ('customers.anonymise',       '-----'),
  ('customers.import',          'Y----'),
  ('access.manage_staff',       'B----'),
  ('access.unblock_accounts',   'B----'),
  ('access.issue_reset_links',  'B----'),
  ('earnings.manage_rules',     '-----'),
  ('earnings.approve',          'Y----'),
  ('earnings.mark_settled',     'Y-Y--'),  -- DL-3206: Branch Managers settle too
  ('earnings.view_own',         'YYYYY'),
  ('access.manage_settings',    '-----'),
  ('field.manage_vehicles',     'Y----'),
  -- "Per tenant rating visibility setting": by-role default assumed Owner and Branch Manager (DL-016).
  ('messaging.view_ratings',    'Y----'),
  ('access.view_activity_log',  'B----'),
  ('jobs.restore_recycle_bin',  'B----'),
  -- "See all branches" (DL-014): Owner only.
  ('access.all_branches',       '-----'),
  -- Branch formats (standard 3.4, DL-2768): Owner only by default; given to a custom role.
  ('access.branch_formats',     '-----'),
  -- Activity log download (standard 10.3, DL-2924): Owner only by default; given to a custom role.
  ('access.export_activity_log', '-----'),
  -- Phase 2 section 12 (DL-201). Owner-only rows are '-----': the Owner has every key.
  ('leads.work_own',                   'YY---'),
  ('leads.import_assign',              'Y----'),
  ('jobs.manage_recurring',            'YY---'),
  ('money.set_pay_later_limits',       'Y----'),
  ('earnings.manage_payment_profiles', '-----'),
  ('earnings.settle_driver_payouts',   'Y-Y--'),
  ('insights.view_reports',            'Y----'),
  ('insights.view_money_reports',      'Y-Y--'),
  -- Standard 6.1 per-report keys (DL-3204): no built-in role holds them; "View reports" covers all.
  ('reports.points.view',              '-----'),
  ('reports.points.export',            '-----'),
  ('reports.vouchers.view',            '-----'),
  ('reports.vouchers.export',          '-----'),
  ('reports.campaigns.view',           '-----'),
  ('reports.campaigns.export',         '-----'),
  ('insights.export_data',             '-----'),
  ('insights.reconciliation_upload',   'Y-Y--'),
  -- Dashboard (DL-350): no built-in role gets these keys; the Owner has them and gives them to a
  -- custom role. Branch managers see their own branches' dashboard by being managers, not by key.
  ('insights.view_dashboard',   '-----'),
  ('insights.compare_branches', '-----'),
  -- AI Assistant (standard 6.1 §22.4, DL-3903): no built-in role has these; the Owner always does
  -- and gives them to a role in Role Master. Who may connect an AI is the role's own AI assistant
  -- setting (roles.ai_assistant), not a permission key.
  ('ai_assistant.view',   '-----'),
  ('ai_assistant.manage', '-----'),
  -- Phase 3 section 16a (DL-903). Owner-only rows are '-----': the Owner has every key and may give
  -- them to a custom role. "Send announcements" for a branch manager is their branches ('B').
  ('loyalty.manage_settings',        '-----'),
  ('loyalty.redeem_points',          'YYY-O'),
  ('loyalty.manage_vouchers',        '-----'),
  ('customers.set_vip',              'Y----'),
  ('loyalty.sell_membership',        'YYY--'),
  ('customers.manage_free_delivery', 'Y----'),
  ('loyalty.approve_compensation',   'Y----'),
  ('jobs.manage_complaints',         'YY---'),
  ('access.view_staff_documents',    '-----'),
  ('messaging.send_announcements',   'B----'),
  -- Standard 6.1 §8.5 (DL-3240): every Settings screen's own keys. No built-in role gets them; the
  -- Owner has every key, and a role keeps the screens its older keys (Company settings...) gave.
  ('settings.templates.view', '-----'),
  ('settings.templates.manage', '-----'),
  ('settings.templates.delete', '-----'),
  ('settings.payment_modes.view', '-----'),
  ('settings.payment_modes.manage', '-----'),
  ('settings.payment_modes.delete', '-----'),
  ('settings.staff_document_types.view', '-----'),
  ('settings.staff_document_types.manage', '-----'),
  ('settings.staff_document_types.delete', '-----'),
  ('settings.workspaces.view', '-----'),
  ('settings.workspaces.manage', '-----'),
  ('settings.workspaces.delete', '-----'),
  ('settings.custom_fields.view', '-----'),
  ('settings.custom_fields.manage', '-----'),
  ('settings.custom_fields.delete', '-----'),
  ('settings.stages.view', '-----'),
  ('settings.stages.manage', '-----'),
  ('settings.stages.delete', '-----'),
  ('settings.external_drivers.view', '-----'),
  ('settings.external_drivers.manage', '-----'),
  ('settings.external_drivers.delete', '-----'),
  ('settings.photo_checklist.view', '-----'),
  ('settings.photo_checklist.manage', '-----'),
  ('settings.photo_checklist.delete', '-----'),
  ('settings.vehicles.view', '-----'),
  ('settings.vehicles.manage', '-----'),
  ('settings.vehicles.delete', '-----'),
  ('settings.customer_flags.view', '-----'),
  ('settings.customer_flags.manage', '-----'),
  ('settings.customer_flags.delete', '-----'),
  ('settings.memberships.view', '-----'),
  ('settings.memberships.manage', '-----'),
  ('settings.memberships.delete', '-----'),
  ('settings.vouchers.view', '-----'),
  ('settings.vouchers.manage', '-----'),
  ('settings.vouchers.delete', '-----'),
  ('settings.booking_rules.view', '-----'),
  ('settings.booking_rules.manage', '-----'),
  ('settings.complaint_rules.view', '-----'),
  ('settings.complaint_rules.manage', '-----'),
  ('settings.delay_alerts.view', '-----'),
  ('settings.delay_alerts.manage', '-----'),
  ('settings.order_uploads.view', '-----'),
  ('settings.order_uploads.manage', '-----'),
  ('settings.quick_entry.view', '-----'),
  ('settings.quick_entry.manage', '-----'),
  ('settings.transport.view', '-----'),
  ('settings.transport.manage', '-----'),
  ('settings.delivery_offers.view', '-----'),
  ('settings.delivery_offers.manage', '-----'),
  ('settings.incentive_rules.view', '-----'),
  ('settings.incentive_rules.manage', '-----'),
  ('settings.loyalty.view', '-----'),
  ('settings.loyalty.manage', '-----'),
  ('settings.referrals.view', '-----'),
  ('settings.referrals.manage', '-----');

create temp table role_users (role_label text, col int, user_id uuid);
insert into role_users values
  ('Branch Manager', 1, :a_manager),
  ('Receptionist', 2, :a_reception),
  ('Cashier', 3, :a_cashier),
  ('Verifier', 4, :a_verifier),
  ('Field Staff', 5, :a_field1),
  ('Delivery driver (copy of Field Staff)', 5, :a_field2);

create temp table expected as
  select ru.role_label, ru.user_id, m.permission_key,
         case substr(m.cells, ru.col, 1)
           when 'Y' then 'full' when 'B' then 'full' when 'O' then 'own' when 'V' then 'verification_only'
         end as scope
  from role_users ru cross join expected_matrix m
  union all
  select 'Owner', :a_owner::uuid, m.permission_key, 'full' from expected_matrix m;

-- What the database says, asked as each user.
create function pg_temp.actual_scope(p_user uuid, p_key text) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  v := app.permission_scope(p_key);
  perform set_config('role', 'none', true);
  return v;
end;
$$;

select plan(
    2
  + (select count(*)::int from expected)
  + 10
);

select is_empty($$ select key from public.permission_keys except select permission_key from expected_matrix $$,
  'every permission key in the database is in the fixture');
select is_empty($$ select permission_key from expected_matrix except select key from public.permission_keys $$,
  'every permission key in the fixture exists in the database');

select is(pg_temp.actual_scope(e.user_id, e.permission_key), e.scope,
          format('%s: %s is %s', e.role_label, e.permission_key, coalesce(e.scope, 'refused')))
from expected e order by e.role_label, e.permission_key;

-- Branch scope. Add a second top-level branch C that nobody but the Owner is linked to.
insert into public.branches (id, tenant_id, name, trade_name, type_label, address, pin_code, phone)
values ('d1b00000-0000-4000-8000-0000000000c3', :tenant_a, 'Branch C', 'Demo', 'Clinic', 'C Road, Kochi', '682009', '4840000003');
insert into public.staff_profiles (id, tenant_id, full_name, username, mobile, role_id)
select 'd1c00000-0000-4000-8000-0000000000c1', :tenant_a, 'Staff Of C', 'test.staffc', '9000000099', r.id
from public.roles r where r.tenant_id = :tenant_a and r.base_key = 'receptionist';
insert into public.staff_branches (tenant_id, staff_id, branch_id)
values (:tenant_a, 'd1c00000-0000-4000-8000-0000000000c1', 'd1b00000-0000-4000-8000-0000000000c3');

create function pg_temp.visible_branches(p_user uuid) returns text[]
language plpgsql as $$
declare v text[];
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  select array_agg(name order by name) into v from public.branches;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

select is(pg_temp.visible_branches(:a_owner), array['Branch C', 'Central Clinic', 'North Collection Centre'],
  'Owner sees every branch');
select is(pg_temp.visible_branches(:a_manager), array['Central Clinic', 'North Collection Centre'],
  'parent branch manager sees their branch and its child, not branch C');
select is(pg_temp.visible_branches(:a_reception), array['Central Clinic'],
  'receptionist sees only the branch they work in');
select is(pg_temp.visible_branches(:a_field1), array['Central Clinic', 'North Collection Centre'],
  'field staff see the branches they work in');

select pg_temp.login_as(:a_manager);
set local role authenticated;
select is((select count(*) from public.staff_profiles where id = 'd1c00000-0000-4000-8000-0000000000c1'), 0::bigint,
  'branch manager cannot see staff of a branch they are not assigned to');
select throws_ok($$ insert into public.staff_branches (tenant_id, staff_id, branch_id)
                    values ('d1000000-0000-4000-8000-000000000000', 'd1c00000-0000-4000-8000-000000000003',
                            'd1b00000-0000-4000-8000-0000000000c3') $$,
  '42501', null, 'branch manager cannot add staff to a branch they do not manage');
select is((select count(*) from public.staff_profiles where id = 'd1c00000-0000-4000-8000-000000000006'), 1::bigint,
  'branch manager sees staff of their branches');
select is((select count(*) from public.activity_log where branch_id = 'd1b00000-0000-4000-8000-0000000000c3'), 0::bigint,
  'branch manager does not see activity of branch C');
reset role;

select pg_temp.login_as(:a_owner);
set local role authenticated;
select ok((select count(*) from public.activity_log where branch_id = 'd1b00000-0000-4000-8000-0000000000c3') > 0,
  'Owner sees activity of every branch');
reset role;

-- Acceptance 4.8: a custom role copied from Receptionist with "Dispatch jobs" switched off cannot dispatch.
select pg_temp.login_as(:a_owner);
set local role authenticated;
insert into public.roles (id, tenant_id, name, copied_from_role_id)
select 'd1e00000-0000-4000-8000-0000000000d1', :tenant_a, 'Reception (no dispatch)', r.id
from public.roles r where r.tenant_id = :tenant_a and r.base_key = 'receptionist';
insert into public.role_permissions (tenant_id, role_id, permission_key, scope, is_granted)
select :tenant_a, 'd1e00000-0000-4000-8000-0000000000d1', rp.permission_key, rp.scope, rp.permission_key <> 'jobs.dispatch'
from public.role_permissions rp join public.roles r on r.id = rp.role_id
where r.tenant_id = :tenant_a and r.base_key = 'receptionist';
reset role;
insert into auth.users (id, email) values ('d1c00000-0000-4000-8000-0000000000d2', 'custom@test.invalid');
insert into public.staff_profiles (id, tenant_id, user_id, full_name, username, mobile, role_id)
values ('d1c00000-0000-4000-8000-0000000000d2', :tenant_a, 'd1c00000-0000-4000-8000-0000000000d2',
        'Custom Role User', 'test.custom', '9000000098', 'd1e00000-0000-4000-8000-0000000000d1');
select is(pg_temp.actual_scope('d1c00000-0000-4000-8000-0000000000d2', 'jobs.dispatch'), null,
  'custom role copied from Receptionist with Dispatch off cannot dispatch');

select * from finish();
rollback;
