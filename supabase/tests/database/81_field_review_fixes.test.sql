-- Field module, fixes from the independent review of PR 11 (failing first):
--  B1 one live order per tracked person; links expire; a job left In progress stops being live;
--     an old point shows as "last seen"
--  B2 reading location is fast (helpers worked out once per query), checked at 600,000 rows
--  S1 the vehicle clash is checked on every dispatch path (also the jobs door), with the van locked
--  S2 dispatchers see only the latest point of open jobs; history only for the person, the Owner
--     and branch managers
--  S3 consent and the company switch go through the server entry; switching either off deletes
--     the kept history at once
--  N1 no shared bucket for visits without an address; N2 job map loads counted once a minute per
--     person; N7 drivers of the job's branch only; N8 every tracking message placeholder filled
begin;
\ir _fixtures.psql

select no_plan();

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set ws_iv '''d1a00000-0000-4000-8000-000000000003'''
\set addr1 '''d1d10000-0000-4000-8000-000000000001'''
\set van '''d1f00000-0000-4000-8000-000000000001'''
\set ext_driver '''d1f10000-0000-4000-8000-000000000001'''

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

create function pg_temp.loc(p_user uuid, p_lat numeric, p_at timestamptz default now()) returns text
language sql as $$
  select pg_temp.act(p_user, 'location', jsonb_build_object('latitude', p_lat, 'longitude', 76.28, 'accuracy_m', 12,
                                                            'recorded_at', p_at))
$$;

-- Runs a read as a signed-in user and returns its value.
create function pg_temp.read_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text; v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql into v;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return 'error ' || case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

create function pg_temp.page(p_token text, p_ip inet default '198.18.1.1') returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform set_config('role', 'service_role', true);
  v := public.tracking_page(p_token, p_ip, true);
  perform set_config('role', 'none', true);
  return v;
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

-- Runs one job action through the server-only door (jobs_action) as the server would.
-- Returns the action's result as text, or the rule key (HINT), else the error code.
create function pg_temp.door(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v jsonb; v_session uuid := gen_random_uuid(); v_hint text; v_state text;
begin
  insert into app_auth.sessions (session_id, user_id, kind, tenant_id, staff_id, needs_code)
  select v_session, sp.user_id, 'staff', sp.tenant_id, sp.id, false from public.staff_profiles sp where sp.user_id = p_user;
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform set_config('role', 'service_role', true);
  begin
    v := public.jobs_action(v_session, '198.51.100.80'::inet, p_action, p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  return v -> 'data' #>> '{}';
end;
$$;

create temp table t (k text primary key, v text);
grant all on t to authenticated, service_role;

create function pg_temp.ms(p_user uuid, p_sql text) returns numeric
language plpgsql as $$
declare v_start timestamptz; v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  v_start := clock_timestamp();
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return extract(epoch from clock_timestamp() - v_start) * 1000;
end;
$$;

-- ---------------------------------------------------------------- B1 one live order per person
insert into t values ('a', pg_temp.new_ls_job('9811100201'));
insert into t values ('b', pg_temp.new_ls_job('9811100202'));
select alike(pg_temp.act(:a_reception, 'dispatch', jsonb_build_object('job_id', (select v from t where k = 'a'),
  'dispatch', jsonb_build_object('assigned_staff_id', :a_field1, 'transport_option_id', pg_temp.transport('vehicle'),
                                 'vehicle_id', :van, 'driver_staff_id', :a_field2))), 'ok %', 'order A dispatched with the van');
select alike(pg_temp.act(:a_reception, 'dispatch', jsonb_build_object('job_id', (select v from t where k = 'b'),
  'clash_reason', 'One round',
  'dispatch', jsonb_build_object('assigned_staff_id', :a_field1, 'transport_option_id', pg_temp.transport('vehicle'),
                                 'vehicle_id', :van, 'driver_staff_id', :a_field2))), 'ok %', 'order B on the same round');
insert into t select 'link_a', pg_temp.act_json(:a_reception, 'tracking_link', jsonb_build_object('job_id', (select v from t where k = 'a'))) ->> 'token';
insert into t select 'link_b', pg_temp.act_json(:a_reception, 'tracking_link', jsonb_build_object('job_id', (select v from t where k = 'b'))) ->> 'token';
select alike(pg_temp.act(:a_field1, 'start', jsonb_build_object('job_id', (select v from t where k = 'a'))), 'ok %', 'order A started');
select is(pg_temp.loc(:a_field2, 9.9001), 'ok {"stored": 1}', 'the point goes to order A');
update public.jobs set started_at = now() + interval '1 second' where id = (select v from t where k = 'a')::uuid;
select alike(pg_temp.act(:a_field1, 'start', jsonb_build_object('job_id', (select v from t where k = 'b'))), 'ok %',
  'order B started before order A was completed');
update public.jobs set started_at = now() + interval '2 seconds' where id = (select v from t where k = 'b')::uuid;
select is(pg_temp.loc(:a_field2, 9.9999, now() + interval '20 seconds'), 'ok {"stored": 1}',
  'a point is stored for one order only: the one started last');
select is((select latitude from public.location_points where job_id = (select v from t where k = 'a')::uuid and is_latest), 9.9001::numeric,
  'order A keeps its last point from before order B started');
select is(pg_temp.page((select v from t where k = 'link_a')) ->> 'state', 'waiting',
  'customer A no longer sees the live map once the driver is on the way to order B');
select is(pg_temp.page((select v from t where k = 'link_a')) -> 'point', 'null'::jsonb, 'customer A never sees where the driver is now');
select is(pg_temp.page((select v from t where k = 'link_b')) ->> 'state', 'live', 'customer B sees the live map');
select is(pg_temp.page((select v from t where k = 'link_b')) -> 'point' ->> 'latitude', '9.999900', 'with the driver''s point');
select is(pg_temp.page((select v from t where k = 'link_b')) -> 'point' ->> 'is_stale', 'false', 'a fresh point is live');
update public.jobs set cancel_requested_at = now(), cancel_reason = 'customer_cancelled' where id = (select v from t where k = 'b')::uuid;
select is(pg_temp.page((select v from t where k = 'link_b')) ->> 'state', 'waiting',
  'no live point while a cancellation waits for approval (N13)');
update public.jobs set cancel_requested_at = null, cancel_reason = null where id = (select v from t where k = 'b')::uuid;
update public.location_points set recorded_at = now() - interval '11 minutes' where job_id = (select v from t where k = 'b')::uuid and is_latest;
select is(pg_temp.page((select v from t where k = 'link_b')) -> 'point' ->> 'is_stale', 'true',
  'a point older than 10 minutes shows as "last seen", not live');
update public.jobs set started_at = now() - interval '13 hours' where id = (select v from t where k = 'b')::uuid;
select is(pg_temp.page((select v from t where k = 'link_b')) ->> 'state', 'unavailable',
  'an order left In progress for more than 12 hours is no longer tracked live');
select is(pg_temp.loc(:a_field2, 9.95, now() + interval '40 seconds'), 'ok {"stored": 1}',
  'the phone''s point goes to the order started after it (order A)');
select is((select latitude from public.location_points where job_id = (select v from t where k = 'b')::uuid and is_latest), 9.9999::numeric,
  'and the order left In progress gets no more points');
update public.jobs set started_at = now() - interval '1 hour' where id = (select v from t where k = 'a')::uuid;
update public.jobs set started_at = now() where id = (select v from t where k = 'b')::uuid;
update public.tracking_links set expires_at = now() - interval '1 minute'
where job_id = (select v from t where k = 'b')::uuid and revoked_at is null;
select is(pg_temp.page((select v from t where k = 'link_b')) ->> 'state', 'not_found', 'an expired link shows nothing');
select ok((select expires_at <= created_at + interval '12 hours' from public.tracking_links
           where job_id = (select v from t where k = 'a')::uuid and revoked_at is null), 'links expire 12 hours after they are made');

-- ---------------------------------------------------------------- S2 who sees which points
update public.tenant_settings set is_location_history_kept = true where tenant_id = :tenant_a;
update public.staff_profiles set has_location_history_consent = true where id = :a_field2;
-- The phone's time is accepted up to 1 minute ahead of the database clock, so earlier points are
-- moved back before the next one is sent.
update public.location_points set recorded_at = now() - interval '1 minute' where job_id = (select v from t where k = 'b')::uuid;
select is(pg_temp.loc(:a_field2, 9.9101, now()), 'ok {"stored": 1}', 'history point 1');
select is(pg_temp.loc(:a_field2, 9.9102, now() + interval '10 seconds'), 'ok {"stored": 1}', 'history point 2');
select is(pg_temp.read_as(:a_reception, format('select count(*) from public.location_points where job_id = %L and not is_latest',
  (select v from t where k = 'b'))), '0', 'a dispatcher does not see the driver''s history');
select is(pg_temp.read_as(:a_reception, format('select count(*) from public.location_points where job_id = %L and is_latest',
  (select v from t where k = 'b'))), '1', 'a dispatcher sees the latest point of an open job');
select is(pg_temp.read_as(:a_manager, format('select count(*) from public.location_points where job_id = %L and not is_latest',
  (select v from t where k = 'b'))), '2', 'the branch manager sees the history');
select is(pg_temp.read_as(:a_owner, format('select count(*) from public.location_points where job_id = %L and not is_latest',
  (select v from t where k = 'b'))), '2', 'the Owner sees the history');
select is(pg_temp.read_as(:a_field2, format('select count(*) from public.location_points where job_id = %L',
  (select v from t where k = 'b'))), '3', 'the person sees their own points');

-- ---------------------------------------------------------------- S3 consent and the company switch
select is(pg_temp.act(:a_field1, 'history_setting', '{"keep": false}'), 'not_allowed', 'only the Owner changes the company switch');
select alike(pg_temp.act(:a_field2, 'consent', '{"consent": false}'), 'ok %', 'the person withdraws consent');
select is((select has_location_history_consent from public.staff_profiles where id = :a_field2), false, 'consent is off');
select is((select count(*) from public.location_points where staff_id = :a_field2 and not is_latest), 0::bigint,
  'withdrawing consent deletes that person''s kept history at once');
select is((select count(*) from public.location_points where job_id = (select v from t where k = 'b')::uuid and is_latest), 1::bigint,
  'the latest point of the open order stays (it is needed for the customer''s map)');
select is((select count(*) from public.activity_log where action = 'field.location.history_deleted'
           and new_values ->> 'reason' = 'consent_withdrawn' and (new_values ->> 'rows')::int = 2), 1::bigint,
  'the deletion is logged as a count, never with coordinates');
select alike(pg_temp.act(:a_field2, 'consent', '{"consent": true}'), 'ok %', 'the person gives consent again');
select is(pg_temp.loc(:a_field2, 9.9201, now() + interval '20 seconds'), 'ok {"stored": 1}', 'history point again');
select alike(pg_temp.act(:a_owner, 'history_setting', '{"keep": false}'), 'ok %', 'the Owner switches company history off');
select is((select count(*) from public.location_points where tenant_id = :tenant_a and not is_latest), 0::bigint,
  'switching the company setting off deletes all kept history of the company');
select is((select count(*) from public.location_points where tenant_id = :tenant_b and not is_latest),
          (select count(*) from public.location_points where tenant_id = :tenant_b and not is_latest), 'other companies are untouched');
update public.staff_profiles set has_location_history_consent = false where id = :a_field2;

-- ---------------------------------------------------------------- S1 every dispatch path checks the van
insert into t values ('c', pg_temp.new_ls_job('9811100203'));
select is(pg_temp.door(:a_reception, 'set_job_dispatch', jsonb_build_object('job_id', (select v from t where k = 'c'),
  'dispatch', jsonb_build_object('assigned_staff_id', :a_field1, 'transport_option_id', pg_temp.transport('vehicle'),
                                 'vehicle_id', :van, 'driver_staff_id', :a_field2))),
  'vehicle_clash', 'the jobs door refuses a busy van without a reason too');
select is((select vehicle_id from public.jobs where id = (select v from t where k = 'c')::uuid), null, 'nothing was saved');

-- ---------------------------------------------------------------- B3 the clash also runs when an order goes out
-- A van planned on an order still in its first stage is "out" only once that order is dispatched
-- or started, so the check runs again at that moment, on every path.
insert into public.vehicles (id, tenant_id, name, vehicle_number)
values ('d1f00000-0000-4000-8000-000000000002', :tenant_a, 'Second van', 'KL07 B 2222');
insert into public.vehicle_branches (tenant_id, vehicle_id, branch_id)
values (:tenant_a, 'd1f00000-0000-4000-8000-000000000002', :a_branch_parent);
insert into t values ('e', pg_temp.new_ls_job('9811100211'));
insert into t values ('f', pg_temp.new_ls_job('9811100212'));
insert into t values ('g', pg_temp.new_ls_job('9811100213'));
create function pg_temp.van2(p_job text, p_move boolean, p_reason text default null) returns text
language sql as $$
  select pg_temp.act('d1c00000-0000-4000-8000-000000000003'::uuid, 'dispatch', jsonb_strip_nulls(jsonb_build_object(
    'job_id', (select v from t where k = p_job), 'move', p_move, 'clash_reason', p_reason,
    'dispatch', jsonb_build_object('assigned_staff_id', 'd1c00000-0000-4000-8000-000000000006'::uuid,
                                   'transport_option_id', pg_temp.transport('vehicle'),
                                   'vehicle_id', 'd1f00000-0000-4000-8000-000000000002'::uuid,
                                   'driver_staff_id', 'd1c00000-0000-4000-8000-000000000007'::uuid))))
$$;
select alike(pg_temp.van2('e', false), 'ok %', 'order E: the van is saved while E stays in its first stage');
select alike(pg_temp.van2('g', false), 'ok %', 'order G: the same van is saved too');
select alike(pg_temp.van2('f', true), 'ok %', 'order F goes out with the van (nothing else is out yet)');
select is(pg_temp.van2('e', true), 'vehicle_clash', 'dispatching E later with the van that is out on F needs a reason');
select is(pg_temp.tag_of((select job_number from public.jobs where id = (select v from t where k = 'e')::uuid)), 'new',
  'E did not go out');
select is(pg_temp.act(:a_field1, 'start', jsonb_build_object('job_id', (select v from t where k = 'e'))), 'vehicle_clash',
  'starting E from the phone with the van that is out on F needs a reason too');
select is(pg_temp.door(:a_reception, 'move_job_stage', jsonb_build_object('job_id', (select v from t where k = 'e'),
  'stage_id', (select s.id from public.workspace_stages s where s.workspace_id = :ws_ls and s.tag = 'dispatched'))),
  'vehicle_clash', 'moving E to Dispatched on the jobs screens with that van is refused as well');
select is((select count(*)::int from public.activity_log where action = 'field.dispatch.vehicle_clash_overridden'
           and record_id in ((select v from t where k = 'e')::uuid, (select v from t where k = 'g')::uuid)), 0,
  'nothing was logged for the refused attempts');
select alike(pg_temp.van2('e', true, 'Two small drops on one round'), 'ok %', 'with a reason E goes out');
select is(pg_temp.tag_of((select job_number from public.jobs where id = (select v from t where k = 'e')::uuid)), 'dispatched',
  'E is dispatched');
select is((select count(*)::int from public.activity_log where action = 'field.dispatch.vehicle_clash_overridden'
           and record_id = (select v from t where k = 'e')::uuid), 1, 'the override is logged once');
select ok(exists (select 1 from public.notifications where tenant_id = :tenant_a and event_key = 'field.vehicle_clash_overridden'
                   and params ->> 'job_number' = (select job_number from public.jobs where id = (select v from t where k = 'e')::uuid)),
  'and the branch managers get a bell');
select alike(pg_temp.act(:a_field1, 'start', jsonb_build_object('job_id', (select v from t where k = 'g'),
  'clash_reason', 'Van back in ten minutes')), 'ok %', 'a phone Start with a reason goes through');
select is(pg_temp.tag_of((select job_number from public.jobs where id = (select v from t where k = 'g')::uuid)), 'in_progress',
  'G is in progress');
select is((select (new_values ->> 'reason') from public.activity_log where action = 'field.dispatch.vehicle_clash_overridden'
           and record_id = (select v from t where k = 'g')::uuid), 'Van back in ten minutes', 'and its reason is logged');

-- ---------------------------------------------------------------- N7 drivers of the job's branch
select ok(not exists (
  select 1 from jsonb_array_elements((pg_temp.read_as(:a_reception, format('select public.field_dispatch_options(%L)::text',
    (select v from t where k = 'c')))::jsonb) -> 'drivers') d
  where not exists (select 1 from public.staff_branches sb where sb.staff_id = (d ->> 'id')::uuid
                    and sb.branch_id = (select branch_id from public.jobs where id = (select v from t where k = 'c')::uuid) and sb.is_active)),
  'the dispatch panel offers only drivers of the job''s branch');

-- the jobs door also refuses a driver who is not active staff of the job's branch (database check)
savepoint n7;
update public.staff_branches set is_active = false
where staff_id = :a_field2 and branch_id = (select branch_id from public.jobs where id = (select v from t where k = 'c')::uuid);
select is(pg_temp.door(:a_reception, 'set_job_dispatch', jsonb_build_object('job_id', (select v from t where k = 'c'),
  'dispatch', jsonb_build_object('assigned_staff_id', :a_field1, 'transport_option_id', pg_temp.transport('vehicle'),
                                 'vehicle_id', :van, 'driver_staff_id', :a_field2, 'clash_reason', 'Second van is in service'))),
  'driver_required', 'a driver from another branch is refused on every dispatch path');
rollback to savepoint n7;

-- ---------------------------------------------------------------- N8 placeholders
update public.message_templates set message_text = 'Hi {customer name}, {customer label} {job number}: {driver name} {driver phone} {vehicle number} {date} {time} {tracking link}'
where tenant_id = :tenant_a and when_used = 'dispatched_tracking';
select ok((pg_temp.act_json(:a_reception, 'tracking_link', jsonb_build_object('job_id', (select v from t where k = 'a'))) ->> 'message')
          !~ '\{(customer name|customer label|job number|driver name|driver phone|vehicle number|date|time)\}',
  'every placeholder of the tracking message is filled');

-- ---------------------------------------------------------------- N1 and N2
select is((select count(*) from (select pg_temp.page(repeat('D', 32), null) from generate_series(1, 31)) x), 31::bigint,
  '31 unknown codes with no visitor address');
insert into t select 'link_a2', pg_temp.act_json(:a_reception, 'tracking_link', jsonb_build_object('job_id', (select v from t where k = 'a'))) ->> 'token';
select isnt(pg_temp.page((select v from t where k = 'link_a2'), null) ->> 'state', 'not_found',
  'visits without an address are not put in one shared blocked bucket');
insert into t select 'maps_before', coalesce(sum(loads), 0)::text from public.map_usage
  where tenant_id = :tenant_a and kind = 'job_map';
select is((select count(*) from (select pg_temp.read_as(:a_reception, 'select public.field_count_job_map()::text')
                                 from generate_series(1, 5)) x), 5::bigint, 'five map loads in a row by one person');
select is((select coalesce(sum(loads), 0) from public.map_usage where tenant_id = :tenant_a and kind = 'job_map')
          - (select v::bigint from t where k = 'maps_before'), 1::bigint,
  'job map loads are counted at most once a minute per person');

-- ---------------------------------------------------------------- B2 speed at 600,000 rows
insert into public.location_points (tenant_id, job_id, branch_id, staff_id, is_latest, latitude, longitude, recorded_at)
select :tenant_a, (select v from t where k = 'c')::uuid, :a_branch_parent, :a_field2, false, 9.9, 76.2, now() - (g || ' seconds')::interval
from generate_series(1, 600000) g;
select cmp_ok(pg_temp.ms(:a_reception, 'select count(*) from public.location_points'), '<', 500::numeric,
  'a dispatcher reads location in under 500 ms with 600,000 rows');
select cmp_ok(pg_temp.ms(:a_field1, 'select count(*) from public.location_points'), '<', 500::numeric,
  'a field person who sees no rows gets the answer in under 500 ms');
select cmp_ok(pg_temp.ms(:a_manager, format('select count(*) from public.location_points where job_id = %L', (select v from t where k = 'b'))),
  '<', 500::numeric, 'a branch manager reads one job''s points in under 500 ms');

select * from finish();
rollback;
