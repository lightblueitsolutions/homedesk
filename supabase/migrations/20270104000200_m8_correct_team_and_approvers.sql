-- Milestone 8: who did a finished order can be corrected (P1A-228, DL-6208), and the approver of a
-- person's incentives is somebody who may approve (P1A-050, DL-6209). No stored row is changed.

-- Swaps one piece of a function that other work also changes; stops when it is not there exactly once.
create function pg_temp.m8_swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare
  v_def   text := pg_get_functiondef(p_function);
  v_found integer := (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from);
begin
  if v_found <> 1 then
    raise exception 'incentives: % has "%" % times, expected once', p_function, p_from, v_found;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

-- ------------------------------------------------------------------ 1. who did a finished order
do $$
declare v text;
begin
  -- One more event in the order's history, on top of whatever is allowed now.
  select pg_get_constraintdef(c.oid) into v from pg_catalog.pg_constraint c
  where c.conrelid = 'public.job_stage_history'::regclass and c.conname = 'job_stage_history_event_check';
  if v is null or position('ARRAY[' in v) = 0 then
    raise exception 'incentives: the list of history events is not where it was';
  end if;
  alter table public.job_stage_history drop constraint job_stage_history_event_check;
  execute 'alter table public.job_stage_history add constraint job_stage_history_event_check '
          || replace(v, 'ARRAY[', 'ARRAY[''team_corrected''::text, ');
end;
$$;

-- A change of several people at once is worked out once, at its end, by whoever makes it.
create or replace function app.tg_incentive_job_changed() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(current_setting('app.incentive_hold', true), '') = new.job_id::text then
    return null;
  end if;
  if exists (select 1 from public.jobs j where j.id = new.job_id and j.completed_at is not null) then
    perform app.incentive_recalc_job(new.job_id, tg_argv[0]);
  end if;
  return null;
end;
$$;

-- May this person correct who did this order? The right to edit a finished order, inside the company's
-- day limit. Not on an order they did themselves: a colleague does that, or the Owner.
create function app.earnings_may_correct_team(p_job public.jobs) returns boolean
language plpgsql stable set search_path = '' as $$
begin
  return p_job.completed_at is not null and p_job.cancelled_at is null
     and coalesce(app.jobs_can_edit(p_job), false)
     and (coalesce(app.is_owner(), false)
          or not exists (select 1 from public.job_assignments a
                         where a.tenant_id = p_job.tenant_id and a.job_id = p_job.id and a.removed_at is null
                           and a.staff_id = app.current_staff_id()));
end;
$$;

-- People who can have done an order at this location: who works there or did, with whoever is on it now.
create function app.earnings_team_choices(p_job public.jobs) returns table (staff_id uuid, name text, has_left boolean)
language sql stable set search_path = '' as $$
  select sp.id, sp.full_name,
         sp.status = 'disabled' or not exists (select 1 from public.staff_branches sb
                                               where sb.tenant_id = sp.tenant_id and sb.staff_id = sp.id
                                                 and sb.branch_id = (p_job).branch_id and sb.is_active)
  from public.staff_profiles sp
  where sp.tenant_id = (p_job).tenant_id
    and (exists (select 1 from public.staff_branches sb where sb.tenant_id = sp.tenant_id and sb.staff_id = sp.id
                   and sb.branch_id = (p_job).branch_id)
         or exists (select 1 from public.job_assignments a where a.tenant_id = sp.tenant_id and a.staff_id = sp.id
                      and a.job_id = (p_job).id and a.removed_at is null))
    and (coalesce(app.is_owner(), false) or sp.id is distinct from app.current_staff_id())
$$;

create function app.earnings_correct_team(p_args jsonb) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_caller   record;
  v_job      public.jobs;
  v_ws       public.workspaces;
  v_assigned uuid := nullif(p_args ->> 'assigned_staff_id', '')::uuid;
  v_lead     uuid := nullif(p_args ->> 'lead_worker_id', '')::uuid;
  v_team     uuid[] := app.earnings_uuid_list(p_args -> 'accompanying_staff_ids');
  v_reason   text := nullif(btrim(coalesce(p_args ->> 'reason', '')), '');
  v_before   text;
  v_after    text;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load((p_args ->> 'job_id')::uuid);
  if v_job.completed_at is null or v_job.cancelled_at is not null then
    perform app.jobs_fail('job_not_finished', 'Only a finished order is corrected here.');
  end if;
  if not app.earnings_may_correct_team(v_job) then
    perform app.jobs_fail('not_allowed', 'You cannot correct who did this order.', '42501');
  end if;
  if v_reason is null or char_length(v_reason) > 200 then
    perform app.jobs_fail('team_reason_required', 'Give a reason of up to 200 characters.');
  end if;
  v_team := array_remove(v_team, v_assigned);
  if v_assigned is null and v_job.external_driver_id is null then
    perform app.jobs_fail('staff_required', 'Choose who did the order.');
  end if;
  if cardinality(v_team) > 20 then
    perform app.jobs_fail('staff_invalid', 'Choose people of this location.');
  end if;
  if exists (select 1 from unnest(v_team || v_assigned) m(id)
             where m.id is not null and m.id not in (select c.staff_id from app.earnings_team_choices(v_job) c)) then
    perform app.jobs_fail('staff_invalid', 'Choose people of this location.');
  end if;
  select * into v_ws from public.workspaces w where w.tenant_id = v_job.tenant_id and w.id = v_job.workspace_id;
  -- The lead worker counts under the rule the order was finished under (DL-5921).
  v_ws := app.workspace_with_team_rule_at(v_ws, v_job.completed_at);
  -- Who already went along may stay when the workspace takes no team any more; nobody new is added.
  if not v_ws.is_team_allowed
     and exists (select 1 from unnest(v_team) m(id)
                 where not exists (select 1 from public.job_assignments a
                                   where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.removed_at is null
                                     and a.assignment_role = 'accompanying' and a.staff_id = m.id)) then
    perform app.jobs_fail('team_not_allowed', 'This workspace does not allow a team.');
  end if;
  if v_lead is not null and (not v_ws.is_lead_worker_used or not (v_lead is not distinct from v_assigned or v_lead = any (v_team))) then
    perform app.jobs_fail('lead_invalid', 'The lead worker must be one of the team.');
  end if;

  select string_agg(a.staff_id || a.assignment_role || a.is_lead_worker, ',' order by a.staff_id) into v_before
  from public.job_assignments a where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.removed_at is null;

  perform set_config('app.incentive_hold', v_job.id::text, true);
  update public.job_assignments a set removed_at = now(), removed_by = v_caller.staff_id
  where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.removed_at is null
    and not ((a.assignment_role = 'assigned' and a.staff_id is not distinct from v_assigned)
             or (a.assignment_role = 'accompanying' and a.staff_id = any (v_team)));
  insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
  select v_job.tenant_id, v_job.id, m.id, m.part, v_caller.staff_id
  from (select v_assigned as id, 'assigned' as part where v_assigned is not null
        union all select x, 'accompanying' from unnest(v_team) x) m
  on conflict do nothing;
  update public.job_assignments a set is_lead_worker = coalesce(a.staff_id = v_lead, false)
  where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.removed_at is null
    and a.is_lead_worker is distinct from coalesce(a.staff_id = v_lead, false);
  perform set_config('app.incentive_hold', '', true);

  select string_agg(a.staff_id || a.assignment_role || a.is_lead_worker, ',' order by a.staff_id) into v_after
  from public.job_assignments a where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.removed_at is null;
  if v_after is not distinct from v_before then
    perform app.jobs_fail('team_unchanged', 'Nothing was changed.');
  end if;
  perform app.jobs_history(v_job, 'team_corrected', v_job.stage_id, v_job.stage_id, null, v_reason);
  -- What this gives to somebody is marked paid by somebody else (DL-6207).
  perform set_config('app.incentive_given_by', v_caller.staff_id::text, true);
  perform app.incentive_recalc_job(v_job.id, 'Who did the order was corrected: ' || v_reason);
  perform set_config('app.incentive_given_by', '', true);
  return jsonb_build_object('job_id', v_job.id);
end;
$$;

-- The order page: the choices for that correction, for somebody who may make it.
-- One part is added to the function as it is, so what other work put there stays.
select pg_temp.m8_swap('public.earnings_job(uuid)', $f$    'shares', case when$f$,
  $f$    'team_fix', case when app.earnings_may_correct_team(v_job) then jsonb_build_object(
      'is_team_allowed', v_ws.is_team_allowed, 'is_lead_worker_used', v_ws.is_lead_worker_used,
      'may_be_nobody', v_job.external_driver_id is not null,
      'assigned', (select a.staff_id from public.job_assignments a where a.tenant_id = v_tenant and a.job_id = v_job.id
                     and a.removed_at is null and a.assignment_role = 'assigned'),
      'accompanying', coalesce((select jsonb_agg(a.staff_id) from public.job_assignments a where a.tenant_id = v_tenant
                                  and a.job_id = v_job.id and a.removed_at is null and a.assignment_role = 'accompanying'), '[]'),
      'lead', (select a.staff_id from public.job_assignments a where a.tenant_id = v_tenant and a.job_id = v_job.id
                 and a.removed_at is null and a.is_lead_worker limit 1),
      'people', coalesce((select jsonb_agg(jsonb_build_object('id', c.staff_id, 'name', c.name, 'has_left', c.has_left)
                                           order by c.has_left, c.name, c.staff_id)
                          from app.earnings_team_choices(v_job) c), '[]')) end,
    'shares', case when$f$);

-- ------------------------------------------------------------------ 2. who can be an approver
create function app.earnings_can_be_approver(p_tenant_id uuid, p_staff_id uuid) returns boolean
language sql stable set search_path = '' as $$
  select exists (
    select 1 from public.staff_profiles sp
    join public.roles r on r.tenant_id = sp.tenant_id and r.id = sp.role_id and r.is_active
    where sp.tenant_id = p_tenant_id and sp.id = p_staff_id and sp.status = 'active'
      and ((r.is_built_in and r.base_key = 'owner')
           or exists (select 1 from public.role_permissions rp where rp.tenant_id = sp.tenant_id and rp.role_id = r.id
                        and rp.permission_key = 'earnings.approve' and rp.is_granted)))
$$;

-- For the staff page: the people an approver is chosen from, and the present one of this person even when
-- they can no longer approve. For the Owner and for people who manage this person.
create function public.earnings_approver_choices(p_staff_id uuid default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_now    uuid;
begin
  if v_tenant is null or app.current_staff_id() is null
     or not coalesce(app.has_permission('access.manage_staff'), false) then
    return null;
  end if;
  if p_staff_id is not null then
    if not (coalesce(app.is_owner(), false) or coalesce(app.can_see_staff(p_staff_id), false)) then
      return null;
    end if;
    select sp.incentive_approver_staff_id into v_now from public.staff_profiles sp
    where sp.tenant_id = v_tenant and sp.id = p_staff_id;
  end if;
  return jsonb_build_object(
    'can_change', coalesce(app.is_owner(), false),
    'current', v_now,
    'people', coalesce((
      select jsonb_agg(jsonb_build_object('id', sp.id, 'name', sp.full_name, 'can_approve', x.ok) order by sp.full_name, sp.id)
      from public.staff_profiles sp
      cross join lateral (select app.earnings_can_be_approver(v_tenant, sp.id) as ok) x
      where sp.tenant_id = v_tenant and sp.id is distinct from p_staff_id
        -- Somebody who only reads sees the one name that counts.
        and (sp.id = v_now or (x.ok and coalesce(app.is_owner(), false)))), '[]'));
end;
$$;
comment on function public.earnings_approver_choices(uuid) is
  'Who can be the incentive approver of a person: active people whose role may approve incentives.';

select pg_temp.m8_swap('app.admin_save_staff(jsonb)',
  'if v_approver is not null and not exists (
       select 1 from public.staff_profiles s where s.id = v_approver and s.tenant_id = v_tenant and s.status <> ''disabled'') then
    perform app.admin_fail(''approver_invalid'', ''Choose an approver of this company.'');
  end if;',
  '-- A name saved earlier may stay; a new one must be somebody else who may approve (DL-6209).
  if v_is_owner and v_approver is not null and (v_is_new or v_approver is distinct from v_old.incentive_approver_staff_id)
     and (v_approver is not distinct from v_id or not app.earnings_can_be_approver(v_tenant, v_approver)) then
    perform app.admin_fail(''approver_invalid'', ''Choose somebody whose role may approve incentives.'');
  end if;');

revoke execute on function app.earnings_may_correct_team(public.jobs), app.earnings_team_choices(public.jobs),
  app.earnings_correct_team(jsonb), app.earnings_can_be_approver(uuid, uuid) from public, anon, authenticated;
grant execute on function app.earnings_may_correct_team(public.jobs), app.earnings_team_choices(public.jobs),
  app.earnings_correct_team(jsonb), app.earnings_can_be_approver(uuid, uuid) to service_role;
revoke execute on function public.earnings_approver_choices(uuid) from public, anon;
grant execute on function public.earnings_approver_choices(uuid) to authenticated, service_role;
