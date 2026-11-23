-- P1 money 3/5: row level security and rights. Tier C (tenant separation, permissions, money).
--
-- Reading:
--   bills (invoice rows, delivery fee, payments): people with "View queue" or "View all cash" in a
--   branch they can see, the people whose own job it is, and the person who collected a payment;
--   handovers and attempts: the two people involved, and Level 2 ("View all cash") in branches they
--   can see. A Level 1 desk user sees only their own desk statement (Phase 1 section 9.5);
--   day closes: people with a money permission in a branch they can see, and the branch in-charge;
--   driver limit overrides: as bills, plus "Dispatch jobs" in a branch they can see.
--   The super admin sees every tenant (accepted risk, separate policy path).
-- Each list below is worked out ONCE per query ("(select ...)"), never once per row (review of PR 9, B1).
--
-- Writing: nobody has a direct insert, update or delete right on any money table, not even the
-- server key. Every change goes through the reviewed functions behind the server-only door
-- public.money_action (migration 4/5), and the append-only triggers refuse every update and delete.

-- Branches whose bills the signed-in user may read: their visible branches when their role has
-- "View queue" or "View all cash", otherwise none.
create or replace function app.money_branch_ids() returns uuid[]
language sql stable security definer
set search_path = ''
as $$
  select case when app.has_permission('jobs.view_queue') or app.has_permission('money.view_all_cash')
              then app.visible_branch_ids() else '{}'::uuid[] end
$$;

-- Branches where the signed-in user is Level 2 ("View all cash and overdue").
create or replace function app.money_level2_branch_ids() returns uuid[]
language sql stable security definer
set search_path = ''
as $$
  select case when app.has_permission('money.view_all_cash') then app.visible_branch_ids() else '{}'::uuid[] end
$$;

-- Branches whose day closes the signed-in user may read: visible branches with any money
-- permission, plus the child branch they are in-charge of.
create or replace function app.money_close_branch_ids() returns uuid[]
language sql stable security definer
set search_path = ''
as $$
  select coalesce(array_agg(distinct x), '{}')
  from (
    select unnest(case when app.has_permission('money.close_day') or app.has_permission('money.view_all_cash')
                            or app.has_permission('money.receive_handover')
                       then app.visible_branch_ids() else '{}'::uuid[] end) as x
    union all
    select b.id from public.branches b
    where b.tenant_id = app.current_tenant_id() and b.in_charge_staff_id = app.current_staff_id()
  ) s
$$;

-- Branches where the signed-in user may dispatch.
create or replace function app.money_dispatch_branch_ids() returns uuid[]
language sql stable security definer
set search_path = ''
as $$
  select case when app.has_permission('jobs.dispatch') then app.visible_branch_ids() else '{}'::uuid[] end
$$;

revoke execute on function app.money_branch_ids(), app.money_level2_branch_ids(), app.money_close_branch_ids(),
  app.money_dispatch_branch_ids() from public, anon;
grant execute on function app.money_branch_ids(), app.money_level2_branch_ids(), app.money_close_branch_ids(),
  app.money_dispatch_branch_ids() to authenticated, service_role;

alter table public.invoice_rows           enable row level security;
alter table public.delivery_fees          enable row level security;
alter table public.payments               enable row level security;
alter table public.cash_handover_attempts enable row level security;
alter table public.cash_handovers         enable row level security;
alter table public.day_closes             enable row level security;
alter table public.cash_limit_overrides   enable row level security;

revoke all on public.invoice_rows, public.delivery_fees, public.payments, public.cash_handover_attempts,
  public.cash_handovers, public.day_closes, public.cash_limit_overrides
from anon, authenticated, service_role, public;

-- Read only, for signed-in users and the server. No one writes directly.
grant select on public.invoice_rows, public.delivery_fees, public.payments, public.cash_handover_attempts,
  public.cash_handovers, public.day_closes, public.cash_limit_overrides
to authenticated, service_role;

create policy invoice_rows_select on public.invoice_rows for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (branch_id = any ((select app.money_branch_ids())::uuid[])
               or job_id in (select unnest(app.my_job_ids()))))
         or (select app.is_super_admin()));

create policy delivery_fees_select on public.delivery_fees for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (branch_id = any ((select app.money_branch_ids())::uuid[])
               or job_id in (select unnest(app.my_job_ids()))
               or bill_id in (select unnest(app.my_job_ids()))))
         or (select app.is_super_admin()));

create policy payments_select on public.payments for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (branch_id = any ((select app.money_branch_ids())::uuid[])
               or job_id in (select unnest(app.my_job_ids()))
               or collected_by_staff_id = (select app.current_staff_id())))
         or (select app.is_super_admin()));

create policy cash_handover_attempts_select on public.cash_handover_attempts for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (from_staff_id = (select app.current_staff_id())
               or received_by_staff_id = (select app.current_staff_id())
               or branch_id = any ((select app.money_level2_branch_ids())::uuid[])))
         or (select app.is_super_admin()));

create policy cash_handovers_select on public.cash_handovers for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (from_staff_id = (select app.current_staff_id())
               or received_by_staff_id = (select app.current_staff_id())
               or branch_id = any ((select app.money_level2_branch_ids())::uuid[])))
         or (select app.is_super_admin()));

create policy day_closes_select on public.day_closes for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and branch_id = any ((select app.money_close_branch_ids())::uuid[]))
         or (select app.is_super_admin()));

create policy cash_limit_overrides_select on public.cash_limit_overrides for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (branch_id = any ((select app.money_branch_ids())::uuid[])
               or branch_id = any ((select app.money_dispatch_branch_ids())::uuid[])))
         or (select app.is_super_admin()));
