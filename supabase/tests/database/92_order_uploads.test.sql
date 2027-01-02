-- Order uploads (P1-M8, Ibrahim 23 Nov 2026): per workspace, a photo or file on one-off and
-- recurring orders, optional or mandatory before a chosen stage. Cards TC-P1M8-01 to 04.
begin;
\ir _fixtures.psql

select plan(65);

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

-- Calls a server door as the server would: 'ok', or the rule key (HINT), else the error code.
create function pg_temp.up(p_session uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform public.order_uploads_action(p_session, '198.51.100.40'::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
end;
$$;
create function pg_temp.jobs(p_session uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform public.jobs_action(p_session, '198.51.100.41'::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
end;
$$;

create temp table s as
select pg_temp.session_of(:a_reception) as reception, pg_temp.session_of(:a_owner) as owner,
       pg_temp.session_of(:a_manager) as manager, pg_temp.session_of(:a_field1) as field;
select set_config('request.jwt.claims', '', true);
grant select on s to authenticated;

-- ---------------------------------------------------------------- rules

select is((select count(*)::int from public.workspace_upload_rules),
          (select count(*)::int * 2 from public.workspaces), 'every workspace has two upload rules');
select is((select count(*)::int from public.workspace_upload_rules where is_on
           and workspace_id <> 'd1a00000-0000-4000-8000-000000000001'), 0,
          'all switched off at the start (the demo seed switches on one optional photo)');

insert into public.workspaces (tenant_id, display_name, job_number_prefix) values (:tenant_a, 'Upload test line', 'UPT');
select is((select string_agg(r.order_kind, ',' order by r.order_kind) from public.workspace_upload_rules r
           join public.workspaces w on w.id = r.workspace_id where w.display_name = 'Upload test line'),
          'one_off,recurring', 'a new workspace gets its two rules at once');

select is(pg_temp.try_as(:a_reception, format($$insert into public.workspace_upload_rules (tenant_id, workspace_id, order_kind)
                                                values (%L, %L, 'one_off')$$, :tenant_a, :ws_lab)),
          '42501', 'nobody adds rules by hand');
select is(pg_temp.try_as(:a_reception, $$delete from public.workspace_upload_rules$$),
          '42501', 'nobody deletes rules');
select is(pg_temp.value_as(:a_field1, format($$with u as (update public.workspace_upload_rules set is_on = true
                                               where workspace_id = %L returning 1) select count(*)::text from u$$, :ws_lab)),
          '0', 'a person without Manage settings cannot switch a rule');
select is(pg_temp.value_as(:b_owner, format($$with u as (update public.workspace_upload_rules set is_on = true
                                              where workspace_id = %L returning 1) select count(*)::text from u$$, :ws_lab)),
          '0', 'another company cannot switch this company''s rule');
select is(pg_temp.value_as(:b_owner, format($$select count(*)::text from public.workspace_upload_rules where tenant_id = %L$$, :tenant_a)),
          '0', 'another company cannot read this company''s rules');
select is(pg_temp.try_as(:a_owner, format($$update public.workspace_upload_rules
                                           set required_before_stage_id = (select id from public.workspace_stages where workspace_id = %1$L and tag = 'new')
                                           where workspace_id = %1$L and order_kind = 'one_off'$$, :ws_lab)),
          'upload_stage_invalid', 'a rule cannot ask for the upload before New');
select is(pg_temp.try_as(:a_owner, format($$update public.workspace_upload_rules set order_kind = 'recurring'
                                           where workspace_id = %L and order_kind = 'one_off'$$, :ws_lab)),
          '42501', 'a rule stays with its order kind');
select is(pg_temp.try_as(:a_owner, format($$update public.workspace_upload_rules
                                           set required_before_stage_id = (select id from public.workspace_stages where workspace_id = %1$L and tag = 'completed')
                                           where workspace_id = %2$L and order_kind = 'one_off'$$, :ws_inj, :ws_lab)),
          '23503', 'the stage must belong to the same workspace');
select is(pg_temp.try_as(:a_owner, format($$update public.workspace_upload_rules
                                           set is_on = true, is_mandatory = true, file_kind = 'photo', max_files = 2,
                                               instruction = '  Photo of the sample label  ',
                                               required_before_stage_id = (select id from public.workspace_stages where workspace_id = %1$L and tag = 'ready')
                                           where workspace_id = %1$L and order_kind = 'one_off'$$, :ws_lab)),
          'ok', 'the Owner switches on a mandatory photo before Ready');
select is((select instruction from public.workspace_upload_rules where workspace_id = :ws_lab and order_kind = 'one_off'),
          'Photo of the sample label', 'the instruction is trimmed');
select is((select l.action from public.activity_log l join public.workspace_upload_rules r on r.id = l.record_id
           where r.workspace_id = :ws_lab and r.order_kind = 'one_off' order by l.created_at desc, l.id desc limit 1),
          'settings.upload_rule.updated', 'the change is in the activity log');

-- ---------------------------------------------------------------- an order that needs the upload

select is(pg_temp.jobs((select reception from s), 'create_first_entry', jsonb_build_object('entry',
  jsonb_build_object('branch_id', :a_branch_parent, 'workspace_ids', jsonb_build_array(:ws_lab),
                     'mobile', '9811100092', 'customer_name', 'Upload Person', 'order_source', 'phone',
                     'needs_text', 'Sample pick-up',
                     'new_address', jsonb_build_object('address_text', '9 Upload Road', 'pin_code', '682020')))),
  'ok', 'a first entry in the lab workspace');
create temp table j as
select jb.id, jb.customer_id, jb.tenant_id from public.jobs jb join public.customers c on c.id = jb.customer_id where c.mobile = '+919811100092';
grant select on j to authenticated;

create function pg_temp.path(p_ext text) returns text language sql as $$
  select (select tenant_id::text from j) || '/customers/' || (select customer_id from j) || '/jobs/' || (select id from j) || '/'
         || gen_random_uuid() || '.' || p_ext
$$;
create function pg_temp.add(p_session uuid, p_path text, p_mime text) returns text language sql as $$
  select pg_temp.up(p_session, 'add', jsonb_build_object('job_id', (select id from j), 'storage_path', p_path,
                                                         'file_name', 'label.jpg', 'mime_type', p_mime, 'size_bytes', 2000))
$$;

select is(pg_temp.jobs((select reception from s), 'move_job_stage',
  jsonb_build_object('job_id', (select id from j), 'stage_id', (select id from public.workspace_stages where workspace_id = :ws_lab and tag = 'ready'))),
  'upload_needed', 'the order cannot reach Ready without the photo');
select ok('upload_needed' = any (app.job_completion_blockers((select id from j))),
  'Completed lists the missing upload too');
select throws_ok(format($$update public.jobs set stage_id = (select id from public.workspace_stages where workspace_id = %L and tag = 'completed')
                          where id = %L$$, :ws_lab, (select id from j)),
  '23514', null, 'even a direct change by the database owner is refused (every path is checked)');

select ok(not has_function_privilege('authenticated', 'public.order_uploads_action(uuid, inet, text, jsonb)', 'execute'),
  'signed-in users cannot call the upload door themselves');
select ok(not has_function_privilege('authenticated', 'app.add_order_upload(uuid, text, text, text, integer)', 'execute'),
  'nor the add function behind it');

select is(pg_temp.add((select reception from s), pg_temp.path('pdf'), 'application/pdf'),
  'file_type_invalid', 'a PDF is refused when the rule asks for photos');
select is(pg_temp.add((select reception from s), :tenant_a || '/customers/' || (select customer_id from j) || '/' || gen_random_uuid() || '.jpg', 'image/jpeg'),
  'path_invalid', 'a file outside the order''s folder is refused');
select is(pg_temp.add((select reception from s), pg_temp.path('jpg') || '/../x.jpg', 'image/jpeg'),
  'path_invalid', 'a path that climbs out is refused');
select is(pg_temp.up((select reception from s), 'add', jsonb_build_object('job_id', (select id from j), 'storage_path', pg_temp.path('jpg'),
                                                                          'file_name', 'big.jpg', 'mime_type', 'image/jpeg', 'size_bytes', 6000000)),
  'file_too_big', 'a file over 5 MB is refused');

-- The company's largest file (DL-409): 1 to 5 MB, checked when the file is recorded.
select is(pg_temp.try_as(:a_owner, format($$update public.workspace_upload_rules set max_file_mb = 6
                                           where workspace_id = %L and order_kind = 'one_off'$$, :ws_lab)),
          '23514', 'the largest file cannot go above the 5 MB ceiling');
select is(pg_temp.try_as(:a_owner, format($$update public.workspace_upload_rules set max_file_mb = 1
                                           where workspace_id = %L and order_kind = 'one_off'$$, :ws_lab)),
          'ok', 'the Owner sets the largest file to 1 MB');
select is(pg_temp.up((select reception from s), 'add', jsonb_build_object('job_id', (select id from j), 'storage_path', pg_temp.path('jpg'),
                                                                          'file_name', 'two.jpg', 'mime_type', 'image/jpeg', 'size_bytes', 1048577)),
  'file_too_big', 'a file over the company''s 1 MB is refused');
select is(pg_temp.value_as(:a_reception, format($$select (public.order_uploads(%L) ->> 'max_file_mb')$$, (select id from j))),
  '1', 'the screens are told the largest file');

create temp table p as select pg_temp.path('jpg') as one, pg_temp.path('jpg') as two, pg_temp.path('png') as three;
select is(pg_temp.add((select reception from s), (select one from p), 'image/jpeg'), 'ok', 'the desk records a photo');
select is((select host(l.ip_address) from public.activity_log l join public.attachments a on a.id = l.record_id
           where a.storage_path = (select one from p) limit 1),
  '198.51.100.40', 'the activity log keeps the visitor''s verified address');
select is(pg_temp.jobs((select reception from s), 'move_job_stage',
  jsonb_build_object('job_id', (select id from j), 'stage_id', (select id from public.workspace_stages where workspace_id = :ws_lab and tag = 'ready'))),
  'upload_needed', 'a recorded file that storage does not hold does not count');

-- A larger file sent with the ticket than the one recorded never counts.
insert into storage.objects (bucket_id, name, metadata) values ('attachments', (select one from p), '{"size": 3000000}');
select is(pg_temp.value_as(:a_reception, format($$select (public.order_uploads(%L) -> 'files' -> 0 ->> 'is_stored')$$, (select id from j))),
  'false', 'a stored file of another size than recorded shows as not finished');
select is(pg_temp.jobs((select reception from s), 'move_job_stage',
  jsonb_build_object('job_id', (select id from j), 'stage_id', (select id from public.workspace_stages where workspace_id = :ws_lab and tag = 'ready'))),
  'upload_needed', 'and does not count for the needed upload');
update storage.objects set metadata = '{"size": 2000}' where bucket_id = 'attachments' and name = (select one from p);
select is(pg_temp.jobs((select reception from s), 'move_job_stage',
  jsonb_build_object('job_id', (select id from j), 'stage_id', (select id from public.workspace_stages where workspace_id = :ws_lab and tag = 'ready'))),
  'ok', 'with the photo in storage the order moves to Ready');

select is(pg_temp.value_as(:a_reception, format($$select (public.order_uploads(%L) ->> 'is_locked')$$, (select id from j))),
  'true', 'the screen shows the only photo as kept');
select is(pg_temp.up((select owner from s), 'remove', jsonb_build_object('attachment_id',
            (select id from public.attachments where storage_path = (select one from p)), 'reason', 'Wrong photo')),
  'upload_last_needed', 'the last photo stays once the order is past Ready, even for the Owner');
select is(pg_temp.try_as(:a_reception, format($$update public.attachments set deleted_at = now(), delete_reason = 'x' where storage_path = %L$$,
                                              (select one from p))),
  '42501', 'the person''s own statement cannot remove an order upload');

select is(pg_temp.add((select field from s), (select two from p), 'image/jpeg'),
  'not_found', 'a field person not on the order cannot add to it');
select is(pg_temp.add((select manager from s), (select two from p), 'image/jpeg'), 'ok', 'the branch manager adds a replacement');
insert into storage.objects (bucket_id, name, metadata) values ('attachments', (select two from p), '{"size": 2000}');
select is(pg_temp.add((select reception from s), (select three from p), 'image/png'),
  'upload_limit', 'no more than the rule''s most files');
select is(pg_temp.up((select reception from s), 'remove', jsonb_build_object('attachment_id',
            (select id from public.attachments where storage_path = (select two from p)), 'reason', 'Duplicate')),
  'not_allowed', 'the desk cannot remove a file someone else added');
select is(pg_temp.up((select reception from s), 'remove', jsonb_build_object('attachment_id',
            (select id from public.attachments where storage_path = (select one from p)), 'reason', '  ')),
  'reason_required', 'a reason is needed');
select is(pg_temp.up((select reception from s), 'remove', jsonb_build_object('attachment_id',
            (select id from public.attachments where storage_path = (select one from p)), 'reason', 'Blurred')),
  'ok', 'once replaced, the person who added the first photo removes it');
select is((select delete_reason from public.recycle_bin where record_id = (select id from public.attachments where storage_path = (select one from p))),
  'Blurred', 'it goes to the recycle bin with its reason (kept, not erased)');

select is(pg_temp.value_as(:a_reception, format($$select jsonb_array_length(public.order_uploads(%L) -> 'files')::text$$, (select id from j))),
  '1', 'the order shows its one photo in use');
select is(pg_temp.value_as(:b_owner, format($$select coalesce(public.order_uploads(%L)::text, 'none')$$, (select id from j))),
  'none', 'another company sees nothing');

-- ---------------------------------------------------------------- storage of job files (DL-406)

create temp table p2 as select pg_temp.path('jpg') as four;
grant select on p2 to authenticated;
select is(pg_temp.add((select manager from s), (select four from p2), 'image/jpeg'), 'ok', 'a third photo is recorded');
select is(pg_temp.try_as(:b_owner, $$insert into storage.objects (bucket_id, name) values ('attachments', (select four from p2))$$),
  '42501', 'another company cannot put a file in this order''s folder');
select is(pg_temp.try_as(:a_reception, $$insert into storage.objects (bucket_id, name) values ('attachments', (select four from p2))$$),
  '42501', 'nor can someone who did not record it');
select is(pg_temp.try_as(:a_manager, $$insert into storage.objects (bucket_id, name) values ('attachments', (select four from p2))$$),
  'ok', 'the person who recorded it uploads it into the order''s folder (job files reach storage)');
select is(pg_temp.value_as(:a_field1, $$select count(*)::text from storage.objects where name = (select four from p2)$$),
  '0', 'a field person not on the order cannot see the file');
select is(pg_temp.value_as(:a_reception, $$select count(*)::text from storage.objects where name = (select four from p2)$$),
  '1', 'the desk, who can see the order, can');
select is(pg_temp.value_as(:b_owner, $$select count(*)::text from storage.objects where name = (select four from p2)$$),
  '0', 'another company cannot read the file');
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role)
values (:tenant_a, (select id from j), :a_field1, 'assigned');
select is(pg_temp.value_as(:a_field1, $$select count(*)::text from storage.objects where name = (select four from p2)$$),
  '1', 'the field person assigned to the order can');
select is(pg_temp.value_as(:a_reception, $$select count(*)::text from storage.objects
                                            where bucket_id = 'attachments' and name like (select four from p2) || '%x'$$),
  '0', 'a path with no file record behind it gives nothing');

-- Review S1: a walk-in order that later gets an existing customer's number moves to that
-- customer; its files stay in the old folder and must stay openable.
update public.jobs set customer_id = 'd1d00000-0000-4000-8000-000000000001' where id = (select id from j);
select is(pg_temp.value_as(:a_reception, $$select count(*)::text from storage.objects where name = (select four from p2)$$),
  '1', 'files stay openable after the order moves to another customer');
select is(pg_temp.value_as(:b_owner, format($$select array_to_string(app.job_completion_blockers(%L), ',')$$, (select id from j))),
  'not_found', 'another company learns nothing from the completion reasons (review N3)');

-- ---------------------------------------------------------------- switched off, cancel, recurring

select is(pg_temp.jobs((select reception from s), 'create_first_entry', jsonb_build_object('entry',
  jsonb_build_object('branch_id', :a_branch_parent, 'workspace_ids', jsonb_build_array(:ws_inj),
                     'mobile', '9811100093', 'customer_name', 'No Upload Person', 'order_source', 'phone',
                     'needs_text', 'Injection',
                     'new_address', jsonb_build_object('address_text', '10 Upload Road', 'pin_code', '682020')))),
  'ok', 'an order in a workspace without uploads');
select is(pg_temp.up((select reception from s), 'add', jsonb_build_object('job_id',
            (select jb.id from public.jobs jb join public.customers c on c.id = jb.customer_id where c.mobile = '+919811100093'),
            'storage_path', 'x', 'file_name', 'a.jpg', 'mime_type', 'image/jpeg', 'size_bytes', 10)),
  'upload_off', 'no uploads where the workspace does not ask for them');

select is(pg_temp.jobs((select owner from s), 'create_first_entry', jsonb_build_object('entry',
  jsonb_build_object('branch_id', :a_branch_parent, 'workspace_ids', jsonb_build_array(:ws_lab),
                     'mobile', '9811100094', 'customer_name', 'Cancel Person', 'order_source', 'phone',
                     'needs_text', 'Sample pick-up',
                     'new_address', jsonb_build_object('address_text', '11 Upload Road', 'pin_code', '682020')))),
  'ok', 'another lab order without its photo');
select is(pg_temp.jobs((select owner from s), 'cancel_job', jsonb_build_object('job_id',
            (select jb.id from public.jobs jb join public.customers c on c.id = jb.customer_id where c.mobile = '+919811100094'),
            'reason', 'customer_cancelled')),
  'ok', 'a missing upload never stops a cancellation');

select is((select (app.order_upload_rule(jsonb_populate_record(jb, jsonb_build_object('recurring_plan_id', gen_random_uuid())))).order_kind
           from public.jobs jb where jb.id = (select id from j)),
  'recurring', 'an order from a recurring order follows the recurring rule');

-- Review S2: On hold placed after the needed stage cannot be used to step past the rule.
insert into public.workspace_stages (tenant_id, workspace_id, name, tag, colour, sort_order)
values (:tenant_a, :ws_lab, 'Waiting for lab', 'on_hold', 'grey', 50);
select is(pg_temp.jobs((select owner from s), 'create_first_entry', jsonb_build_object('entry',
  jsonb_build_object('branch_id', :a_branch_parent, 'workspace_ids', jsonb_build_array(:ws_lab),
                     'mobile', '9811100095', 'customer_name', 'Hold Person', 'order_source', 'phone',
                     'needs_text', 'Sample pick-up',
                     'new_address', jsonb_build_object('address_text', '12 Upload Road', 'pin_code', '682020')))),
  'ok', 'a lab order without its photo');
create temp table h as
select jb.id from public.jobs jb join public.customers c on c.id = jb.customer_id where c.mobile = '+919811100095';
select is(pg_temp.jobs((select owner from s), 'move_job_stage', jsonb_build_object('job_id', (select id from h),
            'stage_id', (select id from public.workspace_stages where workspace_id = :ws_lab and tag = 'on_hold'),
            'reason_text', 'Waiting for the lab')),
  'ok', 'putting it on hold is never blocked');
-- The person who starts it is on the order: since DL-5948 nobody else gets as far as this rule.
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role)
select jb.tenant_id, jb.id, :a_owner, 'assigned' from public.jobs jb where jb.id = (select id from h);
select is(pg_temp.jobs((select owner from s), 'move_job_stage', jsonb_build_object('job_id', (select id from h),
            'stage_id', (select id from public.workspace_stages where workspace_id = :ws_lab and tag = 'in_progress'))),
  'upload_needed', 'leaving On hold for a stage at or past the needed one still needs the photo');

select * from finish();
rollback;
