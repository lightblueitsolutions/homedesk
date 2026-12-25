-- Standard 6.1 §8.5 and §8.6: every Settings screen has its own permission keys
-- (settings.<screen>.<view|manage|delete>), shown as rows of the Role Master grid.
-- Thread B of the standard 6.1 build, DL-3240..3249, cards TC-P10M6-01..03.
--
-- Additive: app.may_setting accepts the Owner, the screen's own key, or the key that already gave
-- the screen (app.settings_legacy_key). Nobody loses access and no role is changed. Only screens
-- whose database checks are moved here get keys (catalogue SETTINGS_WIRED); the others keep their
-- current keys until their saves move too.

-- ---------------------------------------------------------------------------------------------
-- 1. permission_keys accepts the "settings" module.
-- ---------------------------------------------------------------------------------------------
alter table public.permission_keys drop constraint permission_keys_module_check;
alter table public.permission_keys
  add constraint permission_keys_module_check check (module in ('platform', 'access', 'customers', 'jobs', 'field', 'money',
                                                                'loyalty', 'earnings', 'messaging', 'leads', 'insights', 'reports',
                                                                'settings', 'ai_assistant'));

-- ---------------------------------------------------------------------------------------------
-- 2. The catalogue from code (with app.may_setting and app.settings_legacy_key).
-- ---------------------------------------------------------------------------------------------
-- >>> GENERATED supabase/catalogue/permission_keys.sql
-- GENERATED from src/core/permissions/catalogue.ts by scripts/generate-permission-catalogue.ts.
-- Do not edit by hand: change the catalogue and run `npm run generate:permissions`.
-- Idempotent (standard 6.1): upsert every key, then remove keys no longer in code, assignments first.

insert into public.permission_keys (key, module, sort_order) values
  ('jobs.view_queue', 'jobs', 10),
  ('jobs.create_first_entry', 'jobs', 20),
  ('jobs.move_stage', 'jobs', 30),
  ('jobs.cancel', 'jobs', 40),
  ('jobs.approve_verification', 'jobs', 50),
  ('jobs.dispatch', 'jobs', 60),
  ('jobs.approve_cancellation', 'jobs', 70),
  ('jobs.edit_completed', 'jobs', 80),
  ('jobs.restore_recycle_bin', 'jobs', 90),
  ('jobs.manage_recurring', 'jobs', 100),
  ('jobs.manage_complaints', 'jobs', 110),
  ('leads.work_own', 'leads', 120),
  ('leads.import_assign', 'leads', 130),
  ('field.manage_vehicles', 'field', 140),
  ('customers.view', 'customers', 150),
  ('customers.edit', 'customers', 160),
  ('customers.anonymise', 'customers', 170),
  ('customers.import', 'customers', 180),
  ('customers.remove_flag', 'customers', 190),
  ('customers.change_mobile', 'customers', 200),
  ('customers.merge', 'customers', 210),
  ('customers.set_vip', 'customers', 220),
  ('customers.manage_free_delivery', 'customers', 230),
  ('money.view_all_cash', 'money', 240),
  ('money.record_payment', 'money', 250),
  ('money.make_correction', 'money', 260),
  ('money.receive_handover', 'money', 270),
  ('money.close_day', 'money', 280),
  ('money.set_pay_later_limits', 'money', 290),
  ('loyalty.manage_settings', 'loyalty', 300),
  ('loyalty.approve_compensation', 'loyalty', 310),
  ('loyalty.redeem_points', 'loyalty', 320),
  ('loyalty.sell_membership', 'loyalty', 330),
  ('loyalty.manage_vouchers', 'loyalty', 340),
  ('earnings.view_own', 'earnings', 350),
  ('earnings.approve', 'earnings', 360),
  ('earnings.manage_rules', 'earnings', 370),
  ('earnings.mark_settled', 'earnings', 380),
  ('earnings.manage_payment_profiles', 'earnings', 390),
  ('earnings.settle_driver_payouts', 'earnings', 400),
  ('access.manage_staff', 'access', 410),
  ('access.unblock_accounts', 'access', 420),
  ('access.issue_reset_links', 'access', 430),
  ('access.view_staff_documents', 'access', 440),
  ('messaging.view_ratings', 'messaging', 450),
  ('messaging.send_announcements', 'messaging', 460),
  ('access.manage_settings', 'access', 470),
  ('insights.view_dashboard', 'insights', 480),
  ('insights.compare_branches', 'insights', 490),
  ('insights.reconciliation_upload', 'insights', 500),
  ('access.all_branches', 'access', 510),
  ('access.branch_formats', 'access', 520),
  ('access.view_activity_log', 'access', 530),
  ('access.export_activity_log', 'access', 540),
  ('ai_assistant.view', 'ai_assistant', 550),
  ('ai_assistant.manage', 'ai_assistant', 560),
  ('insights.view_reports', 'insights', 570),
  ('insights.export_data', 'insights', 580),
  ('reports.points.view', 'reports', 590),
  ('reports.points.export', 'reports', 600),
  ('reports.vouchers.view', 'reports', 610),
  ('reports.vouchers.export', 'reports', 620),
  ('reports.campaigns.view', 'reports', 630),
  ('reports.campaigns.export', 'reports', 640),
  ('insights.view_money_reports', 'insights', 650),
  ('settings.templates.view', 'settings', 660),
  ('settings.templates.manage', 'settings', 670),
  ('settings.templates.delete', 'settings', 680),
  ('settings.payment_modes.view', 'settings', 690),
  ('settings.payment_modes.manage', 'settings', 700),
  ('settings.payment_modes.delete', 'settings', 710),
  ('settings.staff_document_types.view', 'settings', 720),
  ('settings.staff_document_types.manage', 'settings', 730),
  ('settings.staff_document_types.delete', 'settings', 740),
  ('settings.workspaces.view', 'settings', 750),
  ('settings.workspaces.manage', 'settings', 760),
  ('settings.workspaces.delete', 'settings', 770),
  ('settings.custom_fields.view', 'settings', 780),
  ('settings.custom_fields.manage', 'settings', 790),
  ('settings.custom_fields.delete', 'settings', 800),
  ('settings.stages.view', 'settings', 810),
  ('settings.stages.manage', 'settings', 820),
  ('settings.stages.delete', 'settings', 830),
  ('settings.external_drivers.view', 'settings', 840),
  ('settings.external_drivers.manage', 'settings', 850),
  ('settings.external_drivers.delete', 'settings', 860),
  ('settings.photo_checklist.view', 'settings', 870),
  ('settings.photo_checklist.manage', 'settings', 880),
  ('settings.photo_checklist.delete', 'settings', 890),
  ('settings.vehicles.view', 'settings', 900),
  ('settings.vehicles.manage', 'settings', 910),
  ('settings.vehicles.delete', 'settings', 920),
  ('settings.customer_flags.view', 'settings', 930),
  ('settings.customer_flags.manage', 'settings', 940),
  ('settings.customer_flags.delete', 'settings', 950),
  ('settings.memberships.view', 'settings', 960),
  ('settings.memberships.manage', 'settings', 970),
  ('settings.memberships.delete', 'settings', 980),
  ('settings.vouchers.view', 'settings', 990),
  ('settings.vouchers.manage', 'settings', 1000),
  ('settings.vouchers.delete', 'settings', 1010),
  ('settings.booking_rules.view', 'settings', 1020),
  ('settings.booking_rules.manage', 'settings', 1030),
  ('settings.complaint_rules.view', 'settings', 1040),
  ('settings.complaint_rules.manage', 'settings', 1050),
  ('settings.delay_alerts.view', 'settings', 1060),
  ('settings.delay_alerts.manage', 'settings', 1070),
  ('settings.order_uploads.view', 'settings', 1080),
  ('settings.order_uploads.manage', 'settings', 1090),
  ('settings.quick_entry.view', 'settings', 1100),
  ('settings.quick_entry.manage', 'settings', 1110),
  ('settings.transport.view', 'settings', 1120),
  ('settings.transport.manage', 'settings', 1130),
  ('settings.delivery_offers.view', 'settings', 1140),
  ('settings.delivery_offers.manage', 'settings', 1150),
  ('settings.incentive_rules.view', 'settings', 1160),
  ('settings.incentive_rules.manage', 'settings', 1170),
  ('settings.loyalty.view', 'settings', 1180),
  ('settings.loyalty.manage', 'settings', 1190),
  ('settings.referrals.view', 'settings', 1200),
  ('settings.referrals.manage', 'settings', 1210)
on conflict (key) do update
  set module = excluded.module, sort_order = excluded.sort_order
  where public.permission_keys.module is distinct from excluded.module
     or public.permission_keys.sort_order is distinct from excluded.sort_order;

delete from public.role_permissions where permission_key not in ('jobs.view_queue', 'jobs.create_first_entry', 'jobs.move_stage', 'jobs.cancel', 'jobs.approve_verification', 'jobs.dispatch', 'jobs.approve_cancellation', 'jobs.edit_completed', 'jobs.restore_recycle_bin', 'jobs.manage_recurring', 'jobs.manage_complaints', 'leads.work_own', 'leads.import_assign', 'field.manage_vehicles', 'customers.view', 'customers.edit', 'customers.anonymise', 'customers.import', 'customers.remove_flag', 'customers.change_mobile', 'customers.merge', 'customers.set_vip', 'customers.manage_free_delivery', 'money.view_all_cash', 'money.record_payment', 'money.make_correction', 'money.receive_handover', 'money.close_day', 'money.set_pay_later_limits', 'loyalty.manage_settings', 'loyalty.approve_compensation', 'loyalty.redeem_points', 'loyalty.sell_membership', 'loyalty.manage_vouchers', 'earnings.view_own', 'earnings.approve', 'earnings.manage_rules', 'earnings.mark_settled', 'earnings.manage_payment_profiles', 'earnings.settle_driver_payouts', 'access.manage_staff', 'access.unblock_accounts', 'access.issue_reset_links', 'access.view_staff_documents', 'messaging.view_ratings', 'messaging.send_announcements', 'access.manage_settings', 'insights.view_dashboard', 'insights.compare_branches', 'insights.reconciliation_upload', 'access.all_branches', 'access.branch_formats', 'access.view_activity_log', 'access.export_activity_log', 'ai_assistant.view', 'ai_assistant.manage', 'insights.view_reports', 'insights.export_data', 'reports.points.view', 'reports.points.export', 'reports.vouchers.view', 'reports.vouchers.export', 'reports.campaigns.view', 'reports.campaigns.export', 'insights.view_money_reports', 'settings.templates.view', 'settings.templates.manage', 'settings.templates.delete', 'settings.payment_modes.view', 'settings.payment_modes.manage', 'settings.payment_modes.delete', 'settings.staff_document_types.view', 'settings.staff_document_types.manage', 'settings.staff_document_types.delete', 'settings.workspaces.view', 'settings.workspaces.manage', 'settings.workspaces.delete', 'settings.custom_fields.view', 'settings.custom_fields.manage', 'settings.custom_fields.delete', 'settings.stages.view', 'settings.stages.manage', 'settings.stages.delete', 'settings.external_drivers.view', 'settings.external_drivers.manage', 'settings.external_drivers.delete', 'settings.photo_checklist.view', 'settings.photo_checklist.manage', 'settings.photo_checklist.delete', 'settings.vehicles.view', 'settings.vehicles.manage', 'settings.vehicles.delete', 'settings.customer_flags.view', 'settings.customer_flags.manage', 'settings.customer_flags.delete', 'settings.memberships.view', 'settings.memberships.manage', 'settings.memberships.delete', 'settings.vouchers.view', 'settings.vouchers.manage', 'settings.vouchers.delete', 'settings.booking_rules.view', 'settings.booking_rules.manage', 'settings.complaint_rules.view', 'settings.complaint_rules.manage', 'settings.delay_alerts.view', 'settings.delay_alerts.manage', 'settings.order_uploads.view', 'settings.order_uploads.manage', 'settings.quick_entry.view', 'settings.quick_entry.manage', 'settings.transport.view', 'settings.transport.manage', 'settings.delivery_offers.view', 'settings.delivery_offers.manage', 'settings.incentive_rules.view', 'settings.incentive_rules.manage', 'settings.loyalty.view', 'settings.loyalty.manage', 'settings.referrals.view', 'settings.referrals.manage');
delete from public.permission_keys where key not in ('jobs.view_queue', 'jobs.create_first_entry', 'jobs.move_stage', 'jobs.cancel', 'jobs.approve_verification', 'jobs.dispatch', 'jobs.approve_cancellation', 'jobs.edit_completed', 'jobs.restore_recycle_bin', 'jobs.manage_recurring', 'jobs.manage_complaints', 'leads.work_own', 'leads.import_assign', 'field.manage_vehicles', 'customers.view', 'customers.edit', 'customers.anonymise', 'customers.import', 'customers.remove_flag', 'customers.change_mobile', 'customers.merge', 'customers.set_vip', 'customers.manage_free_delivery', 'money.view_all_cash', 'money.record_payment', 'money.make_correction', 'money.receive_handover', 'money.close_day', 'money.set_pay_later_limits', 'loyalty.manage_settings', 'loyalty.approve_compensation', 'loyalty.redeem_points', 'loyalty.sell_membership', 'loyalty.manage_vouchers', 'earnings.view_own', 'earnings.approve', 'earnings.manage_rules', 'earnings.mark_settled', 'earnings.manage_payment_profiles', 'earnings.settle_driver_payouts', 'access.manage_staff', 'access.unblock_accounts', 'access.issue_reset_links', 'access.view_staff_documents', 'messaging.view_ratings', 'messaging.send_announcements', 'access.manage_settings', 'insights.view_dashboard', 'insights.compare_branches', 'insights.reconciliation_upload', 'access.all_branches', 'access.branch_formats', 'access.view_activity_log', 'access.export_activity_log', 'ai_assistant.view', 'ai_assistant.manage', 'insights.view_reports', 'insights.export_data', 'reports.points.view', 'reports.points.export', 'reports.vouchers.view', 'reports.vouchers.export', 'reports.campaigns.view', 'reports.campaigns.export', 'insights.view_money_reports', 'settings.templates.view', 'settings.templates.manage', 'settings.templates.delete', 'settings.payment_modes.view', 'settings.payment_modes.manage', 'settings.payment_modes.delete', 'settings.staff_document_types.view', 'settings.staff_document_types.manage', 'settings.staff_document_types.delete', 'settings.workspaces.view', 'settings.workspaces.manage', 'settings.workspaces.delete', 'settings.custom_fields.view', 'settings.custom_fields.manage', 'settings.custom_fields.delete', 'settings.stages.view', 'settings.stages.manage', 'settings.stages.delete', 'settings.external_drivers.view', 'settings.external_drivers.manage', 'settings.external_drivers.delete', 'settings.photo_checklist.view', 'settings.photo_checklist.manage', 'settings.photo_checklist.delete', 'settings.vehicles.view', 'settings.vehicles.manage', 'settings.vehicles.delete', 'settings.customer_flags.view', 'settings.customer_flags.manage', 'settings.customer_flags.delete', 'settings.memberships.view', 'settings.memberships.manage', 'settings.memberships.delete', 'settings.vouchers.view', 'settings.vouchers.manage', 'settings.vouchers.delete', 'settings.booking_rules.view', 'settings.booking_rules.manage', 'settings.complaint_rules.view', 'settings.complaint_rules.manage', 'settings.delay_alerts.view', 'settings.delay_alerts.manage', 'settings.order_uploads.view', 'settings.order_uploads.manage', 'settings.quick_entry.view', 'settings.quick_entry.manage', 'settings.transport.view', 'settings.transport.manage', 'settings.delivery_offers.view', 'settings.delivery_offers.manage', 'settings.incentive_rules.view', 'settings.incentive_rules.manage', 'settings.loyalty.view', 'settings.loyalty.manage', 'settings.referrals.view', 'settings.referrals.manage');

-- The reach each key may be given at (the catalogue's scopes).
create or replace function app.permission_scopes(p_key text)
returns text[]
language sql
immutable
set search_path = ''
as $$
  select case p_key
    when 'jobs.move_stage' then array['full', 'own', 'verification_only']
    when 'jobs.cancel' then array['full', 'own']
    when 'customers.view' then array['full', 'own']
    when 'money.record_payment' then array['full', 'own']
    when 'loyalty.redeem_points' then array['full', 'own']
    else array['full']
  end
$$;

-- The area each key belongs to (standard 6.4: a person can lose an area at one location).
create or replace function app.permission_area(p_key text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case p_key
    when 'jobs.view_queue' then 'jobs'
    when 'jobs.create_first_entry' then 'jobs'
    when 'jobs.move_stage' then 'jobs'
    when 'jobs.cancel' then 'jobs'
    when 'jobs.approve_verification' then 'jobs'
    when 'jobs.dispatch' then 'jobs'
    when 'jobs.approve_cancellation' then 'jobs'
    when 'jobs.edit_completed' then 'jobs'
    when 'jobs.restore_recycle_bin' then 'jobs'
    when 'jobs.manage_recurring' then 'jobs'
    when 'jobs.manage_complaints' then 'jobs'
    when 'leads.work_own' then 'leads'
    when 'leads.import_assign' then 'leads'
    when 'field.manage_vehicles' then 'field'
    when 'money.view_all_cash' then 'money'
    when 'money.record_payment' then 'money'
    when 'money.make_correction' then 'money'
    when 'money.receive_handover' then 'money'
    when 'money.close_day' then 'money'
    when 'money.set_pay_later_limits' then 'money'
    when 'loyalty.manage_settings' then 'loyalty'
    when 'loyalty.approve_compensation' then 'loyalty'
    when 'loyalty.redeem_points' then 'loyalty'
    when 'loyalty.sell_membership' then 'loyalty'
    when 'loyalty.manage_vouchers' then 'loyalty'
    when 'earnings.view_own' then 'earnings'
    when 'earnings.approve' then 'earnings'
    when 'earnings.manage_rules' then 'earnings'
    when 'earnings.mark_settled' then 'earnings'
    when 'earnings.manage_payment_profiles' then 'earnings'
    when 'earnings.settle_driver_payouts' then 'earnings'
    when 'messaging.view_ratings' then 'messages'
    when 'messaging.send_announcements' then 'messages'
    when 'insights.view_dashboard' then 'insights'
    when 'insights.compare_branches' then 'insights'
    when 'insights.reconciliation_upload' then 'insights'
    when 'insights.view_reports' then 'insights'
    when 'insights.export_data' then 'insights'
    when 'reports.points.view' then 'insights'
    when 'reports.points.export' then 'insights'
    when 'reports.vouchers.view' then 'insights'
    when 'reports.vouchers.export' then 'insights'
    when 'reports.campaigns.view' then 'insights'
    when 'reports.campaigns.export' then 'insights'
    when 'insights.view_money_reports' then 'insights'
    else null
  end
$$;
revoke all on function app.permission_area(text) from public, anon;
grant execute on function app.permission_area(text) to authenticated, service_role;

-- Standard 6.1 §8.5: the key that already opens and changes each Settings screen (null: Owner only).
create or replace function app.settings_legacy_key(p_screen text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case p_screen
    when 'locations' then 'access.manage_staff'
    when 'users' then 'access.manage_staff'
    when 'templates' then 'access.manage_settings'
    when 'payment_modes' then 'access.manage_settings'
    when 'staff_document_types' then 'access.manage_settings'
    when 'workspaces' then 'access.manage_settings'
    when 'custom_fields' then 'access.manage_settings'
    when 'stages' then 'access.manage_settings'
    when 'external_drivers' then 'field.manage_vehicles'
    when 'photo_checklist' then 'access.manage_settings'
    when 'vehicles' then 'field.manage_vehicles'
    when 'customer_flags' then 'access.manage_settings'
    when 'memberships' then 'loyalty.manage_settings'
    when 'vouchers' then 'loyalty.manage_vouchers'
    when 'ai_assistant' then 'ai_assistant.view'
    when 'booking_rules' then 'access.manage_settings'
    when 'complaint_rules' then 'access.manage_settings'
    when 'delay_alerts' then 'access.manage_settings'
    when 'lead_sound' then 'access.manage_settings'
    when 'order_uploads' then 'access.manage_settings'
    when 'quick_entry' then 'access.manage_settings'
    when 'transport' then 'access.manage_settings'
    when 'delivery_offers' then 'loyalty.manage_settings'
    when 'incentive_rules' then 'earnings.manage_rules'
    when 'loyalty' then 'loyalty.manage_settings'
    when 'referrals' then 'loyalty.manage_settings'
    when 'audit' then 'access.view_activity_log'
    else null
  end
$$;
revoke all on function app.settings_legacy_key(text) from public, anon;
grant execute on function app.settings_legacy_key(text) to authenticated, service_role;

-- May the signed-in person use this Settings screen (view, manage or delete)? The Owner; or the
-- screen's own key (manage or delete also give view); or, unless p_legacy is false (parts that
-- are the Owner's alone today), the key that already gave the screen. Only ever adds to today.
create or replace function app.may_setting(p_screen text, p_action text, p_legacy boolean default true)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_legacy text;
begin
  if app.current_tenant_id() is null then
    return false;
  end if;
  if coalesce(app.is_owner(), false) then
    return true;
  end if;
  if app.has_permission('settings.' || p_screen || '.' || p_action) then
    return true;
  end if;
  if p_action = 'view' and (app.has_permission('settings.' || p_screen || '.manage')
                            or app.has_permission('settings.' || p_screen || '.delete')) then
    return true;
  end if;
  if p_legacy then
    v_legacy := app.settings_legacy_key(p_screen);
    if v_legacy is not null and app.has_permission(v_legacy) then
      return true;
    end if;
  end if;
  return false;
end;
$$;
revoke all on function app.may_setting(text, text, boolean) from public, anon;
grant execute on function app.may_setting(text, text, boolean) to authenticated, service_role;
-- <<< GENERATED

-- ---------------------------------------------------------------------------------------------
-- 3. Each wired screen's reads and saves ask app.may_setting for that screen (generated from the
--    live definitions: only the permission check changes in each).
-- ---------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.booking_branch_link(p_branch_id uuid, OUT link booking_links, OUT new_code text)
 RETURNS record
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_caller record;
  v_code   text := app.booking_new_code();
  v_id     uuid;
begin
  select * into v_caller from app.jobs_caller();
  if not app.may_setting('booking_rules', 'manage') then
    perform app.booking_fail('not_allowed', 'You cannot change settings.', '42501');
  end if;
  if p_branch_id is null or not app.can_see_branch(p_branch_id)
     or not exists (select 1 from public.branches b where b.tenant_id = v_caller.tenant_id and b.id = p_branch_id) then
    perform app.booking_fail('branch_invalid', 'Choose one of your branches.');
  end if;
  insert into public.booking_links (tenant_id, branch_id, link_code_hash, code_made_at, created_by)
  values (v_caller.tenant_id, p_branch_id, extensions.digest(v_code, 'sha256'), now(), v_caller.staff_id)
  on conflict (tenant_id, branch_id) do nothing
  returning id into v_id;
  select * into link from public.booking_links l where l.tenant_id = v_caller.tenant_id and l.branch_id = p_branch_id
  for update;
  new_code := case when v_id is not null then v_code end;
end;
$function$;

CREATE OR REPLACE FUNCTION app.booking_save_appointments(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_caller record;
  v_branch uuid := (p ->> 'branch_id')::uuid;
  v_ws     uuid := (p ->> 'workspace_id')::uuid;
  v_min    integer := (p ->> 'slot_minutes')::integer;
  v_per    integer := (p ->> 'jobs_per_slot')::integer;
  v_ahead  integer := (p ->> 'booking_ahead_days')::integer;
  v_row    public.appointment_settings;
begin
  select * into v_caller from app.jobs_caller();
  if not app.may_setting('booking_rules', 'manage') then
    perform app.booking_fail('not_allowed', 'You cannot change settings.', '42501');
  end if;
  if v_branch is null or not app.can_see_branch(v_branch) then
    perform app.booking_fail('branch_invalid', 'Choose one of your branches.');
  end if;
  if jsonb_typeof(p -> 'is_slots_on') <> 'boolean' or v_min is null or v_min not between 10 and 480
     or v_per is null or v_per not between 1 and 100 or v_ahead is null or v_ahead not between 0 and 90 then
    perform app.booking_fail('value_invalid', 'Not valid.', '22023');
  end if;
  update public.appointment_settings
  set is_slots_on = (p ->> 'is_slots_on')::boolean, slot_minutes = v_min, jobs_per_slot = v_per, booking_ahead_days = v_ahead
  where tenant_id = v_caller.tenant_id and branch_id = v_branch and workspace_id = v_ws
  returning * into v_row;
  if v_row.id is null then
    perform app.booking_fail('workspace_invalid', 'This branch does not offer that workspace.');
  end if;
  return jsonb_build_object('id', v_row.id, 'is_slots_on', v_row.is_slots_on);
end;
$function$;

CREATE OR REPLACE FUNCTION app.booking_save_company(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_caller record;
begin
  select * into v_caller from app.jobs_caller();
  if not app.may_setting('booking_rules', 'manage', false) then
    perform app.booking_fail('not_allowed', 'Only the Owner can change this.', '42501');
  end if;
  if jsonb_typeof(p -> 'booking_link_on') <> 'boolean' or jsonb_typeof(p -> 'appointments_on') <> 'boolean' then
    perform app.booking_fail('value_invalid', 'Not valid.', '22023');
  end if;
  update public.tenant_settings
  set is_booking_link_on = (p ->> 'booking_link_on')::boolean, is_appointments_on = (p ->> 'appointments_on')::boolean
  where tenant_id = v_caller.tenant_id;
  return jsonb_build_object('booking_link_on', (p ->> 'booking_link_on')::boolean,
                            'appointments_on', (p ->> 'appointments_on')::boolean);
end;
$function$;

CREATE OR REPLACE FUNCTION public.booking_settings()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case when app.current_tenant_id() is null or not app.may_setting('booking_rules', 'view') then null
  else jsonb_build_object(
    'booking_link_on', ts.is_booking_link_on,
    'appointments_on', ts.is_appointments_on,
    'is_owner', app.may_setting('booking_rules', 'manage', false),
    'branches', coalesce((select jsonb_agg(jsonb_build_object(
        'id', b.id, 'name', b.name, 'trade_name', b.trade_name,
        'link', (select jsonb_build_object('is_on', l.is_on, 'code_made_at', l.code_made_at, 'workspace_ids', l.workspace_ids,
                                           'booking_ahead_days', l.booking_ahead_days,
                                           'daily_limit_per_mobile', l.daily_limit_per_mobile)
                 from public.booking_links l where l.tenant_id = b.tenant_id and l.branch_id = b.id),
        'workspaces', coalesce((select jsonb_agg(jsonb_build_object(
            'id', w.id, 'name', w.display_name, 'is_slots_on', a.is_slots_on, 'slot_minutes', a.slot_minutes,
            'jobs_per_slot', a.jobs_per_slot, 'booking_ahead_days', a.booking_ahead_days) order by w.sort_order, w.display_name)
          from public.branch_workspaces bw
          join public.workspaces w on w.tenant_id = bw.tenant_id and w.id = bw.workspace_id and w.is_active
          left join public.appointment_settings a on a.tenant_id = bw.tenant_id and a.branch_id = bw.branch_id and a.workspace_id = w.id
          where bw.tenant_id = b.tenant_id and bw.branch_id = b.id and bw.is_enabled), '[]'::jsonb))
        order by b.name)
      from public.branches b
      where b.tenant_id = ts.tenant_id and b.is_active and app.can_see_branch(b.id)), '[]'::jsonb))
  end
  from public.tenant_settings ts where ts.tenant_id = app.current_tenant_id()
$function$;

CREATE OR REPLACE FUNCTION app.complaints_save_category(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_caller record;
  v_id     uuid := nullif(p ->> 'id', '')::uuid;
  v_label  text := nullif(btrim(p ->> 'label'), '');
  v_active boolean := coalesce((p ->> 'is_active')::boolean, true);
  v_sort   smallint := coalesce((p ->> 'sort_order')::smallint, 0);
  v_row    public.choice_lists;
begin
  select * into v_caller from app.jobs_caller();
  if not app.may_setting('complaint_rules', 'manage') then
    perform app.jobs_fail('not_allowed', 'You cannot change complaint categories.', '42501');
  end if;
  if v_label is null or char_length(v_label) > 60 then
    perform app.jobs_fail('label_invalid', 'Write a name of up to 60 letters.');
  end if;
  if jsonb_typeof(p -> 'is_active') is distinct from 'boolean' and p ? 'is_active' then
    perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
  end if;
  if v_id is null then
    insert into public.choice_lists (tenant_id, list_key, label, sort_order, is_active, created_by)
    values (v_caller.tenant_id, 'complaint_category', v_label,
            coalesce((select max(l.sort_order) + 1 from public.choice_lists l
                      where l.tenant_id = v_caller.tenant_id and l.list_key = 'complaint_category'), 1),
            true, v_caller.staff_id)
    returning * into v_row;
  else
    select * into v_row from public.choice_lists l
    where l.tenant_id = v_caller.tenant_id and l.id = v_id and l.list_key = 'complaint_category' for update;
    if v_row.id is null then
      perform app.jobs_fail('not_found', 'Category not found.', 'P0002');
    end if;
    if not v_active and v_row.is_active
       and not exists (select 1 from public.choice_lists l
                       where l.tenant_id = v_caller.tenant_id and l.list_key = 'complaint_category'
                         and l.is_active and l.id <> v_row.id) then
      perform app.jobs_fail('last_category', 'Keep at least one category switched on.');
    end if;
    update public.choice_lists l set label = v_label, is_active = v_active, sort_order = v_sort where l.id = v_row.id
    returning * into v_row;
  end if;
  return jsonb_build_object('id', v_row.id);
exception
  when unique_violation then
    perform app.jobs_fail('label_taken', 'There is already a category with that name.');
    return null;
end;
$function$;

CREATE OR REPLACE FUNCTION app.complaints_save_settings(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_caller record;
  v_s      public.escalation_settings;
  v_bm     smallint;
  v_ow     smallint;
  v_inc    boolean;
  v_inv    boolean;
  v_drv    boolean;
begin
  select * into v_caller from app.jobs_caller();
  if not app.may_setting('complaint_rules', 'manage') then
    perform app.jobs_fail('not_allowed', 'You cannot change complaint settings.', '42501');
  end if;
  select * into v_s from public.escalation_settings s where s.tenant_id = v_caller.tenant_id for update;
  if v_s.id is null then
    perform app.jobs_fail('not_found', 'Settings not found.', 'P0002');
  end if;
  if jsonb_typeof(p -> 'to_bm_hours') is distinct from 'number' or jsonb_typeof(p -> 'to_ow_hours') is distinct from 'number'
     or (p ->> 'to_bm_hours') !~ '^[0-9]{1,4}$' or (p ->> 'to_ow_hours') !~ '^[0-9]{1,4}$' then
    perform app.jobs_fail('hours_invalid', 'Hours must be whole numbers.');
  end if;
  v_bm := (p ->> 'to_bm_hours')::smallint;
  v_ow := (p ->> 'to_ow_hours')::smallint;
  if v_bm not between 1 and 720 or v_ow not between 1 and 720 then
    perform app.jobs_fail('hours_invalid', 'Hours must be from 1 to 720.');
  end if;
  if v_ow < v_bm then
    perform app.jobs_fail('hours_order', 'The Owner is told at or after the branch manager.');
  end if;
  if jsonb_typeof(p -> 'is_redo_incentive') is distinct from 'boolean'
     or jsonb_typeof(p -> 'is_redo_invoice_needed') is distinct from 'boolean'
     or jsonb_typeof(p -> 'is_redo_driver_pay') is distinct from 'boolean' then
    perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
  end if;
  v_inc := (p ->> 'is_redo_incentive')::boolean;
  v_inv := (p ->> 'is_redo_invoice_needed')::boolean;
  v_drv := (p ->> 'is_redo_driver_pay')::boolean;
  if (v_inc is distinct from v_s.is_redo_incentive or v_inv is distinct from v_s.is_redo_invoice_needed
      or v_drv is distinct from v_s.is_redo_driver_pay)
     and not app.is_owner() then
    perform app.jobs_fail('owner_only', 'Only the Owner changes the redo visit rules.', '42501');
  end if;
  update public.escalation_settings s
     set to_bm_hours = v_bm, to_ow_hours = v_ow, is_redo_incentive = v_inc, is_redo_invoice_needed = v_inv,
         is_redo_driver_pay = v_drv
   where s.id = v_s.id;
  return jsonb_build_object('id', v_s.id);
end;
$function$;

CREATE OR REPLACE FUNCTION app.delay_save_settings(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_id       uuid := nullif(p_args ->> 'id', '')::uuid;
  v_dispatch smallint;
  v_complete smallint;
  v_assigned boolean;
  v_managers boolean;
  v_reception boolean;
begin
  if not app.may_setting('delay_alerts', 'manage')
     or v_id is null
     or not exists (select 1 from public.delay_alert_settings d
                    where d.id = v_id and d.tenant_id = app.current_tenant_id()) then
    perform app.admin_fail('not_allowed', 'You cannot change delay alerts.', '42501');
  end if;
  v_dispatch := app.delay_minutes(p_args, 'dispatch_within_minutes', 5, 1440, 'dispatch_invalid');
  v_complete := app.delay_minutes(p_args, 'complete_within_minutes', 5, 2880, 'complete_invalid');
  v_assigned := app.delay_switch(p_args, 'is_assigned_alerted');
  v_managers := app.delay_switch(p_args, 'is_branch_manager_alerted');
  v_reception := app.delay_switch(p_args, 'is_receptionist_alerted');
  update public.delay_alert_settings d
     set dispatch_within_minutes = v_dispatch, complete_within_minutes = v_complete,
         is_assigned_alerted = v_assigned, is_branch_manager_alerted = v_managers,
         is_receptionist_alerted = v_reception
   where d.id = v_id and d.tenant_id = app.current_tenant_id();
  return jsonb_build_object('id', v_id);
end;
$function$;

CREATE OR REPLACE FUNCTION public.delete_payment_mode(p_id uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tenant uuid;
begin
  if p_reason is null or char_length(btrim(p_reason)) not between 3 and 500 then
    raise exception 'Give a reason of 3 to 500 characters.' using errcode = '22023';
  end if;
  select pm.tenant_id into v_tenant from public.payment_modes pm where pm.id = p_id;
  if v_tenant is null
     or not ((v_tenant = app.current_tenant_id() and app.may_setting('payment_modes', 'delete'))
             or app.is_super_admin()) then
    raise exception 'You cannot delete this payment mode.' using errcode = '42501';
  end if;
  perform set_config('homedesk.delete_reason', btrim(p_reason), true);
  delete from public.payment_modes where id = p_id;
  perform set_config('homedesk.delete_reason', '', true);
end;
$function$;

CREATE OR REPLACE FUNCTION app.can_read_fleet()
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$#variable_conflict use_column
begin
  return (select q.v from (
select app.is_owner() or app.has_permission('field.manage_vehicles') or app.has_permission('jobs.dispatch')
      or app.has_permission('access.manage_settings')
      or app.may_setting('vehicles', 'view') or app.may_setting('external_drivers', 'view')
  ) as q(v) limit 1);
end;$function$;

CREATE OR REPLACE FUNCTION app.field_extras_checklist_save(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tenant uuid := app.current_tenant_id();
  v_id     uuid := nullif(p ->> 'id', '')::uuid;
  v_ws     uuid := nullif(p ->> 'workspace_id', '')::uuid;
  v_label  text := app.admin_text(p, 'label');
  v_stage  uuid := nullif(p ->> 'stage_id', '')::uuid;
  v_sort   smallint := coalesce(nullif(p ->> 'sort_order', '')::smallint, 0);
  v_active boolean := coalesce((p ->> 'is_active')::boolean, true);
  v_row    public.photo_checklist_items;
begin
  if not app.may_setting('photo_checklist', 'manage') then
    perform app.admin_fail('not_allowed', 'You cannot change the photo checklist.', '42501');
  end if;
  if v_label is null or char_length(v_label) > 60 then
    perform app.admin_fail('label_invalid', 'Give the photo a name of up to 60 letters.');
  end if;
  if v_id is null then
    if v_ws is null or not exists (select 1 from public.workspaces w where w.id = v_ws and w.tenant_id = v_tenant) then
      perform app.admin_fail('value_invalid', 'Choose a workspace.', '22023');
    end if;
    if v_active and (select count(*) from public.photo_checklist_items i
                     where i.tenant_id = v_tenant and i.workspace_id = v_ws and i.is_active) >= 12 then
      perform app.admin_fail('checklist_full', 'A workspace can ask for up to 12 photos.');
    end if;
    insert into public.photo_checklist_items (tenant_id, workspace_id, label, stage_id, sort_order, is_active, created_by)
    values (v_tenant, v_ws, v_label, v_stage, v_sort, v_active, app.current_staff_id())
    returning * into v_row;
  else
    select * into v_row from public.photo_checklist_items i where i.id = v_id and i.tenant_id = v_tenant for update;
    if v_row.id is null then
      perform app.admin_fail('not_found', 'This photo is not on the list.', 'P0002');
    end if;
    if v_active and not v_row.is_active and (select count(*) from public.photo_checklist_items i
        where i.tenant_id = v_tenant and i.workspace_id = v_row.workspace_id and i.is_active) >= 12 then
      perform app.admin_fail('checklist_full', 'A workspace can ask for up to 12 photos.');
    end if;
    update public.photo_checklist_items
    set label = v_label, stage_id = v_stage, sort_order = v_sort, is_active = v_active
    where id = v_row.id returning * into v_row;
  end if;
  return jsonb_build_object('id', v_row.id);
end;
$function$;

CREATE OR REPLACE FUNCTION app.staff_doc_type_save(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_c     record;
  v_id    uuid := nullif(p ->> 'id', '')::uuid;
  v_label text := nullif(btrim(p ->> 'label'), '');
  v_on    boolean := coalesce((p ->> 'is_active')::boolean, true);
  v_sort  smallint := coalesce((p ->> 'sort_order')::smallint, 0);
begin
  select * into v_c from app.staff_doc_caller();
  if not app.may_setting('staff_document_types', 'manage') then
    perform app.staff_doc_fail('not_allowed', 'You cannot change the document types.', '42501');
  end if;
  if v_label is null or char_length(v_label) > 60 then
    perform app.staff_doc_fail('label_invalid', 'A type name is 1 to 60 characters.');
  end if;
  if exists (select 1 from public.choice_lists c
             where c.tenant_id = v_c.tenant_id and c.list_key = 'staff_document_type'
               and lower(c.label) = lower(v_label) and c.id is distinct from v_id) then
    perform app.staff_doc_fail('label_taken', 'This type is already on the list.');
  end if;
  if v_id is null then
    if (select count(*) from public.choice_lists c
        where c.tenant_id = v_c.tenant_id and c.list_key = 'staff_document_type') >= 30 then
      perform app.staff_doc_fail('list_full', 'The list can hold 30 types.');
    end if;
    insert into public.choice_lists (tenant_id, list_key, label, sort_order, is_active, created_by)
    values (v_c.tenant_id, 'staff_document_type', v_label, v_sort, v_on, v_c.staff_id)
    returning id into v_id;
  else
    if not exists (select 1 from public.choice_lists c
                   where c.tenant_id = v_c.tenant_id and c.id = v_id and c.list_key = 'staff_document_type') then
      perform app.staff_doc_fail('not_found', 'Type not found.', 'P0002');
    end if;
    if not v_on and not exists (select 1 from public.choice_lists c
                                where c.tenant_id = v_c.tenant_id and c.list_key = 'staff_document_type'
                                  and c.is_active and c.id <> v_id) then
      perform app.staff_doc_fail('last_type', 'Keep at least one type switched on.');
    end if;
    update public.choice_lists c set label = v_label, is_active = v_on, sort_order = v_sort
    where c.tenant_id = v_c.tenant_id and c.id = v_id;
  end if;
  return jsonb_build_object('id', v_id);
end;
$function$;

CREATE OR REPLACE FUNCTION app.points_save_settings(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller  record;
  v_pct     numeric;
  v_months  smallint;
  v_min     numeric;
  v_ws      uuid[];
begin
  select * into v_caller from app.jobs_caller();
  if not app.may_setting('loyalty', 'manage') then
    perform app.jobs_fail('not_allowed', 'You cannot change the loyalty settings.', '42501');
  end if;
  if jsonb_typeof(p_args -> 'is_loyalty_on') is distinct from 'boolean'
     or jsonb_typeof(p_args -> 'is_earn_on_pay_later') is distinct from 'boolean'
     or jsonb_typeof(p_args -> 'is_voucher_with_points') is distinct from 'boolean'
     or jsonb_typeof(p_args -> 'no_earn_workspace_ids') is distinct from 'array' then
    perform app.jobs_fail('value_invalid', 'Something in the form is not valid.', '22023');
  end if;
  if coalesce(p_args ->> 'earn_percent', '') !~ '^[0-9]{1,3}(\.[0-9]{1,2})?$'
     or (p_args ->> 'earn_percent')::numeric > 100 then
    perform app.jobs_fail('earn_percent_invalid', 'Give a percentage from 0 to 100, at most two decimals.');
  end if;
  v_pct := (p_args ->> 'earn_percent')::numeric;
  if p_args -> 'expiry_months' is null or jsonb_typeof(p_args -> 'expiry_months') = 'null' then
    v_months := null;
  elsif coalesce(p_args ->> 'expiry_months', '') !~ '^[0-9]{1,3}$'
        or (p_args ->> 'expiry_months')::integer not between 1 and 120 then
    perform app.jobs_fail('expiry_months_invalid', 'Give the months from 1 to 120, or choose Never.');
  else
    v_months := (p_args ->> 'expiry_months')::smallint;
  end if;
  v_min := app.money_amount_or_zero(btrim(coalesce(p_args ->> 'min_redeem_points', '')));
  select coalesce(array_agg(distinct x::uuid), '{}') into v_ws from jsonb_array_elements_text(p_args -> 'no_earn_workspace_ids') x;
  -- Every id must be a workspace of this company (also checked by the table's own trigger).
  if exists (select 1 from unnest(v_ws) w
             where not exists (select 1 from public.workspaces ws where ws.tenant_id = v_caller.tenant_id and ws.id = w)) then
    perform app.jobs_fail('value_invalid', 'A workspace is not valid.', '22023');
  end if;
  update public.loyalty_settings
  set is_loyalty_on = (p_args ->> 'is_loyalty_on')::boolean,
      earn_percent = v_pct,
      no_earn_workspace_ids = v_ws,
      is_earn_on_pay_later = (p_args ->> 'is_earn_on_pay_later')::boolean,
      expiry_months = v_months,
      is_voucher_with_points = (p_args ->> 'is_voucher_with_points')::boolean,
      min_redeem_points = v_min
  where tenant_id = v_caller.tenant_id;
  return jsonb_build_object('saved', true);
end;
$function$;

CREATE OR REPLACE FUNCTION app.vip_save_settings(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller record;
  v_amount numeric := app.voucher_money_or_null(p_args ->> 'auto_vip_sales_amount');
begin
  select * into v_caller from app.jobs_caller();
  if not app.may_setting('loyalty', 'manage') then
    perform app.jobs_fail('not_allowed', 'You cannot change loyalty settings.', '42501');
  end if;
  insert into public.vip_settings (tenant_id, auto_vip_sales_amount, created_by)
  values (v_caller.tenant_id, v_amount, v_caller.staff_id)
  on conflict (tenant_id) do update set auto_vip_sales_amount = excluded.auto_vip_sales_amount;
  return jsonb_build_object('auto_vip_sales_amount', v_amount);
end;
$function$;

CREATE OR REPLACE FUNCTION app.referrals_save_settings(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_caller  record;
  v_on      boolean := (p_args ->> 'is_referrals_on')::boolean;
  v_ref_pts numeric;
  v_reward  text := coalesce(p_args ->> 'new_customer_reward', 'none');
  v_new_pts numeric;
  v_voucher uuid;
  v_pay     numeric;
  v_row     public.loyalty_settings;
begin
  select * into v_caller from app.jobs_caller();
  if not app.may_setting('referrals', 'manage') then
    perform app.jobs_fail('not_allowed', 'You cannot change referral settings.', '42501');
  end if;
  begin
    v_ref_pts := round((p_args ->> 'referrer_reward_points')::numeric, 2);
    v_new_pts := round(nullif(p_args ->> 'new_customer_reward_points', '')::numeric, 2);
    v_pay := round(nullif(p_args ->> 'promoter_pay_amount', '')::numeric, 2);
  exception when others then
    perform app.jobs_fail('value_invalid', 'Give numbers only.', '22023');
  end;
  if v_on is null or v_ref_pts is null or v_ref_pts < 0 or v_ref_pts > 1000000 then
    perform app.jobs_fail('points_invalid', 'Give the points for the referring customer (0 to 10,00,000).');
  end if;
  if v_reward not in ('none', 'points', 'voucher') then
    perform app.jobs_fail('value_invalid', 'Choose None, Points or Voucher.', '22023');
  end if;
  -- A voucher for the new customer: one of the company's vouchers, like a late-delivery
  -- compensation (DL-1407, superseded by DL-1419).
  if v_reward = 'voucher' then
    begin
      v_voucher := nullif(p_args ->> 'new_customer_voucher_id', '')::uuid;
    exception when others then
      v_voucher := null;
    end;
    if v_voucher is null or not app.referral_voucher_usable(v_caller.tenant_id, v_voucher) then
      perform app.jobs_fail('voucher_invalid', 'Choose one of the company''s vouchers that is switched on, still valid, '
                            'not a single-use coupon, and open to everyone or to VIP customers.');
    end if;
  end if;
  if v_reward = 'points' and (v_new_pts is null or v_new_pts <= 0 or v_new_pts > 1000000) then
    perform app.jobs_fail('new_points_invalid', 'Give the points for the new customer.');
  end if;
  if v_pay is not null and (v_pay < 0 or v_pay > 10000000) then
    perform app.jobs_fail('amount_invalid', 'Give a promoter pay amount of 0 or more.');
  end if;
  insert into public.loyalty_settings (tenant_id) values (v_caller.tenant_id) on conflict (tenant_id) do nothing;
  update public.loyalty_settings s
  set is_referrals_on = v_on, referrer_reward_points = v_ref_pts, new_customer_reward = v_reward,
      new_customer_reward_points = case when v_reward = 'points' then v_new_pts end,
      new_customer_voucher_id = case when v_reward = 'voucher' then v_voucher end,
      promoter_pay_amount = nullif(v_pay, 0)
  where s.tenant_id = v_caller.tenant_id
  returning * into v_row;
  return jsonb_build_object('is_referrals_on', v_row.is_referrals_on, 'referrer_reward_points', v_row.referrer_reward_points,
                            'new_customer_reward', v_row.new_customer_reward,
                            'new_customer_reward_points', v_row.new_customer_reward_points,
                            'new_customer_voucher_id', v_row.new_customer_voucher_id,
                            'promoter_pay_amount', v_row.promoter_pay_amount);
end;
$function$;

CREATE OR REPLACE FUNCTION app.referrals_save_promoter(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_caller  record;
  v_id      uuid;
  v_staff   uuid;
  v_name    text := nullif(btrim(coalesce(p_args ->> 'name', '')), '');
  v_mobile  text;
  v_active  boolean := coalesce((p_args ->> 'is_active')::boolean, true);
  v_row     public.promoters;
begin
  select * into v_caller from app.jobs_caller();
  if not app.may_setting('referrals', 'manage') then
    perform app.jobs_fail('not_allowed', 'You cannot change promoters.', '42501');
  end if;
  begin
    v_id := nullif(p_args ->> 'id', '')::uuid;
    v_staff := nullif(p_args ->> 'staff_id', '')::uuid;
  exception when others then
    perform app.jobs_fail('value_invalid', 'Unknown promoter.', '22023');
  end;
  if v_id is not null then
    select * into v_row from public.promoters p where p.tenant_id = v_caller.tenant_id and p.id = v_id for update;
    if v_row.id is null then
      perform app.jobs_fail('not_found', 'Promoter not found.', 'P0002');
    end if;
    if v_staff is not null and v_staff is distinct from v_row.staff_id then
      perform app.jobs_fail('value_invalid', 'A promoter stays the same person.', '22023');
    end if;
  end if;
  if (v_id is null and v_staff is null) or (v_row.id is not null and v_row.staff_id is null) then
    -- An outside person: name and a valid mobile of the company's country.
    v_mobile := app.leads_mobile(v_caller.tenant_id, p_args ->> 'mobile');
    if v_name is null or char_length(v_name) > 120 then
      perform app.jobs_fail('name_required', 'Give the promoter''s name.');
    end if;
    if v_mobile is null then
      perform app.jobs_fail('mobile_invalid', 'Give a valid mobile number.');
    end if;
  elsif v_id is null and not exists (select 1 from public.staff_profiles sp
                                     where sp.tenant_id = v_caller.tenant_id and sp.id = v_staff and sp.status = 'active') then
    perform app.jobs_fail('not_found', 'Staff member not found.', 'P0002');
  end if;
  begin
    if v_id is null then
      insert into public.promoters (tenant_id, staff_id, name, mobile, is_active, created_by)
      values (v_caller.tenant_id, v_staff, case when v_staff is null then v_name end,
              case when v_staff is null then v_mobile end, v_active, v_caller.staff_id)
      returning * into v_row;
    else
      update public.promoters p
      set name = case when p.staff_id is null then v_name end,
          mobile = case when p.staff_id is null then v_mobile end,
          is_active = v_active
      where p.tenant_id = v_caller.tenant_id and p.id = v_id
      returning * into v_row;
    end if;
  exception when unique_violation then
    perform app.jobs_fail('promoter_exists', 'This person is already a promoter.');
  end;
  return app.referral_promoter_json(v_row);
end;
$function$;

CREATE OR REPLACE FUNCTION public.promoters_list()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if v_tenant is null or not app.may_setting('referrals', 'view') then
    return null;
  end if;
  return jsonb_build_object(
    'promoters', coalesce((select jsonb_agg(app.referral_promoter_json(p) || jsonb_build_object(
                             'referrals', (select count(*) from public.referrals r where r.tenant_id = v_tenant and r.promoter_id = p.id))
                           order by p.is_active desc, coalesce(p.name, sp.full_name))
                           from public.promoters p
                           left join public.staff_profiles sp on sp.tenant_id = p.tenant_id and sp.id = p.staff_id
                           where p.tenant_id = v_tenant), '[]'::jsonb),
    'staff', coalesce((select jsonb_agg(jsonb_build_object('id', sp.id, 'name', sp.full_name) order by sp.full_name)
                       from public.staff_profiles sp
                       where sp.tenant_id = v_tenant and sp.status = 'active'
                         and not exists (select 1 from public.promoters p where p.tenant_id = v_tenant and p.staff_id = sp.id)),
                      '[]'::jsonb));
end;
$function$;

CREATE OR REPLACE FUNCTION app.offers_save_settings(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller   record;
  v_row      public.compensation_settings;
  v_kind     text := coalesce(nullif(p ->> 'compensation_kind', ''), 'none');
  v_minutes  integer;
  v_points   numeric;
  v_voucher  uuid;
  v_amount   numeric;
begin
  select * into v_caller from app.jobs_caller();
  if not app.may_setting('delivery_offers', 'manage') then
    perform app.jobs_fail('not_allowed', 'You cannot change these settings.', '42501');
  end if;
  select * into v_row from public.compensation_settings s
  where s.tenant_id = v_caller.tenant_id and s.workspace_id = nullif(p ->> 'workspace_id', '')::uuid
  for update;
  if v_row.id is null then
    perform app.jobs_fail('not_found', 'Workspace not found.', 'P0002');
  end if;
  if coalesce(p ->> 'promised_minutes', '') !~ '^[0-9]{1,5}$' or (p ->> 'promised_minutes')::integer not between 5 and 10080 then
    perform app.jobs_fail('minutes_invalid', 'Promised time must be between 5 minutes and 7 days.');
  end if;
  v_minutes := (p ->> 'promised_minutes')::integer;
  if v_kind not in ('none', 'points', 'voucher') then
    perform app.jobs_fail('value_invalid', 'Choose None, Points or Voucher.', '22023');
  end if;
  if v_kind = 'points' then
    v_points := app.money_amount(p ->> 'compensation_points');
    if v_points > 100000 then
      perform app.jobs_fail('points_invalid', 'Give at most 100,000 points.');
    end if;
  elsif v_kind = 'voucher' then
    select v.id into v_voucher from public.vouchers v
    where v.tenant_id = v_caller.tenant_id and v.id = nullif(p ->> 'compensation_voucher_id', '')::uuid;
    if v_voucher is null then
      perform app.jobs_fail('voucher_invalid', 'Choose one of the company''s vouchers.');
    end if;
  end if;
  if jsonb_typeof(p -> 'needs_approval') is distinct from 'boolean' then
    perform app.jobs_fail('value_invalid', 'Say whether compensation needs approval.', '22023');
  end if;
  v_amount := app.offers_amount(p ->> 'urgent_surcharge_amount');
  update public.compensation_settings s
  set promised_minutes = v_minutes, compensation_kind = v_kind, compensation_points = v_points,
      compensation_voucher_id = v_voucher, needs_approval = (p ->> 'needs_approval')::boolean,
      urgent_surcharge_amount = v_amount
  where s.tenant_id = v_row.tenant_id and s.id = v_row.id
    and (s.promised_minutes, s.compensation_kind, s.compensation_points, s.compensation_voucher_id, s.needs_approval,
         s.urgent_surcharge_amount)
        is distinct from (v_minutes, v_kind, v_points, v_voucher, (p ->> 'needs_approval')::boolean, v_amount);
  return jsonb_build_object('workspace_id', v_row.workspace_id);
end;
$function$;

CREATE OR REPLACE FUNCTION public.offers_settings()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if v_tenant is null then
    return null;
  end if;
  return jsonb_build_object(
    'can_edit', app.may_setting('delivery_offers', 'manage'),
    'is_loyalty_on', coalesce((select s.is_loyalty_on from public.loyalty_settings s where s.tenant_id = v_tenant), false),
    'vouchers', coalesce((select jsonb_agg(jsonb_build_object('id', v.id, 'name', v.name) order by v.name)
                          from public.vouchers v where v.tenant_id = v_tenant), '[]'),
    'workspaces', coalesce((select jsonb_agg(jsonb_build_object(
        'workspace_id', w.id, 'name', w.display_name, 'promised_minutes', s.promised_minutes,
        'compensation_kind', s.compensation_kind, 'compensation_points', s.compensation_points,
        'compensation_voucher_id', s.compensation_voucher_id, 'needs_approval', s.needs_approval,
        'urgent_surcharge_amount', s.urgent_surcharge_amount) order by w.sort_order, w.display_name)
      from public.workspaces w
      join public.compensation_settings s on s.tenant_id = w.tenant_id and s.workspace_id = w.id
      where w.tenant_id = v_tenant and w.is_active), '[]'));
end;
$function$;

CREATE OR REPLACE FUNCTION app.membership_save_package(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller record;
  v_id     uuid := nullif(p_args ->> 'id', '')::uuid;
  v_old    public.membership_packages;
  v_name   text := app.money_text(p_args ->> 'name', 120);
  v_kind   text := coalesce(p_args ->> 'kind', 'visit_bundle');
  v_ws     uuid[] := app.voucher_uuids(p_args -> 'visit_workspace_ids');
  v_visits integer;
  v_pre    numeric := app.voucher_money_or_null(p_args ->> 'prepaid_amount');
  v_price  numeric;
  v_days   integer;
  v_active boolean := coalesce((p_args ->> 'is_active')::boolean, true);
  v_out    public.membership_packages;
begin
  select * into v_caller from app.jobs_caller();
  if not app.may_setting('memberships', 'manage') then
    perform app.jobs_fail('not_allowed', 'You cannot change membership packages.', '42501');
  end if;
  if v_name is null then
    perform app.jobs_fail('name_required', 'Give the package a name.');
  end if;
  if v_kind not in ('visit_bundle', 'prepaid_balance', 'both') then
    perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
  end if;
  if v_kind in ('visit_bundle', 'both') then
    if coalesce(p_args ->> 'visits', '') !~ '^[0-9]{1,4}$' or (p_args ->> 'visits')::integer not between 1 and 1000 then
      perform app.jobs_fail('membership_visits_invalid', 'Give the number of visits, 1 to 1,000.');
    end if;
    v_visits := (p_args ->> 'visits')::integer;
    if cardinality(v_ws) = 0 then
      perform app.jobs_fail('membership_workspaces_required', 'Switch on at least one workspace for the visits.');
    end if;
    if exists (select 1 from unnest(v_ws) w
               where not exists (select 1 from public.workspaces x where x.tenant_id = v_caller.tenant_id and x.id = w)) then
      perform app.jobs_fail('value_invalid', 'A workspace is not valid.', '22023');
    end if;
  else
    v_ws := '{}';
  end if;
  if v_kind in ('prepaid_balance', 'both') then
    if v_pre is null then
      perform app.jobs_fail('membership_prepaid_invalid', 'Give the prepaid amount.');
    end if;
  else
    v_pre := null;
  end if;
  v_price := app.money_amount_or_zero(btrim(coalesce(p_args ->> 'price', '')));
  if coalesce(p_args ->> 'valid_days', '') !~ '^[0-9]{1,4}$' or (p_args ->> 'valid_days')::integer not between 1 and 3650 then
    perform app.jobs_fail('membership_days_invalid', 'Give the days it is valid for, 1 to 3,650.');
  end if;
  v_days := (p_args ->> 'valid_days')::integer;

  if v_id is null then
    insert into public.membership_packages (tenant_id, name, kind, visit_workspace_ids, visits, prepaid_amount, price_amount,
                                            valid_days, is_active, created_by)
    values (v_caller.tenant_id, v_name, v_kind, v_ws, v_visits, v_pre, v_price, v_days, v_active, v_caller.staff_id)
    returning * into v_out;
  else
    select * into v_old from public.membership_packages p where p.tenant_id = v_caller.tenant_id and p.id = v_id for update;
    if v_old.id is null then
      perform app.jobs_fail('not_found', 'Package not found.', 'P0002');
    end if;
    -- A sold package's terms are copied onto each sale, so changing the package never changes a sale.
    update public.membership_packages
    set name = v_name, kind = v_kind, visit_workspace_ids = v_ws, visits = v_visits, prepaid_amount = v_pre,
        price_amount = v_price, valid_days = v_days, is_active = v_active, updated_at = now()
    where id = v_old.id
    returning * into v_out;
  end if;

  -- The Prepaid Balance mode comes on with the company's first prepaid package (DL-987).
  if v_pre is not null and v_active
     and not exists (select 1 from public.membership_packages p where p.tenant_id = v_caller.tenant_id
                     and p.prepaid_amount is not null and p.id <> v_out.id) then
    update public.payment_modes set is_active = true
    where tenant_id = v_caller.tenant_id and base_key = 'prepaid_balance' and not is_active and first_used_at is null;
  end if;
  return jsonb_build_object('id', v_out.id);
end;
$function$;

CREATE OR REPLACE FUNCTION public.membership_packages_list()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tenant uuid := app.current_tenant_id();
  v_manage boolean := app.may_setting('memberships', 'view');
begin
  if v_tenant is null or not (v_manage or coalesce(app.has_permission('loyalty.sell_membership'), false)) then
    return null;
  end if;
  return jsonb_build_object(
    'may_manage', v_manage,
    'packages', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', p.id, 'name', p.name, 'kind', p.kind, 'visit_workspace_ids', to_jsonb(p.visit_workspace_ids),
               'visits', p.visits, 'prepaid_amount', p.prepaid_amount, 'price', p.price_amount,
               'valid_days', p.valid_days, 'is_active', p.is_active,
               'sold', (select count(*) from public.customer_memberships cm where cm.tenant_id = p.tenant_id
                        and cm.package_id = p.id))
             order by p.is_active desc, p.name)
      from public.membership_packages p
      where p.tenant_id = v_tenant and (v_manage or p.is_active)), '[]'::jsonb),
    'workspaces', coalesce((
      select jsonb_agg(jsonb_build_object('id', w.id, 'name', w.display_name) order by w.sort_order, w.display_name)
      from public.workspaces w where w.tenant_id = v_tenant), '[]'::jsonb));
end;
$function$;

CREATE OR REPLACE FUNCTION app.voucher_save(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller record;
  v_id     uuid := nullif(p_args ->> 'id', '')::uuid;
  v_old    public.vouchers;
  v_kind   text := coalesce(p_args ->> 'kind', 'flat_off');
  v_how    text := coalesce(p_args ->> 'how_applied', 'staff_picks');
  v_coupon boolean := coalesce((p_args ->> 'is_coupon')::boolean, false);
  v_code   text := nullif(upper(btrim(coalesce(p_args ->> 'code', ''))), '');
  v_name   text := app.money_text(p_args ->> 'name', 120);
  v_value  numeric := app.voucher_money_or_null(p_args ->> 'value');
  v_from   timestamptz := (p_args ->> 'valid_from')::timestamptz;
  v_to     timestamptz := (p_args ->> 'valid_to')::timestamptz;
  v_days   smallint[];
  v_out    public.vouchers;
  v_hint   text;
begin
  select * into v_caller from app.jobs_caller();
  if not app.may_setting('vouchers', 'manage') then
    perform app.jobs_fail('not_allowed', 'You cannot change vouchers.', '42501');
  end if;
  if v_name is null then
    perform app.jobs_fail('name_required', 'Give the voucher a name.');
  end if;
  if v_kind not in ('percent_off', 'flat_off', 'free_delivery') or v_how not in ('code', 'staff_picks', 'automatic')
     or coalesce(p_args ->> 'audience', 'everyone') not in ('everyone', 'vip', 'new_customers', 'named') then
    perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
  end if;
  if v_kind = 'free_delivery' then
    v_value := null;
  elsif v_value is null or (v_kind = 'percent_off' and v_value > 100) then
    perform app.jobs_fail('voucher_value_invalid', 'Give the discount: a percentage up to 100, or an amount.');
  end if;
  if v_from is null or v_to is null or v_to <= v_from then
    perform app.jobs_fail('voucher_dates_invalid', 'The end must be after the start.');
  end if;
  if v_coupon then
    v_how := 'code';
    v_code := null;
  elsif v_how = 'code' then
    if v_code is null or v_code !~ '^[A-Z0-9-]{3,30}$' then
      perform app.jobs_fail('voucher_code_invalid', 'A code is 3 to 30 letters, digits or dashes.');
    end if;
    if exists (select 1 from public.vouchers v where v.tenant_id = v_caller.tenant_id and v.code = v_code
               and v.id is distinct from v_id)
       or exists (select 1 from public.voucher_codes c where c.tenant_id = v_caller.tenant_id and c.code = v_code) then
      perform app.jobs_fail('voucher_code_taken', 'Another voucher already uses this code.');
    end if;
  else
    v_code := null;
  end if;
  if jsonb_typeof(p_args -> 'weekdays') = 'array' and jsonb_array_length(p_args -> 'weekdays') between 1 and 6 then
    v_days := array(select (jsonb_array_elements_text(p_args -> 'weekdays'))::smallint order by 1);
  end if;
  if (nullif(p_args ->> 'time_from', '') is null) <> (nullif(p_args ->> 'time_to', '') is null)
     or (nullif(p_args ->> 'time_from', '') is not null
         and (p_args ->> 'time_from')::time >= (p_args ->> 'time_to')::time) then
    perform app.jobs_fail('voucher_hours_invalid', 'Give both times, the end after the start.');
  end if;
  if cardinality(app.voucher_uuids(p_args -> 'workspace_ids')) = 0 or cardinality(app.voucher_uuids(p_args -> 'branch_ids')) = 0 then
    perform app.jobs_fail('voucher_where_required', 'Switch on at least one workspace and one branch.');
  end if;
  if coalesce(p_args ->> 'audience', 'everyone') = 'named' and cardinality(app.voucher_uuids(p_args -> 'named_customer_ids')) = 0 then
    perform app.jobs_fail('voucher_named_required', 'Choose at least one customer.');
  end if;

  if v_id is null then
    insert into public.vouchers (tenant_id, name, kind, value_amount, max_discount_amount, min_invoice_amount, workspace_ids,
                                 branch_ids, audience, named_customer_ids, how_applied, code, is_coupon, valid_from, valid_to,
                                 weekdays, time_from, time_to, budget_amount, uses_limit, per_customer_limit, apply_role_ids,
                                 is_active, created_by)
    values (v_caller.tenant_id, v_name, v_kind, v_value,
            case when v_kind = 'percent_off' then app.voucher_money_or_null(p_args ->> 'max_discount') end,
            coalesce(app.voucher_money_or_null(p_args ->> 'min_invoice'), 0),
            app.voucher_uuids(p_args -> 'workspace_ids'), app.voucher_uuids(p_args -> 'branch_ids'),
            coalesce(p_args ->> 'audience', 'everyone'),
            case when p_args ->> 'audience' = 'named' then app.voucher_uuids(p_args -> 'named_customer_ids') else '{}' end,
            v_how, v_code, v_coupon, v_from, v_to, v_days,
            nullif(p_args ->> 'time_from', '')::time, nullif(p_args ->> 'time_to', '')::time,
            app.voucher_money_or_null(p_args ->> 'budget'), app.voucher_int_or_null(p_args ->> 'uses_limit'),
            app.voucher_int_or_null(p_args ->> 'per_customer_limit'),
            app.voucher_uuids(p_args -> 'apply_role_ids'), coalesce((p_args ->> 'is_active')::boolean, true), v_caller.staff_id)
    returning * into v_out;
  else
    select * into v_old from public.vouchers v where v.tenant_id = v_caller.tenant_id and v.id = v_id for update;
    if v_old.id is null then
      perform app.jobs_fail('not_found', 'Voucher not found.', 'P0002');
    end if;
    -- Coupons stay coupons (their codes were handed out), and a used voucher keeps its kind.
    if v_old.is_coupon <> v_coupon
       or (v_old.kind <> v_kind and exists (select 1 from public.voucher_uses u where u.tenant_id = v_old.tenant_id
                                            and u.voucher_id = v_old.id)) then
      perform app.jobs_fail('voucher_kind_fixed', 'A voucher that was used, or a coupon, keeps its kind.');
    end if;
    update public.vouchers set
      name = v_name, kind = v_kind, value_amount = v_value,
      max_discount_amount = case when v_kind = 'percent_off' then app.voucher_money_or_null(p_args ->> 'max_discount') end,
      min_invoice_amount = coalesce(app.voucher_money_or_null(p_args ->> 'min_invoice'), 0),
      workspace_ids = app.voucher_uuids(p_args -> 'workspace_ids'), branch_ids = app.voucher_uuids(p_args -> 'branch_ids'),
      audience = coalesce(p_args ->> 'audience', 'everyone'),
      named_customer_ids = case when p_args ->> 'audience' = 'named' then app.voucher_uuids(p_args -> 'named_customer_ids') else '{}' end,
      how_applied = v_how, code = v_code, valid_from = v_from, valid_to = v_to, weekdays = v_days,
      time_from = nullif(p_args ->> 'time_from', '')::time, time_to = nullif(p_args ->> 'time_to', '')::time,
      budget_amount = app.voucher_money_or_null(p_args ->> 'budget'),
      uses_limit = app.voucher_int_or_null(p_args ->> 'uses_limit'),
      per_customer_limit = app.voucher_int_or_null(p_args ->> 'per_customer_limit'),
      apply_role_ids = app.voucher_uuids(p_args -> 'apply_role_ids'),
      is_active = coalesce((p_args ->> 'is_active')::boolean, v_old.is_active)
    where id = v_old.id
    returning * into v_out;
  end if;
  return jsonb_build_object('id', v_out.id);
exception
  -- A table check or a list naming another company's record: one plain refusal. Our own refusals
  -- (with a rule key) pass through unchanged.
  when check_violation or foreign_key_violation then
    get stacked diagnostics v_hint = pg_exception_hint;
    if coalesce(v_hint, '') <> '' then
      raise;
    end if;
    raise exception 'A voucher value is not valid.' using errcode = '22023', hint = 'voucher_invalid';
end;
$function$;

CREATE OR REPLACE FUNCTION app.voucher_switch(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller record;
  v_id     uuid;
begin
  select * into v_caller from app.jobs_caller();
  if not app.may_setting('vouchers', 'manage') then
    perform app.jobs_fail('not_allowed', 'You cannot change vouchers.', '42501');
  end if;
  update public.vouchers set is_active = (p_args ->> 'is_active')::boolean
  where tenant_id = v_caller.tenant_id and id = nullif(p_args ->> 'id', '')::uuid
  returning id into v_id;
  if v_id is null then
    perform app.jobs_fail('not_found', 'Voucher not found.', 'P0002');
  end if;
  return jsonb_build_object('id', v_id, 'is_active', (p_args ->> 'is_active')::boolean);
end;
$function$;

CREATE OR REPLACE FUNCTION app.voucher_make_coupons(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller record;
  v_v      public.vouchers;
  v_n      integer := app.voucher_int_or_null(p_args ->> 'count');
  v_made   integer := 0;
  v_alpha  constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  v_code   text;
  v_tries  integer := 0;
  v_bytes  bytea;
begin
  select * into v_caller from app.jobs_caller();
  if not app.may_setting('vouchers', 'manage') then
    perform app.jobs_fail('not_allowed', 'You cannot change vouchers.', '42501');
  end if;
  select * into v_v from public.vouchers v where v.tenant_id = v_caller.tenant_id and v.id = nullif(p_args ->> 'voucher_id', '')::uuid
  for update;
  if v_v.id is null or not v_v.is_coupon then
    perform app.jobs_fail('not_found', 'Coupon voucher not found.', 'P0002');
  end if;
  if v_n is null or v_n > 1000
     or v_n + (select count(*) from public.voucher_codes c where c.tenant_id = v_v.tenant_id and c.voucher_id = v_v.id) > 10000 then
    perform app.jobs_fail('coupon_count_invalid', 'Make 1 to 1,000 codes at a time, at most 10,000 per voucher.');
  end if;
  while v_made < v_n and v_tries < v_n * 5 loop
    v_tries := v_tries + 1;
    v_bytes := extensions.gen_random_bytes(8);
    select string_agg(substr(v_alpha, (get_byte(v_bytes, i) % 32) + 1, 1), '' order by i) into v_code
    from generate_series(0, 7) i;
    insert into public.voucher_codes (tenant_id, voucher_id, code, created_by)
    values (v_v.tenant_id, v_v.id, v_code, v_caller.staff_id)
    on conflict (tenant_id, code) do nothing;
    if found then
      v_made := v_made + 1;
    end if;
  end loop;
  -- Coupon codes have no row log; one line per batch says who made how many (card TC-P3M2-07).
  perform app.log_activity(v_v.tenant_id, 'loyalty.voucher.coupons_made', 'vouchers', v_v.id, null, null,
                           jsonb_build_object('count', v_made));
  return jsonb_build_object('made', v_made);
end;
$function$;

CREATE OR REPLACE FUNCTION public.voucher_list()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if v_tenant is null or not app.may_setting('vouchers', 'view') then
    return null;
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', v.id, 'name', v.name, 'kind', v.kind, 'value', v.value_amount,
             'max_discount', v.max_discount_amount, 'min_invoice', v.min_invoice_amount,
             'workspace_ids', to_jsonb(v.workspace_ids), 'branch_ids', to_jsonb(v.branch_ids),
             'audience', v.audience, 'named_customer_ids', to_jsonb(v.named_customer_ids),
             'how_applied', v.how_applied, 'code', v.code, 'is_coupon', v.is_coupon,
             'valid_from', v.valid_from, 'valid_to', v.valid_to,
             'weekdays', to_jsonb(v.weekdays), 'time_from', v.time_from, 'time_to', v.time_to,
             'budget', v.budget_amount, 'uses_limit', v.uses_limit, 'per_customer_limit', v.per_customer_limit,
             'apply_role_ids', to_jsonb(v.apply_role_ids), 'is_active', v.is_active,
             'is_used', t.uses > 0 or exists (select 1 from public.voucher_uses u
                                             where u.tenant_id = v.tenant_id and u.voucher_id = v.id),
             'uses', t.uses, 'discount_given', t.discount_amount,
             'coupons_made', (select count(*) from public.voucher_codes c where c.tenant_id = v.tenant_id and c.voucher_id = v.id),
             'coupons_used', (select count(*) from public.voucher_codes c
                              where c.tenant_id = v.tenant_id and c.voucher_id = v.id and c.used_at is not null),
             'created_at', v.created_at)
           order by v.is_active desc, v.valid_to desc, v.name)
    from public.vouchers v
    cross join lateral app.voucher_totals(v.tenant_id, v.id, null) t
    where v.tenant_id = v_tenant), '[]'::jsonb);
end;
$function$;

CREATE OR REPLACE FUNCTION public.voucher_coupon_codes(p_voucher_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if v_tenant is null or not app.may_setting('vouchers', 'view')
     or not exists (select 1 from public.vouchers v where v.tenant_id = v_tenant and v.id = p_voucher_id) then
    return null;
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('code', c.code, 'used_at', c.used_at, 'created_at', c.created_at)
                     order by c.created_at, c.code)
    from public.voucher_codes c where c.tenant_id = v_tenant and c.voucher_id = p_voucher_id), '[]'::jsonb);
end;
$function$;

CREATE OR REPLACE FUNCTION app.can_read_loyalty()
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$#variable_conflict use_column
begin
  return (select q.v from (
select app.permission_scope('customers.view') = 'full'
      or app.permission_scope('loyalty.redeem_points') = 'full'
      or app.has_permission('loyalty.sell_membership')
      or app.has_permission('loyalty.manage_settings')
      or app.has_permission('loyalty.manage_vouchers')
      or app.may_setting('loyalty', 'view') or app.may_setting('vouchers', 'view')
      or app.may_setting('memberships', 'view') or app.may_setting('referrals', 'view') or app.may_setting('delivery_offers', 'view')
  ) as q(v) limit 1);
end;$function$;

CREATE OR REPLACE FUNCTION app.earnings_can_manage_rules()
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$#variable_conflict use_column
begin
  return (select q.v from (
select app.may_setting('incentive_rules', 'manage')
  ) as q(v) limit 1);
end;$function$;

CREATE OR REPLACE FUNCTION app.earnings_save_rule(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_caller record;
  v_rule   jsonb;
  v_id     uuid := nullif(p_args ->> 'rule_id', '')::uuid;
  v_old    public.incentive_rules;
  v_t      jsonb;
  v_i      integer := 0;
begin
  select * into v_caller from app.jobs_caller();
  if not app.may_setting('incentive_rules', 'manage') then
    perform app.jobs_fail('not_allowed', 'Only the Owner manages incentive rules.', '42501');
  end if;
  v_rule := app.incentive_parse_rule(p_args, v_caller.tenant_id);

  if exists (select 1 from public.incentive_rules r
             where r.tenant_id = v_caller.tenant_id and lower(r.rule_name) = lower(v_rule ->> 'rule_name')
               and r.id is distinct from v_id) then
    perform app.jobs_fail('rule_name_taken', 'Another rule has this name.');
  end if;

  if v_id is null then
    insert into public.incentive_rules (tenant_id, rule_name, is_all_branches, branch_ids, workspace_ids, who_earns,
                                        is_all_roles, role_ids, basis, percent, flat_amount, tier_measure,
                                        active_from, active_to, is_active, created_by)
    values (v_caller.tenant_id, v_rule ->> 'rule_name', (v_rule ->> 'is_all_branches')::boolean,
            app.earnings_uuid_list(v_rule -> 'branch_ids'), app.earnings_uuid_list(v_rule -> 'workspace_ids'),
            v_rule ->> 'who_earns', (v_rule ->> 'is_all_roles')::boolean, app.earnings_uuid_list(v_rule -> 'role_ids'),
            v_rule ->> 'basis', (v_rule ->> 'percent')::numeric, (v_rule ->> 'flat_amount')::numeric,
            v_rule ->> 'tier_measure', (v_rule ->> 'active_from')::date, (v_rule ->> 'active_to')::date,
            (v_rule ->> 'is_active')::boolean, v_caller.staff_id)
    returning id into v_id;
  else
    select * into v_old from public.incentive_rules r where r.tenant_id = v_caller.tenant_id and r.id = v_id for update;
    if v_old.id is null then
      perform app.jobs_fail('not_found', 'Rule not found.', 'P0002');
    end if;
    if v_old.first_used_at is not null then
      -- Used: only the name, the Active switch and the end date may change (DL-111).
      if app.incentive_rule_json(v_old) - array['id', 'rule_name', 'is_active', 'active_to']
         is distinct from v_rule - array['rule_name', 'is_active', 'active_to'] then
        perform app.jobs_fail('rule_used', 'This rule has made incentive lines, so its terms are fixed. Pause it and make a new rule.');
      end if;
      -- The end date may not move before a day the rule already paid for (DL-120).
      if (v_rule ->> 'active_to')::date < (select max(l.earned_on) from public.incentive_lines l
                                           where l.tenant_id = v_caller.tenant_id and l.rule_id = v_id
                                             and l.line_kind = 'earning' and l.status <> 'rejected') then
        perform app.jobs_fail('end_before_lines', 'This rule has already paid for jobs completed after that day. Pick a later end date.');
      end if;
      update public.incentive_rules r
      set rule_name = v_rule ->> 'rule_name', is_active = (v_rule ->> 'is_active')::boolean,
          active_to = (v_rule ->> 'active_to')::date
      where r.id = v_id;
      return jsonb_build_object('rule_id', v_id);
    end if;
    update public.incentive_rules r
    set rule_name = v_rule ->> 'rule_name', is_all_branches = (v_rule ->> 'is_all_branches')::boolean,
        branch_ids = app.earnings_uuid_list(v_rule -> 'branch_ids'),
        workspace_ids = app.earnings_uuid_list(v_rule -> 'workspace_ids'), who_earns = v_rule ->> 'who_earns',
        is_all_roles = (v_rule ->> 'is_all_roles')::boolean, role_ids = app.earnings_uuid_list(v_rule -> 'role_ids'),
        basis = v_rule ->> 'basis', percent = (v_rule ->> 'percent')::numeric,
        flat_amount = (v_rule ->> 'flat_amount')::numeric, tier_measure = v_rule ->> 'tier_measure',
        active_from = (v_rule ->> 'active_from')::date, active_to = (v_rule ->> 'active_to')::date,
        is_active = (v_rule ->> 'is_active')::boolean
    where r.id = v_id;
    -- An unused rule's tiers are settings, replaced as a whole (the activity log keeps the old ones).
    delete from public.incentive_rule_tiers t where t.tenant_id = v_caller.tenant_id and t.rule_id = v_id;
  end if;

  for v_t in select x from jsonb_array_elements(v_rule -> 'tiers') x loop
    v_i := v_i + 1;
    insert into public.incentive_rule_tiers (tenant_id, rule_id, from_value, to_value, tier_amount, tier_percent, sort_order, created_by)
    values (v_caller.tenant_id, v_id, (v_t ->> 'from_value')::numeric, (v_t ->> 'to_value')::numeric,
            (v_t ->> 'tier_amount')::numeric, (v_t ->> 'tier_percent')::numeric, v_i, v_caller.staff_id);
  end loop;
  return jsonb_build_object('rule_id', v_id);
end;
$function$;

CREATE OR REPLACE FUNCTION app.earnings_set_rule_active(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_caller record;
  v_id     uuid := (p_args ->> 'rule_id')::uuid;
begin
  select * into v_caller from app.jobs_caller();
  if not app.may_setting('incentive_rules', 'manage') then
    perform app.jobs_fail('not_allowed', 'Only the Owner manages incentive rules.', '42501');
  end if;
  if p_args ->> 'is_active' not in ('true', 'false') then
    perform app.jobs_fail('value_invalid', 'Choose on or off.', '22023');
  end if;
  update public.incentive_rules r set is_active = (p_args ->> 'is_active')::boolean
  where r.tenant_id = v_caller.tenant_id and r.id = v_id;
  if not found then
    perform app.jobs_fail('not_found', 'Rule not found.', 'P0002');
  end if;
  return jsonb_build_object('rule_id', v_id);
end;
$function$;

CREATE OR REPLACE FUNCTION public.earnings_rules()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tenant uuid := app.current_tenant_id();
  v_today  date;
begin
  if v_tenant is null or not app.may_setting('incentive_rules', 'view') then
    return null;
  end if;
  v_today := app.tenant_today(v_tenant);
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', r.id, 'rule_name', r.rule_name, 'basis', r.basis, 'who_earns', r.who_earns,
             'percent', r.percent, 'flat_amount', r.flat_amount, 'tier_measure', r.tier_measure,
             'active_from', r.active_from, 'active_to', r.active_to, 'is_active', r.is_active,
             'is_used', r.first_used_at is not null,
             'is_current', r.is_active and r.active_from <= v_today and (r.active_to is null or r.active_to >= v_today),
             'workspace_names', (select coalesce(jsonb_agg(w.display_name order by w.sort_order, w.display_name), '[]')
                                 from public.workspaces w where w.tenant_id = r.tenant_id and w.id = any (r.workspace_ids)),
             'is_all_branches', r.is_all_branches, 'branch_count', cardinality(r.branch_ids),
             'line_count', (select count(*) from public.incentive_lines l where l.tenant_id = r.tenant_id and l.rule_id = r.id))
           order by r.is_active desc, lower(r.rule_name))
    from public.incentive_rules r where r.tenant_id = v_tenant), '[]');
end;
$function$;

CREATE OR REPLACE FUNCTION public.earnings_rule(p_rule_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tenant uuid := app.current_tenant_id();
  v_rule   public.incentive_rules;
begin
  if v_tenant is null or not app.may_setting('incentive_rules', 'view') then
    return null;
  end if;
  select * into v_rule from public.incentive_rules r where r.tenant_id = v_tenant and r.id = p_rule_id;
  if v_rule.id is null then
    return null;
  end if;
  return app.incentive_rule_json(v_rule) - 'tenant_id' || jsonb_build_object('is_used', v_rule.first_used_at is not null);
end;
$function$;

CREATE OR REPLACE FUNCTION public.earnings_options()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if v_tenant is null or not app.may_setting('incentive_rules', 'view') then
    return null;
  end if;
  return jsonb_build_object(
    'today', app.tenant_today(v_tenant),
    'workspaces', coalesce((select jsonb_agg(jsonb_build_object(
                     'id', w.id, 'name', w.display_name, 'is_active', w.is_active, 'team_split', w.team_split,
                     'is_lead_worker_used', w.is_lead_worker_used, 'lead_worker_share_percent', w.lead_worker_share_percent)
                     order by w.sort_order, w.display_name)
                   from public.workspaces w where w.tenant_id = v_tenant), '[]'),
    'branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'is_active', b.is_active)
                     order by b.name)
                   from public.branches b where b.tenant_id = v_tenant), '[]'),
    'roles', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name) order by r.name)
                   from public.roles r where r.tenant_id = v_tenant), '[]'));
end;
$function$;

alter policy flag_types_insert on public.flag_types
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('customer_flags'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy flag_types_update on public.flag_types
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('customer_flags'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)))
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('customer_flags'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy message_templates_insert on public.message_templates
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('templates'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy message_templates_update on public.message_templates
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('templates'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)))
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('templates'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy payment_modes_insert on public.payment_modes
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('payment_modes'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy payment_modes_update on public.payment_modes
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('payment_modes'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)))
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('payment_modes'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy quick_entry_buttons_insert on public.quick_entry_buttons
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('quick_entry'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy quick_entry_buttons_update on public.quick_entry_buttons
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('quick_entry'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)))
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('quick_entry'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy quick_entry_button_branches_insert on public.quick_entry_button_branches
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('quick_entry'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy quick_entry_button_branches_update on public.quick_entry_button_branches
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('quick_entry'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)))
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('quick_entry'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy transport_options_insert on public.transport_options
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('transport'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy transport_options_update on public.transport_options
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('transport'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)))
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('transport'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy workspace_custom_fields_insert on public.workspace_custom_fields
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('custom_fields'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy workspace_custom_fields_update on public.workspace_custom_fields
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('custom_fields'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)))
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('custom_fields'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy workspace_stages_insert on public.workspace_stages
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('stages'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy workspace_stages_update on public.workspace_stages
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('stages'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)))
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('stages'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy workspace_upload_rules_update on public.workspace_upload_rules
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('order_uploads'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)))
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('order_uploads'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy workspaces_insert on public.workspaces
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('workspaces'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy workspaces_update on public.workspaces
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('workspaces'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)))
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('workspaces'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy vehicles_insert on public.vehicles
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('vehicles'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy vehicles_update on public.vehicles
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('vehicles'::text, 'manage'::text) AS has_permission) AND (( SELECT app.is_owner() AS is_owner) OR ( SELECT app.has_permission('access.all_branches'::text) AS has_permission) OR (created_by = ( SELECT app.current_staff_id() AS current_staff_id)) OR (EXISTS ( SELECT 1
   FROM vehicle_branches l
  WHERE ((l.vehicle_id = vehicles.id) AND l.is_enabled AND (l.branch_id = ANY (( SELECT app.visible_branch_ids() AS visible_branch_ids)::uuid[]))))))) OR ( SELECT app.is_super_admin() AS is_super_admin)))
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('vehicles'::text, 'manage'::text) AS has_permission) AND (( SELECT app.is_owner() AS is_owner) OR ( SELECT app.has_permission('access.all_branches'::text) AS has_permission) OR (created_by = ( SELECT app.current_staff_id() AS current_staff_id)) OR (EXISTS ( SELECT 1
   FROM vehicle_branches l
  WHERE ((l.vehicle_id = vehicles.id) AND l.is_enabled AND (l.branch_id = ANY (( SELECT app.visible_branch_ids() AS visible_branch_ids)::uuid[]))))))) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy vehicle_branches_insert on public.vehicle_branches
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('vehicles'::text, 'manage'::text) AS has_permission) AND (branch_id = ANY (( SELECT app.visible_branch_ids() AS visible_branch_ids)::uuid[]))) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy vehicle_branches_update on public.vehicle_branches
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('vehicles'::text, 'manage'::text) AS has_permission) AND (branch_id = ANY (( SELECT app.visible_branch_ids() AS visible_branch_ids)::uuid[]))) OR ( SELECT app.is_super_admin() AS is_super_admin)))
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('vehicles'::text, 'manage'::text) AS has_permission) AND (branch_id = ANY (( SELECT app.visible_branch_ids() AS visible_branch_ids)::uuid[]))) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy external_drivers_insert on public.external_drivers
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('external_drivers'::text, 'manage'::text) AS has_permission)) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy external_drivers_update on public.external_drivers
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('external_drivers'::text, 'manage'::text) AS has_permission) AND (( SELECT app.is_owner() AS is_owner) OR ( SELECT app.has_permission('access.all_branches'::text) AS has_permission) OR (created_by = ( SELECT app.current_staff_id() AS current_staff_id)) OR (EXISTS ( SELECT 1
   FROM external_driver_branches l
  WHERE ((l.driver_id = external_drivers.id) AND l.is_enabled AND (l.branch_id = ANY (( SELECT app.visible_branch_ids() AS visible_branch_ids)::uuid[]))))))) OR ( SELECT app.is_super_admin() AS is_super_admin)))
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('external_drivers'::text, 'manage'::text) AS has_permission) AND (( SELECT app.is_owner() AS is_owner) OR ( SELECT app.has_permission('access.all_branches'::text) AS has_permission) OR (created_by = ( SELECT app.current_staff_id() AS current_staff_id)) OR (EXISTS ( SELECT 1
   FROM external_driver_branches l
  WHERE ((l.driver_id = external_drivers.id) AND l.is_enabled AND (l.branch_id = ANY (( SELECT app.visible_branch_ids() AS visible_branch_ids)::uuid[]))))))) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy external_driver_branches_insert on public.external_driver_branches
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('external_drivers'::text, 'manage'::text) AS has_permission) AND (branch_id = ANY (( SELECT app.visible_branch_ids() AS visible_branch_ids)::uuid[]))) OR ( SELECT app.is_super_admin() AS is_super_admin)));
alter policy external_driver_branches_update on public.external_driver_branches
  using ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('external_drivers'::text, 'manage'::text) AS has_permission) AND (branch_id = ANY (( SELECT app.visible_branch_ids() AS visible_branch_ids)::uuid[]))) OR ( SELECT app.is_super_admin() AS is_super_admin)))
  with check ((((tenant_id = ( SELECT app.current_tenant_id() AS current_tenant_id)) AND ( SELECT app.may_setting('external_drivers'::text, 'manage'::text) AS has_permission) AND (branch_id = ANY (( SELECT app.visible_branch_ids() AS visible_branch_ids)::uuid[]))) OR ( SELECT app.is_super_admin() AS is_super_admin)));
