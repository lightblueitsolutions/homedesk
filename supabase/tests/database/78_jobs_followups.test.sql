-- Jobs: follow-ups from the independent re-review of PR 9 (22 Nov 2026, head 84e1587).
--   R1  with "Only the assigned field person" on, a dispatched job cannot be re-dispatched so
--       that nobody is on it (that would let the office complete it instead, DL-075)
--   R2  the duplicate warning names only jobs the person may see
--   R3  the duplicate check is locked per customer (two identical saves at once: one warns);
--       the lock itself cannot be raced in a one-session test, so this file checks it exists
--   R4  adding the mobile on a trip leaves cancelled jobs of that trip as they were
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

create function pg_temp.dispatch_staff(p_job uuid, p_staff uuid) returns jsonb
language sql as $$
  select jsonb_build_object('job_id', p_job, 'dispatch', jsonb_build_object('assigned_staff_id', p_staff,
    'transport_option_id', (select id from public.transport_options
                            where tenant_id = 'd1000000-0000-4000-8000-000000000000' and not is_external and not needs_driver
                            order by sort_order limit 1)))
$$;
create function pg_temp.dispatch_external(p_job uuid) returns jsonb
language sql as $$
  select jsonb_build_object('job_id', p_job, 'dispatch', jsonb_build_object(
    'transport_option_id', (select id from public.transport_options
                            where tenant_id = 'd1000000-0000-4000-8000-000000000000' and is_external),
    'external_driver_id', 'd1f10000-0000-4000-8000-000000000001'))
$$;

-- ======================================================================== R1
update public.tenant_settings set is_completion_assigned_only = true where tenant_id = :tenant_a;
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9811100401')), 'ok', 'a lab entry');
select is(pg_temp.door(:a_manager, 'set_job_dispatch', pg_temp.dispatch_staff(pg_temp.job_of(:ws_ls, '9811100401'), :a_field2)),
  'ok', 'assigned to the field person');
select is(pg_temp.door(:a_manager, 'set_job_dispatch', pg_temp.dispatch_external(pg_temp.job_of(:ws_ls, '9811100401'))),
  'ok', 'before it is dispatched, the plan can still change to an external driver');
select is(pg_temp.door(:a_manager, 'set_job_dispatch', pg_temp.dispatch_staff(pg_temp.job_of(:ws_ls, '9811100401'), :a_field2)),
  'ok', 'and back to the field person');
select is(pg_temp.door(:a_manager, 'move_job_stage', pg_temp.move(pg_temp.job_of(:ws_ls, '9811100401'), 'dispatched')), 'ok',
  'dispatched');
select is(pg_temp.door(:a_manager, 'set_job_dispatch', pg_temp.dispatch_external(pg_temp.job_of(:ws_ls, '9811100401'))),
  'field_person_required', 'once dispatched, it cannot be handed to an external driver so that nobody is on it');
select is(pg_temp.door(:a_owner, 'move_job_stage', pg_temp.move(pg_temp.job_of(:ws_ls, '9811100401'), 'completed')),
  'assigned_only', 'so the office still cannot complete it');
select is(pg_temp.door(:a_manager, 'set_job_dispatch', pg_temp.dispatch_staff(pg_temp.job_of(:ws_ls, '9811100401'), :a_field1)),
  'ok', 'handing it to another field person is fine');
update public.tenant_settings set is_completion_assigned_only = false where tenant_id = :tenant_a;
select is(pg_temp.door(:a_manager, 'set_job_dispatch', pg_temp.dispatch_external(pg_temp.job_of(:ws_ls, '9811100401'))),
  'ok', 'with the switch off, an external driver may take over a dispatched job');

-- ======================================================================== R2
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_ls, '9811100411')), 'ok',
  'the front desk records a request');
select is(pg_temp.door(:a_field1, 'create_first_entry', pg_temp.entry(:ws_ls, '9811100411', '{"order_source": "field_staff"}')),
  'duplicate_open_job', 'a field person entering the same mobile is still warned');
select is(pg_temp.door_detail(:a_field1, 'create_first_entry', pg_temp.entry(:ws_ls, '9811100411', '{"order_source": "field_staff"}')),
  '[]', 'but the warning does not name a job they cannot open');
select is(pg_temp.door_detail(:a_manager, 'create_first_entry', pg_temp.entry(:ws_ls, '9811100411'))::jsonb -> 0 ->> 'job_number',
  (select job_number from public.jobs where id = pg_temp.job_of(:ws_ls, '9811100411')),
  'someone who can see it gets the job number and link');

-- ======================================================================== R3
select ok(pg_get_functiondef('app.jobs_create_entry(jsonb, uuid)'::regprocedure) ~ 'pg_advisory_xact_lock',
  'the duplicate check takes a lock for the customer, so two identical saves at once cannot both pass');

-- ======================================================================== R4
select is(pg_temp.door(:a_reception, 'create_first_entry', jsonb_build_object('entry', jsonb_build_object(
  'branch_id', :a_branch_parent, 'workspace_ids', jsonb_build_array(:ws_ls, :ws_iv), 'is_number_pending', true,
  'customer_name', 'Trip Walk-in Two', 'order_source', 'walk_in', 'needs_text', 'Two services', 'is_at_customer_home', false))),
  'ok', 'a walk-in with number pending in two workspaces (one trip)');
select is(pg_temp.door(:a_reception, 'cancel_job', jsonb_build_object('job_id',
  (select j.id from public.jobs j join public.customers c on c.id = j.customer_id
   where c.name = 'Trip Walk-in Two' and j.workspace_id = :ws_iv), 'reason', 'customer_cancelled')), 'ok',
  'one of the two is cancelled');
-- The number already belongs to another customer, so the open job moves to that customer.
select is(pg_temp.door(:a_reception, 'create_first_entry', pg_temp.entry(:ws_pd, '9811100421')), 'ok',
  'a customer who already has this number');
select is(pg_temp.door(:a_reception, 'set_job_mobile', jsonb_build_object('job_id',
  (select j.id from public.jobs j join public.customers c on c.id = j.customer_id
   where c.name = 'Trip Walk-in Two' and j.workspace_id = :ws_ls), 'mobile', '9811100421')), 'ok', 'the mobile is added');
select is((select c.name || ',' || j.is_number_pending from public.jobs j join public.customers c on c.id = j.customer_id
           where j.workspace_id = :ws_iv and j.trip_id = (select trip_id from public.jobs j2 join public.customers c2 on c2.id = j2.customer_id
                                                         where c2.mobile = '+919811100421' and j2.workspace_id = :ws_ls)),
  'Trip Walk-in Two,true', 'the cancelled job of the trip is left as it was');

select * from finish();
rollback;
