-- P3 step 12: staff documents (Phase 3 section 13; Tier C list item 9). Cards TC-P3M13-01 to 05,
-- decisions DL-1470 to DL-1489.
--
-- Section 13: a document has a type (company list: ID proof, Driving licence, Vehicle papers,
-- Other), a file, a number and an expiry date. Only the Owner and roles with "View staff documents"
-- can open them; every view is logged; the Owner gets an expiry alert 30 days before; files sit in a
-- separate private storage area.
--
-- Design:
--   * Files live in their own private bucket "staff-documents" (DL-1471). The only storage rule
--     lets a person add the one file the door just recorded for them (the upload ticket is asked as
--     that person). Nobody can read, replace or delete a file directly: the server makes a 60-second
--     read link with the server key ONLY after the door has checked the person and logged the view.
--   * Everything goes through one server-only door, public.staff_documents_action, which acts as the
--     person's live session and keeps the verified visitor address (same pattern as order uploads).
--   * Who (DL-1472, DL-1473):
--       - "Document desk" = the Owner, or "View staff documents" for a staff member the person can see
--         (app.can_see_staff); an Owner's documents only by an Owner. They add, open, correct.
--       - Any staff member may add their OWN document (phone-first "My documents"). They see their
--         own list (type, expiry, state) but cannot open files or see numbers unless they are desk.
--       - Only the Owner removes a document (section 16: "until the Owner removes them"). Removal is
--         a mark with a reason; the row, the view log and the file are kept (DL-1474).
--   * A document counts only when storage holds its file at the recorded size (DL-1475).
--   * Expiry: a nightly job sends each active Owner one bell notice per document when it is 30 days
--     or less from expiry (or already expired), once; changing the date arms it again (DL-1476).
--   * The activity log never holds the number, the path or the removal reason (hidden), and a view
--     is logged as "viewed" with the document id only (DL-1477).

-- ---------------------------------------------------------------------------
-- 1. Columns this step adds to its own table
-- ---------------------------------------------------------------------------

alter table public.staff_documents
  add column mime_type      text check (mime_type in ('image/jpeg', 'image/png', 'image/webp', 'image/heic', 'application/pdf')),
  add column size_bytes     integer check (size_bytes between 1 and 5242880),
  add column removed_reason text check (char_length(btrim(removed_reason)) between 2 and 300);

alter table public.staff_documents
  add constraint staff_documents_removed_reason_ck check (removed_reason is null or removed_at is not null);

comment on column public.staff_documents.size_bytes is
  'Recorded size; the file counts only when storage holds it at exactly this size (DL-1475).';
comment on column public.staff_documents.expiry_alert_at is
  'When the Owner was told this document is near expiry. Cleared when the expiry date changes (DL-1476).';

-- The file's type and size never change once recorded (the path already cannot, DL-1475).
create trigger staff_documents_file_frozen before update on public.staff_documents
  for each row execute function app.tg_p3_frozen('mime_type', 'size_bytes');

-- A removed document stays removed.
create or replace function app.tg_staff_documents_guard() returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if old.removed_at is not null and (new.removed_at is distinct from old.removed_at
                                     or new.removed_by is distinct from old.removed_by
                                     or new.removed_reason is distinct from old.removed_reason) then
    raise exception 'A removed document stays removed.' using errcode = '42501';
  end if;
  if new.expires_on is distinct from old.expires_on then
    new.expiry_alert_at := null;
  end if;
  return new;
end;
$$;

create trigger staff_documents_guard before update on public.staff_documents
  for each row execute function app.tg_staff_documents_guard();

-- The removal reason joins the number and the path as never written to the activity log.
drop trigger staff_documents_activity on public.staff_documents;
create trigger staff_documents_activity after insert or update on public.staff_documents
  for each row execute function app.tg_activity_log('access.staff_document', 'storage_path,document_number,removed_reason');

-- ---------------------------------------------------------------------------
-- 2. The private bucket. Signed-in users may only ADD the one file the door just recorded for them;
--    no rule lets anyone read, replace or delete a file (reads are 60-second links the server makes
--    only after the door has logged the view, DL-1471).
-- ---------------------------------------------------------------------------

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('staff-documents', 'staff-documents', false, 5242880,
        array['image/jpeg', 'image/png', 'image/webp', 'image/heic', 'application/pdf'])
on conflict (id) do update
  set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

-- May the signed-in user upload a file at this path? Only to a document they recorded in the last
-- hour, not removed, in their own company, and only once (no file there yet).
create or replace function app.staff_doc_can_upload(p_name text) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select app.current_tenant_id() is not null
     and p_name like app.current_tenant_id()::text || '/staff/%'
     and exists (select 1 from public.staff_documents d
                 where d.tenant_id = app.current_tenant_id() and d.storage_path = p_name
                   and d.created_by = app.current_staff_id() and d.removed_at is null
                   and d.created_at > now() - interval '1 hour')
     and not exists (select 1 from storage.objects o where o.bucket_id = 'staff-documents' and o.name = p_name)
$$;

comment on function app.staff_doc_can_upload(text) is
  'True when the signed-in user may add the file of a staff document they recorded in the last hour (once).';

create policy staff_documents_bucket_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'staff-documents' and app.staff_doc_can_upload(name));

-- ---------------------------------------------------------------------------
-- 3. Helpers
-- ---------------------------------------------------------------------------

create or replace function app.staff_doc_fail(p_key text, p_message text, p_code text default '23514') returns void
language plpgsql
set search_path = ''
as $$
begin
  raise exception '%', p_message using errcode = p_code, hint = p_key;
end;
$$;

-- Is this staff member an Owner (built-in Owner role or a copy of it)?
create or replace function app.staff_doc_is_owner_staff(p_tenant_id uuid, p_staff_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select coalesce((select app.auth_is_owner_role(s.role_id) from public.staff_profiles s
                   where s.tenant_id = p_tenant_id and s.id = p_staff_id), false)
$$;

-- May the signed-in person open, add and correct this staff member's documents? (DL-1472)
create or replace function app.staff_doc_is_desk(p_staff_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select app.current_tenant_id() is not null
     and (app.is_owner()
          or (app.has_permission('access.view_staff_documents')
              and app.can_see_staff(p_staff_id)
              and not app.staff_doc_is_owner_staff(app.current_tenant_id(), p_staff_id)))
$$;

-- Does storage hold the file at the recorded size? (DL-1475)
create or replace function app.staff_doc_is_stored(p_path text, p_size_bytes integer) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select p_size_bytes is not null and exists (
    select 1 from storage.objects o
    where o.bucket_id = 'staff-documents' and o.name = p_path
      and (o.metadata ->> 'size') ~ '^[0-9]+$'
      and (o.metadata ->> 'size')::bigint = p_size_bytes)
$$;

-- A type from the company's list (active ones only for a new choice).
create or replace function app.staff_doc_type_ok(p_tenant_id uuid, p_type_id uuid) returns boolean
language sql stable security definer
set search_path = ''
as $$
  select exists (select 1 from public.choice_lists c
                 where c.tenant_id = p_tenant_id and c.id = p_type_id
                   and c.list_key = 'staff_document_type' and c.is_active)
$$;

-- Expiry state on the company's own date: expired, expiring (30 days or less), ok, none.
create or replace function app.staff_doc_expiry_state(p_tenant_id uuid, p_expires_on date) returns text
language sql stable
set search_path = ''
as $$
  select case
    when p_expires_on is null then 'none'
    when p_expires_on < app.tenant_today(p_tenant_id) then 'expired'
    when p_expires_on <= app.tenant_today(p_tenant_id) + 30 then 'expiring'
    else 'ok'
  end
$$;

-- The signed-in person, or an error.
create or replace function app.staff_doc_caller(out tenant_id uuid, out staff_id uuid)
language plpgsql stable
set search_path = ''
as $$
begin
  tenant_id := app.current_tenant_id();
  staff_id := app.current_staff_id();
  if tenant_id is null or staff_id is null then
    perform app.staff_doc_fail('not_allowed', 'Sign in as staff first.', '42501');
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- 4. The actions
-- ---------------------------------------------------------------------------

-- add: records a document and returns its id and its own random path; the file follows through a
-- one-time upload ticket for exactly that path. args: staff_id (default: the person),
-- document_type_id, document_number, expires_on, mime_type, size_bytes.
create or replace function app.staff_doc_add(p jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_c      record;
  v_staff  uuid := coalesce(nullif(p ->> 'staff_id', '')::uuid, app.current_staff_id());
  v_type   uuid := nullif(p ->> 'document_type_id', '')::uuid;
  v_number text := nullif(btrim(p ->> 'document_number'), '');
  v_exp    date := nullif(p ->> 'expires_on', '')::date;
  v_mime   text := p ->> 'mime_type';
  v_size   integer := (p ->> 'size_bytes')::integer;
  v_ext    text;
  v_path   text;
  v_id     uuid := gen_random_uuid();
begin
  select * into v_c from app.staff_doc_caller();
  if not exists (select 1 from public.staff_profiles s where s.tenant_id = v_c.tenant_id and s.id = v_staff) then
    perform app.staff_doc_fail('not_found', 'Staff member not found.', 'P0002');
  end if;
  if v_staff <> v_c.staff_id and not app.staff_doc_is_desk(v_staff) then
    perform app.staff_doc_fail('not_allowed', 'You cannot add documents for this staff member.', '42501');
  end if;
  if v_type is null or not app.staff_doc_type_ok(v_c.tenant_id, v_type) then
    perform app.staff_doc_fail('type_invalid', 'Choose a document type from the list.');
  end if;
  if v_number is not null and char_length(v_number) > 60 then
    perform app.staff_doc_fail('number_invalid', 'The number can be up to 60 characters.');
  end if;
  if v_exp is not null and (v_exp < date '2000-01-01' or v_exp > date '2100-12-31') then
    perform app.staff_doc_fail('date_invalid', 'Check the expiry date.');
  end if;
  v_ext := case v_mime when 'image/jpeg' then 'jpg' when 'image/png' then 'png' when 'image/webp' then 'webp'
                       when 'image/heic' then 'heic' when 'application/pdf' then 'pdf' end;
  if v_ext is null then
    perform app.staff_doc_fail('file_type_invalid', 'Send a photo or a PDF.');
  end if;
  if v_size is null or v_size < 1 or v_size > 5242880 then
    perform app.staff_doc_fail('file_too_big', 'A file can be up to 5 MB.');
  end if;
  -- Unfinished uploads and documents in use both count, so the limits cannot be stepped around.
  if (select count(*) from public.staff_documents d
      where d.tenant_id = v_c.tenant_id and d.created_by = v_c.staff_id and d.removed_at is null
        and not app.staff_doc_is_stored(d.storage_path, d.size_bytes)) >= 5 then
    perform app.staff_doc_fail('too_many_pending', 'Finish or clear your unfinished uploads first.');
  end if;
  if (select count(*) from public.staff_documents d
      where d.tenant_id = v_c.tenant_id and d.staff_id = v_staff and d.removed_at is null) >= 30 then
    perform app.staff_doc_fail('too_many_documents', 'This staff member already has 30 documents. The Owner can remove old ones.');
  end if;
  v_path := v_c.tenant_id::text || '/staff/' || v_staff::text || '/' || v_id::text || '.' || v_ext;
  insert into public.staff_documents (id, tenant_id, staff_id, document_type_id, storage_path, document_number, expires_on,
                                      mime_type, size_bytes, created_by)
  values (v_id, v_c.tenant_id, v_staff, v_type, v_path, v_number, v_exp, v_mime, v_size, v_c.staff_id);
  return jsonb_build_object('id', v_id, 'storage_path', v_path);
end;
$$;

-- update: corrects the type, number or expiry date (document desk only). args: document_id,
-- document_type_id, document_number, expires_on.
create or replace function app.staff_doc_update(p jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_c   record;
  v_doc public.staff_documents;
  v_type uuid := nullif(p ->> 'document_type_id', '')::uuid;
  v_number text := nullif(btrim(p ->> 'document_number'), '');
  v_exp date := nullif(p ->> 'expires_on', '')::date;
begin
  select * into v_c from app.staff_doc_caller();
  select * into v_doc from public.staff_documents d
  where d.tenant_id = v_c.tenant_id and d.id = nullif(p ->> 'document_id', '')::uuid for update;
  if v_doc.id is null or not app.staff_doc_is_desk(v_doc.staff_id) then
    perform app.staff_doc_fail('not_found', 'Document not found.', 'P0002');
  end if;
  if v_doc.removed_at is not null then
    perform app.staff_doc_fail('already_removed', 'This document is removed.');
  end if;
  if v_type is null or (v_type <> v_doc.document_type_id and not app.staff_doc_type_ok(v_c.tenant_id, v_type)) then
    perform app.staff_doc_fail('type_invalid', 'Choose a document type from the list.');
  end if;
  if v_number is not null and char_length(v_number) > 60 then
    perform app.staff_doc_fail('number_invalid', 'The number can be up to 60 characters.');
  end if;
  if v_exp is not null and (v_exp < date '2000-01-01' or v_exp > date '2100-12-31') then
    perform app.staff_doc_fail('date_invalid', 'Check the expiry date.');
  end if;
  update public.staff_documents d
  set document_type_id = v_type, document_number = v_number, expires_on = v_exp
  where d.id = v_doc.id;
  return jsonb_build_object('id', v_doc.id);
end;
$$;

-- remove: the Owner removes a document with a reason; an unfinished upload is cleared by the person
-- who started it (no reason needed). The row, its view log and the file stay (DL-1474).
create or replace function app.staff_doc_remove(p jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_c      record;
  v_doc    public.staff_documents;
  v_reason text := nullif(btrim(p ->> 'reason'), '');
  v_stored boolean;
begin
  select * into v_c from app.staff_doc_caller();
  select * into v_doc from public.staff_documents d
  where d.tenant_id = v_c.tenant_id and d.id = nullif(p ->> 'document_id', '')::uuid for update;
  if v_doc.id is null or not (app.staff_doc_is_desk(v_doc.staff_id) or v_doc.created_by = v_c.staff_id) then
    perform app.staff_doc_fail('not_found', 'Document not found.', 'P0002');
  end if;
  if v_doc.removed_at is not null then
    perform app.staff_doc_fail('already_removed', 'This document is already removed.');
  end if;
  v_stored := app.staff_doc_is_stored(v_doc.storage_path, v_doc.size_bytes);
  if not v_stored and v_doc.created_by = v_c.staff_id then
    v_reason := coalesce(v_reason, 'Upload did not finish');
  elsif not app.is_owner() then
    perform app.staff_doc_fail('owner_only', 'Only the Owner can remove a staff document.', '42501');
  end if;
  if v_reason is null or char_length(v_reason) > 300 or char_length(v_reason) < 2 then
    perform app.staff_doc_fail('reason_required', 'Say why the document is removed.');
  end if;
  update public.staff_documents d
  set removed_at = now(), removed_by = v_c.staff_id, removed_reason = v_reason
  where d.id = v_doc.id;
  return jsonb_build_object('id', v_doc.id);
end;
$$;

-- open: logs the view (view log and activity log) and only then hands the server the path, so a
-- read link can never exist without its log row. Document desk only, stored files only.
create or replace function app.staff_doc_open(p jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_c   record;
  v_doc public.staff_documents;
begin
  select * into v_c from app.staff_doc_caller();
  select * into v_doc from public.staff_documents d
  where d.tenant_id = v_c.tenant_id and d.id = nullif(p ->> 'document_id', '')::uuid;
  if v_doc.id is null or not app.staff_doc_is_desk(v_doc.staff_id) then
    perform app.staff_doc_fail('not_found', 'Document not found.', 'P0002');
  end if;
  if v_doc.removed_at is not null then
    perform app.staff_doc_fail('already_removed', 'This document is removed.');
  end if;
  if not app.staff_doc_is_stored(v_doc.storage_path, v_doc.size_bytes) then
    perform app.staff_doc_fail('not_stored', 'This file has not finished uploading.');
  end if;
  insert into public.document_views (tenant_id, document_id, ip_address, created_by)
  values (v_c.tenant_id, v_doc.id, app.request_ip(), v_c.staff_id);
  perform app.log_activity(v_c.tenant_id, 'access.staff_document.viewed', 'staff_documents', v_doc.id, null, null, null);
  return jsonb_build_object('storage_path', v_doc.storage_path, 'mime_type', v_doc.mime_type);
end;
$$;

-- Document types (the company list): add, rename, switch on or off. Owner or "Manage settings".
-- args: id (none = new), label, is_active, sort_order.
create or replace function app.staff_doc_type_save(p jsonb) returns jsonb
language plpgsql security definer
set search_path = ''
as $$
declare
  v_c     record;
  v_id    uuid := nullif(p ->> 'id', '')::uuid;
  v_label text := nullif(btrim(p ->> 'label'), '');
  v_on    boolean := coalesce((p ->> 'is_active')::boolean, true);
  v_sort  smallint := coalesce((p ->> 'sort_order')::smallint, 0);
begin
  select * into v_c from app.staff_doc_caller();
  if not (app.is_owner() or app.has_permission('access.manage_settings')) then
    perform app.staff_doc_fail('not_allowed', 'You cannot change the document types.', '42501');
  end if;
  if v_label is null or char_length(v_label) > 60 then
    perform app.staff_doc_fail('label_invalid', 'A type name is 1 to 60 characters.');
  end if;
  if exists (select 1 from public.choice_lists c
             where c.tenant_id = v_c.tenant_id and c.list_key = 'staff_document_type'
               and lower(c.label) = lower(v_label) and c.id is distinct from v_id) then
    perform app.staff_doc_fail('label_taken', 'This type is already on the list.');
  end if;
  if v_id is null then
    if (select count(*) from public.choice_lists c
        where c.tenant_id = v_c.tenant_id and c.list_key = 'staff_document_type') >= 30 then
      perform app.staff_doc_fail('list_full', 'The list can hold 30 types.');
    end if;
    insert into public.choice_lists (tenant_id, list_key, label, sort_order, is_active, created_by)
    values (v_c.tenant_id, 'staff_document_type', v_label, v_sort, v_on, v_c.staff_id)
    returning id into v_id;
  else
    if not exists (select 1 from public.choice_lists c
                   where c.tenant_id = v_c.tenant_id and c.id = v_id and c.list_key = 'staff_document_type') then
      perform app.staff_doc_fail('not_found', 'Type not found.', 'P0002');
    end if;
    if not v_on and not exists (select 1 from public.choice_lists c
                                where c.tenant_id = v_c.tenant_id and c.list_key = 'staff_document_type'
                                  and c.is_active and c.id <> v_id) then
      perform app.staff_doc_fail('last_type', 'Keep at least one type switched on.');
    end if;
    update public.choice_lists c set label = v_label, is_active = v_on, sort_order = v_sort
    where c.tenant_id = v_c.tenant_id and c.id = v_id;
  end if;
  return jsonb_build_object('id', v_id);
end;
$$;

-- The server-only door.
create or replace function public.staff_documents_action(p_session_id uuid, p_ip inet, p_action text, p_args jsonb)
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
  begin
    case p_action
      when 'add' then v_out := app.staff_doc_add(v);
      when 'update' then v_out := app.staff_doc_update(v);
      when 'remove' then v_out := app.staff_doc_remove(v);
      when 'open' then v_out := app.staff_doc_open(v);
      when 'type_save' then v_out := app.staff_doc_type_save(v);
      else perform app.staff_doc_fail('value_invalid', 'Unknown action.', '22023');
    end case;
  exception
    when invalid_text_representation or invalid_datetime_format or datetime_field_overflow
         or numeric_value_out_of_range or invalid_parameter_value then
      if sqlstate = '22023' and sqlerrm = 'Unknown action.' then
        raise;
      end if;
      perform app.staff_doc_fail('value_invalid', 'Check what was entered.', '22023');
  end;
  return jsonb_build_object('ok', true, 'data', v_out);
end;
$$;

comment on function public.staff_documents_action(uuid, inet, text, jsonb) is
  'Server only: adds, corrects, removes or opens (logged) a staff document, or saves a document type, '
  'as the person of a live session, keeping the verified visitor address.';

-- ---------------------------------------------------------------------------
-- 5. Reads (signed-in users; each filters to what the person may see)
-- ---------------------------------------------------------------------------

-- Direct table reads follow the same rule as the screens (review B1): the step 1 rules let anyone
-- with "View staff documents" read every row of the company, including the Owner's and staff of
-- branches they cannot see. Now a row (and its view log) is readable only by the document desk for
-- that staff member (DL-1480).
drop policy staff_documents_select on public.staff_documents;
create policy staff_documents_select on public.staff_documents for select to authenticated
  using ((tenant_id = (select app.current_tenant_id()) and app.staff_doc_is_desk(staff_id))
         or (select app.is_super_admin()));

drop policy document_views_select on public.document_views;
create policy document_views_select on public.document_views for select to authenticated
  using ((tenant_id = (select app.current_tenant_id())
          and exists (select 1 from public.staff_documents d
                      where d.tenant_id = document_views.tenant_id and d.id = document_views.document_id
                        and app.staff_doc_is_desk(d.staff_id)))
         or (select app.is_super_admin()));

-- Document types for the pickers and the settings list.
create or replace function public.staff_document_types() returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'label', c.label, 'is_active', c.is_active,
                                               'sort_order', c.sort_order)
                            order by c.sort_order, lower(c.label)), '[]'::jsonb)
  from public.choice_lists c
  where c.tenant_id = app.current_tenant_id() and c.list_key = 'staff_document_type'
    and app.current_staff_id() is not null
$$;

-- One document as a list row. Number only for the document desk.
create or replace function app.staff_doc_row(d public.staff_documents, p_desk boolean) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id', d.id,
    'staff_id', d.staff_id,
    'staff_name', (select s.full_name from public.staff_profiles s where s.tenant_id = d.tenant_id and s.id = d.staff_id),
    'type_id', d.document_type_id,
    'type_label', (select c.label from public.choice_lists c where c.tenant_id = d.tenant_id and c.id = d.document_type_id),
    'document_number', case when p_desk then d.document_number end,
    'expires_on', d.expires_on,
    'expiry_state', app.staff_doc_expiry_state(d.tenant_id, d.expires_on),
    'mime_type', d.mime_type,
    'is_stored', app.staff_doc_is_stored(d.storage_path, d.size_bytes),
    'added_at', d.created_at,
    'added_by', (select s.full_name from public.staff_profiles s where s.tenant_id = d.tenant_id and s.id = d.created_by),
    'is_mine_pending', d.created_by = app.current_staff_id(),
    'views', case when p_desk then (select count(*) from public.document_views v
                                     where v.tenant_id = d.tenant_id and v.document_id = d.id) end
  )
$$;

-- One staff member's documents. The person themselves or the document desk; others get null.
create or replace function public.staff_documents_for(p_staff_id uuid) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_me     uuid := app.current_staff_id();
  v_desk   boolean;
begin
  if v_tenant is null or v_me is null or p_staff_id is null
     or not exists (select 1 from public.staff_profiles s where s.tenant_id = v_tenant and s.id = p_staff_id) then
    return null;
  end if;
  v_desk := app.staff_doc_is_desk(p_staff_id);
  if not v_desk and p_staff_id <> v_me then
    return null;
  end if;
  return jsonb_build_object(
    'staff_id', p_staff_id,
    'staff_name', (select s.full_name from public.staff_profiles s where s.tenant_id = v_tenant and s.id = p_staff_id),
    'is_desk', v_desk,
    'is_owner', app.is_owner(),
    'documents', coalesce((select jsonb_agg(app.staff_doc_row(d, v_desk) order by d.expires_on nulls last, d.created_at desc)
                           from public.staff_documents d
                           where d.tenant_id = v_tenant and d.staff_id = p_staff_id and d.removed_at is null
                             and (app.staff_doc_is_stored(d.storage_path, d.size_bytes) or d.created_by = v_me)),
                          '[]'::jsonb));
end;
$$;

-- Every document the document desk may see, soonest expiry first. Null for anyone else.
-- p_filter: 'all' | 'expiring' (expired or within 30 days).
create or replace function public.staff_documents_overview(p_filter text default 'all') returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if v_tenant is null or app.current_staff_id() is null
     or not (app.is_owner() or app.has_permission('access.view_staff_documents')) then
    return null;
  end if;
  return jsonb_build_object(
    'is_owner', app.is_owner(),
    'documents', coalesce((
      select jsonb_agg(r order by (r ->> 'expires_on') nulls last, r ->> 'staff_name')
      from (
        select app.staff_doc_row(d, true) as r
        from public.staff_documents d
        where d.tenant_id = v_tenant and d.removed_at is null
          and app.staff_doc_is_desk(d.staff_id)
          and app.staff_doc_is_stored(d.storage_path, d.size_bytes)
          and (coalesce(p_filter, 'all') <> 'expiring'
               or app.staff_doc_expiry_state(d.tenant_id, d.expires_on) in ('expired', 'expiring'))
        limit 500
      ) x), '[]'::jsonb));
end;
$$;

-- Who opened a document and when (document desk only).
create or replace function public.staff_document_views(p_document_id uuid) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select case when d.id is null or not app.staff_doc_is_desk(d.staff_id) then null else
    coalesce((select jsonb_agg(jsonb_build_object(
                'at', v.created_at,
                'by', (select s.full_name from public.staff_profiles s where s.tenant_id = v.tenant_id and s.id = v.created_by))
              order by v.created_at desc)
              from (select * from public.document_views v
                    where v.tenant_id = d.tenant_id and v.document_id = d.id
                    order by v.created_at desc limit 200) v), '[]'::jsonb)
  end
  from (select 1) one
  left join public.staff_documents d on d.tenant_id = app.current_tenant_id() and d.id = p_document_id
$$;

-- ---------------------------------------------------------------------------
-- 6. Expiry notices to the Owner (nightly)
-- ---------------------------------------------------------------------------

create or replace function app.run_staff_document_expiry() returns integer
language plpgsql security definer
set search_path = ''
as $$
declare
  v_doc   record;
  v_owner uuid;
  v_n     integer := 0;
begin
  for v_doc in
    select d.id, d.tenant_id, d.staff_id, d.expires_on, c.label, s.full_name
    from public.staff_documents d
    join public.choice_lists c on c.tenant_id = d.tenant_id and c.id = d.document_type_id
    join public.staff_profiles s on s.tenant_id = d.tenant_id and s.id = d.staff_id
    -- No notices about people who have left (review S2, DL-1481).
    where d.removed_at is null and s.status <> 'disabled' and d.expiry_alert_at is null and d.expires_on is not null
      and d.expires_on <= app.tenant_today(d.tenant_id) + 30
      and app.staff_doc_is_stored(d.storage_path, d.size_bytes)
    for update of d skip locked
  loop
    for v_owner in
      select o.id from public.staff_profiles o
      where o.tenant_id = v_doc.tenant_id and o.status = 'active' and app.auth_is_owner_role(o.role_id)
    loop
      perform app.notify(v_doc.tenant_id, v_owner, 'access.staff_document_expiring',
                         jsonb_build_object('type', v_doc.label, 'name', v_doc.full_name,
                                            'date', to_char(v_doc.expires_on, 'DD Mon YYYY')),
                         'staff_documents', v_doc.id, '/staff-documents?staff=' || v_doc.staff_id::text);
    end loop;
    update public.staff_documents d set expiry_alert_at = now() where d.id = v_doc.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end;
$$;

comment on function app.run_staff_document_expiry() is
  'Tells every active Owner once when a staff document is 30 days or less from expiry. Nightly; safe to repeat.';

-- Every day at 02:30 UTC (08:00 in India). Re-running this migration replaces the job.
select cron.schedule('homedesk-staff-document-expiry', '30 2 * * *', $$select app.run_staff_document_expiry()$$);

-- ---------------------------------------------------------------------------
-- 7. Rights
-- ---------------------------------------------------------------------------

revoke execute on function
  app.staff_doc_can_upload(text), app.tg_staff_documents_guard(), app.staff_doc_fail(text, text, text), app.staff_doc_is_owner_staff(uuid, uuid),
  app.staff_doc_is_desk(uuid), app.staff_doc_is_stored(text, integer), app.staff_doc_type_ok(uuid, uuid),
  app.staff_doc_expiry_state(uuid, date), app.staff_doc_caller(), app.staff_doc_add(jsonb), app.staff_doc_update(jsonb),
  app.staff_doc_remove(jsonb), app.staff_doc_open(jsonb), app.staff_doc_type_save(jsonb),
  public.staff_documents_action(uuid, inet, text, jsonb), public.staff_document_types(),
  app.staff_doc_row(public.staff_documents, boolean), public.staff_documents_for(uuid),
  public.staff_documents_overview(text), public.staff_document_views(uuid), app.run_staff_document_expiry()
from public, anon, authenticated;

grant execute on function
  app.staff_doc_can_upload(text), app.tg_staff_documents_guard(), app.staff_doc_fail(text, text, text), app.staff_doc_is_owner_staff(uuid, uuid),
  app.staff_doc_is_desk(uuid), app.staff_doc_is_stored(text, integer), app.staff_doc_type_ok(uuid, uuid),
  app.staff_doc_expiry_state(uuid, date), app.staff_doc_caller(), app.staff_doc_add(jsonb), app.staff_doc_update(jsonb),
  app.staff_doc_remove(jsonb), app.staff_doc_open(jsonb), app.staff_doc_type_save(jsonb),
  public.staff_documents_action(uuid, inet, text, jsonb), public.staff_document_types(),
  app.staff_doc_row(public.staff_documents, boolean), public.staff_documents_for(uuid),
  public.staff_documents_overview(text), public.staff_document_views(uuid), app.run_staff_document_expiry()
to service_role;

-- Signed-in users: the reads (each filters itself) and the guard their own statements could fire.
grant execute on function public.staff_document_types(), public.staff_documents_for(uuid),
  public.staff_documents_overview(text), public.staff_document_views(uuid), app.tg_staff_documents_guard(),
  app.staff_doc_can_upload(text), app.staff_doc_is_desk(uuid), app.staff_doc_is_owner_staff(uuid, uuid)
to authenticated;
