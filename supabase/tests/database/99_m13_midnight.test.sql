-- The company's own day (M13): a day that the database writes on a record is the day on the company's
-- calendar, also in the hours when the world's clock (UTC) shows another one. In India that is every
-- night from midnight to half past five. Every action of every door runs here for a company in a place
-- where it is another day right now; then money of the last and the first second of a month is read back.
begin;
\ir _fixtures.psql
create function pg_temp.elsewhere() returns text language sql stable as $$
  select case when (now() at time zone 'UTC')::time >= '10:00' then 'Pacific/Kiritimati' else 'Pacific/Pago_Pago' end $$;
update public.tenant_settings set time_zone = pg_temp.elsewhere() where tenant_id = :tenant_a;
\ir _doors.psql

select plan(8);
select isnt(app.tenant_today(:tenant_a), (now() at time zone 'UTC')::date, 'the company is on another day than the world''s clock');

create function pg_temp.days_joined() returns text language plpgsql as $$
declare v text; v_answer jsonb;
begin
  execute replace(pg_temp.door_sql('admin_action', 'save_staff', '{"full_name":"New Colleague","username":"new.colleague","mobile":"9000000777","email":"new.colleague@homedesk.test","role_id":"@role","branch_ids":["@branch"]}', 'd1000000-0000-4000-8000-000000000000'),
    '$session', quote_literal(current_setting('request.jwt.claims')::jsonb ->> 'session_id')) into v_answer;
  select sp.joined_on::text into v from public.staff_profiles sp where sp.username = 'new.colleague';
  return v;
end;
$$;
-- Runs one action, notes every day it writes on a record, and takes the action back.
create temp table days (door text, action text, col text, day date, asked boolean);
create function pg_temp.days_of(p_door text, p_action text, p_args text) returns void language plpgsql as $$
declare
  v_sql text := pg_temp.door_sql(p_door, p_action, p_args, 'd1000000-0000-4000-8000-000000000000');
  v     jsonb;
begin
  begin
    perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
    delete from wrote;
    perform set_config('role', case when p_door = 'direct' then 'authenticated' else 'service_role' end, true);
    execute replace(v_sql, '$session', quote_literal(current_setting('request.jwt.claims')::jsonb ->> 'session_id'));
    perform set_config('role', 'none', true);
    select jsonb_agg(distinct jsonb_build_object('c', w.t || '.' || c.column_name, 'd', w.new_row::jsonb ->> c.column_name)) into v
    from wrote w join information_schema.columns c on c.table_schema = 'public' and c.table_name = w.t and c.data_type = 'date'
    where w.what = 'insert' and w.new_row::jsonb ->> c.column_name is not null;
    raise exception using errcode = 'P0999', message = coalesce(v, '[]')::text;
  exception
    when sqlstate 'P0999' then v := sqlerrm::jsonb;
    when others then return;
  end;
  insert into days select p_door, p_action, x ->> 'c', (x ->> 'd')::date, position(x ->> 'd' in v_sql) > 0 from jsonb_array_elements(v) x;
end;
$$;
do $$ declare r record; begin for r in select args from doors loop perform pg_temp.fill('d1000000-0000-4000-8000-000000000000', r.args); end loop; end; $$;
do $$ declare r record; begin for r in select * from doors order by door, action loop perform pg_temp.days_of(r.door, r.action, r.args); end loop; end; $$;
select cmp_ok((select count(*) from days), '>', 20::bigint, 'many actions write a day');
-- A day on which something ends counts from it: a year of points, the length of a package.
select is((select string_agg(distinct col || ' ' || day || ' (' || action || ')', e'\n') from days where not asked and day <> app.tenant_today(:tenant_a)
             and not (col = 'point_entries.expires_on' and day = (app.tenant_today(:tenant_a) + interval '12 months')::date) and col <> 'customer_memberships.ends_on'), null, 'and it is the company''s day');
select pg_temp.login_as(:a_owner);
select is(pg_temp.days_joined(), (app.tenant_today(:tenant_a))::text, 'somebody new joined on the company''s day when nobody typed one');

-- ------------------------------------------------------------------ the last second of a month and the first one of the next
create function pg_temp.asks(p_sql text) returns jsonb language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v #- '{as_of}' #- '{payload,as_of}' #- '{now}';
end;
$$;
-- A copy of a record at another moment: every time on it is that moment, every day that moment's day there.
create function pg_temp.copy_at(p_table text, p_id uuid, p_at timestamptz, p_more jsonb) returns uuid language plpgsql as $$
declare
  v_id  uuid := gen_random_uuid();
  v_row jsonb;
begin
  execute format('select to_jsonb(x) from public.%I x where id = $1', p_table) into v_row using p_id;
  select v_row || coalesce(jsonb_object_agg(c.column_name, case when c.data_type = 'date' then to_jsonb((p_at at time zone pg_temp.elsewhere())::date) else to_jsonb(p_at) end), '{}') into v_row
  from information_schema.columns c where c.table_schema = 'public' and c.table_name = p_table and c.data_type in ('date', 'timestamp with time zone') and v_row ->> c.column_name is not null;
  v_row := v_row || jsonb_build_object('id', v_id) || case when v_row ? 'request_key' then jsonb_build_object('request_key', gen_random_uuid()) else '{}' end || p_more;
  select v_row - coalesce(array_agg(c.column_name::text), '{}') into v_row from information_schema.columns c where c.table_schema = 'public' and c.table_name = p_table and c.is_generated = 'ALWAYS';
  execute format('insert into public.%I (%s) select %s from jsonb_populate_record(null::public.%I, $1)', p_table,
    (select string_agg(quote_ident(k), ', ') from jsonb_object_keys(v_row) k), (select string_agg(quote_ident(k), ', ') from jsonb_object_keys(v_row) k), p_table) using v_row;
  return v_id;
end;
$$;
create function pg_temp.w(p_name text) returns uuid language sql stable as $$ select val::uuid from world where tenant = 'd1000000-0000-4000-8000-000000000000' and name = p_name $$;
-- One of everything that a report counts, at one moment.
create function pg_temp.all_at(p_at timestamptz, p_n int) returns void language plpgsql as $$
declare
  v_job uuid; v_gone uuid; v_id uuid; r record;
begin
  set local session_replication_role = replica;
  v_job := pg_temp.copy_at('jobs', pg_temp.w('job_done'), p_at, jsonb_build_object('job_number', 'MN-00000' || p_n));
  v_gone := pg_temp.copy_at('jobs', pg_temp.w('job_gone'), p_at, jsonb_build_object('job_number', 'MN-10000' || p_n));
  for r in select 'invoice_rows' as t, (select i.id from public.invoice_rows i where i.job_id = pg_temp.w('job_done') limit 1) as id
           union all select 'payments', pg_temp.w('payment') union all select 'driver_payouts', pg_temp.w('pay_approved')
           union all select 'incentive_lines', pg_temp.w('line_approved') loop
    v_id := pg_temp.copy_at(r.t, r.id, p_at, jsonb_build_object('job_id', v_job) || case when r.t in ('invoice_rows', 'payments') then jsonb_build_object('bill_id', v_job) else '{}' end);
  end loop;
  v_id := pg_temp.copy_at('payments', pg_temp.w('payment'), p_at, jsonb_build_object('job_id', v_job, 'bill_id', v_job, 'kind', 'refund', 'amount', 7, 'reason', 'Returned'));
  for r in select 'complaints' as t, (select c.id from public.complaints c where c.tenant_id = 'd1000000-0000-4000-8000-000000000000' order by c.id limit 1) as id
           union all select 'ratings', (select c.id from public.ratings c where c.tenant_id = 'd1000000-0000-4000-8000-000000000000' order by c.id limit 1)
           union all select 'leads', (select c.id from public.leads c where c.tenant_id = 'd1000000-0000-4000-8000-000000000000' order by c.id limit 1)
           union all select 'point_entries', (select c.id from public.point_entries c where c.tenant_id = 'd1000000-0000-4000-8000-000000000000' order by c.id limit 1)
           union all select 'cash_handovers', (select c.id from public.cash_handovers c where c.tenant_id = 'd1000000-0000-4000-8000-000000000000' order by c.id limit 1) loop
    continue when r.id is null;
    v_id := pg_temp.copy_at(r.t, r.id, p_at, case r.t when 'complaints' then jsonb_build_object('complaint_number', 'CMN-' || p_n) when 'ratings' then jsonb_build_object('job_id', v_job, 'rating_link_id', gen_random_uuid())
                                                      when 'cash_handovers' then jsonb_build_object('attempt_id', null, 'kind', 'external_driver', 'from_staff_id', null, 'expected_amount', null, 'from_external_driver_id', (select d.id from public.external_drivers d where d.tenant_id = 'd1000000-0000-4000-8000-000000000000' order by d.id limit 1)) when 'point_entries' then jsonb_build_object('job_id', v_job) when 'leads' then jsonb_build_object('mobile', '+9197111000' || (10 + p_n)) else '{}' end);
  end loop;
  set local session_replication_role = origin;
end;
$$;
create temp table edge as select date_trunc('month', app.tenant_today(:tenant_a))::date as first;
create temp table looks as
select r.report_key as k, format('select public.report_run(%L, %L)', r.report_key, jsonb_build_object('from', '%1$s', 'to', '%1$s')) as q from app.reports r where not r.is_base and r.kind <> 'sections'
union all select 'home, one day', 'select public.dashboard_day(''%1$s'')'
union all select 'home, days', 'select public.dashboard_range(''%1$s'', ''%1$s'', null, null)'
union all select 'home, the rest', 'select public.dashboard_more(''%1$s'', ''%1$s'', null, null)'
union all select 'closing the day', format('select public.money_day_close_preview(%L, ''%%1$s'')', (select val from world where tenant = :tenant_a and name = 'branch'));
create temp table saw (k text, step int, last jsonb, first jsonb);
insert into saw select k, 0, pg_temp.asks(format(q, first - 1)), pg_temp.asks(format(q, first)) from looks, edge;
select pg_temp.all_at((first::timestamp at time zone pg_temp.elsewhere()) - interval '1 millisecond', 1) from edge;
insert into saw select k, 1, pg_temp.asks(format(q, first - 1)), pg_temp.asks(format(q, first)) from looks, edge;
select pg_temp.all_at(first::timestamp at time zone pg_temp.elsewhere(), 2) from edge;
insert into saw select k, 2, pg_temp.asks(format(q, first - 1)), pg_temp.asks(format(q, first)) from looks, edge;
create temp table told as
select k, a.last is distinct from b.last as last_in_last, a.first is distinct from b.first as last_in_first, b.last is distinct from c.last as first_in_last, b.first is distinct from c.first as first_in_first
from saw a join saw b using (k) join saw c using (k) where a.step = 0 and b.step = 1 and c.step = 2;
select is((select string_agg(k, ', ' order by k) from saw where step = 0 and (last is null or first is null)), null, 'every report and every figure of the home page answers');
-- What is owed, held or left right now counts everything up to now, whatever day is asked.
select is((select string_agg(k, ', ' order by k) from told where first_in_last), 'balance_due, cash_handover, closing the day, driver_cash, home, the rest, month_statement',
          'the first moment of a month is in no figure of the day before, but for what stands open right now');
-- The home page shows the day before beside the day, and points begin with the balance of the day before.
select is((select string_agg(k, ', ' order by k) from told where last_in_first and not first_in_last), 'home, days, home, one day, points',
          'and the last moment of a month in none of the next day, but where the two are compared');
select is((select string_agg(k, ', ' order by k) from told where last_in_last and first_in_first and not last_in_first and not first_in_last),
          'busiest_hours, campaigns, cash_handover_list, collections, collections_by_day, customers_new_returning, day_end, driver_payouts, driver_payouts_by_order, incentives, incentives_lines, '
          || 'jobs_by_stage, jobs_by_workspace, jobs_cancelled, jobs_completed, leads, leads_by_person, leads_by_workspace, leads_list, ratings, redo_complaints, refunds_corrections, scorecard',
          'each of these shows both, each on its own day');
select * from finish();
rollback;
