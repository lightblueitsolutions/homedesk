-- LBIT standard 6.1 §22, AI assistant (MCP): switched on per role only (Ibrahim, 13 Dec 2026).
-- Tier C: the AI gate and its defaults (card TC-P11M28-01) and permissions (card TC-P11M28-02).
-- Decisions DL-3920 to DL-3925 and DL-5258.
--
-- Ibrahim found three AI controls too many: a company-wide switch in Settings, an "AI assistant"
-- card on each role, and two AI permission rows in the role's permission list. Now there is one:
--   * Role Master: one "AI assistant (MCP)" setting per role. No for every role (new and copied
--     included), always Yes for the Owner role (shown as Super Admin). To stop AI for the company,
--     the Super Admin sets the roles to No.
--   * Nothing reads the company-wide switch (tenant_settings.is_ai_connector_on) any more and nobody
--     can change it. The column and its function are taken away in a later step, once this one has
--     run live (add first, remove later). The permission keys ai_assistant.view and
--     ai_assistant.manage go: Rule Settings, AI Assistant (every connection, Disconnect all,
--     everyone's AI Activity) is for the Super Admin.
--   * A person whose role has it sees AI Assistant in their own menu, with their own switch, now
--     Off by default. The link to paste into an AI app shows only once they switch it On.
--   * The plan lock (§22.4) moves from the company switch to the role setting: "ai_assistant" is a
--     plan module, on in every plan today. When HomeDesk switches it off for a company's plan (or
--     for the company), roles cannot be set to Yes and the gate refuses every AI token ('plan').
-- What ends connections at once (§22): a role set to No, a person's own switch Off, a change to a role
-- without it, an inactive account, Disconnect, Sign out everywhere, and now the plan without it.
--
-- Existing data: nobody gains AI access through this change.
--   * A company whose switch was Off: its roles other than the Owner role go back to No.
--   * Every person's own switch goes Off, except a person with an AI app connected right now (they
--     switched it on and use it): theirs stays On and their connection keeps working.

-- ===========================================================================
-- 1. The plan lock: "ai_assistant" becomes a plan module (§22.4)
-- ===========================================================================

create or replace function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare
  v_def   text := pg_get_functiondef(p_function);
  v_found integer := (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from);
begin
  if v_found <> 1 then
    raise exception 'AI per role: % has "%" % times, expected once', p_function, p_from, v_found;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

select pg_temp.swap('app.p4_module_keys()', '''insights''', '''insights'', ''ai_assistant''');

-- On in every plan for now; HomeDesk's console switches it per plan or per company.
insert into public.plan_modules (plan_id, module_key, is_on)
select p.id, 'ai_assistant', true from public.plans p
on conflict (plan_id, module_key) do nothing;
-- The console switches a part for one company by changing that company's row: every company needs one
-- (new companies get theirs when they are created).
insert into public.tenant_module_overrides (tenant_id, module_key)
select s.tenant_id, 'ai_assistant' from public.tenant_subscriptions s
on conflict (tenant_id, module_key) do nothing;

-- Taken out of the plan: the company's AI apps are disconnected at once, like after any other switch.
-- They do not come back by themselves when the plan has it again.
alter table app_auth.ai_connections drop constraint ai_connections_ended_reason_check;
alter table app_auth.ai_connections add constraint ai_connections_ended_reason_check check (ended_reason in
  ('own', 'own_all', 'own_switch', 'admin', 'admin_all', 'tenant_off', 'plan_off', 'role_off', 'user_off',
   'signed_out_everywhere', 'two_factor_reset'));

create function app.tg_ai_plan_off() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  perform app.ai_end_where(t.tenant_id, null, null, 'plan_off', null)
  from (select distinct c.tenant_id from app_auth.ai_connections c where c.ended_at is null) t
  where not app.module_on(t.tenant_id, 'ai_assistant');
  return null;
end;
$$;
revoke all on function app.tg_ai_plan_off() from public, anon, authenticated;
create trigger plan_modules_ai_off after update of is_on on public.plan_modules
  for each statement execute function app.tg_ai_plan_off();
create trigger tenant_module_overrides_ai_off after insert or update of override_state on public.tenant_module_overrides
  for each statement execute function app.tg_ai_plan_off();
create trigger tenant_subscriptions_ai_off after update of plan_id on public.tenant_subscriptions
  for each statement execute function app.tg_ai_plan_off();

-- ===========================================================================
-- 2. Existing data, before the company switch stops counting (nobody gains access)
-- ===========================================================================

update public.roles r set ai_assistant = false
from public.tenant_settings ts
where ts.tenant_id = r.tenant_id and not ts.is_ai_connector_on
  and r.ai_assistant and not (r.is_built_in and r.base_key = 'owner');

update public.staff_profiles sp set ai_access_on = false
where sp.ai_access_on
  and not exists (select 1 from app_auth.ai_connections c
                  where c.tenant_id = sp.tenant_id and c.staff_id = sp.id and c.ended_at is null);

-- §22.6: a person's own switch is Off until they switch it On.
alter table public.staff_profiles alter column ai_access_on set default false;
comment on column public.staff_profiles.ai_access_on is
  'My AI access (standard 6.1 §22.6): Off by default. On shows the link to connect an AI app; Off disconnects every AI the person connected and refuses new ones.';

-- The Owner role always has it (§22.5).
update public.roles set ai_assistant = true where is_built_in and base_key = 'owner' and not ai_assistant;
comment on column public.roles.ai_assistant is
  'AI assistant (MCP): users of this role may connect an AI app (standard 6.1 §22.5). No by default; always Yes for the Owner role. The only AI switch.';

-- ===========================================================================
-- 3. The company switch counts no more: nothing below reads it, and nobody can change it
-- ===========================================================================

revoke execute on function public.set_ai_assistant_access(boolean) from public, anon, authenticated, service_role;
comment on column public.tenant_settings.is_ai_connector_on is
  'Not used since the AI assistant is set per role only (DL-3920). Removed in a later step.';

-- ===========================================================================
-- 4. The AI permission keys go: one AI setting per role (§22.5)
-- ===========================================================================

-- The whole list, as the code has it: the two AI keys are no longer in it.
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
  ('insights.view_reports', 'insights', 550),
  ('insights.export_data', 'insights', 560),
  ('reports.points.view', 'reports', 570),
  ('reports.points.export', 'reports', 580),
  ('reports.vouchers.view', 'reports', 590),
  ('reports.vouchers.export', 'reports', 600),
  ('reports.campaigns.view', 'reports', 610),
  ('reports.campaigns.export', 'reports', 620),
  ('insights.view_money_reports', 'insights', 630),
  ('settings.templates.view', 'settings', 640),
  ('settings.templates.manage', 'settings', 650),
  ('settings.payment_modes.view', 'settings', 660),
  ('settings.payment_modes.manage', 'settings', 670),
  ('settings.payment_modes.delete', 'settings', 680),
  ('settings.staff_document_types.view', 'settings', 690),
  ('settings.staff_document_types.manage', 'settings', 700),
  ('settings.workspaces.view', 'settings', 710),
  ('settings.workspaces.manage', 'settings', 720),
  ('settings.custom_fields.view', 'settings', 730),
  ('settings.custom_fields.manage', 'settings', 740),
  ('settings.stages.view', 'settings', 750),
  ('settings.stages.manage', 'settings', 760),
  ('settings.external_drivers.view', 'settings', 770),
  ('settings.external_drivers.manage', 'settings', 780),
  ('settings.photo_checklist.view', 'settings', 790),
  ('settings.photo_checklist.manage', 'settings', 800),
  ('settings.vehicles.view', 'settings', 810),
  ('settings.vehicles.manage', 'settings', 820),
  ('settings.customer_flags.view', 'settings', 830),
  ('settings.customer_flags.manage', 'settings', 840),
  ('settings.memberships.view', 'settings', 850),
  ('settings.memberships.manage', 'settings', 860),
  ('settings.vouchers.view', 'settings', 870),
  ('settings.vouchers.manage', 'settings', 880),
  ('settings.booking_rules.view', 'settings', 890),
  ('settings.booking_rules.manage', 'settings', 900),
  ('settings.complaint_rules.view', 'settings', 910),
  ('settings.complaint_rules.manage', 'settings', 920),
  ('settings.delay_alerts.view', 'settings', 930),
  ('settings.delay_alerts.manage', 'settings', 940),
  ('settings.order_uploads.view', 'settings', 950),
  ('settings.order_uploads.manage', 'settings', 960),
  ('settings.quick_entry.view', 'settings', 970),
  ('settings.quick_entry.manage', 'settings', 980),
  ('settings.transport.view', 'settings', 990),
  ('settings.transport.manage', 'settings', 1000),
  ('settings.delivery_offers.view', 'settings', 1010),
  ('settings.delivery_offers.manage', 'settings', 1020),
  ('settings.incentive_rules.view', 'settings', 1030),
  ('settings.incentive_rules.manage', 'settings', 1040),
  ('settings.loyalty.view', 'settings', 1050),
  ('settings.loyalty.manage', 'settings', 1060),
  ('settings.referrals.view', 'settings', 1070),
  ('settings.referrals.manage', 'settings', 1080)
on conflict (key) do update
  set module = excluded.module, sort_order = excluded.sort_order
  where public.permission_keys.module is distinct from excluded.module
     or public.permission_keys.sort_order is distinct from excluded.sort_order;

delete from public.role_permissions where permission_key not in ('jobs.view_queue', 'jobs.create_first_entry', 'jobs.move_stage', 'jobs.cancel', 'jobs.approve_verification', 'jobs.dispatch', 'jobs.approve_cancellation', 'jobs.edit_completed', 'jobs.restore_recycle_bin', 'jobs.manage_recurring', 'jobs.manage_complaints', 'leads.work_own', 'leads.import_assign', 'field.manage_vehicles', 'customers.view', 'customers.edit', 'customers.anonymise', 'customers.import', 'customers.remove_flag', 'customers.change_mobile', 'customers.merge', 'customers.set_vip', 'customers.manage_free_delivery', 'money.view_all_cash', 'money.record_payment', 'money.make_correction', 'money.receive_handover', 'money.close_day', 'money.set_pay_later_limits', 'loyalty.manage_settings', 'loyalty.approve_compensation', 'loyalty.redeem_points', 'loyalty.sell_membership', 'loyalty.manage_vouchers', 'earnings.view_own', 'earnings.approve', 'earnings.manage_rules', 'earnings.mark_settled', 'earnings.manage_payment_profiles', 'earnings.settle_driver_payouts', 'access.manage_staff', 'access.unblock_accounts', 'access.issue_reset_links', 'access.view_staff_documents', 'messaging.view_ratings', 'messaging.send_announcements', 'access.manage_settings', 'insights.view_dashboard', 'insights.compare_branches', 'insights.reconciliation_upload', 'access.all_branches', 'access.branch_formats', 'access.view_activity_log', 'access.export_activity_log', 'insights.view_reports', 'insights.export_data', 'reports.points.view', 'reports.points.export', 'reports.vouchers.view', 'reports.vouchers.export', 'reports.campaigns.view', 'reports.campaigns.export', 'insights.view_money_reports', 'settings.templates.view', 'settings.templates.manage', 'settings.payment_modes.view', 'settings.payment_modes.manage', 'settings.payment_modes.delete', 'settings.staff_document_types.view', 'settings.staff_document_types.manage', 'settings.workspaces.view', 'settings.workspaces.manage', 'settings.custom_fields.view', 'settings.custom_fields.manage', 'settings.stages.view', 'settings.stages.manage', 'settings.external_drivers.view', 'settings.external_drivers.manage', 'settings.photo_checklist.view', 'settings.photo_checklist.manage', 'settings.vehicles.view', 'settings.vehicles.manage', 'settings.customer_flags.view', 'settings.customer_flags.manage', 'settings.memberships.view', 'settings.memberships.manage', 'settings.vouchers.view', 'settings.vouchers.manage', 'settings.booking_rules.view', 'settings.booking_rules.manage', 'settings.complaint_rules.view', 'settings.complaint_rules.manage', 'settings.delay_alerts.view', 'settings.delay_alerts.manage', 'settings.order_uploads.view', 'settings.order_uploads.manage', 'settings.quick_entry.view', 'settings.quick_entry.manage', 'settings.transport.view', 'settings.transport.manage', 'settings.delivery_offers.view', 'settings.delivery_offers.manage', 'settings.incentive_rules.view', 'settings.incentive_rules.manage', 'settings.loyalty.view', 'settings.loyalty.manage', 'settings.referrals.view', 'settings.referrals.manage');
delete from public.permission_keys where key not in ('jobs.view_queue', 'jobs.create_first_entry', 'jobs.move_stage', 'jobs.cancel', 'jobs.approve_verification', 'jobs.dispatch', 'jobs.approve_cancellation', 'jobs.edit_completed', 'jobs.restore_recycle_bin', 'jobs.manage_recurring', 'jobs.manage_complaints', 'leads.work_own', 'leads.import_assign', 'field.manage_vehicles', 'customers.view', 'customers.edit', 'customers.anonymise', 'customers.import', 'customers.remove_flag', 'customers.change_mobile', 'customers.merge', 'customers.set_vip', 'customers.manage_free_delivery', 'money.view_all_cash', 'money.record_payment', 'money.make_correction', 'money.receive_handover', 'money.close_day', 'money.set_pay_later_limits', 'loyalty.manage_settings', 'loyalty.approve_compensation', 'loyalty.redeem_points', 'loyalty.sell_membership', 'loyalty.manage_vouchers', 'earnings.view_own', 'earnings.approve', 'earnings.manage_rules', 'earnings.mark_settled', 'earnings.manage_payment_profiles', 'earnings.settle_driver_payouts', 'access.manage_staff', 'access.unblock_accounts', 'access.issue_reset_links', 'access.view_staff_documents', 'messaging.view_ratings', 'messaging.send_announcements', 'access.manage_settings', 'insights.view_dashboard', 'insights.compare_branches', 'insights.reconciliation_upload', 'access.all_branches', 'access.branch_formats', 'access.view_activity_log', 'access.export_activity_log', 'insights.view_reports', 'insights.export_data', 'reports.points.view', 'reports.points.export', 'reports.vouchers.view', 'reports.vouchers.export', 'reports.campaigns.view', 'reports.campaigns.export', 'insights.view_money_reports', 'settings.templates.view', 'settings.templates.manage', 'settings.payment_modes.view', 'settings.payment_modes.manage', 'settings.payment_modes.delete', 'settings.staff_document_types.view', 'settings.staff_document_types.manage', 'settings.workspaces.view', 'settings.workspaces.manage', 'settings.custom_fields.view', 'settings.custom_fields.manage', 'settings.stages.view', 'settings.stages.manage', 'settings.external_drivers.view', 'settings.external_drivers.manage', 'settings.photo_checklist.view', 'settings.photo_checklist.manage', 'settings.vehicles.view', 'settings.vehicles.manage', 'settings.customer_flags.view', 'settings.customer_flags.manage', 'settings.memberships.view', 'settings.memberships.manage', 'settings.vouchers.view', 'settings.vouchers.manage', 'settings.booking_rules.view', 'settings.booking_rules.manage', 'settings.complaint_rules.view', 'settings.complaint_rules.manage', 'settings.delay_alerts.view', 'settings.delay_alerts.manage', 'settings.order_uploads.view', 'settings.order_uploads.manage', 'settings.quick_entry.view', 'settings.quick_entry.manage', 'settings.transport.view', 'settings.transport.manage', 'settings.delivery_offers.view', 'settings.delivery_offers.manage', 'settings.incentive_rules.view', 'settings.incentive_rules.manage', 'settings.loyalty.view', 'settings.loyalty.manage', 'settings.referrals.view', 'settings.referrals.manage');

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

-- ===========================================================================
-- 5. The gate: plan, role, own switch
-- ===========================================================================

create or replace function app.ai_refusal(p_user uuid) returns text
language plpgsql stable security definer
set search_path = ''
as $$
declare
  r record;
begin
  if p_user is null then
    return 'inactive';
  end if;
  if exists (select 1 from public.platform_admins pa where pa.user_id = p_user) then
    return 'product_staff';
  end if;
  select sp.status, sp.tenant_id, sp.ai_access_on, ro.ai_assistant, ro.is_active as role_active,
         sub.status as sub_status
  into r
  from public.staff_profiles sp
  join public.roles ro on ro.id = sp.role_id and ro.tenant_id = sp.tenant_id
  left join public.tenant_subscriptions sub on sub.tenant_id = sp.tenant_id
  where sp.user_id = p_user
  order by (sp.status = 'active') desc
  limit 1;
  if not found or r.status <> 'active' or not (r.sub_status is null or r.sub_status in ('active', 'read_only')) then
    return 'inactive';
  end if;
  if not app.module_on(r.tenant_id, 'ai_assistant') then
    return 'plan';
  end if;
  if not (r.ai_assistant and r.role_active) then
    return 'role_off';
  end if;
  if not r.ai_access_on then
    return 'user_off';
  end if;
  return null;
end;
$$;

comment on function app.ai_refusal(uuid) is
  'Why a person may not use an AI assistant now (inactive, product_staff, plan, role_off, user_off), or null (standard 6.1 §22).';

-- my_access: ai_menu from the role and the plan only.
select pg_temp.swap('public.my_access()',
  'coalesce(v_ts.is_ai_connector_on and v_role.ai_assistant and v_role.is_active, false)',
  'coalesce(v_role.ai_assistant and v_role.is_active and app.module_on(v_sp.tenant_id, ''ai_assistant''), false)');

-- The user menu shows "AI Assistant" when the person's role has it and the plan includes it. The
-- person's own switch does not hide it: the page is where they switch it On.
create or replace function public.my_ai_menu() returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
begin
  return coalesce((
    select ro.ai_assistant and ro.is_active and app.module_on(sp.tenant_id, 'ai_assistant')
    from public.staff_profiles sp
    join public.roles ro on ro.id = sp.role_id
    where sp.id = app.current_staff_id()
    limit 1), false);
end;
$$;

-- The AI Assistant page and the connect page: the signed-in person's own state.
create or replace function public.my_ai_state() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_staff uuid := app.current_staff_id();
  r record;
begin
  if v_staff is null then
    raise exception 'Not signed in.' using errcode = '42501', hint = 'not_allowed';
  end if;
  select sp.full_name, sp.username, sp.ai_access_on, ro.name as role_name, ro.ai_assistant and ro.is_active as role_ok,
         t.display_name as company, sp.tenant_id
  into r
  from public.staff_profiles sp
  join public.roles ro on ro.id = sp.role_id
  join public.tenants t on t.id = sp.tenant_id
  where sp.id = v_staff;
  return jsonb_build_object(
    'user_name', r.full_name, 'username', r.username, 'role_name', r.role_name, 'company', r.company,
    'tenant_on', true, -- read by a page opened before this change; goes with the old switch
    'plan_ok', app.module_on(r.tenant_id, 'ai_assistant'), 'role_ok', r.role_ok, 'user_on', r.ai_access_on,
    'refusal', app.ai_refusal((select auth.uid())),
    'connections', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', c.id, 'ai_app', c.client_name, 'connected_at', c.connected_at, 'last_used_at', c.last_used_at,
               'actions_7d', (select count(*) from public.activity_log a
                              where a.tenant_id = c.tenant_id and a.action = 'ai_assistant.tool.called'
                                and a.record_id = c.id and a.created_at > now() - interval '7 days'))
             order by c.connected_at)
      from app_auth.ai_connections c
      where c.tenant_id = r.tenant_id and c.staff_id = v_staff and c.ended_at is null), '[]'::jsonb));
end;
$$;

-- ===========================================================================
-- 6. Role Master: the one AI setting (§22.5)
-- ===========================================================================

-- Set by the Super Admin on any role except the Owner role, which always has it. Yes needs the
-- plan to include AI Assistant. No ends that role's connections at once (trigger roles_ai).
create or replace function public.set_role_ai_assistant(p_role_id uuid, p_on boolean) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_role   public.roles%rowtype;
begin
  perform app.ai_refuse_through_ai();
  if v_tenant is null or not app.is_owner() then
    raise exception 'Only the Super Admin can change roles.' using errcode = '42501', hint = 'not_allowed';
  end if;
  select * into v_role from public.roles r where r.id = p_role_id and r.tenant_id = v_tenant;
  if not found then
    raise exception 'Role not found.' using errcode = 'P0002', hint = 'not_found';
  end if;
  if v_role.is_built_in and v_role.base_key = 'owner' then
    if coalesce(p_on, false) then
      return jsonb_build_object('ok', true);
    end if;
    raise exception 'The Super Admin always has AI assistant.' using errcode = '42501', hint = 'owner_role';
  end if;
  if coalesce(p_on, false) and not app.module_on(v_tenant, 'ai_assistant') then
    raise exception 'Your plan does not include AI assistant.' using errcode = '42501', hint = 'plan';
  end if;
  update public.roles set ai_assistant = coalesce(p_on, false)
  where id = p_role_id and tenant_id = v_tenant and ai_assistant is distinct from coalesce(p_on, false);
  return jsonb_build_object('ok', true);
end;
$$;

-- ===========================================================================
-- 7. Rule Settings, AI Assistant: the Super Admin's view (no switch any more)
-- ===========================================================================

create or replace function public.ai_assistant_settings() returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if v_tenant is null or not app.is_owner() then
    raise exception 'Not allowed.' using errcode = '42501', hint = 'not_allowed';
  end if;
  return jsonb_build_object(
    'on', true, -- read by a page opened before this change; goes with the old switch
    'plan_ok', app.module_on(v_tenant, 'ai_assistant'),
    'connections', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', c.id, 'staff_id', c.staff_id, 'user_name', sp.full_name, 'role_name', ro.name,
               'ai_app', c.client_name, 'connected_at', c.connected_at, 'last_used_at', c.last_used_at)
             order by sp.full_name, c.connected_at)
      from app_auth.ai_connections c
      join public.staff_profiles sp on sp.tenant_id = c.tenant_id and sp.id = c.staff_id
      join public.roles ro on ro.id = sp.role_id
      where c.tenant_id = v_tenant and c.ended_at is null), '[]'::jsonb));
end;
$$;

-- Disconnect one connection (one's own, or anyone's for the Super Admin), all of one's own
-- (p_scope 'mine'), or every one in the company (p_scope 'all', Super Admin).
create or replace function public.ai_disconnect(p_id uuid default null, p_scope text default null) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_staff  uuid := app.current_staff_id();
  v_owner  uuid;
  n integer := 0;
begin
  perform app.ai_refuse_through_ai();
  if v_tenant is null or v_staff is null then
    raise exception 'Not signed in.' using errcode = '42501', hint = 'not_allowed';
  end if;
  if p_id is not null then
    select c.staff_id into v_owner from app_auth.ai_connections c
    where c.id = p_id and c.tenant_id = v_tenant and c.ended_at is null;
    if v_owner is null then
      raise exception 'Connection not found.' using errcode = 'P0002', hint = 'not_found';
    end if;
    if v_owner <> v_staff and not app.is_owner() then
      raise exception 'Only the Super Admin can disconnect others.' using errcode = '42501', hint = 'not_allowed';
    end if;
    n := app.ai_end(array[p_id], case when v_owner = v_staff then 'own' else 'admin' end, v_staff);
  elsif p_scope = 'mine' then
    n := app.ai_end_where(v_tenant, v_staff, null, 'own_all', v_staff);
  elsif p_scope = 'all' then
    if not app.is_owner() then
      raise exception 'Only the Super Admin can disconnect everyone.' using errcode = '42501', hint = 'not_allowed';
    end if;
    n := app.ai_end_where(v_tenant, null, null, 'admin_all', v_staff);
  else
    raise exception 'Nothing to disconnect.' using errcode = '22023', hint = 'value_invalid';
  end if;
  return jsonb_build_object('ok', true, 'ended', n);
end;
$$;

-- AI Activity: one's own, or everyone's for the Super Admin (§22.6 item 5, §22.7).
create or replace function public.ai_activity(
  p_all boolean default false, p_staff uuid default null, p_role uuid default null, p_ai_app text default null,
  p_from timestamptz default null, p_to timestamptz default null, p_kind text default null,
  p_limit integer default 100, p_offset integer default 0
) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_staff  uuid := app.current_staff_id();
begin
  if app.session_is_ai_connector() then
    raise exception 'AI Activity is not shared with an AI assistant.' using errcode = '42501', hint = 'not_through_ai';
  end if;
  if v_tenant is null or v_staff is null then
    raise exception 'Not signed in.' using errcode = '42501', hint = 'not_allowed';
  end if;
  if p_all and not app.is_owner() then
    raise exception 'Not allowed.' using errcode = '42501', hint = 'not_allowed';
  end if;
  return coalesce((select jsonb_agg(x order by x ->> 'at' desc, x ->> 'id') from (
    select jsonb_build_object(
      'id', a.id, 'at', a.created_at,
      'staff_id', coalesce(nullif(a.new_values ->> 'staff', '')::uuid, a.created_by),
      'user_name', coalesce(sp.full_name, a.actor_display_name),
      'role_name', ro.name, 'ai_app', a.new_values ->> 'ai_app', 'kind', a.action,
      'tool', a.new_values ->> 'tool', 'action', a.new_values ->> 'action',
      'changed', coalesce((a.new_values ->> 'changed')::boolean, false),
      'result', coalesce(a.new_values ->> 'result',
                         case a.action when 'ai_assistant.connection.refused' then 'refused' else 'done' end),
      'reason', a.new_values ->> 'reason', 'record_type', a.new_values ->> 'record_type',
      'record_id', a.new_values ->> 'record_id', 'link', a.new_values ->> 'link') as x
    from public.activity_log a
    left join public.staff_profiles sp
      on sp.tenant_id = a.tenant_id and sp.id = coalesce(nullif(a.new_values ->> 'staff', '')::uuid, a.created_by)
    left join public.roles ro on ro.id = sp.role_id
    where a.tenant_id = v_tenant and a.record_type = 'ai_connections'
      and a.action in ('ai_assistant.tool.called', 'ai_assistant.connection.connected',
                       'ai_assistant.connection.disconnected', 'ai_assistant.connection.refused')
      and (case when p_all then p_staff is null or sp.id = p_staff else sp.id = v_staff end)
      and (p_role is null or sp.role_id = p_role)
      and (p_ai_app is null or a.new_values ->> 'ai_app' = p_ai_app)
      and (p_from is null or a.created_at >= p_from) and (p_to is null or a.created_at <= p_to)
      and (p_kind is null or (p_kind = 'changed') = coalesce((a.new_values ->> 'changed')::boolean, false))
    order by a.created_at desc, a.id
    limit least(greatest(coalesce(p_limit, 100), 1), 1000) offset greatest(coalesce(p_offset, 0), 0)) t), '[]'::jsonb);
end;
$$;

-- The export of everyone's AI Activity (Super Admin); the download itself is logged.
create or replace function public.ai_activity_exported(p_rows integer) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  perform app.ai_refuse_through_ai();
  if v_tenant is null or not app.is_owner() then
    raise exception 'Not allowed.' using errcode = '42501', hint = 'not_allowed';
  end if;
  perform app.log_activity(v_tenant, 'ai_assistant.activity.exported', 'activity_log', null, null, null,
                           jsonb_build_object('rows', greatest(coalesce(p_rows, 0), 0)));
  return jsonb_build_object('ok', true);
end;
$$;


-- ===========================================================================
-- 8. One-time keys (standard 1.3): the company switch's save is gone
-- ===========================================================================

select pg_temp.swap('app.request_key_rpc_functions()', 'set_ai_assistant_access,', '');

drop function pg_temp.swap(regprocedure, text, text);
