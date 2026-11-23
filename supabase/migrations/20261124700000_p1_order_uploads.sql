-- P1-M8 Order uploads (Ibrahim, 23 Nov 2026): per workspace, the company can ask for a photo or a
-- file on its orders, separately for one-off orders and for recurring orders, as optional or
-- mandatory. A mandatory upload must be on the order before it moves to the stage the company
-- picks (Completed when none is picked).
--
-- Tier C (schema, permissions, compliance data). Design (DL-400 to DL-409):
--   * Rules live in workspace_upload_rules: exactly two rows per workspace (one_off, recurring),
--     made by the database when a workspace is added, never deleted, switched with toggles.
--   * Files reuse the private "attachments" bucket and table (purpose 'order_upload'), under the
--     job's own folder, so the existing storage policies, signed 10-minute links, recycle bin and
--     anonymise erase cover them unchanged.
--   * Uploads are added and removed only through the server-only door public.order_uploads_action
--     (acts as the person's live session, keeps the verified visitor address in the activity log).
--   * A file counts only when storage really holds it, so a recorded-but-never-uploaded file never
--     satisfies a mandatory rule.
--   * Removal is a soft delete with a reason (recycle bin, activity log). The last file of a
--     mandatory rule cannot be removed once the order has passed the required stage: add the
--     replacement first. A signed-in user's direct statement can never change an order upload.
--   * Enforcement is a trigger on jobs.stage_id, so every path that moves an order forward
--     (job sheet, phone, any later module) is checked, not only the screens.

-- ---------------------------------------------------------------------------
-- 1. The rules table
-- ---------------------------------------------------------------------------

create table public.workspace_upload_rules (
  id                        uuid primary key default gen_random_uuid(),
  tenant_id                 uuid not null references public.tenants (id) on delete restrict,
  workspace_id              uuid not null,
  order_kind                text not null check (order_kind in ('one_off', 'recurring')),
  is_on                     boolean not null default false,
  is_mandatory              boolean not null default false,
  file_kind                 text not null default 'photo' check (file_kind in ('photo', 'photo_or_pdf')),
  -- Null means "before Completed".
  required_before_stage_id  uuid,
  instruction               text check (char_length(btrim(instruction)) between 2 and 120),
  max_files                 integer not null default 3 check (max_files between 1 and 10),
  created_at                timestamptz not null default now(),
  created_by                uuid,
  updated_at                timestamptz,
  unique (tenant_id, id),
  unique (tenant_id, workspace_id, order_kind),
  foreign key (tenant_id, workspace_id) references public.workspaces (tenant_id, id) on delete restrict,
  foreign key (tenant_id, workspace_id, required_before_stage_id)
    references public.workspace_stages (tenant_id, workspace_id, id) on delete restrict,
  foreign key (tenant_id, created_by) references public.staff_profiles (tenant_id, id) on delete restrict
);

create index workspace_upload_rules_stage_idx
  on public.workspace_upload_rules (tenant_id, workspace_id, required_before_stage_id);
create index workspace_upload_rules_created_by_idx on public.workspace_upload_rules (tenant_id, created_by);

comment on table public.workspace_upload_rules is
  'Per workspace: whether one-off and recurring orders ask for a photo or file, optional or mandatory, '
  'and before which stage. Two rows per workspace, made by the database; never deleted.';
comment on column public.workspace_upload_rules.required_before_stage_id is
  'The stage a mandatory upload is needed before. Null = before Completed.';

create trigger workspace_upload_rules_row_defaults before insert or update on public.workspace_upload_rules
  for each row execute function app.tg_row_defaults();
create trigger workspace_upload_rules_activity after insert or update on public.workspace_upload_rules
  for each row execute function app.tg_activity_log('settings.upload_rule');

-- Rules: the workspace and kind never change; the stage must be a working stage (not New, which
-- every order starts in, and not Cancelled); the instruction is trimmed.
create or replace function app.tg_workspace_upload_rules_guard() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_tag text;
begin
  if tg_op = 'UPDATE' and (new.workspace_id is distinct from old.workspace_id
                           or new.order_kind is distinct from old.order_kind) then
    raise exception 'An upload rule stays with its workspace and order kind.' using errcode = '42501';
  end if;
  if new.required_before_stage_id is not null then
    select s.tag into v_tag from public.workspace_stages s
    where s.tenant_id = new.tenant_id and s.id = new.required_before_stage_id;
    if v_tag in ('new', 'cancelled') then
      raise exception 'Choose a stage after New.' using errcode = '23514', hint = 'upload_stage_invalid';
    end if;
  end if;
  new.instruction := nullif(btrim(new.instruction), '');
  return new;
end;
$$;

create trigger workspace_upload_rules_guard before insert or update on public.workspace_upload_rules
  for each row execute function app.tg_workspace_upload_rules_guard();

-- Every workspace gets its two rules, switched off, the moment it is added.
create or replace function app.tg_workspaces_upload_rules() returns trigger
language plpgsql security definer
set search_path = ''
as $$
begin
  insert into public.workspace_upload_rules (tenant_id, workspace_id, order_kind)
  values (new.tenant_id, new.id, 'one_off'), (new.tenant_id, new.id, 'recurring')
  on conflict (tenant_id, workspace_id, order_kind) do nothing;
  return new;
end;
$$;

create trigger workspaces_upload_rules after insert on public.workspaces
  for each row execute function app.tg_workspaces_upload_rules();

insert into public.workspace_upload_rules (tenant_id, workspace_id, order_kind)
select w.tenant_id, w.id, k.kind
from public.workspaces w cross join (values ('one_off'), ('recurring')) k (kind)
on conflict (tenant_id, workspace_id, order_kind) do nothing;

-- Reads: every staff member of the tenant (the job sheet and phone screens need them).
-- Writes: "Manage settings", update only. Nobody inserts or deletes (the database makes the rows).
alter table public.workspace_upload_rules enable row level security;
revoke all on public.workspace_upload_rules from anon, authenticated, public;
grant select, update on public.workspace_upload_rules to authenticated;
grant all on public.workspace_upload_rules to service_role;

create policy workspace_upload_rules_select on public.workspace_upload_rules for select to authenticated
  using (tenant_id = (select app.current_tenant_id()) or (select app.is_super_admin()));
create policy workspace_upload_rules_update on public.workspace_upload_rules for update to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('access.manage_settings')))
         or (select app.is_super_admin()))
  with check ((tenant_id = (select app.current_tenant_id()) and (select app.has_permission('access.manage_settings')))
              or (select app.is_super_admin()));

-- ---------------------------------------------------------------------------
-- 2. Order uploads are attachments with purpose 'order_upload'
-- ---------------------------------------------------------------------------

alter table public.attachments drop constraint attachments_purpose_check;
alter table public.attachments
  add constraint attachments_purpose_check
  check (purpose in ('customer_photo', 'job_photo', 'verification_photo', 'proof_of_delivery', 'order_upload'));

-- A signed-in user's own statement can never change an order upload (not even the 24-hour
-- uploader delete the customers module allows for photos): removal goes through the door, which
-- keeps the last file of a mandatory rule.
create or replace function app.tg_attachments_order_upload_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if app.is_untrusted() and (old.purpose = 'order_upload' or new.purpose = 'order_upload') then
    raise exception 'Order uploads are removed from the order screen.' using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger attachments_order_upload_guard before update on public.attachments
  for each row execute function app.tg_attachments_order_upload_guard();

-- Storage rule for job files (found while building this, DL-406): the jobs module stores job
-- files at <tenant>/customers/<customer>/jobs/<job>/<file> and said "the existing storage rule
-- covers them", but that rule accepted only 4-part customer paths, so no job photo, verification
-- photo or proof of delivery could ever reach storage (the upload was refused and the record went
-- to the recycle bin). Job paths are now accepted for people who may see that job in their own
-- company, for files recorded against that job. Customer paths keep exactly the old rule.
create or replace function app.can_use_attachment_path(p_name text) returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_parts    text[] := string_to_array(p_name, '/');
  v_customer uuid;
  v_job      uuid;
  v_branch   uuid;
begin
  if cardinality(v_parts) not in (4, 6) or p_name like '%..%' then
    return false;
  end if;
  if v_parts[1] is distinct from app.current_tenant_id()::text or v_parts[2] <> 'customers' then
    return false;
  end if;
  begin
    v_customer := v_parts[3]::uuid;
    if cardinality(v_parts) = 6 then
      if v_parts[4] <> 'jobs' then
        return false;
      end if;
      v_job := v_parts[5]::uuid;
    end if;
  exception when others then
    return false;
  end;
  if v_job is null then
    return app.customer_status(app.current_tenant_id(), v_customer) is not null
       and app.can_view_customer(v_customer);
  end if;
  -- The file must be recorded against this very job (review S1): a walk-in order that later gets
  -- an existing customer's number moves to that customer, but its files stay in the walk-in's
  -- folder and must stay openable. The record, not the job's current customer, ties path to job.
  select j.branch_id into v_branch from public.jobs j
  where j.tenant_id = app.current_tenant_id() and j.id = v_job;
  return v_branch is not null
     and app.can_see_job(v_branch, v_job)
     and exists (select 1 from public.attachments a
                 where a.tenant_id = app.current_tenant_id() and a.job_id = v_job and a.storage_path = p_name);
end;
$$;

comment on function app.can_use_attachment_path(text) is
  'True when the signed-in user may read this path in the attachments bucket: own tenant, and a visible '
  'customer (customer files) or a visible job with a file recorded at this path (job files).';

-- ---------------------------------------------------------------------------
-- 3. The rule of an order, and whether its mandatory upload is still missing
-- ---------------------------------------------------------------------------

create or replace function app.order_upload_rule(p_job public.jobs) returns public.workspace_upload_rules
language sql stable security definer
set search_path = ''
as $$
  select r.* from public.workspace_upload_rules r
  where r.tenant_id = p_job.tenant_id and r.workspace_id = p_job.workspace_id
    and r.order_kind = case when p_job.recurring_plan_id is null then 'one_off' else 'recurring' end
$$;

comment on function app.order_upload_rule(public.jobs) is
  'The upload rule of an order: its workspace and whether it came from a recurring order.';

-- Files that count: an order upload in use whose file storage really holds.
create or replace function app.order_upload_count(p_tenant_id uuid, p_job_id uuid) returns integer
language sql stable security definer
set search_path = ''
as $$
  select count(*)::int from public.attachments a
  where a.tenant_id = p_tenant_id and a.job_id = p_job_id and a.purpose = 'order_upload'
    and a.deleted_at is null and a.erased_at is null
    and exists (select 1 from storage.objects o where o.bucket_id = 'attachments' and o.name = a.storage_path)
$$;

-- The sort position of the stage a mandatory upload is needed before (Completed when none picked
-- or when the picked stage is hidden), or null when the order needs no upload.
create or replace function app.order_upload_required_sort(p_job public.jobs) returns integer
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_rule public.workspace_upload_rules;
  v_sort integer;
begin
  v_rule := app.order_upload_rule(p_job);
  if v_rule.id is null or not v_rule.is_on or not v_rule.is_mandatory then
    return null;
  end if;
  select s.sort_order into v_sort from public.workspace_stages s
  where s.tenant_id = p_job.tenant_id and s.id = v_rule.required_before_stage_id and not s.is_hidden;
  return coalesce(v_sort, 999999);
end;
$$;

-- True when moving the order to this stage needs an upload it does not have yet.
create or replace function app.order_upload_blocks(p_job public.jobs, p_to_sort integer) returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_req integer;
begin
  v_req := app.order_upload_required_sort(p_job);
  return v_req is not null and p_to_sort >= v_req and app.order_upload_count(p_job.tenant_id, p_job.id) = 0;
end;
$$;

-- Every forward move of an order (any screen, any module, any role) is checked here. Moves to
-- On hold and to Cancelled, and moves back from a working stage, are never blocked. A move OUT of
-- On hold counts as forward whatever its position (review S2), so "On hold, then the needed
-- stage" cannot step past the rule.
create or replace function app.tg_jobs_order_upload_required() returns trigger
language plpgsql security definer
set search_path = ''
as $$
declare
  v_to   public.workspace_stages;
  v_from public.workspace_stages;
begin
  if new.stage_id is null or new.stage_id is not distinct from old.stage_id then
    return new;
  end if;
  select * into v_to from public.workspace_stages s where s.tenant_id = new.tenant_id and s.id = new.stage_id;
  if v_to.tag in ('cancelled', 'on_hold', 'new') then
    return new;
  end if;
  select * into v_from from public.workspace_stages s where s.tenant_id = old.tenant_id and s.id = old.stage_id;
  if v_from.id is not null and v_from.tag <> 'on_hold' and v_to.sort_order <= v_from.sort_order then
    return new;
  end if;
  if app.order_upload_blocks(new, v_to.sort_order) then
    perform app.jobs_fail('upload_needed', 'Add the required photo or file to this order first.');
  end if;
  return new;
end;
$$;

create trigger jobs_order_upload_required before update of stage_id on public.jobs
  for each row execute function app.tg_jobs_order_upload_required();

-- Completion blockers (shown on the job sheet and phone before Complete is tapped) now include the
-- missing upload. Same body as the jobs module's, plus one line.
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
  -- Own company only for signed-in callers (review N3); the server's own calls have no tenant.
  select * into v_job from public.jobs
  where id = p_job_id and (app.current_tenant_id() is null or tenant_id = app.current_tenant_id());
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
  if app.order_upload_blocks(v_job, 999999) then
    v_out := v_out || 'upload_needed'::text;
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
-- 4. Add and remove (reached only through the server door below)
-- ---------------------------------------------------------------------------

create or replace function app.order_upload_mime_ok(p_file_kind text, p_mime text) returns boolean
language sql immutable
set search_path = ''
as $$
  select p_mime in ('image/jpeg', 'image/png', 'image/webp', 'image/heic')
      or (p_file_kind = 'photo_or_pdf' and p_mime = 'application/pdf')
$$;

-- Records a file about to be uploaded to the order's own folder (record first, then upload, as
-- for every job file, DL-065). Anyone who may work on the order adds it: the staff on it, the
-- desk, the branch manager, the Owner; after Completed only within the edit window.
create or replace function app.add_order_upload(p_job_id uuid, p_storage_path text, p_file_name text,
                                                p_mime_type text, p_size_bytes integer) returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller record;
  v_job    public.jobs;
  v_rule   public.workspace_upload_rules;
  v_prefix text;
  v_id     uuid;
begin
  select * into v_caller from app.jobs_caller();
  v_job := app.jobs_load(p_job_id);
  if v_job.cancelled_at is not null then
    perform app.jobs_fail('job_ended', 'This order is cancelled.');
  end if;
  if not app.jobs_can_edit(v_job) then
    if v_job.completed_at is not null then
      perform app.jobs_fail('edit_closed', 'This order is completed. Only the branch manager (for a few days) or the Owner can add files.', '42501');
    end if;
    perform app.jobs_fail('not_allowed', 'You cannot add files to this order.', '42501');
  end if;
  v_rule := app.order_upload_rule(v_job);
  if v_rule.id is null or not v_rule.is_on then
    perform app.jobs_fail('upload_off', 'This workspace does not ask for uploads on this order.');
  end if;
  if not app.order_upload_mime_ok(v_rule.file_kind, p_mime_type) then
    perform app.jobs_fail('file_type_invalid', 'This type of file is not accepted here.');
  end if;
  if p_size_bytes is null or p_size_bytes < 1 or p_size_bytes > 5242880 then
    perform app.jobs_fail('file_too_big', 'A file can be up to 5 MB.');
  end if;
  -- Records still waiting for their file count against the limit too, so the limit cannot be
  -- stepped around by recording many at once.
  if (select count(*) from public.attachments a
      where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.purpose = 'order_upload'
        and a.deleted_at is null and a.erased_at is null) >= v_rule.max_files then
    perform app.jobs_fail('upload_limit', 'This order already has the most files allowed.');
  end if;
  v_prefix := v_job.tenant_id::text || '/customers/' || v_job.customer_id::text || '/jobs/' || v_job.id::text || '/';
  if p_storage_path is null
     or p_storage_path !~ ('^' || v_prefix
                           || '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp|heic|pdf)$') then
    perform app.jobs_fail('path_invalid', 'The file is not in this order''s folder.', '42501');
  end if;
  insert into public.attachments (tenant_id, customer_id, job_id, purpose, storage_path, file_name, mime_type,
                                  size_bytes, created_by)
  values (v_job.tenant_id, v_job.customer_id, v_job.id, 'order_upload', p_storage_path,
          left(coalesce(nullif(btrim(p_file_name), ''), 'file'), 200), p_mime_type, p_size_bytes, v_caller.staff_id)
  returning id into v_id;
  return v_id;
end;
$$;

-- Removes an order upload with a reason (to the recycle bin; restorable by the branch manager or
-- the Owner for 90 days). Who: the person who added it while the order is open, or anyone who may
-- edit the order (branch manager within the edit window, the Owner). A file whose upload never
-- finished (storage does not hold it) is removed by the person who added it at any time.
-- The last counted file of a mandatory rule stays once the order has passed the required stage.
create or replace function app.remove_order_upload(p_attachment_id uuid, p_reason text) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_caller   record;
  v_file     public.attachments;
  v_job      public.jobs;
  v_stored   boolean;
  v_req      integer;
  v_at       integer;
begin
  select * into v_caller from app.jobs_caller();
  select * into v_file from public.attachments a
  where a.id = p_attachment_id and a.tenant_id = v_caller.tenant_id and a.purpose = 'order_upload'
  for update;
  if v_file.id is null then
    perform app.jobs_fail('not_found', 'File not found.', 'P0002');
  end if;
  v_job := app.jobs_load(v_file.job_id);
  if v_file.deleted_at is not null or v_file.erased_at is not null then
    perform app.jobs_fail('already_removed', 'This file is already removed.');
  end if;
  if nullif(btrim(p_reason), '') is null or char_length(btrim(p_reason)) > 300 then
    perform app.jobs_fail('reason_required', 'Say why the file is removed.');
  end if;
  v_stored := exists (select 1 from storage.objects o where o.bucket_id = 'attachments' and o.name = v_file.storage_path);

  if not v_stored and v_file.created_by = v_caller.staff_id then
    null; -- the upload never finished: the person who started it tidies it away
  elsif not ((v_file.created_by = v_caller.staff_id and v_job.completed_at is null and v_job.cancelled_at is null
              and app.jobs_can_edit(v_job))
             or ((app.is_owner() or app.manages_branch(v_job.branch_id)) and app.jobs_can_edit(v_job))) then
    perform app.jobs_fail('not_allowed', 'Only the person who added it, the branch manager or the Owner can remove this file.', '42501');
  end if;

  if v_stored then
    v_req := app.order_upload_required_sort(v_job);
    select s.sort_order into v_at from public.workspace_stages s where s.tenant_id = v_job.tenant_id and s.id = v_job.stage_id;
    if v_req is not null
       and (v_job.completed_at is not null or coalesce(v_at, -1) >= v_req)
       and app.order_upload_count(v_job.tenant_id, v_job.id) <= 1 then
      perform app.jobs_fail('upload_last_needed', 'This order needs this file. Add the replacement first, then remove this one.');
    end if;
  end if;

  update public.attachments
  set deleted_at = now(), deleted_by = v_caller.staff_id, delete_reason = btrim(p_reason)
  where id = v_file.id;
end;
$$;

-- ---------------------------------------------------------------------------
-- 5. Reads: the order's rule, its files and what the person may do (row level security applies:
--    a person who cannot see the order gets null).
-- ---------------------------------------------------------------------------

create or replace function public.order_uploads(p_job_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_job   public.jobs;
  v_rule  public.workspace_upload_rules;
  v_stage text;
  v_edit  boolean;
  v_req   integer;
  v_at    integer;
  v_count integer;
  v_me    uuid := app.current_staff_id();
begin
  select * into v_job from public.jobs j where j.id = p_job_id and j.tenant_id = app.current_tenant_id();
  if v_job.id is null or not app.can_see_job(v_job.branch_id, v_job.id) then
    return null;
  end if;
  v_rule := app.order_upload_rule(v_job);
  if v_rule.id is null or not v_rule.is_on then
    return jsonb_build_object('is_on', false);
  end if;
  select coalesce((select s.name from public.workspace_stages s
                   where s.tenant_id = v_job.tenant_id and s.id = v_rule.required_before_stage_id and not s.is_hidden),
                  (select s.name from public.workspace_stages s
                   where s.tenant_id = v_job.tenant_id and s.workspace_id = v_job.workspace_id and s.tag = 'completed'))
  into v_stage;
  v_edit := v_job.cancelled_at is null and app.jobs_can_edit(v_job);
  v_req := app.order_upload_required_sort(v_job);
  select s.sort_order into v_at from public.workspace_stages s where s.tenant_id = v_job.tenant_id and s.id = v_job.stage_id;
  v_count := app.order_upload_count(v_job.tenant_id, v_job.id);
  return jsonb_build_object(
    'is_on', true,
    'is_mandatory', v_rule.is_mandatory,
    'file_kind', v_rule.file_kind,
    'instruction', v_rule.instruction,
    'max_files', v_rule.max_files,
    'required_stage_name', v_stage,
    'is_missing', v_rule.is_mandatory and v_count = 0,
    'is_locked', v_req is not null and (v_job.completed_at is not null or coalesce(v_at, -1) >= v_req) and v_count <= 1,
    'can_add', v_edit,
    'files', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', a.id, 'file_name', a.file_name, 'mime_type', a.mime_type, 'size_bytes', a.size_bytes,
               'storage_path', a.storage_path, 'at', a.created_at,
               'by', (select sd.full_name from public.staff_directory() sd where sd.id = a.created_by),
               'is_stored', exists (select 1 from storage.objects o where o.bucket_id = 'attachments' and o.name = a.storage_path),
               'can_remove', v_job.cancelled_at is null and app.jobs_can_edit(v_job)
                             and ((a.created_by = v_me and v_job.completed_at is null)
                                  or app.is_owner() or app.manages_branch(v_job.branch_id)))
             order by a.created_at)
      from public.attachments a
      where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.purpose = 'order_upload'
        and a.deleted_at is null and a.erased_at is null), '[]'::jsonb));
end;
$$;

comment on function public.order_uploads(uuid) is
  'The upload rule of an order, its files (no links: the server signs 10-minute links) and what the person may do.';

-- ---------------------------------------------------------------------------
-- 6. The server-only door (same design as jobs_action): acts as the person's live session and
--    records the verified visitor address for the activity log.
-- ---------------------------------------------------------------------------

create or replace function public.order_uploads_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v     jsonb := coalesce(p_args, '{}'::jsonb);
  v_out jsonb;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  case p_action
    when 'add' then
      v_out := to_jsonb(app.add_order_upload(nullif(v ->> 'job_id', '')::uuid, v ->> 'storage_path', v ->> 'file_name',
                                             v ->> 'mime_type', (v ->> 'size_bytes')::integer));
    when 'remove' then
      perform app.remove_order_upload(nullif(v ->> 'attachment_id', '')::uuid, v ->> 'reason');
    else
      perform app.jobs_fail('value_invalid', 'Unknown upload action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
end;
$$;

comment on function public.order_uploads_action(uuid, inet, text, jsonb) is
  'Server only: adds or removes an order upload as the person of a live session, logging the verified visitor address.';

-- ---------------------------------------------------------------------------
-- 7. Rights
-- ---------------------------------------------------------------------------

revoke execute on function
  app.tg_workspace_upload_rules_guard(), app.tg_workspaces_upload_rules(), app.tg_attachments_order_upload_guard(),
  app.order_upload_rule(public.jobs), app.order_upload_count(uuid, uuid), app.order_upload_required_sort(public.jobs),
  app.order_upload_blocks(public.jobs, integer), app.tg_jobs_order_upload_required(), app.job_completion_blockers(uuid),
  app.order_upload_mime_ok(text, text), app.add_order_upload(uuid, text, text, text, integer),
  app.remove_order_upload(uuid, text), public.order_uploads(uuid),
  public.order_uploads_action(uuid, inet, text, jsonb)
from public, anon, authenticated;

grant execute on function
  app.tg_workspace_upload_rules_guard(), app.tg_workspaces_upload_rules(), app.tg_attachments_order_upload_guard(),
  app.order_upload_rule(public.jobs), app.order_upload_count(uuid, uuid), app.order_upload_required_sort(public.jobs),
  app.order_upload_blocks(public.jobs, integer), app.tg_jobs_order_upload_required(), app.job_completion_blockers(uuid),
  app.order_upload_mime_ok(text, text), app.add_order_upload(uuid, text, text, text, integer),
  app.remove_order_upload(uuid, text), public.order_uploads(uuid),
  public.order_uploads_action(uuid, inet, text, jsonb)
to service_role;

-- Signed-in users read their orders' uploads directly; triggers they fire need the rule helpers.
grant execute on function public.order_uploads(uuid), app.job_completion_blockers(uuid),
  app.tg_workspace_upload_rules_guard(), app.tg_attachments_order_upload_guard(), app.tg_jobs_order_upload_required(),
  app.tg_workspaces_upload_rules()
to authenticated;
