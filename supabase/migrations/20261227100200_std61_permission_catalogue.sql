-- Standard 6.1 (permission catalogue) and 6.5 (no privilege escalation). Tier C (permissions).
-- Thread B of the standard 6.1 build, DL-3200..3209, cards TC-P10M2-01..03.
--
-- 1. permission_keys accepts report keys (reports.<report>.<verb>, standard 6.1) and the module
--    "reports" (DL-3201).
-- 2. The catalogue is loaded from code: the block between the GENERATED markers is a verbatim copy
--    of supabase/catalogue/permission_keys.sql, written by scripts/generate-permission-catalogue.ts
--    from src/core/permissions/catalogue.ts (DL-3202). A unit test fails when the two differ.
--    Today it adds six report keys and lets Field Staff's built-in "Redeem points: own jobs" be
--    saved on a copied role (app.permission_scopes was missing it, DL-3203).
-- 3. Per-report access (DL-3204): each report has its own View and Download keys. "View reports"
--    and "Download data" stay as the switch "Full access to all reports" (today's and later ones),
--    so nobody gains or loses access.
-- 4. No built-in-role exception when giving a role (standard 6.5, DL-3205): a person may give only
--    a role whose every permission they hold themselves. Branch Managers get "Mark incentives
--    settled" so they can still give the Cashier role (Ibrahim's choice, card of 11 Dec, DL-3206).
-- Give up rather than make people wait behind a table lock on the live site.
set local lock_timeout = '5s';

-- ---------------------------------------------------------------------------------------------
-- 1. Keys may have three parts; module "reports".
-- ---------------------------------------------------------------------------------------------
do $$
declare c record;
begin
  for c in select conname from pg_constraint
           where conrelid = 'public.permission_keys'::regclass and contype = 'c'
             and (pg_get_constraintdef(oid) like '%key ~%' or pg_get_constraintdef(oid) like '%module = ANY%')
  loop
    execute format('alter table public.permission_keys drop constraint %I', c.conname);
  end loop;
end $$;

alter table public.permission_keys
  add constraint permission_keys_key_check check (key ~ '^[a-z_]+\.[a-z_]+(\.[a-z_]+)?$'),
  add constraint permission_keys_module_check check (module in ('platform', 'access', 'customers', 'jobs', 'field', 'money',
                                                                'loyalty', 'earnings', 'messaging', 'leads', 'insights', 'reports',
                                                                'ai_assistant'));

-- ---------------------------------------------------------------------------------------------
-- 2. The catalogue from code.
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
  ('insights.view_money_reports', 'insights', 650)
on conflict (key) do update
  set module = excluded.module, sort_order = excluded.sort_order
  where public.permission_keys.module is distinct from excluded.module
     or public.permission_keys.sort_order is distinct from excluded.sort_order;

delete from public.role_permissions where permission_key not in ('jobs.view_queue', 'jobs.create_first_entry', 'jobs.move_stage', 'jobs.cancel', 'jobs.approve_verification', 'jobs.dispatch', 'jobs.approve_cancellation', 'jobs.edit_completed', 'jobs.restore_recycle_bin', 'jobs.manage_recurring', 'jobs.manage_complaints', 'leads.work_own', 'leads.import_assign', 'field.manage_vehicles', 'customers.view', 'customers.edit', 'customers.anonymise', 'customers.import', 'customers.remove_flag', 'customers.change_mobile', 'customers.merge', 'customers.set_vip', 'customers.manage_free_delivery', 'money.view_all_cash', 'money.record_payment', 'money.make_correction', 'money.receive_handover', 'money.close_day', 'money.set_pay_later_limits', 'loyalty.manage_settings', 'loyalty.approve_compensation', 'loyalty.redeem_points', 'loyalty.sell_membership', 'loyalty.manage_vouchers', 'earnings.view_own', 'earnings.approve', 'earnings.manage_rules', 'earnings.mark_settled', 'earnings.manage_payment_profiles', 'earnings.settle_driver_payouts', 'access.manage_staff', 'access.unblock_accounts', 'access.issue_reset_links', 'access.view_staff_documents', 'messaging.view_ratings', 'messaging.send_announcements', 'access.manage_settings', 'insights.view_dashboard', 'insights.compare_branches', 'insights.reconciliation_upload', 'access.all_branches', 'access.branch_formats', 'access.view_activity_log', 'access.export_activity_log', 'ai_assistant.view', 'ai_assistant.manage', 'insights.view_reports', 'insights.export_data', 'reports.points.view', 'reports.points.export', 'reports.vouchers.view', 'reports.vouchers.export', 'reports.campaigns.view', 'reports.campaigns.export', 'insights.view_money_reports');
delete from public.permission_keys where key not in ('jobs.view_queue', 'jobs.create_first_entry', 'jobs.move_stage', 'jobs.cancel', 'jobs.approve_verification', 'jobs.dispatch', 'jobs.approve_cancellation', 'jobs.edit_completed', 'jobs.restore_recycle_bin', 'jobs.manage_recurring', 'jobs.manage_complaints', 'leads.work_own', 'leads.import_assign', 'field.manage_vehicles', 'customers.view', 'customers.edit', 'customers.anonymise', 'customers.import', 'customers.remove_flag', 'customers.change_mobile', 'customers.merge', 'customers.set_vip', 'customers.manage_free_delivery', 'money.view_all_cash', 'money.record_payment', 'money.make_correction', 'money.receive_handover', 'money.close_day', 'money.set_pay_later_limits', 'loyalty.manage_settings', 'loyalty.approve_compensation', 'loyalty.redeem_points', 'loyalty.sell_membership', 'loyalty.manage_vouchers', 'earnings.view_own', 'earnings.approve', 'earnings.manage_rules', 'earnings.mark_settled', 'earnings.manage_payment_profiles', 'earnings.settle_driver_payouts', 'access.manage_staff', 'access.unblock_accounts', 'access.issue_reset_links', 'access.view_staff_documents', 'messaging.view_ratings', 'messaging.send_announcements', 'access.manage_settings', 'insights.view_dashboard', 'insights.compare_branches', 'insights.reconciliation_upload', 'access.all_branches', 'access.branch_formats', 'access.view_activity_log', 'access.export_activity_log', 'ai_assistant.view', 'ai_assistant.manage', 'insights.view_reports', 'insights.export_data', 'reports.points.view', 'reports.points.export', 'reports.vouchers.view', 'reports.vouchers.export', 'reports.campaigns.view', 'reports.campaigns.export', 'insights.view_money_reports');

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
-- <<< GENERATED

-- ---------------------------------------------------------------------------------------------
-- 3. Per-report access.
-- ---------------------------------------------------------------------------------------------
-- The locations one report may show to the caller: every visible location for "View reports"
-- (all reports, including later ones) or the report's own View key; null when neither is held.
create or replace function app.report_scope_for(p_report text, p_branch_id uuid default null)
returns uuid[]
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  return case
    when app.current_tenant_id() is null or p_report is null then null
    when not (app.is_owner()
              or app.has_permission('insights.view_reports')
              or app.has_permission('reports.' || p_report || '.view')) then null
    when p_branch_id is null then app.visible_branch_ids()
    when p_branch_id = any (app.visible_branch_ids()) then array[p_branch_id]
    else '{}'::uuid[]
  end;
end;
$$;

-- Download of one report: the report must be visible, and the caller holds "Download data" (all
-- reports) or the report's own Download key. A Download key alone, without View, gives nothing.
create or replace function app.report_may_export(p_report text)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  return coalesce(
    app.is_owner()
    or (app.report_scope_for(p_report, null) is not null
        and (app.has_permission('insights.export_data')
             or app.has_permission('reports.' || p_report || '.export'))),
    false);
end;
$$;

revoke all on function app.report_scope_for(text, uuid) from public, anon;
revoke all on function app.report_may_export(text) from public, anon;
grant execute on function app.report_scope_for(text, uuid) to authenticated, service_role;
grant execute on function app.report_may_export(text) to authenticated, service_role;

-- The three reports and the download log, unchanged except for the per-report checks above
-- (app.report_scope -> app.report_scope_for, "Download data" -> app.report_may_export; the log also
-- refuses an unknown or missing report before anything else). Grants are kept by create or replace.
CREATE OR REPLACE FUNCTION public.report_points(p_from date DEFAULT NULL::date, p_to date DEFAULT NULL::date, p_branch_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_scope   uuid[] := app.report_scope_for('points', p_branch_id);
  v_tz      text;
  v_cur     text;
  v_today   date;
  v_from    date;
  v_to      date;
  v_has     boolean;
  v_totals  jsonb;
  v_rows    jsonb;
  v_months  jsonb;
  v_expiry  jsonb;
begin
  if v_scope is null or cardinality(v_scope) = 0 then
    return null;
  end if;
  select ts.time_zone, ts.currency_code into v_tz, v_cur from public.tenant_settings ts where ts.tenant_id = v_tenant;
  v_tz := coalesce(v_tz, 'Asia/Kolkata');
  v_today := (now() at time zone v_tz)::date;
  v_to := least(coalesce(p_to, v_today), v_today);
  v_from := least(coalesce(p_from, v_to - 29), v_to);
  v_from := greatest(v_from, v_to - 1095);

  v_has := exists (select 1 from public.point_entries p where p.tenant_id = v_tenant and p.branch_id = any (v_scope));

  with k as (
    select p.branch_id, p.entry_kind, sum(p.points) as pts
    from public.point_entries p
    where p.tenant_id = v_tenant and p.branch_id = any (v_scope) and p.business_date between v_from and v_to
    group by 1, 2
  ),
  bal as (
    select p.branch_id, sum(p.signed_points) as pts
    from public.point_entries p
    where p.tenant_id = v_tenant and p.branch_id = any (v_scope) and p.business_date <= v_to
    group by 1
  ),
  br as (
    select b.id, b.name, b.type_label from public.branches b where b.tenant_id = v_tenant and b.id = any (v_scope)
  ),
  per as (
    select br.id, br.name, br.type_label,
           coalesce(sum(k.pts) filter (where k.entry_kind in ('earn', 'advance', 'referral', 'compensation', 'correction_plus')), 0) as issued,
           coalesce(sum(k.pts) filter (where k.entry_kind = 'redeem'), 0) as redeemed,
           coalesce(sum(k.pts) filter (where k.entry_kind = 'expire'), 0) as expired,
           coalesce(sum(k.pts) filter (where k.entry_kind = 'reverse'), 0) as reversed,
           coalesce(sum(k.pts) filter (where k.entry_kind = 'correction_minus'), 0) as taken_back,
           coalesce((select bal.pts from bal where bal.branch_id = br.id), 0) as balance
    from br left join k on k.branch_id = br.id
    group by br.id, br.name, br.type_label
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', per.id, 'name', per.name, 'type_label', per.type_label, 'issued', per.issued, 'redeemed', per.redeemed,
           'expired', per.expired, 'reversed', per.reversed, 'taken_back', per.taken_back, 'balance', per.balance)
           order by per.issued desc, per.name, per.id), '[]'::jsonb)
  into v_rows
  from per;

  select jsonb_build_object(
    'issued', coalesce(sum(k.pts) filter (where k.entry_kind in ('earn', 'advance', 'referral', 'compensation', 'correction_plus')), 0),
    'earned', coalesce(sum(k.pts) filter (where k.entry_kind = 'earn'), 0),
    'advance', coalesce(sum(k.pts) filter (where k.entry_kind = 'advance'), 0),
    'referral', coalesce(sum(k.pts) filter (where k.entry_kind = 'referral'), 0),
    'compensation', coalesce(sum(k.pts) filter (where k.entry_kind = 'compensation'), 0),
    'added_by_correction', coalesce(sum(k.pts) filter (where k.entry_kind = 'correction_plus'), 0),
    'redeemed', coalesce(sum(k.pts) filter (where k.entry_kind = 'redeem'), 0),
    'expired', coalesce(sum(k.pts) filter (where k.entry_kind = 'expire'), 0),
    'reversed', coalesce(sum(k.pts) filter (where k.entry_kind = 'reverse'), 0),
    'taken_back', coalesce(sum(k.pts) filter (where k.entry_kind = 'correction_minus'), 0),
    'balance', coalesce((select sum(p.signed_points) from public.point_entries p
                         where p.tenant_id = v_tenant and p.branch_id = any (v_scope) and p.business_date <= v_to), 0))
  into v_totals
  from (select p.entry_kind, sum(p.points) as pts
        from public.point_entries p
        where p.tenant_id = v_tenant and p.branch_id = any (v_scope) and p.business_date between v_from and v_to
        group by 1) k;

  select coalesce(jsonb_agg(jsonb_build_object('month', m.month, 'issued', m.issued, 'redeemed', m.redeemed,
                                               'expired', m.expired, 'reversed', m.reversed) order by m.month), '[]'::jsonb)
  into v_months
  from (
    select to_char(p.business_date, 'YYYY-MM') as month,
           coalesce(sum(p.points) filter (where p.entry_kind in ('earn', 'advance', 'referral', 'compensation', 'correction_plus')), 0) as issued,
           coalesce(sum(p.points) filter (where p.entry_kind = 'redeem'), 0) as redeemed,
           coalesce(sum(p.points) filter (where p.entry_kind = 'expire'), 0) as expired,
           coalesce(sum(p.points) filter (where p.entry_kind = 'reverse'), 0) as reversed
    from public.point_entries p
    where p.tenant_id = v_tenant and p.branch_id = any (v_scope) and p.business_date between v_from and v_to
    group by 1
  ) m;

  -- What is left of each batch that expires within 90 days, in three windows.
  select jsonb_build_object(
    'd30', jsonb_build_object('points', coalesce(sum(x.remaining) filter (where x.expires_on <= v_today + 30), 0),
                              'customers', count(distinct x.customer_id) filter (where x.expires_on <= v_today + 30)),
    'd60', jsonb_build_object('points', coalesce(sum(x.remaining) filter (where x.expires_on > v_today + 30 and x.expires_on <= v_today + 60), 0),
                              'customers', count(distinct x.customer_id) filter (where x.expires_on > v_today + 30 and x.expires_on <= v_today + 60)),
    'd90', jsonb_build_object('points', coalesce(sum(x.remaining) filter (where x.expires_on > v_today + 60), 0),
                              'customers', count(distinct x.customer_id) filter (where x.expires_on > v_today + 60)))
  into v_expiry
  from (
    select b.expires_on, b.customer_id,
           b.points - coalesce((select sum(mv.points) from public.point_entries mv
                                where mv.tenant_id = b.tenant_id and mv.batch_id = b.id), 0) as remaining
    from public.point_entries b
    where b.tenant_id = v_tenant and b.branch_id = any (v_scope) and b.batch_id is null
      and b.expires_on is not null and b.expires_on >= v_today and b.expires_on <= v_today + 90
  ) x
  where x.remaining > 0;

  return jsonb_build_object(
    'from', v_from, 'to', v_to, 'today', v_today, 'time_zone', v_tz, 'currency', coalesce(v_cur, 'INR'),
    'branch_id', case when p_branch_id is not null and cardinality(v_scope) = 1 then p_branch_id end,
    'branches', app.report_branch_list(v_tenant, app.report_scope_for('points', null)),
    'can_export', app.report_may_export('points'),
    'can_compare', app.can_compare_branches(),
    'has_data', v_has, 'totals', v_totals, 'rows', case when app.can_compare_branches() then v_rows else '[]'::jsonb end, 'months', v_months, 'expiring', v_expiry,
    'server_time', now());
end;
$function$;

CREATE OR REPLACE FUNCTION public.report_vouchers(p_from date DEFAULT NULL::date, p_to date DEFAULT NULL::date, p_branch_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_scope   uuid[] := app.report_scope_for('vouchers', p_branch_id);
  v_tz      text;
  v_cur     text;
  v_today   date;
  v_from    date;
  v_to      date;
  v_start   timestamptz;
  v_end     timestamptz;
  v_has     boolean;
  v_rows    jsonb;
  v_totals  jsonb;
  v_by_br   jsonb;
  v_more    boolean;
  v_all     boolean := app.is_owner() or app.has_permission('access.all_branches');
begin
  if v_scope is null or cardinality(v_scope) = 0 then
    return null;
  end if;
  select ts.time_zone, ts.currency_code into v_tz, v_cur from public.tenant_settings ts where ts.tenant_id = v_tenant;
  v_tz := coalesce(v_tz, 'Asia/Kolkata');
  v_today := (now() at time zone v_tz)::date;
  v_to := least(coalesce(p_to, v_today), v_today);
  v_from := least(coalesce(p_from, v_to - 29), v_to);
  v_from := greatest(v_from, v_to - 1095);
  v_start := v_from::timestamp at time zone v_tz;
  v_end := (v_to + 1)::timestamp at time zone v_tz;

  v_has := exists (select 1 from public.vouchers v where v.tenant_id = v_tenant and v.branch_ids && v_scope);

  with u as materialized (
    select * from app.report_voucher_uses(v_tenant, v_scope, v_start, v_end)
  ),
  per as (
    select x.voucher_id,
           count(*) as uses,
           count(*) filter (where x.is_released) as released,
           coalesce(sum(x.discount) filter (where not x.is_released), 0) as discount,
           count(distinct x.customer_id) filter (where not x.is_released) as customers,
           coalesce(sum(x.job_sales) filter (where not x.is_released), 0) as sales
    from u x group by 1
  ),
  todate as (
    select x.voucher_id, coalesce(sum(x.discount), 0) as discount
    from app.report_voucher_uses(v_tenant, v_scope, '-infinity'::timestamptz, 'infinity'::timestamptz) x
    where not x.is_released group by 1
  ),
  -- Codes used are counted from the uses in the person's branches; codes made (a company-wide
  -- count) only for people who see every branch (review of PR 70, B1).
  codes as (
    select x.voucher_id, count(distinct x.code_id) filter (where not x.is_released) as used
    from app.report_voucher_uses(v_tenant, v_scope, '-infinity'::timestamptz, 'infinity'::timestamptz) x
    where x.code_id is not null group by 1
  ),
  made as (
    select c.voucher_id, count(*) as made from public.voucher_codes c where c.tenant_id = v_tenant group by 1
  ),
  listed as (
    select v.id, v.name, v.kind, v.value_amount, v.how_applied, v.is_coupon, v.is_active, v.valid_from, v.valid_to,
           case when v_all then v.budget_amount end as budget_amount, v.uses_limit,
           coalesce(per.uses, 0) as uses, coalesce(per.released, 0) as released, coalesce(per.discount, 0) as discount,
           coalesce(per.customers, 0) as customers, coalesce(per.sales, 0) as sales,
           coalesce(todate.discount, 0) as discount_to_date,
           case when v_all then made.made end as codes_made, coalesce(codes.used, 0) as codes_used
    from public.vouchers v
    left join per on per.voucher_id = v.id
    left join todate on todate.voucher_id = v.id
    left join codes on codes.voucher_id = v.id
    left join made on made.voucher_id = v.id
    where v.tenant_id = v_tenant
      and (per.voucher_id is not null
           or (v.branch_ids && v_scope and v.is_active and v.valid_to >= v_start))
  ),
  capped as (select l.* from listed l order by l.discount desc, l.name, l.id limit 500)
  select
    (select coalesce(jsonb_agg(jsonb_build_object(
           'id', c.id, 'name', c.name, 'kind', c.kind, 'value_amount', c.value_amount, 'how_applied', c.how_applied,
           'is_coupon', c.is_coupon, 'is_active', c.is_active, 'valid_from', c.valid_from, 'valid_to', c.valid_to,
           'uses', c.uses, 'released', c.released, 'net_uses', c.uses - c.released, 'discount', c.discount,
           'customers', c.customers, 'sales', c.sales, 'budget_amount', c.budget_amount,
           'discount_to_date', c.discount_to_date, 'uses_limit', c.uses_limit,
           'codes_made', c.codes_made, 'codes_used', c.codes_used)
           order by c.discount desc, c.name, c.id), '[]'::jsonb) from capped c),
    (select count(*) > 500 from listed),
    (select jsonb_build_object(
       'uses', count(*), 'released', count(*) filter (where x.is_released), 'net_uses', count(*) filter (where not x.is_released),
       'discount', coalesce(sum(x.discount) filter (where not x.is_released), 0),
       'customers', count(distinct x.customer_id) filter (where not x.is_released),
       'jobs', count(distinct x.job_id) filter (where not x.is_released),
       -- A job that took two offers counts once.
       'sales', coalesce((select sum(j.job_sales) from (select distinct on (y.job_id) y.job_sales from u y
                                                         where not y.is_released order by y.job_id) j), 0))
     from u x),
    (select coalesce(jsonb_agg(jsonb_build_object(
           'id', b.id, 'name', b.name, 'type_label', b.type_label, 'net_uses', coalesce(p.net_uses, 0),
           'discount', coalesce(p.discount, 0), 'sales', coalesce(p.sales, 0))
           order by coalesce(p.discount, 0) desc, b.name, b.id), '[]'::jsonb)
     from public.branches b
     left join (select x.branch_id, count(*) filter (where not x.is_released) as net_uses,
                       coalesce(sum(x.discount) filter (where not x.is_released), 0) as discount,
                       coalesce(sum(x.job_sales) filter (where not x.is_released), 0) as sales
                from u x group by 1) p on p.branch_id = b.id
     where b.tenant_id = v_tenant and b.id = any (v_scope))
  into v_rows, v_more, v_totals, v_by_br;

  return jsonb_build_object(
    'from', v_from, 'to', v_to, 'today', v_today, 'time_zone', v_tz, 'currency', coalesce(v_cur, 'INR'),
    'branch_id', case when p_branch_id is not null and cardinality(v_scope) = 1 then p_branch_id end,
    'branches', app.report_branch_list(v_tenant, app.report_scope_for('vouchers', null)),
    'can_export', app.report_may_export('vouchers'),
    'can_compare', app.can_compare_branches(),
    'has_data', v_has, 'totals', v_totals, 'rows', v_rows, 'truncated', v_more,
    'by_branch', case when app.can_compare_branches() then v_by_br else '[]'::jsonb end,
    'server_time', now());
end;
$function$;

CREATE OR REPLACE FUNCTION public.report_campaigns(p_from date DEFAULT NULL::date, p_to date DEFAULT NULL::date, p_branch_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_scope   uuid[] := app.report_scope_for('campaigns', p_branch_id);
  v_tz      text;
  v_cur     text;
  v_today   date;
  v_from    date;
  v_to      date;
  v_start   timestamptz;
  v_end     timestamptz;
  v_offers  jsonb;
  v_offer_t jsonb;
  v_leads   jsonb;
  v_lead_t  jsonb;
  v_refs    jsonb;
  v_has_v   boolean;
  v_has_l   boolean;
  v_has_r   boolean;
begin
  if v_scope is null or cardinality(v_scope) = 0 then
    return null;
  end if;
  select ts.time_zone, ts.currency_code into v_tz, v_cur from public.tenant_settings ts where ts.tenant_id = v_tenant;
  v_tz := coalesce(v_tz, 'Asia/Kolkata');
  v_today := (now() at time zone v_tz)::date;
  v_to := least(coalesce(p_to, v_today), v_today);
  v_from := least(coalesce(p_from, v_to - 29), v_to);
  v_from := greatest(v_from, v_to - 1095);
  v_start := v_from::timestamp at time zone v_tz;
  v_end := (v_to + 1)::timestamp at time zone v_tz;

  v_has_v := exists (select 1 from public.vouchers v where v.tenant_id = v_tenant and v.branch_ids && v_scope);
  v_has_l := exists (select 1 from public.leads l where l.tenant_id = v_tenant and l.branch_id = any (v_scope) and l.campaign_name is not null);
  v_has_r := exists (select 1 from public.referrals r where r.tenant_id = v_tenant and r.branch_id = any (v_scope));

  -- Offers.
  with per as (
    select u.voucher_id,
           count(*) filter (where not u.is_released) as net_uses,
           count(distinct u.customer_id) filter (where not u.is_released) as customers,
           coalesce(sum(u.job_sales) filter (where not u.is_released), 0) as sales,
           coalesce(sum(u.discount) filter (where not u.is_released), 0) as discount
    from app.report_voucher_uses(v_tenant, v_scope, v_start, v_end) u group by 1
  ),
  capped as (
    select v.id, v.name, v.kind, per.net_uses, per.customers, per.sales, per.discount
    from per join public.vouchers v on v.tenant_id = v_tenant and v.id = per.voucher_id
    order by per.discount desc, v.name, v.id limit 500
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', c.id, 'name', c.name, 'kind', c.kind, 'net_uses', c.net_uses, 'customers', c.customers,
           'sales', c.sales, 'discount', c.discount,
           'discount_percent', case when c.sales + c.discount > 0 then round(c.discount * 100 / (c.sales + c.discount), 1) end)
           order by c.discount desc, c.name, c.id), '[]'::jsonb),
         jsonb_build_object('net_uses', coalesce(sum(c.net_uses), 0), 'sales', coalesce(sum(c.sales), 0), 'discount', coalesce(sum(c.discount), 0))
  into v_offers, v_offer_t
  from capped c;

  -- Lead campaigns.
  with g as (
    select l.campaign_name as name,
           count(*) as leads,
           count(*) filter (where l.status = 'converted') as converted,
           count(*) filter (where l.status in ('new', 'follow_up')) as open,
           count(*) filter (where l.status like 'closed%') as closed,
           coalesce(sum((select sum(i.amount) from public.invoice_rows i
                         where i.tenant_id = l.tenant_id and i.job_id = l.converted_job_id and i.branch_id = any (v_scope))) filter (where l.status = 'converted'), 0) as sales
    from public.leads l
    where l.tenant_id = v_tenant and l.branch_id = any (v_scope) and l.campaign_name is not null
      and l.created_at >= v_start and l.created_at < v_end
    group by 1
  ),
  capped as (select g.* from g order by g.leads desc, g.name limit 200)
  select coalesce(jsonb_agg(jsonb_build_object(
           'name', c.name, 'leads', c.leads, 'converted', c.converted, 'open', c.open, 'closed', c.closed, 'sales', c.sales,
           'conversion_percent', case when c.leads > 0 then round(c.converted * 100.0 / c.leads, 1) end)
           order by c.leads desc, c.name), '[]'::jsonb),
         jsonb_build_object('leads', coalesce(sum(c.leads), 0), 'converted', coalesce(sum(c.converted), 0),
                            'sales', coalesce(sum(c.sales), 0))
  into v_leads, v_lead_t
  from capped c;

  -- Referrals.
  select jsonb_build_object(
    'total', count(*),
    'waiting', count(*) filter (where r.status = 'waiting'),
    'rewarded', count(*) filter (where r.status = 'rewarded'),
    'cancelled', count(*) filter (where r.status = 'cancelled'),
    'from_customers', count(*) filter (where r.referrer_customer_id is not null),
    'from_promoters', count(*) filter (where r.promoter_id is not null),
    'sales', coalesce(sum((select sum(i.amount) from public.invoice_rows i
                           where i.tenant_id = r.tenant_id and i.job_id = r.first_job_id and i.branch_id = any (v_scope))) filter (where r.status <> 'cancelled'), 0),
    'reward_points', coalesce((select sum(p.points) from public.point_entries p
                               where p.tenant_id = v_tenant and p.branch_id = any (v_scope) and p.entry_kind = 'referral'
                                 and p.business_date between v_from and v_to), 0))
  into v_refs
  from public.referrals r
  where r.tenant_id = v_tenant and r.branch_id = any (v_scope) and r.created_at >= v_start and r.created_at < v_end;

  return jsonb_build_object(
    'from', v_from, 'to', v_to, 'today', v_today, 'time_zone', v_tz, 'currency', coalesce(v_cur, 'INR'),
    'branch_id', case when p_branch_id is not null and cardinality(v_scope) = 1 then p_branch_id end,
    'branches', app.report_branch_list(v_tenant, app.report_scope_for('campaigns', null)),
    'can_export', app.report_may_export('campaigns'),
    'can_compare', app.can_compare_branches(),
    'offers', jsonb_build_object('has_data', v_has_v, 'rows', v_offers, 'totals', v_offer_t),
    'lead_campaigns', jsonb_build_object('has_data', v_has_l, 'rows', v_leads, 'totals', v_lead_t),
    'referrals', jsonb_build_object('has_data', v_has_r) || v_refs,
    'server_time', now());
end;
$function$;

CREATE OR REPLACE FUNCTION public.report_export_log(p_session_id uuid, p_ip inet, p_report_key text, p_filters jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tenant uuid;
  v_f      jsonb := coalesce(p_filters, '{}'::jsonb);
  v_branch uuid;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  v_tenant := app.current_tenant_id();
  if p_report_key is null or p_report_key not in ('points', 'vouchers', 'campaigns') then
    perform app.admin_fail('value_invalid', 'Unknown report.', '22023');
  end if;
  if v_tenant is null or app.report_scope_for(p_report_key, null) is null
     or not app.report_may_export(p_report_key) then
    perform app.admin_fail('not_allowed', 'You may not download reports.', '42501');
  end if;
  v_branch := nullif(v_f ->> 'branch_id', '')::uuid;
  if v_branch is not null and not (v_branch = any (app.report_scope_for(p_report_key, null))) then
    perform app.admin_fail('not_allowed', 'You may not download this location.', '42501');
  end if;
  perform app.log_activity(v_tenant, 'insights.report.exported', 'report', null, v_branch, null,
                           jsonb_build_object('report', p_report_key, 'format', 'csv', 'from', v_f ->> 'from',
                                              'to', v_f ->> 'to', 'branch_id', v_f ->> 'branch_id'));
  return jsonb_build_object('ok', true);
end;
$function$;

-- ---------------------------------------------------------------------------------------------
-- 4. Standard 6.5: give only a role whose every permission you hold, with no exception for
--    built-in roles' defaults (DL-3205). The Owner gives any role; elevated roles (Owner, Branch
--    Manager and their copies) stay Owner-only.
-- ---------------------------------------------------------------------------------------------
create or replace function app.role_assignable_by_caller(p_role_id uuid)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
begin
  return (select q.v from (
select case
    when app.current_staff_id() is null then false
    when not exists (select 1 from public.roles r
                     where r.id = p_role_id and r.tenant_id = app.current_tenant_id()) then false
    when app.is_owner() then true
    when app.is_elevated_role(p_role_id) then false
    else not exists (
      select 1
      from public.role_permissions rp
      where rp.role_id = p_role_id and rp.is_granted
        and not app.scope_covers(app.permission_scope(rp.permission_key), rp.scope))
  end
  ) as q(v) limit 1);
end;
$$;

-- Branch Managers: "Mark incentives settled" (DL-3206), so every built-in role below them stays
-- within their rights. Copies of Branch Manager made earlier keep their own list (DL-3207).
create or replace function app.default_role_grants()
returns table (base_key text, permission_key text, scope text)
language sql
immutable
set search_path = ''
as $$
  select g.base_key, g.permission_key, g.scope from (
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
      ('field_staff', 'earnings.view_own', 'full'),
      -- Phase 2 section 12. "Branch" cells are 'full' (branch scope is enforced for everyone without
      -- "See all branches"). Rows the Owner may give away (payment profiles, export data) are granted to no built-in role: the Owner has them and can give them to a
      -- custom role. "Write off Pay Later" and "Leaver incentive override" are not keys at all
      -- (DL-212): only the Owner, checked as "is the Owner", never given to any role.
      ('branch_manager', 'leads.work_own', 'full'),
      ('branch_manager', 'leads.import_assign', 'full'),
      ('branch_manager', 'jobs.manage_recurring', 'full'),
      ('branch_manager', 'money.set_pay_later_limits', 'full'),
      ('branch_manager', 'earnings.settle_driver_payouts', 'full'),
      ('branch_manager', 'insights.view_reports', 'full'),
      ('branch_manager', 'insights.view_money_reports', 'full'),
      ('branch_manager', 'insights.reconciliation_upload', 'full'),
      ('receptionist', 'leads.work_own', 'full'),
      ('receptionist', 'jobs.manage_recurring', 'full'),
      ('cashier', 'earnings.settle_driver_payouts', 'full'),
      ('cashier', 'insights.view_money_reports', 'full'),
      ('cashier', 'insights.reconciliation_upload', 'full'),
      -- Phase 3 section 16a (DL-903). "Branch" cells are 'full' (branch scope applies to everyone
      -- without "See all branches"). Owner-only rows ("Manage loyalty settings", "Create and change
      -- vouchers", "View staff documents") are granted to no built-in role: the Owner has them and may
      -- give them to a custom role. "Apply vouchers" is not a key: each voucher lists who may apply it.
      ('branch_manager', 'loyalty.redeem_points', 'full'),
      ('branch_manager', 'customers.set_vip', 'full'),
      ('branch_manager', 'loyalty.sell_membership', 'full'),
      ('branch_manager', 'customers.manage_free_delivery', 'full'),
      ('branch_manager', 'loyalty.approve_compensation', 'full'),
      ('branch_manager', 'jobs.manage_complaints', 'full'),
      ('branch_manager', 'messaging.send_announcements', 'full'),
      ('receptionist', 'loyalty.redeem_points', 'full'),
      ('receptionist', 'loyalty.sell_membership', 'full'),
      ('receptionist', 'jobs.manage_complaints', 'full'),
      ('cashier', 'loyalty.redeem_points', 'full'),
      ('cashier', 'loyalty.sell_membership', 'full'),
      ('field_staff', 'loyalty.redeem_points', 'own')
  ) as g(base_key, permission_key, scope)
  union all
  select 'branch_manager', 'earnings.mark_settled', 'full'
$$;

revoke all on function app.default_role_grants() from public, anon, authenticated;

insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select r.tenant_id, r.id, 'earnings.mark_settled', 'full'
from public.roles r
where r.is_built_in and r.base_key = 'branch_manager'
on conflict (role_id, permission_key) do update
  set scope = 'full', is_granted = true
  where public.role_permissions.is_granted is distinct from true;
