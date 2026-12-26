-- M2, on top of the roles change (DL-5421; DL-5413 and DL-5419 completed). Three functions that the roles
-- change rewrote get one correction each. Only the lines named here change; if a line is not found the
-- release stops, so no newer text is ever put back to an older one. No existing row is changed.

create function pg_temp.swap(p_function regprocedure, p_from text, p_to text) returns void language plpgsql as $$
declare
  v_def   text := pg_get_functiondef(p_function);
  v_found integer := (length(v_def) - length(replace(v_def, p_from, ''))) / length(p_from);
begin
  if v_found <> 1 then
    raise exception 'screen repairs: % has "%" % times, expected once', p_function, p_from, v_found;
  end if;
  execute replace(v_def, p_from, p_to);
end;
$$;

-- 1. Dispatch of a trip (Phase 1 section 8.1): the other orders get the same people and vehicle. Whether a
--    team and a lead worker are allowed is asked of the order that is dispatched. Another order of the trip
--    whose workspace takes no team goes with the assigned person alone, and one with its own lead worker
--    keeps that one when nothing was chosen here. A workspace that uses a lead worker can also be
--    dispatched without one: that ended in an error.
select pg_temp.swap('public.set_job_dispatch(uuid, jsonb)', 'v_team       uuid[];', 'v_team       uuid[];
  v_crew       uuid[];');
select pg_temp.swap('public.set_job_dispatch(uuid, jsonb)', 'if cardinality(v_team) > 0 and not v_ws.is_team_allowed then',
  'if v_target.id = v_job.id and cardinality(v_team) > 0 and not v_ws.is_team_allowed then');
select pg_temp.swap('public.set_job_dispatch(uuid, jsonb)', 'if v_lead is not null and (not v_ws.is_lead_worker_used',
  'if v_target.id = v_job.id and v_lead is not null and (not v_ws.is_lead_worker_used');
select pg_temp.swap('public.set_job_dispatch(uuid, jsonb)', '
    update public.job_assignments a set removed_at = now(), removed_by = v_caller.staff_id',
  '    v_crew := case when v_ws.is_team_allowed then v_team else ''{}'' end;

    update public.job_assignments a set removed_at = now(), removed_by = v_caller.staff_id');
select pg_temp.swap('public.set_job_dispatch(uuid, jsonb)', '(a.assignment_role = ''accompanying'' and a.staff_id = any (v_team))',
  '(a.assignment_role = ''accompanying'' and a.staff_id = any (v_crew))');
select pg_temp.swap('public.set_job_dispatch(uuid, jsonb)', '''accompanying'', v_caller.staff_id from unnest(v_team) m',
  '''accompanying'', v_caller.staff_id from unnest(v_crew) m');
select pg_temp.swap('public.set_job_dispatch(uuid, jsonb)', 'set is_lead_worker = (a.staff_id = v_lead and v_ws.is_lead_worker_used)',
  'set is_lead_worker = v_ws.is_lead_worker_used
      and case when v_lead is null and v_target.id <> v_job.id then a.is_lead_worker else coalesce(a.staff_id = v_lead, false) end');
select pg_temp.swap('public.set_job_dispatch(uuid, jsonb)', 'from unnest(case when v_assigned is null then v_team else v_team || v_assigned end) m',
  'from unnest(case when v_assigned is null then v_crew else v_crew || v_assigned end) m');

-- 2. "Allow a driver above the cash limit" offers the drivers that dispatch offers: those of the branch, and
--    those with no branch of their own. Who may allow it does not change.
select pg_temp.swap('public.money_job_panel(uuid)', 'and exists (select 1 from public.external_driver_branches eb
                                         where eb.tenant_id = d.tenant_id and eb.driver_id = d.id
                                           and eb.branch_id = v_job.branch_id)', 'and (not exists (select 1 from public.external_driver_branches eb
                                              where eb.tenant_id = d.tenant_id and eb.driver_id = d.id)
                                  or exists (select 1 from public.external_driver_branches eb
                                             where eb.tenant_id = d.tenant_id and eb.driver_id = d.id
                                               and eb.branch_id = v_job.branch_id))');

-- 3. A new location link takes the order and its open links in the same order as every other staff action, so
--    a customer who answers the old link at that moment is not refused.
select pg_temp.swap('app.locate_new_link(jsonb)', 'v_job := app.jobs_load((v ->> ''job_id'')::uuid);',
  'perform app.jobs_lock_with_links((v ->> ''job_id'')::uuid, false);
    v_job := app.jobs_load((v ->> ''job_id'')::uuid);');
