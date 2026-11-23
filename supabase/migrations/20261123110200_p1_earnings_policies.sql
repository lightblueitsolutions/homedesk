-- P1 earnings 3/5: row level security and rights. Tier C (tenant separation, permissions, money).
--
-- Reading (Phase 1 section 10.1):
--   rules and tiers: people with "Manage incentive rules" (the Owner by default);
--   lines: the person who earned them ("View own incentives"); people with "Approve incentives" or
--   "Mark incentives settled" in branches they can see; and the person chosen as someone's
--   incentive approver, for that someone's lines;
--   job shares: people who can see the job, and the people with the lines rights above.
--   The super admin sees every tenant (accepted risk, separate policy path).
-- Each list below is worked out ONCE per query ("(select ...)"), never once per row (review of PR 9, B1).
--
-- Writing: nobody has a direct insert, update or delete right on any earnings table, not even the
-- server key. Rules and shares change only through the reviewed functions behind the server-only
-- door public.earnings_action (migration 4/5); lines are made only by the calculation (2/5).

-- Branches whose incentive lines the signed-in user may read as an approver or settler.
create or replace function app.earnings_branch_ids() returns uuid[]
language sql stable security definer
set search_path = ''
as $$
  select case when coalesce(app.has_permission('earnings.approve'), false)
                   or coalesce(app.has_permission('earnings.mark_settled'), false)
              then app.visible_branch_ids() else '{}'::uuid[] end
$$;

-- Staff whose incentive approver is the signed-in user (and who still has "Approve incentives").
create or replace function app.earnings_approvee_ids() returns uuid[]
language sql stable security definer
set search_path = ''
as $$
  select case when coalesce(app.has_permission('earnings.approve'), false)
              then coalesce((select array_agg(sp.id) from public.staff_profiles sp
                             where sp.tenant_id = app.current_tenant_id()
                               and sp.incentive_approver_staff_id = app.current_staff_id()), '{}'::uuid[])
              else '{}'::uuid[] end
$$;

-- May the signed-in user read the rules?
create or replace function app.earnings_can_manage_rules() returns boolean
language sql stable security definer
set search_path = ''
as $$ select coalesce(app.has_permission('earnings.manage_rules'), false) $$;

-- May the signed-in user see their own incentives ("View own incentives")?
create or replace function app.earnings_can_view_own() returns boolean
language sql stable security definer
set search_path = ''
as $$ select coalesce(app.has_permission('earnings.view_own'), false) $$;

revoke execute on function app.earnings_branch_ids(), app.earnings_approvee_ids(), app.earnings_can_manage_rules(),
  app.earnings_can_view_own()
from public, anon;
grant execute on function app.earnings_branch_ids(), app.earnings_approvee_ids(), app.earnings_can_manage_rules(),
  app.earnings_can_view_own()
to authenticated, service_role;

alter table public.incentive_rules       enable row level security;
alter table public.incentive_rule_tiers  enable row level security;
alter table public.incentive_job_shares  enable row level security;
alter table public.incentive_lines       enable row level security;

revoke all on public.incentive_rules, public.incentive_rule_tiers, public.incentive_job_shares, public.incentive_lines
from anon, authenticated, service_role, public;

-- Read only, for signed-in users and the server. No one writes directly.
grant select on public.incentive_rules, public.incentive_rule_tiers, public.incentive_job_shares, public.incentive_lines
to authenticated, service_role;

create policy incentive_rules_select on public.incentive_rules for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.earnings_can_manage_rules()))
         or (select app.is_super_admin()));

create policy incentive_rule_tiers_select on public.incentive_rule_tiers for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.earnings_can_manage_rules()))
         or (select app.is_super_admin()));

create policy incentive_job_shares_select on public.incentive_job_shares for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (job_id in (select j.id from public.jobs j
                          where j.tenant_id = (select app.current_tenant_id())
                            and (j.branch_id = any ((select app.queue_branch_ids())::uuid[])
                                 or j.branch_id = any ((select app.earnings_branch_ids())::uuid[])))
               or job_id in (select unnest(app.my_job_ids()))))
         or (select app.is_super_admin()));

create policy incentive_lines_select on public.incentive_lines for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and ((staff_id = (select app.current_staff_id()) and (select app.earnings_can_view_own()))
               or branch_id = any ((select app.earnings_branch_ids())::uuid[])
               or staff_id = any ((select app.earnings_approvee_ids())::uuid[])))
         or (select app.is_super_admin()));
