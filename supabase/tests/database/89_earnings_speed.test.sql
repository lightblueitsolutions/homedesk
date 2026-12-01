-- Earnings: speed at realistic counts (review rule: 20,000 jobs). Every earnings screen and the
-- calculation answer in under half a second with 20,000 completed jobs, about 40,000 incentive lines
-- and 30 rules in one tenant.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set ws_iv '''d1a00000-0000-4000-8000-000000000003'''

create function pg_temp.stage(p_ws uuid, p_tag text) returns uuid
language sql as $$ select id from public.workspace_stages where workspace_id = p_ws and tag = p_tag $$;

-- Fastest of three runs, in milliseconds, as a signed-in user.
create function pg_temp.ms_as(p_user uuid, p_sql text) returns numeric
language plpgsql as $$
declare t0 timestamptz; v_best numeric := 1e9; i integer;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  for i in 1..3 loop
    t0 := clock_timestamp();
    execute p_sql;
    v_best := least(v_best, extract(epoch from clock_timestamp() - t0) * 1000);
  end loop;
  perform set_config('role', 'none', true);
  return round(v_best, 1);
end;
$$;

-- The same, as the database itself (the calculation runs inside the completion).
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
-- 20,000 jobs over three workspaces and two branches, completed over the last 200 days (several
-- hundred this month). Loaded directly: this is about speed, not the entry rules.
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on,
                         needs_text, stage_id, stage_changed_at, completed_at, completed_by, first_entry_by, created_by, created_at)
select :tenant_a,
       case when g % 5 = 0 then :a_branch_child::uuid else :a_branch_parent::uuid end,
       w.id, w.job_number_prefix || '-' || lpad((600000 + g)::text, 6, '0'),
       'd1d00000-0000-4000-8000-000000000001', 'phone', current_date, 'Earnings load job',
       pg_temp.stage(w.id, 'completed'), t.done_at, t.done_at, :a_owner,
       case when g % 2 = 0 then :a_reception::uuid else :a_owner::uuid end,
       case when g % 2 = 0 then :a_reception::uuid else :a_owner::uuid end,
       t.done_at - interval '30 minutes'
from generate_series(1, 20000) g
join public.workspaces w on w.id = (array[:ws_pd, :ws_ls, :ws_iv]::uuid[])[1 + g % 3]
-- The first 1,200 jobs (400 of them Injection visits) are spread inside the company's current month
-- (India time), so the tiered rule always finds this month's sales well above 50,000, whatever day of the month the suite runs on.
-- The rest are completed every 14 minutes back over the last 200 days.
cross join lateral (
  select case when g <= 1200
              then now() - (now() - (date_trunc('month', now() at time zone 'Asia/Kolkata') at time zone 'Asia/Kolkata'))
                           * (g / 1201.0)
              else now() - make_interval(mins => g * 14) end as done_at
) t;

create temp table load_jobs as
select j.id, j.branch_id, j.workspace_id, j.completed_at, row_number() over (order by j.job_number) as n
from public.jobs j where j.tenant_id = :tenant_a and j.needs_text = 'Earnings load job';

-- Two-person teams: field staff 1 on every job, the second field person on 2,000 of them.
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
select :tenant_a, l.id, :a_field1, 'assigned', :a_manager from load_jobs l;
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
select :tenant_a, l.id, :a_field2, 'accompanying', :a_manager from load_jobs l where l.n <= 2000;

insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount,
                                 business_date, request_key, created_by, created_at)
select :tenant_a, l.branch_id, l.id, l.id, 'invoice', 'E-' || l.n, 100 + l.n % 900,
       (l.completed_at at time zone 'Asia/Kolkata')::date, gen_random_uuid(), :a_reception, l.completed_at
from load_jobs l;

-- 30 rules (one of them tiered by sales this month, which reads the month's jobs).
insert into public.incentive_rules (tenant_id, rule_name, workspace_ids, basis, flat_amount, active_from, is_active, created_by,
                                    first_used_at)
select :tenant_a, 'Load rule ' || g, array[(array[:ws_pd, :ws_ls, :ws_iv]::uuid[])[1 + g % 3]], 'flat_per_job', 10 + g,
       current_date - 400, g % 4 <> 0, :a_owner, now()
from generate_series(1, 29) g;
insert into public.incentive_rules (id, tenant_id, rule_name, workspace_ids, basis, tier_measure, active_from, created_by)
values ('d1e80000-0000-4000-8000-0000000000f1', :tenant_a, 'Load tiers', array[:ws_iv]::uuid[], 'tiered', 'sales_this_month',
        current_date - 400, :a_owner);
insert into public.incentive_rule_tiers (tenant_id, rule_id, from_value, to_value, tier_amount, sort_order, created_by) values
  (:tenant_a, 'd1e80000-0000-4000-8000-0000000000f1', 0, 50000, 5, 1, :a_owner),
  (:tenant_a, 'd1e80000-0000-4000-8000-0000000000f1', 50000.01, null, 9, 2, :a_owner);

-- About 40,000 lines: one per job and team member, in every status.
insert into public.incentive_lines (tenant_id, branch_id, workspace_id, job_id, rule_id, staff_id, line_kind, amount, status,
                                    earned_on, decided_at, decided_by, reject_reason, settled_at, settled_by, created_at)
select :tenant_a, l.branch_id, l.workspace_id, l.id,
       (select r.id from public.incentive_rules r where r.tenant_id = :tenant_a and r.workspace_ids[1] = l.workspace_id
        order by r.rule_name limit 1),
       a.staff_id, 'earning', 25, s.status, (l.completed_at at time zone 'Asia/Kolkata')::date,
       case when s.status <> 'pending_approval' then l.completed_at end,
       case when s.status in ('settled', 'rejected') then :a_manager::uuid end,
       case when s.status = 'rejected' then 'Load' end,
       case when s.status = 'settled' then l.completed_at end,
       case when s.status = 'settled' then :a_cashier::uuid end,
       l.completed_at
from load_jobs l
join public.job_assignments a on a.job_id = l.id
cross join lateral (select (array['settled', 'settled', 'approved', 'pending_approval', 'rejected'])[1 + l.n % 5] as status) s;

analyze public.jobs;
analyze public.job_assignments;
analyze public.invoice_rows;
analyze public.incentive_rules;
analyze public.incentive_lines;

select cmp_ok((select count(*) from public.incentive_lines where tenant_id = :tenant_a), '>', 21000::bigint,
  'the load holds over 21,000 incentive lines');

-- ======================================================================== the timings
create temp table one_job as select id from load_jobs where n = 3;  -- an Injection visit, two-person team
-- A fresh job completed now, worked out by the real calculation (30 rules, the tiered one reads the month).
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on,
                         needs_text, stage_id, stage_changed_at, first_entry_by, created_by)
values (:tenant_a, :a_branch_parent, :ws_iv, 'IV-699999', 'd1d00000-0000-4000-8000-000000000001', 'phone', current_date,
        'Speed job', pg_temp.stage(:ws_iv, 'new'), now(), :a_reception, :a_reception);
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
select :tenant_a, id, :a_field1, 'assigned', :a_manager from public.jobs where job_number = 'IV-699999';
create temp table fresh as select id from public.jobs where job_number = 'IV-699999';

create temp table speed (who text, what text, ms numeric);
insert into speed
select 'database', 'completing a job (all rules worked out, tier reads the month)',
  pg_temp.ms(format($$update public.jobs set completed_at = case when completed_at is null then now() end,
                       stage_id = pg_temp.stage(%L, case when completed_at is null then 'completed' else 'new' end)
                     where id = %L$$, :ws_iv, (select id from fresh)))
union all select 'database', 'working out a busy job again',
  pg_temp.ms(format($$select app.incentive_recalc_job(%L, 'Speed')$$, (select id from one_job)))
union all select 'owner', 'rules list',
  pg_temp.ms_as(:a_owner, 'select public.earnings_rules()')
union all select 'owner', 'preview against a past job',
  pg_temp.ms_as(:a_owner, $$select public.earnings_preview(public.earnings_rule('d1e80000-0000-4000-8000-0000000000f1'),
                          (select job_number from public.jobs where needs_text = 'Earnings load job' and workspace_id = 'd1a00000-0000-4000-8000-000000000003' order by completed_at desc limit 1))$$)
union all select 'owner', 'incentive lines, no filter',
  pg_temp.ms_as(:a_owner, 'select public.earnings_lines()')
union all select 'branch manager', 'incentive lines waiting for approval',
  pg_temp.ms_as(:a_manager, $$select public.earnings_lines('pending_approval')$$)
union all select 'branch manager', 'incentive lines of one person this month',
  pg_temp.ms_as(:a_manager, format($$select public.earnings_lines(null, %L, %L)$$, :a_field2, to_char(current_date, 'YYYY-MM')))
union all select 'cashier', 'approved lines to mark settled',
  pg_temp.ms_as(:a_cashier, $$select public.earnings_lines('approved')$$)
union all select 'field person (20,000 lines)', 'my earnings this month',
  pg_temp.ms_as(:a_field1, 'select public.earnings_mine()')
union all select 'field person (20,000 lines)', 'read every own line',
  pg_temp.ms_as(:a_field1, 'select count(*) from public.incentive_lines')
union all select 'branch manager', 'read every line',
  pg_temp.ms_as(:a_manager, 'select count(*) from public.incentive_lines')
union all select 'branch manager', 'job sheet incentives',
  pg_temp.ms_as(:a_manager, format('select public.earnings_job(%L)', (select id from one_job)));

select diag(who || ', ' || what || ': ' || ms || ' ms') from speed order by who, what;
select is((select string_agg(who || ' ' || what || ' ' || ms || ' ms', '; ') from speed where ms >= 500), null,
  'with 20,000 jobs every earnings screen and the calculation answer in under half a second');

-- The numbers are right at this size, too.
select pg_temp.ms(format($$update public.jobs set completed_at = now(), stage_id = pg_temp.stage(%L, 'completed')
                          where id = %L and completed_at is null$$, :ws_iv, (select id from fresh)));
select ok((select count(*) from public.incentive_lines where job_id = (select id from fresh) and status <> 'rejected') >= 1,
  'the fresh job got its lines');
select is((select amount from public.incentive_lines
           where job_id = (select id from fresh) and rule_id = 'd1e80000-0000-4000-8000-0000000000f1' and status <> 'rejected'),
          9.00::numeric, 'the tiered rule read this month''s recorded sales (well above 50,000) and gave the second tier');

select * from finish();
rollback;
