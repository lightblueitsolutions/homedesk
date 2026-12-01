-- Phase 3 step 10 follow-up: photos on a complaint (DL-1320 to DL-1327, cards TC-P3M10-07 to 09).
-- Covers: the door (who may add and remove, two-company separation, type, size, count, path),
-- storage reads (only people who may see the complaint), the "record first, file second" rule
-- (a recorded file that storage does not hold, or holds at another size, shows as not finished),
-- direct statements refused, closed is final, and the customer link that anonymise relies on.
begin;
\ir _fixtures.psql

select plan(45);

create function pg_temp.try_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  return 'ok';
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

create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;

-- A complaints door call: 'ok', or the rule key (HINT), else the error code.
create function pg_temp.cdo(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
begin
  return (public.complaints_action(pg_temp.session_of(p_user), '198.51.100.60'::inet, p_action, p_args)) -> 'data';
end;
$$;

-- A photo door call.
create function pg_temp.ph(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform public.complaint_photos_action(pg_temp.session_of(p_user), '198.51.100.70'::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
end;
$$;

create temp table cat as select id from public.choice_lists
  where tenant_id = :tenant_a and list_key = 'complaint_category' and label = 'Late';

-- One complaint on customer A's job, by the branch manager.
create temp table cp as
  select (pg_temp.cdo(:a_manager, 'create_complaint', jsonb_build_object('request_key', gen_random_uuid(),
    'customer_id', 'd1d00000-0000-4000-8000-000000000001', 'branch_id', :a_branch_parent,
    'category_id', (select id from cat), 'description', 'The box was damaged.'))) ->> 'id' as id;

-- A random path inside the complaint's own folder.
create function pg_temp.path(p_ext text) returns text language sql as $$
  select 'd1000000-0000-4000-8000-000000000000/customers/d1d00000-0000-4000-8000-000000000001/complaints/' || (select id from cp)
         || '/' || gen_random_uuid()::text || '.' || p_ext
$$;
create function pg_temp.add(p_user uuid, p_path text, p_mime text, p_size integer default 2000) returns text
language sql as $$
  select pg_temp.ph(p_user, 'add', jsonb_build_object('complaint_id', (select id from cp), 'storage_path', p_path,
                                                      'file_name', 'damage.jpg', 'mime_type', p_mime, 'size_bytes', p_size))
$$;
create function pg_temp.photos(p_user uuid) returns jsonb
language plpgsql as $$
declare v jsonb; v_id uuid := (select id from cp)::uuid;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  select public.complaint_photos(v_id) into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

-- ---------------------------------------------------------------- rights (4)
select ok(not has_function_privilege('authenticated', 'public.complaint_photos_action(uuid, inet, text, jsonb)', 'execute'),
  'signed-in people cannot call the photo door directly');
select ok(has_function_privilege('service_role', 'public.complaint_photos_action(uuid, inet, text, jsonb)', 'execute'),
  'the server key can');
select ok(not has_function_privilege('authenticated', 'app.complaint_photo_add(jsonb)', 'execute')
          and not has_function_privilege('authenticated', 'app.complaint_photo_remove(jsonb)', 'execute'),
  'nor call add or remove without the door');
select ok(has_function_privilege('authenticated', 'public.complaint_photos(uuid)', 'execute'),
  'the read is open to signed-in people, who still see only what the rule allows');

-- ---------------------------------------------------------------- adding (14)
create temp table p as select pg_temp.path('jpg') as one, pg_temp.path('png') as two;
select is(pg_temp.add(:a_manager, (select one from p), 'image/jpeg'), 'ok', 'the branch manager records a photo');
select is((select host(l.ip_address) from public.activity_log l join public.attachments a on a.id = l.record_id
           where a.storage_path = (select one from p) limit 1),
  '198.51.100.70', 'the activity log keeps the visitor''s verified address');
select is((select (a.complaint_id::text = (select id from cp) and a.customer_id = 'd1d00000-0000-4000-8000-000000000001'
                   and a.purpose = 'complaint_photo')::text from public.attachments a where a.storage_path = (select one from p)),
  'true', 'the record carries the complaint and the customer (the anonymise erase finds files by customer)');
select is(pg_temp.add(:a_cashier, pg_temp.path('jpg'), 'image/jpeg'), 'not_found',
  'a cashier who cannot see the complaint cannot add');
select is(pg_temp.add(:a_field1, pg_temp.path('jpg'), 'image/jpeg'), 'not_found', 'nor field staff');
select is(pg_temp.add(:b_owner, pg_temp.path('jpg'), 'image/jpeg'), 'not_found', 'nor another company''s Owner');
select is(pg_temp.add(:a_manager, pg_temp.path('pdf'), 'application/pdf'), 'file_type_invalid', 'a PDF is not accepted: photos only');
select is(pg_temp.add(:a_manager, pg_temp.path('jpg'), 'image/jpeg', 5242881), 'file_too_big', 'a photo over 5 MB is refused');
select is(pg_temp.add(:a_manager, pg_temp.path('jpg'), 'image/jpeg', 0), 'file_too_big', 'and so is an empty one');
select is(pg_temp.add(:a_manager, :tenant_a::text || '/customers/d1d00000-0000-4000-8000-000000000001/' || gen_random_uuid() || '.jpg', 'image/jpeg'),
  'path_invalid', 'a path outside the complaint''s folder is refused');
select is(pg_temp.add(:a_manager, replace(pg_temp.path('jpg'), :tenant_a::text, :tenant_b::text), 'image/jpeg'),
  'path_invalid', 'a path in another company''s folder is refused');
select is(pg_temp.add(:a_manager, (select one from p), 'image/jpeg'), '23505', 'the same path cannot be recorded twice');
select is(pg_temp.ph(:a_manager, 'frobnicate', '{}'), 'value_invalid', 'an unknown action is refused');
select is(pg_temp.ph(:a_manager, 'add', jsonb_build_object('complaint_id', 'nonsense')), 'value_invalid', 'a malformed id is a refusal, not an error');

-- ---------------------------------------------------------------- the file itself (8)
select is((pg_temp.photos(:a_manager) -> 'photos' -> 0) ->> 'is_stored', 'false', 'a recorded photo that storage does not hold shows as not finished');
insert into storage.objects (bucket_id, name, metadata) values ('attachments', (select one from p), '{"size": 3000000}');
select is((pg_temp.photos(:a_manager) -> 'photos' -> 0) ->> 'is_stored', 'false', 'a stored file of another size than recorded is not finished either');
update storage.objects set metadata = '{"size": 2000}' where bucket_id = 'attachments' and name = (select one from p);
select is((pg_temp.photos(:a_manager) -> 'photos' -> 0) ->> 'is_stored', 'true', 'with the right file in storage it is finished');
select is(pg_temp.value_as(:a_manager, format($$select count(*) from storage.objects where bucket_id = 'attachments' and name = %L$$, (select one from p))),
  '1', 'the branch manager can open the stored photo');
select is(pg_temp.value_as(:a_cashier, format($$select count(*) from storage.objects where bucket_id = 'attachments' and name = %L$$, (select one from p))),
  '0', 'a cashier who cannot see the complaint cannot open it');
select is(pg_temp.value_as(:b_owner, format($$select count(*) from storage.objects where bucket_id = 'attachments' and name = %L$$, (select one from p))),
  '0', 'nor another company''s Owner');
select is(pg_temp.photos(:b_owner), null::jsonb, 'another company gets nothing from the photo list');
select is(pg_temp.photos(:a_cashier), null::jsonb, 'a person who cannot see the complaint gets nothing either');

-- ---------------------------------------------------------------- the records (4)
select is(pg_temp.value_as(:a_manager, format($$select count(*) from public.attachments where storage_path = %L$$, (select one from p))),
  '1', 'the branch manager reads the photo record');
select is(pg_temp.value_as(:a_cashier, format($$select count(*) from public.attachments where storage_path = %L$$, (select one from p))),
  '0', 'a cashier who cannot see the complaint cannot read its photo records (file name, uploader)');
select is(pg_temp.value_as(:b_owner, format($$select count(*) from public.attachments where storage_path = %L$$, (select one from p))),
  '0', 'nor another company''s Owner');
select ok((select pg_get_constraintdef(oid) from pg_constraint where conname = 'attachments_purpose_check')
          like '%checklist_photo%' and (select pg_get_constraintdef(oid) from pg_constraint where conname = 'attachments_purpose_check')
          like '%complaint_photo%' and (select pg_get_constraintdef(oid) from pg_constraint where conname = 'attachments_purpose_check')
          like '%order_upload%', 'the allowed file kinds still include checklist photos and order uploads, plus complaint photos');

-- ---------------------------------------------------------------- direct statements (3)
select is(pg_temp.try_as(:a_manager, format($$update public.attachments set deleted_at = now(), delete_reason = 'x' where storage_path = %L$$,
                                           (select one from p))), '42501', 'a person''s own statement cannot remove a complaint photo');
select is(pg_temp.try_as(:a_owner, format($$update public.attachments set deleted_at = now(), delete_reason = 'x' where storage_path = %L$$,
                                         (select one from p))), '42501', 'not even the Owner''s');
select is(pg_temp.try_as(:a_manager, format($$insert into public.attachments (tenant_id, customer_id, complaint_id, purpose, storage_path,
  file_name, mime_type, size_bytes) values (%L, 'd1d00000-0000-4000-8000-000000000001', %L, 'complaint_photo', %L, 'x.jpg', 'image/jpeg', 100)$$,
  :tenant_a, (select id from cp), pg_temp.path('jpg'))), '42501', 'nor can a statement make the record: only the door does');

-- ---------------------------------------------------------------- limit and removing (8)
select is(pg_temp.add(:a_manager, (select two from p), 'image/png'), 'ok', 'a second photo');
select is((select string_agg(pg_temp.add(:a_manager, pg_temp.path('webp'), 'image/webp'), ',') from generate_series(1, 4)), 'ok,ok,ok,ok',
  'up to six photos');
select is(pg_temp.add(:a_manager, pg_temp.path('jpg'), 'image/jpeg'), 'photo_limit', 'a seventh is refused (records waiting for their file count too)');
select is((pg_temp.photos(:a_manager) ->> 'can_add'), 'false', 'and the screen is told there is no room');
select is(pg_temp.ph(:a_manager, 'remove', jsonb_build_object('attachment_id', (select id from public.attachments where storage_path = (select two from p)))),
  'reason_required', 'a photo is removed only with a reason');
select is(pg_temp.ph(:a_cashier, 'remove', jsonb_build_object('attachment_id', (select id from public.attachments where storage_path = (select two from p)),
  'reason', 'Wrong photo')), 'not_found', 'a person who cannot see the complaint cannot remove one');
select is(pg_temp.ph(:a_manager, 'remove', jsonb_build_object('attachment_id', (select id from public.attachments where storage_path = (select two from p)),
  'reason', 'Wrong photo')), 'ok', 'the branch manager removes it with a reason');
select is(pg_temp.ph(:a_manager, 'remove', jsonb_build_object('attachment_id', (select id from public.attachments where storage_path = (select two from p)),
  'reason', 'Again')), 'already_removed', 'twice is refused');

-- ---------------------------------------------------------------- closed is final (4)
update public.complaints set status = 'closed', resolution_note = 'Done', resolved_at = now(), closed_at = now()
where id = (select id from cp)::uuid;
select is(pg_temp.add(:a_manager, pg_temp.path('jpg'), 'image/jpeg'), 'complaint_closed', 'a closed complaint takes no new photo');
select is(pg_temp.ph(:a_manager, 'remove', jsonb_build_object('attachment_id', (select id from public.attachments where storage_path = (select one from p)),
  'reason', 'x')), 'complaint_closed', 'and loses none');
select is((pg_temp.photos(:a_manager) ->> 'can_add'), 'false', 'the screen is told so');
select is((pg_temp.photos(:a_manager) -> 'photos' -> 0 ->> 'can_remove'), 'false', 'and shows no remove button');

select * from finish();
rollback;
