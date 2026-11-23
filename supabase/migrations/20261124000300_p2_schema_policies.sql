-- P2 schema 4/5: row level security and rights for the Phase 2 tables. Tier C (tenant separation,
-- permissions). Card TC-P2M1-02; decisions DL-201 to DL-204.
--
-- Writing: signed-in users and the server key have NO direct insert, update or delete right on
-- any Phase 2 table. Every change goes through the reviewed actions each step builds behind its
-- server-only door (the same design as jobs_action and money_action), which check the person's
-- permission and branch inside.
--
-- Reading: own tenant only (super admin sees every tenant, accepted risk). Each policy works out
-- the signed-in user's branch list ONCE per query ("(select ...)"), never once per row: no policy
-- calls a security definer function with a row's value.

-- Branches the signed-in user can see where their role has this permission, else none.
create or replace function app.branch_ids_with(p_key text) returns uuid[]
language sql stable security definer
set search_path = ''
as $$
  select case when app.has_permission(p_key) then app.visible_branch_ids() else '{}'::uuid[] end
$$;

comment on function app.branch_ids_with(text) is
  'Visible branch ids of the signed-in user when their role has this permission, otherwise none. Use once per query.';

-- Role of the signed-in user (for reports shared with roles).
create or replace function app.current_role_id() returns uuid
language sql stable security definer
set search_path = ''
as $$
  select sp.role_id from public.staff_profiles sp
  where sp.user_id = (select auth.uid()) and sp.status = 'active'
$$;

-- Who reads wallets (Pay Later balance and limit): people who see every customer in full (the desk,
-- on Customer 360 and at final payment) and Level 2 cash users. Field staff with "own customers"
-- only do not read wallets directly; the payment action checks the limit for them.
create or replace function app.can_read_wallets() returns boolean
language sql stable security definer
set search_path = ''
as $$
  select app.permission_scope('customers.view') = 'full'
      or app.has_permission('money.view_all_cash')
      or app.has_permission('money.set_pay_later_limits')
$$;

-- Who reads payment profiles: those who manage them or approve and settle driver pay.
create or replace function app.can_read_payment_profiles() returns boolean
language sql stable security definer
set search_path = ''
as $$
  select app.has_permission('earnings.manage_payment_profiles') or app.has_permission('earnings.settle_driver_payouts')
$$;

revoke execute on function app.branch_ids_with(text), app.current_role_id(), app.can_read_wallets(),
  app.can_read_payment_profiles() from public, anon;
grant execute on function app.branch_ids_with(text), app.current_role_id(), app.can_read_wallets(),
  app.can_read_payment_profiles() to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Row level security on, every right taken away, then read-only for signed-in users.
-- ---------------------------------------------------------------------------

do $$
declare
  t text;
begin
  foreach t in array array[
    'branch_hours', 'branch_holidays', 'leads', 'follow_up_items', 'lead_calls', 'recurring_plans',
    'recurring_plan_changes', 'recurring_plan_calls', 'next_step_rules', 'next_step_answers', 'wallets',
    'wallet_entries', 'payment_profiles', 'payment_profile_rules', 'driver_profile_assignments', 'driver_payouts',
    'scorecard_settings', 'delay_alert_settings', 'saved_reports', 'reconciliation_uploads', 'reconciliation_rows',
    'export_jobs']
  loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated, service_role', t);
    execute format('grant select on public.%I to authenticated, service_role', t);
  end loop;
end;
$$;

-- ---------------------------------------------------------------------------
-- Branch hours and holidays: everyone working in a branch reads its hours (first entry warns on a
-- closed day).
-- ---------------------------------------------------------------------------

create policy branch_hours_select on public.branch_hours for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and branch_id = any ((select app.visible_branch_ids())::uuid[]))
         or (select app.is_super_admin()));

create policy branch_holidays_select on public.branch_holidays for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and branch_id = any ((select app.visible_branch_ids())::uuid[]))
         or (select app.is_super_admin()));

-- ---------------------------------------------------------------------------
-- Leads (section 4.3: "Staff see only their own leads; BM and OW see all of their branches").
-- "All of their branches" is the "Import and assign leads" permission in a branch they can see.
-- ---------------------------------------------------------------------------

create policy leads_select on public.leads for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (owner_staff_id = (select app.current_staff_id())
               or branch_id = any ((select app.branch_ids_with('leads.import_assign'))::uuid[])))
         or (select app.is_super_admin()));

-- Follow-up items: the person it is assigned to, and the desk of the branch (Follow-up list: RC,
-- BM, OW and lead owners).
create policy follow_up_items_select on public.follow_up_items for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (assigned_staff_id = (select app.current_staff_id())
               or branch_id = any ((select app.branch_ids_with('jobs.view_queue'))::uuid[])
               or branch_id = any ((select app.branch_ids_with('leads.import_assign'))::uuid[])))
         or (select app.is_super_admin()));

-- Calls: as the lead or follow-up item they belong to (the subqueries run under those tables' own
-- rules), plus the person who made the call.
create policy lead_calls_select on public.lead_calls for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (created_by = (select app.current_staff_id())
               or lead_id in (select l.id from public.leads l)
               or follow_up_item_id in (select f.id from public.follow_up_items f)))
         or (select app.is_super_admin()));

-- ---------------------------------------------------------------------------
-- Recurring plans: people who make plans or see the job queue in the plan's branch, and the
-- plan's signer.
-- ---------------------------------------------------------------------------

create policy recurring_plans_select on public.recurring_plans for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (signed_by_staff_id = (select app.current_staff_id())
               or branch_id = any ((select app.branch_ids_with('jobs.manage_recurring'))::uuid[])
               or branch_id = any ((select app.branch_ids_with('jobs.view_queue'))::uuid[])))
         or (select app.is_super_admin()));

create policy recurring_plan_changes_select on public.recurring_plan_changes for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and plan_id in (select p.id from public.recurring_plans p))
         or (select app.is_super_admin()));

create policy recurring_plan_calls_select on public.recurring_plan_calls for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (created_by = (select app.current_staff_id()) or plan_id in (select p.id from public.recurring_plans p)))
         or (select app.is_super_admin()));

-- ---------------------------------------------------------------------------
-- Next-step panel: every staff member reads the rules (the panel shows to them); answers are read
-- by the desk of the branch and by the person who answered.
-- ---------------------------------------------------------------------------

create policy next_step_rules_select on public.next_step_rules for select to authenticated
  using (tenant_id = (select app.current_tenant_id()) or (select app.is_super_admin()));

create policy next_step_answers_select on public.next_step_answers for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (created_by = (select app.current_staff_id())
               or branch_id = any ((select app.branch_ids_with('jobs.view_queue'))::uuid[])))
         or (select app.is_super_admin()));

-- ---------------------------------------------------------------------------
-- Wallets and their entries (a customer belongs to the whole company, so wallets are company-wide).
-- ---------------------------------------------------------------------------

create policy wallets_select on public.wallets for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.can_read_wallets()))
         or (select app.is_super_admin()));

create policy wallet_entries_select on public.wallet_entries for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.can_read_wallets()))
         or (select app.is_super_admin()));

-- ---------------------------------------------------------------------------
-- Payment profiles and driver pay. A driver reads their own assignment and their own payout lines;
-- payout settlers (OW, BM, CA, section 8.1) read the lines of their branches; the desk that
-- dispatches reads only EXTERNAL drivers' lines of its branches (it sees the external driver's
-- calculated pay at dispatch, section 8.3), never a staff driver's pay.
-- ---------------------------------------------------------------------------

create policy payment_profiles_select on public.payment_profiles for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.can_read_payment_profiles()))
         or (select app.is_super_admin()));

create policy payment_profile_rules_select on public.payment_profile_rules for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.can_read_payment_profiles()))
         or (select app.is_super_admin()));

create policy driver_profile_assignments_select on public.driver_profile_assignments for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (staff_id = (select app.current_staff_id()) or (select app.can_read_payment_profiles())))
         or (select app.is_super_admin()));

create policy driver_payouts_select on public.driver_payouts for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (staff_id = (select app.current_staff_id())
               or branch_id = any ((select app.branch_ids_with('earnings.settle_driver_payouts'))::uuid[])
               or (external_driver_id is not null
                   and branch_id = any ((select app.branch_ids_with('jobs.dispatch'))::uuid[]))))
         or (select app.is_super_admin()));

-- ---------------------------------------------------------------------------
-- Scorecard and delay alert settings: every staff member of the company reads them.
-- ---------------------------------------------------------------------------

create policy scorecard_settings_select on public.scorecard_settings for select to authenticated
  using (tenant_id = (select app.current_tenant_id()) or (select app.is_super_admin()));

create policy delay_alert_settings_select on public.delay_alert_settings for select to authenticated
  using (tenant_id = (select app.current_tenant_id()) or (select app.is_super_admin()));

-- ---------------------------------------------------------------------------
-- Insights. Saved reports: their owner, and roles they are shared with when that role may view
-- reports. Reconciliation: the person who uploaded, and reconciliation users of the branch (a
-- company-wide run only for those who see all branches). Downloads: only the person who asked.
-- ---------------------------------------------------------------------------

create policy saved_reports_select on public.saved_reports for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (owner_staff_id = (select app.current_staff_id())
               or ((select app.has_permission('insights.view_reports') or app.has_permission('insights.view_money_reports'))
                   and shared_role_ids @> array[(select app.current_role_id())])))
         or (select app.is_super_admin()));

create policy reconciliation_uploads_select on public.reconciliation_uploads for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (created_by = (select app.current_staff_id())
               or branch_id = any ((select app.branch_ids_with('insights.reconciliation_upload'))::uuid[])
               or (branch_id is null and (select app.has_permission('insights.reconciliation_upload')
                                                  and app.has_permission('access.all_branches')))))
         or (select app.is_super_admin()));

create policy reconciliation_rows_select on public.reconciliation_rows for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and upload_id in (select u.id from public.reconciliation_uploads u))
         or (select app.is_super_admin()));

create policy export_jobs_select on public.export_jobs for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and created_by = (select app.current_staff_id()))
         or (select app.is_super_admin()));
