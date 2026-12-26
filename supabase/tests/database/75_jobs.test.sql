-- Jobs module (Phase 1 section 7; Ibrahim's flow DL-010 to DL-012): first entry, pending leads,
-- stage rules, verification, completion, cancellation with approval, the daily auto-cancel,
-- edits after Completed, Quick Entry, number pending, recycle bin and what each role sees.
-- The two-tenant read/insert/update/delete checks for the jobs tables run in 10_separation.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set ws_iv '''d1a00000-0000-4000-8000-000000000003'''
\set c1 '''d1d00000-0000-4000-8000-000000000001'''
\set c2 '''d1d00000-0000-4000-8000-000000000002'''
\set addr1 '''d1d10000-0000-4000-8000-000000000001'''
\set addr2 '''d1d10000-0000-4000-8000-000000000002'''
\set button '''d1f20000-0000-4000-8000-000000000001'''
\set rx_field '''d1f30000-0000-4000-8000-000000000001'''

-- Runs a statement as a user: 'ok', or the rule key the database gave (HINT), else the error code.
-- Only a HomeDesk rule key counts as a hint: Supabase's Postgres adds its own advice text to a
-- refused privilege, and that must still read as the error code (42501).
-- The job change functions are run the way the server door runs them (review S1): by the server
-- role, acting with the person's sign-in, so every rule still applies to that person. Everything
-- else (reads, direct table writes) runs as the signed-in user. Test 77 checks the door itself.
create function pg_temp.try_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', case when p_sql ~ '^select public\.(create_first_entry|create_quick_entry|confirm_pending_lead|move_job_stage|decide_verification|cancel_job|decide_cancellation|set_job_dispatch|update_job_request|set_job_mobile|set_job_custom_value|add_job_attachment|restore_recycle_bin_item)\('
                                  then 'service_role' else 'authenticated' end, true);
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

-- Runs a query as a user and returns its single value as text.
create function pg_temp.value_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', case when p_sql ~ '^select public\.(create_first_entry|create_quick_entry|confirm_pending_lead|move_job_stage|decide_verification|cancel_job|decide_cancellation|set_job_dispatch|update_job_request|set_job_mobile|set_job_custom_value|add_job_attachment|restore_recycle_bin_item)\('
                                  then 'service_role' else 'authenticated' end, true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

create function pg_temp.job(p_number text) returns uuid
language sql as $$ select id from public.jobs where job_number = p_number $$;
create function pg_temp.stage(p_ws uuid, p_tag text) returns uuid
language sql as $$ select id from public.workspace_stages where workspace_id = p_ws and tag = p_tag $$;
create function pg_temp.tag_of(p_number text) returns text
language sql as $$ select coalesce(s.tag, case when j.is_pending_lead then 'pending_lead' end)
                   from public.jobs j left join public.workspace_stages s on s.id = j.stage_id where j.job_number = p_number $$;
create function pg_temp.entry(p_ws uuid, p_mobile text, p_extra jsonb default '{}') returns text
language sql as $$
  select format('select public.create_first_entry(%L::jsonb)',
    (jsonb_build_object('branch_id', 'd1b00000-0000-4000-8000-000000000001', 'workspace_ids', jsonb_build_array(p_ws),
                        'mobile', p_mobile, 'customer_name', 'Test Person', 'order_source', 'phone',
                        'needs_text', 'Test request',
                        'new_address', jsonb_build_object('address_text', '5 Test Road', 'pin_code', '682020'))
     || p_extra)::text)
$$;
create function pg_temp.move(p_number text, p_tag text, p_reason text default null) returns text
language sql as $$
  select format('select public.move_job_stage(%L, %L, %L)', pg_temp.job(p_number),
                (select s.id from public.workspace_stages s join public.jobs j on j.workspace_id = s.workspace_id
                 where j.job_number = p_number and s.tag = p_tag), p_reason)
$$;

-- ---------------------------------------------------------------- first entry (fixture)
select is(pg_temp.tag_of('PD-000001'), 'pending_lead', 'with Pending leads on, a first entry waits as a pending lead');
select is(pg_temp.tag_of('LS-000001'), 'new', 'with Pending leads off, a first entry starts in New');
select is((select count(distinct trip_id) from public.jobs where job_number in ('PD-000001', 'LS-000001') and trip_id is not null),
  1::bigint, 'two workspaces in one first entry make two jobs on one trip');
select is((select string_agg(h.event, ',' order by j.job_number desc) from public.job_stage_history h join public.jobs j on j.id = h.job_id
           where j.job_number in ('PD-000001', 'LS-000001')), 'pending_entered,entered',
  'the first entry is written to the stage history');
select is((select first_entry_by from public.jobs where job_number = 'PD-000001'), :a_reception::uuid,
  'the person who saves is the first-entry person');
select ok((select last_job_at is not null from public.customers where id = :c1), 'the customer''s last job time is set');
select is((select count(*) from public.notifications n join public.jobs j on j.id = n.record_id
           where j.job_number = 'PD-000001' and n.event_key = 'jobs.pending_lead_waiting'
             and n.recipient_staff_id = :a_manager), 1::bigint,
  'the branch manager is notified that a pending lead is waiting');
select is((select count(*) from public.notifications n join public.jobs j on j.id = n.record_id
           where j.job_number = 'PD-000001' and n.recipient_staff_id = :a_reception), 0::bigint,
  'the person who entered it is not notified of their own entry');
select is((select count(*) from public.notifications n join public.jobs j on j.id = n.record_id
           where j.job_number = 'PD-000001' and n.recipient_staff_id = :a_field1), 0::bigint,
  'field staff (no queue) are not notified');

select is(pg_temp.try_as(:a_reception, pg_temp.entry(:ws_pd, '9811100055')), 'ok', 'a receptionist records a first entry');
select is((select count(*) from public.jobs where job_number = 'PD-000002'), 1::bigint, 'job numbers run on per workspace');
select is(pg_temp.try_as(:a_reception, pg_temp.entry(:ws_pd, '+91 98111 00055')), 'duplicate_open_job',
  'the same mobile written another way is found, and warns of the open job (duplicate guard, DL-076)');
select is(pg_temp.try_as(:a_reception, pg_temp.entry(:ws_pd, '+91 98111 00055', '{"duplicate_reason": "Second order"}')), 'ok',
  'continued with a reason');
select is((select count(*) from public.customers where tenant_id = :tenant_a and mobile = '+919811100055'), 1::bigint,
  'one customer per mobile: a second entry reuses the customer');
select is(pg_temp.try_as(:a_verifier, pg_temp.entry(:ws_pd, '9811100056')), 'not_allowed', 'a verifier cannot record first entries');
select is(pg_temp.try_as(:a_reception, pg_temp.entry(:ws_pd, '9811100056', '{"new_address": null}')), 'address_required',
  'product delivery needs an address');
select is(pg_temp.try_as(:a_reception, pg_temp.entry(:ws_ls, '9811100056', '{"new_address": null, "is_at_customer_home": false}')), 'ok',
  'a service at the branch needs no address');
select is(pg_temp.try_as(:a_reception, pg_temp.entry(:ws_pd, '9811100057',
  jsonb_build_object('requested_on', (current_date + 20)::text))), 'date_invalid', 'requests can be booked up to 14 days ahead only');
select is(pg_temp.try_as(:a_reception, pg_temp.entry(:ws_pd, '12345')), 'mobile_invalid', 'an Indian mobile has 10 digits');
select is(pg_temp.try_as(:a_reception, pg_temp.entry(:ws_pd, '9811100058', '{"needs_text": "  "}')), 'needs_required',
  'what is needed is required');
select is(pg_temp.try_as(:a_reception, pg_temp.entry(:ws_pd, '9811100058', '{"order_source": "quick_entry"}')), 'source_invalid',
  'Quick Entry is only for the Quick Entry buttons');
select is(pg_temp.try_as(:a_reception, format(
  'select public.create_first_entry(%L::jsonb)', jsonb_build_object(
    'branch_id', :b_branch::text, 'workspace_ids', jsonb_build_array('e2a00000-0000-4000-8000-000000000001'),
    'mobile', '9811100059', 'customer_name', 'X', 'needs_text', 'X', 'new_address', jsonb_build_object('address_text', 'x', 'pin_code', '682020')))),
  'branch_invalid', 'nobody can record an entry in another company''s branch');
select is(pg_temp.try_as(:a_reception, pg_temp.entry(:ws_pd, '9811100060', '{"is_deferred": true}')), 'defer_invalid',
  'deliver later needs a reason and a call-back date');
select is(pg_temp.try_as(:a_reception, pg_temp.entry(:ws_pd, '9811100060',
  jsonb_build_object('is_deferred', true, 'defer_reason', 'will_call_back', 'call_back_on', (current_date + 2)::text))), 'ok',
  'deliver later is saved with its call-back date');
select is((select is_deferred::text || ',' || is_pending_lead::text from public.jobs j join public.customers c on c.id = j.customer_id
           where c.mobile = '+919811100060'), 'true,false', 'a deferred entry is not a pending lead and is marked Deferred');

-- Field staff record requests from the field and may add the customer (T5 note: definer function).
select is(pg_temp.try_as(:a_field1, pg_temp.entry(:ws_ls, '9811100061', '{"order_source": "field_staff"}')), 'ok',
  'field staff record a first entry with a new customer');
select is(pg_temp.value_as(:a_field1, $$select count(*)::text from public.customers where mobile = '+919811100061'$$), '1',
  'field staff then see the customer of their own request');
select is(pg_temp.value_as(:a_field1, $$select count(*)::text from public.jobs$$), '1', 'field staff see only their own jobs');
select is(pg_temp.value_as(:a_field2, $$select count(*)::text from public.customers where id = 'd1d00000-0000-4000-8000-000000000001'$$), '1',
  'assigned staff see the customer of the job they are assigned to');
select is(pg_temp.value_as(:a_reception, $$select count(*)::text from public.jobs where job_number in ('PD-000001', 'LS-000001')$$), '2',
  'the front desk sees the queue of its branch');

-- ---------------------------------------------------------------- pending lead -> order
select is(pg_temp.try_as(:a_verifier, format('select public.confirm_pending_lead(%L)', pg_temp.job('PD-000001'))), 'not_allowed',
  'a verifier cannot confirm a pending lead');
select is(pg_temp.try_as(:a_cashier, format('select public.confirm_pending_lead(%L)', pg_temp.job('PD-000001'))), 'not_allowed',
  'a cashier (no "Move stage") cannot confirm a pending lead');
select is(pg_temp.try_as(:a_reception, pg_temp.move('PD-000001', 'ready')), 'pending_lead', 'a pending lead cannot skip confirmation');
select is(pg_temp.try_as(:a_reception, format('select public.confirm_pending_lead(%L)', pg_temp.job('PD-000001'))), 'ok',
  'the department confirms a pending lead');
select is(pg_temp.tag_of('PD-000001'), 'new', 'a confirmed lead becomes an order in the first stage');
select is((select event from public.job_stage_history h where h.job_id = pg_temp.job('PD-000001') order by created_at desc, event limit 1),
  'confirmed', 'confirmation is written to the stage history');

-- ---------------------------------------------------------------- stage rules
select is(pg_temp.try_as(:a_reception, pg_temp.move('PD-000001', 'ready')), 'ok', 'moving forward one stage');
select is(pg_temp.try_as(:a_reception, pg_temp.move('PD-000001', 'dispatched')), 'fields_missing',
  'a field required before a stage blocks the move');
select is(pg_temp.try_as(:a_reception, format('select public.set_job_custom_value(%L, %L, %L)', pg_temp.job('PD-000001'), :rx_field, 'true')),
  'ok', 'filling the required field');
select is(pg_temp.try_as(:a_reception, pg_temp.move('PD-000001', 'dispatched')), 'dispatch_incomplete',
  'Dispatched needs the staff and transport');
select is(pg_temp.try_as(:a_reception, format('select public.set_job_dispatch(%L, %L::jsonb)', pg_temp.job('PD-000001'),
  jsonb_build_object('assigned_staff_id', :a_field1::text, 'transport_option_id',
    (select id from public.transport_options where tenant_id = :tenant_a and not needs_driver and not is_external order by sort_order limit 1)))),
  'ok', 'a receptionist sets the dispatch details');
select pg_temp.with_bill(pg_temp.job('PD-000001'));
select is(pg_temp.try_as(:a_reception, pg_temp.move('PD-000001', 'dispatched')), 'ok', 'then the job is dispatched');
select is((select count(*) from public.notifications n where n.record_id = pg_temp.job('PD-000001')
           and n.event_key = 'jobs.job_assigned' and n.recipient_staff_id = :a_field1), 1::bigint,
  'the assigned staff member is notified');
select is(pg_temp.try_as(:a_reception, pg_temp.move('PD-000001', 'in_progress')), 'assigned_only',
  'only the assigned staff start the job');
select is(pg_temp.try_as(:a_reception, pg_temp.move('PD-000001', 'ready')), 'not_allowed',
  'a receptionist cannot move a job back');
select is(pg_temp.try_as(:a_cashier, pg_temp.move('LS-000001', 'ready')), 'not_allowed', 'a cashier cannot move stages');
select is(pg_temp.try_as(:a_manager, pg_temp.move('PD-000001', 'new')), 'back_one_step', 'back one stage at a time only');
select is(pg_temp.try_as(:a_manager, pg_temp.move('PD-000001', 'ready')), 'ok', 'the branch manager moves a job back one stage');
select is(pg_temp.try_as(:a_manager, pg_temp.move('PD-000001', 'dispatched')), 'ok', 'and forward again');
select is(pg_temp.try_as(:a_field1, pg_temp.move('PD-000001', 'in_progress')), 'ok', 'the assigned staff start the job');
select ok((select started_at is not null and stage_changed_at = now() from public.jobs where job_number = 'PD-000001'),
  'start time and last stage change time are kept');
select is(pg_temp.try_as(:a_field1, pg_temp.move('PD-000001', 'cancelled')), 'use_cancel', 'cancelling is a separate action');

-- On hold needs a reason (the Injection visit workspace gets an own On hold stage for this).
insert into public.workspace_stages (tenant_id, workspace_id, name, tag, sort_order)
values (:tenant_a, :ws_iv, 'Waiting', 'on_hold', 15);
select is(pg_temp.try_as(:a_reception, pg_temp.entry(:ws_iv, '9811100062')), 'ok', 'an Injection visit entry');
select is(pg_temp.try_as(:a_reception, pg_temp.move('IV-000001', 'on_hold')), 'reason_required', 'On hold needs a reason');
select is(pg_temp.try_as(:a_reception, pg_temp.move('IV-000001', 'on_hold', 'Customer travelling')), 'ok', 'with a reason it moves');
select is(pg_temp.try_as(:a_owner, format('update public.workspace_stages set is_hidden = true where id = %L',
  (select id from public.workspace_stages where workspace_id = :ws_iv and tag = 'on_hold'))), '23514',
  'a stage with jobs in it cannot be hidden');
select is(pg_temp.try_as(:a_owner, format('update public.workspaces set workspace_type = %L where id = %L', 'product_delivery', :ws_iv)),
  '23514', 'the workspace type cannot change once a job exists');

-- Workspace rename (DL-430): the name can change at any time, the job number prefix cannot once
-- a job exists, existing job numbers never change, and every rename is in the activity log.
select is(pg_temp.try_as(:a_owner, format('update public.workspaces set job_number_prefix = %L where id = %L', 'IX', :ws_iv)),
  '23514', 'the job number prefix cannot change once a job exists');
select is(pg_temp.try_as(:a_owner, format('update public.workspaces set display_name = %L where id = %L', 'Injection rounds', :ws_iv)),
  'ok', 'the Owner can rename a workspace that has jobs');
select is((select display_name from public.workspaces where id = :ws_iv), 'Injection rounds', 'the new name is saved');
select ok(exists (select 1 from public.jobs where workspace_id = :ws_iv and job_number = 'IV-000001'),
  'existing job numbers keep their prefix after a rename');
select ok(exists (select 1 from public.activity_log where tenant_id = :tenant_a and record_id = :ws_iv
                    and action = 'jobs.workspace.updated'
                    and new_values ->> 'display_name' = 'Injection rounds' and old_values ? 'display_name'),
  'the rename is in the activity log with the old and new name');
select is(pg_temp.try_as(:a_owner, format('update public.workspaces set display_name = %L where id = %L',
    upper((select display_name from public.workspaces where id = :ws_pd)), :ws_iv)),
  '23505', 'two workspaces of a company cannot share a name, in any case');
select is(pg_temp.try_as(:a_owner, format('update public.workspaces set display_name = %L where id = %L', ' x ', :ws_iv)),
  '23514', 'a name needs at least 2 characters');
select is(pg_temp.try_as(:a_field1, format('update public.workspaces set display_name = %L where id = %L', 'Field rename', :ws_iv)),
  'ok', 'a person without Manage settings runs the update ...');
select is(pg_temp.try_as(:b_owner, format('update public.workspaces set display_name = %L where id = %L', 'Other company', :ws_iv)),
  'ok', '... and so does the other company''s Owner ...');
select is((select display_name from public.workspaces where id = :ws_iv), 'Injection rounds',
  '... but neither changes the name (row level security)');
select is(pg_temp.try_as(:a_owner, format('update public.workspaces set display_name = (select display_name from public.workspaces where id = %L) where id = %L', :ws_iv, :ws_iv)),
  'ok', 'saving the same name again is fine');

-- ---------------------------------------------------------------- completion (DL-012)
-- Money for Completed (money module, Phase 1 section 7.6): PD-000001 gets "No invoice" and its
-- trip's balance is paid, so the tests below check the job rules only. 93_money tests the money part.
select pg_temp.money_settle(:a_manager, pg_temp.job('PD-000001'));
update public.tenant_settings set is_completion_assigned_only = true where tenant_id = :tenant_a;
select is(pg_temp.try_as(:a_manager, pg_temp.move('PD-000001', 'completed')), 'assigned_only',
  'with "only the assigned person" on, a manager cannot complete');
update public.tenant_settings set is_completion_assigned_only = false where tenant_id = :tenant_a;
select is(pg_temp.try_as(:a_verifier, pg_temp.move('PD-000001', 'completed')), 'not_allowed', 'a verifier cannot complete');
update public.workspaces set proof_of_delivery = 'photo_or_note' where id = :ws_pd;
select is(pg_temp.try_as(:a_field1, pg_temp.move('PD-000001', 'completed')), 'proof_needed', 'proof of delivery is required');
select is(pg_temp.try_as(:a_field1, format('select public.update_job_request(%L, %L::jsonb)', pg_temp.job('PD-000001'),
  '{"proof_note": "Handed to the customer"}')), 'ok', 'the assigned staff add a proof note');
select is(pg_temp.try_as(:a_field1, pg_temp.move('PD-000001', 'completed')), 'ok', 'the assigned staff complete the job');
select ok((select completed_at is not null and completed_by = :a_field1 from public.jobs where job_number = 'PD-000001'),
  'who completed it and when are kept');
select is(pg_temp.try_as(:a_manager, pg_temp.move('PD-000001', 'dispatched')), 'job_ended', 'a completed job does not move');

-- Edits after Completed (Phase 1 section 7.8).
select is(pg_temp.try_as(:a_reception, format('select public.update_job_request(%L, %L::jsonb)', pg_temp.job('PD-000001'),
  '{"needs_text": "Changed"}')), 'edit_closed', 'a receptionist cannot edit a completed job');
select is(pg_temp.try_as(:a_manager, format('select public.update_job_request(%L, %L::jsonb)', pg_temp.job('PD-000001'),
  '{"needs_text": "Changed by manager"}')), 'ok', 'a branch manager edits a completed job within 7 days');
update public.jobs set completed_at = now() - interval '7 days' + interval '1 hour' where job_number = 'PD-000001';
select is(pg_temp.try_as(:a_manager, format('select public.update_job_request(%L, %L::jsonb)', pg_temp.job('PD-000001'),
  '{"needs_text": "Day 7"}')), 'ok', 'on day 7 the manager can still edit');
update public.jobs set completed_at = now() - interval '8 days' where job_number = 'PD-000001';
select is(pg_temp.try_as(:a_manager, format('select public.update_job_request(%L, %L::jsonb)', pg_temp.job('PD-000001'),
  '{"needs_text": "Day 8"}')), 'edit_closed', 'on day 8 the manager cannot');
update public.jobs set completed_at = now() - interval '30 days' where job_number = 'PD-000001';
select is(pg_temp.try_as(:a_owner, format('select public.update_job_request(%L, %L::jsonb)', pg_temp.job('PD-000001'),
  '{"needs_text": "Owner on day 30"}')), 'ok', 'the Owner edits on day 30');

-- ---------------------------------------------------------------- trips
select ok((select closed_at is null from public.trips where id = (select trip_id from public.jobs where job_number = 'PD-000001')),
  'a trip stays open while one of its jobs is open');
select is(pg_temp.try_as(:a_reception, format('select public.cancel_job(%L, %L)', pg_temp.job('LS-000001'), 'customer_cancelled')),
  'ok', 'cancelling one job of a trip');
select ok((select closed_at is not null from public.trips where id = (select trip_id from public.jobs where job_number = 'PD-000001')),
  'the trip closes when every job is Completed or Cancelled');

-- ---------------------------------------------------------------- cancellation
select is(pg_temp.try_as(:a_reception, pg_temp.entry(:ws_ls, '9811100063', '{"new_address": null, "is_at_customer_home": false}')),
  'ok', 'another entry');
select is(pg_temp.try_as(:a_reception, format('select public.cancel_job(%L, %L)', pg_temp.job('LS-000003'), 'other')),
  'reason_required', '"Other" needs a written reason');
update public.tenant_settings set cancellation_control = 'needs_approval' where tenant_id = :tenant_a;
select is(pg_temp.value_as(:a_reception, format('select public.cancel_job(%L, %L)', pg_temp.job('LS-000003'), 'not_reachable')),
  'requested', 'with approval on, a receptionist''s cancel waits for approval');
select ok((select cancelled_at is null and cancel_requested_at is not null from public.jobs where job_number = 'LS-000003'),
  'the job is not cancelled yet');
select is(pg_temp.try_as(:a_reception, pg_temp.move('LS-000003', 'ready')), 'cancel_pending', 'it cannot move while waiting');
select ok((select count(*) > 0 from public.notifications where record_id = pg_temp.job('LS-000003') and event_key = 'jobs.cancel_requested'),
  'approvers are notified');
select is(pg_temp.try_as(:a_reception, format('select public.decide_cancellation(%L, true)', pg_temp.job('LS-000003'))),
  'not_allowed', 'a receptionist cannot approve');
select is(pg_temp.try_as(:a_manager, format('select public.decide_cancellation(%L, false, %L)', pg_temp.job('LS-000003'), 'Call again')),
  'ok', 'the manager rejects the cancel');
select is(pg_temp.tag_of('LS-000003'), 'new', 'a rejected cancel returns the job to where it was');
select is(pg_temp.value_as(:a_reception, format('select public.cancel_job(%L, %L)', pg_temp.job('LS-000003'), 'not_reachable')),
  'requested', 'asked again');
select is(pg_temp.try_as(:a_manager, format('select public.decide_cancellation(%L, true)', pg_temp.job('LS-000003'))), 'ok',
  'the manager approves');
select is(pg_temp.tag_of('LS-000003'), 'cancelled', 'an approved cancel moves the job to Cancelled');
select is(pg_temp.try_as(:a_reception, pg_temp.entry(:ws_pd, '9811100064')), 'ok', 'a new pending lead');
select is(pg_temp.value_as(:a_reception, format('select public.cancel_job(%L, %L)',
  (select id from public.jobs where is_pending_lead and created_at = now() order by job_number desc limit 1), 'duplicate')),
  'cancelled', 'a pending lead is cancelled straight away (it was never an order)');
update public.tenant_settings set cancellation_control = 'any_staff_with_reason' where tenant_id = :tenant_a;
select is(pg_temp.try_as(:a_field1, format('select public.cancel_job(%L, %L)', pg_temp.job('LS-000002'), 'duplicate')),
  'not_found', 'field staff cannot cancel a job that is not theirs');

-- ---------------------------------------------------------------- verification
update public.workspaces set is_verification_required = true where id = :ws_ls;
select is((select count(*) from public.workspace_stages where workspace_id = :ws_ls and tag = 'verification' and not is_hidden),
  1::bigint, 'switching Verification on adds the stage');
select is(pg_temp.try_as(:a_reception, pg_temp.entry(:ws_ls, '9811100065', '{"new_address": null, "is_at_customer_home": false}')),
  'ok', 'an entry in a workspace that needs verification');
select is(pg_temp.try_as(:a_reception, pg_temp.move('LS-000004', 'ready')), 'verification_required', 'Verification cannot be skipped');
select is(pg_temp.try_as(:a_reception, pg_temp.move('LS-000004', 'verification')), 'ok', 'into Verification');
select ok((select count(*) > 0 from public.notifications where record_id = pg_temp.job('LS-000004') and event_key = 'jobs.verification_needed'
           and recipient_staff_id = :a_verifier), 'the verifier is notified');
select is(pg_temp.try_as(:a_owner, format('update public.workspaces set is_verification_required = false where id = %L', :ws_ls)),
  '23514', 'Verification cannot be switched off while jobs wait in it');
select is(pg_temp.try_as(:a_reception, pg_temp.move('LS-000004', 'ready')), 'not_allowed',
  'a receptionist cannot move a job past Verification');
select is(pg_temp.try_as(:a_verifier, pg_temp.move('LS-000004', 'ready')), 'verification_not_approved',
  'the verifier must approve first');
select is(pg_temp.try_as(:a_verifier, format('select public.decide_verification(%L, true)', pg_temp.job('LS-000004'))),
  'photo_required', 'approval needs the verification photo');
select is(pg_temp.try_as(:a_verifier, format('select public.add_job_attachment(%L, %L, %L, %L, %L, %s)', pg_temp.job('LS-000004'),
  'verification_photo', 'd1000000-0000-4000-8000-000000000000/customers/' || (select customer_id from public.jobs where job_number = 'LS-000004')
  || '/jobs/' || pg_temp.job('LS-000004') || '/rx.jpg', 'rx.jpg', 'image/jpeg', 1000)), 'ok', 'the verifier adds the photo');
-- The picture itself follows the record (DL-6217: without it nothing is approved).
insert into storage.objects (bucket_id, name, metadata)
select 'attachments', a.storage_path, '{"size": 1000}' from public.attachments a where a.job_id = pg_temp.job('LS-000004') and a.file_name = 'rx.jpg';
select is(pg_temp.try_as(:a_verifier, format('select public.add_job_attachment(%L, %L, %L, %L, %L, %s)', pg_temp.job('LS-000004'),
  'job_photo', 'd1000000-0000-4000-8000-000000000000/customers/' || :c1 || '/elsewhere.jpg', 'x.jpg', 'image/jpeg', 1000)),
  'not_allowed', 'a verifier adds no other photos');
select is(pg_temp.try_as(:a_verifier, format('select public.decide_verification(%L, true)', pg_temp.job('LS-000004'))), 'ok',
  'the verifier approves');
select is(pg_temp.try_as(:a_verifier, pg_temp.move('LS-000004', 'ready')), 'ok', 'then the verifier moves it on');
select is(pg_temp.try_as(:a_reception, format(
  $q$insert into public.attachments (tenant_id, customer_id, job_id, purpose, storage_path, file_name, mime_type, size_bytes)
     values ('d1000000-0000-4000-8000-000000000000', %L, %L, 'job_photo', %L, 'y.jpg', 'image/jpeg', 10)$q$,
  :c1, pg_temp.job('LS-000004'), 'd1000000-0000-4000-8000-000000000000/customers/' || :c1 || '/y.jpg')), '42501',
  'job files cannot be added around the job sheet');
select is(pg_temp.try_as(:a_reception, pg_temp.entry(:ws_ls, '9811100066', '{"new_address": null, "is_at_customer_home": false}')), 'ok',
  'another entry for verification');
select is(pg_temp.try_as(:a_reception, pg_temp.move('LS-000005', 'verification')), 'ok', 'into Verification');
select is(pg_temp.try_as(:a_verifier, format('select public.decide_verification(%L, false)', pg_temp.job('LS-000005'))),
  'reason_required', 'rejecting needs a reason');
select is(pg_temp.try_as(:a_verifier, format('select public.decide_verification(%L, false, %L, %L)', pg_temp.job('LS-000005'),
  'Photo unreadable', 'back_to_new')), 'ok', 'reject and send back to New');
select is(pg_temp.tag_of('LS-000005'), 'new', 'the job is back in New');

-- ---------------------------------------------------------------- Quick Entry and number pending
select is(pg_temp.try_as(:a_reception, format('select public.create_quick_entry(%L, %L, %L, false, null)', :button, :a_branch_parent, '9811100002')),
  'ok', 'Quick Entry from a mobile number alone');
select is((select order_source || ',' || needs_text from public.jobs where customer_id = :c2 and quick_entry_button_id = :button),
  'quick_entry,Repeat of the last order.', 'Quick Entry uses the button''s workspace and note');
select is(pg_temp.try_as(:a_reception, format('select public.create_quick_entry(%L, %L, null, true, %L)', :button, :a_branch_parent, 'Walk-in')),
  'ok', 'Quick Entry with the number pending');
select is(pg_temp.try_as(:a_reception, format('select public.create_quick_entry(%L, %L, %L, false, null)', :button, :a_branch_child, '9811100002')),
  'button_invalid', 'a button works only in the branches it is shown in');
update public.quick_entry_button_branches set is_enabled = false where button_id = :button and branch_id = :a_branch_parent;
select is(pg_temp.try_as(:a_reception, format('select public.create_quick_entry(%L, %L, %L, false, null)', :button, :a_branch_parent, '9811100002')),
  'button_invalid', 'a button switched off for a branch does not work there');
update public.quick_entry_button_branches set is_enabled = true where button_id = :button and branch_id = :a_branch_parent;
select is(pg_temp.try_as(:a_reception, format('select public.confirm_pending_lead(%L)',
  (select id from public.jobs where is_number_pending)) ), 'ok', 'confirm the number-pending lead');
select ok((select 'mobile_pending' = any (app.job_completion_blockers(id)) from public.jobs where is_number_pending),
  'a number-pending job cannot be Completed');
select is(pg_temp.try_as(:a_reception, format('select public.set_job_mobile(%L, %L)', (select id from public.jobs where is_number_pending), '9811100002')),
  'ok', 'adding the mobile later');
select is((select count(*) from public.jobs where customer_id = :c2 and quick_entry_button_id = :button), 2::bigint,
  'a mobile that already exists moves the job to that customer');

-- ---------------------------------------------------------------- daily auto-cancel (DL-011)
select is(app.last_auto_cancel_moment(:tenant_a, '2026-11-23 02:00+05:30'), '2026-11-22 03:00+05:30'::timestamptz,
  'before 3 AM the last auto-cancel moment is yesterday 3 AM (tenant time)');
select is(app.last_auto_cancel_moment(:tenant_a, '2026-11-23 03:00+05:30'), '2026-11-23 03:00+05:30'::timestamptz,
  'at 3 AM it is today 3 AM');
update public.tenant_settings set pending_auto_cancel_at = '15:30' where tenant_id = :tenant_a;
select is(app.last_auto_cancel_moment(:tenant_a, '2026-11-23 16:00+05:30'), '2026-11-23 15:30+05:30'::timestamptz,
  'the time is the company''s own');
update public.tenant_settings set pending_auto_cancel_at = '03:00' where tenant_id = :tenant_a;
select is(pg_temp.try_as(:a_reception, pg_temp.entry(:ws_pd, '9811100067')), 'ok', 'a lead entered before the moment');
select is(pg_temp.try_as(:a_reception, pg_temp.entry(:ws_pd, '9811100068')), 'ok', 'a lead entered after the moment');
-- Entry times are frozen by the row-defaults trigger; the test sets them as the database owner.
alter table public.jobs disable trigger jobs_row_defaults;
update public.jobs set created_at = '2030-01-01 02:59+05:30'
where customer_id = (select id from public.customers where mobile = '+919811100067');
update public.jobs set created_at = '2030-01-01 03:01+05:30'
where customer_id = (select id from public.customers where mobile = '+919811100068');
alter table public.jobs enable trigger jobs_row_defaults;
select ok(app.run_pending_lead_auto_cancel('2030-01-01 03:00:30+05:30') >= 1, 'the daily run cancels pending leads');
select is((select cancel_reason || ',' || (cancelled_by is null)::text from public.jobs j join public.customers c on c.id = j.customer_id
           where c.mobile = '+919811100067'), 'pending_not_confirmed,true', 'a lead still pending at the auto-cancel time is cancelled by the system');
select is((select h.event || ',' || (h.created_by is null)::text from public.job_stage_history h join public.jobs j on j.id = h.job_id
           join public.customers c on c.id = j.customer_id where c.mobile = '+919811100067' order by h.created_at desc limit 1),
  'auto_cancelled,true', 'the stage history records the automatic cancel');
select ok((select is_pending_lead and cancelled_at is null from public.jobs j join public.customers c on c.id = j.customer_id
           where c.mobile = '+919811100068'), 'a lead entered after the moment waits for the next day');
select is(app.run_pending_lead_auto_cancel('2030-01-01 03:01:30+05:30'), 0, 'running again changes nothing');
select ok((select count(*) = 0 from public.jobs where is_pending_lead and cancelled_at is null and created_at < '2030-01-01 03:00+05:30'),
  'no lead entered before the moment is left pending');
select ok((select count(*)::int from cron.job where jobname = 'homedesk-every-minute' and schedule = '* * * * *' and command ilike '%app.run_every_minute()%') = 1 and ((select p.prosrc from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'app' and p.proname = 'run_every_minute') ~ ('app\.' || 'run_pending_lead_auto_cancel' || '\(')),
  'the auto-cancel runs every minute on the database scheduler (inside the one every-minute run, DL-2832)');
select is(pg_temp.try_as(:a_owner, 'select app.run_pending_lead_auto_cancel()'), '42501', 'signed-in users cannot run it');

-- ---------------------------------------------------------------- recycle bin
select is(pg_temp.value_as(:a_manager, $$select count(*)::text from public.recycle_bin where record_table = 'job_custom_values'$$), '1',
  'a cleared custom value is in the recycle bin');
select is(pg_temp.value_as(:a_reception, $$select count(*)::text from public.recycle_bin$$), '0',
  'a receptionist cannot see the recycle bin');
select is(pg_temp.try_as(:a_reception, format('select public.restore_recycle_bin_item(%L)',
  (select id from public.recycle_bin where tenant_id = :tenant_a and record_table = 'job_custom_values'))), 'not_allowed',
  'a receptionist cannot restore');
select is(pg_temp.try_as(:a_reception, format('select public.set_job_custom_value(%L, %L, null, %L)', pg_temp.job('IV-000001'),
  :rx_field, 'x')), 'field_invalid', 'a field of another workspace cannot be set');
update public.customer_notes set deleted_at = now(), deleted_by = :a_owner, delete_reason = 'Test' where id = 'd1d20000-0000-4000-8000-000000000001';
select is((select count(*) from public.recycle_bin where record_table = 'customer_notes' and restored_at is null), 1::bigint,
  'a deleted customer note goes to the recycle bin');
update public.recycle_bin set deleted_at = now() - interval '91 days' where record_table = 'customer_notes' and restored_at is null;
select is(pg_temp.try_as(:a_manager, format('select public.restore_recycle_bin_item(%L)',
  (select id from public.recycle_bin where record_table = 'customer_notes' and restored_at is null))), 'too_old',
  'items are restorable for 90 days only');
update public.recycle_bin set deleted_at = now() - interval '89 days' where record_table = 'customer_notes' and restored_at is null;
select is(pg_temp.try_as(:a_manager, format('select public.restore_recycle_bin_item(%L)',
  (select id from public.recycle_bin where record_table = 'customer_notes' and restored_at is null))), 'ok', 'the manager restores it on day 89');
select ok((select deleted_at is null from public.customer_notes where id = 'd1d20000-0000-4000-8000-000000000001'),
  'the note is back');
select ok((select restored_at is not null and restored_by = :a_manager from public.recycle_bin where record_table = 'customer_notes'),
  'the recycle bin records who restored it');

-- ---------------------------------------------------------------- no direct writes
select is(pg_temp.try_as(:a_owner, $$update public.jobs set needs_text = 'x'$$), '42501', 'even the Owner cannot change a job directly');
select is(pg_temp.try_as(:a_owner, format($q$insert into public.job_stage_history (tenant_id, job_id, branch_id, event)
  values (%L, %L, %L, 'moved')$q$, :tenant_a, pg_temp.job('PD-000001'), :a_branch_parent)), '42501',
  'nobody writes the stage history directly');
select throws_ok($$delete from public.job_stage_history$$, '42501', null, 'the stage history refuses deletes, even for the database owner');
select is(pg_temp.try_as(:a_owner, $$delete from public.jobs$$), '42501', 'jobs are never deleted');

-- ---------------------------------------------------------------- workspace home
select is(pg_temp.try_as(:a_reception, pg_temp.entry(:ws_pd, '9811100069')), 'ok', 'a fresh pending lead for the home screen');
select is(pg_temp.value_as(:a_reception, format($q$select jsonb_array_length(public.workspace_board(%L) -> 'jobs')::text$q$, :ws_pd)),
  (select count(*)::text from public.jobs where workspace_id = :ws_pd and completed_at is null and cancelled_at is null),
  'the workspace home lists every open job of the workspace');
select is(pg_temp.value_as(:a_reception, format($q$select (public.workspace_board(%L) -> 'jobs' -> 0 ->> 'is_pending_lead')$q$, :ws_pd)),
  'true', 'pending leads come first, oldest first');
select ok(pg_temp.value_as(:a_reception, format($q$select (public.workspace_board(%L) -> 'stages')::text$q$, :ws_pd)) not like '%completed%',
  'Completed and Cancelled are not columns on the home screen');
select is(pg_temp.value_as(:b_owner, format($q$select jsonb_array_length(public.workspace_board(%L) -> 'jobs')::text$q$, :ws_pd)), '0',
  'another company sees nothing of this workspace');
select is(pg_temp.value_as(:a_reception, format($q$select public.job_sheet(%L) -> 'job' ->> 'job_number'$q$, pg_temp.job('PD-000001'))),
  'PD-000001', 'the job sheet loads');
select is(pg_temp.value_as(:b_owner, format($q$select public.job_sheet(%L)::text$q$, pg_temp.job('PD-000001'))), null,
  'another company cannot open the job sheet');

select * from finish();
rollback;
