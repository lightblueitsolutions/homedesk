-- Phase 2 step 3, Leads & Follow-ups (Phase 2 section 4, DL-600 to DL-612): who may add, import,
-- edit, assign and call leads; the call outcomes and the 5 unanswered attempts rule; the import's
-- merge, skip and error lists; conversion linked to the First entry's job; the Follow-up list and
-- calls on follow-up items; the server door; and the two-tenant checks. Speed is 95.
begin;
\ir _fixtures.psql

select no_plan();

\set a_customer '''d1d00000-0000-4000-8000-000000000001'''
\set b_customer '''e2d00000-0000-4000-8000-000000000001'''
\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''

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

-- leads_action as the server would call it: the result, or {"error": <rule key or code>}.
create function pg_temp.act(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid; v jsonb;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  v := public.leads_action(v_session, '198.51.100.94'::inet, p_action, p_args) -> 'data';
  perform set_config('role', 'none', true);
  return v;
exception when others then
  perform set_config('role', 'none', true);
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return jsonb_build_object('error', case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end);
end;
$$;
create function pg_temp.err(p_user uuid, p_action text, p_args jsonb) returns text
language sql as $$ select pg_temp.act(p_user, p_action, p_args) ->> 'error' $$;

create function pg_temp.lead(p_mobile text) returns public.leads
language sql as $$ select * from public.leads where mobile = app.normalise_phone(p_mobile, '+91') order by created_at desc limit 1 $$;
create function pg_temp.call(p_user uuid, p_lead uuid, p_outcome text, p_extra jsonb default '{}') returns jsonb
language sql as $$
  select pg_temp.act(p_user, 'record_call',
    jsonb_build_object('lead_id', p_lead, 'outcome', p_outcome, 'request_key', gen_random_uuid()) || p_extra) $$;
create function pg_temp.list(p_user uuid, p_args jsonb) returns jsonb
language sql as $$ select pg_temp.read_as(p_user, format('select public.leads_list(%L::jsonb)', p_args)) $$;
create function pg_temp.ids(p_list jsonb) returns uuid[]
language sql as $$ select coalesce(array_agg((r ->> 'id')::uuid), '{}') from jsonb_array_elements(p_list -> 'rows') r $$;
create function pg_temp.detail(p_user uuid, p_lead uuid) returns jsonb
language sql as $$ select pg_temp.read_as(p_user, format('select public.lead_detail(%L)', p_lead)) $$;
create function pg_temp.fu(p_user uuid, p_mine boolean default false) returns jsonb
language sql as $$ select pg_temp.read_as(p_user, format('select public.follow_up_list(%L::jsonb)', jsonb_build_object('mine', p_mine))) $$;

-- ======================================================================== rights
select ok(not has_function_privilege('authenticated', 'public.leads_action(uuid, inet, text, jsonb)', 'execute'),
  'signed-in users cannot call the leads door directly');
select ok(not has_function_privilege('anon', 'public.leads_action(uuid, inet, text, jsonb)', 'execute'),
  'nor signed-out visitors');
select ok(not has_function_privilege('anon', 'public.leads_list(jsonb)', 'execute')
          and not has_function_privilege('anon', 'public.follow_up_list(jsonb)', 'execute')
          and not has_function_privilege('anon', 'public.lead_detail(uuid)', 'execute'),
  'signed-out visitors cannot read leads');
select ok(not has_function_privilege('authenticated', 'app.leads_import(jsonb)', 'execute')
          and not has_function_privilege('authenticated', 'app.leads_record_call(jsonb)', 'execute')
          and not has_function_privilege('authenticated', 'app.leads_convert(jsonb)', 'execute'),
  'the actions run only through the door');
select ok(not has_table_privilege('authenticated', 'public.leads', 'insert')
          and not has_table_privilege('authenticated', 'public.leads', 'update')
          and not has_table_privilege('authenticated', 'public.lead_calls', 'insert'),
  'signed-in users cannot write leads or calls directly');

-- ======================================================================== add a lead
select is(pg_temp.act(:a_reception, 'add_lead', jsonb_build_object('branch_id', :a_branch_parent,
          'mobile', '+91 98470 60001', 'name', 'Walk-in Ravi', 'source', 'walk_in_enquiry', 'pin_code', '682001')) ? 'lead_id',
  true, 'a receptionist adds a walk-in enquiry as their own lead');
select is((pg_temp.lead('9847060001')).owner_staff_id, :a_reception::uuid, 'the lead is theirs');
select is((pg_temp.lead('9847060001')).mobile, '+919847060001', 'the mobile is kept as a +country number (standard 12.4)');
select is((pg_temp.lead('9847060001')).status, 'new', 'status New');
select ok((pg_temp.lead('9847060001')).next_call_at <= now(), 'next call on defaults to now (Today)');
select is(pg_temp.err(:a_reception, 'add_lead', jsonb_build_object('branch_id', :a_branch_parent,
          'mobile', '9847060002', 'owner_staff_id', :a_manager)), 'not_allowed',
  'a receptionist cannot give a lead to someone else');
select is(pg_temp.err(:a_field1, 'add_lead', jsonb_build_object('branch_id', :a_branch_parent, 'mobile', '9847060002')),
  'not_allowed', 'field staff without Work leads cannot add leads');
select is(pg_temp.err(:a_reception, 'add_lead', jsonb_build_object('branch_id', :a_branch_parent, 'mobile', '12345')),
  'mobile_invalid', 'a bad mobile is refused');
select is(pg_temp.err(:a_reception, 'add_lead', jsonb_build_object('branch_id', :a_branch_parent, 'mobile', '09847060001')),
  'lead_exists', 'a mobile that is already an open lead is refused');
select is(pg_temp.err(:a_reception, 'add_lead', jsonb_build_object('branch_id', :a_branch_parent, 'mobile', '9847060003',
          'pin_code', '!!')), 'pin_invalid', 'a bad pin code is refused');
select is(pg_temp.err(:a_reception, 'add_lead', jsonb_build_object('branch_id', :a_branch_parent, 'mobile', '9847060003',
          'source', 'billboard')), 'source_invalid', 'an unknown source is refused');
select is(pg_temp.err(:a_reception, 'add_lead', jsonb_build_object('branch_id', :b_branch, 'mobile', '9847060003')),
  'branch_invalid', 'a branch of another company is refused');
select is(pg_temp.act(:a_manager, 'add_lead', jsonb_build_object('branch_id', :a_branch_parent, 'mobile', '9847060004',
          'owner_staff_id', :a_reception, 'source', 'referral')) ? 'lead_id', true,
  'a branch manager adds a lead for the receptionist');
select is(pg_temp.err(:a_manager, 'add_lead', jsonb_build_object('branch_id', :a_branch_parent, 'mobile', '9847060005',
          'owner_staff_id', :a_field1)), 'owner_invalid', 'but not for someone without Work leads');
select is(pg_temp.act(:a_manager, 'add_lead', jsonb_build_object('branch_id', :a_branch_parent, 'mobile', '9811100001',
          'name', 'Known customer')) ? 'lead_id', true, 'a lead for a mobile that is already a customer');

-- ======================================================================== already a customer, visibility
select ok(pg_temp.detail(:a_manager, (pg_temp.lead('9811100001')).id) -> 'customer' ->> 'customer_id' = :a_customer,
  'the call screen shows the Already a customer note');
select ok(pg_temp.detail(:a_manager, (pg_temp.lead('9811100001')).id) -> 'customer' ? 'last_job_at',
  'with the last job date');
select is(pg_temp.detail(:a_manager, (pg_temp.lead('9847060004')).id) -> 'customer', 'null'::jsonb,
  'a new mobile has no note');

select ok((pg_temp.lead('9847060001')).id = any (pg_temp.ids(pg_temp.list(:a_reception, '{"view":"mine"}')))
          and (pg_temp.lead('9847060004')).id = any (pg_temp.ids(pg_temp.list(:a_reception, '{"view":"mine"}'))),
  'My leads lists the receptionist''s own leads');
select ok(not ((pg_temp.lead('9811100001')).id = any (pg_temp.ids(pg_temp.list(:a_reception, '{"view":"mine"}')))),
  'and not the manager''s');
select is(pg_temp.list(:a_reception, '{"view":"all"}') ->> 'not_allowed', 'true',
  'All leads is refused without Import and assign leads');
select is(pg_temp.detail(:a_reception, (pg_temp.lead('9811100001')).id), null, 'nor may they open the manager''s lead');
select ok((pg_temp.lead('9847060001')).id = any (pg_temp.ids(pg_temp.list(:a_manager, '{"view":"all"}')))
          and (pg_temp.lead('9811100001')).id = any (pg_temp.ids(pg_temp.list(:a_manager, '{"view":"all"}'))),
  'the branch manager''s All leads lists every lead of their branches');
select is(pg_temp.detail(:a_field1, (pg_temp.lead('9847060001')).id), null, 'field staff see no one else''s leads');
select is(jsonb_array_length(pg_temp.list(:a_field1, '{"view":"mine"}') -> 'rows'), 0, 'and have none of their own');
select ok((pg_temp.lead('9811100001')).id = any (pg_temp.ids(pg_temp.list(:a_manager,
          jsonb_build_object('view', 'all', 'q', 'Known')))), 'All leads finds a lead by name');
select ok(not ((pg_temp.lead('9811100001')).id = any (pg_temp.ids(pg_temp.list(:a_manager,
          jsonb_build_object('view', 'all', 'owner_id', :a_reception))))), 'and filters by owner');
select ok((pg_temp.lead('9847060004')).id = any (pg_temp.ids(pg_temp.list(:a_manager,
          jsonb_build_object('view', 'all', 'q', '60004')))), 'and finds a lead by part of the mobile');
select ok((pg_temp.lead('9847060004')).id = any (pg_temp.ids(pg_temp.list(:a_manager,
          jsonb_build_object('view', 'all', 'source', 'referral')))), 'and filters by source');

-- ======================================================================== import
select is(pg_temp.err(:a_reception, 'import_leads', jsonb_build_object('branch_id', :a_branch_parent,
          'owner_staff_ids', jsonb_build_array(:a_reception), 'rows', '[{"mobile":"9847061001"}]'::jsonb)),
  'not_allowed', 'a receptionist cannot import leads');
select is(pg_temp.err(:a_manager, 'import_leads', jsonb_build_object('branch_id', :a_branch_parent,
          'owner_staff_ids', jsonb_build_array(:a_field1), 'rows', '[{"mobile":"9847061001"}]'::jsonb)),
  'owner_invalid', 'leads go only to people who work leads');
select is(pg_temp.err(:a_manager, 'import_leads', jsonb_build_object('branch_id', :a_branch_parent,
          'owner_staff_ids', jsonb_build_array(:a_reception),
          'rows', (select jsonb_agg(jsonb_build_object('mobile', (9847100000 + g)::text)) from generate_series(1, 5001) g))),
  'too_many_rows', 'a file of more than 5,000 rows is refused');
select is(pg_temp.err(:a_manager, 'import_leads', jsonb_build_object('branch_id', :a_branch_parent,
          'owner_staff_ids', jsonb_build_array(:a_reception), 'rows', '[]'::jsonb)), 'rows_required', 'an empty file is refused');

create temp table imported as
select pg_temp.act(:a_manager, 'import_leads', jsonb_build_object(
  'branch_id', :a_branch_parent, 'owner_staff_ids', jsonb_build_array(:a_reception, :a_manager),
  'file_name', 'october-camp.xlsx', 'workspace_id', :ws_pd,
  'rows', jsonb_build_array(
    jsonb_build_object('row', 2, 'mobile', '98470 61001', 'name', 'Asha'),
    jsonb_build_object('row', 3, 'mobile', 'not a number', 'name', 'Bad'),
    jsonb_build_object('row', 4, 'mobile', '9847061002', 'name', 'Biju', 'area_text', 'Kakkanad'),
    jsonb_build_object('row', 5, 'mobile', '+919847061001', 'area_text', 'Edappally', 'pin_code', '682024'),
    jsonb_build_object('row', 6, 'mobile', '9847060001', 'name', 'Already a lead'),
    jsonb_build_object('row', 7, 'mobile', '9847061003', 'pin_code', '#'),
    jsonb_build_object('row', 8, 'mobile', '9847061004', 'name', 'Chitra')))) as r;

select is((select (r ->> 'created')::integer from imported), 3, 'import: three new leads');
select is((select (r ->> 'merged')::integer from imported), 1, 'a mobile twice in the file is merged into one lead');
select is((select r -> 'skipped' from imported), '[{"row": 6, "mobile": "+919847060001"}]'::jsonb,
  'a mobile that is already an open lead is skipped and listed');
select is((select jsonb_agg(i ->> 'problem' order by (i ->> 'row')::integer) from imported, jsonb_array_elements(r -> 'invalid') i),
  '["mobile_invalid", "pin_invalid"]'::jsonb, 'bad rows are listed with the problem, not imported');
select is((pg_temp.lead('9847061001')).name, 'Asha', 'the merged lead keeps the first row''s name');
select is((pg_temp.lead('9847061001')).area_text, 'Edappally', 'and takes the empty fields from the later row');
select is((pg_temp.lead('9847061001')).pin_code, '682024', 'pin code too');
select is(array[(pg_temp.lead('9847061001')).owner_staff_id, (pg_temp.lead('9847061002')).owner_staff_id,
                (pg_temp.lead('9847061004')).owner_staff_id], array[:a_reception, :a_manager, :a_reception]::uuid[],
  'new leads are given round-robin to the chosen staff, in file order');
select is((pg_temp.lead('9847061002')).campaign_name, 'october-camp.xlsx', 'the campaign name defaults to the file name');
select is((pg_temp.lead('9847061002')).source, 'import', 'source Import');
select is((pg_temp.lead('9847061002')).interested_workspace_id, :ws_pd::uuid, 'interested in the chosen workspace');
select is((select count(distinct import_batch_id) from public.leads where mobile in ('+919847061001', '+919847061002', '+919847061004')),
  1::bigint, 'one import batch');

-- A large file arrives in parts (DL-611): the next part joins the same batch and the round-robin
-- carries on from the leads already made.
select is((pg_temp.act(:a_manager, 'import_leads', jsonb_build_object(
  'branch_id', :a_branch_parent, 'owner_staff_ids', jsonb_build_array(:a_reception, :a_manager),
  'file_name', 'october-camp.xlsx', 'batch_id', (select r ->> 'batch_id' from imported), 'rr_offset', 3,
  'rows', jsonb_build_array(jsonb_build_object('row', 1002, 'mobile', '9847061005', 'name', 'Part two'))))) ->> 'batch_id',
  (select r ->> 'batch_id' from imported), 'a later part keeps the first part''s batch');
select is((pg_temp.lead('9847061005')).import_batch_id::text, (select r ->> 'batch_id' from imported),
  'its lead is in the same batch');
select is((pg_temp.lead('9847061005')).owner_staff_id, :a_manager::uuid,
  'the round-robin continues after the 3 leads of the first part');
select is(pg_temp.err(:a_owner, 'import_leads', jsonb_build_object(
  'branch_id', :a_branch_parent, 'owner_staff_ids', jsonb_build_array(:a_reception),
  'batch_id', (select r ->> 'batch_id' from imported),
  'rows', jsonb_build_array(jsonb_build_object('row', 2, 'mobile', '9847061006')))), 'value_invalid',
  'nobody else can add rows to someone''s import batch');
select is(pg_temp.err(:a_manager, 'import_leads', jsonb_build_object(
  'branch_id', :a_branch_parent, 'owner_staff_ids', jsonb_build_array(:a_reception), 'rr_offset', -1,
  'rows', jsonb_build_array(jsonb_build_object('row', 2, 'mobile', '9847061006')))), 'value_invalid',
  'a negative round-robin start is refused');

-- ======================================================================== call outcomes
select is(pg_temp.call(:a_reception, (pg_temp.lead('9847061001')).id, 'no_answer') ->> 'status', 'follow_up',
  'No answer moves the lead to Follow-up');
select is((pg_temp.lead('9847061001')).unanswered_attempts, 1::smallint, 'attempt count +1');
select ok((pg_temp.lead('9847061001')).next_call_at between now() + interval '23 hours' and now() + interval '25 hours',
  'next call defaults to tomorrow');
select is(pg_temp.call(:a_reception, (pg_temp.lead('9847061001')).id, 'not_reachable') ->> 'unanswered_attempts', '2',
  'Switched off counts as unanswered too');
select pg_temp.call(:a_reception, (pg_temp.lead('9847061001')).id, 'no_answer');
select pg_temp.call(:a_reception, (pg_temp.lead('9847061001')).id, 'no_answer');
select is(pg_temp.call(:a_reception, (pg_temp.lead('9847061001')).id, 'no_answer') ->> 'status', 'closed_unreachable',
  'the fifth unanswered call closes the lead as unreachable');
select is((pg_temp.lead('9847061001')).next_call_at, null, 'with no next call');
select is(pg_temp.call(:a_reception, (pg_temp.lead('9847061001')).id, 'interested_later',
          jsonb_build_object('next_call_at', now() + interval '1 day')) ->> 'error', 'lead_closed',
  'a closed lead takes no more calls');
select is((select count(*) from public.lead_calls where lead_id = (pg_temp.lead('9847061001')).id), 5::bigint,
  'each call is logged');
select is((select created_by from public.lead_calls where lead_id = (pg_temp.lead('9847061001')).id limit 1),
  :a_reception::uuid, 'with the staff member who called');

select is(pg_temp.call(:a_reception, (pg_temp.lead('9847061004')).id, 'interested_later') ->> 'error', 'next_call_required',
  'Call later needs the next call time');
select is(pg_temp.call(:a_reception, (pg_temp.lead('9847061004')).id, 'interested_later',
          jsonb_build_object('next_call_at', now() - interval '2 days')) ->> 'error', 'next_call_invalid',
  'not in the past');
select is(pg_temp.call(:a_reception, (pg_temp.lead('9847061004')).id, 'interested_later',
          jsonb_build_object('next_call_at', now() + interval '3 days')) ->> 'status', 'follow_up',
  'Interested, call later: Follow-up');
select ok((pg_temp.lead('9847061004')).next_call_at > now() + interval '2 days', 'at the chosen time');
select is((pg_temp.lead('9847061004')).unanswered_attempts, 0::smallint, 'an answered call adds no attempt');
select is(pg_temp.call(:a_reception, (pg_temp.lead('9847061004')).id, 'interested_convert') ->> 'error', 'outcome_invalid',
  'Convert now is recorded only by converting');
select is(pg_temp.call(:a_reception, (pg_temp.lead('9847061004')).id, 'not_interested') ->> 'error', 'reason_required',
  'Not interested needs a reason');
select is(pg_temp.call(:a_reception, (pg_temp.lead('9847061004')).id, 'not_interested',
          jsonb_build_object('reason', 'Uses another lab')) ->> 'status', 'closed_not_interested', 'Closed, not interested');
select is((pg_temp.lead('9847061004')).closed_reason, 'Uses another lab', 'with the reason');
select is(pg_temp.call(:a_manager, (pg_temp.lead('9847061002')).id, 'wrong_number') ->> 'status', 'closed_invalid',
  'Wrong number: Closed, invalid');
select is(pg_temp.call(:a_manager, (pg_temp.lead('9811100001')).id, 'already_customer') ->> 'status', 'closed_existing_customer',
  'Already a customer: Closed, existing customer');

-- The same request twice (double tap): saved once.
create temp table rk as select gen_random_uuid() as k;
select pg_temp.act(:a_reception, 'record_call', jsonb_build_object('lead_id', (pg_temp.lead('9847060004')).id,
  'outcome', 'no_answer', 'request_key', (select k from rk)));
select is(pg_temp.act(:a_reception, 'record_call', jsonb_build_object('lead_id', (pg_temp.lead('9847060004')).id,
  'outcome', 'no_answer', 'request_key', (select k from rk))) ->> 'repeat', 'true', 'a repeated request is answered as before');
select is((pg_temp.lead('9847060004')).unanswered_attempts, 1::smallint, 'and counted once');

-- Who may call: the owner, and managers of the branch.
select is(pg_temp.call(:a_reception, (pg_temp.lead('9847061002')).id, 'no_answer') ->> 'error', 'lead_not_found',
  'a receptionist cannot call the manager''s lead');
select is(pg_temp.call(:a_manager, (pg_temp.lead('9847060001')).id, 'no_answer') ->> 'status', 'follow_up',
  'the branch manager can call the receptionist''s lead');
select is(pg_temp.call(:a_field1, (pg_temp.lead('9847060001')).id, 'no_answer') ->> 'error', 'lead_not_found',
  'field staff cannot');

-- ======================================================================== edit and assign
select is(pg_temp.act(:a_reception, 'update_lead', jsonb_build_object('lead_id', (pg_temp.lead('9847060001')).id,
          'name', 'Ravi K', 'notes', 'Wants a home visit', 'area_text', 'Vyttila')) ? 'lead_id', true,
  'the owner edits the lead''s details');
select is((pg_temp.lead('9847060001')).name, 'Ravi K', 'name saved');
select is((pg_temp.lead('9847060001')).owner_staff_id, :a_reception::uuid, 'owner unchanged');
select is(pg_temp.err(:a_reception, 'update_lead', jsonb_build_object('lead_id', (pg_temp.lead('9847060001')).id,
          'owner_staff_id', :a_manager)), 'not_allowed', 'only a manager changes the owner');
select is(pg_temp.err(:a_reception, 'update_lead', jsonb_build_object('lead_id', (pg_temp.lead('9847060001')).id,
          'mobile', '9847060004')), 'lead_exists', 'the mobile cannot become another open lead''s');
select is(pg_temp.err(:a_manager, 'update_lead', jsonb_build_object('lead_id', (pg_temp.lead('9847060001')).id,
          'owner_staff_id', :a_field1)), 'owner_invalid', 'nor go to someone without Work leads');
select is(pg_temp.err(:a_reception, 'update_lead', jsonb_build_object('lead_id', (pg_temp.lead('9847061004')).id,
          'name', 'X')), 'lead_closed', 'a closed lead is not edited');

select is(pg_temp.err(:a_reception, 'assign_leads', jsonb_build_object('lead_ids', jsonb_build_array((pg_temp.lead('9847060001')).id),
          'owner_staff_id', :a_manager)), 'not_allowed', 'a receptionist cannot reassign');
select is(pg_temp.act(:a_manager, 'assign_leads', jsonb_build_object('lead_ids',
          jsonb_build_array((pg_temp.lead('9847060001')).id, (pg_temp.lead('9847060004')).id),
          'owner_staff_id', :a_manager)) ->> 'changed', '2', 'the manager gives two leads to themselves');
select is((pg_temp.lead('9847060001')).owner_staff_id, :a_manager::uuid, 'the lead is now the manager''s');
select is(pg_temp.err(:a_manager, 'assign_leads', jsonb_build_object('lead_ids', jsonb_build_array((pg_temp.lead('9847061004')).id),
          'owner_staff_id', :a_reception)), 'lead_closed', 'closed leads are not reassigned');
select is(pg_temp.err(:a_manager, 'assign_leads', jsonb_build_object('lead_ids', '[]'::jsonb, 'owner_staff_id', :a_reception)),
  'value_invalid', 'at least one lead');
select pg_temp.act(:a_manager, 'assign_leads', jsonb_build_object('lead_ids', jsonb_build_array((pg_temp.lead('9847060004')).id),
  'owner_staff_id', :a_reception));

-- ======================================================================== convert
-- The First entry the receptionist saved for the lead's mobile (the jobs module's own action).
insert into public.customers (id, tenant_id, mobile, name, source, created_by)
values ('d1d09400-0000-4000-8000-000000000001', :tenant_a, '9847060004', 'Converted lead', 'phone', :a_reception);
insert into public.jobs (id, tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text,
                         stage_id, stage_changed_at, first_entry_by, created_by, created_at)
values ('d1e09400-0000-4000-8000-000000000001', :tenant_a, :a_branch_parent, :ws_pd, 'PD-940001',
        'd1d09400-0000-4000-8000-000000000001', 'phone', app.tenant_today(:tenant_a), 'From a lead',
        (select id from public.workspace_stages where workspace_id = :ws_pd and tag = 'new'), now(), :a_reception, :a_reception, now()),
       ('d1e09400-0000-4000-8000-000000000002', :tenant_a, :a_branch_parent, :ws_pd, 'PD-940002',
        'd1d09400-0000-4000-8000-000000000001', 'phone', app.tenant_today(:tenant_a), 'By someone else',
        (select id from public.workspace_stages where workspace_id = :ws_pd and tag = 'new'), now(), :a_manager, :a_manager, now()),
       ('d1e09400-0000-4000-8000-000000000003', :tenant_a, :a_branch_parent, :ws_pd, 'PD-940003',
        :a_customer, 'phone', app.tenant_today(:tenant_a), 'Another mobile',
        (select id from public.workspace_stages where workspace_id = :ws_pd and tag = 'new'), now(), :a_reception, :a_reception, now());

select is(pg_temp.err(:a_reception, 'convert_lead', jsonb_build_object('lead_id', (pg_temp.lead('9847060004')).id,
          'job_id', 'd1e09400-0000-4000-8000-000000000002', 'request_key', gen_random_uuid())), 'job_invalid',
  'a lead links only to a job the caller has just entered');
select is(pg_temp.err(:a_reception, 'convert_lead', jsonb_build_object('lead_id', (pg_temp.lead('9847060004')).id,
          'job_id', 'd1e09400-0000-4000-8000-000000000003', 'request_key', gen_random_uuid())), 'job_invalid',
  'for the lead''s own mobile');
select is(pg_temp.act(:a_reception, 'convert_lead', jsonb_build_object('lead_id', (pg_temp.lead('9847060004')).id,
          'job_id', 'd1e09400-0000-4000-8000-000000000001', 'request_key', gen_random_uuid())) ->> 'status', 'converted',
  'Interested, convert now: the lead links to the new job');
select is((pg_temp.lead('9847060004')).status, 'converted', 'status Converted');
select is((pg_temp.lead('9847060004')).converted_job_id, 'd1e09400-0000-4000-8000-000000000001'::uuid, 'linked to the job');
select is((pg_temp.lead('9847060004')).customer_id, 'd1d09400-0000-4000-8000-000000000001'::uuid, 'and to the new customer');
select is((select converted_job_id from public.lead_calls where lead_id = (pg_temp.lead('9847060004')).id
           and outcome = 'interested_convert'), 'd1e09400-0000-4000-8000-000000000001'::uuid,
  'the call is logged with the job, crediting the owner');
select is(pg_temp.detail(:a_reception, (pg_temp.lead('9847060004')).id) ->> 'converted_job_number', 'PD-940001',
  'the call screen shows the job number');
select is(pg_temp.act(:a_manager, 'add_lead', jsonb_build_object('branch_id', :a_branch_parent, 'mobile', '9847060004')) ? 'lead_id',
  true, 'a converted lead''s mobile may become a new lead later');
select is(pg_temp.err(:a_reception, 'convert_lead', jsonb_build_object('lead_id',
          (select id from public.leads where tenant_id = :tenant_a and mobile = '+919847060004' and status = 'new'),
          'job_id', 'd1e09400-0000-4000-8000-000000000002', 'request_key', gen_random_uuid())), 'lead_not_found',
  'the receptionist cannot convert the manager''s lead');
select is(pg_temp.act(:a_manager, 'convert_lead', jsonb_build_object('lead_id',
          (select id from public.leads where tenant_id = :tenant_a and mobile = '+919847060004' and status = 'new'),
          'job_id', 'd1e09400-0000-4000-8000-000000000002', 'request_key', gen_random_uuid())) ->> 'status', 'converted',
  'the manager converts it with the job they entered');

-- ======================================================================== follow-up list and items
insert into public.follow_up_items (id, tenant_id, branch_id, kind, customer_id, assigned_staff_id, due_at, dedupe_key, created_by)
values ('d1f09400-0000-4000-8000-000000000001', :tenant_a, :a_branch_parent, 'win_back', :a_customer, :a_reception,
        now() - interval '1 hour', 'test-win-back-1', :a_owner),
       ('d1f09400-0000-4000-8000-000000000002', :tenant_a, :a_branch_parent, 'declined_recurring_callback', :a_customer, null,
        now() + interval '20 days', 'test-declined-1', :a_owner);
insert into public.jobs (id, tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text,
                         stage_id, stage_changed_at, is_deferred, defer_reason, call_back_on, first_entry_by, created_by, created_at)
values ('d1e09400-0000-4000-8000-000000000004', :tenant_a, :a_branch_parent, :ws_pd, 'PD-940004', :a_customer, 'phone',
        app.tenant_today(:tenant_a), 'Deferred, call back today',
        (select id from public.workspace_stages where workspace_id = :ws_pd and tag = 'new'), now(), true, 'will_call_back',
        app.tenant_today(:tenant_a), :a_reception, :a_reception, now() - interval '2 days'),
       ('d1e09400-0000-4000-8000-000000000005', :tenant_a, :a_branch_parent, :ws_pd, 'PD-940005', :a_customer, 'phone',
        app.tenant_today(:tenant_a), 'Deferred, call back later',
        (select id from public.workspace_stages where workspace_id = :ws_pd and tag = 'new'), now(), true, 'price',
        app.tenant_today(:tenant_a) + 3, :a_reception, :a_reception, now());

create function pg_temp.fu_ids(p_list jsonb, p_kind text) returns text[]
language sql as $$ select coalesce(array_agg(r ->> 'id'), '{}') from jsonb_array_elements(p_list -> 'rows') r where r ->> 'kind' = p_kind $$;

select ok((pg_temp.lead('9847061002')).id::text <> all (pg_temp.fu_ids(pg_temp.fu(:a_manager), 'lead')),
  'closed leads are not on the Follow-up list');
select ok((select id::text from public.leads where mobile = '+919700000001' and tenant_id = :tenant_a)
          = any (pg_temp.fu_ids(pg_temp.fu(:a_owner), 'lead')), 'lead calls due today are on the Follow-up list');
select ok('d1e09400-0000-4000-8000-000000000004' = any (pg_temp.fu_ids(pg_temp.fu(:a_reception), 'deferred_entry')),
  'deferred first entries whose call-back day has come are on it');
select ok(not ('d1e09400-0000-4000-8000-000000000005' = any (pg_temp.fu_ids(pg_temp.fu(:a_reception), 'deferred_entry'))),
  'not those due later');
select ok('d1f09400-0000-4000-8000-000000000001' = any (pg_temp.fu_ids(pg_temp.fu(:a_reception), 'win_back')),
  'a win-back call given to the receptionist is on their list');
select ok(not ('d1f09400-0000-4000-8000-000000000002' = any (pg_temp.fu_ids(pg_temp.fu(:a_reception), 'declined_recurring_callback'))),
  'an item due in 20 days is not');
select ok(cardinality(pg_temp.fu_ids(pg_temp.fu(:a_owner), 'recurring_confirm')) >= 1,
  'recurring confirm calls due today are on the same list');
select ok((select bool_and((r ->> 'is_overdue')::boolean) from jsonb_array_elements(pg_temp.fu(:a_reception) -> 'rows') r
           where r ->> 'id' = 'd1f09400-0000-4000-8000-000000000001'), 'an item past its time shows as overdue');
select ok(not ((pg_temp.lead('9847060001')).id::text = any (pg_temp.fu_ids(pg_temp.fu(:a_reception, true), 'lead'))),
  '"Only mine" leaves out others'' leads');
select is(jsonb_array_length(pg_temp.fu(:a_field1) -> 'rows'), 0, 'field staff without leads or the desk have nothing on it');

select is(pg_temp.err(:a_field1, 'item_call', jsonb_build_object('item_id', 'd1f09400-0000-4000-8000-000000000001',
          'outcome', 'no_answer', 'request_key', gen_random_uuid())), 'item_not_found', 'field staff cannot call a desk item');
select is(pg_temp.act(:a_reception, 'item_call', jsonb_build_object('item_id', 'd1f09400-0000-4000-8000-000000000001',
          'outcome', 'no_answer', 'request_key', gen_random_uuid())) ->> 'status', 'open',
  'an unanswered win-back call keeps the item open');
select ok((select due_at from public.follow_up_items where id = 'd1f09400-0000-4000-8000-000000000001') > now() + interval '23 hours',
  'and moves it to tomorrow');
select is(pg_temp.err(:a_reception, 'item_call', jsonb_build_object('item_id', 'd1f09400-0000-4000-8000-000000000001',
          'outcome', 'not_interested', 'request_key', gen_random_uuid())), 'reason_required', 'Not interested needs a reason');
select is(pg_temp.act(:a_reception, 'item_call', jsonb_build_object('item_id', 'd1f09400-0000-4000-8000-000000000001',
          'outcome', 'not_interested', 'reason', 'Moved away', 'request_key', 'd1f19400-0000-4000-8000-0000000000aa')) ->> 'status', 'done',
  'Not interested finishes the item');
select is((select outcome from public.follow_up_items where id = 'd1f09400-0000-4000-8000-000000000001'), 'not_interested',
  'with the outcome');
select is((select count(*) from public.lead_calls where follow_up_item_id = 'd1f09400-0000-4000-8000-000000000001'), 2::bigint,
  'both calls are logged on the item');
select is(pg_temp.err(:a_reception, 'item_call', jsonb_build_object('item_id', 'd1f09400-0000-4000-8000-000000000001',
          'outcome', 'no_answer', 'request_key', gen_random_uuid())), 'item_closed', 'a finished item takes no more calls');
select is((pg_temp.act(:a_reception, 'item_call', jsonb_build_object('item_id', 'd1f09400-0000-4000-8000-000000000001',
          'outcome', 'not_interested', 'reason', 'Moved away', 'request_key', 'd1f19400-0000-4000-8000-0000000000aa')) ->> 'repeat')::boolean,
  true, 'a second tap of the same call gets the first answer, not "already done" (review S3)');
select is(pg_temp.err(:a_owner, 'item_call', jsonb_build_object('item_id',
          (select id from public.follow_up_items where tenant_id = :tenant_a and kind = 'recurring_confirm' limit 1),
          'outcome', 'no_answer', 'request_key', gen_random_uuid())), 'item_kind_invalid',
  'recurring confirm calls are handled on their own screen');

-- Convert on an item: the First entry made a job for the same customer.
select is(pg_temp.err(:a_reception, 'convert_item', jsonb_build_object('item_id', 'd1f09400-0000-4000-8000-000000000002',
          'job_id', 'd1e09400-0000-4000-8000-000000000001', 'request_key', gen_random_uuid())), 'job_linked',
  'a job already linked to a lead is not linked again');
insert into public.jobs (id, tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text,
                         stage_id, stage_changed_at, first_entry_by, created_by, created_at)
values ('d1e09400-0000-4000-8000-000000000006', :tenant_a, :a_branch_parent, :ws_pd, 'PD-940006',
        'd1d09400-0000-4000-8000-000000000001', 'phone', app.tenant_today(:tenant_a), 'Other customer',
        (select id from public.workspace_stages where workspace_id = :ws_pd and tag = 'new'), now(), :a_reception, :a_reception, now());
select is(pg_temp.err(:a_reception, 'convert_item', jsonb_build_object('item_id', 'd1f09400-0000-4000-8000-000000000002',
          'job_id', 'd1e09400-0000-4000-8000-000000000006', 'request_key', gen_random_uuid())), 'job_invalid',
  'an item links only to a job for its own customer');
select is(pg_temp.act(:a_reception, 'convert_item', jsonb_build_object('item_id', 'd1f09400-0000-4000-8000-000000000002',
          'job_id', 'd1e09400-0000-4000-8000-000000000003', 'request_key', gen_random_uuid())) ->> 'status', 'done',
  'Convert now on a call-back finishes it, linked to the job');
select is((select converted_job_id from public.lead_calls where follow_up_item_id = 'd1f09400-0000-4000-8000-000000000002'),
  'd1e09400-0000-4000-8000-000000000003'::uuid, 'the call records the job');
select is(pg_temp.read_as(:a_reception, $q$select public.follow_up_item_detail('d1f09400-0000-4000-8000-000000000002')$q$) ->> 'status',
  'done', 'the item''s call screen shows it done');

-- ======================================================================== activity log
select is((select host(l.ip_address) from public.activity_log l
           where l.action like 'leads.call%' and l.created_by = :a_reception order by l.created_at desc, l.id desc limit 1),
  '198.51.100.94', 'calls are in the activity log with the verified visitor address');
select ok(exists (select 1 from public.activity_log l where l.action like 'leads.lead%' and l.record_id = (pg_temp.lead('9847061002')).id),
  'imported leads are in the activity log');

-- ======================================================================== two companies
select is(pg_temp.detail(:b_owner, (pg_temp.lead('9847060001')).id), null, 'company B cannot open company A''s lead');
select ok(not ((pg_temp.lead('9847060001')).id = any (pg_temp.ids(pg_temp.list(:b_owner, '{"view":"all","status":"any"}')))),
  'nor list it');
select ok(not exists (select 1 from jsonb_array_elements(pg_temp.fu(:b_owner) -> 'rows') r where r ->> 'branch_id' <> :b_branch),
  'company B''s Follow-up list has only its own branch');
select is(pg_temp.call(:b_owner, (pg_temp.lead('9847060001')).id, 'no_answer') ->> 'error', 'lead_not_found',
  'nor call company A''s lead');
select is(pg_temp.err(:b_owner, 'update_lead', jsonb_build_object('lead_id', (pg_temp.lead('9847060001')).id, 'name', 'X')),
  'lead_not_found', 'nor edit it');
select is(pg_temp.err(:b_owner, 'import_leads', jsonb_build_object('branch_id', :a_branch_parent,
          'owner_staff_ids', jsonb_build_array(:b_owner), 'rows', '[{"mobile":"9847062001"}]'::jsonb)), 'not_allowed',
  'nor import into company A''s branch');
select is(pg_temp.err(:b_owner, 'add_lead', jsonb_build_object('branch_id', :b_branch, 'mobile', '9847062002',
          'owner_staff_id', :a_reception)), 'owner_invalid', 'nor give a lead to company A''s staff');
select is(pg_temp.err(:b_owner, 'item_call', jsonb_build_object('item_id', 'd1f09400-0000-4000-8000-000000000002',
          'outcome', 'no_answer', 'request_key', gen_random_uuid())), 'item_not_found', 'nor call company A''s item');
select is(pg_temp.read_as(:b_owner, format('select to_jsonb(array(select id from public.lead_owner_options(%L)))', :a_branch_parent)),
  '[]'::jsonb, 'nor list company A''s staff');
select is(pg_temp.act(:b_owner, 'add_lead', jsonb_build_object('branch_id', :b_branch, 'mobile', '9847060004')) ? 'lead_id', true,
  'a mobile that is a lead in company A can be a lead in company B');
select is(pg_temp.err(:b_owner, 'convert_lead', jsonb_build_object('lead_id',
          (select id from public.leads where tenant_id = :tenant_b and mobile = '+919847060004'),
          'job_id', 'd1e09400-0000-4000-8000-000000000001', 'request_key', gen_random_uuid())), 'job_invalid',
  'company B cannot link its lead to company A''s job');

select * from finish();
rollback;
