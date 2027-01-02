-- Orders on hold (DL-5948). An order on hold keeps its place: it goes back to the stage it was held at,
-- and every rule of the way forward and back counts from there, wherever the company put its On hold
-- stage. Putting an order on hold is never a step back, and sending it out from the phone or a route
-- batch takes it off hold.
begin;
\ir _fixtures.psql

select no_plan();

\set ws '''d1a00000-0000-4000-8000-000000000002'''

create function pg_temp.try_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'service_role', true);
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
create function pg_temp.stage(p_name text) returns uuid
language sql as $$ select id from public.workspace_stages where workspace_id = 'd1a00000-0000-4000-8000-000000000002' and (name = p_name or tag = p_name) order by (name = p_name) desc, sort_order limit 1 $$;
create function pg_temp.at(p_job uuid) returns text
language sql as $$ select s.name from public.jobs j join public.workspace_stages s on s.id = j.stage_id where j.id = p_job $$;
-- One transaction has one now(): each move gets its own minute, as in real life.
create function pg_temp.tick(p_job uuid) returns void
language plpgsql as $$
begin
  alter table public.job_stage_history disable trigger user;
  update public.job_stage_history set created_at = created_at - interval '1 minute' where job_id = p_job;
  alter table public.job_stage_history enable trigger user;
end;
$$;
create function pg_temp.move(p_user uuid, p_job uuid, p_stage text) returns text
language plpgsql as $$
begin
  perform pg_temp.tick(p_job);
  return pg_temp.try_as(p_user, format('select public.move_job_stage(%L, %L, %L)', p_job, pg_temp.stage(p_stage),
                                       case when p_stage in ('Waiting', 'Second hold') then 'Customer asked to wait' end));
end;
$$;
create function pg_temp.new_order(p_mobile text) returns uuid
language plpgsql as $$
declare v uuid;
begin
  if pg_temp.try_as('d1c00000-0000-4000-8000-000000000003', format('select public.create_first_entry(%L::jsonb)',
       jsonb_build_object('branch_id', 'd1b00000-0000-4000-8000-000000000001',
         'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000002'), 'mobile', p_mobile,
         'customer_name', 'Test Person', 'order_source', 'phone', 'needs_text', 'Test request',
         'new_address', jsonb_build_object('address_text', '5 Test Road', 'pin_code', '682020')))) <> 'ok' then
    raise exception 'the order was not made';
  end if;
  select j.id into v from public.jobs j join public.customers c on c.id = j.customer_id where c.mobile = '+91' || p_mobile;
  return v;
end;
$$;
create function pg_temp.team(p_job uuid) returns text
language sql as $$
  select pg_temp.try_as('d1c00000-0000-4000-8000-000000000003', format('select public.set_job_dispatch(%L, %L::jsonb)', p_job,
    jsonb_build_object('assigned_staff_id', 'd1c00000-0000-4000-8000-000000000006', 'transport_option_id',
      (select id from public.transport_options where tenant_id = 'd1000000-0000-4000-8000-000000000000' and not needs_driver and not is_external order by sort_order limit 1))))
$$;
-- The branch manager adds the photo and approves.
create function pg_temp.approve(p_job uuid) returns text
language plpgsql as $$
declare v_path text := (select j.tenant_id || '/customers/' || j.customer_id || '/jobs/' || j.id || '/check.jpg' from public.jobs j where j.id = p_job);
begin
  if pg_temp.try_as('d1c00000-0000-4000-8000-000000000002', format('select public.add_job_attachment(%L, %L, %L, %L, %L, %s)',
       p_job, 'verification_photo', v_path, 'check.jpg', 'image/jpeg', 1000)) <> 'ok' then
    raise exception 'the photo was not added';
  end if;
  insert into storage.objects (bucket_id, name, metadata) values ('attachments', v_path, '{"size": 1000}');
  return pg_temp.try_as('d1c00000-0000-4000-8000-000000000002', format('select public.decide_verification(%L, true)', p_job));
end;
$$;
-- The dispatch button of the phone and of a route batch.
create function pg_temp.send_out(p_job uuid) returns text
language plpgsql as $$
declare v_session uuid; v_hint text; v_state text;
  v_transport uuid := (select id from public.transport_options where tenant_id = 'd1000000-0000-4000-8000-000000000000' and not needs_driver and not is_external order by sort_order limit 1);
begin
  perform pg_temp.tick(p_job);
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000003');
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    perform public.field_action(v_session, '198.51.100.61'::inet, 'dispatch', jsonb_build_object('job_id', p_job, 'move', true,
      'dispatch', jsonb_build_object('assigned_staff_id', 'd1c00000-0000-4000-8000-000000000006', 'transport_option_id', v_transport)));
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return coalesce(nullif(v_hint, ''), v_state);
  end;
  perform set_config('role', 'none', true);
  return 'ok';
end;
$$;

-- The company put its On hold stage behind Started, where a new stage lands by itself.
insert into public.workspace_stages (tenant_id, workspace_id, name, tag, sort_order) values (:tenant_a, :ws, 'Waiting', 'on_hold', 40);

-- ---------------------------------------------------------------- held at Ready
select pg_temp.new_order('9811200001') as j \gset
select is(pg_temp.move(:a_reception, :'j', 'Ready'), 'ok', 'an order is made ready');
select is(pg_temp.move(:a_reception, :'j', 'Waiting'), 'ok', 'and put on hold');
select is(pg_temp.move(:a_manager, :'j', 'in_progress'), 'assigned_only', 'nobody marks an order started that nobody went out with');
select is(pg_temp.move(:a_reception, :'j', 'dispatched'), 'dispatch_incomplete', 'it does not leave without a person');
select is(pg_temp.move(:a_reception, :'j', 'Ready'), 'ok', 'whoever may move orders brings it back to where it was');
select is(pg_temp.at(:'j'), 'Ready', 'and there it stands');
select is(pg_temp.move(:a_reception, :'j', 'Waiting'), 'ok', 'it is held again');
select is(pg_temp.move(:a_reception, :'j', 'New'), 'not_allowed', 'one step further back is still for the branch manager');
select is(pg_temp.move(:a_verifier, :'j', 'Ready'), 'not_allowed', 'and a person who may not move orders does not take it off hold');
select is(pg_temp.move(:b_owner, :'j', 'Ready'), 'not_found', 'nor does another company');
select is(pg_temp.move(:a_manager, :'j', 'New'), 'ok', 'the branch manager moves it one stage back from where it was held');
select is(pg_temp.move(:a_reception, :'j', 'Waiting'), 'ok', 'a new order is held');
select is(pg_temp.move(:a_reception, :'j', 'New'), 'ok', 'and is new again');
select is(pg_temp.move(:a_reception, :'j', 'Waiting'), 'ok', 'held once more');
select pg_temp.team(:'j');
select is(pg_temp.move(:a_reception, :'j', 'dispatched'), 'ok', 'from On hold it may also go on, under the rules of the way');
select ok((select dispatched_at is not null and dispatched_by = :a_reception::uuid from public.jobs where id = :'j'), 'with its own time and person');

-- ---------------------------------------------------------------- held on the road
select is(pg_temp.move(:a_field1, :'j', 'Waiting'), 'ok', 'the person on the road puts it on hold');
select is(pg_temp.move(:a_field1, :'j', 'dispatched'), 'ok', 'and goes on without the right to dispatch: it was sent already');
select is(pg_temp.move(:a_field1, :'j', 'in_progress'), 'ok', 'it is started');
select is(pg_temp.move(:a_field1, :'j', 'Waiting'), 'ok', 'held at the door');
select is(pg_temp.move(:a_reception, :'j', 'in_progress'), 'ok', 'the customer calls, and the front desk lets it go on: it was started already');
select is(pg_temp.move(:a_field1, :'j', 'Waiting'), 'ok', 'held again');
select is(pg_temp.move(:a_field1, :'j', 'dispatched'), 'not_allowed', 'a step back stays with the branch manager');
select is(pg_temp.move(:a_manager, :'j', 'Ready'), 'back_one_step', 'and is one step only');
select is(pg_temp.move(:a_manager, :'j', 'dispatched'), 'ok', 'counted from where it was held');
select is(pg_temp.move(:a_manager, :'j', 'Waiting'), 'ok', 'held after the step back');
select is(pg_temp.move(:a_manager, :'j', 'Ready'), 'ok', 'and brought in');
select ok((select dispatched_at is null and dispatched_by is null from public.jobs where id = :'j'), 'which clears the time it was sent out');

-- ---------------------------------------------------------------- more than one On hold stage, a cancellation refused
insert into public.workspace_stages (tenant_id, workspace_id, name, tag, sort_order) values (:tenant_a, :ws, 'Second hold', 'on_hold', 45);
select is(pg_temp.move(:a_reception, :'j', 'Waiting'), 'ok', 'held');
select is(pg_temp.move(:a_reception, :'j', 'Second hold'), 'ok', 'moved to the other On hold stage');
select is(pg_temp.move(:a_reception, :'j', 'Ready'), 'ok', 'it still knows where it was');

-- ---------------------------------------------------------------- the stage it was held at is no longer used
select is(pg_temp.move(:a_reception, :'j', 'Waiting'), 'ok', 'held at Ready');
update public.workspace_stages set is_hidden = true where id = pg_temp.stage('Ready');
select is(pg_temp.move(:a_reception, :'j', 'Ready'), 'stage_invalid', 'a hidden stage takes no orders');
select is(pg_temp.move(:a_reception, :'j', 'New'), 'ok', 'then the last stage before it that is used');
update public.workspace_stages set is_hidden = false where id = pg_temp.stage('Ready');

-- ---------------------------------------------------------------- On hold early in the list is no step back
update public.workspace_stages set sort_order = 15 where id = pg_temp.stage('Waiting');
select pg_temp.new_order('9811200002') as k \gset
select pg_temp.team(:'k');
select is(pg_temp.move(:a_reception, :'k', 'Ready'), 'ok', 'ready');
select is(pg_temp.move(:a_reception, :'k', 'dispatched'), 'ok', 'sent out');
select is(pg_temp.move(:a_field1, :'k', 'Waiting'), 'ok', 'the person on the road holds it, wherever On hold stands in the list');
select is(pg_temp.move(:a_field1, :'k', 'dispatched'), 'ok', 'and goes on');
select is(pg_temp.move(:a_manager, :'k', 'Ready'), 'ok', 'back');
select is(pg_temp.move(:a_manager, :'k', 'New'), 'ok', 'an On hold stage between two others is no step on the way back');
update public.workspace_stages set sort_order = 40 where id = pg_temp.stage('Waiting');

-- ---------------------------------------------------------------- Verification is not passed by way of On hold
insert into public.workspace_stages (tenant_id, workspace_id, name, tag, sort_order) values (:tenant_a, :ws, 'Checking', 'verification', 5);
select pg_temp.new_order('9811200003') as v \gset
select pg_temp.team(:'v');
select is(pg_temp.move(:a_reception, :'v', 'Waiting'), 'ok', 'an order that waits for verification can be held');
select is(pg_temp.move(:a_reception, :'v', 'Ready'), 'verification_required', 'and does not pass Verification that way');
select is(pg_temp.move(:a_reception, :'v', 'Checking'), 'ok', 'it goes to Verification');
select is(pg_temp.move(:a_reception, :'v', 'Waiting'), 'ok', 'held while it is checked');
select is(pg_temp.move(:a_manager, :'v', 'Ready'), 'verification_not_approved', 'it still needs the approval');
select is(pg_temp.move(:a_reception, :'v', 'Ready'), 'not_allowed', 'by a person who may give it');
select is(pg_temp.move(:a_reception, :'v', 'Checking'), 'ok', 'back to Verification, where it was');
select is(pg_temp.approve(:'v'), 'ok', 'approved');

-- ---------------------------------------------------------------- sent out from the phone or a route batch
select pg_temp.new_order('9811200004') as p \gset
select is(pg_temp.move(:a_reception, :'p', 'Checking'), 'ok', 'an order goes to Verification');
select is(pg_temp.approve(:'p'), 'ok', 'is approved');
select is(pg_temp.move(:a_manager, :'p', 'Ready'), 'ok', 'and ready');
select is(pg_temp.move(:a_reception, :'p', 'Waiting'), 'ok', 'then held');
select is(pg_temp.send_out(:'p'), 'ok', 'Dispatch is pressed on the phone');
select is(pg_temp.at(:'p'), 'Dispatched', 'and the order is sent out');
select is(pg_temp.move(:a_field1, :'p', 'in_progress'), 'ok', 'started');
select is(pg_temp.move(:a_field1, :'p', 'Waiting'), 'ok', 'held');
select is(pg_temp.send_out(:'p'), 'ok', 'Dispatch is pressed again, with the same person');
select is(pg_temp.at(:'p'), (select name from public.workspace_stages where id = pg_temp.stage('in_progress')), 'and the order goes on from where it was');
select is((select app.trip_order_state(j) from public.jobs j where j.id = :'p'), 'out', 'an order on the road counts as out');
select is(pg_temp.move(:a_field1, :'p', 'Waiting'), 'ok', 'held');
select is((select app.trip_order_state(j) from public.jobs j where j.id = :'p'), 'stays', 'a held one stays, also where On hold is the last stage');

-- ---------------------------------------------------------------- the phone offers the way on, wherever On hold stands
create function pg_temp.may_start(p_job uuid) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000006');
  perform set_config('role', 'authenticated', true);
  v := public.field_job(p_job) -> 'can' ->> 'start';
  perform set_config('role', 'none', true);
  return v;
end;
$$;
select is(pg_temp.may_start(:'p'), 'true', 'an order held at the door can be started again on the phone');
select is(pg_temp.move(:a_field1, :'p', 'in_progress'), 'ok', 'and it is');
select is(pg_temp.may_start(:'p'), 'false', 'then there is nothing to start');
select is(pg_temp.move(:a_field1, :'p', 'Waiting'), 'ok', 'held');
select is(pg_temp.may_start(:'v'), 'false', 'an order that waits for verification is not started');
select is(pg_temp.move(:a_reception, :'v', 'Waiting'), 'ok', 'held at Verification');
select is(pg_temp.may_start(:'v'), 'false', 'nor when it is held there');

create function pg_temp.may_complete(p_job uuid) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000006');
  perform set_config('role', 'authenticated', true);
  v := public.field_job(p_job) -> 'can' ->> 'complete';
  perform set_config('role', 'none', true);
  return v;
end;
$$;
select is(pg_temp.may_complete(:'v'), 'false', 'and is not completed on the phone either');

-- ---------------------------------------------------------------- what others ask of the stage counts from there too
-- The crew of an order that left (R1, DL-075): while it is held, it still has somebody of the company on it.
create function pg_temp.outside_driver(p_job uuid) returns text
language sql as $$
  select pg_temp.try_as('d1c00000-0000-4000-8000-000000000003', format('select public.set_job_dispatch(%L, %L::jsonb)', p_job,
    jsonb_build_object('external_driver_id', 'd1f10000-0000-4000-8000-000000000001', 'transport_option_id',
      (select id from public.transport_options where tenant_id = 'd1000000-0000-4000-8000-000000000000' and is_external limit 1))))
$$;
update public.workspace_stages set is_hidden = true where id = pg_temp.stage('Checking');
update public.workspaces set completion_rule = 'assigned_only' where id = :ws;
select pg_temp.new_order('9811200005') as r \gset
select pg_temp.team(:'r');
select is(pg_temp.move(:a_reception, :'r', 'Ready'), 'ok', 'an order is ready');
select is(pg_temp.move(:a_reception, :'r', 'Waiting'), 'ok', 'and held');
select is(pg_temp.outside_driver(:'r'), 'ok', 'it did not leave yet: an outside driver may take it, also where On hold stands late in the list');
select pg_temp.team(:'r');
select is(pg_temp.move(:a_reception, :'r', 'dispatched'), 'ok', 'it is sent out');
update public.workspace_stages set sort_order = 15 where id = pg_temp.stage('Waiting');
select is(pg_temp.outside_driver(:'r'), 'field_person_required', 'on the road it stays with a person of the company');
select is(pg_temp.move(:a_reception, :'r', 'Waiting'), 'ok', 'it is held');
select is(pg_temp.outside_driver(:'r'), 'field_person_required', 'which changes nothing about that, also where On hold stands early');
update public.workspaces set completion_rule = 'company' where id = :ws;

-- A rule that the company switches on later asks nothing of an order that only goes back to where it stood.
create function pg_temp.rules(p_on boolean) returns void
language plpgsql as $$
begin
  update public.workspaces set payment_collect_stage_id = case when p_on then pg_temp.stage('Ready') end where id = 'd1a00000-0000-4000-8000-000000000002';
  update public.workspace_upload_rules set is_on = p_on, is_mandatory = p_on, required_before_stage_id = pg_temp.stage('Ready')
  where workspace_id = 'd1a00000-0000-4000-8000-000000000002';
end;
$$;
select pg_temp.rules(true);
select is(pg_temp.move(:a_field1, :'r', 'dispatched'), 'ok', 'no payment and no photo is asked for the way back');
select is(pg_temp.move(:a_manager, :'r', 'Waiting'), 'ok', 'held');
select is(pg_temp.move(:a_manager, :'r', 'Ready'), 'ok', 'nor for a step back from there');
select is(pg_temp.move(:a_manager, :'r', 'Waiting'), 'ok', 'held at Ready');
select isnt(pg_temp.move(:a_manager, :'r', 'dispatched'), 'ok', 'for the way on they are');
select pg_temp.rules(false);

-- The last photo that a stage needs stays while the order is held there.
insert into public.attachments (tenant_id, customer_id, job_id, purpose, storage_path, file_name, mime_type, size_bytes, created_by)
select tenant_id, customer_id, id, 'order_upload', tenant_id || '/customers/' || customer_id || '/jobs/' || id || '/slip.jpg', 'slip.jpg', 'image/jpeg', 1000, :a_owner from public.jobs where id = :'r';
insert into storage.objects (bucket_id, name, metadata) select 'attachments', storage_path, '{"size": 1000}' from public.attachments where job_id = :'r' and purpose = 'order_upload';
select pg_temp.team(:'r');
select is(pg_temp.move(:a_reception, :'r', 'dispatched'), 'ok', 'it goes out again, with a photo');
select is(pg_temp.move(:a_reception, :'r', 'Waiting'), 'ok', 'and is held');
update public.workspace_upload_rules set is_on = true, is_mandatory = true, required_before_stage_id = pg_temp.stage('dispatched') where workspace_id = :ws;
create function pg_temp.take_photo_away(p_job uuid) returns text
language sql as $$
  select pg_temp.try_as('d1c00000-0000-4000-8000-000000000001', format('select app.remove_order_upload(%L, %L)',
    (select id from public.attachments where job_id = p_job and purpose = 'order_upload'), 'Wrong photo'))
$$;
grant execute on function app.remove_order_upload(uuid, text) to service_role;
select is(pg_temp.take_photo_away(:'r'), 'upload_last_needed', 'the photo that Dispatched needs is not taken away while the order is held there');
select pg_temp.login_as(:a_reception);
set local role authenticated;
select is(public.order_uploads(:'r') ->> 'is_locked', 'true', 'and the order page shows it as kept');
reset role;
select pg_temp.rules(false);
insert into public.photo_checklist_items (id, tenant_id, workspace_id, label, stage_id, is_active)
values ('99130000-0000-4000-8000-000000000001', :tenant_a, :ws, 'The bag', pg_temp.stage('dispatched'), true);
insert into public.attachments (id, tenant_id, customer_id, job_id, purpose, checklist_item_id, storage_path, file_name, mime_type, size_bytes, created_by)
select '99130000-0000-4000-8000-000000000002', tenant_id, customer_id, id, 'checklist_photo', '99130000-0000-4000-8000-000000000001',
       tenant_id || '/customers/' || customer_id || '/jobs/' || id || '/bag.jpg', 'bag.jpg', 'image/jpeg', 1000, :a_owner from public.jobs where id = :'r';
insert into storage.objects (bucket_id, name, metadata) select 'attachments', storage_path, '{"size": 1000}' from public.attachments where id = '99130000-0000-4000-8000-000000000002';
grant execute on function app.field_extras_checklist_photo_remove(jsonb) to service_role;
select is(pg_temp.try_as(:a_owner, $$select app.field_extras_checklist_photo_remove('{"attachment_id": "99130000-0000-4000-8000-000000000002", "reason": "Wrong photo"}')$$),
  'checklist_last_needed', 'nor the last photo of the checklist');
-- And the checklist asks nothing for the way back: this item was switched on while the order was held.
insert into public.photo_checklist_items (tenant_id, workspace_id, label, stage_id, is_active, created_at) values (:tenant_a, :ws, 'The door', pg_temp.stage('dispatched'), true, now() - interval '1 day');
select is(pg_temp.move(:a_reception, :'r', 'dispatched'), 'ok', 'a photo that the checklist asks for since then is not asked for the way back');
update public.photo_checklist_items set is_active = false where workspace_id = :ws;
select is(pg_temp.move(:a_reception, :'r', 'Waiting'), 'ok', 'it is held once more');

-- The nightly close does not step over Verification by way of On hold.
update public.workspace_stages set is_hidden = false where id = pg_temp.stage('Checking');
update public.workspace_stages set sort_order = 40 where id = pg_temp.stage('Waiting');
select pg_temp.new_order('9811200006') as n \gset
select is(pg_temp.move(:a_reception, :'n', 'Waiting'), 'ok', 'a new order is held');
select is((select app.auto_close_blocker(j) from public.jobs j where j.id = :'n'), 'verification_required', 'the nightly close leaves it: it was not verified');
-- A photo that a stage asks for since the order was held is asked for: it never was at that stage.
select ok((select app.checklist_applies(j.tenant_id, j.id, now() + interval '1 minute', 10) from public.jobs j where j.id = :'n'),
  'standing On hold is not having passed the stages before it');

-- ---------------------------------------------------------------- held at a stage that is hidden since then: what the stage gave goes too
select is(pg_temp.move(:a_reception, :'n', 'Checking'), 'ok', 'the order goes to Verification');
select is(pg_temp.approve(:'n'), 'ok', 'is approved');
select is(pg_temp.move(:a_reception, :'n', 'Waiting'), 'ok', 'and held');
update public.workspace_stages set is_hidden = true where id = pg_temp.stage('Checking');
select is(pg_temp.move(:a_reception, :'n', 'New'), 'ok', 'Verification is hidden: the order is new again');
select is((select verification_decision from public.jobs where id = :'n'), null, 'without the approval, for the day that Verification comes back');
select pg_temp.team(:'n');
select is(pg_temp.move(:a_reception, :'n', 'dispatched'), 'ok', 'sent out');
select is(pg_temp.move(:a_reception, :'n', 'Waiting'), 'ok', 'held on the road');
update public.workspace_stages set is_hidden = true where id = pg_temp.stage('dispatched');
select is(pg_temp.move(:a_reception, :'n', 'Ready'), 'ok', 'Dispatched is hidden: the order is ready again');
select is((select dispatched_at from public.jobs where id = :'n'), null, 'and no longer counts as sent out');
update public.workspace_stages set is_hidden = false where id = pg_temp.stage('dispatched');

-- ---------------------------------------------------------------- two stages with one number in the list
insert into public.workspace_stages (tenant_id, workspace_id, name, tag, sort_order)
select tenant_id, workspace_id, 'Packed', 'ready', sort_order from public.workspace_stages where id = pg_temp.stage('Ready');
select is(pg_temp.move(:a_reception, :'n', 'Waiting'), 'ok', 'held at Ready');
select is((select app.job_held_from(j) from public.jobs j where j.id = :'n'), pg_temp.stage('Ready'), 'it goes back to Ready, not to the other stage with the same number');
select is(pg_temp.move(:a_reception, :'n', 'Packed'), 'ok', 'it goes to Packed');
select is(pg_temp.move(:a_reception, :'n', 'Waiting'), 'ok', 'and is held');
select is((select app.job_held_from(j) from public.jobs j where j.id = :'n'), pg_temp.stage('Packed'), 'then to Packed');
select is(pg_temp.move(:a_reception, :'n', 'Packed'), 'ok', 'and it does');

-- ---------------------------------------------------------------- two people at the same moment
-- The hold began first but had to wait for the dispatch: its row carries the earlier time.
select is(pg_temp.move(:a_reception, :'n', 'dispatched'), 'ok', 'sent out');
select is(pg_temp.move(:a_reception, :'n', 'Waiting'), 'ok', 'and held');
alter table public.job_stage_history disable trigger user;
update public.job_stage_history set created_at = created_at - interval '90 seconds' where job_id = :'n' and to_stage_id = pg_temp.stage('Waiting')
  and created_at = (select max(created_at) from public.job_stage_history where job_id = :'n');
alter table public.job_stage_history enable trigger user;
select is((select app.job_held_from(j) from public.jobs j where j.id = :'n'), pg_temp.stage('dispatched'), 'the order was held on the road');

-- ---------------------------------------------------------------- the order page knows the way back
select pg_temp.login_as(:a_reception);
set local role authenticated;
select is(public.job_sheet(:'p') ->> 'held_from_stage_id', pg_temp.stage('in_progress')::text, 'the order page is told where the order was held');
select is(public.job_sheet(:'k') ->> 'held_from_stage_id', null, 'and nothing for an order that is not on hold');
reset role;

select * from finish();
rollback;
