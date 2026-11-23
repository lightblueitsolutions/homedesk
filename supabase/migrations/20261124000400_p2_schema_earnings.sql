-- P2 schema 5/5: the two Phase 2 earnings tables, which point at the Phase 1 earnings tables
-- (Phase 2 sections 9.1 and 9.2; Phase 2 Tier C item 7). Card TC-P2M1-08; decision DL-210.
-- Same rules as migrations 2/5 to 4/5: tenant on every row, composite keys, no direct writes, read
-- rules worked out once per query. Step 7 adds the actions, the "disputed" line status and the
-- "recurring" rule kind.

-- A staff member's dispute of one of their incentive lines, and the approver's decision:
-- keep the amount, change it (new amount and reason), or reject the line.
create table public.incentive_disputes (
  id              uuid primary key default gen_random_uuid(),
  tenant_id       uuid not null references public.tenants (id) on delete restrict,
  branch_id       uuid not null,
  line_id         uuid not null,
  staff_id        uuid not null,
  reason          text not null check (char_length(btrim(reason)) between 1 and 300),
  -- The line's amount when it was disputed (the "old value" of acceptance 9.4).
  old_amount      numeric(14, 2) not null,
  status          text not null default 'open' check (status in ('open', 'kept', 'changed', 'rejected')),
  new_amount      numeric(14, 2) check (new_amount > 0),
  decision_note   text check (char_length(btrim(decision_note)) between 1 and 300),
  decided_by      uuid,
  decided_at      timestamptz,
  request_key     uuid not null,
  created_at      timestamptz not null default now(),
  created_by      uuid,
  updated_at      timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, line_id) references public.incentive_lines (tenant_id, id) on delete restrict,
  foreign key (tenant_id, staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, decided_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict,
  check ((status = 'open') = (decided_at is null and decided_by is null)),
  check ((status = 'changed') = (new_amount is not null)),
  check (status not in ('changed', 'rejected') or decision_note is not null)
);

-- One open dispute per line.
create unique index incentive_disputes_open_uq on public.incentive_disputes (tenant_id, line_id) where status = 'open';
create index incentive_disputes_line_idx on public.incentive_disputes (tenant_id, line_id, created_at);
create index incentive_disputes_branch_idx on public.incentive_disputes (tenant_id, branch_id, status);
create index incentive_disputes_staff_idx on public.incentive_disputes (tenant_id, staff_id);
create index incentive_disputes_decided_by_idx on public.incentive_disputes (tenant_id, decided_by);
create index incentive_disputes_created_by_idx on public.incentive_disputes (tenant_id, created_by);

comment on table public.incentive_disputes is
  'Disputes of incentive lines and their decisions (keep, change with reason, reject). Never deleted; a decision never changes.';

-- The Owner's one-time override for a plan whose signer has left (section 9.2): keep paying the
-- recurring incentive, to the signer or another person, until an end date. Never changed.
create table public.recurring_incentive_overrides (
  id                        uuid primary key default gen_random_uuid(),
  tenant_id                 uuid not null references public.tenants (id) on delete restrict,
  branch_id                 uuid not null,
  plan_id                   uuid not null,
  original_signer_staff_id  uuid not null,
  pay_to_staff_id           uuid not null,
  ends_on                   date not null,
  reason                    text not null check (char_length(btrim(reason)) between 1 and 300),
  request_key               uuid not null,
  created_at                timestamptz not null default now(),
  created_by                uuid,
  unique (tenant_id, id),
  unique (tenant_id, request_key),
  -- One override per plan.
  unique (tenant_id, plan_id),
  foreign key (tenant_id, branch_id) references public.branches (tenant_id, id) on delete restrict,
  foreign key (tenant_id, plan_id) references public.recurring_plans (tenant_id, id) on delete restrict,
  foreign key (tenant_id, original_signer_staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, pay_to_staff_id) references public.staff_profiles (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index recurring_incentive_overrides_branch_idx on public.recurring_incentive_overrides (tenant_id, branch_id);
create index recurring_incentive_overrides_signer_idx on public.recurring_incentive_overrides (tenant_id, original_signer_staff_id);
create index recurring_incentive_overrides_pay_to_idx on public.recurring_incentive_overrides (tenant_id, pay_to_staff_id);
create index recurring_incentive_overrides_created_by_idx on public.recurring_incentive_overrides (tenant_id, created_by);

comment on table public.recurring_incentive_overrides is
  'Owner''s one-time override per plan to keep paying a recurring incentive after the signer left. Never changed.';

-- ---------------------------------------------------------------------------
-- Rules
-- ---------------------------------------------------------------------------

-- Disputes: never deleted; a decided dispute never changes; what and whose never change; a
-- dispute is for the line's own person, branch and amount.
create or replace function app.tg_incentive_disputes_guard() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_line public.incentive_lines%rowtype;
begin
  if tg_op = 'DELETE' then
    raise exception 'Incentive disputes are never deleted.' using errcode = '42501';
  end if;
  if tg_op = 'UPDATE' then
    if old.status <> 'open' then
      raise exception 'A decided dispute never changes.' using errcode = '42501';
    end if;
    if (new.line_id, new.staff_id, new.branch_id, new.reason, new.old_amount, new.request_key)
       is distinct from (old.line_id, old.staff_id, old.branch_id, old.reason, old.old_amount, old.request_key) then
      raise exception 'What a dispute is about never changes.' using errcode = '42501';
    end if;
    return new;
  end if;
  -- Share lock: a dispute filed while the same line is being settled waits for the settle and then
  -- sees it Settled (and is refused); a settle waits for a dispute being filed and then sees it.
  select * into v_line from public.incentive_lines l where l.tenant_id = new.tenant_id and l.id = new.line_id
  for share;
  if (new.staff_id, new.branch_id, new.old_amount) is distinct from (v_line.staff_id, v_line.branch_id, v_line.amount) then
    raise exception 'A dispute is for the line''s own person, branch and amount.' using errcode = '23514';
  end if;
  if v_line.status not in ('pending_approval', 'approved') then
    raise exception 'Only a pending or approved line can be disputed.' using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger incentive_disputes_guard before insert or update or delete on public.incentive_disputes
  for each row execute function app.tg_incentive_disputes_guard();

-- A line with an open dispute cannot be settled until the dispute is decided (acceptance 9.4).
create or replace function app.tg_incentive_lines_open_dispute() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if new.status = 'settled' and old.status <> 'settled'
     and exists (select 1 from public.incentive_disputes d
                 where d.tenant_id = new.tenant_id and d.line_id = new.id and d.status = 'open') then
    raise exception 'This line is disputed. Decide the dispute before settling it.' using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger incentive_lines_open_dispute before update of status on public.incentive_lines
  for each row execute function app.tg_incentive_lines_open_dispute();

-- Leaver override: for the plan's own branch and signer, never past the plan's end date.
create or replace function app.tg_recurring_incentive_overrides_check() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_plan public.recurring_plans%rowtype;
begin
  select * into v_plan from public.recurring_plans p where p.tenant_id = new.tenant_id and p.id = new.plan_id;
  if (new.branch_id, new.original_signer_staff_id) is distinct from (v_plan.branch_id, v_plan.signed_by_staff_id) then
    raise exception 'An override is for the plan''s own branch and signer.' using errcode = '23514';
  end if;
  if new.ends_on > v_plan.ends_on then
    raise exception 'A recurring incentive is never paid past the plan''s end date.' using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger recurring_incentive_overrides_check before insert on public.recurring_incentive_overrides
  for each row execute function app.tg_recurring_incentive_overrides_check();

create trigger recurring_incentive_overrides_refuse_change before update or delete on public.recurring_incentive_overrides
  for each row execute function app.tg_refuse_change();
create trigger recurring_incentive_overrides_refuse_truncate before truncate on public.recurring_incentive_overrides
  for each statement execute function app.tg_refuse_change();
create trigger incentive_disputes_refuse_truncate before truncate on public.incentive_disputes
  for each statement execute function app.tg_refuse_change();

create trigger incentive_disputes_row_defaults before insert or update on public.incentive_disputes
  for each row execute function app.tg_row_defaults();
create trigger recurring_incentive_overrides_row_defaults before insert on public.recurring_incentive_overrides
  for each row execute function app.tg_row_defaults('no_updated_at');

create trigger incentive_disputes_activity after insert or update on public.incentive_disputes
  for each row execute function app.tg_activity_log('earnings.dispute', 'reason,decision_note');
create trigger recurring_incentive_overrides_activity after insert on public.recurring_incentive_overrides
  for each row execute function app.tg_activity_log('earnings.leaver_override', 'reason');

revoke execute on function app.tg_incentive_disputes_guard(), app.tg_incentive_lines_open_dispute(),
  app.tg_recurring_incentive_overrides_check() from public, anon;
grant execute on function app.tg_incentive_disputes_guard(), app.tg_incentive_lines_open_dispute(),
  app.tg_recurring_incentive_overrides_check() to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Row level security: read only. Disputes: the person who raised it, and approvers and settlers of
-- the branch or of that person (as their incentive lines). Overrides: the person paid, the Owner
-- (the only one who may give it, DL-212), and approvers and settlers of the branch.
-- ---------------------------------------------------------------------------

alter table public.incentive_disputes enable row level security;
alter table public.recurring_incentive_overrides enable row level security;
revoke all on public.incentive_disputes, public.recurring_incentive_overrides from public, anon, authenticated, service_role;
grant select on public.incentive_disputes, public.recurring_incentive_overrides to authenticated, service_role;

create policy incentive_disputes_select on public.incentive_disputes for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (staff_id = (select app.current_staff_id())
               or branch_id = any ((select app.earnings_branch_ids())::uuid[])
               or staff_id = any ((select app.earnings_approvee_ids())::uuid[])))
         or (select app.is_super_admin()));

create policy recurring_incentive_overrides_select on public.recurring_incentive_overrides for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (pay_to_staff_id = (select app.current_staff_id())
               or (select app.is_owner())
               or branch_id = any ((select app.earnings_branch_ids())::uuid[])))
         or (select app.is_super_admin()));
