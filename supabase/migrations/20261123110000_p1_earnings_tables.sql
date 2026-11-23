-- P1 earnings 1/5: tables for incentive rules and incentive lines (Phase 1 section 10, step 9).
-- Tier C (schema, money). See docs/tier-c/p1-m4-earnings.md (cards TC-P1M4-08 to TC-P1M4-12) and
-- DL-110 to DL-119.
--
-- HomeDesk WORKS OUT and RECORDS staff incentives; it never pays them. "Settled" means the company
-- paid the person outside HomeDesk and someone with "Mark incentives settled" said so.
--
-- Owned by the earnings module: incentive_rules, incentive_rule_tiers, incentive_lines,
-- incentive_job_shares.
--
-- Rules carried by the structure:
--   rules store workspace, branch and role ids, never names, so renaming a workspace never breaks a
--   rule (Phase 1 section 5.1, Playbook 11.2 item 10);
--   once a rule has made a line its money terms are fixed (DL-111): only its name, its Active
--   switch and its end date can change; to pay differently, pause it and make a new rule;
--   an incentive line's amount, person, job and rule never change. Its status only moves forward
--   (Pending approval -> Approved or Rejected; Approved -> Settled, or Rejected when the system
--   recalculates it before it is settled). A settled or rejected line never changes again, and no
--   line is ever deleted, for anyone (the database owner and the server key included). A change
--   after payment is a correction line (+ or -) of its own (Phase 1 section 10.3 item 7);
--   amounts are numeric(14,2);
--   users have no direct write right on any of these tables: every change goes through the reviewed
--   functions behind the server-only door public.earnings_action (migration 4/5), and lines are made
--   only by the calculation (migration 2/5).

-- ---------------------------------------------------------------------------
-- incentive_rules (Phase 1 section 10.2)
-- ---------------------------------------------------------------------------

create table public.incentive_rules (
  id                uuid primary key default gen_random_uuid(),
  tenant_id         uuid not null references public.tenants (id) on delete restrict,
  rule_name         text not null check (char_length(btrim(rule_name)) between 2 and 80 and btrim(rule_name) = rule_name),
  -- Applies to branches: all (the default, and any branch added later), or the listed ones.
  is_all_branches   boolean not null default true,
  branch_ids        uuid[] not null default '{}',
  -- Applies to workspaces (department = workspace, document 99 item 3): at least one.
  workspace_ids     uuid[] not null,
  who_earns         text not null default 'job_team' check (who_earns in ('job_team', 'first_entry')),
  -- Roles that can earn: all (the default, and any role added later), or the listed ones.
  is_all_roles      boolean not null default true,
  role_ids          uuid[] not null default '{}',
  basis             text not null default 'flat_per_job' check (basis in ('percent_of_sales', 'flat_per_job', 'tiered')),
  percent           numeric(5, 2) check (percent > 0 and percent <= 100),
  flat_amount       numeric(14, 2) check (flat_amount > 0),
  tier_measure      text check (tier_measure in ('jobs_this_month', 'sales_this_month')),
  active_from       date not null,
  active_to         date,
  is_active         boolean not null default true,
  -- Set when the rule makes its first line: from then on its money terms are fixed (DL-111).
  first_used_at     timestamptz,
  created_at        timestamptz not null default now(),
  created_by        uuid,
  updated_at        timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (cardinality(workspace_ids) between 1 and 10),
  check (is_all_branches = (cardinality(branch_ids) = 0)),
  check (is_all_roles = (cardinality(role_ids) = 0)),
  check (cardinality(branch_ids) <= 200 and cardinality(role_ids) <= 100),
  check (active_to is null or active_to >= active_from),
  check (
    (basis = 'percent_of_sales' and percent is not null and flat_amount is null and tier_measure is null)
    or (basis = 'flat_per_job' and flat_amount is not null and percent is null and tier_measure is null)
    or (basis = 'tiered' and tier_measure is not null and percent is null and flat_amount is null)
  )
);

create unique index incentive_rules_tenant_name_key on public.incentive_rules (tenant_id, lower(rule_name));
create index incentive_rules_active_idx on public.incentive_rules (tenant_id, is_active, active_from);
create index incentive_rules_created_by_idx on public.incentive_rules (tenant_id, created_by);
create index incentive_rules_workspaces_idx on public.incentive_rules using gin (workspace_ids);

comment on table public.incentive_rules is
  'Incentive rules (Phase 1 section 10.2). Stores ids, never names. Money terms fixed once a line exists (DL-111).';

-- ---------------------------------------------------------------------------
-- incentive_rule_tiers: the tier table of a tiered rule (from, to, amount or %).
-- From and to are inclusive; an empty "to" means "and above". Tiers of a rule never overlap.
-- ---------------------------------------------------------------------------

create table public.incentive_rule_tiers (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references public.tenants (id) on delete restrict,
  rule_id       uuid not null,
  from_value    numeric(14, 2) not null check (from_value >= 0),
  to_value      numeric(14, 2),
  tier_amount   numeric(14, 2) check (tier_amount >= 0),
  tier_percent  numeric(5, 2) check (tier_percent >= 0 and tier_percent <= 100),
  sort_order    integer not null check (sort_order between 1 and 20),
  created_at    timestamptz not null default now(),
  created_by    uuid,
  updated_at    timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, rule_id, sort_order),
  foreign key (tenant_id, rule_id) references public.incentive_rules (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check (to_value is null or to_value >= from_value),
  check ((tier_amount is null) <> (tier_percent is null))
);

create index incentive_rule_tiers_rule_idx on public.incentive_rule_tiers (tenant_id, rule_id, sort_order);
create index incentive_rule_tiers_created_by_idx on public.incentive_rule_tiers (tenant_id, created_by);

comment on table public.incentive_rule_tiers is 'Tiers of a tiered incentive rule. Fixed once the rule has made a line.';

-- ---------------------------------------------------------------------------
-- incentive_job_shares: the percentages of a team job when the workspace's team split is
-- "Set percentages" (Phase 1 section 5.1; DL-112). One row per job and person; changed only through
-- the earnings door. Shares of people no longer on the job are ignored.
-- ---------------------------------------------------------------------------

create table public.incentive_job_shares (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references public.tenants (id) on delete restrict,
  job_id          uuid not null,
  staff_id        uuid not null,
  share_percent   numeric(5, 2) not null check (share_percent >= 0 and share_percent <= 100),
  created_at      timestamptz not null default now(),
  created_by      uuid,
  updated_at      timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, job_id, staff_id),
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index incentive_job_shares_staff_idx on public.incentive_job_shares (tenant_id, staff_id);
create index incentive_job_shares_created_by_idx on public.incentive_job_shares (tenant_id, created_by);

comment on table public.incentive_job_shares is
  'Team split percentages of one job, when its workspace uses "Set percentages" (DL-112).';

-- ---------------------------------------------------------------------------
-- incentive_lines (Phase 1 section 10.3)
-- line_kind 'earning'    : what a rule gives a person for a completed job (above zero);
-- line_kind 'correction' : a change after a line was settled (+ or -, never zero).
-- calc keeps how the amount was worked out at that moment (rule name, basis, sales, tier, share).
-- ---------------------------------------------------------------------------

create table public.incentive_lines (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references public.tenants (id) on delete restrict,
  branch_id       uuid not null,
  workspace_id    uuid not null,
  job_id          uuid not null,
  rule_id         uuid not null,
  staff_id        uuid not null,
  line_kind       text not null check (line_kind in ('earning', 'correction')),
  amount          numeric(14, 2) not null,
  status          text not null check (status in ('pending_approval', 'approved', 'rejected', 'settled')),
  -- The day the job was completed (tenant time zone); for a correction, the day it was made.
  earned_on       date not null,
  calc            jsonb not null default '{}',
  decided_by      uuid,
  decided_at      timestamptz,
  reject_reason   text check (char_length(btrim(reject_reason)) between 1 and 300),
  settled_by      uuid,
  settled_at      timestamptz,
  settle_note     text check (char_length(btrim(settle_note)) between 1 and 200),
  created_at      timestamptz not null default now(),
  created_by      uuid,
  updated_at      timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, workspace_id) references public.workspaces (tenant_id, id) on delete restrict,
  foreign key (tenant_id, job_id) references public.jobs (tenant_id, id) on delete restrict,
  foreign key (tenant_id, rule_id) references public.incentive_rules (tenant_id, id) on delete restrict,
  foreign key (tenant_id, staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, decided_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, settled_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((line_kind = 'earning' and amount > 0) or (line_kind = 'correction' and amount <> 0)),
  check (status <> 'rejected' or reject_reason is not null),
  check (status <> 'pending_approval' or (decided_at is null and reject_reason is null)),
  check ((status = 'settled') = (settled_at is not null and settled_by is not null)),
  check (decided_by is null or decided_at is not null)
);

create index incentive_lines_job_idx on public.incentive_lines (tenant_id, job_id, rule_id, staff_id);
create index incentive_lines_staff_idx on public.incentive_lines (tenant_id, staff_id, earned_on desc);
create index incentive_lines_branch_idx on public.incentive_lines (tenant_id, branch_id, earned_on desc);
create index incentive_lines_status_idx on public.incentive_lines (tenant_id, status, earned_on desc);
create index incentive_lines_rule_idx on public.incentive_lines (tenant_id, rule_id);
create index incentive_lines_workspace_idx on public.incentive_lines (tenant_id, workspace_id);
create index incentive_lines_decided_by_idx on public.incentive_lines (tenant_id, decided_by);
create index incentive_lines_settled_by_idx on public.incentive_lines (tenant_id, settled_by);
create index incentive_lines_created_by_idx on public.incentive_lines (tenant_id, created_by);

comment on table public.incentive_lines is
  'Incentive lines. Never deleted; amount fixed; status moves forward only; settled lines never change (corrections instead).';

-- Incentives look up a person's completed jobs of a month (tiers): an index on when jobs completed.
create index if not exists jobs_completed_at_idx on public.jobs (tenant_id, completed_at) where completed_at is not null;

-- ---------------------------------------------------------------------------
-- Guards
-- ---------------------------------------------------------------------------

-- Lines: never deleted, for anyone; only the status and its who/when/why move, and only forward.
create or replace function app.tg_incentive_lines_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'Incentive lines can never be deleted.' using errcode = '42501';
  end if;
  if (new.tenant_id, new.branch_id, new.workspace_id, new.job_id, new.rule_id, new.staff_id, new.line_kind, new.amount,
      new.earned_on, new.calc)
     is distinct from
     (old.tenant_id, old.branch_id, old.workspace_id, old.job_id, old.rule_id, old.staff_id, old.line_kind, old.amount,
      old.earned_on, old.calc) then
    raise exception 'An incentive line''s amount, person, job and rule never change. Add a correction instead.'
      using errcode = '42501';
  end if;
  if old.status in ('settled', 'rejected') then
    raise exception 'A % incentive line never changes.', old.status using errcode = '42501';
  end if;
  if new.status = old.status then
    raise exception 'An incentive line changes only by moving its status forward.' using errcode = '42501';
  end if;
  if not ((old.status = 'pending_approval' and new.status in ('approved', 'rejected'))
          or (old.status = 'approved' and new.status in ('settled', 'rejected'))) then
    raise exception 'An incentive line cannot move from % to %.', old.status, new.status using errcode = '42501';
  end if;
  -- What was decided earlier stays: approving keeps nothing to overwrite; settling keeps the approval.
  if old.decided_at is not null and (new.decided_at, new.decided_by) is distinct from (old.decided_at, old.decided_by)
     and new.status <> 'rejected' then
    raise exception 'The approval of an incentive line never changes.' using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger incentive_lines_guard before update or delete on public.incentive_lines
  for each row execute function app.tg_incentive_lines_guard();
create trigger incentive_lines_refuse_truncate before truncate on public.incentive_lines
  for each statement execute function app.tg_refuse_change();

-- Rules: ids must belong to the rule's own tenant (arrays cannot carry foreign keys), and once used
-- only the name, the Active switch and the end date can change (DL-111). Never deleted.
create or replace function app.tg_incentive_rules_guard() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'Incentive rules are never deleted. Pause the rule instead.' using errcode = '42501';
  end if;
  if exists (select 1 from unnest(new.workspace_ids) x
             where not exists (select 1 from public.workspaces w where w.tenant_id = new.tenant_id and w.id = x))
     or exists (select 1 from unnest(new.branch_ids) x
                where not exists (select 1 from public.branches b where b.tenant_id = new.tenant_id and b.id = x))
     or exists (select 1 from unnest(new.role_ids) x
                where not exists (select 1 from public.roles r where r.tenant_id = new.tenant_id and r.id = x))
     or (select count(distinct x) from unnest(new.workspace_ids) x) <> cardinality(new.workspace_ids)
     or (select count(distinct x) from unnest(new.branch_ids) x) <> cardinality(new.branch_ids)
     or (select count(distinct x) from unnest(new.role_ids) x) <> cardinality(new.role_ids) then
    raise exception 'A rule can only name workspaces, branches and roles of its own company, once each.'
      using errcode = '23503', hint = 'rule_scope_invalid';
  end if;
  if tg_op = 'UPDATE' and old.first_used_at is not null then
    if (new.is_all_branches, new.branch_ids, new.workspace_ids, new.who_earns, new.is_all_roles, new.role_ids, new.basis,
        new.percent, new.flat_amount, new.tier_measure, new.active_from, new.first_used_at)
       is distinct from
       (old.is_all_branches, old.branch_ids, old.workspace_ids, old.who_earns, old.is_all_roles, old.role_ids, old.basis,
        old.percent, old.flat_amount, old.tier_measure, old.active_from, old.first_used_at) then
      raise exception 'This rule has made incentive lines, so its terms are fixed. Pause it and make a new rule.'
        using errcode = '42501', hint = 'rule_used';
    end if;
  end if;
  return new;
end;
$$;

create trigger incentive_rules_guard before insert or update or delete on public.incentive_rules
  for each row execute function app.tg_incentive_rules_guard();
create trigger incentive_rules_refuse_truncate before truncate on public.incentive_rules
  for each statement execute function app.tg_refuse_change();

-- Tiers: change (or go) only while their rule has made no line.
create or replace function app.tg_incentive_rule_tiers_guard() returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_rule_id uuid := case when tg_op = 'DELETE' then old.rule_id else new.rule_id end;
  v_tenant  uuid := case when tg_op = 'DELETE' then old.tenant_id else new.tenant_id end;
begin
  if exists (select 1 from public.incentive_rules r
             where r.tenant_id = v_tenant and r.id = v_rule_id and r.first_used_at is not null)
     or (tg_op = 'UPDATE' and old.rule_id is distinct from new.rule_id) then
    raise exception 'This rule has made incentive lines, so its tiers are fixed.' using errcode = '42501', hint = 'rule_used';
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end;
$$;

create trigger incentive_rule_tiers_guard before insert or update or delete on public.incentive_rule_tiers
  for each row execute function app.tg_incentive_rule_tiers_guard();
create trigger incentive_rule_tiers_refuse_truncate before truncate on public.incentive_rule_tiers
  for each statement execute function app.tg_refuse_change();

-- Shares: a job and a person never change on a share row; rows are never deleted.
create trigger incentive_job_shares_freeze before update on public.incentive_job_shares
  for each row execute function app.tg_freeze_columns('job_id', 'staff_id');
create trigger incentive_job_shares_refuse_delete before delete on public.incentive_job_shares
  for each row execute function app.tg_refuse_change();
create trigger incentive_job_shares_refuse_truncate before truncate on public.incentive_job_shares
  for each statement execute function app.tg_refuse_change();

-- ---------------------------------------------------------------------------
-- Row defaults and the activity log. Free-text reasons may carry personal details: logged as [hidden].
-- ---------------------------------------------------------------------------

create trigger incentive_rules_row_defaults before insert or update on public.incentive_rules
  for each row execute function app.tg_row_defaults();
create trigger incentive_rule_tiers_row_defaults before insert or update on public.incentive_rule_tiers
  for each row execute function app.tg_row_defaults();
create trigger incentive_job_shares_row_defaults before insert or update on public.incentive_job_shares
  for each row execute function app.tg_row_defaults();
create trigger incentive_lines_row_defaults before insert or update on public.incentive_lines
  for each row execute function app.tg_row_defaults();

create trigger incentive_rules_activity after insert or update on public.incentive_rules
  for each row execute function app.tg_activity_log('earnings.rule');
create trigger incentive_rule_tiers_activity after insert or update on public.incentive_rule_tiers
  for each row execute function app.tg_activity_log('earnings.rule_tier');
create trigger incentive_job_shares_activity after insert or update on public.incentive_job_shares
  for each row execute function app.tg_activity_log('earnings.job_share');
create trigger incentive_lines_activity after insert or update on public.incentive_lines
  for each row execute function app.tg_activity_log('earnings.line', 'reject_reason,settle_note');

revoke execute on function app.tg_incentive_lines_guard(), app.tg_incentive_rules_guard(),
  app.tg_incentive_rule_tiers_guard() from public, anon;
grant execute on function app.tg_incentive_lines_guard(), app.tg_incentive_rules_guard(),
  app.tg_incentive_rule_tiers_guard() to authenticated, service_role;
