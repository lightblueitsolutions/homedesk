-- P1 jobs 3/5: row level security and rights. Tier C (tenant separation, permissions).
--
-- Reading: a job is seen by people with "View queue" in a branch they can see, and by the people
-- whose own job it is (entered, created, assigned, accompanying or driving). Every child record
-- follows its job. The super admin sees every tenant (accepted risk, separate policy path).
--
-- Writing: signed-in users have NO direct insert, update or delete right on any jobs table.
-- Every change goes through the reviewed functions (migration 4/5), which check the tenant, the
-- permission, the branch and the stage rules themselves and write the stage history.

alter table public.job_number_counters enable row level security;
alter table public.trips               enable row level security;
alter table public.jobs                enable row level security;
alter table public.job_stage_history   enable row level security;
alter table public.job_assignments     enable row level security;
alter table public.job_custom_values   enable row level security;
alter table public.recycle_bin         enable row level security;

revoke all on public.job_number_counters, public.trips, public.jobs, public.job_stage_history,
  public.job_assignments, public.job_custom_values, public.recycle_bin
from anon, authenticated, public;

grant select on public.job_number_counters, public.trips, public.jobs, public.job_stage_history,
  public.job_assignments, public.job_custom_values, public.recycle_bin
to authenticated;
grant all on public.job_number_counters, public.trips, public.jobs, public.job_assignments,
  public.job_custom_values, public.recycle_bin
to service_role;
grant select, insert on public.job_stage_history to service_role;

create policy job_number_counters_select on public.job_number_counters for select to authenticated
  using (tenant_id = (select app.current_tenant_id()) or (select app.is_super_admin()));

create policy jobs_select on public.jobs for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and app.can_see_job(branch_id, id))
         or (select app.is_super_admin()));

create policy trips_select on public.trips for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and (((select app.has_permission('jobs.view_queue')) and app.can_see_branch(branch_id))
               or exists (select 1 from public.jobs j where j.tenant_id = trips.tenant_id and j.trip_id = trips.id)))
         or (select app.is_super_admin()));

create policy job_stage_history_select on public.job_stage_history for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and exists (select 1 from public.jobs j where j.tenant_id = job_stage_history.tenant_id and j.id = job_stage_history.job_id))
         or (select app.is_super_admin()));

create policy job_assignments_select on public.job_assignments for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and exists (select 1 from public.jobs j where j.tenant_id = job_assignments.tenant_id and j.id = job_assignments.job_id))
         or (select app.is_super_admin()));

-- Field staff (no "View queue") see only the fields marked "Visible to field staff".
create policy job_custom_values_select on public.job_custom_values for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and exists (select 1 from public.jobs j where j.tenant_id = job_custom_values.tenant_id and j.id = job_custom_values.job_id)
          and ((select app.has_permission('jobs.view_queue'))
               or exists (select 1 from public.workspace_custom_fields f
                          where f.tenant_id = job_custom_values.tenant_id and f.id = job_custom_values.field_id
                            and f.is_visible_to_field)))
         or (select app.is_super_admin()));

-- The recycle bin list: Owner and branch managers ("Restore from recycle bin").
create policy recycle_bin_select on public.recycle_bin for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('jobs.restore_recycle_bin')))
         or (select app.is_super_admin()));
