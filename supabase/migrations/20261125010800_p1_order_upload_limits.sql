-- Order uploads: largest file and most files, set by the company (P1-M8 follow-up, Ibrahim 23 Nov 2026).
-- Card TC-P1M8-06, decision DL-409.
--
-- Each upload rule gets "Largest file" (1 to 5 MB, 5 by default) beside "Most files on one order".
-- 5 MB is the platform ceiling: the private attachments bucket refuses anything larger for every
-- company. The add function checks the company's limit when the file is recorded, and a file now
-- counts (and shows as added) only when storage holds it at exactly the recorded size, so a larger
-- file sent with the upload ticket can never satisfy a rule.

-- ---------------------------------------------------------------------------
-- 1. The setting
-- ---------------------------------------------------------------------------

alter table public.workspace_upload_rules
  add column max_file_mb integer not null default 5 check (max_file_mb between 1 and 5);

comment on column public.workspace_upload_rules.max_file_mb is
  'Largest file in MB, set by the company (DL-409); 5 MB is the attachments bucket''s own ceiling.';

-- ---------------------------------------------------------------------------
-- 2. Stored means stored at the recorded size
-- ---------------------------------------------------------------------------

create or replace function app.order_upload_is_stored(p_path text, p_size_bytes integer) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (select 1 from storage.objects o
                 where o.bucket_id = 'attachments' and o.name = p_path
                   and (o.metadata ->> 'size') ~ '^[0-9]+$'
                   and (o.metadata ->> 'size')::bigint = p_size_bytes)
$$;

create or replace function app.order_upload_count(p_tenant_id uuid, p_job_id uuid) returns integer
language sql stable security definer
set search_path = ''
as $$
  select count(*)::int from public.attachments a
  where a.tenant_id = p_tenant_id and a.job_id = p_job_id and a.purpose = 'order_upload'
    and a.deleted_at is null and a.erased_at is null
    and app.order_upload_is_stored(a.storage_path, a.size_bytes)
$$;

-- ---------------------------------------------------------------------------
-- 3. The company's limit when recording, the stored check when removing, the limit on screen
-- ---------------------------------------------------------------------------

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
  if p_size_bytes is null or p_size_bytes < 1 or p_size_bytes > v_rule.max_file_mb * 1048576 then
    perform app.jobs_fail('file_too_big', format('A file can be up to %s MB here.', v_rule.max_file_mb));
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
  v_stored := app.order_upload_is_stored(v_file.storage_path, v_file.size_bytes);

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
    'max_file_mb', v_rule.max_file_mb,
    'required_stage_name', v_stage,
    'is_missing', v_rule.is_mandatory and v_count = 0,
    'is_locked', v_req is not null and (v_job.completed_at is not null or coalesce(v_at, -1) >= v_req) and v_count <= 1,
    'can_add', v_edit,
    'files', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', a.id, 'file_name', a.file_name, 'mime_type', a.mime_type, 'size_bytes', a.size_bytes,
               'storage_path', a.storage_path, 'at', a.created_at,
               'by', (select sd.full_name from public.staff_directory() sd where sd.id = a.created_by),
               'is_stored', app.order_upload_is_stored(a.storage_path, a.size_bytes),
               'can_remove', v_job.cancelled_at is null and app.jobs_can_edit(v_job)
                             and ((a.created_by = v_me and v_job.completed_at is null)
                                  or app.is_owner() or app.manages_branch(v_job.branch_id)))
             order by a.created_at)
      from public.attachments a
      where a.tenant_id = v_job.tenant_id and a.job_id = v_job.id and a.purpose = 'order_upload'
        and a.deleted_at is null and a.erased_at is null), '[]'::jsonb));
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. Rights (the replaced functions keep theirs)
-- ---------------------------------------------------------------------------

revoke execute on function app.order_upload_is_stored(text, integer) from public, anon, authenticated;
grant execute on function app.order_upload_is_stored(text, integer) to service_role;
