-- Phase 2 step 2: branch hours and holidays (Phase 2 section 3), through the server-only door
-- public.branch_hours_action, and the calendar helpers later steps use. Decisions DL-500 to DL-509.
-- Covers: who may change hours (Owner, branch manager, parent-branch manager), the week rules, the
-- holiday rules, nothing changes on a refusal, two-company separation through the door and the
-- helpers, the activity log (verified address, removals logged), and the open-day/open-time maths.
begin;
\ir _fixtures.psql

select plan(64);

-- Calls the door as the server would: 'ok', or the rule key (HINT), else the error code.
create function pg_temp.door(p_session uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform public.branch_hours_action(p_session, '198.51.100.50'::inet, p_action, p_args);
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
end;
$$;

-- The data the door returns (for actions expected to pass).
create function pg_temp.door_data(p_session uuid, p_action text, p_args jsonb) returns jsonb
language sql as $$
  select public.branch_hours_action(p_session, '198.51.100.50'::inet, p_action, p_args) -> 'data'
$$;

create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;

-- A week: the listed weekdays open from p_opens to p_closes, the rest closed.
create function pg_temp.week(p_open int[], p_opens text default '09:00', p_closes text default '21:00') returns jsonb
language sql as $$
  select jsonb_agg(case when d = any (p_open)
                        then jsonb_build_object('weekday', d, 'is_open', true, 'opens_at', p_opens, 'closes_at', p_closes)
                        else jsonb_build_object('weekday', d, 'is_open', false) end order by d)
  from generate_series(1, 7) d
$$;

-- A query's single value as a signed-in user (text, null stays null).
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

-- Error code of a statement as a signed-in user, or 'ok'.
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

-- A third branch of company A that the fixture manager does not manage.
insert into public.branches (tenant_id, id, name, trade_name, type_label, address, pin_code, phone)
select tenant_id, 'd1b00000-0000-4000-8000-0000000000b3', 'East Point', trade_name, type_label, address, pin_code, phone
from public.branches where id = :a_branch_parent;

create temp table s as
select pg_temp.session_of(:a_owner) as owner, pg_temp.session_of(:a_manager) as manager,
       pg_temp.session_of(:a_reception) as reception, pg_temp.session_of(:b_owner) as b_owner;

\set east '''d1b00000-0000-4000-8000-0000000000b3'''

-- ---------------------------------------------------------------- rights (4)
select ok(not has_function_privilege('authenticated', 'public.branch_hours_action(uuid, inet, text, jsonb)', 'execute'),
  'signed-in people cannot call the hours door directly');
select ok(has_function_privilege('service_role', 'public.branch_hours_action(uuid, inet, text, jsonb)', 'execute'),
  'the server calls the hours door');
select ok(not has_function_privilege('authenticated', 'app.branch_hours_save_week(jsonb)', 'execute'),
  'signed-in people cannot call an action behind the door');
select ok(not has_function_privilege('anon', 'app.branch_is_open_on(uuid, date)', 'execute'),
  'visitors who are not signed in cannot use the calendar helpers');

-- ---------------------------------------------------------------- who may change hours (8)
select is(pg_temp.door((select owner from s), 'save_week',
  jsonb_build_object('branch_id', :a_branch_parent, 'days', pg_temp.week(array[1,2,3,4,5], '08:30', '18:00'))),
  'ok', 'the Owner changes a branch''s week');
select is((select string_agg(weekday || ':' || is_open || ':' || coalesce(opens_at::text, '-') || '-' || coalesce(closes_at::text, '-'), ',' order by weekday)
           from public.branch_hours where branch_id = :a_branch_parent),
  '1:true:08:30:00-18:00:00,2:true:08:30:00-18:00:00,3:true:08:30:00-18:00:00,4:true:08:30:00-18:00:00,5:true:08:30:00-18:00:00,6:false:---,7:false:---',
  'the week is saved as given, closed days keep no times');
select is(pg_temp.door((select manager from s), 'save_week',
  jsonb_build_object('branch_id', :a_branch_parent, 'days', pg_temp.week(array[1,2,3,4,5,6]))),
  'ok', 'the branch manager changes their branch''s week');
select is(pg_temp.door((select manager from s), 'save_week',
  jsonb_build_object('branch_id', :a_branch_child, 'days', pg_temp.week(array[1,2,3,4,5,6]))),
  'ok', 'the parent branch''s manager changes a child branch''s week');
select is(pg_temp.door((select manager from s), 'save_week',
  jsonb_build_object('branch_id', :east, 'days', pg_temp.week(array[1]))),
  'not_allowed', 'a manager cannot change a branch they do not manage');
select is(pg_temp.door((select reception from s), 'save_week',
  jsonb_build_object('branch_id', :a_branch_parent, 'days', pg_temp.week(array[1]))),
  'not_allowed', 'a receptionist cannot change hours');
select is(pg_temp.door((select b_owner from s), 'save_week',
  jsonb_build_object('branch_id', :a_branch_parent, 'days', pg_temp.week(array[1]))),
  'not_allowed', 'another company''s Owner cannot change this company''s hours');
select is((select count(*) from public.branch_hours where branch_id = :east and is_open), 6::bigint,
  'refused changes left the other branch''s week as it was');

-- ---------------------------------------------------------------- week rules (10)
select is(pg_temp.door((select owner from s), 'save_week',
  jsonb_build_object('branch_id', :a_branch_parent, 'days', pg_temp.week(array[1]) - 6)),
  'week_invalid', 'six days are refused');
select is(pg_temp.door((select owner from s), 'save_week',
  jsonb_build_object('branch_id', :a_branch_parent,
    'days', (pg_temp.week(array[1]) - 6) || jsonb_build_array(jsonb_build_object('weekday', 1, 'is_open', false)))),
  'week_invalid', 'a day given twice is refused');
select is(pg_temp.door((select owner from s), 'save_week',
  jsonb_build_object('branch_id', :a_branch_parent,
    'days', (pg_temp.week(array[1]) - 6) || jsonb_build_array(jsonb_build_object('weekday', 8, 'is_open', false)))),
  'week_invalid', 'a weekday outside Monday to Sunday is refused');
select is(pg_temp.door((select owner from s), 'save_week',
  jsonb_build_object('branch_id', :a_branch_parent, 'days', 'monday')),
  'week_invalid', 'a week that is not a list is refused');
select is(pg_temp.door((select owner from s), 'save_week',
  jsonb_build_object('branch_id', :a_branch_parent, 'days', pg_temp.week(array[1], '9am', '21:00'))),
  'time_invalid', 'a time that is not hours and minutes is refused');
select is(pg_temp.door((select owner from s), 'save_week',
  jsonb_build_object('branch_id', :a_branch_parent, 'days', pg_temp.week(array[1], '24:00', '23:00'))),
  'time_invalid', 'an hour past 23 is refused');
select is(pg_temp.door((select owner from s), 'save_week',
  jsonb_build_object('branch_id', :a_branch_parent, 'days', pg_temp.week(array[1, 2], '18:00', '09:00'))),
  'closes_before_opens', 'closing before opening is refused');
select is(pg_temp.door((select owner from s), 'save_week',
  jsonb_build_object('branch_id', :a_branch_parent, 'days', pg_temp.week(array[1], '10:00', '10:00'))),
  'closes_before_opens', 'closing at the opening time is refused');
select is(pg_temp.door((select owner from s), 'save_week',
  jsonb_build_object('branch_id', :a_branch_parent, 'days', pg_temp.week(array[]::int[]))),
  'no_open_day', 'a week with no open day is refused (DL-502)');
select is((select count(*) from public.branch_hours where branch_id = :a_branch_parent and is_open), 6::bigint,
  'a refused week changed nothing');

-- ---------------------------------------------------------------- activity log for the week (3)
select is((pg_temp.door_data((select owner from s), 'save_week',
  jsonb_build_object('branch_id', :a_branch_parent, 'days', pg_temp.week(array[1,2,3,4,5,6]))) ->> 'changed_days')::int,
  0, 'saving the same week changes no day');
select is((pg_temp.door_data((select owner from s), 'save_week',
  jsonb_build_object('branch_id', :a_branch_parent, 'days', pg_temp.week(array[1,2,3,4,5,6,7]))) ->> 'changed_days')::int,
  1, 'opening Sunday changes one day');
select is((select count(*) from public.activity_log
           where record_type = 'branch_hours' and action = 'access.branch_hours.updated'
             and branch_id = :a_branch_parent and ip_address = '198.51.100.50'::inet
             and actor_user_id = :a_owner and new_values ->> 'is_open' = 'true' and new_values ->> 'opens_at' = '09:00:00'),
  1::bigint, 'opening Sunday is in the activity log with who and the verified address');

-- ---------------------------------------------------------------- holidays (14)
select is(pg_temp.door((select owner from s), 'add_holiday',
  jsonb_build_object('branch_id', :a_branch_parent, 'holiday_on', (app.tenant_today(:tenant_a) + 10)::text, 'name', '  Festival  ')),
  'ok', 'the Owner adds a holiday');
select is((select name from public.branch_holidays where branch_id = :a_branch_parent and holiday_on = app.tenant_today(:tenant_a) + 10),
  'Festival', 'the holiday name is saved trimmed');
select is(pg_temp.door((select manager from s), 'add_holiday',
  jsonb_build_object('branch_id', :a_branch_parent, 'holiday_on', (app.tenant_today(:tenant_a))::text, 'name', 'Today off')),
  'ok', 'the branch manager adds a holiday for today');
select is(pg_temp.door((select owner from s), 'add_holiday',
  jsonb_build_object('branch_id', :a_branch_parent, 'holiday_on', (app.tenant_today(:tenant_a) + 10)::text, 'name', 'Again')),
  'holiday_exists', 'one holiday per day');
select is(pg_temp.door((select owner from s), 'add_holiday',
  jsonb_build_object('branch_id', :a_branch_parent, 'holiday_on', (app.tenant_today(:tenant_a) - 1)::text, 'name', 'Yesterday')),
  'date_out_of_range', 'a holiday in the past is refused (DL-503)');
select is(pg_temp.door((select owner from s), 'add_holiday',
  jsonb_build_object('branch_id', :a_branch_parent, 'holiday_on', (app.tenant_today(:tenant_a) + 732)::text, 'name', 'Far')),
  'date_out_of_range', 'a holiday more than two years ahead is refused (DL-503)');
select is(pg_temp.door((select owner from s), 'add_holiday',
  jsonb_build_object('branch_id', :a_branch_parent, 'holiday_on', (app.tenant_today(:tenant_a) + 11)::text, 'name', '   ')),
  'holiday_name_invalid', 'a holiday needs a name');
select is(pg_temp.door((select owner from s), 'add_holiday',
  jsonb_build_object('branch_id', :a_branch_parent, 'holiday_on', (app.tenant_today(:tenant_a) + 11)::text, 'name', repeat('x', 81))),
  'holiday_name_invalid', 'a holiday name longer than 80 letters is refused');
select is(pg_temp.door((select owner from s), 'add_holiday',
  jsonb_build_object('branch_id', :a_branch_parent, 'holiday_on', 'next friday', 'name', 'Friday')),
  'date_invalid', 'a date that is not a date is refused');
select is(pg_temp.door((select owner from s), 'add_holiday',
  jsonb_build_object('branch_id', :a_branch_parent, 'holiday_on', '2031-02-30', 'name', 'Never')),
  'value_invalid', 'an impossible date is refused');
select is(pg_temp.door((select reception from s), 'add_holiday',
  jsonb_build_object('branch_id', :a_branch_parent, 'holiday_on', (app.tenant_today(:tenant_a) + 12)::text, 'name', 'Mine')),
  'not_allowed', 'a receptionist cannot add a holiday');
select is(pg_temp.door((select b_owner from s), 'add_holiday',
  jsonb_build_object('branch_id', :a_branch_parent, 'holiday_on', (app.tenant_today(:tenant_a) + 12)::text, 'name', 'Theirs')),
  'not_allowed', 'another company''s Owner cannot add a holiday here');
select is((select count(*) from public.activity_log
           where action = 'access.branch_holiday.created' and branch_id = :a_branch_parent
             and ip_address = '198.51.100.50'::inet and new_values ->> 'name' = 'Festival'),
  1::bigint, 'adding a holiday is in the activity log');
select is((select count(*) from public.branch_holidays where branch_id = :a_branch_parent
           and holiday_on in (app.tenant_today(:tenant_a) + 11, app.tenant_today(:tenant_a) + 12)),
  0::bigint, 'refused holidays were not added');

-- ---------------------------------------------------------------- removing holidays (9)
-- A past holiday (written directly, as the database owner, standing in for one added earlier).
insert into public.branch_holidays (tenant_id, branch_id, holiday_on, name)
values (:tenant_a, :a_branch_parent, app.tenant_today(:tenant_a) - 3, 'Last week');

select is(pg_temp.door((select owner from s), 'remove_holiday',
  jsonb_build_object('branch_id', :a_branch_parent,
    'holiday_id', (select id from public.branch_holidays where branch_id = :a_branch_parent and name = 'Last week'))),
  'holiday_past', 'a past holiday cannot be removed (DL-503)');
select is(pg_temp.door((select reception from s), 'remove_holiday',
  jsonb_build_object('branch_id', :a_branch_parent,
    'holiday_id', (select id from public.branch_holidays where branch_id = :a_branch_parent and name = 'Festival'))),
  'not_allowed', 'a receptionist cannot remove a holiday');
select is(pg_temp.door((select manager from s), 'remove_holiday',
  jsonb_build_object('branch_id', :a_branch_child,
    'holiday_id', (select id from public.branch_holidays where branch_id = :a_branch_parent and name = 'Festival'))),
  'holiday_not_found', 'a holiday is removed only from its own branch');
select is(pg_temp.door((select owner from s), 'remove_holiday',
  jsonb_build_object('branch_id', :a_branch_parent,
    'holiday_id', (select id from public.branch_holidays where tenant_id = :tenant_b limit 1))),
  'holiday_not_found', 'another company''s holiday cannot be removed');
select is(pg_temp.door((select b_owner from s), 'remove_holiday',
  jsonb_build_object('branch_id', :b_branch,
    'holiday_id', (select id from public.branch_holidays where branch_id = :a_branch_parent and name = 'Festival'))),
  'holiday_not_found', 'another company''s Owner cannot remove this company''s holiday');
select is(pg_temp.door((select manager from s), 'remove_holiday',
  jsonb_build_object('branch_id', :a_branch_parent,
    'holiday_id', (select id from public.branch_holidays where branch_id = :a_branch_parent and name = 'Festival'))),
  'ok', 'the branch manager removes an upcoming holiday');
select is((select count(*) from public.branch_holidays where branch_id = :a_branch_parent and name in ('Festival', 'Last week')),
  1::bigint, 'only the upcoming holiday was removed; the past one stays');
select is((select count(*) from public.activity_log
           where action = 'access.branch_holiday.removed' and branch_id = :a_branch_parent
             and actor_user_id = (select user_id from public.staff_profiles where id = :a_manager)
             and old_values ->> 'name' = 'Festival' and ip_address = '198.51.100.50'::inet),
  1::bigint, 'removing a holiday is in the activity log with what was removed');
select is(pg_temp.door((select owner from s), 'remove_holiday',
  jsonb_build_object('branch_id', :a_branch_parent, 'holiday_id', 'not-an-id')),
  'value_invalid', 'a malformed holiday id is refused');

-- ---------------------------------------------------------------- nobody writes the tables directly (4)
select is(pg_temp.err_as(:a_owner, format('insert into public.branch_holidays (tenant_id, branch_id, holiday_on, name) values (%L, %L, current_date + 40, %L)',
  :tenant_a, :a_branch_parent, 'Direct')), '42501', 'the Owner cannot add a holiday without the door');
select is(pg_temp.err_as(:a_owner, format('delete from public.branch_holidays where branch_id = %L', :a_branch_parent)),
  '42501', 'the Owner cannot delete holidays without the door');
select is(pg_temp.err_as(:a_owner, format('update public.branch_hours set is_open = false, opens_at = null, closes_at = null where branch_id = %L', :a_branch_parent)),
  '42501', 'the Owner cannot change hours without the door');
select ok(not has_function_privilege('authenticated', 'public.branch_hours_action(uuid, inet, text, jsonb)', 'execute')
          and not has_function_privilege('anon', 'public.branch_hours_action(uuid, inet, text, jsonb)', 'execute'),
  'the door is closed to signed-in people and visitors alike');

-- ---------------------------------------------------------------- calendar helpers (9)
-- The child branch keeps the manager's Monday to Saturday 09:00 to 21:00 from above. 2030-01-06 is a
-- Sunday, 2030-01-07 a Monday. Company A's time zone is Asia/Kolkata.
select is(app.branch_is_open_on(:a_branch_child, '2030-01-06'), false, 'closed on Sunday');
select is(app.branch_is_open_on(:a_branch_child, '2030-01-07'), true, 'open on Monday');
select is(app.branch_open_seconds(:a_branch_child, '2030-01-07 00:00+05:30', '2030-01-08 00:00+05:30'), 43200::bigint,
  'a whole Monday counts its twelve open hours');
select is(app.branch_open_seconds(:a_branch_child, '2030-01-05 20:00+05:30', '2030-01-07 10:00+05:30'), 7200::bigint,
  'Saturday 8 PM to Monday 10 AM counts one hour each side of the closed Sunday');
select is(app.branch_open_seconds(:a_branch_child, '2030-01-07 10:00+05:30', '2030-01-07 09:00+05:30'), 0::bigint,
  'a span that ends before it starts counts nothing');

insert into public.branch_holidays (tenant_id, branch_id, holiday_on, name)
values (:tenant_a, :a_branch_child, '2030-01-07', 'Fixture Monday');

select is(app.branch_is_open_on(:a_branch_child, '2030-01-07'), false, 'closed on a holiday');
select is(app.branch_next_open_day(:a_branch_child, '2030-01-06'), '2030-01-08'::date,
  'the next open day after a Sunday skips a Monday holiday');
select is(app.branch_open_seconds(:a_branch_child, '2030-01-07 00:00+05:30', '2030-01-08 00:00+05:30'), 0::bigint,
  'a holiday counts no open time');
select is(app.branch_next_open_day(:a_branch_child, '2030-01-09'), '2030-01-09'::date,
  'an open day is its own next open day');

-- ---------------------------------------------------------------- separation of the helpers (3)
select is(pg_temp.val_as(:b_owner, format('select app.branch_is_open_on(%L, %L::date)', :a_branch_child, '2030-01-08')),
  null, 'another company learns nothing from "is open"');
select is(pg_temp.val_as(:b_owner, format('select app.branch_open_seconds(%L, %L::timestamptz, %L::timestamptz)',
  :a_branch_child, '2030-01-08 00:00+05:30', '2030-01-09 00:00+05:30')),
  null, 'another company learns nothing from "open time"');
select is(pg_temp.val_as(:a_reception, format('select app.branch_is_open_on(%L, %L::date)', :a_branch_parent, '2030-01-08')),
  'true', 'staff of the branch read whether it is open');

select * from finish();
rollback;
