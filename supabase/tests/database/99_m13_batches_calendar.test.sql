-- Two lists that hid something (findings of 27 December):
--   * route batches offered an order asked for a later day among today's, without a word (DL-5950);
--   * a booked appointment disappeared from the calendar when its day became a holiday or the hours got
--     shorter (DL-5951).
begin;
\ir _fixtures.psql

select no_plan();

\set ws '''d1a00000-0000-4000-8000-000000000002'''

create function pg_temp.try_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'service_role', true);
  begin
    execute p_sql;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  return 'ok';
end;
$$;
create function pg_temp.stage(p_name text) returns uuid
language sql as $$ select id from public.workspace_stages where workspace_id = 'd1a00000-0000-4000-8000-000000000002' and (name = p_name or tag = p_name) order by (name = p_name) desc, sort_order limit 1 $$;
create function pg_temp.at(p_job uuid) returns text
language sql as $$ select s.name from public.jobs j join public.workspace_stages s on s.id = j.stage_id where j.id = p_job $$;
-- One transaction has one now(): each move gets its own minute, as in real life.
create function pg_temp.tick(p_job uuid) returns void
language plpgsql as $$
begin
  alter table public.job_stage_history disable trigger user;
  update public.job_stage_history set created_at = created_at - interval '1 minute' where job_id = p_job;
  alter table public.job_stage_history enable trigger user;
end;
$$;
create function pg_temp.move(p_user uuid, p_job uuid, p_stage text) returns text
language plpgsql as $$
begin
  perform pg_temp.tick(p_job);
  return pg_temp.try_as(p_user, format('select public.move_job_stage(%L, %L, %L)', p_job, pg_temp.stage(p_stage),
                                       case when p_stage in ('Waiting', 'Second hold') then 'Customer asked to wait' end));
end;
$$;
create function pg_temp.new_order(p_mobile text) returns uuid
language plpgsql as $$
declare v uuid;
begin
  if pg_temp.try_as('d1c00000-0000-4000-8000-000000000003', format('select public.create_first_entry(%L::jsonb)',
       jsonb_build_object('branch_id', 'd1b00000-0000-4000-8000-000000000001',
         'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000002'), 'mobile', p_mobile,
         'customer_name', 'Test Person', 'order_source', 'phone', 'needs_text', 'Test request',
         'new_address', jsonb_build_object('address_text', '5 Test Road', 'pin_code', '682020')))) <> 'ok' then
    raise exception 'the order was not made';
  end if;
  select j.id into v from public.jobs j join public.customers c on c.id = j.customer_id where c.mobile = '+91' || p_mobile;
  return v;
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

-- ---------------------------------------------------------------- route batches: the day
select pg_temp.new_order('9811400001') as later \gset
select pg_temp.new_order('9811400002') as today \gset
select pg_temp.new_order('9811400003') as before \gset
select pg_temp.new_order('9811400004') as stopped \gset
select pg_temp.move(:a_reception, x::uuid, 'Ready') from unnest(array[:'later', :'today', :'before', :'stopped']) x;
update public.jobs set requested_on = app.tenant_today(tenant_id) + 3, created_at = now() - interval '2 hours' where id = :'later';
update public.jobs set requested_on = app.tenant_today(tenant_id) - 1 where id = :'before';
update public.jobs set cancel_requested_at = now(), cancel_requested_by = :a_reception, cancel_reason = 'customer_cancelled' where id = :'stopped';
create function pg_temp.batch(p_job text) returns text
language sql as $$
  select coalesce(pg_temp.value_as('d1c00000-0000-4000-8000-000000000003', format(
    'select coalesce(x ->> ''later_day'', ''now'') from jsonb_array_elements(public.route_batch_candidates(%L)) x where x ->> ''id'' = %L',
    'd1b00000-0000-4000-8000-000000000001', p_job)), 'not there')
$$;
select is(pg_temp.batch(:'today'), 'now', 'an order asked for today goes now');
select is(pg_temp.batch(:'before'), 'now', 'one that was asked for earlier goes now too');
select is(pg_temp.batch(:'later'), (app.tenant_today(:tenant_a) + 3)::text, 'one for a later day says which day');
select is(pg_temp.batch(:'stopped'), 'not there', 'one whose cancellation waits for an answer cannot leave and is not offered');
select is(pg_temp.value_as(:a_reception, format('select x ->> ''id'' from jsonb_array_elements(public.route_batch_candidates(%L)) with ordinality e(x, n) order by n desc limit 1', 'd1b00000-0000-4000-8000-000000000001')),
  :'later', 'later days come last, however early they were entered: a long list never pushes out what goes now');

-- ---------------------------------------------------------------- the calendar: what was booked stays
update public.tenant_settings set is_appointments_on = true where tenant_id = :tenant_a;
insert into public.appointment_settings (tenant_id, branch_id, workspace_id, is_slots_on, slot_minutes, jobs_per_slot)
values (:tenant_a, 'd1b00000-0000-4000-8000-000000000001', :ws, true, 60, 2)
on conflict (tenant_id, branch_id, workspace_id) do update set is_slots_on = true, slot_minutes = 60, jobs_per_slot = 2;
update public.branch_hours set is_open = true, opens_at = '09:00', closes_at = '18:00' where tenant_id = :tenant_a and branch_id = 'd1b00000-0000-4000-8000-000000000001';
insert into public.appointment_slots (tenant_id, branch_id, workspace_id, slot_starts_at, slot_ends_at, job_id, created_by)
select :tenant_a, 'd1b00000-0000-4000-8000-000000000001', :ws, (app.tenant_today(:tenant_a) + 3 + x.at) at time zone 'Asia/Kolkata',
       (app.tenant_today(:tenant_a) + 3 + x.at + interval '1 hour') at time zone 'Asia/Kolkata', x.job::uuid, :a_reception
from (values (time '15:00', :'today'), (time '15:00', :'before'), (time '10:00', :'later')) x (at, job);
-- Every slot of the day with a booking: its time, how many, and "outside" when the branch is not open then.
create function pg_temp.day() returns text
language sql as $$
  select coalesce(pg_temp.value_as('d1c00000-0000-4000-8000-000000000003', format($q$
    select string_agg((x ->> 'label') || ' ' || (x ->> 'booked') || '/' || jsonb_array_length(x -> 'jobs')
                      || case when (x ->> 'is_outside')::boolean then ' outside' else '' end, ', ' order by n)
    from jsonb_array_elements(public.appointments_calendar(%L, %L, %L, 1) -> 0 -> 'slots') with ordinality e(x, n)
    where (x ->> 'booked')::int > 0$q$, 'd1b00000-0000-4000-8000-000000000001', 'd1a00000-0000-4000-8000-000000000002',
    app.tenant_today('d1000000-0000-4000-8000-000000000000') + 3)), 'nothing')
$$;
select is(pg_temp.day(), '10:00 1/1, 15:00 2/2', 'the day shows what is booked');
update public.branch_hours set closes_at = '14:00' where tenant_id = :tenant_a and branch_id = 'd1b00000-0000-4000-8000-000000000001';
select is(pg_temp.day(), '10:00 1/1, 15:00 2/2 outside', 'the branch closes earlier: what was booked for later stays, marked');
update public.branch_hours set opens_at = '11:00', closes_at = '18:00' where tenant_id = :tenant_a and branch_id = 'd1b00000-0000-4000-8000-000000000001';
select is(pg_temp.day(), '10:00 1/1 outside, 15:00 2/2', 'it opens later: the early one stays, in its place');
update public.branch_hours set opens_at = '10:30', closes_at = '18:30' where tenant_id = :tenant_a and branch_id = 'd1b00000-0000-4000-8000-000000000001';
select is(pg_temp.day(), '10:00 1/1 outside, 10:30 1/0, 14:30 2/2, 15:30 2/2', 'it opens in the middle of a booking: that one is marked at its own time, and still takes its place');
update public.branch_hours set opens_at = '09:30', closes_at = '15:30' where tenant_id = :tenant_a and branch_id = 'd1b00000-0000-4000-8000-000000000001';
select is(pg_temp.day(), '09:30 1/1, 10:30 1/1, 14:30 2/0, 15:00 2/2 outside', 'the same when it closes in the middle of one');
update public.branch_hours set opens_at = '11:00', closes_at = '18:00' where tenant_id = :tenant_a and branch_id = 'd1b00000-0000-4000-8000-000000000001';
insert into public.branch_holidays (tenant_id, branch_id, holiday_on, name)
values (:tenant_a, 'd1b00000-0000-4000-8000-000000000001', app.tenant_today(:tenant_a) + 3, 'Closed for a day');
select is(pg_temp.day(), '10:00 1/1 outside, 15:00 2/2 outside', 'the day becomes a holiday: every booking stays');
delete from public.branch_holidays where tenant_id = :tenant_a and name = 'Closed for a day';
insert into public.branch_holidays (tenant_id, holiday_on, name) values (:tenant_a, app.tenant_today(:tenant_a) + 3, 'Closed everywhere');
select is(pg_temp.day(), '10:00 1/1 outside, 15:00 2/2 outside', 'the same on a holiday of the whole company');
update public.appointment_slots set released_at = now() where job_id = :'later';
select is(pg_temp.day(), '15:00 2/2 outside', 'a booking that was given back does not');
select is(pg_temp.value_as(:b_owner, format('select public.appointments_calendar(%L, %L, %L, 1)::text', 'd1b00000-0000-4000-8000-000000000001', :ws, app.tenant_today(:tenant_a) + 3)),
  '[]', 'another company sees nothing');

select * from finish();
rollback;
