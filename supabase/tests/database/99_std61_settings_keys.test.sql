-- Standard 6.1 §8.5/§8.6: every Settings screen has its own keys (settings.<screen>.<action>).
-- Additive: the Owner and the key that already gave a screen keep it; a screen's own key gives
-- that screen only. Thread B of the standard 6.1 build, DL-3240..3249, cards TC-P10M6-01..03.
begin;
\ir _fixtures.psql

select plan(24);

\set r_stages '''d1e00000-0000-4000-8000-0000000005b1'''
\set r_old '''d1e00000-0000-4000-8000-0000000005b2'''
\set r_book '''d1e00000-0000-4000-8000-0000000005b3'''
\set u_stages '''d1c00000-0000-4000-8000-0000000005c1'''
\set u_old '''d1c00000-0000-4000-8000-0000000005c2'''
\set u_book '''d1c00000-0000-4000-8000-0000000005c3'''

insert into public.roles (id, tenant_id, name) values
  (:r_stages, :tenant_a, 'Stages and vouchers'),
  (:r_old, :tenant_a, 'Company settings'),
  (:r_book, :tenant_a, 'Booking and pay rules');
insert into public.role_permissions (tenant_id, role_id, permission_key, scope) values
  (:tenant_a, :r_stages, 'settings.stages.view', 'full'),
  (:tenant_a, :r_stages, 'settings.stages.manage', 'full'),
  (:tenant_a, :r_stages, 'settings.vouchers.view', 'full'),
  (:tenant_a, :r_old, 'access.manage_settings', 'full'),
  (:tenant_a, :r_book, 'settings.booking_rules.view', 'full'),
  (:tenant_a, :r_book, 'settings.booking_rules.manage', 'full'),
  (:tenant_a, :r_book, 'settings.incentive_rules.view', 'full');
insert into public.staff_profiles (id, tenant_id, full_name, username, mobile, role_id) values
  (:u_stages, :tenant_a, 'Stage Keeper', 'demo.stagekeep', '9000000591', :r_stages),
  (:u_old, :tenant_a, 'Settings Keeper', 'demo.setkeep', '9000000592', :r_old),
  (:u_book, :tenant_a, 'Booking Keeper', 'demo.bookkeep', '9000000593', :r_book);
insert into public.staff_branches (tenant_id, staff_id, branch_id)
select :tenant_a, s, :a_branch_parent from unnest(array[:u_stages, :u_old, :u_book]::uuid[]) s;
insert into auth.users (id, email) values (:u_stages, 'stagekeep@test.invalid'), (:u_old, 'setkeep@test.invalid'),
  (:u_book, 'bookkeep@test.invalid');
update public.staff_profiles set user_id = id where id in (:u_stages, :u_old, :u_book);

create function pg_temp.as_user(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;
create function pg_temp.rows_changed(p_user uuid, p_sql text) returns int
language plpgsql as $$
declare v int;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql;
  get diagnostics v = row_count;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

-- ======================================================================== the keys
select is((select count(*)::int from public.permission_keys where module = 'settings' and key !~ '^settings\.[a-z_]+\.(view|manage|delete)$'), 0,
  'every Settings key is settings.<screen>.<view|manage|delete>');
select ok(exists (select 1 from public.permission_keys where key = 'settings.stages.delete')
          and not exists (select 1 from public.permission_keys where key = 'settings.delay_alerts.delete'),
  'list screens have Delete, rule screens do not (§8.5 table)');
select is((select count(*)::int from public.role_permissions rp join public.roles r on r.id = rp.role_id
           where rp.permission_key like 'settings.%' and r.base_key is distinct from 'owner'
             and r.id not in (:r_stages, :r_old, :r_book)), 0,
  'no role but the Owner''s (which always holds everything) was given a Settings key: nobody gains anything');
select ok(not has_function_privilege('anon', 'app.may_setting(text, text, boolean)', 'execute'),
  'signed-out visitors cannot ask');
-- §22 (main's 20261213100000): an AI app acts with the person's own permissions; the old per-key
-- AI filter is gone. The AI Assistant screen keeps its own two keys (not a settings.* key yet).
select ok((select count(*) from public.permission_keys where key in ('ai_assistant.view', 'ai_assistant.manage')) = 2
          and not exists (select 1 from public.permission_keys where key like 'settings.ai_assistant.%'),
  'the AI Assistant screen is opened by its own §22 keys, not a Settings key');

-- ======================================================================== may_setting
select is(pg_temp.as_user(:a_owner, $$select app.may_setting('stages', 'delete')$$), 'true', 'the Owner may use every screen');
select is(pg_temp.as_user(:u_old, $$select app.may_setting('stages', 'delete')$$), 'true',
  'Company settings still gives every screen it gave (nobody loses access)');
select is(pg_temp.as_user(:u_old, $$select app.may_setting('booking_rules', 'manage', false)$$), 'false',
  'but not the parts that were the Owner''s alone');
select is(pg_temp.as_user(:u_stages, $$select app.may_setting('stages', 'manage')$$), 'true', 'a screen''s own key gives that screen');
select is(pg_temp.as_user(:u_stages, $$select app.may_setting('workspaces', 'view')$$), 'false', 'and no other');
select is(pg_temp.as_user(:u_stages, $$select app.may_setting('stages', 'delete')$$), 'false', 'nor Delete without its key');
select is(pg_temp.as_user(:a_field1, $$select app.may_setting('stages', 'view')$$), 'false', 'field staff get nothing');

-- ======================================================================== the database honours them
select cmp_ok(pg_temp.rows_changed(:u_stages, format($$update public.workspace_stages set sort_order = sort_order where tenant_id = %L$$, :tenant_a)), '>', 0,
  'Stages Create/Edit alone may change stages (row rule)');
select is(pg_temp.rows_changed(:u_stages, format($$update public.workspaces set sort_order = sort_order where tenant_id = %L$$, :tenant_a)), 0,
  'but not workspaces');
select is(pg_temp.rows_changed(:u_stages, format($$update public.workspace_stages set sort_order = sort_order where tenant_id = %L$$, :tenant_b)), 0,
  'and never another company''s stages');
select cmp_ok(pg_temp.rows_changed(:u_old, format($$update public.workspaces set sort_order = sort_order where tenant_id = %L$$, :tenant_a)), '>', 0,
  'Company settings still changes workspaces');
select isnt(pg_temp.as_user(:u_stages, 'select public.voucher_list()::text'), null, 'Vouchers View opens the voucher list');
select is(pg_temp.as_user(:u_old, 'select public.voucher_list()::text'), null, 'which Company settings never gave');
select is(pg_temp.as_user(:u_book, $$select (public.booking_settings() ->> 'is_owner')$$), 'true',
  'Booking rules Create/Edit gives the booking screen''s company part too');
select is(pg_temp.as_user(:u_old, $$select (public.booking_settings() ->> 'is_owner')$$), 'false',
  'which stays the Owner''s for Company settings holders, as before');
select isnt(pg_temp.as_user(:u_book, 'select public.earnings_rules()::text'), null, 'Incentive rules View opens the rules list');
select is(pg_temp.as_user(:u_stages, 'select public.earnings_rules()::text'), null, 'and nobody else''s key does');

-- ======================================================================== guards for later changes
select ok((select bool_and(p.prosrc like '%may_setting%') from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname || '.' || p.proname in ('app.booking_branch_link', 'app.delay_save_settings', 'public.delete_payment_mode',
             'app.staff_doc_type_save', 'app.field_extras_checklist_save', 'app.complaints_save_settings', 'app.points_save_settings',
             'app.referrals_save_settings', 'app.offers_save_settings', 'app.membership_save_package', 'app.voucher_save',
             'app.earnings_save_rule')),
  'the moved saves still ask app.may_setting (keep it in any redefinition)');
select is((select count(*)::int from pg_policies where schemaname = 'public' and cmd in ('INSERT', 'UPDATE')
           and tablename in ('workspaces', 'workspace_stages', 'workspace_custom_fields', 'quick_entry_buttons', 'transport_options',
                             'message_templates', 'payment_modes', 'flag_types', 'vehicles', 'external_drivers')
           and coalesce(with_check, qual) not like '%may_setting%'), 0,
  'the moved tables'' write rules still ask app.may_setting');

select * from finish();
rollback;
