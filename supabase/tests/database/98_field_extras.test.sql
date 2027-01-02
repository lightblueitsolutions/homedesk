-- Phase 3 step 11: field extras (Phase 3 document section 12). Decisions DL-956 to DL-965.
-- Covers: pin code lists (who changes them, the check, the removal log, the outside-area reason),
-- the photo checklist (who sets it, the stage rule on every path, photos counting only when stored,
-- the last photo staying, direct changes refused), staff pictures (who sets them, what is checked,
-- never selectable by a statement) and two-company separation through every door.
begin;
\ir _fixtures.psql

select plan(91);

\set ws_lab '''d1a00000-0000-4000-8000-000000000002'''
\set ws_inj '''d1a00000-0000-4000-8000-000000000003'''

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
    return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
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

-- The extras door as the server would: 'ok', or the rule key (HINT), else the error code.
create function pg_temp.fx(p_session uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform public.field_extras_action(p_session, '198.51.100.60'::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
end;
$$;

create function pg_temp.fx_data(p_session uuid, p_action text, p_args jsonb) returns jsonb
language sql as $$
  select public.field_extras_action(p_session, '198.51.100.60'::inet, p_action, p_args) -> 'data'
$$;

create function pg_temp.jobs(p_session uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform public.jobs_action(p_session, '198.51.100.61'::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
end;
$$;

create temp table s as
select pg_temp.session_of(:a_reception) as reception, pg_temp.session_of(:a_owner) as owner,
       pg_temp.session_of(:a_manager) as manager, pg_temp.session_of(:a_field1) as field,
       pg_temp.session_of(:a_field2) as field2, pg_temp.session_of(:b_owner) as b_owner;
select set_config('request.jwt.claims', '', true);
grant select on s to authenticated;

-- ---------------------------------------------------------------- what users may call
select ok(not has_function_privilege('authenticated', 'public.field_extras_action(uuid, inet, text, jsonb)', 'execute'),
  'signed-in users cannot call the extras door themselves (server only)');
select ok(not has_function_privilege('authenticated', 'public.tracking_staff_photo(text)', 'execute')
          and not has_function_privilege('anon', 'public.tracking_staff_photo(text)', 'execute'),
  'nor read a technician picture by link code (server only)');
select ok(not has_function_privilege('authenticated', 'app.field_extras_checklist_photo_add(jsonb)', 'execute'),
  'nor the checklist add function behind it');

-- ---------------------------------------------------------------- pin code lists
delete from public.branch_pincodes where tenant_id = :tenant_a;
select is(public.pincode_check(:a_branch_parent, '682001'), 'no_list', 'a branch with no list does no check');
select is(pg_temp.fx((select field from s), 'save_pincodes', jsonb_build_object('branch_id', :a_branch_parent, 'codes', '["682001"]'::jsonb)),
  'not_allowed', 'field staff cannot change the list');
select is(pg_temp.fx((select reception from s), 'save_pincodes', jsonb_build_object('branch_id', :a_branch_parent, 'codes', '["682001"]'::jsonb)),
  'not_allowed', 'nor reception');
select is(pg_temp.fx((select b_owner from s), 'save_pincodes', jsonb_build_object('branch_id', :a_branch_parent, 'codes', '["682001"]'::jsonb)),
  'not_allowed', 'another company''s Owner cannot change this company''s list');
select is(pg_temp.fx((select owner from s), 'save_pincodes', jsonb_build_object('branch_id', :a_branch_parent, 'codes', '["68 20-01", "not a pin!"]'::jsonb)),
  'pincodes_invalid', 'a pin code with strange characters is refused');
select is(pg_temp.fx((select owner from s), 'save_pincodes', jsonb_build_object('branch_id', :a_branch_parent, 'codes', '"682001"')),
  'pincodes_invalid', 'the list must be a list');
select is(pg_temp.fx((select owner from s), 'save_pincodes', jsonb_build_object('branch_id', :a_branch_parent,
  'codes', (select jsonb_agg(to_char(100000 + g, 'FM000000')) from generate_series(1, 301) g))),
  'pincodes_invalid', 'more than 300 codes is refused');
select is(pg_temp.fx_data((select owner from s), 'save_pincodes', jsonb_build_object('branch_id', :a_branch_parent,
  'codes', '["682 001", "682-002", "682001", "682003"]'::jsonb)) ->> 'total', '3',
  'the Owner saves a list: spaces and dashes go, repeats count once');
select is((select string_agg(pin_code, ',' order by pin_code) from public.branch_pincodes where branch_id = :a_branch_parent),
  '682001,682002,682003', 'the stored codes are plain');
select is(public.pincode_check(:a_branch_parent, '682 001'), 'served', 'a served pin code, typed with a space');
select is(public.pincode_check(:a_branch_parent, '682999'), 'outside', 'an unlisted pin code is outside');
select is(public.pincode_check(:a_branch_parent, ''), 'no_pin', 'nothing typed: nothing to check');
select is(pg_temp.value_as(:b_owner, format($$select public.pincode_check(%L, '682001')$$, :a_branch_parent)), 'no_list',
  'another company sees no list of this company''s branch');
select is(pg_temp.fx((select manager from s), 'save_pincodes', jsonb_build_object('branch_id', :a_branch_child, 'codes', '["682777"]'::jsonb)),
  'ok', 'the manager of the parent branch changes its child branch''s list');
select is(pg_temp.fx((select manager from s), 'save_pincodes', jsonb_build_object('branch_id', :a_branch_parent, 'codes', '["682001","682002"]'::jsonb)),
  'ok', 'a manager changes the list of the branch they manage');
select is((select count(*)::int from public.activity_log where action = 'access.branch_pincode.removed'
           and new_values is null and old_values -> 'pin_codes' = '["682003"]'::jsonb), 1,
  'the removed code is written to the activity log first');
select is((select count(*)::int from public.activity_log where action = 'access.branch_pincode.created'
           and ip_address = '198.51.100.60'::inet), 4, 'each added code is logged with the verified visitor address');
select is(pg_temp.try_as(:a_owner, format($$insert into public.branch_pincodes (tenant_id, branch_id, pin_code) values (%L, %L, '111111')$$,
  :tenant_a, :a_branch_parent)), '42501', 'nobody edits the list by a direct statement');

-- A first entry outside the area: the reason is kept in the order's history.
select is(pg_temp.jobs((select reception from s), 'create_first_entry', jsonb_build_object('entry',
  jsonb_build_object('branch_id', :a_branch_parent, 'workspace_ids', jsonb_build_array(:ws_lab),
                     'mobile', '9811100093', 'customer_name', 'Area Person', 'order_source', 'phone',
                     'needs_text', 'Far sample',
                     'new_address', jsonb_build_object('address_text', '1 Far Road', 'pin_code', '682999')))),
  'ok', 'a first entry at a pin code outside the list');
create temp table j as
select jb.id, jb.customer_id, jb.tenant_id from public.jobs jb join public.customers c on c.id = jb.customer_id where c.mobile = '+919811100093';
grant select on j to authenticated;
select is((select count(*)::int from public.activity_log where action = 'jobs.service_area.outside' and record_id = (select id from j)
           and new_values ->> 'reason' = 'No reason given'), 1,
  'the order''s history already says it is outside the area, even if the browser never sends a reason');
select is(pg_temp.fx((select reception from s), 'log_outside_area',
  jsonb_build_object('job_ids', jsonb_build_array((select id from j)), 'pin_code', '682999', 'reason', '  ')),
  'reason_required', 'continuing outside the area needs a reason');
select is(pg_temp.fx_data((select reception from s), 'log_outside_area',
  jsonb_build_object('job_ids', jsonb_build_array((select id from j)), 'pin_code', '682999', 'reason', 'Regular customer')) ->> 'logged',
  '1', 'with a reason it is logged once');
select is((select new_values ->> 'reason' from public.activity_log where action = 'jobs.service_area.outside' and record_id = (select id from j)
           and new_values ->> 'reason' <> 'No reason given'),
  'Regular customer', 'the reason is in the order''s history');
select is(pg_temp.fx_data((select reception from s), 'log_outside_area',
  jsonb_build_object('job_ids', jsonb_build_array((select id from j)), 'pin_code', '682001', 'reason', 'Made up')) ->> 'logged',
  '0', 'a served pin code logs nothing (the reason cannot be attached to an order that was in the area)');
select is(pg_temp.fx_data((select b_owner from s), 'log_outside_area',
  jsonb_build_object('job_ids', jsonb_build_array((select id from j)), 'pin_code', '682999', 'reason', 'Other company')) ->> 'logged',
  '0', 'another company cannot attach a reason to this company''s order');

-- ---------------------------------------------------------------- photo checklist: who sets it
create function pg_temp.stage(p_ws uuid, p_tag text) returns uuid language sql as $$
  select id from public.workspace_stages where workspace_id = p_ws and tag = p_tag order by sort_order limit 1
$$;

select is(pg_temp.fx((select reception from s), 'checklist_save', jsonb_build_object('workspace_id', :ws_lab, 'label', 'Before',
  'stage_id', pg_temp.stage(:ws_lab, 'ready'))), 'not_allowed', 'reception cannot change the checklist');
select is(pg_temp.fx((select owner from s), 'checklist_save', jsonb_build_object('workspace_id', :ws_lab, 'label', ' ',
  'stage_id', pg_temp.stage(:ws_lab, 'ready'))), 'label_invalid', 'an item needs a name');
select is(pg_temp.fx((select owner from s), 'checklist_save', jsonb_build_object('workspace_id', :ws_lab, 'label', 'Before',
  'stage_id', pg_temp.stage(:ws_lab, 'new'))), 'checklist_stage_invalid', 'an item cannot ask for the photo at New');
select is(pg_temp.fx((select owner from s), 'checklist_save', jsonb_build_object('workspace_id', :ws_lab, 'label', 'Before',
  'stage_id', pg_temp.stage(:ws_inj, 'ready'))), 'checklist_stage_invalid', 'the stage must be of the same workspace');
select is(pg_temp.fx((select b_owner from s), 'checklist_save', jsonb_build_object('workspace_id', :ws_lab, 'label', 'Before',
  'stage_id', pg_temp.stage(:ws_lab, 'ready'))), 'value_invalid', 'another company cannot add items to this workspace');
select is(pg_temp.fx((select owner from s), 'checklist_save', jsonb_build_object('workspace_id', :ws_lab, 'label', ' Before ',
  'stage_id', pg_temp.stage(:ws_lab, 'ready'), 'sort_order', 1)), 'ok', 'the Owner adds a photo needed before Ready');
select is((select label from public.photo_checklist_items where workspace_id = :ws_lab and sort_order = 1), 'Before', 'the name is trimmed');
select is(pg_temp.fx((select owner from s), 'checklist_save', jsonb_build_object('workspace_id', :ws_lab, 'label', 'Finished',
  'stage_id', pg_temp.stage(:ws_lab, 'completed'), 'sort_order', 2)), 'ok', 'and one needed before Completed');
select is(pg_temp.fx((select b_owner from s), 'checklist_save', jsonb_build_object('id', (select id from public.photo_checklist_items
  where workspace_id = :ws_lab and label = 'Finished'), 'workspace_id', :ws_lab, 'label', 'Hacked', 'stage_id', pg_temp.stage(:ws_lab, 'completed'))),
  'not_found', 'another company cannot change this company''s item');
select is(pg_temp.try_as(:a_owner, format($$delete from public.photo_checklist_items where tenant_id = %L$$, :tenant_a)),
  '42501', 'items are never deleted by a statement');

-- ---------------------------------------------------------------- the stage rule on every path
create function pg_temp.path(p_ext text) returns text language sql as $$
  select (select tenant_id::text from j) || '/customers/' || (select customer_id from j) || '/jobs/' || (select id from j) || '/'
         || gen_random_uuid() || '.' || p_ext
$$;
create function pg_temp.item(p_label text) returns uuid language sql as $$
  select id from public.photo_checklist_items where workspace_id = 'd1a00000-0000-4000-8000-000000000002' and label = p_label
$$;
create function pg_temp.add(p_session uuid, p_item uuid, p_path text, p_mime text, p_size int default 2000) returns text language sql as $$
  select pg_temp.fx(p_session, 'checklist_photo_add', jsonb_build_object('job_id', (select id from j), 'item_id', p_item,
    'storage_path', p_path, 'file_name', 'x.jpg', 'mime_type', p_mime, 'size_bytes', p_size))
$$;
create function pg_temp.move(p_tag text) returns text language sql as $$
  select pg_temp.jobs((select reception from s), 'move_job_stage', jsonb_build_object('job_id', (select id from j),
    'stage_id', pg_temp.stage('d1a00000-0000-4000-8000-000000000002', p_tag)))
$$;

select is(pg_temp.value_as(:a_reception, format($$select (public.job_checklist(%L) ->> 'missing')$$, (select id from j))), '2',
  'both photos are missing at first');
select is(pg_temp.move('ready'), 'checklist_needed', 'the order cannot reach Ready without the first photo');
select throws_ok(format($$update public.jobs set stage_id = (select id from public.workspace_stages where workspace_id = %L and tag = 'completed')
                          where id = %L$$, :ws_lab, (select id from j)),
  '23514', 'Take the required photos first: Before, Finished.', 'a direct change by the database owner is refused too (every path is checked)');

select is(pg_temp.add((select reception from s), pg_temp.item('Before'), pg_temp.path('pdf'), 'application/pdf'),
  'file_type_invalid', 'a PDF is not a photo');
select is(pg_temp.add((select reception from s), pg_temp.item('Before'), :tenant_a || '/customers/' || (select customer_id from j) || '/' || gen_random_uuid() || '.jpg', 'image/jpeg'),
  'path_invalid', 'a file outside the order''s folder is refused');
select is(pg_temp.add((select reception from s), pg_temp.item('Before'), pg_temp.path('jpg'), 'image/jpeg', 6000000),
  'file_too_big', 'more than 5 MB is refused');
select is(pg_temp.add((select b_owner from s), pg_temp.item('Before'), pg_temp.path('jpg'), 'image/jpeg'),
  'not_found', 'another company cannot add a photo to this order');
select is(pg_temp.add((select reception from s), '00000000-0000-4000-8000-000000000000', pg_temp.path('jpg'), 'image/jpeg'),
  'not_found', 'a photo that is not on the checklist is refused');

create temp table p as select pg_temp.path('jpg') as one, pg_temp.path('jpg') as two;
select is(pg_temp.add((select reception from s), pg_temp.item('Before'), (select one from p), 'image/jpeg'), 'ok', 'reception records the first photo');
select is(pg_temp.move('ready'), 'checklist_needed', 'a recorded photo whose file never arrived does not count');
insert into storage.objects (bucket_id, name, metadata) values ('attachments', (select one from p), '{"size": 3000}');
select is(pg_temp.move('ready'), 'checklist_needed', 'nor a file of another size than recorded');
update storage.objects set metadata = '{"size": 2000}' where bucket_id = 'attachments' and name = (select one from p);
select is(pg_temp.move('ready'), 'ok', 'once storage holds the file at the recorded size, the order reaches Ready');
select is(pg_temp.value_as(:a_reception, format($$select (public.job_checklist(%L) ->> 'missing')$$, (select id from j))), '1',
  'one photo is still missing');
select throws_ok(format($$update public.jobs set stage_id = (select id from public.workspace_stages where workspace_id = %L and tag = 'completed')
                          where id = %L$$, :ws_lab, (select id from j)),
  '23514', 'Take the required photos first: Finished.', 'Completed waits for the second photo');
select is(pg_temp.try_as(:a_owner, format($$update public.attachments set deleted_at = now() where id = (select id from public.attachments where storage_path = %L)$$, (select one from p))),
  '42501', 'a statement cannot remove a checklist photo');

select is(pg_temp.fx((select reception from s), 'checklist_photo_remove', jsonb_build_object(
  'attachment_id', (select id from public.attachments where storage_path = (select one from p)), 'reason', '')),
  'reason_required', 'removing a photo needs a reason');
select is(pg_temp.fx((select reception from s), 'checklist_photo_remove', jsonb_build_object(
  'attachment_id', (select id from public.attachments where storage_path = (select one from p)), 'reason', 'Blurry')),
  'checklist_last_needed', 'the only photo of an item the order has already reached cannot be removed');
select is(pg_temp.add((select reception from s), pg_temp.item('Before'), (select two from p), 'image/jpeg'), 'ok', 'a replacement is recorded first');
insert into storage.objects (bucket_id, name, metadata) values ('attachments', (select two from p), '{"size": 2000}');
select is(pg_temp.fx((select reception from s), 'checklist_photo_remove', jsonb_build_object(
  'attachment_id', (select id from public.attachments where storage_path = (select one from p)), 'reason', 'Blurry')),
  'ok', 'then the first can go');
select is(pg_temp.fx((select owner from s), 'checklist_save', jsonb_build_object('id', pg_temp.item('Finished'), 'workspace_id', :ws_lab,
  'label', 'Finished', 'stage_id', pg_temp.stage(:ws_lab, 'completed'), 'sort_order', 2, 'is_active', false)),
  'ok', 'the Owner switches the second photo off');
select is(pg_temp.value_as(:a_reception, format($$select (public.job_checklist(%L) ->> 'missing')$$, (select id from j))), '0',
  'nothing is missing now');
select is(app.checklist_missing((select j2 from public.jobs j2 where j2.id = (select id from j)),
                                (select sort_order from public.workspace_stages where workspace_id = :ws_lab and tag = 'completed')),
          '{}'::text[], 'a switched-off item no longer stops Completed');

-- ---------------------------------------------------------------- staff pictures
create function pg_temp.pic(p_bytes int default 300, p_head text default 'ffd8ff') returns text language sql as $$
  select encode(decode(p_head, 'hex') || decode(repeat('00', p_bytes), 'hex'), 'base64')
$$;
-- postgres wraps long base64 with newlines: send it as one line
create function pg_temp.pic1(p_bytes int default 300, p_head text default 'ffd8ff') returns text language sql as $$
  select replace(pg_temp.pic(p_bytes, p_head), E'\n', '')
$$;

select is(pg_temp.fx((select field from s), 'staff_photo_set', jsonb_build_object('mime_type', 'image/jpeg', 'data', pg_temp.pic1())),
  'ok', 'a person sets their own picture');
select is(pg_temp.fx((select field2 from s), 'staff_photo_set', jsonb_build_object('staff_id', :a_field1, 'mime_type', 'image/jpeg', 'data', pg_temp.pic1())),
  'not_allowed', 'another field person cannot set it');
select is(pg_temp.fx((select field from s), 'staff_photo_set', jsonb_build_object('staff_id', :a_owner, 'mime_type', 'image/jpeg', 'data', pg_temp.pic1())),
  'not_allowed', 'nor the Owner''s');
select is(pg_temp.fx((select manager from s), 'staff_photo_set', jsonb_build_object('staff_id', :a_owner, 'mime_type', 'image/jpeg', 'data', pg_temp.pic1())),
  'not_allowed', 'a manager cannot change the Owner''s picture');
select is(pg_temp.fx((select manager from s), 'staff_photo_set', jsonb_build_object('staff_id', :a_field2, 'mime_type', 'image/jpeg', 'data', pg_temp.pic1())),
  'ok', 'a manager sets a field person''s picture');
select is(pg_temp.fx((select b_owner from s), 'staff_photo_set', jsonb_build_object('staff_id', :a_field2, 'mime_type', 'image/jpeg', 'data', pg_temp.pic1())),
  'not_allowed', 'another company cannot');
select is(pg_temp.fx((select field from s), 'staff_photo_set', jsonb_build_object('mime_type', 'image/gif', 'data', pg_temp.pic1())),
  'photo_invalid', 'only JPEG or WebP');
select is(pg_temp.fx((select field from s), 'staff_photo_set', jsonb_build_object('mime_type', 'image/jpeg', 'data', pg_temp.pic1(300, '474946'))),
  'photo_invalid', 'a file that is not really a JPEG is refused');
select is(pg_temp.fx((select field from s), 'staff_photo_set', jsonb_build_object('mime_type', 'image/jpeg', 'data', pg_temp.pic1(110000))),
  'photo_invalid', 'more than 100 KB is refused');
select is(pg_temp.fx((select field from s), 'staff_photo_set', jsonb_build_object('mime_type', 'image/jpeg', 'data', 'not base64 !')),
  'photo_invalid', 'something that is not a picture at all is refused');
select is(pg_temp.value_as(:a_reception, format($$select public.staff_photo(%L) ->> 'mime_type'$$, :a_field1)), 'image/jpeg',
  'staff of the company read the picture through the function');
select is(pg_temp.value_as(:b_owner, format($$select (public.staff_photo(%L) is null)::text$$, :a_field1)), 'true',
  'another company gets nothing');
select is(pg_temp.try_as(:a_reception, $$select image from public.staff_photos$$), '42501', 'the picture is never selectable by a statement');
select is(pg_temp.value_as(:a_reception, $$select count(*)::text from public.staff_photos$$)::int > 0, true, 'but the fact that one exists is');
select is((select count(*)::int from public.activity_log where action like 'access.staff_photo.%'
           and new_values ? 'image' and new_values ->> 'image' <> '[hidden]'), 0,
  'the picture itself never enters the activity log');
select is(pg_temp.fx((select field from s), 'staff_photo_remove', '{}'::jsonb), 'ok', 'a person removes their own picture');
select is((select count(*)::int from public.staff_photos where staff_id = :a_field1), 0, 'it is gone');
select is((select count(*)::int from public.activity_log where action = 'access.staff_photo.removed'), 1, 'and the removal is logged');

select is(pg_temp.value_as(:a_owner, format($$select jsonb_typeof(public.route_batch_candidates(%L))$$, :a_branch_parent)), 'array',
  'the Owner reads the route batch candidates (the query itself runs)');
select is(pg_temp.value_as(:b_owner, format($$select (public.route_batch_candidates(%L) is null)::text$$, :a_branch_parent)), 'true',
  'another company gets nothing from the route batch candidates');

-- Review fixes: an item added after an order reached its stage never applies to that order.
select is(app.checklist_applies(:tenant_a, (select id from j), now() + interval '1 hour', 0), false,
  'an item added after the order was already at or past its stage does not apply to it');
select is(app.checklist_applies(:tenant_a, (select id from j), now() - interval '1 day', 0), true,
  'an item that existed before the order reached its stage applies');

-- Route batch candidates: only for dispatchers, and only Ready jobs of the branch.
select is(pg_temp.value_as(:a_field1, format($$select (public.route_batch_candidates(%L) is null)::text$$, :a_branch_parent)), 'true',
  'a person without dispatch rights gets nothing');
select is(pg_temp.value_as(:a_owner, format($$select jsonb_array_length(public.route_batch_candidates(%L))::text$$, :a_branch_parent))::int,
  (select count(*)::int from public.jobs jb join public.workspace_stages st on st.tenant_id = jb.tenant_id and st.id = jb.stage_id and st.tag = 'ready'
   where jb.branch_id = :a_branch_parent and jb.completed_at is null and jb.cancelled_at is null),
  'a dispatcher gets exactly the Ready, open jobs of the branch');

-- Staff pictures follow who can see the staff record (branch manager of one branch, person of another).
delete from public.staff_branches where staff_id = :a_field2;
select is(pg_temp.fx((select manager from s), 'staff_photo_set', jsonb_build_object('staff_id', :a_field2, 'mime_type', 'image/jpeg', 'data', pg_temp.pic1())),
  'not_allowed', 'a manager cannot set the picture of a person they cannot see');
select is(pg_temp.fx((select manager from s), 'staff_photo_remove', jsonb_build_object('staff_id', :a_field2)),
  'not_allowed', 'nor remove it');
select is(pg_temp.fx((select owner from s), 'staff_photo_set', jsonb_build_object('staff_id', :a_field2, 'mime_type', 'image/jpeg', 'data', pg_temp.pic1())),
  'ok', 'the Owner still can');
select is(pg_temp.value_as(:a_reception, format($$select (public.staff_photo(%L) is null)::text$$, :a_field2)), 'true',
  'a colleague who cannot see the staff record cannot read the picture');
select is(pg_temp.value_as(:a_owner, format($$select public.staff_photo(%L) ->> 'mime_type'$$, :a_field2)), 'image/jpeg',
  'the Owner reads it');

-- The pin code never enters the activity log (Phase 1 rule): remove the customer and look for it.
select pg_temp.end_open_work((select customer_id from j));
select is(pg_temp.try_as(:a_owner, format($$select public.anonymise_customer(%L, 'Asked to be forgotten', 'REMOVE')$$, (select customer_id from j))),
  'ok', 'the customer of the outside order is removed');
select is((select count(*)::int from public.activity_log where old_values::text like '%682999%' or new_values::text like '%682999%'), 0,
  'the pin code appears nowhere in the activity log, including the outside-area entries');

select * from finish();
rollback;
