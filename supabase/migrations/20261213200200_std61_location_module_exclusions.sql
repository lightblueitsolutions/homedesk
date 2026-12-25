-- Standard 6.4: one role per person, restricted per person and per location. Tier C (permissions,
-- schema). Thread B of the standard 6.1 build, DL-3220..3229, cards TC-P10M4-01..03.
--
-- A person's role is the ceiling. Under each of their locations, the person who manages them may
-- switch off areas of the role (jobs, leads, field, money, loyalty, staff pay, messages,
-- insights). Stored as exclusions, so a later change to the role reaches the person except where an
-- area was switched off; an exclusion only ever removes.
--
-- 1. The catalogue now also knows each key's area (app.permission_area, generated from code).
-- 2. staff_module_exclusions: (person, location, area); switched off with is_active, never deleted.
-- 3. app.visible_branch_ids_for(area) and app.can_see_branch_for(branch, area): the person's
--    locations minus those where the area is switched off for them.
-- 4. The location lists and checks of jobs, leads, field, money, loyalty, staff pay and insights
--    use them. Function bodies are otherwise unchanged (generated from the live definitions: only
--    app.visible_branch_ids() and app.can_see_branch(x) are replaced).
-- 5. Saved through admin_action 'save_module_exclusions' (Owner, or whoever may manage this person,
--    only at locations they see themselves).
-- Give up rather than make people wait behind a table lock on the live site.
set local lock_timeout = '5s';

-- ---------------------------------------------------------------------------------------------
-- 1. The catalogue (verbatim copy of supabase/catalogue/permission_keys.sql).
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
-- <<< GENERATED

-- ---------------------------------------------------------------------------------------------
-- 2. The exclusions.
-- ---------------------------------------------------------------------------------------------
create table public.staff_module_exclusions (
  id          uuid primary key default gen_random_uuid(),
  tenant_id   uuid not null references public.tenants (id) on delete restrict,
  staff_id    uuid not null,
  branch_id   uuid not null,
  area        text not null check (area in ('jobs', 'leads', 'field', 'money', 'loyalty', 'earnings', 'messages', 'insights')),
  is_active   boolean not null default true,
  created_at  timestamptz not null default now(),
  created_by  uuid,
  updated_at  timestamptz,
  unique (tenant_id, id),
  unique (staff_id, branch_id, area),
  foreign key (tenant_id, staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);
create index staff_module_exclusions_staff_idx on public.staff_module_exclusions (tenant_id, staff_id) where is_active;
create index staff_module_exclusions_branch_idx on public.staff_module_exclusions (tenant_id, branch_id);
create index staff_module_exclusions_created_by_idx on public.staff_module_exclusions (tenant_id, created_by);

comment on table public.staff_module_exclusions is
  'Standard 6.4: areas of a person''s role switched off at one location. Only removes access. Switched back on with is_active, never deleted.';

alter table public.staff_module_exclusions enable row level security;

create policy staff_module_exclusions_select on public.staff_module_exclusions for select to authenticated
  using (((tenant_id = (select app.current_tenant_id()))
          and ((staff_id = (select app.current_staff_id()))
               or ((select app.has_permission('access.manage_staff'))
                   and (branch_id = any ((select app.visible_branch_ids())::uuid[])))))
         or (select app.is_super_admin()));
-- Support read twin comes from app.p4_mirror_support_reads() at the end of this file.

revoke all on public.staff_module_exclusions from public, anon, authenticated;
grant select on public.staff_module_exclusions to authenticated;
grant all on public.staff_module_exclusions to service_role;

create trigger staff_module_exclusions_row_defaults before insert or update on public.staff_module_exclusions
  for each row execute function app.tg_row_defaults();
create trigger staff_module_exclusions_freeze before update on public.staff_module_exclusions
  for each row execute function app.tg_freeze_columns('staff_id', 'branch_id', 'area');
create trigger staff_module_exclusions_activity after insert or update on public.staff_module_exclusions
  for each row execute function app.tg_activity_log('access.module_exclusion');
create trigger a0_p4_write_guard before insert or delete or update on public.staff_module_exclusions
  for each row execute function app.tg_p4_write_guard();

-- ---------------------------------------------------------------------------------------------
-- 3. Locations per area.
-- ---------------------------------------------------------------------------------------------
-- The caller's locations where the area is switched off for them.
create or replace function app.excluded_branch_ids(p_area text)
returns uuid[]
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  return coalesce((
    select array_agg(e.branch_id)
    from public.staff_module_exclusions e
    where e.staff_id = (select app.current_staff_id()) and e.area = p_area and e.is_active), '{}'::uuid[]);
end;
$$;

-- The caller's locations for one area: every visible location minus those switched off. The Owner
-- and a null area (company-wide keys) are never restricted.
create or replace function app.visible_branch_ids_for(p_area text)
returns uuid[]
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_all uuid[] := app.visible_branch_ids();
  v_off uuid[];
begin
  if p_area is null or app.is_owner() then
    return v_all;
  end if;
  v_off := app.excluded_branch_ids(p_area);
  if cardinality(v_off) = 0 then
    return v_all;
  end if;
  return coalesce((select array_agg(b) from unnest(v_all) b where not (b = any (v_off))), '{}'::uuid[]);
end;
$$;

create or replace function app.can_see_branch_for(p_branch_id uuid, p_area text)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  return case
    when p_branch_id is null then app.can_see_branch(null)
    else p_branch_id = any (app.visible_branch_ids_for(p_area))
  end;
end;
$$;

revoke all on function app.excluded_branch_ids(text) from public, anon;
revoke all on function app.visible_branch_ids_for(text) from public, anon;
revoke all on function app.can_see_branch_for(uuid, text) from public, anon;
grant execute on function app.excluded_branch_ids(text) to authenticated, service_role;
grant execute on function app.visible_branch_ids_for(text) to authenticated, service_role;
grant execute on function app.can_see_branch_for(uuid, text) to authenticated, service_role;

-- "Branches where I hold this key": the key's area decides.
create or replace function app.branch_ids_with(p_key text)
returns uuid[]
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
begin
  return (select q.v from (
select case when app.has_permission(p_key) then app.visible_branch_ids_for(app.permission_area(p_key)) else '{}'::uuid[] end
  ) as q(v) limit 1);
end;
$$;

-- Reports follow the insights area.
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
    when p_branch_id is null then app.visible_branch_ids_for('insights')
    when p_branch_id = any (app.visible_branch_ids_for('insights')) then array[p_branch_id]
    else '{}'::uuid[]
  end;
end;
$$;

-- ---------------------------------------------------------------------------------------------
-- 4. Module location lists and checks (generated from the live definitions; only the location
--    call changes). Grants are kept by create or replace.
-- ---------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION app.queue_branch_ids()
 RETURNS uuid[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$#variable_conflict use_column
begin
  return (select q.v from (
select case when app.has_permission('jobs.view_queue') then app.visible_branch_ids_for('jobs') else '{}'::uuid[] end
  ) as q(v) limit 1);
end;$function$;

CREATE OR REPLACE FUNCTION app.money_branch_ids()
 RETURNS uuid[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$#variable_conflict use_column
begin
  return (select q.v from (
select case when app.has_permission('jobs.view_queue') or app.has_permission('money.view_all_cash')
              then app.visible_branch_ids_for('money') else '{}'::uuid[] end
  ) as q(v) limit 1);
end;$function$;

CREATE OR REPLACE FUNCTION app.money_close_branch_ids()
 RETURNS uuid[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$#variable_conflict use_column
begin
  return (select q.v from (
select coalesce(array_agg(distinct x), '{}')
  from (
    select unnest(case when app.has_permission('money.close_day') or app.has_permission('money.view_all_cash')
                            or app.has_permission('money.receive_handover')
                       then app.visible_branch_ids_for('money') else '{}'::uuid[] end) as x
    union all
    select b.id from public.branches b
    where b.tenant_id = app.current_tenant_id() and b.in_charge_staff_id = app.current_staff_id()
  ) s
  ) as q(v) limit 1);
end;$function$;

CREATE OR REPLACE FUNCTION app.money_level2_branch_ids()
 RETURNS uuid[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$#variable_conflict use_column
begin
  return (select q.v from (
select case when app.has_permission('money.view_all_cash') then app.visible_branch_ids_for('money') else '{}'::uuid[] end
  ) as q(v) limit 1);
end;$function$;

CREATE OR REPLACE FUNCTION app.money_dispatch_branch_ids()
 RETURNS uuid[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$#variable_conflict use_column
begin
  return (select q.v from (
select case when app.has_permission('jobs.dispatch') then app.visible_branch_ids_for('jobs') else '{}'::uuid[] end
  ) as q(v) limit 1);
end;$function$;

CREATE OR REPLACE FUNCTION app.field_dispatch_branch_ids()
 RETURNS uuid[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$#variable_conflict use_column
begin
  return (select q.v from (
select case when app.has_permission('jobs.dispatch') then app.visible_branch_ids_for('jobs') else '{}'::uuid[] end
  ) as q(v) limit 1);
end;$function$;

CREATE OR REPLACE FUNCTION app.field_manager_branch_ids()
 RETURNS uuid[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$#variable_conflict use_column
begin
  return (select q.v from (
select case when app.is_owner() then app.visible_branch_ids_for('field') else
    (select coalesce(array_agg(distinct b.id), '{}')
     from public.staff_profiles sp
     join public.branch_managers bm on bm.tenant_id = sp.tenant_id and bm.staff_id = sp.id and bm.is_active
     join public.branches b on b.tenant_id = sp.tenant_id and (b.id = bm.branch_id or b.parent_branch_id = bm.branch_id)
     where sp.user_id = (select auth.uid()) and sp.status = 'active')
  end
  ) as q(v) limit 1);
end;$function$;

CREATE OR REPLACE FUNCTION app.earnings_branch_ids()
 RETURNS uuid[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$#variable_conflict use_column
begin
  return (select q.v from (
select case when coalesce(app.has_permission('earnings.approve'), false)
                   or coalesce(app.has_permission('earnings.mark_settled'), false)
              then app.visible_branch_ids_for('earnings') else '{}'::uuid[] end
  ) as q(v) limit 1);
end;$function$;

CREATE OR REPLACE FUNCTION app.dashboard_branch_ids()
 RETURNS uuid[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$#variable_conflict use_column
begin
  return (select q.v from (
select case
    when app.current_tenant_id() is null then '{}'::uuid[]
    when app.is_owner() or app.has_permission('insights.view_dashboard') then app.visible_branch_ids_for('insights')
    else app.field_manager_branch_ids()
  end
  ) as q(v) limit 1);
end;$function$;

CREATE OR REPLACE FUNCTION public.driver_pay_job(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_job      public.jobs;
  v_bill     uuid;
  v_me       uuid := app.current_staff_id();
  v_settle   boolean;
  v_dispatch boolean;
begin
  select * into v_job from public.jobs j where j.id = p_job_id and j.tenant_id = app.current_tenant_id();
  if v_job.id is null or not app.can_see_job(v_job.branch_id, v_job.id) then
    return null;
  end if;
  v_bill := app.money_bill_id(v_job);
  v_settle := app.driver_pay_can_settle(v_job.branch_id);
  v_dispatch := coalesce(app.has_permission('jobs.dispatch') and app.can_see_branch_for(v_job.branch_id, 'jobs'), false);
  return jsonb_build_object(
    'job_id', v_job.id,
    'can_record_tip', app.money_may_record(v_job) and v_job.cancelled_at is null and not v_job.is_pending_lead,
    'tips_total', app.driver_pay_bill_tips(v_job.tenant_id, v_bill),
    'tips', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'kind', p.kind, 'amount', p.amount,
                                                          'signed_amount', p.signed_amount, 'mode_name', m.name,
                                                          'is_cash_like', p.is_cash_like, 'reference', p.reference,
                                                          'collected_by_name', coalesce(cs.full_name, d.name),
                                                          'reason', p.reason, 'corrects_payment_id', p.corrects_payment_id,
                                                          'created_at', p.created_at)
                                       order by p.created_at, p.id)
                      from public.payments p
                      join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
                      left join public.staff_profiles cs on cs.tenant_id = p.tenant_id and cs.id = p.collected_by_staff_id
                      left join public.external_drivers d on d.tenant_id = p.tenant_id and d.id = p.collected_by_external_driver_id
                      where p.tenant_id = v_job.tenant_id and p.bill_id = v_bill
                        and (p.kind = 'tip' or exists (select 1 from public.payments o
                                                       where o.tenant_id = p.tenant_id and o.id = p.corrects_payment_id
                                                         and o.kind = 'tip'))), '[]'),
    'modes', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'is_cash_like', m.is_cash_like)
                                        order by m.sort_order, m.name)
                       from public.payment_modes m
                       where m.tenant_id = v_job.tenant_id and m.is_active and not m.is_locked
                         and m.base_key is distinct from 'pay_later' and m.base_key is distinct from 'loyalty_points'), '[]'),
    'collectors', coalesce((select jsonb_agg(jsonb_build_object('staff_id', s.id, 'name', s.full_name, 'is_me', s.id = v_me)
                                             order by s.full_name)
                            from public.staff_profiles s
                            where s.tenant_id = v_job.tenant_id and s.id = any (app.money_job_team(v_job))), '[]'),
    'external_driver', (select jsonb_build_object('id', d.id, 'name', d.name) from public.external_drivers d
                        where d.tenant_id = v_job.tenant_id and d.id = v_job.external_driver_id),
    'lines', coalesce((select jsonb_agg(app.driver_pay_line_json(d)
                                        || jsonb_build_object('can_override', d.staff_id is distinct from v_me
                                                                              and (v_settle or (v_dispatch and d.external_driver_id is not null)))
                                        order by d.created_at, d.id)
                       from public.driver_payouts d
                       where d.tenant_id = v_job.tenant_id
                         and ((d.trip_id is not null and d.trip_id = v_job.trip_id)
                              or (d.trip_id is null and d.job_id = v_job.id))
                         and (v_settle or (v_dispatch and d.external_driver_id is not null) or d.staff_id = v_me)), '[]'));
end;
$function$;

CREATE OR REPLACE FUNCTION public.set_job_dispatch(p_job_id uuid, p_dispatch jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller     record;
  v_job        public.jobs;
  v_target     public.jobs;
  v_ws         public.workspaces;
  v_assigned   uuid := nullif(p_dispatch ->> 'assigned_staff_id', '')::uuid;
  v_lead       uuid := nullif(p_dispatch ->> 'lead_worker_id', '')::uuid;
  v_transport  public.transport_options;
  v_vehicle    uuid := nullif(p_dispatch ->> 'vehicle_id', '')::uuid;
  v_driver     uuid := nullif(p_dispatch ->> 'driver_staff_id', '')::uuid;
  v_external   uuid := nullif(p_dispatch ->> 'external_driver_id', '')::uuid;
  v_team       uuid[];
  v_member     uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load(p_job_id);
  if not app.has_permission('jobs.dispatch') or not app.can_see_branch_for(v_job.branch_id, 'jobs') then
    perform app.jobs_fail('not_allowed', 'You cannot dispatch jobs.', '42501');
  end if;
  if v_job.completed_at is not null or v_job.cancelled_at is not null or v_job.is_pending_lead then
    perform app.jobs_fail('job_ended', 'This job cannot be dispatched now.');
  end if;

  select coalesce(array_agg(distinct x::uuid), '{}') into v_team
  from jsonb_array_elements_text(coalesce(p_dispatch -> 'accompanying_staff_ids', '[]')) x;
  v_team := array_remove(v_team, v_assigned);

  select * into v_transport from public.transport_options t
  where t.tenant_id = v_job.tenant_id and t.id = nullif(p_dispatch ->> 'transport_option_id', '')::uuid and t.is_active;
  if v_transport.id is null then
    perform app.jobs_fail('transport_required', 'Choose the transport.');
  end if;
  if v_transport.is_external then
    if v_external is null or not exists (select 1 from public.external_drivers d
                                         where d.tenant_id = v_job.tenant_id and d.id = v_external and d.is_active) then
      perform app.jobs_fail('external_driver_required', 'Choose the external driver.');
    end if;
  else
    v_external := null;
    if v_assigned is null then
      perform app.jobs_fail('staff_required', 'Choose the assigned staff.');
    end if;
  end if;
  if v_transport.needs_driver then
    if v_vehicle is null or v_driver is null
       or not exists (select 1 from public.vehicles v where v.tenant_id = v_job.tenant_id and v.id = v_vehicle and v.is_active)
       or not exists (select 1 from public.staff_profiles sp join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id
                      where sp.tenant_id = v_job.tenant_id and sp.id = v_driver and sp.status = 'active' and r.is_driver) then
      perform app.jobs_fail('driver_required', 'Choose the vehicle and a driver.');
    end if;
  else
    v_vehicle := null;
    v_driver := null;
  end if;

  -- Staff must be active staff of the job's branch.
  foreach v_member in array (case when v_assigned is null then v_team else v_team || v_assigned end) loop
    if not exists (select 1 from public.staff_profiles sp
                   join public.staff_branches sb on sb.tenant_id = sp.tenant_id and sb.staff_id = sp.id
                   where sp.tenant_id = v_job.tenant_id and sp.id = v_member and sp.status = 'active'
                     and sb.branch_id = v_job.branch_id and sb.is_active) then
      perform app.jobs_fail('staff_invalid', 'Choose active staff of this branch.');
    end if;
  end loop;

  for v_target in
    select j.* from public.jobs j
    where j.tenant_id = v_job.tenant_id
      and (j.id = v_job.id or (v_job.trip_id is not null and j.trip_id = v_job.trip_id))
      and j.completed_at is null and j.cancelled_at is null and not j.is_pending_lead
    for update
  loop
    select * into v_ws from public.workspaces w where w.tenant_id = v_target.tenant_id and w.id = v_target.workspace_id;
    -- R1 (DL-075): with "Only the assigned field person" on, a job already Dispatched or further
    -- keeps someone on it (assigned staff or a driver).
    if v_assigned is null and v_driver is null
       and app.workspace_assigned_only(v_target.tenant_id, v_target.workspace_id)
       and exists (select 1 from public.workspace_stages s
                   join public.workspace_stages d on d.tenant_id = s.tenant_id and d.workspace_id = s.workspace_id
                                                 and d.tag = 'dispatched'
                   where s.tenant_id = v_target.tenant_id and s.id = v_target.stage_id and s.sort_order >= d.sort_order) then
      perform app.jobs_fail('field_person_required', 'This job is on its way: hand it to another field person, not only an external driver.');
    end if;
    if cardinality(v_team) > 0 and not v_ws.is_team_allowed then
      perform app.jobs_fail('team_not_allowed', 'This workspace does not allow accompanying staff.');
    end if;
    if v_lead is not null and (not v_ws.is_lead_worker_used or not (v_lead = v_assigned or v_lead = any (v_team))) then
      perform app.jobs_fail('lead_invalid', 'The lead worker must be one of the team.');
    end if;

    update public.job_assignments a set removed_at = now(), removed_by = v_caller.staff_id
    where a.tenant_id = v_target.tenant_id and a.job_id = v_target.id and a.removed_at is null
      and not ((a.assignment_role = 'assigned' and a.staff_id is not distinct from v_assigned)
               or (a.assignment_role = 'accompanying' and a.staff_id = any (v_team)));
    if v_assigned is not null then
      insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
      values (v_target.tenant_id, v_target.id, v_assigned, 'assigned', v_caller.staff_id)
      on conflict do nothing;
    end if;
    insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
    select v_target.tenant_id, v_target.id, m, 'accompanying', v_caller.staff_id from unnest(v_team) m
    on conflict do nothing;
    update public.job_assignments a set is_lead_worker = (a.staff_id = v_lead and v_ws.is_lead_worker_used)
    where a.tenant_id = v_target.tenant_id and a.job_id = v_target.id and a.removed_at is null;

    update public.jobs set transport_option_id = v_transport.id, vehicle_id = v_vehicle,
                           driver_staff_id = v_driver, external_driver_id = v_external
    where tenant_id = v_target.tenant_id and id = v_target.id;

    perform app.notify(v_target.tenant_id, m, 'jobs.job_assigned', jsonb_build_object('job_number', v_target.job_number),
                       'jobs', v_target.id, '/field')
    from unnest(case when v_assigned is null then v_team else v_team || v_assigned end) m
    where m <> v_caller.staff_id;
  end loop;
end;
$function$;

CREATE OR REPLACE FUNCTION app.complaints_can_manage(p_branch_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$#variable_conflict use_column
begin
  return (select q.v from (
select coalesce(app.has_permission('jobs.manage_complaints') and app.can_see_branch_for(p_branch_id, 'jobs'), false)
  ) as q(v) limit 1);
end;$function$;

CREATE OR REPLACE FUNCTION public.route_batch_candidates(p_branch_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
begin
  if not app.has_permission('jobs.dispatch') or not app.can_see_branch_for(p_branch_id, 'jobs') then
    return null;
  end if;
  return coalesce((
    select jsonb_agg(x order by x.created_at) from (
      select j.id, j.job_number, j.created_at, w.display_name as workspace_name, j.requested_window,
             concat_ws(', ', a.address_text, a.landmark) as address, a.pin_code,
             coalesce(a.latitude, pc.latitude) as latitude, coalesce(a.longitude, pc.longitude) as longitude
      from public.jobs j
      join public.workspace_stages s on s.tenant_id = j.tenant_id and s.id = j.stage_id and s.tag = 'ready'
      join public.workspaces w on w.tenant_id = j.tenant_id and w.id = j.workspace_id
      left join public.customer_addresses a on a.tenant_id = j.tenant_id and a.id = j.address_id and a.erased_at is null
      left join public.pincode_centres pc on pc.pin_code = a.pin_code
      where j.branch_id = p_branch_id and j.completed_at is null and j.cancelled_at is null
      order by j.created_at
      limit 200) x), '[]'::jsonb);
end;
$function$;

CREATE OR REPLACE FUNCTION app.jobs_create_entry(p_entry jsonb, p_quick_button_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_caller       record;
  v_branch       uuid := nullif(p_entry ->> 'branch_id', '')::uuid;
  v_workspaces   uuid[];
  v_ws           public.workspaces;
  v_pending      boolean := coalesce((p_entry ->> 'is_number_pending')::boolean, false);
  v_deferred     boolean := coalesce((p_entry ->> 'is_deferred')::boolean, false);
  v_at_home      boolean := coalesce((p_entry ->> 'is_at_customer_home')::boolean, true);
  v_source       text := coalesce(nullif(p_entry ->> 'order_source', ''), 'phone');
  v_requested    date;
  v_today        date;
  v_needs        text := nullif(btrim(p_entry ->> 'needs_text'), '');
  v_customer     uuid;
  v_address      uuid;
  v_trip         uuid;
  v_job          public.jobs;
  v_jobs         jsonb := '[]';
  v_is_lead      boolean;
  v_watcher      uuid;
  v_dups         jsonb := '[]';
  v_dup_count    integer := 0;
  v_dup_reason   text := left(nullif(btrim(p_entry ->> 'duplicate_reason'), ''), 300);
  v_person       uuid;
  v_loc_kind     text := nullif(p_entry ->> 'location_kind', '');
  v_loc_link     text := nullif(btrim(p_entry ->> 'location_link'), '');
begin
  select * into v_caller from app.jobs_caller();
  if not app.has_permission('jobs.create_first_entry') then
    perform app.jobs_fail('not_allowed', 'You cannot record new requests.', '42501');
  end if;
  if v_branch is null or not app.can_see_branch_for(v_branch, 'jobs')
     or not exists (select 1 from public.branches b where b.tenant_id = v_caller.tenant_id and b.id = v_branch and b.is_active) then
    perform app.jobs_fail('branch_invalid', 'Choose one of your branches.');
  end if;

  select coalesce(array_agg(distinct x::uuid), '{}') into v_workspaces
  from jsonb_array_elements_text(coalesce(p_entry -> 'workspace_ids', '[]')) x;
  if cardinality(v_workspaces) = 0 then
    perform app.jobs_fail('workspace_required', 'Switch on at least one workspace.');
  end if;
  if p_quick_button_id is not null and cardinality(v_workspaces) <> 1 then
    perform app.jobs_fail('workspace_invalid', 'A Quick Entry button belongs to one workspace.');
  end if;

  if v_source not in ('walk_in', 'phone', 'whatsapp', 'quick_entry', 'field_staff', 'other')
     or (v_source = 'quick_entry') <> (p_quick_button_id is not null) then
    perform app.jobs_fail('source_invalid', 'Choose where the request came from.');
  end if;

  v_today := app.tenant_today(v_caller.tenant_id);
  v_requested := coalesce(nullif(p_entry ->> 'requested_on', '')::date, v_today);
  if v_requested < v_today or v_requested > v_today + 14 then
    perform app.jobs_fail('date_invalid', 'The requested date must be today or within 14 days.');
  end if;
  if v_needs is null then
    perform app.jobs_fail('needs_required', 'Write what is needed.');
  end if;
  if v_deferred then
    if nullif(p_entry ->> 'defer_reason', '') is null or nullif(p_entry ->> 'call_back_on', '') is null then
      perform app.jobs_fail('defer_invalid', 'Give the reason and the call-back date.');
    end if;
    if (p_entry ->> 'call_back_on')::date < v_today then
      perform app.jobs_fail('defer_invalid', 'The call-back date cannot be in the past.');
    end if;
  end if;

  v_customer := app.jobs_customer_for_entry(v_caller.tenant_id, p_entry ->> 'mobile', v_pending,
                                            p_entry ->> 'customer_name', v_source);
  v_address := app.jobs_address_for_entry(v_caller.tenant_id, v_customer,
                                          nullif(p_entry ->> 'address_id', '')::uuid, p_entry -> 'new_address');
  -- Who under this number the job is for (DL-320). Nobody named = the number holder.
  if not v_pending then
    v_person := app.jobs_entry_person(v_caller.tenant_id, v_customer, nullif(p_entry ->> 'person_id', '')::uuid,
                                      p_entry ->> 'person_name', p_entry ->> 'person_relation');
  end if;
  -- How the location was shared (DL-321). The first-entry screen always says; when a caller does
  -- not (Quick Entry, older callers), the address decides: its Google Maps link, else typed, else none.
  if v_loc_kind is null then
    select case when a.map_link is not null then 'map_link' else 'typed' end into v_loc_kind
    from public.customer_addresses a where a.tenant_id = v_caller.tenant_id and a.id = v_address;
    v_loc_kind := coalesce(v_loc_kind, case when v_loc_link is not null then 'map_link' else 'none' end);
  end if;
  if v_loc_kind not in ('map_link', 'whatsapp', 'typed', 'none', 'location_link') then
    perform app.jobs_fail('location_required', 'Say how the location was shared.');
  end if;
  if v_loc_kind = 'map_link' then
    if v_loc_link is null and v_address is not null then
      select a.map_link into v_loc_link from public.customer_addresses a
      where a.tenant_id = v_caller.tenant_id and a.id = v_address;
    end if;
    if v_loc_link is null or char_length(v_loc_link) > 2000 or not app.is_map_link(v_loc_link) then
      perform app.jobs_fail('location_link_invalid', 'Paste a Google Maps link.');
    end if;
    -- An address that had no link keeps this one for next time.
    if v_address is not null then
      update public.customer_addresses a set map_link = v_loc_link
      where a.tenant_id = v_caller.tenant_id and a.id = v_address and a.map_link is null;
    end if;
  else
    v_loc_link := null;
  end if;

  -- Duplicate guard (Phase 1 sections 6.4, 7.3): an open job of this customer in the same workspace
  -- from the last 24 hours. The screen shows the jobs and may send the entry again with a reason.
  -- R3: one save at a time per customer, so two identical entries at the same moment cannot both
  -- pass. R2: the warning names only the jobs this person may open.
  if not v_pending then
    perform pg_advisory_xact_lock(hashtextextended('homedesk.jobs.entry:' || v_caller.tenant_id || ':' || v_customer, 0));
    select count(*),
           coalesce(jsonb_agg(jsonb_build_object('id', j.id, 'job_number', j.job_number) order by j.created_at)
                      filter (where app.can_see_job(j.branch_id, j.id)), '[]')
    into v_dup_count, v_dups
    from public.jobs j
    where j.tenant_id = v_caller.tenant_id and j.customer_id = v_customer and j.workspace_id = any (v_workspaces)
      and j.completed_at is null and j.cancelled_at is null and j.created_at > now() - interval '24 hours';
    if v_dup_count > 0 and v_dup_reason is null then
      raise exception 'This customer already has an open job here from the last 24 hours.'
        using errcode = '23514', hint = 'duplicate_open_job', detail = v_dups::text;
    end if;
  end if;

  if cardinality(v_workspaces) > 1 then
    insert into public.trips (tenant_id, branch_id, created_by) values (v_caller.tenant_id, v_branch, v_caller.staff_id)
    returning id into v_trip;
  end if;

  for v_ws in
    select w.* from public.workspaces w
    where w.tenant_id = v_caller.tenant_id and w.id = any (v_workspaces)
    order by w.sort_order, w.display_name
  loop
    if not v_ws.is_active
       or not exists (select 1 from public.branch_workspaces bw
                      where bw.tenant_id = v_ws.tenant_id and bw.branch_id = v_branch
                        and bw.workspace_id = v_ws.id and bw.is_enabled) then
      perform app.jobs_fail('workspace_invalid', 'This branch does not offer that workspace.');
    end if;
    -- Product delivery, and a service at the customer's home, need an address (Phase 1 7.2).
    -- Quick Entry asks only for the mobile; the job sheet fills the rest.
    if p_quick_button_id is null and v_address is null
       and (v_ws.workspace_type = 'product_delivery' or v_at_home) then
      perform app.jobs_fail('address_required', 'Choose or add the address.');
    end if;
    if p_quick_button_id is null and v_loc_kind = 'none'
       and (v_ws.workspace_type = 'product_delivery' or v_at_home) then
      perform app.jobs_fail('location_required', 'Say how the location was shared.');
    end if;

    v_is_lead := v_ws.is_pending_leads_on and not v_deferred;

    insert into public.jobs (tenant_id, branch_id, workspace_id, trip_id, job_number, customer_id, address_id,
                             is_at_customer_home, is_number_pending, order_source, quick_entry_button_id,
                             requested_on, requested_window, needs_text, is_pending_lead, stage_id,
                             is_deferred, defer_reason, defer_reason_text, defer_offer, call_back_on,
                             first_entry_by, created_by, person_id, location_kind, location_link)
    values (v_caller.tenant_id, v_branch, v_ws.id, v_trip, app.jobs_next_number(v_caller.tenant_id, v_ws.id),
            v_customer, v_address, v_ws.workspace_type = 'product_delivery' or v_at_home, v_pending, v_source,
            p_quick_button_id, v_requested, nullif(btrim(p_entry ->> 'requested_window'), ''), v_needs,
            v_is_lead, case when v_is_lead then null else app.jobs_tag_stage(v_caller.tenant_id, v_ws.id, 'new') end,
            v_deferred,
            case when v_deferred then p_entry ->> 'defer_reason' end,
            case when v_deferred then nullif(btrim(p_entry ->> 'defer_reason_text'), '') end,
            case when v_deferred then nullif(btrim(p_entry ->> 'defer_offer'), '') end,
            case when v_deferred then (p_entry ->> 'call_back_on')::date end,
            v_caller.staff_id, v_caller.staff_id, v_person, v_loc_kind, v_loc_link)
    returning * into v_job;

    perform app.jobs_history(v_job, case when v_is_lead then 'pending_entered' else 'entered' end, null, v_job.stage_id,
                             case when v_dup_count > 0 then 'duplicate_continued' end,
                             case when v_dup_count > 0 then v_dup_reason end);

    -- Ibrahim: a notification whenever a pending lead is waiting; otherwise "New job in queue".
    for v_watcher in select * from app.job_queue_watchers(v_caller.tenant_id, v_branch) loop
      if v_watcher <> v_caller.staff_id and not v_deferred then
        perform app.notify(v_caller.tenant_id, v_watcher,
                           case when v_is_lead then 'jobs.pending_lead_waiting' else 'jobs.new_job' end,
                           jsonb_build_object('job_number', v_job.job_number, 'workspace', v_ws.display_name),
                           'jobs', v_job.id, '/jobs/' || v_job.id);
      end if;
    end loop;

    v_jobs := v_jobs || jsonb_build_object('id', v_job.id, 'job_number', v_job.job_number,
                                           'workspace_id', v_ws.id, 'is_pending_lead', v_is_lead);
  end loop;

  -- Trusted code keeps the customer's "last job" date (T5 note).
  update public.customers set last_job_at = now() where tenant_id = v_caller.tenant_id and id = v_customer;

  return jsonb_build_object('customer_id', v_customer, 'trip_id', v_trip, 'jobs', v_jobs);
end;
$function$;

CREATE OR REPLACE FUNCTION app.driver_pay_override(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller record;
  v_line   public.driver_payouts;
  v_reason text := app.money_text(p_args ->> 'reason', 300);
  v_amount numeric;
begin
  select * into v_caller from app.jobs_caller();
  v_line := app.driver_pay_load_line(v_caller.tenant_id, p_args ->> 'payout_id');
  -- Settlers in the line's branch, or the desk (Dispatch) for EXTERNAL drivers' lines only
  -- (DL-769, review B2). Nobody changes their own pay.
  if not (app.driver_pay_can_settle(v_line.branch_id)
          or (v_line.external_driver_id is not null
              and coalesce(app.has_permission('jobs.dispatch') and app.can_see_branch_for(v_line.branch_id, 'jobs'), false))) then
    perform app.jobs_fail('not_allowed', 'You cannot change driver pay.', '42501');
  end if;
  if v_line.staff_id = v_caller.staff_id then
    perform app.jobs_fail('own_payout', 'Someone else changes your own pay.', '42501');
  end if;
  if v_line.line_kind <> 'payout' then
    perform app.jobs_fail('correct_original', 'Change the original line.');
  end if;
  if v_line.status <> 'calculated' then
    perform app.jobs_fail('payout_not_calculated', 'This line is already approved. Add a correction instead.');
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  v_amount := app.money_amount_or_zero(p_args ->> 'amount');
  update public.driver_payouts set override_amount = v_amount, override_reason = v_reason where id = v_line.id;
  return jsonb_build_object('id', v_line.id);
end;
$function$;

CREATE OR REPLACE FUNCTION app.jobs_can_edit(p_job jobs)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_days integer;
begin
  if p_job.cancelled_at is not null then
    return false;
  end if;
  if p_job.completed_at is null then
    return app.permission_scope('jobs.create_first_entry') is not distinct from 'full'
        or app.permission_scope('jobs.move_stage') is not distinct from 'full'
        or p_job.id = any (app.my_job_ids());
  end if;
  if app.is_owner() then
    return true;
  end if;
  select ts.completed_edit_window_days into v_days from public.tenant_settings ts where ts.tenant_id = p_job.tenant_id;
  return app.has_permission('jobs.edit_completed')
     and app.can_see_branch_for(p_job.branch_id, 'jobs')
     and p_job.completed_at > now() - make_interval(days => coalesce(v_days, 7));
end;
$function$;

CREATE OR REPLACE FUNCTION app.field_can_dispatch(p_job jobs)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$#variable_conflict use_column
begin
  return (select q.v from (
select coalesce(app.has_permission('jobs.dispatch') and app.can_see_branch_for(p_job.branch_id, 'jobs'), false)
  ) as q(v) limit 1);
end;$function$;

CREATE OR REPLACE FUNCTION public.restore_recycle_bin_item(p_item_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller record;
  v_item   public.recycle_bin;
  v_erased timestamptz;
  v_count  integer;
begin
  select * into v_caller from app.jobs_caller();
  if not app.has_permission('jobs.restore_recycle_bin') then
    perform app.jobs_fail('not_allowed', 'You cannot restore deleted items.', '42501');
  end if;
  select * into v_item from public.recycle_bin rb where rb.id = p_item_id and rb.tenant_id = v_caller.tenant_id for update;
  if v_item.id is null or v_item.restored_at is not null then
    perform app.jobs_fail('not_found', 'Item not found.', 'P0002');
  end if;
  if v_item.job_id is not null
     and not exists (select 1 from public.jobs j where j.tenant_id = v_item.tenant_id and j.id = v_item.job_id
                     and app.can_see_branch_for(j.branch_id, 'jobs')) then
    perform app.jobs_fail('not_found', 'Item not found.', 'P0002');
  end if;
  if v_item.deleted_at < now() - interval '90 days' then
    perform app.jobs_fail('too_old', 'Items can be restored for 90 days only.');
  end if;
  if v_item.customer_id is not null and app.customer_status(v_item.tenant_id, v_item.customer_id) is distinct from 'active' then
    perform app.jobs_fail('customer_removed', 'This customer was merged or removed.');
  end if;
  if v_item.record_table = 'job_custom_values' then
    update public.job_custom_values set deleted_at = null, deleted_by = null, delete_reason = null
    where tenant_id = v_item.tenant_id and id = v_item.record_id and deleted_at is not null;
  else
    execute format('select erased_at from public.%I where tenant_id = $1 and id = $2', v_item.record_table)
      into v_erased using v_item.tenant_id, v_item.record_id;
    if v_erased is not null then
      perform app.jobs_fail('erased', 'This item was erased and cannot come back.');
    end if;
    execute format('update public.%I set deleted_at = null, deleted_by = null, delete_reason = null
                    where tenant_id = $1 and id = $2 and deleted_at is not null', v_item.record_table)
      using v_item.tenant_id, v_item.record_id;
  end if;
  get diagnostics v_count = row_count;
  if v_count = 0 then
    perform app.jobs_fail('not_found', 'Item not found.', 'P0002');
  end if;
end;
$function$;

CREATE OR REPLACE FUNCTION app.locate_new_link(v jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_caller   record;
  v_settings public.tenant_settings;
  v_job      public.jobs;
  v_branch   public.branches;
  v_addr     public.customer_addresses;
  v_mobile   text;
  v_code     text;
  v_channel  text := coalesce(nullif(v ->> 'channel', ''), 'copy');
  v_id       uuid;
  v_expires  timestamptz;
begin
  select * into v_caller from app.jobs_caller();
  select * into v_settings from public.tenant_settings ts where ts.tenant_id = v_caller.tenant_id;
  if not coalesce(v_settings.is_location_link_on, false) then
    perform app.jobs_fail('locate_off', 'Location links are switched off for your company.');
  end if;
  if v_channel not in ('whatsapp', 'email', 'copy') then
    perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
  end if;
  v_expires := now() + make_interval(hours => v_settings.location_link_hours);
  v_code := app.locate_new_code();

  if nullif(v ->> 'job_id', '') is not null then
    v_job := app.jobs_load((v ->> 'job_id')::uuid);
    if not app.jobs_can_edit(v_job) then
      perform app.jobs_fail('not_allowed', 'You cannot change this order.', '42501');
    end if;
    select * into v_addr from public.customer_addresses a
    where a.tenant_id = v_job.tenant_id and a.id = v_job.address_id and a.erased_at is null;
    if v_addr.id is null then
      perform app.jobs_fail('locate_no_address', 'This order has no address to locate.');
    end if;
    update public.location_requests r set revoked_at = now(), revoked_by = v_caller.staff_id
    where r.tenant_id = v_job.tenant_id and r.job_id = v_job.id and r.revoked_at is null;
    insert into public.location_requests (tenant_id, branch_id, job_id, address_id, customer_id, token_hash, channel,
                                          expires_at, max_uses, attached_at, created_by)
    values (v_job.tenant_id, v_job.branch_id, v_job.id, v_addr.id, v_job.customer_id,
            extensions.digest(v_code, 'sha256'), v_channel, v_expires, v_settings.location_link_uses, now(),
            v_caller.staff_id)
    returning id into v_id;
    select c.mobile into v_mobile from public.customers c where c.tenant_id = v_job.tenant_id and c.id = v_job.customer_id;
    select * into v_branch from public.branches b where b.tenant_id = v_job.tenant_id and b.id = v_job.branch_id;
  else
    select * into v_branch from public.branches b
    where b.tenant_id = v_caller.tenant_id and b.id = nullif(v ->> 'branch_id', '')::uuid;
    if v_branch.id is null or not app.can_see_branch_for(v_branch.id, 'jobs') then
      perform app.jobs_fail('not_found', 'Branch not found.', 'P0002');
    end if;
    if not app.has_permission('jobs.create_first_entry') then
      perform app.jobs_fail('not_allowed', 'You cannot make first entries.', '42501');
    end if;
    if (select count(*) from public.location_requests r
        where r.tenant_id = v_caller.tenant_id and r.created_by = v_caller.staff_id and r.job_id is null
          and r.created_at > now() - interval '1 hour') >= 30 then
      perform app.jobs_fail('locate_too_many', 'Too many links in the last hour. Try again later.');
    end if;
    insert into public.location_requests (tenant_id, branch_id, token_hash, channel, expires_at, max_uses, created_by)
    values (v_caller.tenant_id, v_branch.id, extensions.digest(v_code, 'sha256'), v_channel, v_expires,
            v_settings.location_link_uses, v_caller.staff_id)
    returning id into v_id;
  end if;

  return jsonb_build_object(
    'request_id', v_id,
    'code', v_code,
    'expires_at', v_expires,
    'trade_name', v_branch.trade_name,
    'country_code', regexp_replace(app.tenant_phone_country_code(v_caller.tenant_id), '[^0-9]', '', 'g'),
    'mobile', v_mobile
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.appointment_places()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object('branch_id', b.id, 'branch_name', b.name,
                                               'workspace_id', w.id, 'workspace_name', w.display_name)
                            order by b.name, w.sort_order, w.display_name), '[]'::jsonb)
  from public.appointment_settings a
  join public.branches b on b.tenant_id = a.tenant_id and b.id = a.branch_id and b.is_active
  join public.workspaces w on w.tenant_id = a.tenant_id and w.id = a.workspace_id and w.is_active
  join public.tenant_settings ts on ts.tenant_id = a.tenant_id and ts.is_appointments_on
  where a.tenant_id = app.current_tenant_id() and a.is_slots_on
    and app.has_permission('jobs.view_queue') and app.can_see_branch_for(a.branch_id, 'jobs')
$function$;

CREATE OR REPLACE FUNCTION public.decide_cancellation(p_job_id uuid, p_approve boolean, p_note text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller record;
  v_job    public.jobs;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load(p_job_id);
  if not app.has_permission('jobs.approve_cancellation') or not app.can_see_branch_for(v_job.branch_id, 'jobs') then
    perform app.jobs_fail('not_allowed', 'You cannot decide cancellations.', '42501');
  end if;
  if v_job.cancel_requested_at is null or v_job.cancelled_at is not null then
    perform app.jobs_fail('no_request', 'No cancellation is waiting for this job.');
  end if;
  if p_approve then
    perform app.jobs_do_cancel(v_job, v_job.cancel_reason, v_job.cancel_reason_text, 'cancelled', v_job.cancel_category_id);
  else
    update public.jobs set cancel_requested_at = null, cancel_requested_by = null, cancel_reason = null, cancel_reason_text = null,
                           cancel_category_id = null
    where id = v_job.id;
    perform app.jobs_history(v_job, 'cancel_rejected', v_job.stage_id, v_job.stage_id, null, p_note);
  end if;
end;
$function$;

CREATE OR REPLACE FUNCTION app.money_may_choose_payment(p_job jobs)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$#variable_conflict use_column
begin
  return (select q.v from (
select coalesce(app.money_may_record(p_job)
                  or (app.has_permission('jobs.create_first_entry') and app.can_see_branch_for(p_job.branch_id, 'jobs')), false)
  ) as q(v) limit 1);
end;$function$;

CREATE OR REPLACE FUNCTION app.earnings_may_set_shares(p_job jobs)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
begin
  if p_job.cancelled_at is not null then
    return false;
  end if;
  if p_job.completed_at is not null then
    return coalesce(app.jobs_can_edit(p_job), false);
  end if;
  return coalesce(app.has_permission('jobs.dispatch'), false) and coalesce(app.can_see_branch_for(p_job.branch_id, 'jobs'), false);
end;
$function$;

CREATE OR REPLACE FUNCTION app.leads_add(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_caller  record;
  v_branch  uuid := nullif(p ->> 'branch_id', '')::uuid;
  v_owner   uuid := coalesce(nullif(p ->> 'owner_staff_id', '')::uuid, app.current_staff_id());
  v_mobile  text;
  v_ws      uuid := nullif(p ->> 'workspace_id', '')::uuid;
  v_source  text := coalesce(nullif(p ->> 'source', ''), 'walk_in_enquiry');
  v_lead    public.leads;
  v_manager boolean;
begin
  select * into v_caller from app.jobs_caller();
  if v_branch is null or not app.can_see_branch_for(v_branch, 'leads') then
    perform app.jobs_fail('branch_invalid', 'Choose one of your branches.');
  end if;
  v_manager := v_branch = any (app.leads_manage_branch_ids());
  if not v_manager and not app.has_permission('leads.work_own') then
    perform app.jobs_fail('not_allowed', 'You cannot add leads.', '42501');
  end if;
  if v_owner <> v_caller.staff_id and not v_manager then
    perform app.jobs_fail('not_allowed', 'Only a manager can give a lead to someone else.', '42501');
  end if;
  if not app.leads_owner_ok(v_caller.tenant_id, v_branch, v_owner) then
    perform app.jobs_fail('owner_invalid', 'Choose someone who works leads in this branch.');
  end if;
  if v_source not in ('import', 'campaign', 'walk_in_enquiry', 'referral', 'other') then
    perform app.jobs_fail('source_invalid', 'Choose where the lead came from.');
  end if;
  v_mobile := app.leads_mobile(v_caller.tenant_id, p ->> 'mobile');
  if v_mobile is null then
    perform app.jobs_fail('mobile_invalid', 'Enter a valid mobile number.');
  end if;
  if v_ws is not null and not exists (select 1 from public.workspaces w
                                      where w.tenant_id = v_caller.tenant_id and w.id = v_ws and w.is_active) then
    perform app.jobs_fail('workspace_invalid', 'Choose one of the company''s workspaces.');
  end if;
  if (p ->> 'pin_code') is not null and nullif(btrim(p ->> 'pin_code'), '') !~ '^[0-9A-Za-z -]{3,10}$' then
    perform app.jobs_fail('pin_invalid', 'Enter a valid pin code.');
  end if;

  begin
    insert into public.leads (tenant_id, branch_id, owner_staff_id, mobile, name, area_text, pin_code,
                              interested_workspace_id, source, campaign_name, next_call_at, notes, customer_id,
                              created_by)
    values (v_caller.tenant_id, v_branch, v_owner, v_mobile, app.leads_text(p, 'name', 120),
            app.leads_text(p, 'area_text', 120), nullif(btrim(p ->> 'pin_code'), ''), v_ws, v_source,
            app.leads_text(p, 'campaign_name', 120), coalesce(app.leads_next_call(p), now()),
            app.leads_text(p, 'notes', 2000), (app.leads_customer_note(v_mobile) ->> 'customer_id')::uuid,
            v_caller.staff_id)
    returning * into v_lead;
  exception when unique_violation then
    perform app.jobs_fail('lead_exists', 'This mobile is already an open lead.');
  end;
  return jsonb_build_object('lead_id', v_lead.id);
end;
$function$;

CREATE OR REPLACE FUNCTION app.points_correct(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller record;
  v_key    uuid := app.money_key(p_args ->> 'request_key');
  v_cust   public.customers;
  v_points numeric;
  v_reason text := app.money_text(p_args ->> 'reason', 300);
  v_months smallint;
  v_branch uuid;
  v_date   date;
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.has_permission('loyalty.manage_settings'), false) then
    perform app.jobs_fail('not_allowed', 'You cannot correct points.', '42501');
  end if;
  -- Lock first, then the repeat check (review B1): a doubled correction waits and then repeats.
  perform app.points_lock(v_caller.tenant_id, nullif(p_args ->> 'customer_id', '')::uuid);
  if exists (select 1 from public.point_entries e where e.tenant_id = v_caller.tenant_id and e.request_key = v_key)
     or exists (select 1 from public.point_entries e where e.tenant_id = v_caller.tenant_id
                and e.request_key in (select md5(v_key::text || ':' || b.id::text)::uuid from public.point_entries b
                                      where b.tenant_id = v_caller.tenant_id and b.batch_id is null
                                        and b.customer_id = nullif(p_args ->> 'customer_id', '')::uuid)) then
    return jsonb_build_object('repeated', true);
  end if;
  select * into v_cust from public.customers c
  where c.tenant_id = v_caller.tenant_id and c.id = nullif(p_args ->> 'customer_id', '')::uuid and c.status = 'active';
  if v_cust.id is null then
    perform app.jobs_fail('not_found', 'Customer not found.', 'P0002');
  end if;
  if p_args ->> 'direction' is null or p_args ->> 'direction' not in ('plus', 'minus') then
    perform app.jobs_fail('value_invalid', 'Choose add or take away.', '22023');
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  v_points := app.money_amount(p_args ->> 'points');
  -- The branch of the record: the branch of the customer's latest job that the person can see,
  -- else the person's first visible branch (review N2).
  select j.branch_id into v_branch from public.jobs j
  where j.tenant_id = v_caller.tenant_id and j.customer_id = any (app.customer_family_ids(v_caller.tenant_id, v_cust.id))
    and j.branch_id = any (app.visible_branch_ids_for('loyalty'))
  order by j.created_at desc, j.id desc limit 1;
  if v_branch is null then
    select b into v_branch from unnest(app.visible_branch_ids_for('loyalty')) b order by b limit 1;
  end if;
  if v_branch is null then
    perform app.jobs_fail('not_allowed', 'You have no branch.', '42501');
  end if;
  if p_args ->> 'direction' = 'plus' then
    select s.expiry_months into v_months from public.loyalty_settings s where s.tenant_id = v_caller.tenant_id;
    v_date := app.money_open_date(v_caller.tenant_id, v_branch);
    insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, expires_on, reason,
                                      business_date, request_key, created_by)
    values (v_caller.tenant_id, v_branch, v_cust.id, 'correction_plus', v_points,
            case when v_months is not null then (v_date + make_interval(months => v_months))::date end,
            v_reason, v_date, v_key, v_caller.staff_id);
  else
    perform app.points_take(v_caller.tenant_id, v_cust.id, v_points, 'correction_minus', v_branch, null, null,
                            v_reason, v_key);
  end if;
  return jsonb_build_object('balance', app.points_balance(v_caller.tenant_id, v_cust.id));
end;
$function$;

CREATE OR REPLACE FUNCTION app.membership_sell(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller record;
  v_key    uuid := app.money_key(p_args ->> 'request_key');
  v_prev   public.customer_memberships;
  v_cust   public.customers;
  v_pkg    public.membership_packages;
  v_branch uuid := nullif(p_args ->> 'branch_id', '')::uuid;
  v_day    date;
  v_m      public.customer_memberships;
  v_line   jsonb;
  v_mode   public.payment_modes;
  v_amount numeric;
  v_total  numeric := 0;
  v_i      integer := 0;
  v_wallet public.wallets;
begin
  select * into v_caller from app.jobs_caller();
  if not coalesce(app.has_permission('loyalty.sell_membership'), false) then
    perform app.jobs_fail('not_allowed', 'You cannot sell memberships.', '42501');
  end if;
  -- One sale per request key, even when the same request arrives twice at once.
  perform pg_advisory_xact_lock(hashtextextended('membership-sale:' || v_caller.tenant_id::text || ':' || v_key::text, 0));
  select * into v_prev from public.customer_memberships m where m.tenant_id = v_caller.tenant_id and m.request_key = v_key;
  if v_prev.id is not null then
    if v_prev.created_by is distinct from v_caller.staff_id then
      perform app.jobs_fail('request_key_used', 'Refresh the page and try again.', '22023');
    end if;
    return jsonb_build_object('id', v_prev.id, 'repeated', true);
  end if;

  select * into v_cust from public.customers c
  where c.tenant_id = v_caller.tenant_id and c.id = nullif(p_args ->> 'customer_id', '')::uuid;
  if v_cust.id is null then
    perform app.jobs_fail('not_found', 'Customer not found.', 'P0002');
  end if;
  if v_cust.status <> 'active' then
    perform app.jobs_fail('customer_not_active', 'This customer record is not active.');
  end if;
  select * into v_pkg from public.membership_packages p
  where p.tenant_id = v_caller.tenant_id and p.id = nullif(p_args ->> 'package_id', '')::uuid for share;
  if v_pkg.id is null then
    perform app.jobs_fail('not_found', 'Package not found.', 'P0002');
  end if;
  if not v_pkg.is_active then
    perform app.jobs_fail('membership_package_off', 'This package is switched off.');
  end if;
  if v_branch is null or not app.can_see_branch_for(v_branch, 'loyalty') then
    perform app.jobs_fail('branch_invalid', 'Choose your branch.');
  end if;

  v_day := app.tenant_today(v_caller.tenant_id);
  perform set_config('app.membership_writer', 'on', true);
  insert into public.customer_memberships (tenant_id, branch_id, customer_id, package_id, visit_workspace_ids, visits,
                                           prepaid_amount, price_amount, starts_on, ends_on, request_key, created_by)
  values (v_caller.tenant_id, v_branch, v_cust.id, v_pkg.id, v_pkg.visit_workspace_ids, v_pkg.visits, v_pkg.prepaid_amount,
          v_pkg.price_amount, v_day, v_day + v_pkg.valid_days - 1, v_key, v_caller.staff_id)
  returning * into v_m;

  -- The payment lines: taken at the desk by the seller, in modes that are money now.
  if jsonb_typeof(p_args -> 'lines') is distinct from 'array' then
    perform app.jobs_fail('value_invalid', 'Give the payment lines.', '22023');
  end if;
  perform app.money_lock_branch(v_branch);
  for v_line in select x from jsonb_array_elements(p_args -> 'lines') x loop
    v_i := v_i + 1;
    v_amount := app.money_amount(v_line ->> 'amount');
    select * into v_mode from public.payment_modes m
    where m.tenant_id = v_caller.tenant_id and m.id = nullif(v_line ->> 'payment_mode_id', '')::uuid;
    if v_mode.id is null then
      perform app.jobs_fail('mode_invalid', 'Choose a payment mode.');
    end if;
    if v_mode.is_locked or not v_mode.is_active then
      perform app.jobs_fail('mode_inactive', 'This payment mode is switched off.');
    end if;
    insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                                 reference, collected_by_staff_id, is_desk_collection, customer_membership_id,
                                 business_date, request_key, created_by)
    values (v_caller.tenant_id, v_branch, null, null, 'membership_sale', v_mode.id, v_mode.is_cash_like, v_amount,
            app.money_text(v_line ->> 'reference', 80), v_caller.staff_id, true, v_m.id,
            app.money_open_date(v_caller.tenant_id, v_branch), md5(v_key::text || ':line:' || v_i)::uuid, v_caller.staff_id);
    v_total := v_total + v_amount;
  end loop;
  perform set_config('app.membership_writer', '', true);
  if v_total <> v_pkg.price_amount then
    perform app.jobs_fail('membership_lines_total', 'The payment lines must add up to the package price.');
  end if;

  if v_pkg.prepaid_amount is not null then
    v_wallet := app.pay_later_wallet(v_caller.tenant_id, v_cust.id, v_caller.staff_id);
    insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, bucket, entry_kind, amount,
                                       customer_membership_id, business_date, request_key, created_by)
    values (v_caller.tenant_id, v_branch, v_wallet.id, v_cust.id, 'prepaid', 'prepaid_credit', v_pkg.prepaid_amount, v_m.id,
            app.money_open_date(v_caller.tenant_id, v_branch), md5(v_key::text || ':credit')::uuid, v_caller.staff_id);
  end if;
  return jsonb_build_object('id', v_m.id, 'ends_on', v_m.ends_on);
end;
$function$;

CREATE OR REPLACE FUNCTION public.vouchers_for_job(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tenant uuid := app.current_tenant_id();
  v_job    public.jobs;
  v_use    public.voucher_uses;
  v_family uuid[];
  v_fees   record;
  v_points boolean;
begin
  select * into v_job from public.jobs j where j.tenant_id = v_tenant and j.id = p_job_id;
  if v_job.id is null or not (app.can_see_branch_for(v_job.branch_id, 'loyalty') or v_job.id = any (app.my_job_ids())) then
    return null;
  end if;
  v_family := app.customer_family_ids(v_tenant, v_job.customer_id);
  v_use := app.voucher_live_use(v_tenant, v_job.id);
  select * into v_fees from app.money_bill_totals(v_tenant, coalesce(v_job.trip_id, v_job.id));
  v_points := not coalesce((select s.is_voucher_with_points from public.loyalty_settings s where s.tenant_id = v_tenant), false)
              and app.points_paid_on_bill(v_tenant, coalesce(v_job.trip_id, v_job.id)) > 0;
  return jsonb_build_object(
    'is_open', v_job.completed_at is null and v_job.cancelled_at is null,
    'is_vip', app.customer_is_vip(v_tenant, v_job.customer_id),
    'delivery_fee', coalesce(v_fees.delivery_fee_amount, 0),
    'points_block', v_points,
    'use', case when v_use.id is null then null else (
      select jsonb_build_object('id', v_use.id, 'voucher_id', v.id, 'name', v.name, 'kind', v.kind,
                                'discount', v_use.discount_amount, 'created_at', v_use.created_at,
                                'by', (select sp.full_name from public.staff_profiles sp
                                       where sp.tenant_id = v_tenant and sp.id = v_use.created_by),
                                'is_coupon', v_use.voucher_code_id is not null,
                                'may_remove', app.voucher_may_apply(v) or coalesce(app.has_permission('loyalty.manage_vouchers'), false))
      from public.vouchers v where v.tenant_id = v_tenant and v.id = v_use.voucher_id) end,
    'has_code_vouchers', exists (
      select 1 from public.vouchers v
      where v.tenant_id = v_tenant and v.is_active and v.how_applied = 'code' and now() < v.valid_to
        and app.voucher_may_apply(v)),
    'vouchers', coalesce((
      select jsonb_agg(jsonb_build_object('id', v.id, 'name', v.name, 'kind', v.kind, 'value', v.value_amount,
                                          'max_discount', v.max_discount_amount, 'min_invoice', v.min_invoice_amount,
                                          'audience', v.audience, 'valid_to', v.valid_to,
                                          'is_flash', v.weekdays is not null or v.time_from is not null,
                                          'time_to', v.time_to,
                                          'budget_left', v.budget_amount - t.discount_amount,
                                          'is_automatic', v.how_applied = 'automatic')
                       order by (v.how_applied = 'automatic') desc, v.valid_to, v.name)
      from public.vouchers v
      cross join lateral app.voucher_totals(v.tenant_id, v.id, v_family) t
      where v.tenant_id = v_tenant and v.how_applied in ('staff_picks', 'automatic')
        and app.voucher_may_apply(v)
        and app.voucher_open_now(v) is null
        and app.voucher_fits_job(v, v_job) is null
        and (v.uses_limit is null or t.uses < v.uses_limit)
        and (v.per_customer_limit is null or t.customer_uses < v.per_customer_limit)
        -- A flat amount that no longer fits the budget is not offered (a percentage is checked on apply).
        and (v.budget_amount is null
             or t.discount_amount + case when v.kind = 'flat_off' then v.value_amount else 0.01 end <= v.budget_amount)),
      '[]'::jsonb));
end;
$function$;

CREATE OR REPLACE FUNCTION app.points_may_redeem(p_job jobs)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_scope text := app.permission_scope('loyalty.redeem_points');
begin
  return coalesce((v_scope = 'full' and app.can_see_branch_for(p_job.branch_id, 'loyalty'))
               or (v_scope = 'own' and p_job.id = any (app.my_job_ids())), false);
end;
$function$;

CREATE OR REPLACE FUNCTION app.points_is_manager(p_job jobs)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$#variable_conflict use_column
begin
  return (select q.v from (
select coalesce(app.is_owner(), false)
      or coalesce(app.has_permission('loyalty.approve_compensation') and app.can_see_branch_for(p_job.branch_id, 'loyalty'), false)
  ) as q(v) limit 1);
end;$function$;

CREATE OR REPLACE FUNCTION app.offers_may_decide(p_branch_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$#variable_conflict use_column
begin
  return (select q.v from (
select coalesce(app.has_permission('loyalty.approve_compensation') and app.can_see_branch_for(p_branch_id, 'loyalty'), false)
  ) as q(v) limit 1);
end;$function$;

CREATE OR REPLACE FUNCTION public.customer_memberships_read(p_customer_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tenant uuid := app.current_tenant_id();
  v_family uuid[];
  v_sell   boolean := coalesce(app.has_permission('loyalty.sell_membership'), false);
begin
  if v_tenant is null or not coalesce(app.can_read_loyalty(), false)
     or not exists (select 1 from public.customers c where c.tenant_id = v_tenant and c.id = p_customer_id) then
    return null;
  end if;
  v_family := app.customer_family_ids(v_tenant, p_customer_id);
  return jsonb_build_object(
    'prepaid_balance', coalesce((select sum(w.prepaid_balance_amount) from public.wallets w
                                 where w.tenant_id = v_tenant and w.customer_id = any (v_family)), 0),
    'memberships', coalesce((
      select jsonb_agg(app.membership_json(cm) order by cm.ends_on desc, cm.created_at desc)
      from public.customer_memberships cm where cm.tenant_id = v_tenant and cm.customer_id = any (v_family)), '[]'::jsonb),
    'may_sell', v_sell,
    'may_extend', coalesce(app.is_owner(), false),
    'may_share', true,
    'packages', case when v_sell then coalesce((
      select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'kind', p.kind, 'visits', p.visits,
                                          'prepaid_amount', p.prepaid_amount, 'price', p.price_amount,
                                          'valid_days', p.valid_days) order by p.name)
      from public.membership_packages p where p.tenant_id = v_tenant and p.is_active), '[]'::jsonb) else '[]'::jsonb end,
    'modes', case when v_sell then coalesce((
      select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name) order by m.sort_order, m.name)
      from public.payment_modes m
      where m.tenant_id = v_tenant and m.is_active and not m.is_locked
        and m.base_key is distinct from 'pay_later' and m.base_key is distinct from 'loyalty_points'
        and m.base_key is distinct from 'prepaid_balance'), '[]'::jsonb) else '[]'::jsonb end,
    'branches', case when v_sell then coalesce((
      select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by b.name)
      from public.branches b where b.tenant_id = v_tenant and b.id = any (app.visible_branch_ids_for('loyalty'))), '[]'::jsonb)
      else '[]'::jsonb end);
end;
$function$;

CREATE OR REPLACE FUNCTION app.pay_later_correct_settlement(p_args jsonb, p_orig payments, p_key uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_job       public.jobs;
  v_amount    numeric;
  v_left      numeric;
  v_reason    text := app.money_text(p_args ->> 'reason', 300);
  v_collector app.money_collector_t;
  v_mode      uuid;
  v_kind      text;
  v_wallet    public.wallets;
  v_id        uuid;
begin
  if not coalesce(app.has_permission('money.make_correction') and app.can_see_branch_for(p_orig.branch_id, 'money'), false) then
    perform app.jobs_fail('not_allowed', 'You cannot make money corrections.', '42501');
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  v_amount := app.money_amount(p_args ->> 'amount');
  select * into v_job from public.jobs j where j.tenant_id = p_orig.tenant_id and j.id = p_orig.job_id;
  v_collector := row(p_orig.collected_by_staff_id, p_orig.collected_by_external_driver_id,
                     p_orig.is_desk_collection)::app.money_collector_t;
  if p_args ->> 'direction' = 'minus' then
    v_kind := 'correction_minus';
    select p_orig.amount + coalesce(sum(case when c.kind = 'correction_plus' then c.amount else -c.amount end), 0)
      into v_left
    from public.payments c where c.tenant_id = p_orig.tenant_id and c.corrects_payment_id = p_orig.id;
    if v_amount > v_left then
      perform app.jobs_fail('correction_too_large', 'A correction cannot take back more than is left of this payment.');
    end if;
    v_mode := p_orig.payment_mode_id;
    if p_orig.collected_by_staff_id is not null and not p_orig.is_desk_collection then
      perform app.money_lock_holder(p_orig.collected_by_staff_id);
    end if;
    v_wallet := app.pay_later_wallet(v_job.tenant_id, v_job.customer_id, app.current_staff_id());
  elsif p_args ->> 'direction' = 'plus' then
    v_kind := 'correction_plus';
    v_mode := coalesce(nullif(p_args ->> 'payment_mode_id', '')::uuid, p_orig.payment_mode_id);
    if exists (select 1 from public.payment_modes m
               where m.tenant_id = p_orig.tenant_id and m.id = v_mode and m.base_key = 'pay_later') then
      perform app.jobs_fail('mode_invalid', 'A Pay Later settlement is paid in another mode.');
    end if;
    select * into v_wallet from public.wallets w
    where w.tenant_id = v_job.tenant_id and w.customer_id = v_job.customer_id
    for update;
    if v_wallet.id is null or v_wallet.pay_later_balance_amount < v_amount then
      perform app.jobs_fail('more_than_owed', 'This is more than the customer owes on Pay Later.');
    end if;
  else
    perform app.jobs_fail('value_invalid', 'Choose more or less.', '22023');
  end if;

  v_id := app.money_insert_payment_at(v_job, p_orig.branch_id, v_kind, v_mode, v_amount, null, v_collector, p_orig.id,
                                      v_reason, p_key);
  insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, entry_kind, amount, job_id, payment_id,
                                     corrects_entry_id, reason, business_date, request_key, created_by)
  values (v_job.tenant_id, p_orig.branch_id, v_wallet.id, v_wallet.customer_id,
          case when v_kind = 'correction_minus' then 'correction_plus' else 'correction_minus' end,
          v_amount, v_job.id, v_id,
          (select e.id from public.wallet_entries e where e.tenant_id = p_orig.tenant_id and e.payment_id = p_orig.id),
          v_reason, app.money_open_date(v_job.tenant_id, p_orig.branch_id), gen_random_uuid(), app.current_staff_id());
  return jsonb_build_object('id', v_id);
end;
$function$;

CREATE OR REPLACE FUNCTION app.points_give_back_action(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller record;
  v_key    uuid := app.money_key(p_args ->> 'request_key');
  v_prev   jsonb;
  v_pay    public.payments;
  v_job    public.jobs;
  v_points numeric;
  v_reason text := app.money_text(p_args ->> 'reason', 300);
  v_id     uuid;
begin
  select * into v_caller from app.jobs_caller();
  select p.* into v_pay from public.payments p
  join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
  where p.tenant_id = v_caller.tenant_id and p.id = nullif(p_args ->> 'payment_id', '')::uuid
    and p.kind = 'final' and m.base_key = 'loyalty_points';
  if v_pay.id is null then
    perform app.jobs_fail('not_found', 'Points payment not found.', 'P0002');
  end if;
  v_job := app.money_load_job(v_pay.job_id);
  if not coalesce(app.has_permission('money.make_correction') and app.can_see_branch_for(v_job.branch_id, 'money'), false) then
    perform app.jobs_fail('not_allowed', 'You cannot correct payments in this branch.', '42501');
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  v_points := app.money_amount(p_args ->> 'points');
  perform app.points_lock(v_job.tenant_id, v_job.customer_id);
  v_prev := app.money_repeat('payments', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  if v_points > app.points_line_left(v_pay) then
    perform app.jobs_fail('more_than_paid', 'This is more than is left of this points payment.');
  end if;
  v_id := app.points_give_back(v_pay, v_points, v_reason, v_key);
  return jsonb_build_object('id', v_id);
end;
$function$;

CREATE OR REPLACE FUNCTION public.pay_later_customer(p_customer_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tenant   uuid := app.current_tenant_id();
  v_me       uuid := app.current_staff_id();
  v_customer uuid;
  v_status   text;
  v_family   uuid[];
  v_wallet   public.wallets;
  v_settings public.tenant_settings;
  v_oldest   record;
  v_limit    numeric;
  v_branches uuid[];
begin
  if v_tenant is null or v_me is null or not coalesce(app.can_read_wallets(), false) then
    return null;
  end if;
  v_customer := app.pay_later_active_customer(v_tenant, p_customer_id);
  select c.status into v_status from public.customers c where c.tenant_id = v_tenant and c.id = v_customer;
  if v_status is null then
    return null;
  end if;
  v_family := app.customer_family_ids(v_tenant, v_customer);
  select * into v_wallet from public.wallets w where w.tenant_id = v_tenant and w.customer_id = v_customer;
  select * into v_settings from public.tenant_settings ts where ts.tenant_id = v_tenant;
  select * into v_oldest from app.pay_later_oldest_unpaid(v_tenant, v_customer);
  v_limit := coalesce(v_wallet.pay_later_limit_amount, v_settings.pay_later_default_limit_amount, 0);
  -- Branches where this person may take a settlement: "Record payments" in full, branches they see.
  v_branches := case when app.permission_scope('money.record_payment') = 'full'
                     then app.visible_branch_ids_for('money') else '{}'::uuid[] end;
  return jsonb_build_object(
    'customer_id', v_customer,
    'is_on', coalesce(v_settings.is_pay_later_on, false),
    'is_active_customer', v_status = 'active',
    'balance', coalesce(v_wallet.pay_later_balance_amount, 0),
    'own_limit', v_wallet.pay_later_limit_amount,
    'default_limit', coalesce(v_settings.pay_later_default_limit_amount, 0),
    'limit', v_limit,
    'available', greatest(v_limit - coalesce(v_wallet.pay_later_balance_amount, 0), 0),
    'oldest_unpaid_at', v_oldest.oldest_at,
    'last_reminder_at', v_wallet.last_reminder_at,
    'last_reminder_by', (select s.full_name from public.staff_profiles s
                         where s.tenant_id = v_tenant and s.id = v_wallet.last_reminder_by),
    'entries', coalesce((
      select jsonb_agg(x.e order by x.created_at desc, x.id desc)
      from (
        select e.created_at, e.id,
               jsonb_build_object('id', e.id, 'kind', e.entry_kind, 'amount', e.amount, 'signed_amount', e.signed_amount,
                                  'job_id', e.job_id, 'job_number', j.job_number, 'mode_name', m.name,
                                  'reason', e.reason, 'override_reason', e.override_reason, 'is_over_limit', e.is_over_limit,
                                  'payment_id', e.payment_id, 'branch_name', b.name, 'business_date', e.business_date,
                                  'created_at', e.created_at, 'created_by_name', s.full_name) as e
        from public.wallet_entries e
        left join public.jobs j on j.tenant_id = e.tenant_id and j.id = e.job_id
        left join public.payments p on p.tenant_id = e.tenant_id and p.id = e.payment_id
        left join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
        left join public.branches b on b.tenant_id = e.tenant_id and b.id = e.branch_id
        left join public.staff_profiles s on s.tenant_id = e.tenant_id and s.id = e.created_by
        where e.tenant_id = v_tenant and e.customer_id = any (v_family)
        order by e.created_at desc, e.id desc
        limit 200
      ) x), '[]'),
    'branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by b.name)
                          from public.branches b
                          where b.tenant_id = v_tenant and b.is_active and b.id = any (v_branches)), '[]'),
    'modes', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'is_cash_like', m.is_cash_like)
                                        order by m.sort_order, m.name)
                       from public.payment_modes m
                       where m.tenant_id = v_tenant and m.is_active and not m.is_locked
                         and m.base_key is distinct from 'pay_later'
                         and m.base_key is distinct from 'loyalty_points'), '[]'),
    -- Colleagues who may have collected it in the field, per branch (their cash in hand).
    'collectors', coalesce((select jsonb_agg(jsonb_build_object('staff_id', s.id, 'name', s.full_name,
                                                                'branch_id', sb.branch_id) order by s.full_name)
                            from public.staff_branches sb
                            join public.staff_profiles s on s.tenant_id = sb.tenant_id and s.id = sb.staff_id
                            where sb.tenant_id = v_tenant and sb.is_active and s.status = 'active'
                              and sb.branch_id = any (v_branches) and s.id <> v_me), '[]'),
    'can', jsonb_build_object(
      'set_limit', v_status = 'active' and coalesce(app.has_permission('money.set_pay_later_limits'), false),
      'settle', v_status = 'active' and cardinality(v_branches) > 0
                and coalesce(v_wallet.pay_later_balance_amount, 0) > 0 and v_oldest.job_id is not null,
      'write_off', v_status = 'active' and coalesce(app.is_owner(), false)
                   and coalesce(v_wallet.pay_later_balance_amount, 0) > 0,
      'remind', v_status = 'active' and coalesce(v_wallet.pay_later_balance_amount, 0) > 0
                and (select c.mobile from public.customers c where c.tenant_id = v_tenant and c.id = v_customer) is not null)
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.money_desk_statement(p_day date, p_staff_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tenant   uuid := app.current_tenant_id();
  v_me       uuid := app.current_staff_id();
  v_staff    uuid := coalesce(p_staff_id, app.current_staff_id());
  v_branches uuid[];
begin
  if v_tenant is null or p_day is null or (select app.session_is_ai_connector()) then
    return null;
  end if;
  if v_staff = v_me then
    if not (app.has_permission('money.receive_handover') or app.has_permission('money.view_all_cash')
            or exists (select 1 from public.branches b where b.tenant_id = v_tenant and b.in_charge_staff_id = v_me
                                                         and b.is_in_charge_cash_receiver)) then
      return null;
    end if;
    v_branches := null;  -- own statement: every branch
  else
    if not app.has_permission('money.view_all_cash') then
      return null;
    end if;
    v_branches := app.visible_branch_ids_for('money');
  end if;
  if not exists (select 1 from public.staff_profiles s where s.tenant_id = v_tenant and s.id = v_staff) then
    return null;
  end if;
  -- Another desk's statement: only someone who works (or worked) in a branch the caller can see
  -- (review of PR 15, N2).
  if v_branches is not null
     and not exists (select 1 from public.staff_branches sb where sb.tenant_id = v_tenant and sb.staff_id = v_staff
                                                             and sb.branch_id = any (v_branches)) then
    return null;
  end if;
  return jsonb_build_object(
    'staff_id', v_staff,
    'name', (select s.full_name from public.staff_profiles s where s.tenant_id = v_tenant and s.id = v_staff),
    'day', p_day,
    'received', coalesce((select jsonb_agg(jsonb_build_object('id', h.id, 'kind', h.kind, 'amount', h.amount,
                                                              'signed_amount', case when h.kind = 'reverse' then -h.amount else h.amount end,
                                                              'from_name', coalesce(f.full_name, d.name),
                                                              'is_driver_unverified', h.kind = 'external_driver'
                                                                or (h.kind = 'reverse' and h.from_external_driver_id is not null),
                                                              'branch_name', b.name, 'reason', h.reason, 'at', h.created_at)
                                           order by h.created_at)
                          from public.cash_handovers h
                          join public.branches b on b.tenant_id = h.tenant_id and b.id = h.branch_id
                          left join public.staff_profiles f on f.tenant_id = h.tenant_id and f.id = h.from_staff_id
                          left join public.external_drivers d on d.tenant_id = h.tenant_id and d.id = h.from_external_driver_id
                          where h.tenant_id = v_tenant and h.received_by_staff_id = v_staff and h.business_date = p_day
                            and (v_branches is null or h.branch_id = any (v_branches))), '[]'),
    'collected', coalesce((select jsonb_agg(jsonb_build_object('mode_id', x.payment_mode_id, 'mode_name', x.name,
                                                               'is_cash_like', x.is_cash_like, 'amount', x.total, 'count', x.n)
                                            order by x.name)
                           from (select p.payment_mode_id, m.name, m.is_cash_like, sum(p.signed_amount) as total, count(*) as n
                                 from public.payments p
                                 join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
                                 where p.tenant_id = v_tenant and p.collected_by_staff_id = v_staff and p.is_desk_collection
                                   and p.business_date = p_day and (v_branches is null or p.branch_id = any (v_branches))
                                 group by p.payment_mode_id, m.name, m.is_cash_like) x), '[]'),
    'staff_options', case when app.has_permission('money.view_all_cash') then coalesce((
      select jsonb_agg(jsonb_build_object('staff_id', s.id, 'name', s.full_name) order by s.full_name)
      from public.staff_profiles s
      where s.tenant_id = v_tenant and s.status = 'active'
        and (s.id = v_me or exists (select 1 from public.staff_branches sb
                                   where sb.tenant_id = v_tenant and sb.staff_id = s.id and sb.is_active
                                     and sb.branch_id = any (app.visible_branch_ids_for('money'))))
        and exists (select 1 from public.roles r
                    where r.tenant_id = s.tenant_id and r.id = s.role_id and r.is_active
                      and ((r.is_built_in and r.base_key = 'owner')
                           or exists (select 1 from public.role_permissions rp
                                      where rp.tenant_id = r.tenant_id and rp.role_id = r.id and rp.is_granted
                                        and rp.permission_key = 'money.receive_handover')))), '[]') end
  );
end;
$function$;

CREATE OR REPLACE FUNCTION app.money_can_receive(p_branch_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$#variable_conflict use_column
begin
  return (select q.v from (
select coalesce(app.has_permission('money.receive_handover') and app.can_see_branch_for(p_branch_id, 'money'), false)
      or exists (select 1 from public.branches b
                 where b.tenant_id = app.current_tenant_id() and b.id = p_branch_id and b.is_active
                   and b.in_charge_staff_id = app.current_staff_id() and b.is_in_charge_cash_receiver)
  ) as q(v) limit 1);
end;$function$;

CREATE OR REPLACE FUNCTION public.money_cash_overview(p_branch_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_tenant   uuid := app.current_tenant_id();
  v_branches uuid[];
begin
  if v_tenant is null or not app.has_permission('money.view_all_cash') then
    return null;
  end if;
  v_branches := app.visible_branch_ids_for('money');
  if p_branch_id is not null then
    if not p_branch_id = any (v_branches) then
      return null;
    end if;
    v_branches := array[p_branch_id];
  end if;
  return jsonb_build_object(
    'branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by b.name)
                          from public.branches b where b.tenant_id = v_tenant and b.id = any (app.visible_branch_ids_for('money'))), '[]'),
    'staff', coalesce((
      select jsonb_agg(jsonb_build_object('staff_id', x.staff_id, 'name', sp.full_name, 'branch_id', x.branch_id,
                                          'branch_name', b.name, 'cash_in_hand', c.cash_in_hand_amount,
                                          'overdue', c.overdue_amount, 'oldest_collected_at', c.oldest_collected_at)
                       order by c.overdue_amount desc, c.cash_in_hand_amount desc, sp.full_name)
      from (select p.collected_by_staff_id as staff_id, (array_agg(p.branch_id order by p.created_at desc))[1] as branch_id
            from public.payments p
            where p.tenant_id = v_tenant and p.branch_id = any (v_branches) and p.is_cash_like and not p.is_desk_collection
              and p.collected_by_staff_id is not null
            group by p.collected_by_staff_id) x
      join public.staff_profiles sp on sp.tenant_id = v_tenant and sp.id = x.staff_id
      join public.branches b on b.tenant_id = v_tenant and b.id = x.branch_id
      cross join lateral app.money_staff_cash(v_tenant, x.staff_id) c
      where c.cash_in_hand_amount <> 0), '[]'),
    'drivers', coalesce((
      select jsonb_agg(jsonb_build_object('driver_id', d.id, 'name', d.name, 'pending', x.pending,
                                          'is_over_limit', x.pending > app.money_driver_limit(v_tenant))
                       order by x.pending desc, d.name)
      from (select p.collected_by_external_driver_id as driver_id, app.money_driver_cash(v_tenant, p.collected_by_external_driver_id) as pending
            from public.payments p
            where p.tenant_id = v_tenant and p.branch_id = any (v_branches) and p.collected_by_external_driver_id is not null
            group by p.collected_by_external_driver_id) x
      join public.external_drivers d on d.tenant_id = v_tenant and d.id = x.driver_id
      where x.pending <> 0), '[]'),
    'waiting', coalesce((select jsonb_agg(jsonb_build_object('attempt_id', a.id, 'from_name', f.full_name, 'to_name', r.full_name,
                                                             'counted_amount', a.counted_amount, 'expires_at', a.expires_at))
                         from public.cash_handover_attempts a
                         join public.staff_profiles f on f.tenant_id = a.tenant_id and f.id = a.from_staff_id
                         join public.staff_profiles r on r.tenant_id = a.tenant_id and r.id = a.received_by_staff_id
                         where a.tenant_id = v_tenant and a.branch_id = any (v_branches) and a.status = 'waiting'
                           and a.expires_at > now()), '[]'),
    'handovers', coalesce((select jsonb_agg(x order by x ->> 'at' desc) from (
                             select jsonb_build_object('id', h.id, 'kind', h.kind, 'amount', h.amount,
                                                       'from_name', coalesce(f.full_name, d.name), 'to_name', r.full_name,
                                                       'branch_name', b.name, 'at', h.created_at,
                                                       'reversed', coalesce((select sum(rv.amount) from public.cash_handovers rv
                                                                             where rv.tenant_id = h.tenant_id and rv.reverses_handover_id = h.id), 0),
                                                       'reason', h.reason) as x
                             from public.cash_handovers h
                             join public.branches b on b.tenant_id = h.tenant_id and b.id = h.branch_id
                             join public.staff_profiles r on r.tenant_id = h.tenant_id and r.id = h.received_by_staff_id
                             left join public.staff_profiles f on f.tenant_id = h.tenant_id and f.id = h.from_staff_id
                             left join public.external_drivers d on d.tenant_id = h.tenant_id and d.id = h.from_external_driver_id
                             where h.tenant_id = v_tenant and h.branch_id = any (v_branches)
                             order by h.created_at desc limit 50) s), '[]'),
    'server_time', now()
  );
end;
$function$;

CREATE OR REPLACE FUNCTION app.money_can_close(p_branch_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$#variable_conflict use_column
begin
  return (select q.v from (
select coalesce(app.has_permission('money.close_day') and app.can_see_branch_for(p_branch_id, 'money'), false)
      or exists (select 1 from public.branches b
                 where b.tenant_id = app.current_tenant_id() and b.id = p_branch_id and b.is_active
                   and b.in_charge_staff_id = app.current_staff_id() and b.is_in_charge_day_closer)
  ) as q(v) limit 1);
end;$function$;

CREATE OR REPLACE FUNCTION app.money_may_record(p_job jobs)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_scope text := app.permission_scope('money.record_payment');
begin
  -- Never null: a missing permission gives a null scope, and "if not null" would let the caller through.
  return coalesce((v_scope = 'full' and app.can_see_branch_for(p_job.branch_id, 'money'))
               or (v_scope = 'own' and p_job.id = any (app.my_job_ids())), false);
end;
$function$;

CREATE OR REPLACE FUNCTION app.money_correct_payment(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller    record;
  v_key       uuid := app.money_key(p_args ->> 'request_key');
  v_orig      public.payments;
  v_job       public.jobs;
  v_amount    numeric;
  v_left      numeric;
  v_reason    text := app.money_text(p_args ->> 'reason', 300);
  v_collector app.money_collector_t;
  v_mode      uuid;
  v_kind      text;
  v_prev      jsonb;
  v_orig_pl   boolean;
  v_wallet    public.wallets;
  v_id        uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_prev := app.money_repeat('payments', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  select * into v_orig from public.payments p
  where p.tenant_id = v_caller.tenant_id and p.id = nullif(p_args ->> 'payment_id', '')::uuid;
  if v_orig.id is null then
    perform app.jobs_fail('not_found', 'Payment not found.', 'P0002');
  end if;
  if v_orig.kind in ('correction_plus', 'correction_minus') then
    perform app.jobs_fail('correct_original', 'Correct the original payment line.');
  end if;
  if v_orig.kind = 'pay_later_settlement' then
    return app.pay_later_correct_settlement(p_args, v_orig, v_key);
  end if;
  v_job := app.money_load_job(v_orig.job_id);
  if not coalesce(app.has_permission('money.make_correction') and app.can_see_branch_for(v_job.branch_id, 'money'), false) then
    perform app.jobs_fail('not_allowed', 'You cannot make money corrections.', '42501');
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  v_amount := app.money_amount(p_args ->> 'amount');
  v_orig_pl := exists (select 1 from public.payment_modes m
                       where m.tenant_id = v_orig.tenant_id and m.id = v_orig.payment_mode_id and m.base_key = 'pay_later');

  if p_args ->> 'direction' = 'minus' then
    v_kind := 'correction_minus';
    select v_orig.amount + coalesce(sum(case when c.kind = 'correction_plus' then c.amount else -c.amount end), 0)
      into v_left
    from public.payments c where c.tenant_id = v_orig.tenant_id and c.corrects_payment_id = v_orig.id;
    if v_amount > v_left then
      perform app.jobs_fail('correction_too_large', 'A correction cannot take back more than is left of this payment.');
    end if;
    v_mode := v_orig.payment_mode_id;
    v_collector := row(v_orig.collected_by_staff_id, v_orig.collected_by_external_driver_id,
                       v_orig.is_desk_collection)::app.money_collector_t;
    if v_orig.collected_by_staff_id is not null and not v_orig.is_desk_collection then
      perform app.money_lock_holder(v_orig.collected_by_staff_id);
    end if;
    if v_orig_pl then
      select * into v_wallet from public.wallets w
      where w.tenant_id = v_job.tenant_id and w.customer_id = v_job.customer_id
      for update;
      if v_wallet.id is null or v_wallet.pay_later_balance_amount < v_amount then
        perform app.jobs_fail('pay_later_already_paid',
                              'The customer has already paid off this Pay Later amount. Correct the settlement first.');
      end if;
    end if;
  elsif p_args ->> 'direction' = 'plus' then
    v_kind := 'correction_plus';
    v_mode := coalesce(nullif(p_args ->> 'payment_mode_id', '')::uuid, v_orig.payment_mode_id);
    if exists (select 1 from public.payment_modes m
               where m.tenant_id = v_orig.tenant_id and m.id = v_mode and m.base_key = 'pay_later') then
      perform app.jobs_fail('pay_later_final_only', 'Pay Later cannot be added by a correction. Choose the mode the customer paid in.');
    end if;
    if p_args ? 'collected_by_staff_id' or p_args ? 'collected_by_external_driver_id' then
      v_collector := app.money_collector(v_job, p_args);
    else
      v_collector := row(v_orig.collected_by_staff_id, v_orig.collected_by_external_driver_id,
                         v_orig.is_desk_collection)::app.money_collector_t;
    end if;
  else
    perform app.jobs_fail('value_invalid', 'Choose more or less.', '22023');
  end if;

  v_id := app.money_insert_payment(v_job, v_kind, v_mode, v_amount, null, v_collector, v_orig.id, v_reason, v_key);
  if v_kind = 'correction_minus' and v_orig_pl then
    insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, entry_kind, amount, job_id, payment_id,
                                       corrects_entry_id, reason, business_date, request_key, created_by)
    values (v_job.tenant_id, v_job.branch_id, v_wallet.id, v_wallet.customer_id, 'correction_minus', v_amount, v_job.id, v_id,
            (select e.id from public.wallet_entries e where e.tenant_id = v_orig.tenant_id and e.payment_id = v_orig.id),
            v_reason, app.money_open_date(v_job.tenant_id, v_job.branch_id), gen_random_uuid(), v_caller.staff_id);
  end if;
  return jsonb_build_object('id', v_id);
end;
$function$;

CREATE OR REPLACE FUNCTION app.offers_set_urgent_core(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller  record;
  v_key     uuid := app.money_key(p ->> 'request_key');
  v_urgent  boolean;
  v_reason  text := app.money_text(p ->> 'reason', 300);
  v_job     public.jobs;
  v_cur     public.urgent_surcharges;
  v_amount  numeric;
  v_jobkey  uuid;
  v_id      text;
  v_out     jsonb := '[]';
begin
  select * into v_caller from app.jobs_caller();
  if jsonb_typeof(p -> 'is_urgent') is distinct from 'boolean' then
    perform app.jobs_fail('value_invalid', 'Say whether the job is urgent.', '22023');
  end if;
  v_urgent := (p ->> 'is_urgent')::boolean;
  if p ? 'job_ids' then
    if jsonb_typeof(p -> 'job_ids') is distinct from 'array' or jsonb_array_length(p -> 'job_ids') not between 1 and 10 then
      perform app.jobs_fail('value_invalid', 'Give between one and ten jobs.', '22023');
    end if;
  elsif nullif(p ->> 'job_id', '') is null then
    perform app.jobs_fail('not_found', 'Job not found.', 'P0002');
  end if;

  for v_id in
    -- Sorted, so two calls with the same jobs lock them in the same order (no deadlock).
    select distinct x from jsonb_array_elements_text(case when p ? 'job_ids' then p -> 'job_ids' else jsonb_build_array(p ->> 'job_id') end) x
    order by x
  loop
    v_job := app.money_load_job(v_id::uuid);
    -- One key per job of the entry, so a repeat of the whole call is a repeat for each job.
    v_jobkey := case when p ? 'job_ids' then md5(v_key::text || ':' || v_job.id::text)::uuid else v_key end;
    if exists (select 1 from public.urgent_surcharges u where u.tenant_id = v_job.tenant_id and u.request_key = v_jobkey) then
      if (select u.created_by from public.urgent_surcharges u
          where u.tenant_id = v_job.tenant_id and u.request_key = v_jobkey) is distinct from v_caller.staff_id then
        perform app.jobs_fail('request_key_used', 'Refresh the page and try again.', '22023');
      end if;
      v_out := v_out || jsonb_build_object('job_id', v_job.id, 'is_urgent', v_job.is_urgent, 'repeated', true);
      continue;
    end if;
    if not app.offers_may_set_urgent(v_job) then
      perform app.jobs_fail('not_allowed', 'You cannot change whether this job is urgent.', '42501');
    end if;
    if v_job.completed_at is not null or v_job.cancelled_at is not null then
      perform app.jobs_fail('job_ended', 'This job is closed.');
    end if;
    select * into v_cur from public.urgent_surcharges u
    where u.tenant_id = v_job.tenant_id and u.job_id = v_job.id order by u.created_at desc, u.id desc limit 1;
    if coalesce(v_cur.is_urgent, false) = v_urgent then
      v_out := v_out || jsonb_build_object('job_id', v_job.id, 'is_urgent', v_urgent, 'changed', false);
      continue;
    end if;
    -- Taking a surcharge off a bill is a money change: it needs money rights on the job and a reason
    -- (DL-1424, review S1).
    if not v_urgent and coalesce(v_cur.amount, 0) > 0 then
      if not app.money_may_record(v_job) then
        perform app.jobs_fail('not_allowed', 'You cannot take the urgent surcharge off this job.', '42501');
      end if;
      if v_reason is null then
        perform app.jobs_fail('reason_required', 'Give the reason for taking off the urgent surcharge.');
      end if;
    end if;
    -- Once another job of the same bill (a trip) is Completed, changing the bill is a correction,
    -- as for the delivery fee (review S2, DL-1439).
    if exists (select 1 from public.jobs j where j.tenant_id = v_job.tenant_id
               and (j.id = app.money_bill_id(v_job) or j.trip_id = app.money_bill_id(v_job))
               and j.completed_at is not null) then
      if not (app.has_permission('money.make_correction') and app.can_see_branch_for(v_job.branch_id, 'money')) then
        perform app.jobs_fail('not_allowed', 'After Completed, only money corrections can change the bill.', '42501');
      end if;
      if v_reason is null then
        perform app.jobs_fail('reason_required', 'Give the reason.');
      end if;
    end if;
    select coalesce(s.urgent_surcharge_amount, 0) into v_amount from public.compensation_settings s
    where s.tenant_id = v_job.tenant_id and s.workspace_id = v_job.workspace_id;
    perform app.money_lock_branch(v_job.branch_id);
    -- clock_timestamp: two changes in one transaction still have an order (the newest row wins).
    insert into public.urgent_surcharges (tenant_id, branch_id, job_id, bill_id, is_urgent, amount, reason, business_date,
                                          request_key, created_at, created_by)
    values (v_job.tenant_id, v_job.branch_id, v_job.id, app.money_bill_id(v_job), v_urgent,
            case when v_urgent then coalesce(v_amount, 0) else 0 end, v_reason,
            app.money_open_date(v_job.tenant_id, v_job.branch_id), v_jobkey, clock_timestamp(), v_caller.staff_id);
    v_out := v_out || jsonb_build_object('job_id', v_job.id, 'is_urgent', v_urgent, 'changed', true,
                                         'amount', case when v_urgent then coalesce(v_amount, 0) else 0 end);
  end loop;
  return jsonb_build_object('jobs', v_out);
end;
$function$;

CREATE OR REPLACE FUNCTION app.money_record_payment(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller    record;
  v_key       uuid := app.money_key(p_args ->> 'request_key');
  v_job       public.jobs;
  v_kind      text := p_args ->> 'kind';
  v_amount    numeric;
  v_totals    record;
  v_collector app.money_collector_t;
  v_reason    text := app.money_text(p_args ->> 'reason', 300);
  v_reference text;
  v_prev      jsonb;
  v_only      boolean;
  v_mode      public.payment_modes;
  v_is_pl     boolean;
  v_wallet    public.wallets;
  v_limit     numeric;
  v_override  text;
  v_id        uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_prev := app.money_repeat('payments', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  if v_kind is null or v_kind not in ('advance', 'final', 'refund') then
    perform app.jobs_fail('value_invalid', 'Choose advance, final or refund.', '22023');
  end if;
  v_job := app.money_load_job(nullif(p_args ->> 'job_id', '')::uuid);
  if not app.money_may_record(v_job) then
    perform app.jobs_fail('not_allowed', 'You cannot record money on this job.', '42501');
  end if;
  v_amount := app.money_amount(p_args ->> 'amount');
  if p_args ->> 'reference' is not null and btrim(p_args ->> 'reference') <> '' then
    v_reference := app.money_text(p_args ->> 'reference', 80);
    if v_reference is null or v_reference ~ '[[:cntrl:]]' then
      perform app.jobs_fail('reference_invalid', 'The reference is too long.');
    end if;
  end if;
  select * into v_mode from public.payment_modes m
  where m.tenant_id = v_job.tenant_id and m.id = nullif(p_args ->> 'payment_mode_id', '')::uuid;
  v_is_pl := coalesce(v_mode.base_key = 'pay_later', false);
  -- Pay Later is a mode of the final payment only (section 7.2).
  if v_is_pl and v_kind <> 'final' then
    perform app.jobs_fail('pay_later_final_only', 'Pay Later is used only for the final payment.');
  end if;
  v_collector := app.money_collector(v_job, p_args);
  -- DL-1903: a workspace can take payment at the desk only. Then money held by someone on the job
  -- (field cash) or by an external driver is refused; the desk records it as its own.
  -- Loyalty points are not money anyone holds, so they stay allowed (review N2, DL-1909).
  if v_kind in ('advance', 'final') and (v_collector.driver_id is not null or not coalesce(v_collector.is_desk, false))
     and coalesce(v_mode.base_key, '') <> 'loyalty_points'
     and not app.workspace_field_payment_allowed(v_job.tenant_id, v_job.workspace_id) then
    perform app.jobs_fail('field_payment_off', 'In this workspace payment is taken at the desk, not by field staff.', '42501');
  end if;
  select * into v_totals from app.money_bill_totals(v_job.tenant_id, app.money_bill_id(v_job));

  if v_kind = 'advance' then
    if v_job.completed_at is not null or v_job.cancelled_at is not null then
      perform app.jobs_fail('job_ended', 'An advance is taken before the job is completed.');
    end if;
    if exists (select 1 from public.invoice_rows r where r.tenant_id = v_job.tenant_id
                                                    and r.bill_id = app.money_bill_id(v_job)) then
      if v_totals.balance_due_amount <= 0 then
        perform app.jobs_fail('nothing_due', 'Nothing is due on this bill.');
      end if;
      if v_amount > v_totals.balance_due_amount then
        perform app.jobs_fail('more_than_due', 'The amount is more than the balance due.');
      end if;
    end if;
    v_only := app.workspace_assigned_only(v_job.tenant_id, v_job.workspace_id);
    if coalesce(v_only, false) and app.money_job_has_field_person(v_job) and not app.is_assigned_to_job(v_job.id) then
      perform app.jobs_fail('assigned_only', 'Only the assigned field person can take money while someone is on the job.', '42501');
    end if;
  elsif v_kind = 'final' then
    if v_job.completed_at is not null or v_job.cancelled_at is not null then
      perform app.jobs_fail('job_ended', 'This job is closed. Use a correction.');
    end if;
    if v_job.is_pending_lead then
      perform app.jobs_fail('pending_lead', 'Confirm the lead first.');
    end if;
    if v_totals.balance_due_amount <= 0 then
      perform app.jobs_fail('nothing_due', 'Nothing is due on this bill.');
    end if;
    if v_amount > v_totals.balance_due_amount then
      perform app.jobs_fail('more_than_due', 'The amount is more than the balance due.');
    end if;
    v_only := app.workspace_assigned_only(v_job.tenant_id, v_job.workspace_id);
    if coalesce(v_only, false) and app.money_job_has_field_person(v_job) and not app.is_assigned_to_job(v_job.id) then
      perform app.jobs_fail('assigned_only', 'Only the assigned field person can take the final payment.', '42501');
    end if;
  else
    if v_reason is null then
      perform app.jobs_fail('reason_required', 'Give the reason for the refund.');
    end if;
    if v_amount > -v_totals.balance_due_amount then
      perform app.jobs_fail('more_than_paid', 'A refund cannot be more than was paid above the bill.');
    end if;
    if v_collector.staff_id is not null and not v_collector.is_desk then
      perform app.money_lock_holder(v_collector.staff_id);
    end if;
  end if;

  if v_is_pl then
    -- The customer's balance + this amount may not pass their limit, unless a manager (Owner or
    -- "Set Pay Later limits" in this branch) allows it with a reason, which is kept on the charge.
    if v_job.customer_id is null then
      perform app.jobs_fail('pay_later_no_customer', 'Pay Later needs a customer on the job.');
    end if;
    -- A walk-in whose number is still pending may later turn out to be another customer (review B1).
    if v_job.is_number_pending then
      perform app.jobs_fail('pay_later_number_pending', 'Add the customer''s mobile number before Pay Later.');
    end if;
    if not coalesce((select ts.is_pay_later_on from public.tenant_settings ts where ts.tenant_id = v_job.tenant_id), false) then
      perform app.jobs_fail('pay_later_off', 'Pay Later is switched off for this company.');
    end if;
    v_wallet := app.pay_later_wallet(v_job.tenant_id, v_job.customer_id, v_caller.staff_id);
    v_limit := app.pay_later_limit(v_wallet);
    if v_wallet.pay_later_balance_amount + v_amount > v_limit then
      v_override := app.money_text(p_args ->> 'pay_later_override_reason', 300);
      if v_override is null then
        perform app.jobs_fail('pay_later_over_limit', 'This takes the customer above their Pay Later limit.');
      end if;
      if not coalesce(app.has_permission('money.set_pay_later_limits') and app.can_see_branch_for(v_job.branch_id, 'money'), false) then
        perform app.jobs_fail('pay_later_override_not_allowed', 'Only a manager can allow Pay Later above the limit.', '42501');
      end if;
    end if;
  end if;

  v_id := app.money_insert_payment(v_job, v_kind, v_mode.id, v_amount, v_reference, v_collector,
                                   null, case when v_kind = 'refund' then v_reason end, v_key);

  if v_is_pl then
    insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, entry_kind, amount, job_id, payment_id,
                                       is_over_limit, override_reason, business_date, request_key, created_by)
    values (v_job.tenant_id, v_job.branch_id, v_wallet.id, v_wallet.customer_id, 'charge', v_amount, v_job.id, v_id,
            v_override is not null, v_override, app.money_open_date(v_job.tenant_id, v_job.branch_id), gen_random_uuid(),
            v_caller.staff_id);
  end if;
  return jsonb_build_object('id', v_id);
end;
$function$;

CREATE OR REPLACE FUNCTION public.money_job_panel(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_job     public.jobs;
  v_bill    uuid;
  v_totals  record;
  v_me      uuid := app.current_staff_id();
  v_only    boolean;
  v_manager boolean;
  v_pl      jsonb;
begin
  select * into v_job from public.jobs j where j.id = p_job_id and j.tenant_id = app.current_tenant_id();
  if v_job.id is null or not app.can_see_job(v_job.branch_id, v_job.id) then
    return null;
  end if;
  v_bill := app.money_bill_id(v_job);
  select * into v_totals from app.money_bill_totals(v_job.tenant_id, v_bill);
  v_only := app.workspace_assigned_only(v_job.tenant_id, v_job.workspace_id);
  v_only := coalesce(v_only, false);
  v_manager := coalesce(app.is_owner() or app.manages_branch(v_job.branch_id), false);
  -- Pay Later at the final payment (DL-701): what this job's customer owes, their limit and what
  -- is still available, so the screen can warn before the database refuses. Only when the company
  -- has Pay Later on and the job has a customer.
  select case when coalesce(ts.is_pay_later_on, false) and v_job.customer_id is not null then
           jsonb_build_object('balance', coalesce(w.pay_later_balance_amount, 0),
                              'limit', coalesce(w.pay_later_limit_amount, ts.pay_later_default_limit_amount),
                              'available', greatest(coalesce(w.pay_later_limit_amount, ts.pay_later_default_limit_amount)
                                                    - coalesce(w.pay_later_balance_amount, 0), 0),
                              'may_override', coalesce(app.has_permission('money.set_pay_later_limits')
                                                       and app.can_see_branch_for(v_job.branch_id, 'money'), false))
         end
    into v_pl
  from public.tenant_settings ts
  left join public.wallets w on w.tenant_id = ts.tenant_id and w.customer_id = v_job.customer_id
  where ts.tenant_id = v_job.tenant_id;
  return jsonb_build_object(
    'job_id', v_job.id,
    'bill_id', v_bill,
    'is_trip', v_job.trip_id is not null,
    'job_status', case when v_job.cancelled_at is not null then 'cancelled'
                       when v_job.completed_at is not null then 'completed'
                       when v_job.is_pending_lead then 'pending_lead' else 'open' end,
    'totals', jsonb_build_object('invoice', v_totals.invoice_amount, 'delivery_fee', v_totals.delivery_fee_amount,
                                 'grand_total', v_totals.grand_total_amount, 'paid', v_totals.paid_amount,
                                 'balance_due', v_totals.balance_due_amount),
    'jobs', coalesce((select jsonb_agg(jsonb_build_object('id', j.id, 'job_number', j.job_number, 'workspace_id', j.workspace_id,
                                                          'workspace_name', w.display_name,
                                                          'is_cancelled', j.cancelled_at is not null,
                                                          'is_completed', j.completed_at is not null)
                                       order by j.job_number)
                      from public.jobs j join public.workspaces w on w.tenant_id = j.tenant_id and w.id = j.workspace_id
                      where j.tenant_id = v_job.tenant_id and (j.id = v_bill or j.trip_id = v_bill)), '[]'),
    'invoice_rows', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'job_id', r.job_id, 'kind', r.row_kind,
                                                                  'invoice_number', r.invoice_number, 'amount', r.amount,
                                                                  'corrects_row_id', r.corrects_row_id, 'reason', r.reason,
                                                                  'created_at', r.created_at, 'created_by_name', s.full_name)
                                               order by r.created_at, r.id)
                              from public.invoice_rows r
                              left join public.staff_profiles s on s.tenant_id = r.tenant_id and s.id = r.created_by
                              where r.tenant_id = v_job.tenant_id and r.bill_id = v_bill), '[]'),
    'delivery_fee', (select jsonb_build_object('is_customer_paying', f.is_customer_paying, 'amount', f.amount,
                                               'created_at', f.created_at)
                     from public.delivery_fees f where f.tenant_id = v_job.tenant_id and f.bill_id = v_bill
                     order by f.created_at desc, f.id desc limit 1),
    'payments', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'job_id', p.job_id, 'kind', p.kind,
                                                              'mode_id', p.payment_mode_id, 'mode_name', m.name,
                                                              'is_cash_like', p.is_cash_like, 'amount', p.amount,
                                                              'signed_amount', p.signed_amount, 'reference', p.reference,
                                                              'collected_by_name', coalesce(cs.full_name, d.name),
                                                              'is_driver', p.collected_by_external_driver_id is not null,
                                                              'is_desk', p.is_desk_collection,
                                                              'corrects_payment_id', p.corrects_payment_id,
                                                              'reason', p.reason, 'business_date', p.business_date,
                                                              'created_at', p.created_at, 'created_by_name', cb.full_name)
                                           order by p.created_at, p.id)
                          from public.payments p
                          join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
                          left join public.staff_profiles cs on cs.tenant_id = p.tenant_id and cs.id = p.collected_by_staff_id
                          left join public.external_drivers d on d.tenant_id = p.tenant_id and d.id = p.collected_by_external_driver_id
                          left join public.staff_profiles cb on cb.tenant_id = p.tenant_id and cb.id = p.created_by
                          where p.tenant_id = v_job.tenant_id and p.bill_id = v_bill
                            and app.money_is_bill_payment(p)), '[]'),
    'modes', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'is_cash_like', m.is_cash_like,
                                                           'base_key', m.base_key) order by m.sort_order, m.name)
                       from public.payment_modes m
                       where m.tenant_id = v_job.tenant_id and m.is_active and not m.is_locked), '[]'),
    'collectors', coalesce((select jsonb_agg(jsonb_build_object('staff_id', s.id, 'name', s.full_name,
                                                                'is_me', s.id = v_me, 'on_job', true) order by s.full_name)
                            from public.staff_profiles s
                            where s.tenant_id = v_job.tenant_id and s.id = any (app.money_job_team(v_job))), '[]'),
    'external_driver', (select jsonb_build_object('id', d.id, 'name', d.name) from public.external_drivers d
                        where d.tenant_id = v_job.tenant_id and d.id = v_job.external_driver_id),
    'me', jsonb_build_object('staff_id', v_me, 'on_job', v_me = any (app.money_job_team(v_job))),
    -- For the branch manager's "Allow a driver above the cash limit" step (review of PR 15, S4):
    -- the company limit, the branch's external drivers with the cash they hold, and the overrides
    -- already recorded for this bill.
    'driver_limit', case when v_manager then jsonb_build_object(
      'limit', app.money_driver_limit(v_job.tenant_id),
      'drivers', coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name, 'pending', x.pending,
                                                               'is_over_limit', x.pending > app.money_driver_limit(v_job.tenant_id))
                                            order by d.name)
                           from public.external_drivers d
                           cross join lateral (select app.money_driver_cash(v_job.tenant_id, d.id) as pending) x
                           where d.tenant_id = v_job.tenant_id and d.is_active
                             and exists (select 1 from public.external_driver_branches eb
                                         where eb.tenant_id = d.tenant_id and eb.driver_id = d.id
                                           and eb.branch_id = v_job.branch_id)), '[]'),
      'overrides', coalesce((select jsonb_agg(jsonb_build_object('driver_name', d.name, 'reason', o.reason,
                                                                 'by', s.full_name, 'at', o.created_at)
                                              order by o.created_at)
                             from public.cash_limit_overrides o
                             join public.jobs oj on oj.tenant_id = o.tenant_id and oj.id = o.job_id
                             join public.external_drivers d on d.tenant_id = o.tenant_id and d.id = o.external_driver_id
                             left join public.staff_profiles s on s.tenant_id = o.tenant_id and s.id = o.created_by
                             where o.tenant_id = v_job.tenant_id and coalesce(oj.trip_id, oj.id) = v_bill), '[]'))
    end,
    'pay_later', v_pl,
    'can', jsonb_build_object(
      'record', app.money_may_record(v_job),
      'correct', app.has_permission('money.make_correction') and app.can_see_branch_for(v_job.branch_id, 'money'),
      'final', app.money_may_record(v_job)
               and not (v_only and app.money_job_has_field_person(v_job) and not app.is_assigned_to_job(v_job.id))
               -- DL-1903 (review N1): a desk-only workspace does not offer collecting to its field people.
               and not (app.field_on_team(v_job) and not app.workspace_field_payment_allowed(v_job.tenant_id, v_job.workspace_id)),
      -- DL-098: the same rule for an advance.
      'advance', app.money_may_record(v_job)
                 and not (v_only and app.money_job_has_field_person(v_job) and not app.is_assigned_to_job(v_job.id))
                 and not (app.field_on_team(v_job) and not app.workspace_field_payment_allowed(v_job.tenant_id, v_job.workspace_id)),
      'override_driver_limit', v_manager and v_job.completed_at is null and v_job.cancelled_at is null,
      'edit_number', case when v_job.completed_at is null then app.money_may_record(v_job) and v_job.cancelled_at is null
                          else app.jobs_can_edit(v_job) end)
  );
end;
$function$;

CREATE OR REPLACE FUNCTION app.money_correct_invoice_row(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller  record;
  v_key     uuid := app.money_key(p_args ->> 'request_key');
  v_row     public.invoice_rows;
  v_job     public.jobs;
  v_delta   numeric;
  v_net     numeric;
  v_reason  text := app.money_text(p_args ->> 'reason', 300);
  v_prev    jsonb;
  v_id      uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_prev := app.money_repeat('invoice_rows', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  select * into v_row from public.invoice_rows r
  where r.tenant_id = v_caller.tenant_id and r.id = nullif(p_args ->> 'row_id', '')::uuid;
  if v_row.id is null or v_row.row_kind <> 'invoice' then
    perform app.jobs_fail('not_found', 'Invoice row not found.', 'P0002');
  end if;
  v_job := app.money_load_job(v_row.job_id);
  if not coalesce(app.has_permission('money.make_correction') and app.can_see_branch_for(v_job.branch_id, 'money'), false) then
    perform app.jobs_fail('not_allowed', 'You cannot make money corrections.', '42501');
  end if;
  if v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;
  v_delta := app.money_amount(p_args ->> 'amount');
  if p_args ->> 'direction' = 'minus' then
    v_delta := -v_delta;
  elsif p_args ->> 'direction' is distinct from 'plus' then
    perform app.jobs_fail('value_invalid', 'Choose more or less.', '22023');
  end if;
  select v_row.amount + coalesce(sum(c.amount), 0) into v_net
  from public.invoice_rows c where c.tenant_id = v_row.tenant_id and c.corrects_row_id = v_row.id;
  if v_net + v_delta < 0 then
    perform app.jobs_fail('correction_too_large', 'An invoice row cannot go below zero.');
  end if;

  perform app.money_lock_branch(v_job.branch_id);
  insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount,
                                   corrects_row_id, reason, business_date, request_key, created_by)
  values (v_job.tenant_id, v_job.branch_id, v_job.id, v_row.bill_id, 'correction', null, v_delta, v_row.id, v_reason,
          app.money_open_date(v_job.tenant_id, v_job.branch_id), v_key, v_caller.staff_id)
  returning id into v_id;
  return jsonb_build_object('id', v_id);
end;
$function$;

CREATE OR REPLACE FUNCTION app.money_add_invoice_row(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller  record;
  v_key     uuid := app.money_key(p_args ->> 'request_key');
  v_job     public.jobs;
  v_number  text := app.money_text(p_args ->> 'invoice_number', 60);
  v_amount  numeric;
  v_reason  text := app.money_text(p_args ->> 'reason', 300);
  v_prev    jsonb;
  v_id      uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_prev := app.money_repeat('invoice_rows', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  v_job := app.money_load_job(nullif(p_args ->> 'job_id', '')::uuid);
  if not app.money_may_record(v_job) then
    perform app.jobs_fail('not_allowed', 'You cannot record money on this job.', '42501');
  end if;
  if v_job.cancelled_at is not null then
    perform app.jobs_fail('job_ended', 'This job is cancelled.');
  end if;
  -- After Completed, a new invoice row is a money correction (Phase 1 section 7.8).
  if v_job.completed_at is not null then
    if not coalesce(app.has_permission('money.make_correction') and app.can_see_branch_for(v_job.branch_id, 'money'), false) then
      perform app.jobs_fail('not_allowed', 'After Completed, only money corrections can change the bill.', '42501');
    end if;
    if v_reason is null then
      perform app.jobs_fail('reason_required', 'Give the reason.');
    end if;
  end if;
  if v_number is null or v_number ~ '[[:cntrl:]]' then
    perform app.jobs_fail('invoice_number_required', 'Type the invoice number.');
  end if;
  v_amount := app.money_amount(p_args ->> 'amount');

  perform app.money_lock_branch(v_job.branch_id);
  insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount, reason,
                                   business_date, request_key, created_by)
  values (v_job.tenant_id, v_job.branch_id, v_job.id, app.money_bill_id(v_job), 'invoice', v_number, v_amount, v_reason,
          app.money_open_date(v_job.tenant_id, v_job.branch_id), v_key, v_caller.staff_id)
  returning id into v_id;
  return jsonb_build_object('id', v_id);
end;
$function$;

CREATE OR REPLACE FUNCTION app.money_set_delivery_fee(p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caller   record;
  v_key      uuid := app.money_key(p_args ->> 'request_key');
  v_job      public.jobs;
  v_bill     uuid;
  v_paying   boolean := coalesce((p_args ->> 'is_customer_paying')::boolean, false);
  v_amount   numeric := 0;
  v_reason   text := app.money_text(p_args ->> 'reason', 300);
  v_current  public.delivery_fees;
  v_closed   boolean;
  v_prev     jsonb;
  v_id       uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_prev := app.money_repeat('delivery_fees', v_caller.tenant_id, v_key);
  if v_prev is not null then return v_prev; end if;
  v_job := app.money_load_job(nullif(p_args ->> 'job_id', '')::uuid);
  v_bill := app.money_bill_id(v_job);
  if not app.money_may_record(v_job) then
    perform app.jobs_fail('not_allowed', 'You cannot record money on this job.', '42501');
  end if;
  if v_job.cancelled_at is not null then
    perform app.jobs_fail('job_ended', 'This job is cancelled.');
  end if;
  if v_paying then
    v_amount := app.money_amount(p_args ->> 'amount');
  end if;
  select * into v_current from public.delivery_fees f
  where f.tenant_id = v_job.tenant_id and f.bill_id = v_bill order by f.created_at desc, f.id desc limit 1;
  if v_current.id is null and not v_paying then
    return jsonb_build_object('id', null);
  end if;
  if v_current.id is not null and v_current.is_customer_paying = v_paying and v_current.amount = v_amount then
    return jsonb_build_object('id', v_current.id);
  end if;
  -- Changing a fee that was set is a money change: it needs a reason. Once a job of the bill is
  -- Completed, it is a correction.
  if v_current.id is not null and v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason for changing the delivery fee.');
  end if;
  select exists (select 1 from public.jobs j where j.tenant_id = v_job.tenant_id and (j.id = v_bill or j.trip_id = v_bill)
                                               and j.completed_at is not null) into v_closed;
  if v_closed and not (app.has_permission('money.make_correction') and app.can_see_branch_for(v_job.branch_id, 'money')) then
    perform app.jobs_fail('not_allowed', 'After Completed, only money corrections can change the bill.', '42501');
  end if;
  if v_closed and v_reason is null then
    perform app.jobs_fail('reason_required', 'Give the reason.');
  end if;

  perform app.money_lock_branch(v_job.branch_id);
  insert into public.delivery_fees (tenant_id, branch_id, job_id, bill_id, is_customer_paying, amount, reason,
                                    business_date, request_key, created_by)
  values (v_job.tenant_id, v_job.branch_id, v_job.id, v_bill, v_paying, v_amount, v_reason,
          app.money_open_date(v_job.tenant_id, v_job.branch_id), v_key, v_caller.staff_id)
  returning id into v_id;
  return jsonb_build_object('id', v_id);
end;
$function$;

CREATE OR REPLACE FUNCTION app.earnings_may_settle(p_line incentive_lines)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
begin
  if coalesce(app.is_owner(), false) then
    return true;
  end if;
  return coalesce(app.has_permission('earnings.mark_settled'), false)
     and p_line.staff_id is distinct from app.current_staff_id()
     and coalesce(app.can_see_branch_for(p_line.branch_id, 'earnings'), false);
end;
$function$;

CREATE OR REPLACE FUNCTION app.referrals_may_approve(p_line promoter_pay_lines)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
begin
  if coalesce(app.is_owner(), false) then
    return true;
  end if;
  return coalesce(app.has_permission('earnings.approve'), false)
     and p_line.staff_id is distinct from app.current_staff_id()
     and (coalesce(app.can_see_branch_for(p_line.branch_id, 'earnings'), false)
          or exists (select 1 from public.staff_profiles sp
                     where sp.tenant_id = p_line.tenant_id and sp.id = p_line.staff_id
                       and sp.incentive_approver_staff_id = app.current_staff_id()));
end;
$function$;

CREATE OR REPLACE FUNCTION app.driver_pay_can_settle(p_branch_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$#variable_conflict use_column
begin
  return (select q.v from (
select coalesce(app.has_permission('earnings.settle_driver_payouts') and app.can_see_branch_for(p_branch_id, 'earnings'), false)
  ) as q(v) limit 1);
end;$function$;

CREATE OR REPLACE FUNCTION app.earnings_may_approve(p_line incentive_lines)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
begin
  if coalesce(app.is_owner(), false) then
    return true;
  end if;
  return coalesce(app.has_permission('earnings.approve'), false)
     and p_line.staff_id is distinct from app.current_staff_id()
     and (app.can_see_branch_for(p_line.branch_id, 'earnings')
          or exists (select 1 from public.staff_profiles sp
                     where sp.tenant_id = p_line.tenant_id and sp.id = p_line.staff_id
                       and sp.incentive_approver_staff_id = app.current_staff_id()));
end;
$function$;

CREATE OR REPLACE FUNCTION app.referrals_may_settle(p_line promoter_pay_lines)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
begin
  if coalesce(app.is_owner(), false) then
    return true;
  end if;
  return coalesce(app.has_permission('earnings.mark_settled'), false)
     and p_line.staff_id is distinct from app.current_staff_id()
     and coalesce(app.can_see_branch_for(p_line.branch_id, 'earnings'), false);
end;
$function$;

-- ---------------------------------------------------------------------------------------------
-- 5. Saving a person's exclusions.
--    p: { staff_id, exclusions: [{ branch_id, area }, ...] } = the full list of switched-off areas
--    at the locations the caller sees. Areas at locations the caller does not see stay as they are.
-- ---------------------------------------------------------------------------------------------
create or replace function app.admin_save_module_exclusions(p jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_staff   public.staff_profiles%rowtype;
  v_is_owner boolean := app.is_owner();
  v_visible uuid[] := app.visible_branch_ids();
  v_list    jsonb := coalesce(p -> 'exclusions', '[]'::jsonb);
  v_mine    uuid[];
begin
  if not (v_is_owner or app.has_permission('access.manage_staff')) then
    perform app.admin_fail('not_allowed', 'You may not change what people can do.', '42501');
  end if;
  select * into v_staff from public.staff_profiles
  where id = nullif(p ->> 'staff_id', '')::uuid and tenant_id = v_tenant for update;
  if not found then
    perform app.admin_fail('staff_invalid', 'That person does not exist.');
  end if;
  if v_staff.id = app.current_staff_id() and not v_is_owner then
    perform app.admin_fail('own_profile', 'You cannot change your own access.', '42501');
  end if;
  if not v_is_owner and not (app.can_see_staff(v_staff.id) and app.role_assignable_by_caller(v_staff.role_id)) then
    perform app.admin_fail('not_allowed', 'You may not change this person''s access.', '42501');
  end if;
  if jsonb_typeof(v_list) <> 'array' or jsonb_array_length(v_list) > 500 then
    perform app.admin_fail('value_invalid', 'Not valid.', '22023');
  end if;
  select coalesce(array_agg(sb.branch_id), '{}') into v_mine
  from public.staff_branches sb where sb.staff_id = v_staff.id and sb.is_active;
  if exists (
    select 1 from jsonb_array_elements(v_list) e
    where jsonb_typeof(e) <> 'object'
       or (e ->> 'area') is null
       or not ((e ->> 'area') in ('jobs', 'leads', 'field', 'money', 'loyalty', 'earnings', 'messages', 'insights'))
       or nullif(e ->> 'branch_id', '') is null
       or not ((e ->> 'branch_id')::uuid = any (v_mine))) then
    perform app.admin_fail('exclusion_invalid', 'Choose areas at this person''s own locations.', '22023');
  end if;
  if not v_is_owner and exists (
    select 1 from jsonb_array_elements(v_list) e where not ((e ->> 'branch_id')::uuid = any (v_visible))) then
    perform app.admin_fail('branch_invalid', 'You can only change locations you manage.', '42501');
  end if;

  insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area)
  select distinct v_tenant, v_staff.id, (e ->> 'branch_id')::uuid, e ->> 'area'
  from jsonb_array_elements(v_list) e
  on conflict (staff_id, branch_id, area) do update set is_active = true
    where public.staff_module_exclusions.is_active is distinct from true;
  update public.staff_module_exclusions x set is_active = false
  where x.staff_id = v_staff.id and x.is_active
    and (v_is_owner or x.branch_id = any (v_visible))
    and not exists (select 1 from jsonb_array_elements(v_list) e
                    where (e ->> 'branch_id')::uuid = x.branch_id and e ->> 'area' = x.area);
  return jsonb_build_object('staff_id', v_staff.id);
end;
$$;
revoke all on function app.admin_save_module_exclusions(jsonb) from public, anon, authenticated;

-- The door: everything as before, plus 'save_module_exclusions'. Any later redefinition of
-- public.admin_action must keep it (99_std61_location_exclusions fails otherwise).
CREATE OR REPLACE FUNCTION public.admin_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v     jsonb := coalesce(p_args, '{}'::jsonb);
  v_out jsonb;
  v_constraint text;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  if jsonb_typeof(v) <> 'object' then
    perform app.admin_fail('value_invalid', 'Not valid.', '22023');
  end if;
  case p_action
    when 'save_staff' then v_out := app.admin_save_staff(v);
    when 'copy_role' then v_out := app.admin_copy_role(v);
    when 'save_role' then v_out := app.admin_save_role(v);
    when 'save_branch' then v_out := app.admin_save_branch_std(v);
    when 'save_company_settings' then v_out := app.admin_save_company_settings(v);
    when 'save_branch_words' then v_out := app.admin_save_branch_words(v);
    when 'change_branch_code_format' then v_out := app.admin_change_branch_code_format(v);
    when 'save_branch_format' then v_out := app.admin_save_branch_format(v);
    when 'save_module_exclusions' then v_out := app.admin_save_module_exclusions(v);
    else perform app.admin_fail('value_invalid', 'Unknown action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  -- A malformed id, number, date or switch from the screen is a refusal, not a server error.
  when invalid_text_representation or numeric_value_out_of_range or invalid_datetime_format
       or datetime_field_overflow then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
  -- Two saves taking the same branch ID at once: the unique index answers.
  -- Only the branch ID index is answered this way; any other duplicate is raised as it was.
  when unique_violation then
    get stacked diagnostics v_constraint = constraint_name;
    if v_constraint = 'branches_tenant_code_key' then
      raise exception 'Another branch has that ID.' using errcode = '23505', hint = 'code_taken';
    end if;
    raise;
end;
$function$;

-- Support (read-only) twins for the new table's read rule.
select app.p4_mirror_support_reads();
