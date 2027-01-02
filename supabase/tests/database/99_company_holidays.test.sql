-- Holidays of the whole company (standard 8.11, DL-5868): one list with the holidays of a location, one rule that says
-- whether a day is a holiday, and every part of the product that asks it. Only the Owner changes the company's.
begin;
\ir _fixtures.psql
\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
select no_plan();

create function pg_temp.door(p_session uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform public.branch_hours_action(p_session, '198.51.100.59'::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
end;
$$;
create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;
create function pg_temp.val_as(p_user uuid, p_sql text) returns text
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
create function pg_temp.rows(variadic p text[]) returns jsonb language sql as $$
  -- "days from today|name|every year"
  select jsonb_build_object('holidays', jsonb_agg(jsonb_build_object(
    'holiday_on', (app.tenant_today('d1000000-0000-4000-8000-000000000000') + split_part(x, '|', 1)::integer)::text,
    'name', split_part(x, '|', 2), 'is_yearly', split_part(x, '|', 3) = 'y') order by n))
  from unnest(p) with ordinality u(x, n)
$$;
delete from public.branch_holidays;
update public.branch_hours set is_open = true, opens_at = '09:00', closes_at = '21:00';

create temp table s as
select pg_temp.session_of(:a_owner) as owner, pg_temp.session_of(:a_manager) as manager, pg_temp.session_of(:b_owner) as b_owner,
       app.tenant_today(:tenant_a) as today;
select set_config('request.jwt.claims', '', true);

-- ======================================================================== adding
select is(pg_temp.door((select manager from s), 'add_company_holidays', pg_temp.rows('10|Festival|n')), 'not_allowed', 'the manager of a location cannot close the whole company');
select is(pg_temp.door((select owner from s), 'add_company_holidays', '{"holidays": []}'), 'value_invalid', 'nothing to add is refused');
select is(pg_temp.door((select owner from s), 'add_company_holidays', '{"holidays": "x"}'), 'value_invalid', 'so is anything that is no list');
select is(pg_temp.door((select owner from s), 'add_company_holidays', pg_temp.rows('10|Festival|n', '-1|Yesterday|n')), 'date_out_of_range', 'a past day is refused');
select is(pg_temp.door((select owner from s), 'add_company_holidays', pg_temp.rows('10|Festival|n', '20| |n')), 'holiday_name_invalid', 'a holiday needs a name');
select is(pg_temp.door((select owner from s), 'add_company_holidays', pg_temp.rows('10|Festival|n', '10|Twice|n')), 'holiday_exists', 'a day is a holiday once');
select is((select count(*)::integer from public.branch_holidays), 0, 'one wrong row: none is added');
select is(pg_temp.door((select owner from s), 'add_company_holidays', pg_temp.rows('10|  Festival |n', '20|National day|y')), 'ok', 'the Owner adds two at once');
select is((select string_agg(name || ' ' || coalesce(branch_id::text, 'all') || ' ' || is_yearly, ', ' order by holiday_on) from public.branch_holidays where tenant_id = :tenant_a),
  'Festival all false, National day all true', 'for the whole company, one of them for every year');
select is(pg_temp.door((select owner from s), 'add_company_holidays', pg_temp.rows('20|Again|n')), 'holiday_exists', 'the same day again is refused');
select is(pg_temp.door((select owner from s), 'add_holiday', jsonb_build_object('branch_id', :a_branch_parent, 'holiday_on', ((select today from s) + 10)::text, 'name', 'Own')),
  'holiday_exists', 'a location cannot add a day the company has');
select is(pg_temp.door((select owner from s), 'add_holiday', jsonb_build_object('branch_id', :a_branch_parent, 'holiday_on', ((select today from s) + 30)::text, 'name', 'Own')), 'ok', 'but it can add its own');
select is(pg_temp.door((select owner from s), 'add_company_holidays', pg_temp.rows('30|Everyone|n')), 'ok', 'and the company can add a day one location has already');
select is((select count(*)::integer from public.activity_log where tenant_id = :tenant_a and action = 'access.branch_holiday.created' and branch_id is null), 3, 'each stands in the Audit Trail');

-- ======================================================================== the one rule
create function pg_temp.off(p_tenant uuid, p_branch uuid, p_day date) returns boolean language sql as $$ select app.is_holiday(p_tenant, p_branch, p_day) $$;
create temp table d as select today + 10 as festival, today + 20 as national, today + 30 as own from s;
select ok(pg_temp.off(:tenant_a, b, festival), 'a company day counts at every location') from d, unnest(array[:a_branch_parent, :a_branch_child]::uuid[]) b;
select ok(not pg_temp.off(:tenant_b, :b_branch, festival), 'and never in another company') from d;
select ok(not pg_temp.off(:tenant_a, :a_branch_parent, (festival + interval '1 year')::date), 'a single day does not come back next year') from d;
select ok(pg_temp.off(:tenant_a, :a_branch_parent, (national + interval '1 year')::date), 'one for every year does') from d;
select ok(not pg_temp.off(:tenant_a, :a_branch_parent, (national - interval '1 year')::date), 'but not before its first day') from d;

-- ======================================================================== everything that asks
select is(pg_temp.val_as(:a_owner, format('select app.branch_is_open_on(%L, %L)', :a_branch_child, festival)), 'false', 'the location is closed on it') from d;
select is(pg_temp.val_as(:a_owner, format('select app.branch_next_open_day(%L, %L)', :a_branch_child, festival)), (festival + 1)::text, 'a recurring order moves to the next day') from d;
select is(app.branch_open_seconds(:a_branch_child, (festival - 1 + time '12:00') at time zone 'Asia/Kolkata', (festival + 1 + time '12:00') at time zone 'Asia/Kolkata'), 12 * 3600::bigint, 'the delay clock stands still') from d;
select is(app.branch_open_cutoff(:a_branch_child, (festival + 1 + time '10:00') at time zone 'Asia/Kolkata', 7200), (festival - 1 + time '20:00') at time zone 'Asia/Kolkata', 'also counted backwards') from d;
insert into public.appointment_settings (tenant_id, branch_id, workspace_id, is_slots_on, slot_minutes, jobs_per_slot, booking_ahead_days)
values (:tenant_a, :a_branch_parent, :ws_pd, true, 60, 2, 60)
on conflict (tenant_id, branch_id, workspace_id) do update set is_slots_on = true, slot_minutes = 60, jobs_per_slot = 2, booking_ahead_days = 60;
update public.tenant_settings set is_appointments_on = true where tenant_id = :tenant_a;
select ok((select count(*) from app.booking_day_slots(:tenant_a, :a_branch_parent, :ws_pd, festival + 1)) > 0
  and (select count(*) from app.booking_day_slots(:tenant_a, :a_branch_parent, :ws_pd, festival)) = 0, 'no appointment can be booked on it') from d;
select is(pg_temp.val_as(:a_owner, format('select string_agg(jsonb_array_length(x -> ''slots'')::text, '' '') from jsonb_array_elements(public.appointments_calendar(%L, %L, %L, 2)) x', :a_branch_parent, :ws_pd, festival)), '0 12', 'the appointment calendar shows it closed') from d;
-- An appointment that stood there before the day became a holiday stays in sight, and nothing more can be booked.
create temp table j as select id, tenant_id from public.jobs where tenant_id = :tenant_a and branch_id = :a_branch_parent limit 1;
insert into public.appointment_slots (tenant_id, branch_id, workspace_id, job_id, slot_starts_at, slot_ends_at)
select j.tenant_id, :a_branch_parent, :ws_pd, j.id, (festival + time '10:00') at time zone 'Asia/Kolkata', (festival + time '11:00') at time zone 'Asia/Kolkata' from j, d;
select is(pg_temp.val_as(:a_owner, format('select string_agg((x ->> ''label'') || '' '' || (x ->> ''booked'') || '' of '' || (x ->> ''capacity''), '','') from jsonb_array_elements(public.appointments_calendar(%L, %L, %L, 1) -> 0 -> ''slots'') x', :a_branch_parent, :ws_pd, festival)),
  '10:00 1 of 1', 'the calendar still shows an appointment booked before, and no free place') from d;
delete from public.branch_holidays where name = 'Festival';
select is((select (public.branch_hours_action((select owner from s), '198.51.100.59'::inet, 'add_company_holidays', pg_temp.rows('10|Festival|n'))) -> 'data' ->> 'booked'), '1',
  'and whoever adds the day is told how many there are');
select ok(has_function_privilege('service_role', 'app.is_holiday(uuid, uuid, date)', 'execute'), 'the server''s own runs can ask the rule too');

-- ======================================================================== who sees them
select is(pg_temp.val_as(:a_reception, 'select count(*) from public.branch_holidays where branch_id is null'), '3', 'everyone in the company sees the company''s holidays');
select is(pg_temp.val_as(:b_owner, 'select count(*) from public.branch_holidays'), '0', 'another company sees none');

-- ======================================================================== taking one away
create function pg_temp.id_of(p_name text) returns uuid language sql as $$ select id from public.branch_holidays where name = p_name and branch_id is null $$;
select is(pg_temp.door((select manager from s), 'remove_company_holiday', jsonb_build_object('holiday_id', pg_temp.id_of('Festival'))), 'not_allowed', 'a manager cannot remove one');
select is(pg_temp.door((select b_owner from s), 'remove_company_holiday', jsonb_build_object('holiday_id', pg_temp.id_of('Festival'))), 'holiday_not_found', 'nor can another company');
select is(pg_temp.door((select owner from s), 'remove_holiday', jsonb_build_object('branch_id', :a_branch_parent, 'holiday_id', pg_temp.id_of('Festival'))), 'holiday_not_found', 'nor the page of one location');
select is(pg_temp.door((select owner from s), 'remove_company_holiday', jsonb_build_object('holiday_id', pg_temp.id_of('Festival'))), 'ok', 'the Owner removes a day to come');
select ok(pg_temp.id_of('Festival') is null and exists (select 1 from public.activity_log where tenant_id = :tenant_a and action = 'access.branch_holiday.removed' and branch_id is null), 'it is gone, and that stands in the Audit Trail');
insert into public.branch_holidays (tenant_id, holiday_on, name, is_yearly) select :tenant_a, today - 400, 'Old yearly', true from s;
insert into public.branch_holidays (tenant_id, holiday_on, name) select :tenant_a, today - 5, 'Past' from s;
select is(pg_temp.door((select owner from s), 'remove_company_holiday', jsonb_build_object('holiday_id', pg_temp.id_of('Past'))), 'holiday_past', 'a past day stays');
select is(pg_temp.door((select owner from s), 'remove_company_holiday', jsonb_build_object('holiday_id', pg_temp.id_of('Old yearly'))), 'ok', 'a yearly one that has begun is ended');
select is((select ends_on from public.branch_holidays where id = pg_temp.id_of('Old yearly')), (select today - 1 from s), 'yesterday was its last day, so the past keeps it');
select ok(pg_temp.off(:tenant_a, :a_branch_parent, today - 400) and not pg_temp.off(:tenant_a, :a_branch_parent, (today - 400 + interval '2 years')::date), 'it counts then and no more later') from s;
select is(pg_temp.door((select owner from s), 'remove_company_holiday', jsonb_build_object('holiday_id', pg_temp.id_of('Old yearly'))), 'holiday_past', 'ending it twice is refused');

select * from finish();
rollback;
