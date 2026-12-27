-- Delay alerts and open-hours cash: speed at realistic counts (review rule: 20,000 jobs; reviewer's
-- note on PR 43: test speed before counting open time over long lists). 20,000 jobs in one company,
-- 3,000 of them open and late, 5,000 cash payments held by one person over two branches.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set ws_iv '''d1a00000-0000-4000-8000-000000000003'''

create function pg_temp.stage(p_ws uuid, p_tag text) returns uuid
language sql as $$ select id from public.workspace_stages where workspace_id = p_ws and tag = p_tag $$;

-- Fastest of three runs, in milliseconds (as the database owner, like the scheduled run).
create function pg_temp.ms(p_sql text) returns numeric
language plpgsql as $$
declare t0 timestamptz; v_best numeric := 1e9; i integer;
begin
  for i in 1..3 loop
    t0 := clock_timestamp();
    execute p_sql;
    v_best := least(v_best, extract(epoch from clock_timestamp() - t0) * 1000);
  end loop;
  return round(v_best, 1);
end;
$$;

-- ======================================================================== the load
-- Delay alerts went live before all of this load (in CI the migration ran moments ago).
update app.delay_alerts_live set live_from = now() - interval '30 days';
-- 2,000 New and not dispatched over the last 5 days, 1,000 dispatched and not completed, 17,000
-- completed over the last 200 days. Two branches with their default hours.
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, order_source,
                         requested_on, needs_text, stage_id, stage_changed_at, dispatched_at, driver_staff_id,
                         completed_at, completed_by, first_entry_by, created_by, created_at)
select :tenant_a,
       case when g % 2 = 0 then :a_branch_child::uuid else :a_branch_parent::uuid end,
       w.id, w.job_number_prefix || '-' || lpad((700000 + g)::text, 6, '0'),
       'd1d00000-0000-4000-8000-000000000001', 'd1d10000-0000-4000-8000-000000000001', 'phone',
       app.tenant_today(:tenant_a) - case when g <= 3000 then 6 else g / 100 end,
       'Delay speed job',
       pg_temp.stage(w.id, case when g <= 2000 then 'new' when g <= 3000 then 'dispatched' else 'completed' end),
       now() - make_interval(mins => g),
       case when g between 2001 and 3000 then now() - make_interval(mins => g * 3) end,
       case when g between 2001 and 3000 then :a_field2::uuid end,
       case when g > 3000 then now() - make_interval(mins => g * 14) end,
       case when g > 3000 then :a_owner::uuid end,
       :a_reception, :a_reception,
       case when g <= 3000 then now() - make_interval(mins => g * 3 + 60) else now() - make_interval(mins => g * 14 + 30) end
from generate_series(1, 20000) g
join public.workspaces w on w.id = (array[:ws_pd, :ws_ls, :ws_iv]::uuid[])[1 + g % 3];

insert into public.job_stage_history (tenant_id, job_id, branch_id, event, to_stage_id, created_by, created_at)
select j.tenant_id, j.id, j.branch_id, 'entered', j.stage_id, :a_reception, j.created_at
from public.jobs j where j.needs_text = 'Delay speed job';

insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                             collected_by_staff_id, is_desk_collection, business_date, request_key, created_by, created_at)
select :tenant_a, j.branch_id, j.id, j.id, 'advance',
       (select id from public.payment_modes where tenant_id = :tenant_a and base_key = 'cash'), true, 10,
       :a_field1, false, (j.created_at at time zone 'Asia/Kolkata')::date, gen_random_uuid(), :a_manager, j.created_at
from (select * from public.jobs where needs_text = 'Delay speed job' order by job_number limit 5000) j;

analyze public.jobs;
analyze public.job_stage_history;
analyze public.payments;

-- ======================================================================== timings
create temp table timing as
select pg_temp.ms('select count(*) from app.delay_alert_due(now())') as due_ms;

select cmp_ok((select due_ms from timing), '<', 500::numeric,
  format('finding late jobs among 20,000 (3,000 open) takes under 0.5 s (took %s ms)', (select due_ms from timing)));

-- What makes the time grow is how often the hours and the clock starts are worked out (DL-5742): count it.
create temp sequence cutoff_calls;
create temp sequence start_calls;
alter function app.branch_open_cutoff(uuid, timestamptz, bigint) rename to branch_open_cutoff_counted;
create function app.branch_open_cutoff(p_branch_id uuid, p_at timestamptz, p_seconds bigint) returns timestamptz
language plpgsql stable set search_path = '' as $$
begin
  perform nextval('pg_temp.cutoff_calls');
  return app.branch_open_cutoff_counted(p_branch_id, p_at, p_seconds);
end;
$$;
alter function app.delay_new_at(uuid, uuid, timestamptz) rename to delay_new_at_counted;
create function app.delay_new_at(p_tenant_id uuid, p_job_id uuid, p_created_at timestamptz) returns timestamptz
language plpgsql stable set search_path = '' as $$
begin
  perform nextval('pg_temp.start_calls');
  return app.delay_new_at_counted(p_tenant_id, p_job_id, p_created_at);
end;
$$;
create temp table counted as select count(*) as late from app.delay_alert_due(now());
select cmp_ok((select late from counted), '>', 1000::bigint, 'over a thousand late orders are found');
select cmp_ok((select last_value from cutoff_calls), '<=',
  (select count(*) * 2 from public.branches b join public.delay_alert_settings d on d.tenant_id = b.tenant_id),
  'the opening hours are worked out once per location and limit, not once per late order');
select cmp_ok((select last_value from start_calls), '<=',
  (select count(*) from public.jobs where dispatched_at is null and completed_at is null and cancelled_at is null),
  'and the start of an order''s clock once per order');
drop function app.branch_open_cutoff(uuid, timestamptz, bigint), app.delay_new_at(uuid, uuid, timestamptz);
alter function app.branch_open_cutoff_counted(uuid, timestamptz, bigint) rename to branch_open_cutoff;
alter function app.delay_new_at_counted(uuid, uuid, timestamptz) rename to delay_new_at;

create temp table first_run as
select clock_timestamp() as t0, app.run_delay_alerts(now()) as sent, clock_timestamp() as t1;
select cmp_ok((select count(*) from app.delay_alerts_sent where job_id in (select id from public.jobs where needs_text = 'Delay speed job')),
  '>', 1000::bigint, 'the first run alerts the late jobs');
select cmp_ok((select extract(epoch from t1 - t0) * 1000 from first_run), '<', 30000::numeric,
  format('the first run, sending thousands of alerts at once, takes under 30 s (took %s ms)',
         (select round(extract(epoch from t1 - t0) * 1000) from first_run)));

insert into timing (due_ms) select pg_temp.ms('select app.run_delay_alerts(now())');
select cmp_ok((select max(due_ms) from timing), '<', 500::numeric,
  format('a run with nothing new to send takes under 0.5 s (took %s ms)', (select due_ms from timing order by due_ms desc limit 1)));

create temp table cash_ms as
select pg_temp.ms(format('select * from app.money_staff_cash(%L, %L)', :tenant_a, :a_field1)) as ms;
select cmp_ok((select ms from cash_ms), '<', 500::numeric,
  format('cash in hand and overdue for 5,000 cash payments over two branches in open hours under 0.5 s (took %s ms)',
         (select ms from cash_ms)));
select cmp_ok((select overdue_amount from app.money_staff_cash(:tenant_a, :a_field1)), '>', 0::numeric,
  'and old cash is overdue');

select * from finish();
rollback;
