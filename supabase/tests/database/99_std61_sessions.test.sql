-- Standard 6.1 §5.5 sessions (DL-3110 to DL-3119, cards TC-P61M12-01..04): sign-out after 1 hour
-- to 30 days; the optional daily sign-out time; the approximate place; each person's own devices;
-- the Super Admin's lists and sign-out of a chosen device; separation between companies.
begin;
\ir _fixtures.psql

select plan(31);

create function pg_temp.sid() returns uuid language sql as $$
  select (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid $$;
-- The sign-in door as the server runs it: the answer, or {"refused": key}.
create function pg_temp.act(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  return public.sign_in_action(pg_temp.sid(), '198.51.100.71'::inet, p_action, p_args);
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return jsonb_build_object('refused', case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end);
end;
$$;
-- A read as a signed-in person, in a session already set up with login_as.
create function pg_temp.read_as(p_sql text) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  reset role;
  return v;
end;
$$;
create temp table hold (k text primary key, v uuid);

-- ---------------------------------------------------------------- 1. sign-out rules
select is(pg_temp.act(:a_owner, 'save_rules', '{"idle_sign_out_minutes": 1440, "daily_sign_out_time": "23:30"}') ->> 'idle_sign_out_minutes',
  '1440', 'the Super Admin sets 1 day and a daily sign-out time');
select is((select idle_sign_out_minutes || ' ' || daily_sign_out_time from public.tenant_settings where tenant_id = :tenant_a),
  '1440 23:30:00', 'both are stored');
select is(pg_temp.act(:a_owner, 'save_rules', '{"idle_sign_out_minutes": 43200}') ->> 'idle_sign_out_minutes', '43200',
  '30 days is the longest; leaving the time out clears it');
select is(pg_temp.act(:a_owner, 'save_rules', '{"idle_sign_out_minutes": 43201}') ->> 'refused', 'idle_invalid', 'more than 30 days is refused');
select is(pg_temp.act(:a_owner, 'save_rules', '{"idle_sign_out_minutes": 59}') ->> 'refused', 'idle_invalid', 'less than 1 hour is refused');
update public.tenant_settings set idle_sign_out_minutes = 30 where tenant_id = :tenant_b;
select is(pg_temp.act(:b_owner, 'save_rules', '{"idle_sign_out_minutes": 30, "daily_sign_out_time": "22:00"}') ->> 'idle_sign_out_minutes', '30',
  'a company already below 1 hour may keep it while changing the daily time');
select is(pg_temp.act(:a_manager, 'save_rules', '{"idle_sign_out_minutes": 120}') ->> 'refused', 'not_allowed', 'a manager cannot change them');
select is(pg_temp.act(:a_owner, 'save_rules', '{"idle_sign_out_minutes": 120, "daily_sign_out_time": "25:00"}') ->> 'refused', 'value_invalid',
  'a wrong time is refused');
select ok(exists (select 1 from public.activity_log where tenant_id = :tenant_a and action = 'access.sign_in_rules.updated'
                  and new_values ->> 'idle_sign_out_minutes' = '43200'), 'every change is in the activity log');
select is((select idle_sign_out_minutes from public.tenant_settings where tenant_id = :tenant_b), 30, 'company B kept its own rule');

-- ---------------------------------------------------------------- 2. the daily sign-out time
update public.tenant_settings set daily_sign_out_time = '23:30', time_zone = 'Asia/Kolkata', idle_sign_out_minutes = 480
where tenant_id = :tenant_a;
select is(app.auth_daily_sign_out_after(:tenant_a, '2026-12-12 10:00:00+05:30'), '2026-12-12 23:30:00+05:30'::timestamptz,
  'a sign-in at 10:00 ends at 23:30 the same day');
select is(app.auth_daily_sign_out_after(:tenant_a, '2026-12-12 23:45:00+05:30'), '2026-12-13 23:30:00+05:30'::timestamptz,
  'a sign-in after 23:30 ends at 23:30 the next day');
select public.auth_start_session('staff', :a_reception, 'a5500000-0000-4000-8000-000000000001', '10.40.0.1', 'Chrome on Windows',
                                 false, 'Kochi, KL, IN');
select ok((select ends_at > now() and ends_at <= now() + interval '1 day' from app_auth.sessions
           where session_id = 'a5500000-0000-4000-8000-000000000001'), 'a new session is given its end time');
select is((select place from app_auth.sessions where session_id = 'a5500000-0000-4000-8000-000000000001'), 'Kochi, KL, IN',
  'and the approximate place');
select is(app.auth_clean_place(E'Ko<>chi\n'), 'Kochi', 'a place is cleaned of anything that is not plain text');
update app_auth.sessions set ends_at = now() - interval '1 minute' where session_id = 'a5500000-0000-4000-8000-000000000001';
select set_config('request.jwt.claims', json_build_object('sub', :a_reception, 'role', 'authenticated',
                  'session_id', 'a5500000-0000-4000-8000-000000000001')::text, true);
select is(app.session_user_id(), null, 'after the daily time the session reads nothing');
select is(public.my_session() ->> 'ended_reason', 'daily_sign_out', 'and the gatekeeper says why');

-- ---------------------------------------------------------------- 3. device lists
update public.tenant_settings set daily_sign_out_time = null where tenant_id = :tenant_a;
insert into app_auth.sessions (session_id, user_id, kind, tenant_id, staff_id, device_label, place, ip_address)
values ('a5500000-0000-4000-8000-000000000002', :a_reception, 'staff', :tenant_a, :a_reception, 'Safari on iPhone', 'Kochi, KL, IN', '10.40.0.2'),
       ('a5500000-0000-4000-8000-000000000003', :a_reception, 'staff', :tenant_a, :a_reception, 'Chrome on Android', null, '10.40.0.3'),
       ('a5500000-0000-4000-8000-000000000004', :a_cashier, 'staff', :tenant_a, :a_cashier, 'Edge on Windows', null, '10.40.0.4'),
       ('a5500000-0000-4000-8000-000000000005', :b_field, 'staff', :tenant_b, :b_field, 'Firefox', null, '10.40.0.5');
select pg_temp.login_as(:a_reception);
select is((select array_agg(e ->> 'device' order by e ->> 'device') from jsonb_array_elements(pg_temp.read_as('select public.my_sessions()')) e
           where e ->> 'session_id' like 'a5500000-%'), array['Chrome on Android', 'Safari on iPhone'],
  'a person sees their own signed-in devices; the one past its daily time is gone');
select is((select count(*)::int from jsonb_array_elements(pg_temp.read_as('select public.my_sessions()')) e where (e ->> 'is_current')::boolean),
  1, 'the device in use is marked');
select is(pg_temp.read_as('select public.access_sessions()'), '[]'::jsonb, 'someone who is not the Super Admin sees no company list');
select pg_temp.login_as(:a_owner);
select is((select count(*)::int from jsonb_array_elements(pg_temp.read_as('select public.access_sessions()')) e
           where e ->> 'session_id' like 'a5500000-%'), 3,
  'the Super Admin sees the whole company''s devices');
select is(jsonb_array_length(pg_temp.read_as(format('select public.access_sessions(%L)', :a_cashier))), 1, 'and one person''s');
select is(pg_temp.read_as(format('select public.access_sessions(%L)', :b_field)), '[]'::jsonb, 'never another company''s');
select ok(not exists (select 1 from jsonb_array_elements(pg_temp.read_as('select public.access_sessions()')) e
                      where (e ->> 'staff_id')::uuid = :b_field), 'the company list holds no other company''s devices');

-- ---------------------------------------------------------------- 4. signing out a device
select is(pg_temp.act(:a_cashier, 'end_session', '{"session_id": "a5500000-0000-4000-8000-000000000002"}') ->> 'refused', 'not_allowed',
  'a person cannot sign out someone else''s device');
select is(pg_temp.act(:a_owner, 'end_session', '{"session_id": "a5500000-0000-4000-8000-000000000005"}') ->> 'refused', 'session_gone',
  'nor can the Super Admin reach another company''s');
select is(pg_temp.act(:a_owner, 'end_session', '{"session_id": "a5500000-0000-4000-8000-000000000004"}') ->> 'ended', '1',
  'the Super Admin signs out a chosen device');
select is((select revoked_reason from app_auth.sessions where session_id = 'a5500000-0000-4000-8000-000000000004'), 'ended_by_admin',
  'with its reason');
-- The receptionist, on the iPhone, signs out the Android phone, then all others.
select set_config('request.jwt.claims', json_build_object('sub', :a_reception, 'role', 'authenticated',
                  'session_id', 'a5500000-0000-4000-8000-000000000002')::text, true);
select is(public.sign_in_action('a5500000-0000-4000-8000-000000000002', '198.51.100.72', 'end_session',
                                '{"session_id": "a5500000-0000-4000-8000-000000000003"}') ->> 'ended', '1',
  'a person signs out one of their own other devices');
select is((public.sign_in_action('a5500000-0000-4000-8000-000000000002', '198.51.100.72', 'end_my_others', '{}') ->> 'ended')::int >= 1, true,
  'and all their other devices at once');
select is((select count(*)::int from app_auth.sessions where user_id = :a_reception and revoked_at is null
           and session_id <> 'a5500000-0000-4000-8000-000000000002'), 0, 'only the device in use stays signed in');

select * from finish();
rollback;
