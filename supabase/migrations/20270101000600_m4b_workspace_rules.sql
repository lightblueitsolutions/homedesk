-- M4B, card TC-P22M4-05 (DL-5920, DL-5921). Four workspace rules the database obeyed but no screen could set:
-- proof of delivery, several staff on one order, a lead worker with a share, and how a team's incentive
-- is split (Phase 1 section 5.1). The Super Admin alone changes them, and a change counts for orders
-- finished after it: an older order worked out again (a late bill, a correction) keeps the rule it was
-- finished under. Nothing existing is changed.

create function pg_temp.change_function(p_function regprocedure, p_find text, p_put text, p_times integer default 1) returns void
language plpgsql as $$
declare
  v_def text := pg_get_functiondef(p_function);
begin
  if array_length(string_to_array(v_def, p_find), 1) is distinct from p_times + 1 then
    raise exception 'The place to change was not found % time(s) in %', p_times, p_function;
  end if;
  execute replace(v_def, p_find, p_put);
end;
$$;

create table public.workspace_team_rule_changes (
  id                            uuid primary key default gen_random_uuid(),
  tenant_id                     uuid not null references public.tenants (id) on delete restrict,
  workspace_id                  uuid not null,
  -- The rule that held until this moment.
  changed_at                    timestamptz not null default now(),
  old_is_lead_worker_used       boolean not null,
  old_team_split                text not null check (old_team_split in ('equal', 'set_percentages')),
  old_lead_worker_share_percent numeric(5,2) not null check (old_lead_worker_share_percent between 0 and 100),
  created_at                    timestamptz not null default now(),
  created_by                    uuid,
  unique (tenant_id, id),
  foreign key (tenant_id, workspace_id) references public.workspaces (tenant_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);
comment on table public.workspace_team_rule_changes is
  'The team incentive rule a workspace had until each change, so an order finished earlier keeps its rule. Added by a trigger only, never changed.';
create index workspace_team_rule_changes_workspace_idx on public.workspace_team_rule_changes (tenant_id, workspace_id, changed_at);
create index workspace_team_rule_changes_created_by_idx on public.workspace_team_rule_changes (tenant_id, created_by);
alter table public.workspace_team_rule_changes enable row level security;
revoke all on public.workspace_team_rule_changes from public, anon, authenticated;
grant select on public.workspace_team_rule_changes to authenticated;
create policy workspace_team_rule_changes_select on public.workspace_team_rule_changes for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.may_setting('workspaces', 'view')))
         or (select app.is_super_admin()));
create trigger workspace_team_rule_changes_row_defaults before insert or update on public.workspace_team_rule_changes
  for each row execute function app.tg_row_defaults();

-- Never changed or removed once written.
create function app.tg_team_rule_changes_fixed() returns trigger
language plpgsql set search_path = '' as $$
begin
  raise exception 'The history of a workspace rule never changes.' using errcode = '42501';
end;
$$;
revoke all on function app.tg_team_rule_changes_fixed() from public, anon;
create trigger workspace_team_rule_changes_fixed before update or delete on public.workspace_team_rule_changes
  for each row execute function app.tg_team_rule_changes_fixed();

-- The Super Admin alone changes these rules, whatever door the change comes through.
create function app.tg_workspaces_team_rules_guard() returns trigger
language plpgsql set search_path = '' as $$
begin
  if app.is_untrusted() and not coalesce(app.is_owner() or app.is_super_admin(), false)
     and ((tg_op = 'INSERT' and (new.proof_of_delivery <> 'none' or not new.is_team_allowed or new.is_lead_worker_used
                                 or new.team_split <> 'equal' or new.lead_worker_share_percent <> 50))
          or (tg_op = 'UPDATE' and (new.proof_of_delivery, new.is_team_allowed, new.is_lead_worker_used, new.team_split, new.lead_worker_share_percent)
                                   is distinct from
                                   (old.proof_of_delivery, old.is_team_allowed, old.is_lead_worker_used, old.team_split, old.lead_worker_share_percent))) then
    raise exception 'Only the Super Admin can change the proof and team rules of a workspace.' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke all on function app.tg_workspaces_team_rules_guard() from public, anon;
create trigger workspaces_team_rules_guard before insert or update on public.workspaces
  for each row execute function app.tg_workspaces_team_rules_guard();

create function app.tg_workspaces_team_rule_history() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.workspace_team_rule_changes (tenant_id, workspace_id, old_is_lead_worker_used, old_team_split,
                                                  old_lead_worker_share_percent, created_by)
  values (old.tenant_id, old.id, old.is_lead_worker_used, old.team_split, old.lead_worker_share_percent,
          case when app.current_tenant_id() = old.tenant_id then app.current_staff_id() end);
  return null;
end;
$$;
revoke all on function app.tg_workspaces_team_rule_history() from public, anon, authenticated;
create trigger workspaces_team_rule_history after update on public.workspaces
  for each row when ((new.is_lead_worker_used, new.team_split, new.lead_worker_share_percent)
                     is distinct from (old.is_lead_worker_used, old.team_split, old.lead_worker_share_percent))
  execute function app.tg_workspaces_team_rule_history();

-- The workspace with the team rule it had at a moment; without a moment, or no later change, as it is now.
create function app.workspace_with_team_rule_at(p_workspace public.workspaces, p_at timestamptz) returns public.workspaces
language plpgsql stable security definer set search_path = '' as $$
declare
  v_was public.workspace_team_rule_changes;
begin
  if p_at is not null then
    select * into v_was from public.workspace_team_rule_changes c
    where c.tenant_id = p_workspace.tenant_id and c.workspace_id = p_workspace.id and c.changed_at > p_at
    order by c.changed_at, c.id limit 1;
    if v_was.id is not null then
      p_workspace.is_lead_worker_used := v_was.old_is_lead_worker_used;
      p_workspace.team_split := v_was.old_team_split;
      p_workspace.lead_worker_share_percent := v_was.old_lead_worker_share_percent;
    end if;
  end if;
  return p_workspace;
end;
$$;
revoke all on function app.workspace_with_team_rule_at(public.workspaces, timestamptz) from public, anon, authenticated;

select pg_temp.change_function('app.incentive_job_calc_core(jsonb, uuid)',
  'select * into v_ws from public.workspaces w where w.tenant_id = v_job.tenant_id and w.id = v_job.workspace_id;',
  'select * into v_ws from public.workspaces w where w.tenant_id = v_job.tenant_id and w.id = v_job.workspace_id;
  -- The rule the order was finished under (DL-5921).
  v_ws := app.workspace_with_team_rule_at(v_ws, v_job.completed_at);');
select pg_temp.change_function('app.earnings_set_job_shares(jsonb)',
  'select * into v_ws from public.workspaces w where w.tenant_id = v_job.tenant_id and w.id = v_job.workspace_id;',
  'select * into v_ws from public.workspaces w where w.tenant_id = v_job.tenant_id and w.id = v_job.workspace_id;
  v_ws := app.workspace_with_team_rule_at(v_ws, v_job.completed_at);');
select pg_temp.change_function('public.earnings_job(uuid)',
  'select * into v_ws from public.workspaces w where w.tenant_id = v_tenant and w.id = v_job.workspace_id;',
  'select * into v_ws from public.workspaces w where w.tenant_id = v_tenant and w.id = v_job.workspace_id;
  v_ws := app.workspace_with_team_rule_at(v_ws, v_job.completed_at);');

select app.p4_attach_write_guards();
select app.p4_mirror_support_reads();

-- All files may run in one session: the helpers of this file end with it.
drop function pg_temp.change_function(regprocedure, text, text, integer);
