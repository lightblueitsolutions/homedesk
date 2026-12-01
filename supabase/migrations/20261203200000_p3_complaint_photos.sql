-- Phase 3 step 10 follow-up: photos on a complaint (Ibrahim's open item from PR 61).
-- Decisions DL-1320 to DL-1327. Tier C: new file kind on a personal-data table, storage rule,
-- permissions (cards TC-P3M10-07 to TC-P3M10-09).
--
--   * Photos reuse the private "attachments" bucket and table (purpose 'complaint_photo'), under
--     the customer's folder: <tenant>/customers/<customer>/complaints/<complaint>/<random>.<ext>.
--     So the existing storage policies, signed 10-minute links, recycle bin and the anonymise
--     erase (which finds files by customer) cover them unchanged.
--   * Photos only (jpg, png, webp, heic), 5 MB each, up to 6 per complaint.
--   * Added and removed only through the server-only door public.complaint_photos_action (acts as
--     the person's live session, keeps the verified visitor address in the activity log). Only
--     someone who manages complaints in the branch may add or remove; a closed complaint is final.
--   * Removal is a soft delete with a reason (recycle bin). A signed-in user's direct statement can
--     never change a complaint photo.
--   * A person may open a photo (storage read) only while they may see the complaint itself and
--     the file is recorded against it.

-- ---------------------------------------------------------------------------
-- 1. The record
-- ---------------------------------------------------------------------------

alter table public.attachments add column complaint_id uuid;
alter table public.attachments
  add constraint attachments_complaint_fk foreign key (tenant_id, complaint_id)
  references public.complaints (tenant_id, id) on delete restrict;
create index attachments_complaint_idx on public.attachments (tenant_id, complaint_id);

alter table public.attachments drop constraint attachments_purpose_check;
alter table public.attachments
  add constraint attachments_purpose_check
  check (purpose in ('customer_photo', 'job_photo', 'verification_photo', 'proof_of_delivery', 'order_upload',
                     'checklist_photo', 'complaint_photo'));
alter table public.attachments drop constraint attachments_job_purpose_check;
alter table public.attachments
  add constraint attachments_job_purpose_check
  check (purpose in ('customer_photo', 'complaint_photo') or job_id is not null);
alter table public.attachments
  add constraint attachments_complaint_purpose_check
  check ((purpose = 'complaint_photo') = (complaint_id is not null));

comment on column public.attachments.complaint_id is
  'The complaint a complaint photo belongs to (purpose complaint_photo); null for every other file.';

-- A signed-in user's own statement can never change a complaint photo: removal goes through the
-- door, which keeps the closed-is-final rule. Same shape as the order upload guard, extended.
create or replace function app.tg_attachments_order_upload_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if app.is_untrusted() and (old.purpose in ('order_upload', 'complaint_photo')
                             or new.purpose in ('order_upload', 'complaint_photo')) then
    raise exception 'This file is removed from its own screen.' using errcode = '42501';
  end if;
  return new;
end;
$$;

-- Who may read the photo RECORDS (file name, complaint, uploader): anyone who may see the customer
-- could read every attachments row of that customer; a complaint photo record is now also hidden
-- from anyone who cannot see the complaint itself (the complaints read rule, applied through the
-- complaints table's own row level security). Every other file kind keeps exactly the old rule.
drop policy attachments_select on public.attachments;
create policy attachments_select on public.attachments for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and app.can_view_customer(customer_id)
          and (purpose <> 'complaint_photo'
               or complaint_id in (select c.id from public.complaints c)))
         or (select app.is_super_admin()));

-- ---------------------------------------------------------------------------
-- 2. Who may open a stored complaint photo. Same body as the order uploads migration for customer
--    and job paths, plus complaint paths: <tenant>/customers/<customer>/complaints/<complaint>/<file>.
--    The record, not the complaint's current customer, ties path to complaint (as for jobs).
-- ---------------------------------------------------------------------------

create or replace function app.can_use_attachment_path(p_name text) returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_parts     text[] := string_to_array(p_name, '/');
  v_customer  uuid;
  v_job       uuid;
  v_complaint uuid;
  v_branch    uuid;
  v_me        uuid;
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
      if v_parts[4] = 'jobs' then
        v_job := v_parts[5]::uuid;
      elsif v_parts[4] = 'complaints' then
        v_complaint := v_parts[5]::uuid;
      else
        return false;
      end if;
    end if;
  exception when others then
    return false;
  end;
  if v_job is null and v_complaint is null then
    return app.customer_status(app.current_tenant_id(), v_customer) is not null
       and app.can_view_customer(v_customer);
  end if;
  if v_complaint is not null then
    v_me := app.current_staff_id();
    select c.branch_id into v_branch from public.complaints c
    where c.tenant_id = app.current_tenant_id() and c.id = v_complaint
      and (c.assigned_staff_id = v_me or c.created_by = v_me
           or c.branch_id = any ((app.branch_ids_with('jobs.manage_complaints'))::uuid[]));
    return v_branch is not null
       and exists (select 1 from public.attachments a
                   where a.tenant_id = app.current_tenant_id() and a.complaint_id = v_complaint
                     and a.purpose = 'complaint_photo' and a.storage_path = p_name);
  end if;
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
  'customer (customer files), a visible job or a visible complaint with a file recorded at this path.';

-- ---------------------------------------------------------------------------
-- 3. Add and remove (reached only through the server door below)
-- ---------------------------------------------------------------------------

-- Records a photo about to be uploaded to the complaint's own folder (record first, then upload,
-- as for every file, DL-065). Records still waiting for their file count against the limit too.
-- add: complaint_id, storage_path, file_name, mime_type, size_bytes.
create or replace function app.complaint_photo_add(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_c      public.complaints;
  v_mime   text := p ->> 'mime_type';
  v_size   integer := (p ->> 'size_bytes')::integer;
  v_path   text := p ->> 'storage_path';
  v_prefix text;
  v_id     uuid;
begin
  v_c := app.complaints_load(nullif(p ->> 'complaint_id', '')::uuid);
  if v_c.status = 'closed' then
    perform app.jobs_fail('complaint_closed', 'This complaint is closed.');
  end if;
  if v_mime is null or v_mime not in ('image/jpeg', 'image/png', 'image/webp', 'image/heic') then
    perform app.jobs_fail('file_type_invalid', 'This type of file is not accepted here.');
  end if;
  if v_size is null or v_size < 1 or v_size > 5242880 then
    perform app.jobs_fail('file_too_big', 'A photo can be up to 5 MB.');
  end if;
  if (select count(*) from public.attachments a
      where a.tenant_id = v_c.tenant_id and a.complaint_id = v_c.id and a.purpose = 'complaint_photo'
        and a.deleted_at is null and a.erased_at is null) >= 6 then
    perform app.jobs_fail('photo_limit', 'This complaint already has the most photos allowed.');
  end if;
  v_prefix := v_c.tenant_id::text || '/customers/' || v_c.customer_id::text || '/complaints/' || v_c.id::text || '/';
  if v_path is null
     or v_path !~ ('^' || v_prefix
                   || '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp|heic)$') then
    perform app.jobs_fail('path_invalid', 'The file is not in this complaint''s folder.', '42501');
  end if;
  insert into public.attachments (tenant_id, customer_id, complaint_id, purpose, storage_path, file_name, mime_type,
                                  size_bytes, created_by)
  values (v_c.tenant_id, v_c.customer_id, v_c.id, 'complaint_photo', v_path,
          left(coalesce(nullif(btrim(p ->> 'file_name'), ''), 'photo'), 200), v_mime, v_size, app.current_staff_id())
  returning id into v_id;
  return jsonb_build_object('id', v_id);
end;
$$;

-- Removes a complaint photo with a reason (to the recycle bin). remove: attachment_id, reason.
create or replace function app.complaint_photo_remove(p jsonb) returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_file   public.attachments;
  v_c      public.complaints;
  v_reason text := nullif(btrim(p ->> 'reason'), '');
begin
  select * into v_file from public.attachments a
  where a.id = nullif(p ->> 'attachment_id', '')::uuid and a.tenant_id = app.current_tenant_id()
    and a.purpose = 'complaint_photo'
  for update;
  if v_file.id is null then
    perform app.jobs_fail('not_found', 'Photo not found.', 'P0002');
  end if;
  v_c := app.complaints_load(v_file.complaint_id);
  if v_c.status = 'closed' then
    perform app.jobs_fail('complaint_closed', 'This complaint is closed.');
  end if;
  if v_file.deleted_at is not null or v_file.erased_at is not null then
    perform app.jobs_fail('already_removed', 'This photo is already removed.');
  end if;
  if v_reason is null or char_length(v_reason) > 300 then
    perform app.jobs_fail('reason_required', 'Say why the photo is removed.');
  end if;
  update public.attachments
  set deleted_at = now(), deleted_by = app.current_staff_id(), delete_reason = v_reason
  where id = v_file.id;
  return jsonb_build_object('id', v_file.id);
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. Read: the photos of a complaint and what the person may do (no links: the server signs
--    10-minute links). Null when the person may not see the complaint.
-- ---------------------------------------------------------------------------

create or replace function public.complaint_photos(p_complaint_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_c     public.complaints;
  v_me    uuid := app.current_staff_id();
  v_can   boolean;
  v_count integer;
begin
  select * into v_c from public.complaints c
  where c.id = p_complaint_id and c.tenant_id = app.current_tenant_id()
    and (c.assigned_staff_id = v_me or c.created_by = v_me
         or c.branch_id = any ((app.branch_ids_with('jobs.manage_complaints'))::uuid[]));
  if v_c.id is null then
    return null;
  end if;
  v_can := v_c.status <> 'closed' and app.complaints_can_manage(v_c.branch_id);
  select count(*)::int into v_count from public.attachments a
  where a.tenant_id = v_c.tenant_id and a.complaint_id = v_c.id and a.purpose = 'complaint_photo'
    and a.deleted_at is null and a.erased_at is null;
  return jsonb_build_object(
    'max_photos', 6,
    'max_file_mb', 5,
    'can_add', v_can and v_count < 6,
    'photos', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', a.id, 'file_name', a.file_name, 'mime_type', a.mime_type, 'size_bytes', a.size_bytes,
               'storage_path', a.storage_path, 'at', a.created_at,
               'by', (select sd.full_name from public.staff_directory() sd where sd.id = a.created_by),
               'is_stored', exists (select 1 from storage.objects o
                                    where o.bucket_id = 'attachments' and o.name = a.storage_path
                                      and (o.metadata ->> 'size')::bigint = a.size_bytes),
               'can_remove', v_can) order by a.created_at, a.id)
      from public.attachments a
      where a.tenant_id = v_c.tenant_id and a.complaint_id = v_c.id and a.purpose = 'complaint_photo'
        and a.deleted_at is null and a.erased_at is null), '[]'::jsonb));
end;
$$;

comment on function public.complaint_photos(uuid) is
  'The photos of a complaint (no links: the server signs 10-minute links) and what the person may do; null when they may not see it.';

-- ---------------------------------------------------------------------------
-- 5. The server-only door (same design as complaints_action)
-- ---------------------------------------------------------------------------

create or replace function public.complaint_photos_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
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
  if jsonb_typeof(v) <> 'object' then
    perform app.jobs_fail('value_invalid', 'Not valid.', '22023');
  end if;
  case p_action
    when 'add' then v_out := app.complaint_photo_add(v);
    when 'remove' then v_out := app.complaint_photo_remove(v);
    else perform app.jobs_fail('value_invalid', 'Unknown action.', '22023');
  end case;
  return jsonb_build_object('ok', true, 'data', v_out);
exception
  when invalid_text_representation or numeric_value_out_of_range or datetime_field_overflow or invalid_datetime_format then
    raise exception 'A value is not valid.' using errcode = '22023', hint = 'value_invalid';
end;
$$;

comment on function public.complaint_photos_action(uuid, inet, text, jsonb) is
  'Server only: adds or removes a complaint photo as the person of a live session, logging the verified visitor address.';

-- ---------------------------------------------------------------------------
-- 6. Rights
-- ---------------------------------------------------------------------------

revoke execute on function
  app.tg_attachments_order_upload_guard(), app.can_use_attachment_path(text),
  app.complaint_photo_add(jsonb), app.complaint_photo_remove(jsonb),
  public.complaint_photos(uuid), public.complaint_photos_action(uuid, inet, text, jsonb)
from public, anon, authenticated;

grant execute on function
  app.tg_attachments_order_upload_guard(), app.can_use_attachment_path(text),
  app.complaint_photo_add(jsonb), app.complaint_photo_remove(jsonb),
  public.complaint_photos(uuid), public.complaint_photos_action(uuid, inet, text, jsonb)
to service_role;

-- Signed-in users read photos directly; the guard trigger and the path rule run as them.
grant execute on function public.complaint_photos(uuid), app.tg_attachments_order_upload_guard(),
  app.can_use_attachment_path(text)
to authenticated;
