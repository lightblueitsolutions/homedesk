-- Phase 3 step 12: staff documents (section 13, Tier C list item 9). Cards TC-P3M13-01 to 05,
-- decisions DL-1470 to DL-1489.
-- Covers: the private bucket has no rule for signed-in users; only the server door writes; who may
-- add, open, correct and remove; every open is logged (view log and activity log, no number);
-- a file counts only when stored at its size; removal is a mark, never a delete; the reads hide
-- the number from the staff member themselves; document types; the expiry notice to the Owner
-- (once, armed again by a new date); and the other company never sees or touches anything.
begin;
\ir _fixtures.psql

select plan(77);

create function pg_temp.err(p_sql text) returns text
language plpgsql as $$
begin
  execute p_sql;
  return 'ok';
exception when others then
  return sqlstate;
end;
$$;

create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;

-- Calls the door as the server would: 'ok', or the rule key (HINT), else the error code.
create function pg_temp.doc(p_session uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform public.staff_documents_action(p_session, '198.51.100.60'::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
end;
$$;

-- The door's answer (data) for an action expected to work.
create function pg_temp.doc_data(p_session uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
begin
  return public.staff_documents_action(p_session, '198.51.100.60'::inet, p_action, p_args) -> 'data';
end;
$$;

create function pg_temp.value_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

create function pg_temp.err_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
    v := 'ok';
  exception when others then
    v := sqlstate;
  end;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

create function pg_temp.jv(p_user uuid, p_sql text) returns jsonb
language sql as $$ select pg_temp.value_as(p_user, p_sql)::jsonb $$;

create temp table s as
select pg_temp.session_of(:a_owner) as owner, pg_temp.session_of(:a_manager) as manager,
       pg_temp.session_of(:a_field1) as field, pg_temp.session_of(:a_reception) as reception,
       pg_temp.session_of(:b_owner) as b_owner;
select set_config('request.jwt.claims', '', true);

create temp table ty as
select (select id from public.choice_lists where tenant_id = :tenant_a and list_key = 'staff_document_type' and label = 'Driving licence') as licence,
       (select id from public.choice_lists where tenant_id = :tenant_a and list_key = 'staff_document_type' and label = 'ID proof') as idp,
       (select id from public.choice_lists where tenant_id = :tenant_b and list_key = 'staff_document_type' and label = 'ID proof') as b_idp;

-- ---------------------------------------------------------------- storage and the door (8)
select is((select public from storage.buckets where id = 'staff-documents'), false, 'the staff documents bucket is private');
select is((select file_size_limit from storage.buckets where id = 'staff-documents'), 5242880::bigint, 'the bucket refuses files above 5 MB');
select is((select string_agg(cmd, ',') from pg_policies where schemaname = 'storage' and tablename = 'objects'
           and (coalesce(qual, '') || coalesce(with_check, '')) like '%staff-documents%'), 'INSERT',
          'the only storage rule on the bucket is adding a recorded file: nobody reads, replaces or deletes directly');
select ok(not has_function_privilege('authenticated', 'public.staff_documents_action(uuid, inet, text, jsonb)', 'execute'),
  'signed-in users cannot call the door themselves');
select ok(not has_function_privilege('anon', 'public.staff_documents_for(uuid)', 'execute'), 'visitors cannot read documents');
select is(pg_temp.err_as(:a_owner, format($$ insert into public.staff_documents (tenant_id, staff_id, document_type_id, storage_path)
                                            values (%L, %L, %L, %L) $$, :tenant_a, :a_owner, (select idp from ty), :tenant_a || '/staff/x.pdf')),
          '42501', 'even the Owner cannot write a document row directly');
select is(pg_temp.err_as(:a_owner, $$ update public.staff_documents set document_number = 'X' $$), '42501',
          'nor change one directly');
select is(pg_temp.doc((select owner from s), 'fly', '{}'), 'value_invalid', 'an unknown action is refused');

-- ---------------------------------------------------------------- add (12)
select is(pg_temp.doc((select field from s), 'add', jsonb_build_object('document_type_id', (select licence from ty),
          'document_number', 'KL07 2020 0001234', 'expires_on', (current_date + 20)::text, 'mime_type', 'image/jpeg', 'size_bytes', 2000)),
          'ok', 'a field staff member adds their own driving licence (from the phone)');
create temp table d as
select (select id from public.staff_documents where tenant_id = :tenant_a and staff_id = :a_field1 and removed_at is null
        order by created_at desc limit 1) as own;
select ok((select storage_path ~ ('^' || :tenant_a || '/staff/' || :a_field1 || '/[0-9a-f-]{36}\.jpg$')
           from public.staff_documents where id = (select own from d)),
          'the file gets its own random path in the company''s and person''s folder (never the file name)');
select is(pg_temp.doc((select field from s), 'add', jsonb_build_object('staff_id', :a_field2, 'document_type_id', (select licence from ty),
          'mime_type', 'image/jpeg', 'size_bytes', 2000)), 'not_allowed', 'a field staff member cannot add documents for someone else');
select is(pg_temp.doc((select reception from s), 'add', jsonb_build_object('staff_id', :a_field1, 'document_type_id', (select idp from ty),
          'mime_type', 'image/jpeg', 'size_bytes', 2000)), 'not_allowed', 'nor can a receptionist without "View staff documents"');
select is(pg_temp.doc((select owner from s), 'add', jsonb_build_object('staff_id', :a_field1, 'document_type_id', (select idp from ty),
          'document_number', 'ID-998', 'mime_type', 'application/pdf', 'size_bytes', 4000)), 'ok', 'the Owner adds an ID proof for field staff');
select is(pg_temp.doc((select owner from s), 'add', jsonb_build_object('staff_id', :a_field1, 'document_type_id', (select b_idp from ty),
          'mime_type', 'image/jpeg', 'size_bytes', 2000)), 'type_invalid', 'a type from the other company is refused');
select is(pg_temp.doc((select owner from s), 'add', jsonb_build_object('staff_id', :a_field1, 'document_type_id', (select idp from ty),
          'mime_type', 'text/html', 'size_bytes', 2000)), 'file_type_invalid', 'only photos and PDFs');
select is(pg_temp.doc((select owner from s), 'add', jsonb_build_object('staff_id', :a_field1, 'document_type_id', (select idp from ty),
          'mime_type', 'image/png', 'size_bytes', 6000000)), 'file_too_big', 'files above 5 MB are refused');
select is(pg_temp.doc((select owner from s), 'add', jsonb_build_object('staff_id', :b_field, 'document_type_id', (select idp from ty),
          'mime_type', 'image/png', 'size_bytes', 2000)), 'not_found', 'staff of the other company cannot be reached');
select is(pg_temp.doc((select owner from s), 'add', jsonb_build_object('staff_id', :a_field1, 'document_type_id', (select idp from ty),
          'expires_on', 'soon', 'mime_type', 'image/png', 'size_bytes', 2000)), 'value_invalid', 'a bad date is a plain refusal');
select is(pg_temp.doc((select owner from s), 'add', jsonb_build_object('staff_id', :a_field1, 'document_type_id', (select idp from ty),
          'document_number', repeat('9', 61), 'mime_type', 'image/png', 'size_bytes', 2000)), 'number_invalid', 'a number is up to 60 characters');
select is((select count(*)::int from public.activity_log where tenant_id = :tenant_a and record_id = (select own from d)
           and new_values::text like '%KL07%'), 0, 'the activity log never holds the document number');
select is((select count(*)::int from public.activity_log where tenant_id = :tenant_a and record_id = (select own from d)
           and new_values ->> 'document_number' = '[hidden]'), 1, 'the add is logged with the number hidden');

-- ---------------------------------------------------------------- stored files and opening (14)
select is(pg_temp.doc((select owner from s), 'open', jsonb_build_object('document_id', (select own from d))), 'not_stored',
          'a document whose file never arrived cannot be opened');
select ok(pg_temp.value_as(:a_owner, format($$ select public.staff_documents_for(%L) -> 'documents' $$, :a_field1))
          not like '%' || (select own from d) || '%', 'and is not listed for the Owner until the file arrives');
insert into storage.objects (bucket_id, name, metadata)
select 'staff-documents', storage_path, '{"size": 9999}' from public.staff_documents where id = (select own from d);
select is(pg_temp.doc((select owner from s), 'open', jsonb_build_object('document_id', (select own from d))), 'not_stored',
          'a file of another size does not count');
update storage.objects set metadata = '{"size": 2000}' where bucket_id = 'staff-documents'
  and name = (select storage_path from public.staff_documents where id = (select own from d));
select is(pg_temp.doc_data((select owner from s), 'open', jsonb_build_object('document_id', (select own from d))) ->> 'mime_type',
          'image/jpeg', 'the Owner opens it once stored');
select is((select count(*)::int from public.document_views where document_id = (select own from d)), 1, 'the view is in the view log');
select is((select host(ip_address) from public.document_views where document_id = (select own from d)), '198.51.100.60',
          'with the verified visitor address');
select is((select count(*)::int from public.activity_log where tenant_id = :tenant_a and record_id = (select own from d)
           and action = 'access.staff_document.viewed' and created_by = :a_owner and new_values is null), 1,
          'and in the activity log, without any detail of the document');
select is(pg_temp.doc((select field from s), 'open', jsonb_build_object('document_id', (select own from d))), 'not_found',
          'the staff member cannot open their own document (only the Owner and "View staff documents")');
select is(pg_temp.doc((select manager from s), 'open', jsonb_build_object('document_id', (select own from d))), 'not_found',
          'a branch manager without the permission cannot open it');
select is(pg_temp.doc((select b_owner from s), 'open', jsonb_build_object('document_id', (select own from d))), 'not_found',
          'the other company''s Owner cannot open it');
insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select :tenant_a, role_id, 'access.view_staff_documents', 'full' from public.staff_profiles where id = :a_manager;
select is(pg_temp.doc((select manager from s), 'open', jsonb_build_object('document_id', (select own from d))), 'ok',
          'once the Owner gives "View staff documents", the branch manager opens documents of staff they can see');
select is(pg_temp.doc((select manager from s), 'add', jsonb_build_object('staff_id', :a_owner, 'document_type_id', (select idp from ty),
          'mime_type', 'image/png', 'size_bytes', 2000)), 'not_allowed', 'but never an Owner''s documents');
select is((select count(*)::int from public.document_views where document_id = (select own from d)), 2, 'each open is one more view row');
-- Direct table reads follow the same rule (review B1, DL-1480).
select is(pg_temp.value_as(:a_manager, format($$ select count(*) from public.staff_documents where staff_id = %L $$, :a_owner)), '0',
          'a branch manager with the permission cannot read the Owner''s document rows directly');
select is(pg_temp.value_as(:a_manager, format($$ select count(*) from public.document_views v join public.staff_documents d
                                                  on d.id = v.document_id where d.staff_id = %L $$, :a_owner)), '0',
          'nor the Owner''s view log (the join sees no document)');
select is(pg_temp.value_as(:a_manager, format($$ select count(*) from public.document_views where tenant_id = %L
                                                  and document_id not in (select id from public.staff_documents) $$, :tenant_a)), '0',
          'and no view row of a document they cannot see');
select is(pg_temp.value_as(:a_manager, format($$ select count(*) from public.staff_documents where id = %L $$, (select own from d))), '1',
          'they read the rows of staff they can see');
select is(pg_temp.value_as(:a_reception, $$ select count(*) from public.staff_documents $$), '0',
          'a receptionist without the permission reads no document rows');
select is(pg_temp.value_as(:a_reception, $$ select count(*) from public.document_views $$), '0', 'and no view rows');
select is(pg_temp.value_as(:a_owner, $$ select count(*) from public.document_views $$)::int >= 3, true,
          'the Owner reads the view log directly');
select is(jsonb_array_length(pg_temp.jv(:a_owner, format($$ select public.staff_document_views(%L) $$, (select own from d)))), 2,
          'the Owner sees who opened it and when');

-- ---------------------------------------------------------------- reads (8)
select is(pg_temp.value_as(:a_field1, format($$ select public.staff_documents_for(%L) -> 'documents' -> 0 ->> 'document_number' $$, :a_field1)),
          null, 'the staff member''s own list never shows the number');
select is(pg_temp.value_as(:a_field1, format($$ select public.staff_documents_for(%L) -> 'documents' -> 0 ->> 'expiry_state' $$, :a_field1)),
          'expiring', 'but shows that it is expiring');
select is(pg_temp.value_as(:a_owner, format($$ select public.staff_documents_for(%L) -> 'documents' -> 0 ->> 'document_number' $$, :a_field1)),
          'KL07 2020 0001234', 'the Owner sees the number');
select is(pg_temp.value_as(:a_reception, format($$ select public.staff_documents_for(%L) $$, :a_field1)), null,
          'another staff member sees nothing');
select is(pg_temp.value_as(:a_field1, format($$ select public.staff_document_views(%L) $$, (select own from d))), null,
          'the staff member cannot read the view log');
select is(pg_temp.value_as(:a_reception, $$ select public.staff_documents_overview('all') $$), null,
          'the overview is only for the Owner and "View staff documents"');
select is(jsonb_array_length(pg_temp.jv(:a_owner, $$ select public.staff_documents_overview('expiring') -> 'documents' $$)), 1,
          'the Owner''s "expiring" list has the licence');
select is(pg_temp.value_as(:b_owner, format($$ select public.staff_documents_for(%L) $$, :a_field1)), null,
          'the other company reads nothing');

-- ---------------------------------------------------------------- expiry notice (5)
select ok(app.run_staff_document_expiry() >= 1, 'the nightly run finds the licence expiring within 30 days');
select is((select count(*)::int from public.notifications where tenant_id = :tenant_a and recipient_staff_id = :a_owner
           and event_key = 'access.staff_document_expiring' and record_id = (select own from d)), 1, 'the Owner gets one notice');
select is((select count(*)::int from public.notifications where event_key = 'access.staff_document_expiring'
           and record_id = (select own from d) and recipient_staff_id <> :a_owner), 0,
          'nobody but the Owner gets it: not a branch manager with the permission, not the other company');
select is((select count(*)::int from public.notifications where tenant_id = :tenant_b
           and event_key = 'access.staff_document_expiring'), 0, 'the other company''s Owner gets no notice');
select is(app.run_staff_document_expiry(), 0, 'running again sends nothing more');
select is(pg_temp.doc((select owner from s), 'update', jsonb_build_object('document_id', (select own from d),
          'document_type_id', (select licence from ty), 'document_number', 'KL07 2020 0001234', 'expires_on', (current_date + 10)::text)),
          'ok', 'the Owner corrects the expiry date');
select is(app.run_staff_document_expiry(), 1, 'a new date arms the notice again');
select is((select count(*)::int from public.notifications n where n.record_id = (select own from d)
           and n.event_key = 'access.staff_document_expiring'), 2, 'so the Owner is told about the new date');

-- No notices about people who have left (review S2, DL-1481).
create temp table gone as
select gen_random_uuid() as id;
insert into public.staff_documents (id, tenant_id, staff_id, document_type_id, storage_path, expires_on, mime_type, size_bytes, created_by)
select g.id, :tenant_a, :a_field2, (select licence from ty), :tenant_a || '/staff/' || :a_field2 || '/' || g.id || '.jpg',
       current_date + 5, 'image/jpeg', 1000, :a_owner from gone g;
insert into storage.objects (bucket_id, name, metadata)
select 'staff-documents', storage_path, '{"size": 1000}' from public.staff_documents where id = (select id from gone);
update public.staff_profiles set status = 'disabled', disabled_at = now(), disabled_reason = 'Left' where id = :a_field2;
select is(app.run_staff_document_expiry(), 0, 'a disabled staff member''s expiring document sends no notice');
select is((select expiry_alert_at from public.staff_documents where id = (select id from gone)), null,
          'and is not marked, so it is announced if they come back');

-- ---------------------------------------------------------------- correct and remove (9)
select is(pg_temp.doc((select field from s), 'update', jsonb_build_object('document_id', (select own from d),
          'document_type_id', (select licence from ty), 'expires_on', (current_date + 900)::text)), 'not_found',
          'the staff member cannot change a document after adding it');
select is(pg_temp.doc((select manager from s), 'remove', jsonb_build_object('document_id', (select own from d), 'reason', 'Old')),
          'owner_only', 'only the Owner removes a stored document');
select is(pg_temp.doc((select owner from s), 'remove', jsonb_build_object('document_id', (select own from d))), 'reason_required',
          'with a reason');
select is(pg_temp.doc((select owner from s), 'remove', jsonb_build_object('document_id', (select own from d), 'reason', 'Licence renewed')),
          'ok', 'the Owner removes it');
select ok((select removed_at is not null and removed_by = :a_owner and removed_reason = 'Licence renewed'
           from public.staff_documents where id = (select own from d)), 'removal is a mark: the row stays');
select is((select count(*)::int from public.document_views where document_id = (select own from d)), 2, 'the view log stays');
select is(pg_temp.doc((select owner from s), 'open', jsonb_build_object('document_id', (select own from d))), 'already_removed',
          'a removed document is no longer opened');
select is(pg_temp.err(format($$ update public.staff_documents set removed_at = null, removed_by = null, removed_reason = null where id = %L $$,
                             (select own from d))), '42501', 'and stays removed, whoever writes');
select is(pg_temp.err(format($$ delete from public.staff_documents where id = %L $$, (select own from d))), '42501',
          'a document is never deleted');

-- ---------------------------------------------------------------- unfinished uploads and types (4)
select is(pg_temp.doc((select field from s), 'remove', jsonb_build_object('document_id',
          (select id from public.staff_documents where tenant_id = :tenant_a and staff_id = :a_field1 and removed_at is null
           and created_by = :a_owner limit 1))), 'not_found', 'nobody else clears an upload the Owner started');
select is(pg_temp.doc((select owner from s), 'remove', jsonb_build_object('document_id',
          (select id from public.staff_documents where tenant_id = :tenant_a and staff_id = :a_field1 and removed_at is null
           and created_by = :a_owner limit 1))), 'ok', 'the person who started an unfinished upload clears it without a reason');
select is(pg_temp.doc((select manager from s), 'type_save', '{"label": "Police verification"}'), 'not_allowed',
          'only the Owner or "Manage settings" changes the document types');
select is(pg_temp.doc((select owner from s), 'type_save', '{"label": "id proof"}'), 'label_taken', 'a type is on the list once');

-- ---------------------------------------------------------------- the upload rule (4)
select is(pg_temp.doc((select field from s), 'add', jsonb_build_object('document_type_id', (select idp from ty),
          'mime_type', 'image/png', 'size_bytes', 3000)), 'ok', 'a new own document is recorded');
create temp table up as
select storage_path as path from public.staff_documents where tenant_id = :tenant_a and created_by = :a_field1
  and removed_at is null and mime_type = 'image/png';
grant select on up to authenticated;
select is(pg_temp.err_as(:a_reception, $$ insert into storage.objects (bucket_id, name, metadata)
                                          select 'staff-documents', path, '{"size": 3000}' from up $$), '42501',
          'someone else cannot put a file at that path');
select is(pg_temp.err_as(:a_field1, $$ insert into storage.objects (bucket_id, name, metadata)
                                       select 'staff-documents', path, '{"size": 3000}' from up $$), 'ok',
          'the person who recorded it can');
select is(pg_temp.err_as(:a_field1, format($$ insert into storage.objects (bucket_id, name, metadata)
                                       values ('staff-documents', %L, '{"size": 3000}') $$, :tenant_a || '/staff/other.png')), '42501',
          'but not at any other path');

select * from finish();
rollback;
