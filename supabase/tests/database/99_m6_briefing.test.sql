-- M6, morning briefing (Phase 2 section 11.6): once per person per day at the company's own time, a
-- day not closed first, a quiet day too; no customer names in the alert; every number on the page is
-- the number of the list it opens; who sees which location and which line; the Owner's switch.
begin;
\ir _fixtures.psql
\ir _m5_month.psql
select no_plan();

-- A moment today (or n days from now) by the company's own clock.
create function pg_temp.at(p_time text, p_days int default 0) returns timestamptz
language sql as $$ select ((app.tenant_today('d1000000-0000-4000-8000-000000000000') + p_days)::text || ' ' || p_time)::timestamp at time zone 'Asia/Kolkata' $$;
create function pg_temp.sent(p_user uuid) returns integer
language sql as $$ select count(*)::int from public.notifications where recipient_staff_id = p_user and event_key = 'insights.morning_briefing' $$;
create function pg_temp.last_params(p_user uuid) returns jsonb
language sql as $$ select params from public.notifications where recipient_staff_id = p_user and event_key = 'insights.morning_briefing' order by params ->> 'day' desc limit 1 $$;
create function pg_temp.page(p_user uuid, p_day date default null) returns jsonb
language sql as $$ select pg_temp.read_as(p_user, format('select public.morning_briefing(%L)', p_day)) $$;
create function pg_temp.at_branch(p_page jsonb, p_branch uuid) returns jsonb
language sql as $$ select b from jsonb_array_elements(p_page -> 'branches') b where b ->> 'id' = p_branch::text $$;
create function pg_temp.save(p_user uuid, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform public.keyed_action('briefing_action', v_session, '198.51.100.61', 'save', p_args, gen_random_uuid()::text);
  return 'saved';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return coalesce(nullif(v_hint, ''), v_state);
end;
$$;
create function pg_temp.limit_to(p_user uuid, p_area text) returns void
language plpgsql as $$
begin
  update public.staff_module_exclusions set is_active = false where staff_id = p_user;
  if p_area is not null then
    insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area)
    values ('d1000000-0000-4000-8000-000000000000', p_user, 'd1b00000-0000-4000-8000-000000000001', p_area)
    on conflict (staff_id, branch_id, area) do update set is_active = true;
  end if;
end;
$$;
-- Nothing sent yet in this test, whatever the seeds or a real minute job did before it.
delete from app.briefing_days;

-- ======================================================================== the switch and the time
select is((select concat_ws(' ', is_morning_briefing_on, morning_briefing_at) from public.tenant_settings where tenant_id = :tenant_a), 't 08:00:00', 'on, at 8:00, unless changed');
select is(pg_temp.save(:a_manager, '{"is_on": false, "at": "08:00"}'), 'not_allowed', 'only the Owner changes it');
select is(pg_temp.save(:a_owner, '{"is_on": true, "at": "25:00"}'), 'value_invalid', 'a time that does not exist');
select is(pg_temp.save(:a_owner, '{"is_on": true, "at": "14:00"}'), 'briefing_time_invalid', 'nor one in the afternoon');
select is(pg_temp.save(:a_owner, '{"at": "08:00"}'), 'value_invalid', 'on or off has to be said');
select is(pg_temp.save(:a_owner, '{"is_on": true, "at": "07:30"}'), 'saved', 'the Owner changes the time');
select ok(exists (select 1 from public.activity_log where tenant_id = :tenant_a and record_type = 'tenant_settings' and new_values ? 'morning_briefing_at'), 'and it is in the audit trail');
select is((select concat_ws(' ', is_morning_briefing_on, morning_briefing_at) from public.tenant_settings where tenant_id = :tenant_b), 't 08:00:00', 'another company keeps its own');

-- Changed after the new time has passed: it starts tomorrow, not at once.
delete from app.briefing_days;
update public.tenant_settings set morning_briefing_at = '04:00' where tenant_id = :tenant_a;
select is((select count(*)::int from app.briefing_days where tenant_id = :tenant_a and day = :today), case when (now() at time zone 'Asia/Kolkata')::time >= '04:00' then 1 else 0 end, 'a time that has passed today waits for tomorrow');
delete from app.briefing_days;
update public.tenant_settings set morning_briefing_at = '08:00' where tenant_id = :tenant_a;
delete from app.briefing_days;
-- The same at a fixed hour: a clock that shows between 6 and 7 in the morning now.
create temp table clock as select time_zone as own, format('Etc/GMT%s', to_char(-(((6 - extract(hour from now() at time zone 'UTC')::int + 35) % 24) - 11), 'SGFM90')) as six
from public.tenant_settings where tenant_id = :tenant_a;
create function pg_temp.day_row() returns text language sql as $$
  select coalesce((select coalesce(d.recipients::text, 'passed over') from app.briefing_days d, public.tenant_settings ts
                   where ts.tenant_id = d.tenant_id and d.tenant_id = 'd1000000-0000-4000-8000-000000000000' and d.day = (now() at time zone ts.time_zone)::date), 'to come') $$;
update public.tenant_settings set time_zone = (select six from clock) where tenant_id = :tenant_a;
select is((select extract(hour from now() at time zone time_zone)::int from public.tenant_settings where tenant_id = :tenant_a), 6, 'the clock of this test');
select is(pg_temp.day_row(), 'to come', '8:00 is still to come');
update public.tenant_settings set morning_briefing_at = '05:00' where tenant_id = :tenant_a;
select is(pg_temp.day_row(), 'passed over', '5:00 has passed: from tomorrow');
update public.tenant_settings set morning_briefing_at = '09:00' where tenant_id = :tenant_a;
select is(pg_temp.day_row(), 'to come', 'moved again to a time that has not passed: today after all');
update public.tenant_settings set morning_briefing_at = '05:00' where tenant_id = :tenant_a;
delete from app.briefing_days where tenant_id = :tenant_a;
update public.tenant_settings set morning_briefing_at = '05:00', is_morning_briefing_on = true where tenant_id = :tenant_a;
select is(pg_temp.day_row(), 'to come', 'saved again without a change: a briefing that failed is still tried again');
insert into app.briefing_days (tenant_id, day, recipients) select tenant_id, (now() at time zone time_zone)::date, 3 from public.tenant_settings where tenant_id = :tenant_a;
update public.tenant_settings set morning_briefing_at = '09:00' where tenant_id = :tenant_a;
select is(pg_temp.day_row(), '3', 'one that went out never goes out twice');
update public.tenant_settings set time_zone = (select own from clock), morning_briefing_at = '08:00' where tenant_id = :tenant_a;
delete from app.briefing_days;

-- ======================================================================== once a day
select is(app.run_morning_briefings(pg_temp.at('07:59')), 0, 'one minute too early: nobody');
select cmp_ok(app.run_morning_briefings(pg_temp.at('08:00')), '>', 0, 'at 8:00 it goes out');
select is(pg_temp.sent(:a_owner), 1, 'the Owner has one');
select is(pg_temp.sent(:a_manager), 1, 'the manager of a location has one');
select is((select count(*)::int from unnest(array[:a_reception, :a_cashier, :a_verifier, :a_field1, :a_field2]::uuid[]) p where pg_temp.sent(p) > 0), 0, 'nobody else has');
select is(app.run_morning_briefings(pg_temp.at('08:00')), 0, 'the same minute twice');
select is(app.run_morning_briefings(pg_temp.at('08:01')), 0, 'the next minute');
select is(app.run_morning_briefings(pg_temp.at('18:00')), 0, 'and the evening add none');
select is(pg_temp.sent(:a_owner), 1, 'still one');
select cmp_ok(app.run_morning_briefings(pg_temp.at('10:40', 1)), '>', 0, 'a job that runs late still sends that day''s');
select is(pg_temp.sent(:a_owner), 2, 'one for each day');
select is(pg_temp.last_params(:a_owner) ->> 'day', (:today + 1)::text, 'for the day it is');
select is(pg_temp.sent(:b_owner), 2, 'the other company gets its own');
select ok((select bool_and(link_path = '/briefing?day=' || (params ->> 'day')) from public.notifications where event_key = 'insights.morning_briefing'), 'it opens the briefing of its day');
select ok('insights.morning_briefing' = any (app.push_events()), 'and it goes to the phone as well');

update public.tenant_settings set is_morning_briefing_on = false where tenant_id = :tenant_a;
do $$ begin perform app.run_morning_briefings(pg_temp.at('08:00', 2)); end $$;
select is(pg_temp.sent(:a_owner) || ' ' || pg_temp.sent(:b_owner), '2 3', 'switched off: that company gets none');
update public.tenant_settings set is_morning_briefing_on = true where tenant_id = :tenant_a;

update public.staff_profiles set status = 'disabled', disabled_at = now() where id = :a_manager;
do $$ begin perform app.run_morning_briefings(pg_temp.at('08:00', 3)); end $$;
select is(pg_temp.sent(:a_manager) || ' ' || pg_temp.sent(:a_owner), '2 3', 'nobody who left');
update public.staff_profiles set status = 'active', disabled_at = null where id = :a_manager;

-- A company in another time zone: its own 8:00.
update public.tenant_settings set time_zone = 'America/New_York' where tenant_id = :tenant_b;
delete from app.briefing_days where tenant_id = :tenant_b;
create temp table ny as select ((app.tenant_today(:tenant_b) + 9)::text || ' 08:00')::timestamp at time zone 'America/New_York' as eight, pg_temp.sent(:b_owner) as before;
do $$ begin perform app.run_morning_briefings((select eight - interval '1 minute' from ny)); end $$;
select is(pg_temp.sent(:b_owner) - before, 0, 'one minute before its own 8:00: nothing') from ny;
do $$ begin perform app.run_morning_briefings((select eight from ny)); end $$;
select is(pg_temp.sent(:b_owner) - before, 1, 'at its own 8:00 it goes out') from ny;

-- The one every-minute job sends it.
delete from public.notifications where event_key = 'insights.morning_briefing' and tenant_id = :tenant_a;
delete from app.briefing_days where tenant_id = :tenant_a;
select ok((app.run_every_minute(pg_temp.at('08:00', 20)) ->> 'briefings')::int > 0, 'the every-minute job sends it');
select is(pg_temp.sent(:a_owner), 1, 'once');
do $$ begin perform app.run_every_minute(pg_temp.at('08:01', 20)); end $$;
select is(pg_temp.sent(:a_owner), 1, 'also when it runs again');
select is((select count(*)::int from cron.job where command ilike '%briefing%'), 0, 'with no job of its own');

-- ======================================================================== what the alert says
delete from public.notifications where event_key = 'insights.morning_briefing';
delete from app.briefing_days;
-- The morning after day 5 of the test month: one order was cancelled on day 4, one late order started on day 5.
do $$ begin perform app.run_morning_briefings(pg_temp.at('08:00', -4)); end $$;
select is((select string_agg(k, ' ' order by k) from jsonb_object_keys(pg_temp.last_params(:a_owner)) k), 'cancelled completed day late not_closed places planned variant', 'only counts, the day and names of locations: no customer, no amount, no staff name');
select is(pg_temp.last_params(:a_owner) ->> 'variant', 'not_closed', 'a day not closed is said first');
select ok(position((select name from public.branches where id = :a_branch_parent) in pg_temp.last_params(:a_owner) ->> 'places') > 0, 'with the location');
select is(pg_temp.last_params(:a_owner) ->> 'late', '1', 'the late order of yesterday');

insert into public.day_closes (tenant_id, branch_id, business_date, expected_desk_cash_amount, counted_desk_cash_amount, request_key, created_by)
select distinct p.tenant_id, p.branch_id, p.business_date, 0, 0, gen_random_uuid(), :a_owner::uuid
from public.payments p where p.tenant_id = :tenant_a on conflict do nothing;
insert into public.day_closes (tenant_id, branch_id, business_date, expected_desk_cash_amount, counted_desk_cash_amount, request_key, created_by)
select distinct h.tenant_id, h.branch_id, h.business_date, 0, 0, gen_random_uuid(), :a_owner::uuid
from public.cash_handovers h where h.tenant_id = :tenant_a on conflict do nothing;
delete from public.notifications where event_key = 'insights.morning_briefing';
delete from app.briefing_days;
do $$ begin perform app.run_morning_briefings(pg_temp.at('08:00', -4)); end $$;
select is(pg_temp.last_params(:a_owner) ->> 'variant', 'full', 'every day closed: the plain briefing');
do $$ begin perform app.run_morning_briefings(pg_temp.at('08:00', 20)); end $$;
select is(pg_temp.last_params(:a_owner) - 'day' - 'planned' - 'places', '{"variant": "quiet", "not_closed": 0, "completed": 0, "late": 0, "cancelled": 0}'::jsonb, 'a quiet day still gets one, and it says so');

-- ======================================================================== the page: every number is its list's
create temp table lines (day int, branch uuid, line text, shown numeric, list numeric);
create function pg_temp.compare(p_user uuid) returns void
language plpgsql as $$
declare d int; v_page jsonb; v_b jsonb; v_branch uuid; v_day date; f jsonb;
begin
  delete from lines;
  foreach d in array array[1, 4, 5, 6, 7, 8, 9, 10] loop
    v_day := app.tenant_today('d1000000-0000-4000-8000-000000000000') - d;
    v_page := pg_temp.page(p_user, v_day + 1);
    for v_b in select * from jsonb_array_elements(v_page -> 'branches') loop
      v_branch := (v_b ->> 'id')::uuid;
      f := jsonb_build_object('branch_id', v_branch, 'from', v_day, 'to', v_day);
      insert into lines values
        (d, v_branch, 'completed', (v_b ->> 'completed')::numeric, (pg_temp.run(p_user, 'jobs_completed', f) ->> 'count')::numeric),
        (d, v_branch, 'late', (v_b ->> 'late')::numeric, (pg_temp.run(p_user, 'jobs_late', f) ->> 'count')::numeric),
        (d, v_branch, 'cancelled', (v_b ->> 'cancelled')::numeric, (pg_temp.run(p_user, 'jobs_cancelled', f) ->> 'count')::numeric),
        (d, v_branch, 'planned', (v_b ->> 'planned')::numeric, (pg_temp.run(p_user, 'jobs_planned', f || jsonb_build_object('from', v_day + 1, 'to', v_day + 1)) ->> 'count')::numeric),
        (d, v_branch, 'billed', (v_b ->> 'billed')::numeric, coalesce(pg_temp.total(pg_temp.run(p_user, 'day_end', f), 'billed'), 0)),
        (d, v_branch, 'received', (v_b ->> 'received')::numeric, coalesce(pg_temp.total(pg_temp.run(p_user, 'day_end', f), 'received'), 0)),
        (d, v_branch, 'held', (v_b ->> 'held')::numeric, coalesce(pg_temp.total(pg_temp.run(p_user, 'cash_handover', f), 'held'), 0)),
        (d, v_branch, 'driver_held', (v_b ->> 'driver_held')::numeric, coalesce(pg_temp.total(pg_temp.run(p_user, 'driver_cash', f), 'held'), 0)),
        (d, v_branch, 'complaints', (v_b ->> 'complaints')::numeric,
           jsonb_array_length(pg_temp.read_as(p_user, format('select public.complaints_list(%L)', jsonb_build_object('branch_id', v_branch))) -> 'items'));
    end loop;
  end loop;
end;
$$;
insert into public.complaints (tenant_id, branch_id, customer_id, complaint_number, category_id, description, status, created_by, assigned_staff_id)
select :tenant_a, b.b::uuid, :c1, 'CP-96000' || b.n, (select id from public.choice_lists where tenant_id = :tenant_a and list_key ilike '%complaint%' limit 1), 'Briefing test', b.st, :a_reception, :a_manager
from (values (1, :a_branch_parent, 'open'), (2, :a_branch_parent, 'in_progress'), (3, :a_branch_child, 'open')) b(n, b, st);
select pg_temp.compare(:a_owner);
select is((select count(*)::int from lines where shown is null or list is null), 0, 'the Owner sees every line of every location, and may open every list');
select results_eq($$ select day, line, shown from lines where shown is distinct from list $$, $$ select 0, ''::text, 0::numeric where false $$, 'every number equals the list it opens');
select ok((select bool_and(x.n > 0) from (select line, count(*) filter (where shown <> 0) as n from lines group by line) x), 'and none of the lines is nothing on every day, so the comparison means something');
select pg_temp.compare(:a_manager);
select is((select count(*)::int from lines where shown is distinct from list), 0, 'the same for the manager');
select is((select count(distinct branch)::int from lines), 2, 'who manages a location and the one under it');

-- One person with cash of two locations: the whole amount stands where they last collected, once.
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, collected_by_staff_id, is_desk_collection, business_date, request_key, created_by, created_at)
select :tenant_a, b.b::uuid, pg_temp.job('PD-950004'), pg_temp.job('PD-950004'), 'final', pg_temp.mode(:tenant_a, 'cash'), true, b.amount, :a_field2, false, :today, gen_random_uuid(), :a_reception, now() + b.later
from (values (:a_branch_parent, 70, interval '1 minute'), (:a_branch_child, 30, interval '2 minutes')) b(b, amount, later);
select pg_temp.compare(:a_owner);
select is((select string_agg(distinct format('%s %s: %s, list %s', line, branch, shown, list), '; ') from lines where shown is distinct from list), null, 'cash of two locations is counted once, as in the list');
select is((select count(*)::int from jsonb_array_elements(pg_temp.page(:a_owner) -> 'branches') b, jsonb_array_elements(b -> 'holders') h
           where h ->> 'name' = (select full_name from public.staff_profiles where id = :a_field2)), 1, 'and the person is named once');
-- Who is not shown the location where that person last collected still sees their cash, as in the list.
insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area) values (:tenant_a, :a_manager, :a_branch_child, 'money');
select pg_temp.compare(:a_manager);
select is((select string_agg(distinct format('%s %s: %s, list %s', line, branch, shown, list), '; ') from lines where shown is distinct from list and branch = :a_branch_parent), null, 'the manager of one location reads the same cash as in the list');
select is((select count(*)::int from jsonb_array_elements(pg_temp.page(:a_manager) -> 'branches') b, jsonb_array_elements(b -> 'holders') h
           where b ->> 'id' = :a_branch_parent and h ->> 'name' = (select full_name from public.staff_profiles where id = :a_field2)), 1, 'and does not miss who holds it');
delete from public.staff_module_exclusions where staff_id = :a_manager and branch_id = :a_branch_child and area = 'money';

-- The alert has the page's numbers.
delete from public.notifications where event_key = 'insights.morning_briefing';
delete from app.briefing_days;
do $$ begin perform app.run_morning_briefings(pg_temp.at('08:00', -4)); end $$;
select is(pg_temp.last_params(p.id) - 'day' - 'places' - 'variant' - 'not_closed',
  (select jsonb_build_object('completed', sum((b ->> 'completed')::int), 'late', sum((b ->> 'late')::int), 'cancelled', sum((b ->> 'cancelled')::int), 'planned', sum((b ->> 'planned')::int))
   from jsonb_array_elements(pg_temp.page(p.id, :today - 4) -> 'branches') b), 'the alert says the page''s numbers: ' || p.who)
from (values (:a_owner::uuid, 'the Owner'), (:a_manager::uuid, 'the manager')) p(id, who);

-- Days not closed: first, with the location and the days, only where money moved.
delete from public.notifications where event_key = 'insights.morning_briefing';
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
select :tenant_a, :a_branch_parent, pg_temp.job('PD-950004'), pg_temp.job('PD-950004'), 'final', pg_temp.mode(:tenant_a, 'upi'), false, 5, :a_reception, true, :today - d, gen_random_uuid(), :a_reception
from (values (12), (13), (33)) x(d);
select is(pg_temp.page(:a_owner, :today) -> 'not_closed', jsonb_build_array(jsonb_build_object('branch_id', :a_branch_parent, 'branch_name', (select name from public.branches where id = :a_branch_parent),
  'days', jsonb_build_array(:today - 13, :today - 12), 'can_close', true)), 'days not closed of the last 31 days, oldest first');
select is(pg_temp.page(:a_owner, :today - 12) -> 'not_closed' -> 0 -> 'days', to_jsonb(array[:today - 33, :today - 13]), 'the briefing of an earlier day looks at the days before that day');

-- Follow-ups: one number for the whole list.
select is((pg_temp.page(p.id) ->> 'follow_ups')::int, jsonb_array_length(pg_temp.read_as(p.id, $$ select public.follow_up_list('{}') $$) -> 'rows'), 'follow-ups due, as on their own page: ' || p.who)
from (values (:a_owner::uuid, 'the Owner'), (:a_manager::uuid, 'the manager')) p(id, who);

-- The card on Today: the same page without what the card does not show.
select is(pg_temp.read_as(:a_owner, format('select public.morning_briefing(%L, true)', :today - 4)),
  (select p || jsonb_build_object('branches', (select jsonb_agg(b - array['billed', 'received', 'held', 'driver_held', 'holders', 'complaints'] order by n) from jsonb_array_elements(p -> 'branches') with ordinality x(b, n)))
   from pg_temp.page(:a_owner, :today - 4) p), 'the short page is the same page without money, cash and complaints');
select is(pg_temp.read_as(:a_owner, 'select public.morning_briefing(null, true)') ? 'follow_ups', false, 'nor follow-ups');

-- ======================================================================== who sees what
select ok((select bool_and(pg_temp.page(p) is null) from unnest(array[:a_reception, :a_cashier, :a_field1]::uuid[]) p), 'nobody else opens it');
select is((select string_agg(distinct b ->> 'id', ',') from jsonb_array_elements(pg_temp.page(:b_owner) -> 'branches') b), :b_branch, 'the other company sees its own location only');
select is(pg_temp.page(:a_owner, :today + 1), null, 'no briefing of a day to come');
select is(pg_temp.page(:a_owner, :today - 40), null, 'nor of one long ago');
select is(jsonb_typeof(pg_temp.at_branch(pg_temp.page(:a_manager), :a_branch_parent) -> 'holders'), 'array', 'the manager sees who holds the cash');
select is((select sum((h ->> 'amount')::numeric) from jsonb_array_elements(pg_temp.at_branch(pg_temp.page(:a_manager), :a_branch_parent) -> 'holders') h),
  (select (b ->> 'held')::numeric + (b ->> 'driver_held')::numeric from pg_temp.at_branch(pg_temp.page(:a_manager), :a_branch_parent) b), 'and the names add up to the total');

create temp table cashless as select * from public.role_permissions where permission_key = 'money.view_all_cash' and role_id = (select role_id from public.staff_profiles where id = :a_manager);
delete from public.role_permissions where id in (select id from cashless);
select is(pg_temp.at_branch(pg_temp.page(:a_manager), :a_branch_parent) -> 'holders', null, 'without "See all cash" no names');
insert into public.role_permissions select * from cashless;

select pg_temp.limit_to(:a_manager, 'money');
select is((select string_agg(k, ' ' order by k) from jsonb_object_keys(pg_temp.at_branch(pg_temp.page(:a_manager), :a_branch_parent)) k), 'cancelled complaints completed id late name planned plans_ending', 'Money off at a location: no money line there');
select is(pg_temp.page(:a_manager) -> 'not_closed', '[]'::jsonb, 'nor its days not closed');
select pg_temp.limit_to(:a_manager, 'jobs');
select is((select string_agg(k, ' ' order by k) from jsonb_object_keys(pg_temp.at_branch(pg_temp.page(:a_manager), :a_branch_parent)) k), 'billed driver_held held holders id name received', 'Orders off: no order line');
select pg_temp.limit_to(:a_manager, 'insights');
select is(pg_temp.at_branch(pg_temp.page(:a_manager), :a_branch_parent), null, 'Insights off: not that location at all');
select isnt(pg_temp.at_branch(pg_temp.page(:a_manager), :a_branch_child), null, 'the other one stays');
delete from app.briefing_days;
delete from public.notifications where event_key = 'insights.morning_briefing';
do $$ begin perform app.run_morning_briefings(pg_temp.at('08:00', -4)); end $$;
select is((pg_temp.last_params(:a_manager) ->> 'late')::int, 0, 'and the alert leaves that location out too');
select pg_temp.limit_to(:a_manager, null);

-- The page of someone who may open no list says nothing, and gets no alert.
create temp table taken as select * from public.role_permissions where permission_key in ('insights.view_reports', 'insights.view_money_reports', 'money.close_day', 'jobs.manage_complaints') and role_id = (select role_id from public.staff_profiles where id = :a_manager);
delete from public.role_permissions where id in (select id from taken where permission_key <> 'jobs.manage_complaints');
delete from app.briefing_days;
delete from public.notifications where event_key = 'insights.morning_briefing';
do $$ begin perform app.run_morning_briefings(pg_temp.at('08:00', -4)); end $$;
select is(pg_temp.last_params(:a_manager), jsonb_build_object('day', :today - 4, 'variant', 'open'), 'a manager who may only open complaints gets one that says nothing about orders or closed days');
create temp table lead_keys as select * from public.role_permissions where permission_key in ('leads.work_own', 'leads.import_assign', 'jobs.view_queue') and role_id = (select role_id from public.staff_profiles where id = :a_manager);
delete from public.role_permissions where id in (select id from taken) or id in (select id from lead_keys);
select is(pg_temp.page(:a_manager) - 'follow_ups', pg_temp.page(:a_manager), 'nor does the page show follow-ups then');
delete from app.briefing_days;
delete from public.notifications where event_key = 'insights.morning_briefing';
do $$ begin perform app.run_morning_briefings(pg_temp.at('08:00', -4)); end $$;
select is(pg_temp.sent(:a_manager), 0, 'someone who may open none of it gets no alert');
insert into public.role_permissions select * from taken union all select * from lead_keys;

-- The person in charge who closes the day, without any money right: the days not closed, nothing else of money.
delete from public.role_permissions where id in (select id from taken where permission_key <> 'insights.view_reports');
update public.branches set in_charge_staff_id = :a_manager, is_in_charge_day_closer = true where id = :a_branch_child;
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
select :tenant_a, :a_branch_child, pg_temp.job('PD-950004'), pg_temp.job('PD-950004'), 'final', pg_temp.mode(:tenant_a, 'upi'), false, 5, :a_reception, true, :today - 15, gen_random_uuid(), :a_reception;
delete from app.briefing_days;
delete from public.notifications where event_key = 'insights.morning_briefing';
do $$ begin perform app.run_morning_briefings(pg_temp.at('08:00', -4)); end $$;
select is(pg_temp.last_params(:a_manager) ->> 'places', (select name from public.branches where id = :a_branch_child), 'the person in charge who closes the day is told about that location only');
select is((select string_agg(o ->> 'branch_id', ',') from jsonb_array_elements(pg_temp.page(:a_manager, :today - 4) -> 'not_closed') o), :a_branch_child, 'and the page says the same');
insert into public.role_permissions select * from taken where permission_key <> 'insights.view_reports';

-- Many large companies at the same minute: after 20 seconds no new one is begun, the next minute goes on.
delete from app.briefing_days;
create temp table due as select count(*)::int as n from public.tenant_settings;
do $$ begin perform app.run_morning_briefings(pg_temp.at('08:00', 20), interval '0'); end $$;
select is((select count(*)::int from app.briefing_days), 1, 'the time is over after one: the others wait');
do $$ begin perform app.run_morning_briefings(pg_temp.at('08:00', 20), interval '0'); end $$;
select is((select count(*)::int from app.briefing_days), 2, 'and the next minute goes on with them');

-- One company fails: the others get theirs, the fault is noted, and the next minute tries again.
delete from app.briefing_days;
delete from public.notifications where event_key = 'insights.morning_briefing';
create function pg_temp.break_a() returns trigger language plpgsql as $$ begin if current_setting('homedesk.test_break', true) = 'on' and new.tenant_id = 'd1000000-0000-4000-8000-000000000000' and new.event_key = 'insights.morning_briefing' then raise exception 'broken on purpose'; end if; return new; end $$;
create trigger break_a before insert on public.notifications for each row execute function pg_temp.break_a();
-- Switched off by a setting: dropping it would wait for the every-minute job of the same database.
select set_config('homedesk.test_break', 'on', true);
do $$ begin perform app.run_morning_briefings(pg_temp.at('08:00', -4)); end $$;
select is(pg_temp.sent(:a_owner) || ' ' || pg_temp.sent(:b_owner), '0 1', 'one company fails, the other still gets it');
select set_config('homedesk.test_break', 'off', true);
do $$ begin perform app.run_morning_briefings(pg_temp.at('08:01', -4)); end $$;
select is(pg_temp.sent(:a_owner) || ' ' || pg_temp.sent(:b_owner), '1 1', 'the next minute it goes out there, and nobody gets a second one');

-- ======================================================================== closed doors
select is((select count(*)::int from (values ('app.run_morning_briefings(timestamptz,interval)'), ('app.briefing_orders(uuid,uuid[],date)'), ('app.briefing_cash(uuid,uuid[])'), ('app.briefing_days_open(uuid,uuid[],date)')) f(n)
  where has_function_privilege('authenticated', f.n, 'execute') or has_function_privilege('anon', f.n, 'execute')), 0, 'nobody signed in calls the inner functions');
select ok(not has_function_privilege('anon', 'public.morning_briefing(date,boolean)', 'execute'), 'nor the page without signing in');
select ok(not has_function_privilege('authenticated', 'public.briefing_action(uuid,inet,text,jsonb)', 'execute'), 'nor the save directly');
select ok(not has_table_privilege('authenticated', 'app.briefing_days', 'select'), 'nor read what was sent');

-- A company that is removed takes these rows with it.
insert into app.briefing_days (tenant_id, day, recipients) values (:tenant_b, '2001-01-01', 1);
set constraints all immediate;
do $$ begin perform app.p4_remove_tenant_data('e2000000-0000-4000-8000-000000000000'); end $$;
select is((select count(*)::int from app.briefing_days where tenant_id = :tenant_b), 0, 'a removed company leaves nothing here');

select * from finish();
rollback;
