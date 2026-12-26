-- Field module (Phase 1 section 8, step 7): field staff screens' reads, dispatch with the vehicle
-- clash rule, Start job, location recording (latest point only, history only with setting AND
-- consent, nothing before Start or after Completed), tracking links (hash only, never for an
-- external driver, replaced by a newer link), the public tracking page (only allowed fields; a
-- count for other orders on the run; complete/cancelled message), the 30-day clean-up, and the
-- server-only entry that logs the visitor address. Separation for the three tables runs in
-- 10_separation; this file adds the role and rule checks.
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

-- ---------------------------------------------------------------- what users may call
select ok(not has_function_privilege('authenticated', 'public.field_action(uuid, inet, text, jsonb)', 'execute'),
  'signed-in users cannot call the field action entry directly (server only)');
select ok(not has_function_privilege('authenticated', 'public.tracking_page(text, inet, boolean)', 'execute')
          and not has_function_privilege('anon', 'public.tracking_page(text, inet, boolean)', 'execute'),
  'nobody but the server reads the tracking page');
select ok(not has_function_privilege('authenticated', 'app.field_record_location(numeric, numeric, integer, timestamptz)', 'execute'),
  'signed-in users cannot record a location except through the server entry');
select is(pg_temp.read_as(:a_field2, $$select count(*) from public.location_points where false$$), '0',
  'field staff may read location rows (their own)');
select is(pg_temp.read_as(:a_reception, $$select token_hash::text from public.tracking_links limit 1$$), 'error 42501',
  'nobody signed in can read a tracking link''s hash');
select is(pg_temp.read_as(:a_owner,
  $$insert into public.location_points (tenant_id, job_id, branch_id, staff_id, latitude, longitude, recorded_at)
    select tenant_id, job_id, branch_id, staff_id, 1, 1, now() from public.location_points limit 1 returning 'x'$$),
  'error 42501', 'even the Owner cannot write a location row directly');
select is(pg_temp.read_as(:a_owner, $$update public.map_usage set loads = 0 returning 'x'$$), 'error 42501',
  'nobody signed in can change the map counter');

-- ---------------------------------------------------------------- field home and job view
select ok((select count(*) from jsonb_array_elements((pg_temp.read_as(:a_field2, 'select public.field_home()::text')::jsonb) -> 'upcoming') x
           where x ->> 'job_number' = 'LS-000001') = 1,
  'the assigned person sees the job on their phone home');
select ok((select x ?& array['pin_code', 'location_source']
                  and x ->> 'location_source' is not distinct from a.location_source
                  and x ->> 'pin_code' is not distinct from a.pin_code
           from jsonb_array_elements((pg_temp.read_as(:a_field2, 'select public.field_home()::text')::jsonb) -> 'upcoming') x
           join public.jobs j on j.id = (x ->> 'id')::uuid
           left join public.customer_addresses a on a.id = j.address_id
           where x ->> 'job_number' = 'LS-000001'),
  'and the phone is told whether the place is exact or only the pin code area');
select is(jsonb_array_length((pg_temp.read_as(:a_field1, 'select public.field_home()::text')::jsonb) -> 'upcoming'), 0,
  'field staff not on a job do not see it');
select ok(pg_temp.read_as(:b_field, 'select public.field_home()::text')::jsonb::text not like '%LS-000001%',
  'another company''s field staff never see the job');
select is(pg_temp.read_as(:a_field1, format('select public.field_job(%L)::text', pg_temp.job('LS-000001'))), 'error not_found',
  'the field job view is refused to someone not on the team');
select is(pg_temp.read_as(:a_field2, format('select public.field_job(%L) -> ''customer'' ->> ''mobile''', pg_temp.job('LS-000001'))),
  '+919811100001', 'with contact sharing on, the field person sees the customer''s number');
update public.tenant_settings set is_contact_sharing_on = false where tenant_id = :tenant_a;
select is(pg_temp.read_as(:a_field2, format('select public.field_job(%L) -> ''customer'' ->> ''mobile''', pg_temp.job('LS-000001'))),
  null, 'with contact sharing off, the number is not sent to the phone at all');
update public.tenant_settings set is_contact_sharing_on = true where tenant_id = :tenant_a;
select is(pg_temp.read_as(:a_field2, format('select public.field_job(%L) -> ''can'' ->> ''start''', pg_temp.job('LS-000001'))), 'true',
  'the assigned person is offered Start job');
select is(pg_temp.read_as(:a_field2, format('select public.field_job(%L) -> ''can'' ->> ''record_location''', pg_temp.job('LS-000001'))), 'false',
  'no location recording before Start job');

-- ---------------------------------------------------------------- location before Start job
delete from public.location_points where job_id = pg_temp.job('LS-000001');
select is(pg_temp.loc(:a_field2, 9.95), 'ok {"stored": 0}', 'a point sent before Start job is not stored');
select is((select count(*) from public.location_points where job_id = pg_temp.job('LS-000001')), 0::bigint,
  'no location is stored before Start job (acceptance 8.6)');

-- ---------------------------------------------------------------- dispatch and the vehicle clash
select is(pg_temp.act(:a_field1, 'dispatch', jsonb_build_object('job_id', pg_temp.job('LS-000001'),
  'dispatch', jsonb_build_object('assigned_staff_id', :a_field2, 'transport_option_id', pg_temp.transport('bike')))),
  'not_found', 'field staff cannot dispatch (they cannot even see a job that is not theirs)');
select is(pg_temp.read_as(:a_field1, format('select public.field_dispatch_options(%L)::text', pg_temp.job('LS-000001'))),
  'error not_found', 'the dispatch panel is refused to someone who cannot see or dispatch the job');

insert into t values ('job1', pg_temp.new_ls_job('9811100101'));
insert into t values ('job2', pg_temp.new_ls_job('9811100102'));
select alike(pg_temp.act(:a_reception, 'dispatch', jsonb_build_object('job_id', (select v from t where k = 'job1'),
  'dispatch', jsonb_build_object('assigned_staff_id', :a_field1, 'transport_option_id', pg_temp.transport('vehicle'),
                                 'vehicle_id', :van, 'driver_staff_id', :a_field2))),
  'ok %"stage_tag": "dispatched"%', 'reception dispatches a job with the van; it moves to Dispatched');
select is(pg_temp.act(:a_reception, 'dispatch', jsonb_build_object('job_id', (select v from t where k = 'job2'),
  'dispatch', jsonb_build_object('assigned_staff_id', :a_field1, 'transport_option_id', pg_temp.transport('vehicle'),
                                 'vehicle_id', :van, 'driver_staff_id', :a_field2))),
  'vehicle_clash', 'the same van on a second job needs a reason (acceptance 8.6)');
select ok((pg_temp.read_as(:a_reception, format('select public.field_dispatch_options(%L)::text', (select v from t where k = 'job2')))::jsonb
           -> 'vehicles' -> 0 ->> 'out_on_job') is not null,
  'the dispatch panel shows which job the van is already out on');
select alike(pg_temp.act(:a_reception, 'dispatch', jsonb_build_object('job_id', (select v from t where k = 'job2'),
  'clash_reason', 'Van does both on one round',
  'dispatch', jsonb_build_object('assigned_staff_id', :a_field1, 'transport_option_id', pg_temp.transport('vehicle'),
                                 'vehicle_id', :van, 'driver_staff_id', :a_field2))),
  'ok %', 'with a reason the clash can be overridden');
select is((select count(*) from public.activity_log where action = 'field.dispatch.vehicle_clash_overridden'
           and record_id = (select v from t where k = 'job2')::uuid and new_values ->> 'reason' = 'Van does both on one round'
           and ip_address = '198.18.0.10'::inet), 1::bigint,
  'the override and its reason are logged, with the visitor''s verified address');
select is((select count(*) from public.notifications where event_key = 'field.vehicle_clash_overridden'
           and recipient_staff_id = :a_manager), 1::bigint, 'the branch manager gets a bell for the override');

-- ---------------------------------------------------------------- Start job, location, history
select is(pg_temp.act(:a_verifier, 'start', jsonb_build_object('job_id', (select v from t where k = 'job1'))), 'not_found',
  'someone not on the job cannot tap Start job');
select alike(pg_temp.act(:a_field1, 'start', jsonb_build_object('job_id', (select v from t where k = 'job1'))),
  'ok %"stage_tag": "in_progress"%', 'the assigned person starts the job');
select is(pg_temp.act(:a_field1, 'start', jsonb_build_object('job_id', (select v from t where k = 'job1'))), 'stage_invalid',
  'a second tap on Start job changes nothing');
select is(pg_temp.loc(:a_field1, 9.951), 'ok {"stored": 0}',
  'with a company driver on the job, the assigned staff''s phone is not the one tracked');
select is(pg_temp.loc(:a_field2, 9.951), 'ok {"stored": 1}', 'the driver''s phone records the point after Start job');
select is(pg_temp.loc(:a_field2, 9.952), 'ok {"stored": 0}', 'a second point within 8 seconds is skipped');
select is(pg_temp.loc(:a_field2, 9.953, now() + interval '30 seconds'), 'ok {"stored": 1}', 'a later point is stored');
select is((select count(*) from public.location_points where job_id = (select v from t where k = 'job1')::uuid), 1::bigint,
  'with history off, only one location row exists per job (acceptance 8.6)');
select is((select latitude from public.location_points where job_id = (select v from t where k = 'job1')::uuid), 9.953::numeric,
  'the one row holds the latest point');
select is(pg_temp.loc(:a_field2, 95), 'location_invalid', 'impossible coordinates are refused');

update public.tenant_settings set is_location_history_kept = true where tenant_id = :tenant_a;
select is(pg_temp.loc(:a_field2, 9.954, now() + interval '45 seconds'), 'ok {"stored": 1}', 'company keeps history, no consent yet');
select is((select count(*) from public.location_points where job_id = (select v from t where k = 'job1')::uuid), 1::bigint,
  'without the person''s consent there is still only the latest point');
update public.staff_profiles set has_location_history_consent = true where id = :a_field2;
select is(pg_temp.loc(:a_field2, 9.955, now() + interval '55 seconds'), 'ok {"stored": 1}', 'company setting and consent both on');
select is((select count(*) from public.location_points where job_id = (select v from t where k = 'job1')::uuid and not is_latest), 1::bigint,
  'with setting and consent, history rows are kept');
update public.staff_profiles set has_location_history_consent = false where id = :a_field2;
update public.tenant_settings set is_location_history_kept = false where tenant_id = :tenant_a;

select is(pg_temp.read_as(:a_field1, format('select count(*) from public.location_points where job_id = %L', (select v from t where k = 'job1'))),
  '0', 'field staff do not see another person''s location');
select is(pg_temp.read_as(:a_reception, format('select count(*) from public.location_points where job_id = %L and is_latest', (select v from t where k = 'job1'))),
  '1', 'a dispatcher of the branch sees the latest point (job map)');
select is(pg_temp.read_as(:a_verifier, format('select count(*) from public.location_points where job_id = %L', (select v from t where k = 'job1'))),
  '0', 'staff who neither dispatch nor manage the branch do not see location');
select is((select count(*) from public.activity_log where record_type = 'location_points'
           or (new_values ? 'latitude' and action like 'field.%')), 0::bigint,
  'coordinates never enter the activity log');

-- ---------------------------------------------------------------- tracking links and the page
insert into t select 'link1', pg_temp.act_json(:a_reception, 'tracking_link', jsonb_build_object('job_id', (select v from t where k = 'job1'))) ->> 'token';
select ok((select v from t where k = 'link1') ~ '^[A-Za-z0-9_-]{43}$', 'the link code is 43 characters (32 random bytes)');
select is((select count(*) from public.tracking_links where token_hash = extensions.digest((select v from t where k = 'link1'), 'sha256')
           and revoked_at is null), 1::bigint, 'only the hash of the code is stored');
select is((select count(*) from public.tracking_links l where l.job_id = (select v from t where k = 'job1')::uuid
           and position(convert_to((select v from t where k = 'link1'), 'UTF8') in l.token_hash) > 0), 0::bigint,
  'the code itself is nowhere in the table');
select alike((pg_temp.act_json(:a_reception, 'tracking_link', jsonb_build_object('job_id', (select v from t where k = 'job1'))) ->> 'message'),
  '%Field Test%', 'the WhatsApp message comes from the Dispatched template, filled in');
select is(pg_temp.page((select v from t where k = 'link1')) ->> 'state', 'not_found', 'a newer link replaces the older one');
insert into t select 'link1b', pg_temp.act_json(:a_reception, 'tracking_link', jsonb_build_object('job_id', (select v from t where k = 'job1'))) ->> 'token';

insert into t select 'page1', pg_temp.page((select v from t where k = 'link1b'))::text;
select is((select v::jsonb ->> 'state' from t where k = 'page1'), 'live', 'the started order shows the live map');
-- DL-5415: the page prints its times on the branch's clock, whatever phone opens it.
select is((select concat_ws(' ', v::jsonb ->> 'time_zone', v::jsonb ->> 'time_format') from t where k = 'page1'),
  (select concat_ws(' ', time_zone, time_format) from public.tenant_settings where tenant_id = :tenant_a),
  'the page gets the company''s time zone and clock');
update public.branches set uses_own_format = true, override_time_zone = 'Asia/Dubai', override_time_format = '24h'
where tenant_id = :tenant_a and id = (select branch_id from public.jobs where id = (select v from t where k = 'job1')::uuid);
select is((select concat_ws(' ', x ->> 'time_zone', x ->> 'time_format') from pg_temp.page((select v from t where k = 'link1b')) x),
  'Asia/Dubai 24h', 'a branch with its own time zone and clock sends its own');
update public.branches set uses_own_format = false, override_time_zone = null, override_time_format = null
where tenant_id = :tenant_a and id = (select branch_id from public.jobs where id = (select v from t where k = 'job1')::uuid);
select is((select v::jsonb -> 'point' ->> 'latitude' from t where k = 'page1'), '9.955000', 'the page shows the driver''s latest point');
-- DL-6218: the middle of a pin code area is never given as the address itself, here or on the dispatch page.
create function pg_temp.dest_as(p_source text) returns text language plpgsql as $$
declare v_was text; v text; v_job uuid := (select t.v from t where k = 'job1')::uuid;
begin
  select a.location_source into v_was from public.customer_addresses a join public.jobs j on j.address_id = a.id where j.id = v_job;
  alter table public.customer_addresses disable trigger user;
  update public.customer_addresses a set location_source = p_source from public.jobs j where j.address_id = a.id and j.id = v_job;
  v := concat_ws(' ', pg_temp.page((select t.v from t where k = 'link1b')) #>> '{destination,is_area}',
    pg_temp.read_as('d1c00000-0000-4000-8000-000000000003', format('select public.field_dispatch_options(%L)::text', v_job))::jsonb #>> '{destination,is_area}');
  update public.customer_addresses a set location_source = v_was from public.jobs j where j.address_id = a.id and j.id = v_job;
  alter table public.customer_addresses enable trigger user;
  return v;
end;
$$;
select is(pg_temp.dest_as('pincode_centre'), 'true true', 'only the pin code is known: both maps are told it is an area');
select is(pg_temp.dest_as('pin'), 'false false', 'a place somebody marked is the address');
select ok((select (array(select jsonb_object_keys(v::jsonb)) <@ array['state', 'branch', 'job_number', 'address', 'destination',
                                                                       'point', 'others', 'driver', 'time_zone', 'time_format'])
           from t where k = 'page1'), 'the page carries only the allowed fields');
select ok((select v not like '%9811100101%' and v not like '%Field Test%' from t where k = 'page1'),
  'the page never shows the customer''s name or number');
select is((select v::jsonb ->> 'branch' from t where k = 'page1'), (select trade_name from public.branches where id = :a_branch_parent),
  'the page shows the branch trade name as text');
select is((select v::jsonb -> 'driver' ->> 'vehicle_number' from t where k = 'page1'), 'KL 07 AB 1234',
  'with contact sharing on, the driver''s details and vehicle number show');
update public.tenant_settings set is_contact_sharing_on = false where tenant_id = :tenant_a;
select is(pg_temp.page((select v from t where k = 'link1b')) -> 'driver', 'null'::jsonb, 'with contact sharing off, no driver details');
update public.tenant_settings set is_contact_sharing_on = true where tenant_id = :tenant_a;

-- Technician card (Phase 3 step 11, DL-963): the role and the picture of the person on the link.
create function pg_temp.photo(p_token text) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform set_config('role', 'service_role', true);
  v := public.tracking_staff_photo(p_token);
  perform set_config('role', 'none', true);
  return v;
end;
$$;
select is((select v::jsonb -> 'driver' ->> 'role' from t where k = 'page1'),
          (select r.name from public.staff_profiles sp join public.roles r on r.id = sp.role_id where sp.id = :a_field2),
          'the card shows the driver''s role');
select is((select v::jsonb -> 'driver' ->> 'has_photo' from t where k = 'page1'), 'false', 'no picture yet');
select is(pg_temp.photo((select v from t where k = 'link1b')), null, 'no picture to fetch');
insert into public.staff_photos (tenant_id, staff_id, mime_type, image)
values (:tenant_a, :a_field2, 'image/jpeg', '\xffd8ff'::bytea || decode(repeat('00', 200), 'hex'));
select is(pg_temp.page((select v from t where k = 'link1b')) -> 'driver' ->> 'has_photo', 'true', 'the page says a picture exists');
select is(pg_temp.photo((select v from t where k = 'link1b')) ->> 'mime_type', 'image/jpeg', 'the live link fetches the picture');
select is(pg_temp.photo((select v from t where k = 'link1')), null, 'an older, replaced link cannot');
select is(pg_temp.photo('A' || repeat('b', 30)), null, 'a made-up code cannot');
select is(pg_temp.photo(null), null, 'nor no code');
create temp table started_keep as select id, started_at from public.jobs where id in (select (v)::uuid from t where k in ('job1'));
update public.jobs set started_at = now() - interval '13 hours' where id in (select id from started_keep);
select is(pg_temp.photo((select v from t where k = 'link1b')), null,
  'after the 12-hour cutoff of an in-progress order the picture is not given, like the page');
update public.jobs j set started_at = k.started_at from started_keep k where j.id = k.id;
update public.tenant_settings set is_contact_sharing_on = false where tenant_id = :tenant_a;
select is(pg_temp.photo((select v from t where k = 'link1b')), null, 'with driver details off the picture is not given');
select is(pg_temp.page((select v from t where k = 'link1b')) -> 'driver', 'null'::jsonb, 'and the card is not on the page');
update public.tenant_settings set is_contact_sharing_on = true where tenant_id = :tenant_a;
select ok((select loads from public.map_usage where tenant_id = :tenant_a and used_on = app.tenant_today(:tenant_a) and kind = 'tracking_page') >= 1,
  'map loads of the tracking page are counted for the company');

-- Two orders on one run (acceptance 8.6): job 2 is dispatched to the same driver; job 1 is in progress.
insert into t select 'link2', pg_temp.act_json(:a_reception, 'tracking_link', jsonb_build_object('job_id', (select v from t where k = 'job2'))) ->> 'token';
insert into t select 'page2', pg_temp.page((select v from t where k = 'link2'))::text;
select is((select v::jsonb ->> 'state' from t where k = 'page2'), 'waiting', 'the second customer sees the waiting message, not the map');
select is((select v::jsonb ->> 'others' from t where k = 'page2'), '1', 'with the count of other orders on the way');
select ok((select v::jsonb -> 'point' = 'null'::jsonb and v::jsonb -> 'destination' = 'null'::jsonb
                  and v not like '%7 Field Road%9811100101%' from t where k = 'page2'),
  'no location and no other customer''s details on the waiting page');
select alike(pg_temp.act(:a_field1, 'start', jsonb_build_object('job_id', (select v from t where k = 'job2'))),
  'ok %', 'the field person taps Deliver this order / Start job for the second order');
-- One transaction has one clock; the second order is started a moment later in real life.
update public.jobs set started_at = now() + interval '1 second' where id = (select v from t where k = 'job2')::uuid;
select is(pg_temp.page((select v from t where k = 'link2')) ->> 'state', 'live', 'now the second customer sees the map');

-- Never for an external driver.
insert into t values ('job3', pg_temp.new_ls_job('9811100103'));
select alike(pg_temp.act(:a_reception, 'dispatch', jsonb_build_object('job_id', (select v from t where k = 'job3'),
  'dispatch', jsonb_build_object('transport_option_id', pg_temp.transport('external'), 'external_driver_id', :ext_driver))),
  'ok %"link_allowed": false%', 'an external-driver job is dispatched without a tracking link');
select is(pg_temp.act(:a_reception, 'tracking_link', jsonb_build_object('job_id', (select v from t where k = 'job3'))), 'external_driver',
  'a tracking link is not created for an external driver (acceptance 8.6)');

-- Unknown codes, then the address limit.
select is(pg_temp.page('short') ->> 'state', 'not_found', 'a malformed code shows nothing');
select is(pg_temp.page(repeat('A', 32)) ->> 'state', 'not_found', 'an unknown code shows nothing');
select is(pg_temp.page(repeat('B', 32), '198.18.9.9') ->> 'state', 'not_found', 'miss 1 from one address');
select is((select count(*) from (select pg_temp.page(repeat('C', 32), '198.18.9.9') from generate_series(1, 29)) x), 29::bigint,
  '29 more misses from the same address');
select is(pg_temp.page((select v from t where k = 'link2'), '198.18.9.9') ->> 'state', 'not_found',
  'after 30 misses in 15 minutes that address sees nothing, even with a real code');
select is(pg_temp.page((select v from t where k = 'link2'), '198.18.9.10') ->> 'state', 'live', 'other addresses are not affected');

-- ---------------------------------------------------------------- completion and the end of tracking
-- Completion needs the money settled (money module, Phase 1 section 7.6).
select pg_temp.money_settle(:a_field1, (select v from t where k = 'job1')::uuid);
select alike(pg_temp.act(:a_field1, 'complete', jsonb_build_object('job_id', (select v from t where k = 'job1'), 'proof_note', 'Handed over at the door')),
  'ok %', 'the assigned person completes from the phone');
select is((select proof_note from public.jobs where id = (select v from t where k = 'job1')::uuid), 'Handed over at the door',
  'the proof note is saved with the completion');
insert into t select 'page3', pg_temp.page((select v from t where k = 'link1b'))::text;
select is((select v::jsonb ->> 'state' from t where k = 'page3'), 'completed', 'the link shows "complete" after Completed (acceptance 8.6)');
select is((select array(select jsonb_object_keys(v::jsonb) order by 1) from t where k = 'page3'), array['branch', 'state'],
  'a completed order''s page shows nothing but the branch name');
select is(pg_temp.loc(:a_field2, 9.96, now() + interval '70 seconds'), 'ok {"stored": 1}',
  'the driver''s phone still sends for the second order in progress');
select is((select latitude from public.location_points where job_id = (select v from t where k = 'job1')::uuid and is_latest), 9.955::numeric,
  'no location is stored for a job after Completed (acceptance 8.6)');

-- Cancelled.
select is(pg_temp.door(:a_reception, 'cancel_job', jsonb_build_object('job_id', (select v from t where k = 'job2'), 'reason', 'customer_cancelled')),
  'cancelled', 'reception cancels the second order');
select is(pg_temp.page((select v from t where k = 'link2'), '198.18.9.10') ->> 'state', 'cancelled', 'the link then shows "cancelled"');
select is(pg_temp.loc(:a_field2, 9.97, now() + interval '90 seconds'), 'ok {"stored": 0}', 'location recording stops on cancel');

-- The company's completion rule (DL-012): assigned only.
insert into t values ('job4', pg_temp.new_ls_job('9811100104'));
select alike(pg_temp.act(:a_reception, 'dispatch', jsonb_build_object('job_id', (select v from t where k = 'job4'),
  'dispatch', jsonb_build_object('assigned_staff_id', :a_field1, 'transport_option_id', pg_temp.transport('bike')))), 'ok %',
  'job 4 dispatched to field staff 1');
select is(pg_temp.act(:a_field2, 'complete', jsonb_build_object('job_id', (select v from t where k = 'job4'))), 'not_found',
  'someone not on the job''s team cannot complete it from the phone');
update public.tenant_settings set is_completion_assigned_only = true where tenant_id = :tenant_a;
select is(pg_temp.read_as(:a_field1, format('select public.field_job(%L) -> ''can'' ->> ''complete''', (select v from t where k = 'job4'))),
  'true', 'with "assigned only" on, the assigned person may complete');
update public.tenant_settings set is_completion_assigned_only = false where tenant_id = :tenant_a;

-- ---------------------------------------------------------------- the 30-day clean-up
update public.location_points set recorded_at = now() - interval '31 days' where job_id = (select v from t where k = 'job1')::uuid;
-- The history row was already deleted when consent was withdrawn above (review S3), so only the
-- latest point is left to clean up.
select is((select app.run_location_retention()), 1, 'the nightly run deletes location older than 30 days');
select is((select count(*) from public.location_points where job_id = (select v from t where k = 'job1')::uuid), 0::bigint,
  'nothing of that job''s location is left');
-- Since Phase 3 step 16 the run writes one summary per company (DL-1705).
select is((select (new_values ->> 'location_rows_deleted')::int from public.activity_log where action = 'platform.retention.run'
           and tenant_id = :tenant_a order by created_at desc limit 1), 1, 'the run logs how many rows it deleted (no coordinates)');
select is((select app.run_location_retention()), 0, 'a second run finds nothing to do');
select ok(exists (select 1 from cron.job where jobname = 'homedesk-retention-cleanup'), 'the clean-up is scheduled nightly');

select * from finish();
rollback;
