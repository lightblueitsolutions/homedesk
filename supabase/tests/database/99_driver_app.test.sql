-- Android driver app (DL-4200..4212, cards TC-P12M1-01..04): the upload pass, the upload door, the
-- trail table's rights, separation, the history rules and the clean-up.
begin;
\ir _fixtures.psql

select no_plan();

create temp table t (k text primary key, v text);
grant all on t to authenticated, service_role;

create function pg_temp.transport(p_kind text) returns uuid
language sql as $$
  select id from public.transport_options where tenant_id = 'd1000000-0000-4000-8000-000000000000'
    and case p_kind when 'bike' then not needs_driver and not is_external
                    when 'vehicle' then needs_driver
                    else is_external end
  order by sort_order limit 1
$$;

-- A new Lab sample collection job recorded by reception (as 81_field_review_fixes).
create function pg_temp.new_ls_job(p_mobile text) returns uuid
language plpgsql as $$
declare v jsonb; v_session uuid := gen_random_uuid();
begin
  insert into app_auth.sessions (session_id, user_id, kind, tenant_id, staff_id, needs_code)
  select v_session, sp.user_id, 'staff', sp.tenant_id, sp.id, false
  from public.staff_profiles sp where sp.id = 'd1c00000-0000-4000-8000-000000000003';
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform set_config('role', 'service_role', true);
  v := public.jobs_action(v_session, '198.51.100.80'::inet, 'create_first_entry', jsonb_build_object('entry',
    jsonb_build_object(
      'branch_id', 'd1b00000-0000-4000-8000-000000000001',
      'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000002'),
      'mobile', p_mobile, 'customer_name', 'Driver App Test', 'order_source', 'phone', 'needs_text', 'Driver app test',
      'new_address', jsonb_build_object('address_text', '7 Field Road', 'pin_code', '682020',
                                        'map_link', 'https://www.google.com/maps?q=9.96,76.29'))));
  perform set_config('role', 'none', true);
  return (v -> 'data' -> 'jobs' -> 0 ->> 'id')::uuid;
end;
$$;

-- public.field_action as the server runs it. Returns 'ok ...' or the rule key.
create function pg_temp.act(p_user uuid, p_action text, p_payload jsonb) returns text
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
    v_out := public.field_action(v_session, '198.18.0.10', p_action, p_payload);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  return 'ok ' || coalesce(v_out::text, '');
end;
$$;

-- Asks for an upload pass in the given session (as the server route does). Returns the pass, or
-- 'error <key>'.
create function pg_temp.pass(p_session uuid, p_job uuid) returns text
language plpgsql as $$
declare v jsonb; v_hint text; v_state text;
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform set_config('role', 'service_role', true);
  begin
    v := public.driver_app_action(p_session, '198.18.0.11', 'issue_pass', jsonb_build_object('job_id', p_job));
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return 'error ' || coalesce(nullif(v_hint, ''), v_state);
  end;
  perform set_config('role', 'none', true);
  return v ->> 'pass';
end;
$$;

-- A new live session of the user; returns its id.
create function pg_temp.session(p_user uuid) returns uuid
language plpgsql as $$
declare v uuid := gen_random_uuid();
begin
  insert into app_auth.sessions (session_id, user_id, kind, tenant_id, staff_id, needs_code)
  select v, sp.user_id, 'staff', sp.tenant_id, sp.id, false from public.staff_profiles sp where sp.user_id = p_user;
  return v;
end;
$$;

-- The phone's upload, as the server route runs it (server key). Returns the answer or 'error <key>'.
create function pg_temp.up(p_pass text, p_points jsonb) returns jsonb
language plpgsql as $$
declare v jsonb; v_hint text; v_state text;
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform set_config('role', 'service_role', true);
  begin
    v := public.driver_app_upload(p_pass, p_points);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return jsonb_build_object('error', coalesce(nullif(v_hint, ''), v_state));
  end;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

create function pg_temp.pt(p_id uuid, p_lat numeric, p_at timestamptz) returns jsonb
language sql as $$
  select jsonb_build_object('id', p_id, 'latitude', p_lat, 'longitude', 76.28, 'accuracy_m', 9, 'recorded_at', p_at)
$$;

-- Runs a statement as a signed-in user; returns 'ok <value>' or 'error <sqlstate>'.
create function pg_temp.as_user(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql into v;
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return 'error ' || v_state;
  end;
  perform set_config('role', 'none', true);
  return 'ok ' || coalesce(v, '');
end;
$$;

-- ------------------------------------------------------------------ setup: a job in progress
insert into t values ('job', pg_temp.new_ls_job('9811100301'));
select alike(pg_temp.act(:a_reception, 'dispatch', jsonb_build_object('job_id', (select v from t where k = 'job'),
  'dispatch', jsonb_build_object('assigned_staff_id', :a_field1, 'transport_option_id', pg_temp.transport('bike')))),
  'ok %', 'job dispatched to field staff 1 on a bike (they are the tracked person)');
insert into t values ('idle_job', pg_temp.new_ls_job('9811100302'));
select alike(pg_temp.act(:a_reception, 'dispatch', jsonb_build_object('job_id', (select v from t where k = 'idle_job'),
  'dispatch', jsonb_build_object('assigned_staff_id', :a_field1, 'transport_option_id', pg_temp.transport('bike')))),
  'ok %', 'a second job, dispatched but not started');

insert into t values ('s1', pg_temp.session(:a_field1));
select is(pg_temp.pass((select v from t where k = 's1')::uuid, (select v from t where k = 'job')::uuid),
  'error not_tracking', 'no pass before the job is started');
select alike(pg_temp.act(:a_field1, 'start', jsonb_build_object('job_id', (select v from t where k = 'job'))), 'ok %', 'job started');

-- ------------------------------------------------------------------ TC-P12M1-02 the pass
insert into t select 'pass', pg_temp.pass((select v from t where k = 's1')::uuid, (select v from t where k = 'job')::uuid);
select alike((select v from t where k = 'pass'), '%.%', 'the tracked person gets a pass for the job in progress');
select unalike((select v from t where k = 'pass'), 'error%', 'the pass is not a refusal');
select is(pg_temp.pass(pg_temp.session(:a_field2), (select v from t where k = 'job')::uuid), 'error not_tracking',
  'someone who is not the tracked person gets no pass');
select is(pg_temp.pass((select v from t where k = 's1')::uuid, (select v from t where k = 'idle_job')::uuid), 'error not_tracking',
  'no pass for a job that is not in progress');
select is(pg_temp.pass(pg_temp.session(:b_field), (select v from t where k = 'job')::uuid), 'error not_tracking',
  'another company''s person gets no pass for this job');
select is((select count(*)::int from public.activity_log where action = 'field.driver_app.tracking_started'
           and record_id = (select v from t where k = 'job')::uuid), 1, 'starting tracking is in the activity log');
select is((select count(*)::int from public.activity_log where action = 'field.driver_app.tracking_started'
           and (coalesce(old_values::text, '') ~ 'latitude' or coalesce(new_values::text, '') ~ 'latitude')), 0, 'with no coordinates in the activity log');

-- Signed-in browsers cannot call either door; only the server key can.
select is(pg_temp.as_user(:a_field1, $$select public.driver_app_action(gen_random_uuid(), null, 'issue_pass', '{}')::text$$),
  'error 42501', 'a signed-in browser cannot ask for a pass directly');
select is(pg_temp.as_user(:a_field1, $$select public.driver_app_upload('x.y', '[]')::text$$),
  'error 42501', 'a signed-in browser cannot upload directly');
select ok(not has_function_privilege('anon', 'public.driver_app_upload(text, jsonb)', 'execute'), 'visitors cannot upload');

-- ------------------------------------------------------------------ TC-P12M1-03 uploads
update public.tenant_settings set is_location_history_kept = false where tenant_id = :tenant_a;
select is(pg_temp.up((select v from t where k = 'pass'), jsonb_build_array(
    pg_temp.pt('00000000-0000-4000-8000-0000000000a1', 9.91, now() - interval '20 seconds'),
    pg_temp.pt('00000000-0000-4000-8000-0000000000a2', 9.92, now() - interval '10 seconds'))) - 'trail_kept',
  '{"saved": 0, "skipped": 0, "accepted": 2, "job_open": true}'::jsonb,
  'history off: points are accepted but the trail is not kept');
select is((select latitude from public.location_points where job_id = (select v from t where k = 'job')::uuid and is_latest),
  9.920000::numeric, 'the job''s latest point moves (dispatch map and customer link keep working)');
select is((select count(*)::int from public.driver_location_points where job_id = (select v from t where k = 'job')::uuid), 0,
  'no trail rows while history is off');

update public.tenant_settings set is_location_history_kept = true where tenant_id = :tenant_a;
update public.staff_profiles set has_location_history_consent = true where user_id = :a_field1;
select is(pg_temp.up((select v from t where k = 'pass'), jsonb_build_array(
    pg_temp.pt('00000000-0000-4000-8000-0000000000b1', 9.93, now() - interval '9 seconds'),
    pg_temp.pt('00000000-0000-4000-8000-0000000000b2', 9.94, now() - interval '5 seconds'),
    pg_temp.pt('00000000-0000-4000-8000-0000000000b3', 9.95, now() - interval '1 second'))),
  '{"saved": 3, "skipped": 0, "accepted": 3, "job_open": true, "trail_kept": true}'::jsonb,
  'history on and consent given: the trail is kept');
select is(pg_temp.up((select v from t where k = 'pass'), jsonb_build_array(
    pg_temp.pt('00000000-0000-4000-8000-0000000000b1', 9.93, now() - interval '9 seconds'),
    pg_temp.pt('00000000-0000-4000-8000-0000000000b2', 9.94, now() - interval '5 seconds'))) ->> 'saved', '0',
  'the same points sent again (weak signal, retry) are saved once');
select is((select count(*)::int from public.driver_location_points where job_id = (select v from t where k = 'job')::uuid), 3,
  'three trail rows');
select is((select count(*)::int from public.driver_location_points where job_id = (select v from t where k = 'job')::uuid
           and created_by = staff_id and staff_id = (select id from public.staff_profiles where user_id = :a_field1)), 3,
  'every row is the sender''s own');
-- An older point arriving late does not move the latest point back.
select is(pg_temp.up((select v from t where k = 'pass'), jsonb_build_array(
    pg_temp.pt('00000000-0000-4000-8000-0000000000c1', 9.80, now() - interval '30 seconds'))) ->> 'saved', '1',
  'a point saved on the phone without signal arrives late and is kept');
select is((select latitude from public.location_points where job_id = (select v from t where k = 'job')::uuid and is_latest),
  9.950000::numeric, 'the latest point does not go back in time');
select is(pg_temp.up((select v from t where k = 'pass'), jsonb_build_array(
    pg_temp.pt('00000000-0000-4000-8000-0000000000d1', 9.80, now() - interval '2 hours'),
    pg_temp.pt('00000000-0000-4000-8000-0000000000d2', 9.80, now() + interval '10 minutes'),
    jsonb_build_object('id', 'not-a-uuid', 'latitude', 9.8, 'longitude', 76.2, 'recorded_at', now()),
    pg_temp.pt('00000000-0000-4000-8000-0000000000d3', 95, now()))) - 'trail_kept',
  '{"saved": 0, "skipped": 4, "accepted": 0, "job_open": true}'::jsonb,
  'points from before the job, from the future, malformed or off the globe are skipped');
select is(pg_temp.up((select v from t where k = 'pass'),
    (select jsonb_agg(pg_temp.pt(gen_random_uuid(), 9.9, now())) from generate_series(1, 121))) ->> 'error',
  'value_invalid', 'at most 120 points per upload');

-- A changed or made-up pass is refused.
select is(pg_temp.up(overlay((select v from t where k = 'pass') placing 'A' from 3 for 1), '[]') ->> 'error',
  'pass_invalid', 'a changed pass is refused');
select is(pg_temp.up('abc.def', '[]') ->> 'error', 'pass_invalid', 'a made-up pass is refused');
-- A pass for a job of another company cannot be made without the key: the signature covers every part.
select is(pg_temp.up(app.driver_app_b64url(convert_to(concat_ws('|', 'v1', :tenant_b, gen_random_uuid(), gen_random_uuid(),
    gen_random_uuid(), floor(extract(epoch from now()))::bigint), 'UTF8')) || '.' || split_part((select v from t where k = 'pass'), '.', 2),
    '[]') ->> 'error', 'pass_invalid', 'a pass naming another company with a borrowed signature is refused');
-- A pass older than 14 hours is refused (signed here with the real key to prove the age rule alone).
select is(pg_temp.up((select p || '.' || app.driver_app_b64url(extensions.hmac(convert_to(p, 'UTF8'), app.driver_app_pass_key(), 'sha256'))
    from (select app.driver_app_b64url(convert_to(concat_ws('|', 'v1', :tenant_a,
      (select id from public.staff_profiles where user_id = :a_field1), (select v from t where k = 'job'),
      (select v from t where k = 's1'), floor(extract(epoch from now() - interval '15 hours'))::bigint), 'UTF8')) as p) x),
    '[]') ->> 'error', 'signed_out', 'a pass older than 14 hours is refused');

-- ------------------------------------------------------------------ TC-P12M1-01 rights and separation
select is(pg_temp.as_user(:a_field1, format($$select count(*)::text from public.driver_location_points where job_id = %L$$,
  (select v from t where k = 'job'))), 'ok 4', 'the driver reads their own trail');
select is(pg_temp.as_user(:a_owner, format($$select count(*)::text from public.driver_location_points where job_id = %L$$,
  (select v from t where k = 'job'))), 'ok 4', 'the Owner reads it');
select is(pg_temp.as_user(:a_field2, format($$select count(*)::text from public.driver_location_points where job_id = %L$$,
  (select v from t where k = 'job'))), 'ok 0', 'another driver of the same company does not');
select is(pg_temp.as_user(:b_owner, $$select count(*)::text from public.driver_location_points where tenant_id = 'd1000000-0000-4000-8000-000000000000'$$),
  'ok 0', 'another company''s Owner reads none of it');
select is(pg_temp.as_user(:a_field1, format($$insert into public.driver_location_points (tenant_id, job_id, branch_id, staff_id,
    client_point_id, latitude, longitude, recorded_at) select tenant_id, job_id, branch_id, staff_id, gen_random_uuid(), 1, 1, now()
    from public.driver_location_points where job_id = %L limit 1 returning 'x'$$, (select v from t where k = 'job'))),
  'error 42501', 'the driver cannot write a point directly, even their own');
select is(pg_temp.as_user(:a_owner, $$update public.driver_location_points set latitude = 1 returning 'x'$$),
  'error 42501', 'nobody can change a point');
select is(pg_temp.as_user(:a_owner, $$delete from public.driver_location_points returning 'x'$$),
  'error 42501', 'nobody can delete a point');
select throws_ok($$update public.driver_location_points set latitude = 1$$, '42501', null,
  'not even the database owner can change a point');
select throws_ok($$truncate public.driver_location_points$$, '42501', null, 'or empty the table');

-- ------------------------------------------------------------------ TC-P12M1-02 sign-out stops it
update app_auth.sessions set revoked_at = now(), revoked_reason = 'idle' where session_id = (select v from t where k = 's1')::uuid;
select is(pg_temp.up((select v from t where k = 'pass'), jsonb_build_array(
    pg_temp.pt('00000000-0000-4000-8000-0000000000e1', 9.96, now()))) ->> 'accepted', '1',
  'going idle with the phone in a pocket does not stop the trip being recorded');
-- Signing out of ONE other device (a laptop) is not signing out of the phone.
insert into t values ('laptop', pg_temp.session(:a_field1));
update app_auth.sessions set revoked_at = now(), revoked_reason = 'signed_out' where session_id = (select v from t where k = 'laptop')::uuid;
select is(pg_temp.up((select v from t where k = 'pass'), jsonb_build_array(
    pg_temp.pt('00000000-0000-4000-8000-0000000000e2', 9.96, now()))) ->> 'accepted', '1',
  'signing out of another device does not stop the phone');
-- Review N1: a phone with no fix yet sends 0,0 (skipped); a rough fix is kept but does not move the pin.
select is(pg_temp.up((select v from t where k = 'pass'), jsonb_build_array(
    jsonb_build_object('id', '00000000-0000-4000-8000-0000000000e4', 'latitude', 0, 'longitude', 0,
                       'accuracy_m', 9, 'recorded_at', now()))) ->> 'skipped', '1', 'a 0,0 point is skipped');
select is(pg_temp.up((select v from t where k = 'pass'), jsonb_build_array(
    jsonb_build_object('id', '00000000-0000-4000-8000-0000000000e5', 'latitude', 9.5, 'longitude', 76.28,
                       'accuracy_m', 2000, 'recorded_at', now()))) ->> 'accepted', '1', 'a rough point is taken');
select isnt((select latitude from public.location_points where job_id = (select v from t where k = 'job')::uuid and is_latest),
  9.500000::numeric, 'but a rough point does not move the map pin');
-- Review B1: "End my other sessions" from a second device, after the phone has gone idle. The real
-- action only re-marks open sessions, so the idle phone row is not touched; the pass must stop anyway.
insert into t values ('laptop2', pg_temp.session(:a_field1));
select set_config('request.jwt.claims', '{"role":"service_role"}', true);
set local role service_role;
select public.sign_in_action((select v from t where k = 'laptop2')::uuid, '198.18.0.12', 'end_my_others', '{}');
reset role;
select is((select revoked_reason from app_auth.sessions where session_id = (select v from t where k = 's1')::uuid), 'idle',
  'the idle phone session is left as it was by "End my other sessions"');
select is(pg_temp.up((select v from t where k = 'pass'), jsonb_build_array(
    pg_temp.pt('00000000-0000-4000-8000-0000000000e3', 9.96, now()))) ->> 'error', 'signed_out',
  '"End my other sessions" still stops the idle phone');

-- The same for Sign out everywhere (another driver: each action leaves its own trace).
select is(app.driver_app_revoked_since(:tenant_a, (select id from public.staff_profiles where user_id = :a_field2),
  :a_field2, now()), false, 'nothing has ended the second driver''s sessions yet');
-- As the server's staff screen does it: the Owner's own session, then the account action.
insert into t values ('owner_s', pg_temp.session(:a_owner));
select set_config('request.jwt.claims', '{"role":"service_role"}', true);
set local role service_role;
select lives_ok(format($$select public.access_action(%L, '198.18.0.14', 'sign_out_everywhere', %L, null)$$,
  (select v from t where k = 'owner_s'), (select id from public.staff_profiles where user_id = :a_field2)),
  'the Owner signs the second driver out everywhere (no open session to end)');
reset role;
select is(app.driver_app_revoked_since(:tenant_a, (select id from public.staff_profiles where user_id = :a_field2),
  :a_field2, now()), true, 'Sign out everywhere stops an idle phone pass even when no open session was left');

-- And for a password change (company B's driver changes their own password).
update public.tenant_settings set is_own_password_change_allowed = true where tenant_id = :tenant_b;
select public.auth_provision_password(:b_field, 'Driver-pass-71');
insert into t values ('b_s', pg_temp.session(:b_field));
select is(app.driver_app_revoked_since(:tenant_b, (select id from public.staff_profiles where user_id = :b_field),
  :b_field, now()), false, 'nothing has ended company B''s driver''s sessions yet');
select set_config('request.jwt.claims', '{"role":"service_role"}', true);
set local role service_role;
select is(public.auth_change_own_password((select v from t where k = 'b_s')::uuid, 'Driver-pass-71', 'Driver-pass-72-new',
  '198.18.0.13'), 'ok', 'company B''s driver changes their password');
reset role;
select is(app.driver_app_revoked_since(:tenant_b, (select id from public.staff_profiles where user_id = :b_field),
  :b_field, now()), true, 'a password change stops an idle phone pass');

-- And for a password reset done with an emailed link (re-review: auth_redeem_link).
select is(app.driver_app_revoked_since(:tenant_a, (select id from public.staff_profiles where user_id = :a_verifier),
  :a_verifier, now()), false, 'nothing has ended this person''s sessions yet');
insert into t select 'link', public.access_action((select v from t where k = 'owner_s')::uuid, null, 'link',
  (select id from public.staff_profiles where user_id = :a_verifier)) ->> 'token';
select is(public.auth_redeem_link((select v from t where k = 'link'), :a_verifier, 'Link-pass-58-new', null, '198.18.0.15')
  ->> 'outcome', 'ok', 'the person sets a new password with the emailed link');
select is(app.driver_app_revoked_since(:tenant_a, (select id from public.staff_profiles where user_id = :a_verifier),
  :a_verifier, now()), true, 'a password reset by link stops an idle phone pass');

update app_auth.sessions set revoked_reason = 'signed_out' where session_id = (select v from t where k = 's1')::uuid;
select is(pg_temp.up((select v from t where k = 'pass'), '[]') ->> 'error', 'signed_out', 'signing out on the phone stops it');

insert into t values ('s2', pg_temp.session(:a_field1));
insert into t select 'pass2', pg_temp.pass((select v from t where k = 's2')::uuid, (select v from t where k = 'job')::uuid);
update public.staff_profiles set status = 'locked' where user_id = :a_field1;
select is(pg_temp.up((select v from t where k = 'pass2'), '[]') ->> 'error', 'signed_out', 'a locked person''s phone stops');
update public.staff_profiles set status = 'active' where user_id = :a_field1;
select is(pg_temp.up((select v from t where k = 'pass2'), '[]') ->> 'job_open', 'true', 'and works again once unlocked');

-- ------------------------------------------------------------------ the job ends
update public.jobs set started_at = now() - interval '10 minutes', completed_at = now() - interval '2 minutes' where id = (select v from t where k = 'job')::uuid;
select is(pg_temp.up((select v from t where k = 'pass2'), jsonb_build_array(
    pg_temp.pt('00000000-0000-4000-8000-0000000000f1', 9.97, now() - interval '3 minutes'),
    pg_temp.pt('00000000-0000-4000-8000-0000000000f2', 9.98, now()))) - 'trail_kept',
  '{"saved": 1, "skipped": 1, "accepted": 1, "job_open": false}'::jsonb,
  'after the job ends: points from before the end still arrive, later ones are skipped, and the phone is told to stop');
select is((select latitude from public.location_points where job_id = (select v from t where k = 'job')::uuid and is_latest),
  9.960000::numeric, 'a finished job''s latest point no longer moves');
select is(pg_temp.pass((select v from t where k = 's2')::uuid, (select v from t where k = 'job')::uuid), 'error not_tracking',
  'no new pass for a finished job');

-- ------------------------------------------------------------------ TC-P12M1-04 clean-up
select is(app.driver_trail_cleanup(now() + interval '31 days') >= 6, true, 'the trail is deleted after 30 days');
select is((select count(*)::int from public.driver_location_points where job_id = (select v from t where k = 'job')::uuid), 0,
  'none of it is left');
select is((select (new_values ->> 'points_deleted')::int >= 6 from public.activity_log
           where tenant_id = :tenant_a and action = 'field.driver_app.trail_cleaned' order by created_at desc limit 1), true,
  'the clean-up writes how many points it deleted to the company''s activity log');
-- The nightly retention run clears it with the company's limit too.
insert into public.driver_location_points (tenant_id, job_id, branch_id, staff_id, client_point_id, latitude, longitude, recorded_at)
select tenant_id, id, branch_id, (select id from public.staff_profiles where user_id = :a_field1), gen_random_uuid(), 9.9, 76.2,
       now() - interval '40 days'
from public.jobs where id = (select v from t where k = 'job')::uuid;
select is((app.retention_counts(:tenant_a, 12::smallint, 30::smallint) ->> 'location_rows')::int >= 1, true,
  'the retention screen''s preview counts old trail rows too');
select is(app.retention_delete_locations(:tenant_a, now() - interval '30 days') >= 1, true,
  'the nightly retention run deletes old trail rows');
select is((select count(*)::int from public.driver_location_points where job_id = (select v from t where k = 'job')::uuid), 0,
  'old trail rows are gone');
-- Consent withdrawn and history switched off clear the kept trail at once.
insert into public.driver_location_points (tenant_id, job_id, branch_id, staff_id, client_point_id, latitude, longitude, recorded_at)
select tenant_id, id, branch_id, (select id from public.staff_profiles where user_id = :a_field1), gen_random_uuid(), 9.9, 76.2, now()
from public.jobs where id = (select v from t where k = 'job')::uuid;
update public.staff_profiles set has_location_history_consent = false where user_id = :a_field1;
select is((select count(*)::int from public.driver_location_points where job_id = (select v from t where k = 'job')::uuid), 0,
  'the driver withdrawing consent deletes their trail at once');
insert into public.driver_location_points (tenant_id, job_id, branch_id, staff_id, client_point_id, latitude, longitude, recorded_at)
select tenant_id, id, branch_id, (select id from public.staff_profiles where user_id = :a_field1), gen_random_uuid(), 9.9, 76.2, now()
from public.jobs where id = (select v from t where k = 'job')::uuid;
insert into public.driver_location_points (tenant_id, job_id, branch_id, staff_id, client_point_id, latitude, longitude, recorded_at)
select j.tenant_id, j.id, j.branch_id, a.staff_id, gen_random_uuid(), 9.9, 76.2, now()
from public.jobs j join public.job_assignments a on a.tenant_id = j.tenant_id and a.job_id = j.id and a.assignment_role = 'assigned'
where j.job_number = 'TD-000001' and a.removed_at is null;
update public.tenant_settings set is_location_history_kept = false where tenant_id = :tenant_a;
select is((select count(*)::int from public.driver_location_points where tenant_id = :tenant_a), 0,
  'the company switching history off deletes the whole company''s trail at once');
select is((select count(*)::int from public.driver_location_points where tenant_id = :tenant_b), 1,
  'and never another company''s');

select * from finish();
rollback;
