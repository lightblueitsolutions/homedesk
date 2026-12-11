-- Jobs: fixes from the independent review of PR 9 (22 Nov 2026, head 785d075).
--   B1  the workspace home stays fast with 20,000 jobs (lists worked out once per query)
--   B2  "Only the assigned field person" never leaves a job that nobody can complete
--   S1  the 13 job change functions are reachable only through the server door
--   S2  duplicate guard: same mobile, same workspace, open job from the last 24 hours
--   S3  files on a completed job follow the edit window (BM 7 days, Owner any time)
--   S4  the recycle bin list shows only items of branches the person can see
--   plus the cheap notes N3 (back from Dispatched), N7 (number pending on a trip), N8 (address).
begin;
\ir _fixtures.psql

select no_plan();

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set ws_iv '''d1a00000-0000-4000-8000-000000000003'''
\set ext_driver '''d1f10000-0000-4000-8000-000000000001'''

-- Calls jobs_action as the server does: 'ok', or the rule key (HINT), else the error code.
create function pg_temp.door(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  begin
    perform public.jobs_action(v_session, '198.51.100.77'::inet, p_action, p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
  end;
  return 'ok';
end;
$$;

-- The error detail the door gave (the duplicate guard lists the open jobs there).
create function pg_temp.door_detail(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_detail text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform public.jobs_action(v_session, '198.51.100.77'::inet, p_action, p_args);
  return null;
exception when others then
  get stacked diagnostics v_detail = pg_exception_detail;
  return v_detail;
end;
$$;

-- A direct call as a signed-in user (not through the server): 'ok' or the error code.
create function pg_temp.direct_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return v_state;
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

-- Fastest of three runs, in milliseconds, as a signed-in user.
create function pg_temp.ms_as(p_user uuid, p_sql text) returns numeric
language plpgsql as $$
declare t0 timestamptz; v_best numeric := 1e9; i integer;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  for i in 1..3 loop
    t0 := clock_timestamp();
    execute p_sql;
    v_best := least(v_best, extract(epoch from clock_timestamp() - t0) * 1000);
  end loop;
  perform set_config('role', 'none', true);
  return round(v_best, 1);
end;
$$;

create function pg_temp.entry(p_ws uuid, p_mobile text, p_extra jsonb default '{}') returns jsonb
language sql as $$
  select jsonb_build_object('entry',
    jsonb_build_object('branch_id', 'd1b00000-0000-4000-8000-000000000001', 'workspace_ids', jsonb_build_array(p_ws),
                       'mobile', p_mobile, 'customer_name', 'Review Person', 'order_source', 'phone',
                       'needs_text', 'Review request',
                       'new_address', jsonb_build_object('address_text', '9 Review Road', 'pin_code', '682020'))
    || p_extra)
$$;

create function pg_temp.job_of(p_ws uuid, p_mobile text) returns uuid
language sql as $$
  select j.id from public.jobs j join public.customers c on c.id = j.customer_id
  where j.workspace_id = p_ws and c.mobile = app.normalise_phone(p_mobile, '+91') order by j.created_at desc, j.job_number desc limit 1
$$;
create function pg_temp.stage(p_ws uuid, p_tag text) returns uuid
language sql as $$ select id from public.workspace_stages where workspace_id = p_ws and tag = p_tag $$;
create function pg_temp.move(p_job uuid, p_tag text) returns jsonb
language sql as $$
  select jsonb_build_object('job_id', p_job,
    'stage_id', (select s.id from public.workspace_stages s join public.jobs j on j.workspace_id = s.workspace_id
                 where j.id = p_job and s.tag = p_tag))
$$;

-- ======================================================================== S1: server door only
create temp table wrapped (sig text);
insert into wrapped values
  ('public.create_first_entry(jsonb)'), ('public.create_quick_entry(uuid, uuid, text, boolean, text, text)'),
  ('public.confirm_pending_lead(uuid)'), ('public.move_job_stage(uuid, uuid, text)'),
  ('public.decide_verification(uuid, boolean, text, text)'), ('public.cancel_job(uuid, text, text)'),
  ('public.decide_cancellation(uuid, boolean, text)'), ('public.set_job_dispatch(uuid, jsonb)'),
  ('public.update_job_request(uuid, jsonb)'), ('public.set_job_mobile(uuid, text)'),
  ('public.set_job_custom_value(uuid, uuid, jsonb, text)'),
  ('public.add_job_attachment(uuid, text, text, text, text, integer)'), ('public.restore_recycle_bin_item(uuid)');
grant select on wrapped to authenticated;

select is((select count(*) from wrapped where to_regprocedure(sig) is not null), 13::bigint,
  'the 13 job change functions exist with these signatures');
select is((select string_agg(sig, ', ') from wrapped
           where to_regprocedure(sig) is not null and has_function_privilege('authenticated', sig, 'execute')), null,
  'signed-in users cannot call any job change function directly (only through the server door)');
select is((select string_agg(sig, ', ') from wrapped
           where to_regprocedure(sig) is not null and has_function_privilege('anon', sig, 'execute')), null,
  'nor can visitors who are not signed in');
select is((select string_agg(sig, ', ') from wrapped
           where to_regprocedure(sig) is not null and not has_function_privilege('service_role', sig, 'execute')), null,
  'the server keeps every one');
select is(pg_temp.direct_as(:a_reception, format('select public.create_first_entry(%L::jsonb)',
  (pg_temp.entry(:ws_ls, '9811100301') -> 'entry')::text)), '42501',
  'a receptionist''s direct call to make an entry is refused');
select is(pg_temp.direct_as(:a_owner, format('select public.cancel_job(%L, %L)',
  (select id from public.jobs where job_number = 'LS-000001'), 'duplicate')), '42501',
  'even the Owner''s direct call is refused');
select ok(has_function_privilege('authenticated', 'public.workspace_board(uuid, uuid)', 'execute')
          and has_function_privilege('authenticated', 'public.job_sheet(uuid)', 'execute'),
  'the screen reads stay with the signed-in person');

-- ======================================================================== S2: duplicate guard
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9811100302')), 'ok',
  'a first request for a mobile');
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9811100302')), 'duplicate_open_job',
  'the same mobile again in the same workspace warns: an open job from the last 24 hours');
select is(pg_temp.door_detail(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9811100302'))::jsonb
            -> 0 ->> 'job_number',
          (select job_number from public.jobs where id = pg_temp.job_of(:ws_ls, '9811100302')),
  'the warning names the open job, so the screen can link to it');
select is((select count(*) from public.jobs j join public.customers c on c.id = j.customer_id where c.mobile = '+919811100302'),
  1::bigint, 'nothing is saved until staff continue');
select is(pg_temp.door(:a_reception, 'create_first_entry',
  pg_temp.entry(:ws_ls, '9811100302', '{"duplicate_reason": "   "}')), 'duplicate_open_job',
  'continuing needs a real reason');
select is(pg_temp.door(:a_reception, 'create_first_entry',
  pg_temp.entry(:ws_ls, '9811100302', '{"duplicate_reason": "Second sample for another family member"}')), 'ok',
  'staff may continue with a reason');
select is((select h.reason || ': ' || h.reason_text from public.job_stage_history h
           where h.job_id = pg_temp.job_of(:ws_ls, '9811100302') and h.event = 'entered'),
  'duplicate_continued: Second sample for another family member', 'the reason is kept in the job''s history');
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_iv, '9811100302')), 'ok',
  'another workspace is not a duplicate');
select is(pg_temp.door(:a_reception, 'create_quick_entry', jsonb_build_object(
  'button_id', 'd1f20000-0000-4000-8000-000000000001', 'branch_id', :a_branch_parent, 'mobile', '9811100001')),
  'duplicate_open_job', 'Quick Entry warns too (PD-000001 is open for this mobile)');
select is(pg_temp.door(:a_reception, 'create_quick_entry', jsonb_build_object(
  'button_id', 'd1f20000-0000-4000-8000-000000000001', 'branch_id', :a_branch_parent, 'mobile', '9811100001',
  'duplicate_reason', 'Customer asked for a second delivery')), 'ok', 'and continues with a reason');
-- Older than 24 hours, or closed: no warning.
-- (Row triggers keep created_at as it was; switch them off for this one back-dating.)
set local session_replication_role = replica;
update public.jobs set created_at = now() - interval '25 hours'
where customer_id = (select id from public.customers where mobile = '+919811100302') and workspace_id = :ws_iv;
set local session_replication_role = origin;
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_iv, '9811100302')), 'ok',
  'an open job older than 24 hours does not warn');
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_pd, '9811100303')), 'ok', 'a pending lead');
select is(pg_temp.door(:a_reception, 'cancel_job', jsonb_build_object('job_id', pg_temp.job_of(:ws_pd, '9811100303'),
  'reason', 'customer_cancelled')), 'ok', 'cancelled');
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_pd, '9811100303')), 'ok',
  'a cancelled job does not warn');
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, null,
  '{"is_number_pending": true, "customer_name": "Walk-in", "is_at_customer_home": false, "new_address": null}')), 'ok',
  'number pending has no mobile to compare');

-- ======================================================================== B2: completion with nobody assigned
update public.tenant_settings set is_completion_assigned_only = true where tenant_id = :tenant_a;

-- An external driver: the dispatch needs no staff, so nobody is assigned.
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9811100311')), 'ok', 'a lab entry');
select is(pg_temp.door(:a_manager, 'set_job_dispatch', jsonb_build_object('job_id', pg_temp.job_of(:ws_ls, '9811100311'),
  'dispatch', jsonb_build_object('transport_option_id',
     (select id from public.transport_options where tenant_id = :tenant_a and is_external), 'external_driver_id', :ext_driver))),
  'ok', 'dispatched with an external driver');
select is(pg_temp.door(:a_manager, 'move_job_stage', pg_temp.move(pg_temp.job_of(:ws_ls, '9811100311'), 'dispatched')), 'ok',
  'moved to Dispatched');
select is(pg_temp.door(:a_field1, 'move_job_stage', pg_temp.move(pg_temp.job_of(:ws_ls, '9811100311'), 'completed')),
  'not_found', 'field staff who are not on it still cannot complete it');
select pg_temp.money_settle(:a_manager, pg_temp.job_of(:ws_ls, '9811100311'));
select is(pg_temp.door(:a_owner, 'move_job_stage', pg_temp.move(pg_temp.job_of(:ws_ls, '9811100311'), 'completed')), 'ok',
  'with nobody assigned, the Owner completes it (DL-075)');

select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9811100312')), 'ok', 'another lab entry');
select is(pg_temp.door(:a_manager, 'set_job_dispatch', jsonb_build_object('job_id', pg_temp.job_of(:ws_ls, '9811100312'),
  'dispatch', jsonb_build_object('transport_option_id',
     (select id from public.transport_options where tenant_id = :tenant_a and is_external), 'external_driver_id', :ext_driver))),
  'ok', 'dispatched with an external driver');
select pg_temp.money_settle(:a_manager, pg_temp.job_of(:ws_ls, '9811100312'));
select is(pg_temp.door(:a_manager, 'move_job_stage', pg_temp.move(pg_temp.job_of(:ws_ls, '9811100312'), 'completed')), 'ok',
  'and the branch manager can too');

-- A service at the branch, never dispatched.
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9811100313',
  '{"is_at_customer_home": false, "new_address": null}')), 'ok', 'a service at the branch');
select is(pg_temp.door(:a_verifier, 'move_job_stage', pg_temp.move(pg_temp.job_of(:ws_ls, '9811100313'), 'completed')),
  'not_allowed', 'someone without the full Move stage right still cannot complete it');
select pg_temp.money_settle(:a_manager, pg_temp.job_of(:ws_ls, '9811100313'));
select is(pg_temp.door(:a_owner, 'move_job_stage', pg_temp.move(pg_temp.job_of(:ws_ls, '9811100313'), 'completed')), 'ok',
  'the Owner completes a branch service that was never dispatched');

-- When someone IS assigned, the switch still means only that person.
select is(pg_temp.door(:a_owner, 'move_job_stage', pg_temp.move((select id from public.jobs where job_number = 'LS-000001'), 'completed')),
  'assigned_only', 'with a field person assigned, the Owner still cannot complete it');
-- With the switch on, the assigned person also takes the final payment (money module).
select pg_temp.money_settle(:a_field2, (select id from public.jobs where job_number = 'LS-000001'));
select is(pg_temp.door(:a_field2, 'move_job_stage', pg_temp.move((select id from public.jobs where job_number = 'LS-000001'), 'completed')),
  'ok', 'the assigned field person can');
update public.tenant_settings set is_completion_assigned_only = false where tenant_id = :tenant_a;

-- ======================================================================== N3: back from Dispatched
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9811100321')), 'ok', 'a lab entry');
select is(pg_temp.door(:a_manager, 'set_job_dispatch', jsonb_build_object('job_id', pg_temp.job_of(:ws_ls, '9811100321'),
  'dispatch', jsonb_build_object('transport_option_id',
     (select id from public.transport_options where tenant_id = :tenant_a and is_external), 'external_driver_id', :ext_driver))),
  'ok', 'dispatch details');
select is(pg_temp.door(:a_manager, 'move_job_stage', pg_temp.move(pg_temp.job_of(:ws_ls, '9811100321'), 'dispatched')), 'ok',
  'dispatched');
select is(pg_temp.door(:a_manager, 'move_job_stage', pg_temp.move(pg_temp.job_of(:ws_ls, '9811100321'), 'ready')), 'ok',
  'moved back one step');
select is((select (dispatched_at is null and dispatched_by is null)::text from public.jobs where id = pg_temp.job_of(:ws_ls, '9811100321')),
  'true', 'moving back from Dispatched clears when and by whom it was dispatched');

-- ======================================================================== N7: number pending on a trip
select is(pg_temp.door(:a_reception, 'create_first_entry', jsonb_build_object('entry', jsonb_build_object(
  'branch_id', :a_branch_parent, 'workspace_ids', jsonb_build_array(:ws_ls, :ws_iv), 'is_number_pending', true,
  'customer_name', 'Trip Walk-in', 'order_source', 'walk_in', 'needs_text', 'Two services', 'is_at_customer_home', false))),
  'ok', 'a walk-in with number pending in two workspaces (one trip)');
select is(pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id',
  (select j.id from public.jobs j join public.customers c on c.id = j.customer_id
   where c.name = 'Trip Walk-in' and j.workspace_id = :ws_ls), 'mobile', '9811100331')), 'ok', 'the mobile is added on one job');
select is((select count(*) from public.jobs j join public.customers c on c.id = j.customer_id
           where c.name = 'Trip Walk-in' and j.is_number_pending), 0::bigint,
  'the other job of the same trip is no longer number pending');

-- ======================================================================== N8: delivery address
select is(pg_temp.door(:a_manager, 'update_job_request', jsonb_build_object('job_id',
  (select id from public.jobs where job_number = 'PD-000001'), 'patch', jsonb_build_object('address_id', null))),
  'address_required', 'a product delivery cannot lose its address');

-- ======================================================================== S3: files after Completed
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9811100341')), 'ok', 'a lab entry');
select is(pg_temp.door(:a_manager, 'set_job_dispatch', jsonb_build_object('job_id', pg_temp.job_of(:ws_ls, '9811100341'),
  'dispatch', jsonb_build_object('assigned_staff_id', :a_field2, 'transport_option_id',
     (select id from public.transport_options where tenant_id = :tenant_a and not is_external and not needs_driver
      order by sort_order limit 1)))), 'ok', 'assigned to the field person');
select pg_temp.money_settle(:a_manager, pg_temp.job_of(:ws_ls, '9811100341'));
select is(pg_temp.door(:a_field2, 'move_job_stage', pg_temp.move(pg_temp.job_of(:ws_ls, '9811100341'), 'completed')), 'ok',
  'completed by the assigned field person');

create function pg_temp.proof(p_job uuid, p_purpose text default 'proof_of_delivery') returns jsonb
language sql as $$
  select jsonb_build_object('job_id', p_job, 'purpose', p_purpose,
    'storage_path', j.tenant_id || '/customers/' || j.customer_id || '/jobs/' || j.id || '/' || gen_random_uuid() || '.jpg',
    'file_name', 'proof.jpg', 'mime_type', 'image/jpeg', 'size_bytes', 1000)
  from public.jobs j where j.id = p_job
$$;

select is(pg_temp.door(:a_field2, 'add_job_attachment', pg_temp.proof(pg_temp.job_of(:ws_ls, '9811100341'))), 'edit_closed',
  'after Completed, the field person can no longer add proof (only the BM within 7 days or the Owner)');
select is(pg_temp.door(:a_manager, 'add_job_attachment', pg_temp.proof(pg_temp.job_of(:ws_ls, '9811100341'))), 'ok',
  'the branch manager can, within 7 days');
update public.jobs set completed_at = now() - interval '40 days' where id = pg_temp.job_of(:ws_ls, '9811100341');
select is(pg_temp.door(:a_manager, 'add_job_attachment', pg_temp.proof(pg_temp.job_of(:ws_ls, '9811100341'))), 'edit_closed',
  'not 40 days later');
select is(pg_temp.door(:a_manager, 'add_job_attachment', pg_temp.proof(pg_temp.job_of(:ws_ls, '9811100341'), 'job_photo')),
  'edit_closed', 'the same for job photos');
select is(pg_temp.door(:a_verifier, 'add_job_attachment', pg_temp.proof(pg_temp.job_of(:ws_ls, '9811100341'), 'verification_photo')),
  'edit_closed', 'and verification photos');
select is(pg_temp.door(:a_owner, 'add_job_attachment', pg_temp.proof(pg_temp.job_of(:ws_ls, '9811100341'))), 'ok',
  'the Owner can, any time');

-- ======================================================================== S4: recycle bin by branch
-- A second, separate branch with its own job and a cleared value in the bin. The fixture's branch
-- manager manages the clinic and its child centre, not this one.
insert into public.branches (id, tenant_id, name, trade_name, type_label, address, pin_code, phone)
values ('d1b00000-0000-4000-8000-000000000077', :tenant_a, 'East Clinic', 'Demo Healthcare', 'Clinic', '1 East Road', '682030', '4840000077');
insert into public.jobs (id, tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on,
                         needs_text, stage_id, first_entry_by, created_by)
values ('d1e70000-0000-4000-8000-000000000001', :tenant_a, 'd1b00000-0000-4000-8000-000000000077', :ws_ls, 'LS-770001',
        'd1d00000-0000-4000-8000-000000000001', 'phone', current_date, 'East job', pg_temp.stage(:ws_ls, 'new'),
        :a_owner, :a_owner);
insert into public.recycle_bin (tenant_id, record_table, record_id, customer_id, job_id, deleted_at, deleted_by, delete_reason)
values (:tenant_a, 'job_custom_values', gen_random_uuid(), 'd1d00000-0000-4000-8000-000000000001',
        'd1e70000-0000-4000-8000-000000000001', now(), :a_owner, 'East: cleared'),
       (:tenant_a, 'job_custom_values', gen_random_uuid(), 'd1d00000-0000-4000-8000-000000000001',
        (select id from public.jobs where job_number = 'LS-000001'), now(), :a_owner, 'Central: cleared');

select is(pg_temp.value_as(:a_manager, $$select count(*)::text from public.recycle_bin where delete_reason = 'East: cleared'$$), '0',
  'a branch manager does not see deleted items of a branch they cannot see');
select is(pg_temp.value_as(:a_manager, $$select count(*)::text from public.recycle_bin where delete_reason = 'Central: cleared'$$), '1',
  'but sees those of their own branch');
select is(pg_temp.value_as(:a_owner, $$select count(*)::text from public.recycle_bin where delete_reason in ('East: cleared', 'Central: cleared')$$), '2',
  'the Owner sees both');
select is(pg_temp.value_as(:a_manager, $$select count(*)::text from public.recycle_bin where job_id is null$$),
          (select count(*)::text from public.recycle_bin where tenant_id = :tenant_a and job_id is null),
  'customer items (no job, no branch) stay visible to managers with the right');

-- ======================================================================== B1: speed at 20,000 jobs
-- 20,000 jobs over the three workspaces and two branches: 300 still open, the rest completed over
-- the last 200 days. Half were entered by the receptionist; the second field person was assigned
-- to 2,000 of them. Loaded directly (this is about reading speed, not the entry rules).
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on,
                         needs_text, stage_id, stage_changed_at, completed_at, completed_by, first_entry_by, created_by, created_at)
select :tenant_a,
       case when g % 5 = 0 and w.id = :ws_ls then :a_branch_child::uuid else :a_branch_parent::uuid end,
       w.id, w.job_number_prefix || '-' || lpad((800000 + g)::text, 6, '0'),
       'd1d00000-0000-4000-8000-000000000001', 'phone', current_date, 'Load test job',
       pg_temp.stage(w.id, case when g <= 300 then 'new' else 'completed' end),
       now() - make_interval(mins => g),
       case when g > 300 then now() - make_interval(mins => g * 14) end,
       case when g > 300 then :a_owner::uuid end,
       case when g % 2 = 0 then :a_reception::uuid else :a_owner::uuid end,
       case when g % 2 = 0 then :a_reception::uuid else :a_owner::uuid end,
       now() - make_interval(mins => g * 14 + 30)
from generate_series(1, 20000) g
join public.workspaces w on w.id = (array[:ws_pd, :ws_ls, :ws_iv]::uuid[])[1 + g % 3];
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
select :tenant_a, j.id, :a_field2, 'assigned', :a_manager
from public.jobs j where j.job_number ~ '-8[0-9]{5}$' and j.completed_at is not null
order by j.job_number limit 2000;
analyze public.jobs;
analyze public.job_assignments;
analyze public.customers;

create temp table speed (who text, what text, ms numeric);
insert into speed
select 'receptionist', 'board', pg_temp.ms_as(:a_reception, format('select public.workspace_board(%L, null)', :ws_pd))
union all select 'manager', 'board', pg_temp.ms_as(:a_manager, format('select public.workspace_board(%L, null)', :ws_ls))
union all select 'owner', 'board', pg_temp.ms_as(:a_owner, format('select public.workspace_board(%L, %L)', :ws_ls, :a_branch_child))
union all select 'field person (2,000 own jobs)', 'board', pg_temp.ms_as(:a_field2, format('select public.workspace_board(%L, null)', :ws_ls))
union all select 'field person (no jobs)', 'board', pg_temp.ms_as(:a_field1, format('select public.workspace_board(%L, null)', :ws_pd))
union all select 'receptionist', 'count every job', pg_temp.ms_as(:a_reception, 'select count(*) from public.jobs')
union all select 'field person (2,000 own jobs)', 'count every job', pg_temp.ms_as(:a_field2, 'select count(*) from public.jobs')
union all select 'receptionist', 'stage history of the open jobs',
  pg_temp.ms_as(:a_reception, 'select count(*) from public.job_stage_history h join public.jobs j on j.id = h.job_id where j.completed_at is null');

select diag(who || ', ' || what || ': ' || ms || ' ms') from speed order by who, what;
select is((select string_agg(who || ' ' || what || ' ' || ms || ' ms', '; ') from speed where ms >= 500), null,
  'with 20,000 jobs every one of these answers in under half a second');
select is(pg_temp.value_as(:a_field2, 'select count(*)::text from public.jobs'),
          (select count(*)::text from public.jobs j
           where j.driver_staff_id = :a_field2 or j.first_entry_by = :a_field2 or j.created_by = :a_field2
              or exists (select 1 from public.job_assignments a where a.job_id = j.id and a.staff_id = :a_field2 and a.removed_at is null)),
  'the field person still sees only their own jobs');
select is(pg_temp.value_as(:a_field1, $$select jsonb_array_length(public.workspace_board('d1a00000-0000-4000-8000-000000000001', null) -> 'jobs')::text$$),
  '0', 'and a field person with no jobs sees an empty board');
select is(pg_temp.value_as(:a_reception, $$select (public.workspace_board('d1a00000-0000-4000-8000-000000000002', null) ->> 'completed_today')$$),
          (select count(*)::text from public.jobs j join public.tenant_settings ts on ts.tenant_id = j.tenant_id
           where j.workspace_id = :ws_ls and j.completed_at is not null
             and (j.completed_at at time zone ts.time_zone)::date = (now() at time zone ts.time_zone)::date),
  'today''s completed count is unchanged by the faster query');

select * from finish();
rollback;
