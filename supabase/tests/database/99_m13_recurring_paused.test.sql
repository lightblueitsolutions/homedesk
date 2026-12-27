-- A recurring order that stood still for a while (DL-6045): the dates of that time are not made later, not when it is
-- resumed and not after its last date.
begin;
\ir _fixtures.psql
\ir _m7_recurring.psql

select plan(19);
update public.recurring_plans set status = 'cancelled', ended_at = now(), end_reason = 'Not in this test', due_on = null where ended_at is null;
delete from app.recurring_runs;

create function pg_temp.run(p_day date, p_time text) returns integer language sql as $$
  select app.run_recurring_orders((p_day::text || ' ' || p_time)::timestamp at time zone 'Asia/Kolkata', '1 minute') $$;
-- The orders of a plan as days from today.
create function pg_temp.orders(p_plan uuid) returns text language sql as $$
  select coalesce(string_agg((j.recurring_for_on - app.tenant_today(j.tenant_id))::text, ' ' order by j.recurring_for_on), '-') from public.jobs j where j.recurring_plan_id = p_plan $$;
create function pg_temp.missed(p_plan uuid) returns text language sql as $$
  select coalesce(string_agg(x.missed_why || ' ' || x.original_on, ', ' order by x.original_on), '-') from public.recurring_plan_dates x where x.plan_id = p_plan and x.state = 'missed' $$;
-- A confirmed plan that began some days ago and was paused before its first date.
create function pg_temp.stood_still(p_unit text, p_began integer, p_ends integer, p_ahead integer) returns uuid language plpgsql as $$
declare v_today date := app.tenant_today('d1000000-0000-4000-8000-000000000000'); v_id uuid;
begin
  v_id := pg_temp.confirmed(jsonb_build_object('repeat_unit', p_unit, 'day_of_month', null, 'first_on', v_today + 1, 'ends_on', v_today + p_ends, 'days_ahead', p_ahead));
  set local session_replication_role = replica;
  update public.recurring_plans set first_on = v_today - p_began, began_on = v_today - p_began, created_at = now() - interval '40 days', confirmed_at = now() - interval '40 days',
    status = 'paused', pause_kind = 'person', next_on = null, due_on = null where id = v_id;
  set local session_replication_role = origin;
  return v_id;
end;
$$;
create function pg_temp.resume(p_plan uuid) returns text language sql as $$
  select pg_temp.act('d1c00000-0000-4000-8000-000000000003', 'resume', jsonb_build_object('plan_id', p_plan, 'reason', 'Back from holiday')) $$;

-- ------------------------------------------------------------------ every week, resumed today, two dates left
select pg_temp.stood_still('week', 21, 8, 2) as w \gset
select is(pg_temp.resume(:'w'), 'saved', 'a weekly plan that stood still for three weeks is resumed');
select is(pg_temp.plan_says(:'w'), 'active next ' || :'today', 'its next date is today');
select is(pg_temp.run(:'today', '09:00'), 1, 'today''s is made');
select is(pg_temp.run(:'today'::date + 5, '09:00'), 1, 'then the last one');
select is(pg_temp.plan_says(:'w'), 'active next -', 'it has no next date any more');
select is(pg_temp.run(:'today'::date + 5, '11:00'), 0, 'the next run makes nothing');
select is(pg_temp.run(:'today'::date + 6, '09:00'), 0, 'nor the day after');
select is(pg_temp.orders(:'w'), '0 7', 'the dates it stood still for have no order');
select is(pg_temp.missed(:'w'), '-', 'and are not called missed');
select ok(pg_temp.items(:'w') not like '%recurring_problem%', 'nobody is asked to look at them');
select is((select count(*) from public.notifications where event_key = 'jobs.recurring_missed'), 0::bigint, 'and nobody is told');

-- ------------------------------------------------------------------ every day, many days ahead, yesterday stood still
select pg_temp.stood_still('day', 1, 3, 5) as d \gset
select is(pg_temp.resume(:'d'), 'saved', 'a daily plan is resumed');
select is(pg_temp.run(:'today', '13:00'), 4, 'the four days that are left are made at once');
select is(pg_temp.run(:'today', '15:00'), 0, 'and no more');
select is(pg_temp.orders(:'d'), '0 1 2 3', 'none for yesterday');

-- ------------------------------------------------------------------ the last date was moved by a person
select pg_temp.stood_still('week', 14, 1, 0) as m \gset
select is(pg_temp.resume(:'m') || ' ' || pg_temp.act(:a_reception, 'change_date', jsonb_build_object('plan_id', :'m', 'original_on', :'today', 'new_on', :'today'::date + 1, 'reason', 'Asked for')), 'saved saved',
  'the only date that is left is moved to tomorrow');
select is(pg_temp.run(:'today', '17:00'), 0, 'nothing today');
select is(pg_temp.run(:'today'::date + 1, '09:00') + pg_temp.run(:'today'::date + 1, '11:00'), 1, 'one order tomorrow');
select is(pg_temp.orders(:'m') || ' ' || pg_temp.missed(:'m'), '0 -', 'that of the date that was moved, and nothing older');

select * from finish();
rollback;
