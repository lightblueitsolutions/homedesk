-- Standard 8.1 §5.7 "Recovery", §6.1 and §22.6 (DL-5870, card TC-P22M13-28). Resetting the two-step sign-in of
-- somebody who lost their phone:
--   * the Super Admin, or a role with the new right "Reset a person's two-step sign-in" (no role has it at first)
--     for the people whom that role manages; never one's own, never a Super Admin's by somebody else;
--   * the page asks first whether the person was recognised outside HomeDesk, and the Audit Trail keeps the answer;
--   * the AI apps of the person end with it, also when no browser is signed in.
-- Changes no row of a company.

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
  ('access.reset_two_factor', 'access', 440),
  ('access.view_staff_documents', 'access', 450),
  ('messaging.view_ratings', 'messaging', 460),
  ('messaging.send_announcements', 'messaging', 470),
  ('access.manage_settings', 'access', 480),
  ('insights.view_dashboard', 'insights', 490),
  ('insights.compare_branches', 'insights', 500),
  ('insights.reconciliation_upload', 'insights', 510),
  ('access.all_branches', 'access', 520),
  ('access.branch_formats', 'access', 530),
  ('access.view_activity_log', 'access', 540),
  ('access.export_activity_log', 'access', 550),
  ('ai_assistant.view', 'ai_assistant', 560),
  ('ai_assistant.manage', 'ai_assistant', 570),
  ('insights.view_reports', 'insights', 580),
  ('insights.export_data', 'insights', 590),
  ('reports.points.view', 'reports', 600),
  ('reports.points.export', 'reports', 610),
  ('reports.vouchers.view', 'reports', 620),
  ('reports.vouchers.export', 'reports', 630),
  ('reports.campaigns.view', 'reports', 640),
  ('reports.campaigns.export', 'reports', 650),
  ('insights.view_money_reports', 'insights', 660),
  ('settings.templates.view', 'settings', 670),
  ('settings.templates.manage', 'settings', 680),
  ('settings.payment_modes.view', 'settings', 690),
  ('settings.payment_modes.manage', 'settings', 700),
  ('settings.payment_modes.delete', 'settings', 710),
  ('settings.staff_document_types.view', 'settings', 720),
  ('settings.staff_document_types.manage', 'settings', 730),
  ('settings.workspaces.view', 'settings', 740),
  ('settings.workspaces.manage', 'settings', 750),
  ('settings.custom_fields.view', 'settings', 760),
  ('settings.custom_fields.manage', 'settings', 770),
  ('settings.stages.view', 'settings', 780),
  ('settings.stages.manage', 'settings', 790),
  ('settings.external_drivers.view', 'settings', 800),
  ('settings.external_drivers.manage', 'settings', 810),
  ('settings.photo_checklist.view', 'settings', 820),
  ('settings.photo_checklist.manage', 'settings', 830),
  ('settings.vehicles.view', 'settings', 840),
  ('settings.vehicles.manage', 'settings', 850),
  ('settings.customer_flags.view', 'settings', 860),
  ('settings.customer_flags.manage', 'settings', 870),
  ('settings.memberships.view', 'settings', 880),
  ('settings.memberships.manage', 'settings', 890),
  ('settings.vouchers.view', 'settings', 900),
  ('settings.vouchers.manage', 'settings', 910),
  ('settings.booking_rules.view', 'settings', 920),
  ('settings.booking_rules.manage', 'settings', 930),
  ('settings.complaint_rules.view', 'settings', 940),
  ('settings.complaint_rules.manage', 'settings', 950),
  ('settings.delay_alerts.view', 'settings', 960),
  ('settings.delay_alerts.manage', 'settings', 970),
  ('settings.order_uploads.view', 'settings', 980),
  ('settings.order_uploads.manage', 'settings', 990),
  ('settings.quick_entry.view', 'settings', 1000),
  ('settings.quick_entry.manage', 'settings', 1010),
  ('settings.transport.view', 'settings', 1020),
  ('settings.transport.manage', 'settings', 1030),
  ('settings.delivery_offers.view', 'settings', 1040),
  ('settings.delivery_offers.manage', 'settings', 1050),
  ('settings.incentive_rules.view', 'settings', 1060),
  ('settings.incentive_rules.manage', 'settings', 1070),
  ('settings.loyalty.view', 'settings', 1080),
  ('settings.loyalty.manage', 'settings', 1090),
  ('settings.referrals.view', 'settings', 1100),
  ('settings.referrals.manage', 'settings', 1110)
on conflict (key) do update
  set module = excluded.module, sort_order = excluded.sort_order
  where public.permission_keys.module is distinct from excluded.module
     or public.permission_keys.sort_order is distinct from excluded.sort_order;

delete from public.role_permissions where permission_key not in ('jobs.view_queue', 'jobs.create_first_entry', 'jobs.move_stage', 'jobs.cancel', 'jobs.approve_verification', 'jobs.dispatch', 'jobs.approve_cancellation', 'jobs.edit_completed', 'jobs.restore_recycle_bin', 'jobs.manage_recurring', 'jobs.manage_complaints', 'leads.work_own', 'leads.import_assign', 'field.manage_vehicles', 'customers.view', 'customers.edit', 'customers.anonymise', 'customers.import', 'customers.remove_flag', 'customers.change_mobile', 'customers.merge', 'customers.set_vip', 'customers.manage_free_delivery', 'money.view_all_cash', 'money.record_payment', 'money.make_correction', 'money.receive_handover', 'money.close_day', 'money.set_pay_later_limits', 'loyalty.manage_settings', 'loyalty.approve_compensation', 'loyalty.redeem_points', 'loyalty.sell_membership', 'loyalty.manage_vouchers', 'earnings.view_own', 'earnings.approve', 'earnings.manage_rules', 'earnings.mark_settled', 'earnings.manage_payment_profiles', 'earnings.settle_driver_payouts', 'access.manage_staff', 'access.unblock_accounts', 'access.issue_reset_links', 'access.reset_two_factor', 'access.view_staff_documents', 'messaging.view_ratings', 'messaging.send_announcements', 'access.manage_settings', 'insights.view_dashboard', 'insights.compare_branches', 'insights.reconciliation_upload', 'access.all_branches', 'access.branch_formats', 'access.view_activity_log', 'access.export_activity_log', 'ai_assistant.view', 'ai_assistant.manage', 'insights.view_reports', 'insights.export_data', 'reports.points.view', 'reports.points.export', 'reports.vouchers.view', 'reports.vouchers.export', 'reports.campaigns.view', 'reports.campaigns.export', 'insights.view_money_reports', 'settings.templates.view', 'settings.templates.manage', 'settings.payment_modes.view', 'settings.payment_modes.manage', 'settings.payment_modes.delete', 'settings.staff_document_types.view', 'settings.staff_document_types.manage', 'settings.workspaces.view', 'settings.workspaces.manage', 'settings.custom_fields.view', 'settings.custom_fields.manage', 'settings.stages.view', 'settings.stages.manage', 'settings.external_drivers.view', 'settings.external_drivers.manage', 'settings.photo_checklist.view', 'settings.photo_checklist.manage', 'settings.vehicles.view', 'settings.vehicles.manage', 'settings.customer_flags.view', 'settings.customer_flags.manage', 'settings.memberships.view', 'settings.memberships.manage', 'settings.vouchers.view', 'settings.vouchers.manage', 'settings.booking_rules.view', 'settings.booking_rules.manage', 'settings.complaint_rules.view', 'settings.complaint_rules.manage', 'settings.delay_alerts.view', 'settings.delay_alerts.manage', 'settings.order_uploads.view', 'settings.order_uploads.manage', 'settings.quick_entry.view', 'settings.quick_entry.manage', 'settings.transport.view', 'settings.transport.manage', 'settings.delivery_offers.view', 'settings.delivery_offers.manage', 'settings.incentive_rules.view', 'settings.incentive_rules.manage', 'settings.loyalty.view', 'settings.loyalty.manage', 'settings.referrals.view', 'settings.referrals.manage');
delete from public.permission_keys where key not in ('jobs.view_queue', 'jobs.create_first_entry', 'jobs.move_stage', 'jobs.cancel', 'jobs.approve_verification', 'jobs.dispatch', 'jobs.approve_cancellation', 'jobs.edit_completed', 'jobs.restore_recycle_bin', 'jobs.manage_recurring', 'jobs.manage_complaints', 'leads.work_own', 'leads.import_assign', 'field.manage_vehicles', 'customers.view', 'customers.edit', 'customers.anonymise', 'customers.import', 'customers.remove_flag', 'customers.change_mobile', 'customers.merge', 'customers.set_vip', 'customers.manage_free_delivery', 'money.view_all_cash', 'money.record_payment', 'money.make_correction', 'money.receive_handover', 'money.close_day', 'money.set_pay_later_limits', 'loyalty.manage_settings', 'loyalty.approve_compensation', 'loyalty.redeem_points', 'loyalty.sell_membership', 'loyalty.manage_vouchers', 'earnings.view_own', 'earnings.approve', 'earnings.manage_rules', 'earnings.mark_settled', 'earnings.manage_payment_profiles', 'earnings.settle_driver_payouts', 'access.manage_staff', 'access.unblock_accounts', 'access.issue_reset_links', 'access.reset_two_factor', 'access.view_staff_documents', 'messaging.view_ratings', 'messaging.send_announcements', 'access.manage_settings', 'insights.view_dashboard', 'insights.compare_branches', 'insights.reconciliation_upload', 'access.all_branches', 'access.branch_formats', 'access.view_activity_log', 'access.export_activity_log', 'ai_assistant.view', 'ai_assistant.manage', 'insights.view_reports', 'insights.export_data', 'reports.points.view', 'reports.points.export', 'reports.vouchers.view', 'reports.vouchers.export', 'reports.campaigns.view', 'reports.campaigns.export', 'insights.view_money_reports', 'settings.templates.view', 'settings.templates.manage', 'settings.payment_modes.view', 'settings.payment_modes.manage', 'settings.payment_modes.delete', 'settings.staff_document_types.view', 'settings.staff_document_types.manage', 'settings.workspaces.view', 'settings.workspaces.manage', 'settings.custom_fields.view', 'settings.custom_fields.manage', 'settings.stages.view', 'settings.stages.manage', 'settings.external_drivers.view', 'settings.external_drivers.manage', 'settings.photo_checklist.view', 'settings.photo_checklist.manage', 'settings.vehicles.view', 'settings.vehicles.manage', 'settings.customer_flags.view', 'settings.customer_flags.manage', 'settings.memberships.view', 'settings.memberships.manage', 'settings.vouchers.view', 'settings.vouchers.manage', 'settings.booking_rules.view', 'settings.booking_rules.manage', 'settings.complaint_rules.view', 'settings.complaint_rules.manage', 'settings.delay_alerts.view', 'settings.delay_alerts.manage', 'settings.order_uploads.view', 'settings.order_uploads.manage', 'settings.quick_entry.view', 'settings.quick_entry.manage', 'settings.transport.view', 'settings.transport.manage', 'settings.delivery_offers.view', 'settings.delivery_offers.manage', 'settings.incentive_rules.view', 'settings.incentive_rules.manage', 'settings.loyalty.view', 'settings.loyalty.manage', 'settings.referrals.view', 'settings.referrals.manage');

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
  -- An AI app never reaches the parts that are the Owner's alone, even when the Owner's own session
  -- started it: app.is_owner() already says no to it, and the Owner's keys must not say yes.
  if not p_legacy and app.session_is_ai_connector() then
    return false;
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

create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare
  v_def   text := pg_get_functiondef(p_function);
  v_found integer := (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from);
begin
  if v_found <> 1 then
    raise exception 'two-step reset: % has "%" % times, expected once', p_function, p_from, v_found;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

select pg_temp.swap('public.sign_in_action(uuid,inet,text,jsonb)',
$a$    -- {staff_id}: the Super Admin, for anyone in the company but themself (another Super Admin
    -- resets a Super Admin who lost everything).
    if not app.is_owner() then
      perform app.admin_fail('not_allowed', 'Only the Super Admin resets two-factor.', '42501');
    end if;
$a$,
$a$    -- {staff_id, identity_checked}: the Super Admin, for anyone in the company but themself (another
    -- Super Admin resets a Super Admin who lost everything), or a role with the right to it, for the
    -- people whom that role manages (standard 8.1 §5.7, DL-5870).
    if app.session_is_ai_connector() or not app.is_owner() and not app.has_permission('access.reset_two_factor') then
      perform app.admin_fail('not_allowed', 'You cannot reset two-step sign-in.', '42501');
    end if;
$a$);
select pg_temp.swap('public.sign_in_action(uuid,inet,text,jsonb)',
$a$      perform app.admin_fail('staff_invalid', 'Choose someone else in this company.');
    end if;
    perform app.two_factor_reset(v_sp, 'super_admin', null);
$a$,
$a$      perform app.admin_fail('staff_invalid', 'Choose someone else in this company.');
    end if;
    if not app.is_owner() and not (app.can_see_staff(v_sp.id) and app.role_assignable_by_caller(v_sp.role_id)) then
      perform app.admin_fail('not_allowed', 'You cannot reset two-step sign-in for this person.', '42501');
    end if;
    -- Whoever asks for a reset may be the thief: the person is recognised outside HomeDesk first.
    if (p_args ->> 'identity_checked') is distinct from 'true' then
      perform app.admin_fail('identity_first', 'Make sure who is asking first.');
    end if;
    perform app.two_factor_reset(v_sp, case when app.is_owner() then 'super_admin' else 'staff' end, null);
$a$);

select pg_temp.swap('app.two_factor_reset(public.staff_profiles,text,text)',
$a$    delete from app_auth.trusted_devices where user_id = p_sp.user_id;
$a$,
$a$    delete from app_auth.trusted_devices where user_id = p_sp.user_id;
    -- Before the devices, so that the reason of the AI apps is the reset.
    perform app.ai_end_where(p_sp.tenant_id, p_sp.id, null, 'two_factor_reset',
                             case when p_by <> 'product_admin' then app.current_staff_id() end);
$a$);
select pg_temp.swap('app.two_factor_reset(public.staff_profiles,text,text)',
$a$                           jsonb_build_object('by', p_by, 'reason', p_reason));$a$,
$a$                           jsonb_build_object('by', p_by, 'reason', p_reason,
                                              'identity_checked', case when p_by <> 'product_admin' then true end));$a$);

drop function pg_temp.swap(regprocedure, text, text);
