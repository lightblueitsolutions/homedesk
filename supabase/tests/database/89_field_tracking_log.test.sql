-- Field module: the dispatch screen's "Send tracking link" is written in the job's message log
-- (DL-137 point 4, follow-up for the field module). Failing first.
begin;
\ir _fixtures.psql

select plan(7);

\set van '''d1f00000-0000-4000-8000-000000000001'''

create function pg_temp.job(p_number text) returns uuid
language sql as $$ select id from public.jobs where job_number = p_number $$;
create function pg_temp.tag_of(p_number text) returns text
language sql as $$ select s.tag from public.jobs j join public.workspace_stages s on s.id = j.stage_id where j.job_number = p_number $$;
create function pg_temp.transport(p_kind text) returns uuid
language sql as $$
  select id from public.transport_options where tenant_id = 'd1000000-0000-4000-8000-000000000000'
    and case p_kind when 'bike' then not needs_driver and not is_external
                    when 'vehicle' then needs_driver
                    else is_external end
  order by sort_order limit 1
$$;

-- Runs public.field_action as the server would: a live session of the user, the visitor address,
-- the service role. Returns 'ok' plus the result, or the rule key (HINT), else the error code.
create function pg_temp.act(p_user uuid, p_action text, p_payload jsonb, p_ip inet default '198.18.0.10') returns text
language plpgsql as $$
declare
  v_session uuid := gen_random_uuid();
  v_out jsonb; v_hint text; v_state text;
begin
  insert into app_auth.sessions (session_id, user_id, kind, tenant_id, staff_id, needs_code)
  select v_session, sp.user_id, 'staff', sp.tenant_id, sp.id, false from public.staff_profiles sp where sp.user_id = p_user;
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform set_config('role', 'service_role', true);
  begin
    v_out := public.field_action(v_session, p_ip, p_action, p_payload);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  return 'ok ' || coalesce(v_out::text, '');
end;
$$;

-- The same, returning the result (or null on a refusal).
create function pg_temp.act_json(p_user uuid, p_action text, p_payload jsonb) returns jsonb
language plpgsql as $$
declare v text := pg_temp.act(p_user, p_action, p_payload);
begin
  return case when v like 'ok %' then substr(v, 4)::jsonb end;
end;
$$;


-- A new Lab sample collection job (service, no pending leads) recorded by reception.
create function pg_temp.new_ls_job(p_mobile text) returns uuid
language plpgsql as $$
declare v jsonb; v_session uuid := gen_random_uuid();
begin
  -- Job changes go only through the server-only door (jobs_action), as the HomeDesk server does.
  insert into app_auth.sessions (session_id, user_id, kind, tenant_id, staff_id, needs_code)
  select v_session, sp.user_id, 'staff', sp.tenant_id, sp.id, false
  from public.staff_profiles sp where sp.id = 'd1c00000-0000-4000-8000-000000000003';
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform set_config('role', 'service_role', true);
  v := public.jobs_action(v_session, '198.51.100.80'::inet, 'create_first_entry', jsonb_build_object('entry',
    jsonb_build_object(
      'branch_id', 'd1b00000-0000-4000-8000-000000000001',
      'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000002'),
      'mobile', p_mobile, 'customer_name', 'Field Test', 'order_source', 'phone', 'needs_text', 'Field test request',
      'new_address', jsonb_build_object('address_text', '7 Field Road', 'pin_code', '682020',
                                        'map_link', 'https://www.google.com/maps?q=9.96,76.29'))));
  perform set_config('role', 'none', true);
  return (v -> 'data' -> 'jobs' -> 0 ->> 'id')::uuid;
end;
$$;

create function pg_temp.logged(p_job uuid) returns bigint
language sql as $$ select count(*) from public.message_log where job_id = p_job $$;

create function pg_temp.read_messages(p_user uuid, p_job uuid) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  v := public.messaging_job_panel(p_job);
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;

create temp table t (k text primary key, v text);

insert into t values ('a', pg_temp.new_ls_job('9811100401'));

-- Before dispatch the link cannot be sent: nothing is logged.
select is(pg_temp.act(:a_reception, 'tracking_link', jsonb_build_object('job_id', (select v from t where k = 'a'))),
  'link_not_ready', 'no tracking link before the order goes out');
select is(pg_temp.logged((select v from t where k = 'a')::uuid), 0::bigint, 'a refused send is not logged');

select alike(pg_temp.act(:a_reception, 'dispatch', jsonb_build_object('job_id', (select v from t where k = 'a'),
  'dispatch', jsonb_build_object('assigned_staff_id', :a_field1, 'transport_option_id', pg_temp.transport('vehicle'),
                                 'vehicle_id', :van, 'driver_staff_id', :a_field2))), 'ok %', 'order dispatched');
select alike(pg_temp.act(:a_reception, 'tracking_link', jsonb_build_object('job_id', (select v from t where k = 'a'))),
  'ok %', 'the tracking link is sent');
select is((select row(kind, template_id, created_by)::text from public.message_log where job_id = (select v from t where k = 'a')::uuid),
  row('tracking_link', null::uuid, :a_reception::uuid)::text,
  'the send is in the job''s message log, by the person who sent it');

-- Sending again replaces the link (DL-081) and is logged again.
select alike(pg_temp.act(:a_reception, 'tracking_link', jsonb_build_object('job_id', (select v from t where k = 'a'))),
  'ok %', 'sent again');
select is((pg_temp.read_messages(:a_reception, (select v from t where k = 'a')::uuid) -> 'log' -> 0 ->> 'kind'), 'tracking_link',
  'the Messages panel lists the tracking link send');

select * from finish();
rollback;
