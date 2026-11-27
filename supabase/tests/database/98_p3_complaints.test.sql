-- Phase 3 step 10: complaints, redo visits and escalation (Phase 3 section 10). Decisions DL-946 to
-- DL-955. Covers: the door (who may do what, repeated saves, two-company separation), the status
-- rules, notes and assigning, the escalation run (once each, the clock restarts on reopen), the
-- settings and the category list, redo visits (links, rules, the frozen link) and the two money rules
-- of a redo visit (no invoice needed, no incentive) with the Owner's switches, and the reads.
begin;
\ir _fixtures.psql

select plan(145);

create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;

-- Runs one door action as a person: 'ok', else the refusal key (HINT) or the SQLSTATE.
create function pg_temp.try(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform public.complaints_action(pg_temp.session_of(p_user), '198.51.100.60'::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
end;
$$;

-- The data a successful action returns.
create function pg_temp.do(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
begin
  return (public.complaints_action(pg_temp.session_of(p_user), '198.51.100.60'::inet, p_action, p_args)) -> 'data';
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

create function pg_temp.read_as(p_user uuid, p_sql text) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

create function pg_temp.k() returns text language sql as $$ select gen_random_uuid()::text $$;

create function pg_temp.stage(p_ws uuid, p_tag text) returns uuid
language sql as $$ select id from public.workspace_stages where workspace_id = p_ws and tag = p_tag $$;

-- Completed, as the jobs module records it.
create function pg_temp.done(p_job uuid) returns void
language sql as $$
  update public.jobs j set stage_id = pg_temp.stage(j.workspace_id, 'completed'), stage_changed_at = now(),
                           completed_at = now(), completed_by = 'd1c00000-0000-4000-8000-000000000002'
  where j.id = p_job
$$;

create function pg_temp.notices(p_event text, p_staff uuid, p_complaint uuid) returns bigint
language sql as $$
  select count(*) from public.notifications n
  where n.event_key = p_event and n.recipient_staff_id = p_staff and n.record_id = p_complaint
$$;

\set job_new '''d1e00000-0000-4000-8000-000000000002'''
\set cust_a '''d1d00000-0000-4000-8000-000000000001'''
\set cust_a2 '''d1d00000-0000-4000-8000-000000000002'''
\set cust_b '''e2d00000-0000-4000-8000-000000000001'''
\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''

create temp table cat as select id, label from public.choice_lists
  where tenant_id = :tenant_a and list_key = 'complaint_category';
create function pg_temp.cat(p_label text) returns uuid language sql as $$ select id from cat where label = p_label $$;
create function pg_temp.args(p jsonb) returns jsonb language sql as $$
  select jsonb_build_object('request_key', gen_random_uuid()) || p
$$;

-- ---------------------------------------------------------------- rights (8)
select ok(not has_function_privilege('authenticated', 'public.complaints_action(uuid, inet, text, jsonb)', 'execute'),
  'signed-in people cannot call the complaints door directly');
select ok(has_function_privilege('service_role', 'public.complaints_action(uuid, inet, text, jsonb)', 'execute'),
  'the server key can');
select ok(not has_function_privilege('authenticated', 'app.run_complaint_escalation(timestamptz)', 'execute'),
  'signed-in people cannot run the escalation');
select ok(not has_function_privilege('authenticated', 'app.complaints_create(jsonb)', 'execute'),
  'nor call a complaint action without the door');
select ok(exists (select 1 from cron.job where jobname = 'homedesk-complaint-escalation' and schedule = '*/5 * * * *'),
  'the escalation is scheduled every five minutes');
select ok('jobs.complaint_assigned' = any (app.push_events()) and 'jobs.complaint_escalated_bm' = any (app.push_events())
          and 'jobs.complaint_escalated_ow' = any (app.push_events()), 'complaint alerts also go out as a push');
select ok('jobs.delay_not_dispatched' = any (app.push_events()) and 'messaging.sms_credits_low' = any (app.push_events()),
  'the earlier push events are still there');
select is(pg_temp.err_as(:a_owner, format($$insert into public.complaints (tenant_id, branch_id, complaint_number, customer_id,
  category_id, description, assigned_staff_id) values (%L, %L, 'CP-999999', %L, %L, 'x', %L)$$,
  :tenant_a, :a_branch_parent, :cust_a, pg_temp.cat('Late'), :a_manager)), '42501', 'nobody writes a complaint directly, not even the Owner');

-- ---------------------------------------------------------------- making a complaint (22)
select pg_temp.done(:job_new);
create temp table c1 as
  select (pg_temp.do(:a_manager, 'create_complaint', pg_temp.args(jsonb_build_object(
    'job_id', :job_new, 'category_id', pg_temp.cat('Late'), 'priority', 'high', 'description', 'Delivered three hours late.')))) as r;
select is((select r ->> 'complaint_number' from c1), 'CP-000002', 'a branch manager makes a complaint from a job; numbers run per company');
select is((select c.status || ' ' || c.priority || ' ' || (c.assigned_staff_id = :a_manager)::text from public.complaints c
           where c.complaint_number = 'CP-000002'), 'open high true', 'it starts Open, with the priority given, assigned to the branch manager');
select is((select (c.customer_id = :cust_a and c.branch_id = :a_branch_parent and c.job_id = :job_new)::text from public.complaints c
           where c.complaint_number = 'CP-000002'), 'true', 'customer and branch come from the job');
select is((select count(*) from public.complaint_updates u join public.complaints c on c.id = u.complaint_id
           where c.complaint_number = 'CP-000002' and u.update_kind = 'status' and u.to_status = 'open' and u.created_by = :a_manager),
  1::bigint, 'the history starts with "made", by the person');
select is((select count(*) from public.activity_log where action = 'jobs.complaint.created' and actor_user_id = :a_manager
           and ip_address = '198.51.100.60'::inet), 1::bigint, 'the activity log has the complaint with the verified address');
select is(pg_temp.notices('jobs.complaint_assigned', :a_manager, (select id from public.complaints where complaint_number = 'CP-000002')),
  0::bigint, 'assigning to yourself sends no alert');

-- A repeated save (same key) makes nothing new.
create temp table k1 as select pg_temp.k() as k;
select pg_temp.do(:a_reception, 'create_complaint', jsonb_build_object('request_key', (select k from k1), 'customer_id', :cust_a2, 'branch_id', :a_branch_parent,
  'category_id', pg_temp.cat('Quality'), 'description', 'The medicine box was damaged.'));
select is((pg_temp.do(:a_reception, 'create_complaint', jsonb_build_object('request_key', (select k from k1), 'customer_id', :cust_a2, 'branch_id', :a_branch_parent,
  'category_id', pg_temp.cat('Quality'), 'description', 'The medicine box was damaged.'))) ->> 'repeated', 'true',
  'saving again with the same key repeats the first answer');
select is((select count(*) from public.complaints where customer_id = :cust_a2), 1::bigint, 'and makes no second complaint');
select is((select c.complaint_number || ' ' || c.priority || ' ' || (c.assigned_staff_id = :a_manager)::text from public.complaints c
           where c.customer_id = :cust_a2), 'CP-000003 normal true',
  'a receptionist makes one for a customer; priority defaults to Normal; it goes to the branch manager');
select is(pg_temp.notices('jobs.complaint_assigned', :a_manager, (select id from public.complaints where complaint_number = 'CP-000003')),
  1::bigint, 'the branch manager is told');
select is((select n.link_path from public.notifications n where n.event_key = 'jobs.complaint_assigned'
           and n.record_id = (select id from public.complaints where complaint_number = 'CP-000003')),
  '/complaints/' || (select id from public.complaints where complaint_number = 'CP-000003'), 'and the alert opens the complaint');

select is(pg_temp.try(:a_field1, 'create_complaint', pg_temp.args(jsonb_build_object('job_id', :job_new,
  'category_id', pg_temp.cat('Late'), 'description', 'x'))), 'not_allowed', 'field staff cannot make complaints');
select is(pg_temp.try(:a_cashier, 'create_complaint', pg_temp.args(jsonb_build_object('customer_id', :cust_a, 'branch_id', :a_branch_parent,
  'category_id', pg_temp.cat('Late'), 'description', 'x'))), 'not_allowed', 'nor a cashier');
select is(pg_temp.try(:b_owner, 'create_complaint', pg_temp.args(jsonb_build_object('job_id', :job_new,
  'category_id', pg_temp.cat('Late'), 'description', 'x'))), 'job_invalid', 'another company''s Owner cannot make one on this company''s job');
select is(pg_temp.try(:b_owner, 'create_complaint', pg_temp.args(jsonb_build_object('customer_id', :cust_a, 'branch_id', :b_branch,
  'category_id', pg_temp.cat('Late'), 'description', 'x'))), 'customer_required', 'nor name this company''s customer');
select is(pg_temp.try(:a_manager, 'create_complaint', pg_temp.args(jsonb_build_object('customer_id', :cust_b, 'branch_id', :a_branch_parent,
  'category_id', pg_temp.cat('Late'), 'description', 'x'))), 'customer_required', 'a company''s staff cannot name another company''s customer');
select is(pg_temp.try(:a_manager, 'create_complaint', pg_temp.args(jsonb_build_object('customer_id', :cust_a, 'branch_id', :a_branch_parent,
  'category_id', pg_temp.cat('Late')))), 'description_required', 'a complaint needs a description');
select is(pg_temp.try(:a_manager, 'create_complaint', pg_temp.args(jsonb_build_object('customer_id', :cust_a, 'branch_id', :a_branch_parent,
  'category_id', gen_random_uuid(), 'description', 'x'))), 'category_invalid', 'and one of the company''s categories');
select is(pg_temp.try(:a_manager, 'create_complaint', pg_temp.args(jsonb_build_object('customer_id', :cust_a, 'branch_id', :a_branch_parent,
  'category_id', pg_temp.cat('Late'), 'priority', 'urgent', 'description', 'x'))), 'priority_invalid', 'priority is Low, Normal or High');
select is(pg_temp.try(:a_manager, 'create_complaint', pg_temp.args(jsonb_build_object('customer_id', :cust_a2, 'job_id', :job_new,
  'category_id', pg_temp.cat('Late'), 'description', 'x'))), 'job_invalid', 'a job of another customer is refused');
select is(pg_temp.try(:a_manager, 'create_complaint', pg_temp.args(jsonb_build_object('customer_id', :cust_a, 'branch_id', :a_branch_parent,
  'category_id', pg_temp.cat('Late'), 'description', 'x', 'assigned_staff_id', :a_field1))), 'assignee_invalid',
  'it cannot be assigned to someone who does not manage complaints');
select is(pg_temp.try(:a_manager, 'create_complaint', pg_temp.args(jsonb_build_object('customer_id', :cust_a, 'branch_id', :a_branch_parent,
  'category_id', pg_temp.cat('Late'), 'description', 'x', 'rating_id', gen_random_uuid()))), 'rating_invalid', 'a rating must exist');
select is(pg_temp.try(:a_manager, 'create_complaint', jsonb_build_object('customer_id', :cust_a, 'branch_id', :a_branch_parent,
  'category_id', pg_temp.cat('Late'), 'description', 'x')), 'value_invalid', 'a save without a key is refused');
select is(pg_temp.try(:a_manager, 'frobnicate', '{}'), 'value_invalid', 'an unknown action is refused');

-- ---------------------------------------------------------------- reads (10)
select is((pg_temp.read_as(:a_manager, $$select public.complaints_list('{}')$$) -> 'items') -> 0 ->> 'complaint_number', 'CP-000002',
  'the list shows high priority first');
select is(jsonb_array_length(pg_temp.read_as(:a_manager, $$select public.complaints_list('{}')$$) -> 'items'), 3, 'the manager sees every open complaint of the branch');
select is(jsonb_array_length(pg_temp.read_as(:a_manager, $$select public.complaints_list('{"q":"CP-000003"}')$$) -> 'items'), 1, 'search finds a complaint by its number');
select is(jsonb_array_length(pg_temp.read_as(:a_manager, $$select public.complaints_list('{"view":"closed"}')$$) -> 'items'), 0, 'the closed list is empty');
select is((select count(*) from jsonb_array_elements(pg_temp.read_as(:b_owner, $$select public.complaints_list('{}')$$) -> 'items') i where i ->> 'complaint_number' <> 'CP-000001'), 0::bigint, 'another company sees none of them');
select is(pg_temp.read_as(:b_owner, format($$select public.complaint_detail(%L)$$, (select id from public.complaints where complaint_number = 'CP-000002'))),
  null::jsonb, 'nor opens one');
select is(pg_temp.read_as(:a_field1, $$select public.complaints_list('{}')$$) -> 'items', '[]'::jsonb, 'field staff see none unless given one');
select is((pg_temp.read_as(:a_manager, format($$select public.complaint_detail(%L)$$, (select id from public.complaints where complaint_number = 'CP-000002'))) -> 'complaint') ->> 'customer_name',
  'Anita Varghese', 'the detail names the customer');
select is(jsonb_array_length(pg_temp.read_as(:a_manager, format($$select public.complaint_detail(%L)$$, (select id from public.complaints where complaint_number = 'CP-000002'))) -> 'updates'),
  1, 'and has the history');
select is(jsonb_array_length(pg_temp.read_as(:a_manager, format($$select public.complaint_options(%L)$$, :a_branch_parent)) -> 'categories'),
  5, 'the form offers the five starting categories');

-- ---------------------------------------------------------------- moving a complaint (16)
create temp table cp1 as select id from public.complaints where complaint_number = 'CP-000002';
select is(pg_temp.try(:a_manager, 'set_status', pg_temp.args(jsonb_build_object('complaint_id', (select id from cp1), 'to_status', 'closed'))),
  'status_invalid', 'Open cannot jump to Closed');
select is(pg_temp.try(:a_manager, 'set_status', pg_temp.args(jsonb_build_object('complaint_id', (select id from cp1), 'to_status', 'in_progress'))),
  'ok', 'Open moves to In progress');
select is(pg_temp.try(:a_manager, 'set_status', pg_temp.args(jsonb_build_object('complaint_id', (select id from cp1), 'to_status', 'resolved'))),
  'resolution_required', 'Resolved needs the resolution note');
select is(pg_temp.try(:a_field1, 'set_status', pg_temp.args(jsonb_build_object('complaint_id', (select id from cp1), 'to_status', 'resolved', 'note', 'x'))),
  'not_found', 'someone who cannot see the complaint cannot move it');
select is(pg_temp.try(:b_owner, 'set_status', pg_temp.args(jsonb_build_object('complaint_id', (select id from cp1), 'to_status', 'resolved', 'note', 'x'))),
  'not_found', 'nor another company');
create temp table k2 as select pg_temp.k() as k;
select is(pg_temp.try(:a_manager, 'set_status', jsonb_build_object('request_key', (select k from k2), 'complaint_id', (select id from cp1),
  'to_status', 'resolved', 'note', 'Refunded the delivery fee and apologised.')), 'ok', 'Resolved with a note');
select is(pg_temp.try(:a_manager, 'set_status', jsonb_build_object('request_key', (select k from k2), 'complaint_id', (select id from cp1),
  'to_status', 'resolved', 'note', 'Refunded the delivery fee and apologised.')), 'ok', 'the same save again is accepted');
select is((select count(*) from public.complaint_updates where complaint_id = (select id from cp1) and to_status = 'resolved'), 1::bigint,
  'and recorded once');
select is((select c.status || ' ' || (c.resolved_at is not null)::text || ' ' || c.resolution_note from public.complaints c where c.id = (select id from cp1)),
  'resolved true Refunded the delivery fee and apologised.', 'the complaint holds the note and the time');
select is(pg_temp.try(:a_manager, 'set_status', pg_temp.args(jsonb_build_object('complaint_id', (select id from cp1), 'to_status', 'closed'))),
  'ok', 'Resolved moves to Closed');
select is(pg_temp.try(:a_manager, 'set_status', pg_temp.args(jsonb_build_object('complaint_id', (select id from cp1), 'to_status', 'in_progress'))),
  'status_invalid', 'a closed complaint cannot just go back to In progress');
select is(pg_temp.try(:a_manager, 'set_status', pg_temp.args(jsonb_build_object('complaint_id', (select id from cp1), 'to_status', 'reopened'))),
  'reason_required', 'reopening needs a reason');
select is(pg_temp.try(:a_manager, 'set_status', pg_temp.args(jsonb_build_object('complaint_id', (select id from cp1), 'to_status', 'reopened',
  'note', 'The customer says the problem is back.'))), 'ok', 'a closed complaint can be reopened');
select is((select c.status || ' ' || (c.resolved_at is null and c.closed_at is null)::text from public.complaints c where c.id = (select id from cp1)),
  'reopened true', 'reopening clears the resolved and closed times');
select is(pg_temp.err_as(:a_owner, format($$update public.complaints set status = 'closed' where id = %L$$, (select id from cp1))), '42501',
  'nobody changes a complaint directly');
select is(pg_temp.err_as(:a_owner, $$delete from public.complaint_updates$$), '42501', 'and nobody touches the history');

-- ---------------------------------------------------------------- notes and assigning (12)
select is(pg_temp.try(:a_manager, 'add_note', pg_temp.args(jsonb_build_object('complaint_id', (select id from cp1), 'note', 'Called the customer.'))),
  'ok', 'a note is added');
select is(pg_temp.try(:a_manager, 'add_note', pg_temp.args(jsonb_build_object('complaint_id', (select id from cp1)))), 'note_required', 'an empty note is refused');
select is(pg_temp.try(:b_owner, 'add_note', pg_temp.args(jsonb_build_object('complaint_id', (select id from cp1), 'note', 'x'))), 'not_found',
  'another company cannot add a note');
select is(pg_temp.try(:a_manager, 'assign', pg_temp.args(jsonb_build_object('complaint_id', (select id from cp1), 'staff_id', :a_owner))), 'ok',
  'the branch manager gives it to the Owner');
select is(pg_temp.notices('jobs.complaint_assigned', :a_owner, (select id from cp1)), 1::bigint, 'the Owner is told');
select is(pg_temp.try(:a_manager, 'assign', pg_temp.args(jsonb_build_object('complaint_id', (select id from cp1), 'staff_id', :a_owner))),
  'assignee_same', 'giving it to the same person is refused');
select is(pg_temp.try(:a_manager, 'assign', pg_temp.args(jsonb_build_object('complaint_id', (select id from cp1), 'staff_id', :a_field1))),
  'assignee_invalid', 'a field staff member cannot be given one');
select is(pg_temp.try(:a_manager, 'assign', pg_temp.args(jsonb_build_object('complaint_id', (select id from cp1), 'staff_id', :b_owner))),
  'assignee_invalid', 'nor another company''s Owner');
-- A person it is assigned to who has no complaint permission can read it but not change it.
update public.complaints set assigned_staff_id = :a_field1 where id = (select id from cp1);
select is(jsonb_array_length(pg_temp.read_as(:a_field1, $$select public.complaints_list('{"mine":true}')$$) -> 'items'), 1,
  'a person it is assigned to reads it');
select is(pg_temp.try(:a_field1, 'add_note', pg_temp.args(jsonb_build_object('complaint_id', (select id from cp1), 'note', 'x'))),
  'not_allowed', 'but without "Manage complaints" cannot change it');
update public.complaints set assigned_staff_id = :a_manager where id = (select id from cp1);
select is((select count(*) from public.complaint_updates where complaint_id = (select id from cp1) and update_kind in ('note', 'assigned')), 2::bigint,
  'notes and assignments are in the history');
select is((select string_agg(u.update_kind, ',' order by u.update_kind) from public.complaint_updates u where u.complaint_id = (select id from cp1)),
  'assigned,note,status,status,status,status,status', 'the whole history is complete');

-- ---------------------------------------------------------------- escalation (12)
-- CP-000003 (open, made now). Company defaults: 24 hours to the manager, 48 to the Owner.
create temp table cp2 as select id from public.complaints where complaint_number = 'CP-000003';
select is(app.run_complaint_escalation(now() + interval '23 hours'), 0, 'nothing escalates before the hours are up');
select ok(app.run_complaint_escalation(now() + interval '25 hours') >= 1, 'after 24 hours the branch manager is told');
select is(pg_temp.notices('jobs.complaint_escalated_bm', :a_manager, (select id from cp2)), 1::bigint, 'the branch manager has the alert');
select is(pg_temp.notices('jobs.complaint_escalated_ow', :a_owner, (select id from cp2)), 0::bigint, 'the Owner not yet');
select is((select params ->> 'hours' from public.notifications where event_key = 'jobs.complaint_escalated_bm' and record_id = (select id from cp2) limit 1),
  '24', 'the alert says the hours');
select app.run_complaint_escalation(now() + interval '26 hours');
select is(pg_temp.notices('jobs.complaint_escalated_bm', :a_manager, (select id from cp2)), 1::bigint, 'a second run does not tell the manager again');
select ok(app.run_complaint_escalation(now() + interval '49 hours') >= 1, 'after 48 hours the Owner is told');
select is(pg_temp.notices('jobs.complaint_escalated_ow', :a_owner, (select id from cp2)), 1::bigint, 'the Owner has the alert');
select is((select string_agg(u.note, ',' order by u.note) from public.complaint_updates u
           where u.complaint_id = (select id from cp2) and u.update_kind = 'escalated'), 'to_branch_manager,to_owner',
  'both steps are in the history');
select ok((select c.escalated_to_bm_at is not null and c.escalated_to_ow_at is not null from public.complaints c where c.id = (select id from cp2)),
  'and on the complaint');
-- A resolved complaint is never escalated; a reopened one starts its clock again.
select pg_temp.do(:a_manager, 'set_status', pg_temp.args(jsonb_build_object('complaint_id', (select id from cp2), 'to_status', 'resolved', 'note', 'Replaced the box.')));
select pg_temp.do(:a_manager, 'set_status', pg_temp.args(jsonb_build_object('complaint_id', (select id from cp2), 'to_status', 'reopened', 'note', 'Wrong box.')));
select is((select (c.escalated_to_bm_at is null and c.escalated_to_ow_at is null)::text from public.complaints c where c.id = (select id from cp2)),
  'true', 'a reopened complaint starts its escalation again');
select app.run_complaint_escalation(now() + interval '25 hours');
select is(pg_temp.notices('jobs.complaint_escalated_bm', :a_manager, (select id from cp2)), 2::bigint, 'and the manager is told again after 24 hours');

-- ---------------------------------------------------------------- settings and categories (18)
select is((select to_bm_hours || '/' || to_ow_hours || '/' || is_redo_incentive || '/' || is_redo_invoice_needed
           from public.escalation_settings where tenant_id = :tenant_a), '24/48/false/false', 'the company starts with 24 / 48 hours and both redo money switches Off');
create function pg_temp.settings(p_bm int, p_ow int, p_inc boolean, p_inv boolean, p_drv boolean default true) returns jsonb language sql as $$
  select jsonb_build_object('to_bm_hours', p_bm, 'to_ow_hours', p_ow, 'is_redo_incentive', p_inc, 'is_redo_invoice_needed', p_inv,
                            'is_redo_driver_pay', p_drv) $$;
select is(pg_temp.try(:a_reception, 'save_settings', pg_temp.settings(2, 5, false, false)), 'not_allowed', 'a receptionist cannot change the times');
select is(pg_temp.try(:a_manager, 'save_settings', pg_temp.settings(2, 5, false, false)), 'not_allowed', 'nor a branch manager');
select is(pg_temp.try(:b_owner, 'save_settings', pg_temp.settings(2, 5, false, false)), 'ok', 'another company''s Owner changes only their own');
select is((select to_bm_hours::text from public.escalation_settings where tenant_id = :tenant_a), '24', 'and this company''s times are untouched');
select is(pg_temp.try(:a_owner, 'save_settings', pg_temp.settings(30, 20, false, false)), 'hours_order', 'the Owner cannot be told before the manager');
select is(pg_temp.try(:a_owner, 'save_settings', pg_temp.settings(0, 20, false, false)), 'hours_invalid', 'hours start at 1');
select is(pg_temp.try(:a_owner, 'save_settings', pg_temp.settings(1, 721, false, false)), 'hours_invalid', 'and stop at 720');
select is(pg_temp.try(:a_owner, 'save_settings', pg_temp.settings(2, 5, false, false) || '{"is_redo_incentive": "yes"}'), 'value_invalid', 'a switch is on or off');
-- A person with "Manage settings" who is not the Owner changes the times but not the redo switches.
insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select :tenant_a, r.id, 'access.manage_settings', 'full' from public.roles r where r.tenant_id = :tenant_a and r.base_key = 'receptionist';
select is(pg_temp.try(:a_reception, 'save_settings', pg_temp.settings(12, 30, false, false)), 'ok', 'with "Manage settings" the times can be changed');
select is(pg_temp.try(:a_reception, 'save_settings', pg_temp.settings(12, 30, true, false)), 'owner_only', 'but not the redo switches');
select is(pg_temp.try(:a_reception, 'save_settings', pg_temp.settings(12, 30, false, false, false)), 'owner_only', 'nor the driver pay switch');
select is((select is_redo_driver_pay from public.escalation_settings where tenant_id = :tenant_a), true, 'which starts On: drivers are paid for redo trips as normal');
select is(pg_temp.try(:a_owner, 'save_settings', pg_temp.settings(2, 5, false, false)), 'ok', 'the Owner saves 2 and 5 hours');
select is((select count(*) from public.activity_log where action = 'jobs.escalation_settings.updated' and actor_user_id = :a_owner and new_values ->> 'to_bm_hours' = '2'),
  1::bigint, 'the change is in the activity log');
select app.run_complaint_escalation(now() + interval '3 hours');
select is(pg_temp.notices('jobs.complaint_escalated_bm', :a_manager, (select id from cp1)) >= 1, true, 'the new hours are used by the next run');
-- Categories
select is(pg_temp.try(:a_reception, 'save_category', jsonb_build_object('label', 'Packing')), 'ok', 'with "Manage settings" a category is added');
select is(pg_temp.try(:a_reception, 'save_category', jsonb_build_object('label', 'packing')), 'label_taken', 'two categories cannot share a name');
select is(pg_temp.try(:a_cashier, 'save_category', jsonb_build_object('label', 'Cashier made')), 'not_allowed', 'a cashier cannot add one');
select is(pg_temp.try(:a_owner, 'save_category', jsonb_build_object('id', pg_temp.cat('Other'), 'label', 'Anything else', 'is_active', true, 'sort_order', 9)), 'ok',
  'the Owner renames one');
create temp table keep as select id from public.choice_lists where tenant_id = :tenant_a and list_key = 'complaint_category' and label = 'Late';
select is((select count(*) from (select pg_temp.try(:a_owner, 'save_category', jsonb_build_object('id', c.id, 'label', c.label, 'is_active', false)) r
           from public.choice_lists c where c.tenant_id = :tenant_a and c.list_key = 'complaint_category' and c.id <> (select id from keep)) x where r = 'ok'),
  5::bigint, 'every other category can be switched off');
select is(pg_temp.try(:a_owner, 'save_category', jsonb_build_object('id', (select id from keep), 'label', 'Late', 'is_active', false)), 'last_category',
  'but not the last one');
select is(pg_temp.try(:a_manager, 'create_complaint', pg_temp.args(jsonb_build_object('customer_id', :cust_a, 'branch_id', :a_branch_parent,
  'category_id', pg_temp.cat('Quality'), 'description', 'x'))), 'category_invalid', 'a switched-off category cannot be chosen');

-- ---------------------------------------------------------------- redo visits (20)
create function pg_temp.redo(p_user uuid, p_job uuid, p_reason text) returns text
language sql as $$ select pg_temp.try(p_user, 'create_redo', jsonb_build_object('job_id', p_job, 'reason', p_reason)) $$;
select is(pg_temp.redo(:a_manager, 'd1e00000-0000-4000-8000-000000000001'::uuid, 'Please come again.'), 'redo_not_completed',
  'a redo visit needs a completed job');
select is(pg_temp.redo(:a_manager, :job_new::uuid, ''), 'reason_required', 'and a reason');
select is(pg_temp.redo(:a_field1, :job_new::uuid, 'Please come again.'), 'not_found', 'field staff cannot make one');
select is(pg_temp.redo(:a_cashier, :job_new::uuid, 'Please come again.'), 'not_allowed', 'nor a cashier');
select is(pg_temp.redo(:b_owner, :job_new::uuid, 'Please come again.'), 'not_found', 'nor another company');
select is(pg_temp.redo(:a_manager, :job_new::uuid, 'The test strip was wrong.'), 'ok', 'a branch manager makes a redo visit of a completed job');
create temp table rj as select * from public.jobs where redo_of_job_id = :job_new::uuid;
select is((select count(*) from rj), 1::bigint, 'one redo visit exists');
select is((select (r.order_source = 'redo' and r.redo_reason = 'The test strip was wrong.' and r.customer_id = :cust_a
                   and r.workspace_id = :ws_pd::uuid and r.branch_id = :a_branch_parent::uuid and not r.is_pending_lead
                   and r.completed_at is null and r.job_number ~ '^PD-[0-9]{6}$' and r.job_number <> 'PD-900002')::text from rj r),
  'true', 'same customer, workspace and branch; source Redo; its own number; open');
select is((select s.tag from rj r join public.workspace_stages s on s.id = r.stage_id), 'new', 'it starts in the New stage');
select is((select count(*) from public.job_stage_history h join rj r on r.id = h.job_id where h.event = 'entered' and h.reason = 'redo'), 1::bigint,
  'with its history');
select is(pg_temp.redo(:a_manager, :job_new::uuid, 'Again.'), 'redo_already_open', 'one open redo visit per job');
select is(pg_temp.err_as(:a_owner, format($$update public.jobs set redo_reason = 'changed' where id = %L$$, (select id from rj))), '42501',
  'the redo link and reason cannot change (users have no right on jobs)');
select throws_ok(format($$update public.jobs set redo_reason = 'changed' where id = %L$$, (select id from rj)), '42501', null,
  'even for the owner of the database: the link is frozen');
select throws_ok(format($$update public.jobs set order_source = 'phone' where id = %L$$, (select id from rj)), '23514', null,
  'a redo visit cannot stop being one');
select throws_ok(format($$update public.jobs set order_source = 'redo' where id = %L$$, :job_new), '23514', null,
  'and a normal job cannot become one');
select is((select (pg_temp.read_as(:a_manager, format($$select public.complaints_job_panel(%L)$$, :job_new)) -> 'redos' -> 0 ->> 'is_open')), 'true',
  'the job sheet panel lists the open redo visit');
select is((pg_temp.read_as(:a_manager, format($$select public.complaints_job_panel(%L)$$, (select id from rj))) -> 'redo_of') ->> 'job_number', 'PD-900002',
  'and the redo visit points back to its first job');
select is((pg_temp.read_as(:a_manager, format($$select public.complaints_job_panel(%L)$$, :job_new)) ->> 'can_redo'), 'true',
  'the manager may make redo visits of a completed job (the screen hides the button while one is open)');
select is((pg_temp.read_as(:a_field1, format($$select public.complaints_job_panel(%L)$$, :job_new)) ->> 'can_manage'), null, 'field staff get no complaint panel at all');

-- ---------------------------------------------------------------- the money rules of a redo visit (12)
select is(app.job_money_blockers((select id from rj)), '{}'::text[], 'a redo visit with nothing owed has no blockers: no invoice needed');
update public.escalation_settings set is_redo_invoice_needed = true where tenant_id = :tenant_a;
select is(app.job_money_blockers((select id from rj)), '{invoice_missing}'::text[], 'with the switch On a redo visit needs an invoice like any job');
update public.escalation_settings set is_redo_invoice_needed = false where tenant_id = :tenant_a;
-- A normal job in the same company still needs one.
select ok('invoice_missing' = any (app.job_money_blockers(:job_new::uuid)), 'a normal completed job without an invoice still shows invoice_missing');
-- Incentives
update public.staff_profiles set is_incentive_approval_needed = false where tenant_id = :tenant_a;
insert into public.incentive_rules (tenant_id, rule_name, workspace_ids, flat_amount, active_from, who_earns, is_all_roles)
values (:tenant_a, 'Redo test flat', array[:ws_pd]::uuid[], 10, current_date - 1, 'first_entry', true);
create temp table plain as select app.jobs_next_number(:tenant_a, :ws_pd) as n;
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, is_at_customer_home, order_source,
                         requested_on, needs_text, is_pending_lead, stage_id, first_entry_by, created_by)
select :tenant_a, :a_branch_parent, :ws_pd, (select n from plain), :cust_a, 'd1d10000-0000-4000-8000-000000000001', true, 'phone',
       current_date, 'Plain job for the incentive check', false, pg_temp.stage(:ws_pd, 'new'), :a_reception, :a_reception;
select pg_temp.done((select id from public.jobs where job_number = (select n from plain)));
select is((select count(*) from public.incentive_lines l join public.jobs j on j.id = l.job_id where j.job_number = (select n from plain) and l.status <> 'rejected'),
  1::bigint, 'a normal completed job earns its incentive line');
create temp table tier_rule as select jsonb_build_object('workspace_ids', jsonb_build_array(:ws_pd), 'who_earns', 'first_entry',
  'tier_measure', 'jobs_this_month', 'is_all_branches', true) as r;
create temp table measure as select 0::numeric as before_done, 0::numeric as off_after, 0::numeric as on_after;
update measure set before_done = app.incentive_measure((select r from tier_rule), :tenant_a, :a_manager, now() + interval '1 minute');
select pg_temp.done((select id from rj));
select is((select count(*) from public.incentive_lines l where l.job_id = (select id from rj) and l.status <> 'rejected'), 0::bigint,
  'a completed redo visit earns no incentive by default');
update measure set off_after = app.incentive_measure((select r from tier_rule), :tenant_a, :a_manager, now() + interval '1 minute');
select is((select off_after from measure), (select before_done from measure),
  'and with the switch Off it does not raise the tier count of the person who made it (review B2)');
update public.escalation_settings set is_redo_incentive = true where tenant_id = :tenant_a;
update measure set on_after = app.incentive_measure((select r from tier_rule), :tenant_a, :a_manager, now() + interval '1 minute');
select is((select on_after from measure), (select off_after from measure) + 1, 'with the switch On it counts like any job');
select app.incentive_recalc_job((select id from rj), 'Redo switch on');
select is((select count(*) from public.incentive_lines l where l.job_id = (select id from rj) and l.status <> 'rejected'), 1::bigint,
  'with the switch On the next calculation pays it like any job');
update public.escalation_settings set is_redo_incentive = false where tenant_id = :tenant_a;
select app.incentive_recalc_job((select id from rj), 'Redo switch off');
select is((select count(*) from public.incentive_lines l where l.job_id = (select id from rj) and l.status in ('approved', 'settled')), 1::bigint,
  'with it Off again a line already made stays: the switch never takes back what was earned (review B1)');
select is((select count(*) from public.incentive_lines l where l.job_id = (select id from rj)), 1::bigint,
  'and no correction line is written');
update public.incentive_lines set status = 'settled', settled_at = now(), settled_by = :a_owner where job_id = (select id from rj);
select app.incentive_recalc_job((select id from rj), 'Recalculated after settling');
select is((select coalesce(sum(l.amount), 0) from public.incentive_lines l where l.job_id = (select id from rj) and l.status <> 'rejected'), 10::numeric,
  'a settled (paid) line is untouched by a later recalculation');
select is(app.complaints_redo_without_incentive((select id from rj)), true, 'the company switch is Off again');
select is(pg_temp.redo(:a_manager, (select id from rj), 'Second redo of the redo.'), 'ok', 'a redo visit completed can itself be repeated, linking to it');
select is(app.incentive_job_calc(app.incentive_rule_json((select r from public.incentive_rules r where r.rule_name = 'Redo test flat')),
  (select id from public.jobs where redo_of_job_id = (select id from rj))) ->> 'reason', 'redo_visit', 'a redo visit with no line yet says why it earns none');

-- The incentive calculator's history counts redo visits as the real run does (review B2).
create temp table hist as select 0 as off_n, 0 as on_n;
update hist set off_n = (select h.jobs from app.incentive_calc_history((select r from public.incentive_rules r where r.rule_name = 'Redo test flat'), :a_manager, :ws_pd) h);
update public.escalation_settings set is_redo_incentive = true where tenant_id = :tenant_a;
update hist set on_n = (select h.jobs from app.incentive_calc_history((select r from public.incentive_rules r where r.rule_name = 'Redo test flat'), :a_manager, :ws_pd) h);
update public.escalation_settings set is_redo_incentive = false where tenant_id = :tenant_a;
select ok((select on_n from hist) > (select off_n from hist), 'the calculator''s recent jobs count a redo visit only when the company pays incentives on them');

-- ---------------------------------------------------------------- driver pay on redo trips (Ibrahim: the company chooses)
create or replace function app.driver_pay_make_line_core(p_job public.jobs) returns uuid
language sql as $f$ select 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'::uuid $f$;
select is(app.driver_pay_make_line((select j from public.jobs j where j.redo_of_job_id = (select id from rj))), 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'::uuid, 'by default a redo trip makes its driver pay line as normal');
update public.escalation_settings set is_redo_driver_pay = false where tenant_id = :tenant_a;
select is(app.driver_pay_make_line((select j from public.jobs j where j.redo_of_job_id = (select id from rj))), null::uuid, 'with "Pay drivers for redo trips" Off a redo visit makes none');
select is(app.driver_pay_make_line((select j from public.jobs j where j.id = :job_new::uuid)), 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'::uuid,
  'a normal job still makes its line with the switch Off');
update public.escalation_settings set is_redo_driver_pay = true where tenant_id = :tenant_a;

-- ---------------------------------------------------------------- review fixes
-- S1: a redo visit is a new job, so the person also needs the right to create jobs.
delete from public.role_permissions where tenant_id = :tenant_a and permission_key = 'jobs.create_first_entry'
  and role_id = (select r.id from public.roles r where r.tenant_id = :tenant_a and r.base_key = 'receptionist');
select is(pg_temp.redo(:a_reception, (select id from public.jobs where job_number = (select n from plain)), 'No right to create jobs.'), 'not_allowed',
  'a person with "Manage complaints" but not the right to create jobs cannot make a redo visit');
-- S3: a merged-away customer is followed to the one they were merged into.
update public.customers set status = 'merged', merged_into_customer_id = :cust_a where tenant_id = :tenant_a and id = :cust_a2;
create temp table cp8 as select (pg_temp.do(:a_manager, 'create_complaint', pg_temp.args(jsonb_build_object(
  'customer_id', :cust_a2, 'branch_id', :a_branch_parent, 'category_id', (select l.id from public.choice_lists l where l.tenant_id = :tenant_a and l.list_key = 'complaint_category' and l.is_active limit 1), 'description', 'For a merged customer.'))) ->> 'id')::uuid as id;
select is((select c.customer_id from public.complaints c where c.id = (select id from cp8)), :cust_a::uuid, 'a complaint for a merged-away customer goes to the customer they were merged into');
-- S5: a branch with no active manager tells the Owner at the manager step.
update public.branch_managers set is_active = false where tenant_id = :tenant_a;
create temp table cp9 as select (pg_temp.do(:a_owner, 'create_complaint', pg_temp.args(jsonb_build_object('customer_id', :cust_a, 'branch_id', :a_branch_parent,
  'category_id', (select l.id from public.choice_lists l where l.tenant_id = :tenant_a and l.list_key = 'complaint_category' and l.is_active limit 1), 'description', 'No manager at this branch.'))) ->> 'id')::uuid as id;
select app.run_complaint_escalation(now() + interval '25 hours');
select is(pg_temp.notices('jobs.complaint_escalated_bm', :a_owner, (select id from cp9)), 1::bigint,
  'a branch with no manager tells the Owner at the manager step');

select * from finish();
rollback;
