-- "Kept for later" ends when the order goes on (DL-5949). Until then it waits for its call-back day; from
-- the first step on it is an order like any other: it counts at its stage, its delay is watched, the
-- nightly close takes it, and it counts for the day it goes on, not for the day it was first asked for.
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
create function pg_temp.later_order(p_mobile text) returns uuid
language plpgsql as $$
declare v uuid; v_said text;
begin
  v_said := pg_temp.try_as('d1c00000-0000-4000-8000-000000000003', format('select public.create_first_entry(%L::jsonb)',
       jsonb_build_object('branch_id', 'd1b00000-0000-4000-8000-000000000001',
         'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000002'), 'mobile', p_mobile,
         'customer_name', 'Test Person', 'order_source', 'phone', 'needs_text', 'Test request',
         'is_deferred', true, 'defer_reason', 'will_call_back', 'call_back_on', app.tenant_today('d1000000-0000-4000-8000-000000000000') + 2,
         'new_address', jsonb_build_object('address_text', '5 Test Road', 'pin_code', '682020'))));
  if v_said <> 'ok' then
    raise exception 'the order was not made: %', v_said;
  end if;
  select j.id into v from public.jobs j join public.customers c on c.id = j.customer_id where c.mobile = '+91' || p_mobile;
  -- It was asked for five days ago.
  update public.jobs set requested_on = requested_on - 5 where id = v;
  return v;
end;
$$;
create function pg_temp.team(p_job uuid) returns text
language sql as $$
  select pg_temp.try_as('d1c00000-0000-4000-8000-000000000003', format('select public.set_job_dispatch(%L, %L::jsonb)', p_job,
    jsonb_build_object('assigned_staff_id', 'd1c00000-0000-4000-8000-000000000006', 'transport_option_id',
      (select id from public.transport_options where tenant_id = 'd1000000-0000-4000-8000-000000000000' and not needs_driver and not is_external order by sort_order limit 1))))
$$;
create function pg_temp.later(p_job uuid) returns text
language sql as $$
  select case when j.is_deferred then 'later' else 'now' end || ', asked for ' ||
         case j.requested_on - app.tenant_today(j.tenant_id) when 0 then 'today' else (j.requested_on - app.tenant_today(j.tenant_id))::text end
  from public.jobs j where j.id = p_job
$$;
insert into public.workspace_stages (tenant_id, workspace_id, name, tag, sort_order) values (:tenant_a, :ws, 'Waiting', 'on_hold', 40);

select pg_temp.later_order('9811300001') as j \gset
select is(pg_temp.later(:'j'), 'later, asked for -5', 'an order is kept for later');
select is(pg_temp.move(:a_reception, :'j', 'Waiting'), 'ok', 'put on hold');
select is(pg_temp.later(:'j'), 'later, asked for -5', 'it stays kept for later');
select is(pg_temp.move(:a_reception, :'j', 'New'), 'ok', 'and back');
select is(pg_temp.later(:'j'), 'later, asked for -5', 'still kept for later');
select is(pg_temp.move(:a_reception, :'j', 'Ready'), 'ok', 'the customer calls: the order goes on');
select is(pg_temp.later(:'j'), 'now, asked for today', 'it is an order of today');
select is((select call_back_on - app.tenant_today(tenant_id) || defer_reason from public.jobs where id = :'j'), '2will_call_back',
  'what was agreed stays on the order');
select ok(exists (select 1 from public.activity_log where record_id = :'j' and action = 'jobs.job.updated' and new_values ->> 'is_deferred' = 'false'),
  'and the change is in the activity log');

-- ---------------------------------------------------------------- straight on, and an order for a later day
select pg_temp.later_order('9811300002') as k \gset
update public.jobs set requested_on = app.tenant_today(tenant_id) + 3 where id = :'k';
select pg_temp.team(:'k');
select is(pg_temp.move(:a_reception, :'k', 'dispatched'), 'ok', 'an order kept for later is sent out at once');
select is(pg_temp.later(:'k'), 'now, asked for 3', 'a day that was agreed for later stays');
select is((select app.trip_order_state(j) from public.jobs j where j.id = :'k'), 'out', 'and it counts as out');

-- ---------------------------------------------------------------- what counts it
create function pg_temp.board() returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
  perform set_config('role', 'authenticated', true);
  v := public.today_board() -> 'stages' -> 'totals';
  perform set_config('role', 'none', true);
  return v;
end;
$$;
select pg_temp.later_order('9811300003') as m \gset
select pg_temp.board() as before \gset
select pg_temp.move(:a_reception, :'m', 'Ready');
select pg_temp.board() as after \gset
select is((:'after'::jsonb ->> 'deferred')::int - (:'before'::jsonb ->> 'deferred')::int, -1, 'the home page counts one fewer kept for later');
select is((:'after'::jsonb ->> 'ready')::int - (:'before'::jsonb ->> 'ready')::int, 1, 'and one more at Ready');

-- ---------------------------------------------------------------- it is late from the moment it goes on, not from midnight
update public.branch_hours set opens_at = '00:00', closes_at = '23:59', is_open = true where tenant_id = :tenant_a;
insert into public.delay_alert_settings (tenant_id, workspace_id, dispatch_within_minutes) values (:tenant_a, :ws, 60)
on conflict (tenant_id, workspace_id) do update set dispatch_within_minutes = 60;
-- The order was made, and its day began, long before it goes on.
alter table public.job_stage_history disable trigger user;
update public.job_stage_history set created_at = created_at - interval '5 days' where job_id = :'m' and event = 'entered';
alter table public.job_stage_history enable trigger user;
create function pg_temp.late(p_job uuid, p_at timestamptz) returns text
language sql as $$ select coalesce((select d.started_at::text from app.delay_alert_due(p_at) d where d.job_id = p_job), 'not late') $$;
select is(pg_temp.late(:'m', now() + interval '30 minutes'), 'not late', 'half an hour later it is not late');
select is(pg_temp.late(:'m', now() + interval '26 hours'), now()::text, 'after its time it is, counted from when it went on');
select is(app.delay_alert_next_due(now() + interval '1 minute') <= now() + interval '60 minutes', true, 'and the every-minute job looks at it in time');

-- ---------------------------------------------------------------- an order that went on before this rule
select pg_temp.later_order('9811300004') as o \gset
select pg_temp.move(:a_reception, :'o', 'Ready');
update public.jobs set is_deferred = true, requested_on = app.tenant_today(tenant_id) - 4 where id = :'o';
select pg_temp.team(:'o');
select is(pg_temp.move(:a_reception, :'o', 'dispatched'), 'ok', 'an order that still has the mark at Ready is sent out');
select is(pg_temp.later(:'o'), 'now, asked for -4', 'the mark goes, its day stays: it went on earlier');

-- ---------------------------------------------------------------- the nightly close
-- Tomorrow's close: an order is only closed at a moment after it was made, and this one is made now, whatever the hour.
update public.jobs set requested_on = app.tenant_today(tenant_id) - 1 where id = :'m';
update public.tenant_settings set is_auto_close_on = true, auto_close_at = '22:00' where tenant_id = :tenant_a;
update public.tenant_settings set auto_close_set_at = null where tenant_id = :tenant_a;
select app.run_order_auto_close((app.tenant_today(:tenant_a) + 1 + time '22:05') at time zone 'Asia/Kolkata');
select ok(exists (select 1 from public.job_stage_history h where h.job_id = :'m' and h.event in ('auto_closed', 'auto_close_skipped')),
  'the nightly close looks at it');

select * from finish();
rollback;
