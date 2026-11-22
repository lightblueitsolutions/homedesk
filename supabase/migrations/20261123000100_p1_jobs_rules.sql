-- P1 jobs 2/5: helpers and rules the database enforces around jobs.
-- Tier C (tenant separation, permissions, destructive operations).

-- ---------------------------------------------------------------------------
-- Whose jobs are "own" (Phase 1 section 1.1: records the user created or is assigned to).
-- ---------------------------------------------------------------------------

create or replace function app.my_job_ids() returns uuid[]
language sql stable security definer
set search_path = ''
as $$
  select coalesce(array_agg(distinct x.id), '{}')
  from (
    select j.id from public.jobs j
    where j.tenant_id = app.current_tenant_id()
      and (j.first_entry_by = app.current_staff_id() or j.created_by = app.current_staff_id()
           or j.driver_staff_id = app.current_staff_id())
    union all
    select a.job_id from public.job_assignments a
    where a.tenant_id = app.current_tenant_id() and a.staff_id = app.current_staff_id() and a.removed_at is null
  ) x
$$;

comment on function app.my_job_ids() is
  'Jobs the signed-in user entered, created, drives or is assigned to (accompanying included).';

-- Replaces the customers module's placeholder (DL-055): customers of the user's own jobs.
create or replace function app.own_customer_ids() returns uuid[]
language sql stable security definer
set search_path = ''
as $$
  select coalesce(array_agg(distinct j.customer_id), '{}')
  from public.jobs j
  where j.tenant_id = app.current_tenant_id() and j.id = any (app.my_job_ids())
$$;

comment on function app.own_customer_ids() is
  'Customers linked to the signed-in user''s own jobs (jobs module). Used for the "own" View customers scope.';

-- True when the signed-in user may see a job: the queue of a branch they can see, or their own job.
create or replace function app.can_see_job(p_branch_id uuid, p_job_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select (app.has_permission('jobs.view_queue') and app.can_see_branch(p_branch_id))
      or p_job_id = any (app.my_job_ids())
$$;

-- True when the signed-in user is assigned to this job (the on-field person) or drives it.
create or replace function app.is_assigned_to_job(p_job_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (select 1 from public.job_assignments a
                 where a.job_id = p_job_id and a.tenant_id = app.current_tenant_id()
                   and a.staff_id = app.current_staff_id() and a.removed_at is null)
      or exists (select 1 from public.jobs j
                 where j.id = p_job_id and j.tenant_id = app.current_tenant_id()
                   and j.driver_staff_id = app.current_staff_id())
$$;

-- Staff of a branch who watch its front-desk queue (Phase 1 section 7.10 "New job in queue":
-- RC, CA, BM of the branch): active staff working in the branch or managing it, whose role grants
-- "View queue" (the Owner role always does).
create or replace function app.job_queue_watchers(p_tenant_id uuid, p_branch_id uuid) returns setof uuid
language sql stable security definer
set search_path = ''
as $$
  select distinct sp.id
  from public.staff_profiles sp
  join public.roles r on r.id = sp.role_id and r.tenant_id = sp.tenant_id and r.is_active
  where sp.tenant_id = p_tenant_id and sp.status = 'active'
    and (exists (select 1 from public.staff_branches sb
                 where sb.tenant_id = sp.tenant_id and sb.staff_id = sp.id and sb.branch_id = p_branch_id and sb.is_active)
         or exists (select 1 from public.branch_managers bm join public.branches b on b.tenant_id = bm.tenant_id and b.id = p_branch_id
                    where bm.tenant_id = sp.tenant_id and bm.staff_id = sp.id and bm.is_active
                      and (bm.branch_id = b.id or bm.branch_id = b.parent_branch_id)))
    and ((r.is_built_in and r.base_key = 'owner')
         or exists (select 1 from public.role_permissions rp
                    where rp.tenant_id = sp.tenant_id and rp.role_id = r.id
                      and rp.permission_key = 'jobs.view_queue' and rp.is_granted))
$$;

-- Staff of a branch who hold a permission (for approvers of cancellations and verification).
create or replace function app.branch_staff_with(p_tenant_id uuid, p_branch_id uuid, p_key text) returns setof uuid
language sql stable security definer
set search_path = ''
as $$
  select distinct sp.id
  from public.staff_profiles sp
  join public.roles r on r.id = sp.role_id and r.tenant_id = sp.tenant_id and r.is_active
  where sp.tenant_id = p_tenant_id and sp.status = 'active'
    and (exists (select 1 from public.staff_branches sb
                 where sb.tenant_id = sp.tenant_id and sb.staff_id = sp.id and sb.branch_id = p_branch_id and sb.is_active)
         or exists (select 1 from public.branch_managers bm join public.branches b on b.tenant_id = bm.tenant_id and b.id = p_branch_id
                    where bm.tenant_id = sp.tenant_id and bm.staff_id = sp.id and bm.is_active
                      and (bm.branch_id = b.id or bm.branch_id = b.parent_branch_id)))
    and ((r.is_built_in and r.base_key = 'owner')
         or exists (select 1 from public.role_permissions rp
                    where rp.tenant_id = sp.tenant_id and rp.role_id = r.id
                      and rp.permission_key = p_key and rp.is_granted))
$$;

-- ---------------------------------------------------------------------------
-- What a job still needs before a stage (Phase 1 section 7.6). Hidden stages and switched-off
-- fields never block (review of PR 6: a field may point at a stage that was hidden later).
-- ---------------------------------------------------------------------------

create or replace function app.job_missing_fields(p_job_id uuid, p_target_stage_id uuid) returns integer
language sql stable security definer
set search_path = ''
as $$
  select count(*)::int
  from public.jobs j
  join public.workspace_stages target on target.tenant_id = j.tenant_id and target.id = p_target_stage_id
  join public.workspace_custom_fields f on f.tenant_id = j.tenant_id and f.workspace_id = j.workspace_id and f.is_active
  join public.workspace_stages req on req.tenant_id = f.tenant_id and req.id = f.required_before_stage_id and not req.is_hidden
  where j.id = p_job_id
    and req.sort_order <= target.sort_order
    and not exists (select 1 from public.job_custom_values v
                    where v.tenant_id = j.tenant_id and v.job_id = j.id and v.field_id = f.id and v.deleted_at is null
                      and num_nonnulls(v.value_text, v.value_number, v.value_date, v.value_bool, v.value_attachment_id) = 1
                      and (v.value_text is null or btrim(v.value_text) <> ''))
$$;

-- Money conditions for Completed (Phase 1 section 7.6: invoice rows, balance due). The money
-- module replaces this body when invoice rows and payments exist; until then nothing blocks.
create or replace function app.job_money_blockers(p_job_id uuid) returns text[]
language sql stable security definer
set search_path = ''
as $$
  select '{}'::text[]
$$;

comment on function app.job_money_blockers(uuid) is
  'Hook for the money module: reasons (language keys) a job cannot be Completed yet. Empty until money lands.';

-- Every reason a job cannot be Completed yet, as short keys the screen translates.
create or replace function app.job_completion_blockers(p_job_id uuid) returns text[]
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_job       public.jobs;
  v_proof     text;
  v_completed uuid;
  v_out       text[] := '{}';
begin
  select * into v_job from public.jobs where id = p_job_id;
  if v_job.id is null then
    return array['not_found'];
  end if;
  if v_job.is_number_pending
     or (select c.mobile from public.customers c where c.tenant_id = v_job.tenant_id and c.id = v_job.customer_id) is null then
    v_out := v_out || 'mobile_pending'::text;
  end if;
  select w.proof_of_delivery into v_proof from public.workspaces w where w.tenant_id = v_job.tenant_id and w.id = v_job.workspace_id;
  if v_proof in ('photo', 'photo_or_note') then
    if not exists (select 1 from public.attachments a
                   where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.purpose = 'proof_of_delivery'
                     and a.deleted_at is null and a.erased_at is null)
       and not (v_proof = 'photo_or_note' and v_job.proof_note is not null) then
      v_out := v_out || 'proof_needed'::text;
    end if;
  end if;
  select s.id into v_completed from public.workspace_stages s
  where s.tenant_id = v_job.tenant_id and s.workspace_id = v_job.workspace_id and s.tag = 'completed';
  if app.job_missing_fields(v_job.id, v_completed) > 0 then
    v_out := v_out || 'fields_missing'::text;
  end if;
  return v_out || app.job_money_blockers(v_job.id);
end;
$$;

-- ---------------------------------------------------------------------------
-- Rules on other modules' tables that exist because jobs exist.
-- ---------------------------------------------------------------------------

-- Workspace type cannot change once a job exists (Phase 1 section 5.1). Applies to everyone.
create or replace function app.tg_workspaces_type_locked() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if new.workspace_type is distinct from old.workspace_type
     and exists (select 1 from public.jobs j where j.tenant_id = old.tenant_id and j.workspace_id = old.id) then
    raise exception 'The workspace type cannot change once a job exists.' using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger workspaces_type_locked before update of workspace_type on public.workspaces
  for each row execute function app.tg_workspaces_type_locked();

-- A stage with open jobs in it cannot be hidden (Phase 1 section 5.2). This also stops the
-- Verification switch going off while jobs wait in Verification.
create or replace function app.tg_workspace_stages_open_jobs() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if new.is_hidden and not old.is_hidden
     and exists (select 1 from public.jobs j
                 where j.tenant_id = old.tenant_id and j.stage_id = old.id
                   and j.completed_at is null and j.cancelled_at is null) then
    raise exception 'Jobs are still in this stage. Move them on before hiding it.' using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger workspace_stages_open_jobs before update of is_hidden on public.workspace_stages
  for each row execute function app.tg_workspace_stages_open_jobs();

-- ---------------------------------------------------------------------------
-- Recycle bin register: whenever a note, address, attachment or custom value is soft-deleted, an
-- entry is added; when it is restored, the entry is closed.
-- ---------------------------------------------------------------------------

create or replace function app.tg_recycle_bin_register() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_row      jsonb := to_jsonb(new);
  v_customer uuid := (v_row ->> 'customer_id')::uuid;
  v_job      uuid := (v_row ->> 'job_id')::uuid;
begin
  if tg_table_name = 'job_custom_values' then
    select j.customer_id into v_customer from public.jobs j where j.tenant_id = new.tenant_id and j.id = v_job;
  end if;
  if old.deleted_at is null and new.deleted_at is not null then
    insert into public.recycle_bin (tenant_id, record_table, record_id, customer_id, job_id, deleted_at, deleted_by, delete_reason)
    values (new.tenant_id, tg_table_name, new.id, v_customer, v_job, new.deleted_at,
            (v_row ->> 'deleted_by')::uuid, nullif(btrim(v_row ->> 'delete_reason'), ''))
    on conflict do nothing;
  elsif old.deleted_at is not null and new.deleted_at is null then
    update public.recycle_bin rb
    set restored_at = now(), restored_by = coalesce(app.current_staff_id(), rb.deleted_by, rb.created_by)
    where rb.tenant_id = new.tenant_id and rb.record_table = tg_table_name and rb.record_id = new.id
      and rb.restored_at is null;
  end if;
  return null;
end;
$$;

create trigger customer_addresses_recycle_bin after update of deleted_at on public.customer_addresses
  for each row execute function app.tg_recycle_bin_register();
create trigger customer_notes_recycle_bin after update of deleted_at on public.customer_notes
  for each row execute function app.tg_recycle_bin_register();
create trigger attachments_recycle_bin after update of deleted_at on public.attachments
  for each row execute function app.tg_recycle_bin_register();
create trigger job_custom_values_recycle_bin after update of deleted_at on public.job_custom_values
  for each row execute function app.tg_recycle_bin_register();

-- ---------------------------------------------------------------------------
-- A trip closes when every job on it is Completed or Cancelled (Phase 1 section 7.5).
-- ---------------------------------------------------------------------------

create or replace function app.tg_jobs_close_trip() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  if new.trip_id is not null and (new.completed_at is not null or new.cancelled_at is not null)
     and not exists (select 1 from public.jobs j
                     where j.tenant_id = new.tenant_id and j.trip_id = new.trip_id
                       and j.completed_at is null and j.cancelled_at is null) then
    update public.trips set closed_at = now()
    where tenant_id = new.tenant_id and id = new.trip_id and closed_at is null;
  end if;
  return null;
end;
$$;

create trigger jobs_close_trip after update of completed_at, cancelled_at on public.jobs
  for each row execute function app.tg_jobs_close_trip();

-- Job files are added only through public.add_job_attachment (it checks the job). A signed-in
-- user's direct statement may still add customer photos as before, but never a job file.
create or replace function app.tg_attachments_job_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if not app.is_untrusted() then
    return new;
  end if;
  if new.job_id is not null or new.purpose <> 'customer_photo' then
    if tg_op = 'INSERT' or new.job_id is distinct from old.job_id or new.purpose is distinct from old.purpose then
      raise exception 'Job files are added from the job sheet.' using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;

create trigger attachments_job_guard before insert or update on public.attachments
  for each row execute function app.tg_attachments_job_guard();
