-- Money: speed at realistic counts (review rule: 20,000 jobs). Every money screen and the row
-- rules on the money tables answer in under half a second with 20,000 jobs, 20,000 invoice rows,
-- about 41,000 payment lines, 1,000 handovers and 200 closed days in one tenant.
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

-- A read function as a signed-in user.
create function pg_temp.read_as(p_user uuid, p_sql text) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

-- The same, as the database itself (for the reminder run and the job rules).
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
-- 20,000 jobs over three workspaces and two branches: 300 open, the rest completed over the last
-- 200 days. Loaded directly: this is about reading speed, not the entry rules.
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on,
                         needs_text, stage_id, stage_changed_at, completed_at, completed_by, first_entry_by, created_by, created_at)
select :tenant_a,
       case when g % 5 = 0 and w.id = :ws_ls then :a_branch_child::uuid else :a_branch_parent::uuid end,
       w.id, w.job_number_prefix || '-' || lpad((800000 + g)::text, 6, '0'),
       'd1d00000-0000-4000-8000-000000000001', 'phone', current_date, 'Load test job',
       pg_temp.stage(w.id, case when g <= 300 then 'new' else 'completed' end),
       now() - make_interval(mins => g),
       case when g > 300 then now() - make_interval(mins => g * 14) end,
       case when g > 300 then :a_owner::uuid end,
       case when g % 2 = 0 then :a_reception::uuid else :a_owner::uuid end,
       case when g % 2 = 0 then :a_reception::uuid else :a_owner::uuid end,
       now() - make_interval(mins => g * 14 + 30)
from generate_series(1, 20000) g
join public.workspaces w on w.id = (array[:ws_pd, :ws_ls, :ws_iv]::uuid[])[1 + g % 3];

create temp table load_jobs as
select j.id, j.branch_id, j.created_at, row_number() over (order by j.job_number) as n
from public.jobs j where j.tenant_id = :tenant_a and j.needs_text = 'Load test job';

-- The second field person is assigned to 2,000 completed jobs and collected cash on each.
insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, created_by)
select :tenant_a, l.id, :a_field2, 'assigned', :a_manager from load_jobs l where l.n between 1001 and 3000;

-- One invoice row per job.
insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount,
                                 business_date, request_key, created_by, created_at)
select :tenant_a, l.branch_id, l.id, l.id, 'invoice', 'L-' || l.n, 100 + l.n % 900,
       (l.created_at at time zone 'Asia/Kolkata')::date, gen_random_uuid(), :a_reception, l.created_at
from load_jobs l;

-- An advance at the desk on every job, and the rest paid at the end (cash in the field for the
-- second field person's 2,000 jobs, UPI at the desk for the others).
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                             collected_by_staff_id, is_desk_collection, business_date, request_key, created_by, created_at)
select :tenant_a, l.branch_id, l.id, l.id, 'advance', m.id, true, 50, :a_reception, true,
       (l.created_at at time zone 'Asia/Kolkata')::date, gen_random_uuid(), :a_reception, l.created_at
from load_jobs l, public.payment_modes m where m.tenant_id = :tenant_a and m.base_key = 'cash';
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                             collected_by_staff_id, is_desk_collection, business_date, request_key, created_by, created_at)
select :tenant_a, l.branch_id, l.id, l.id, 'final', m.id, m.is_cash_like, 50 + l.n % 900,
       case when l.n between 1001 and 3000 then :a_field2::uuid else :a_reception::uuid end,
       not (l.n between 1001 and 3000),
       (l.created_at at time zone 'Asia/Kolkata')::date, gen_random_uuid(),
       case when l.n between 1001 and 3000 then :a_field2::uuid else :a_reception::uuid end,
       l.created_at + interval '20 minutes'
from load_jobs l
join public.payment_modes m on m.tenant_id = :tenant_a
 and m.base_key = case when l.n between 1001 and 3000 then 'cash' else 'upi' end
where l.n > 300;

-- The second field person handed over all but the last 20 jobs' cash, in 1,000 confirmed handovers.
create temp table load_handovers as
select gen_random_uuid() as handover_id, gen_random_uuid() as attempt_id, sum(p.amount) as amount,
       min(p.business_date) as business_date, max(p.created_at) + interval '1 hour' as at
from public.payments p join load_jobs l on l.id = p.job_id
where p.collected_by_staff_id = :a_field2 and l.n between 1021 and 3000
group by (l.n - 1021) / 2;
insert into public.cash_handover_attempts (id, tenant_id, branch_id, from_staff_id, received_by_staff_id, expected_amount,
                                           counted_amount, status, expires_at, ended_at, handover_id, request_key,
                                           created_by, created_at)
select h.attempt_id, :tenant_a, :a_branch_parent, :a_field2, :a_reception, h.amount, h.amount, 'confirmed',
       h.at + interval '2 minutes', h.at, h.handover_id, gen_random_uuid(), :a_reception, h.at
from load_handovers h;
insert into public.cash_handovers (id, tenant_id, branch_id, kind, from_staff_id, received_by_staff_id, amount,
                                   expected_amount, attempt_id, business_date, request_key, created_by, created_at)
select h.handover_id, :tenant_a, :a_branch_parent, 'staff', :a_field2, :a_reception, h.amount, h.amount, h.attempt_id,
       h.business_date, gen_random_uuid(), :a_reception, h.at
from load_handovers h;

-- 200 closed days in the main branch.
insert into public.day_closes (tenant_id, branch_id, business_date, expected_desk_cash_amount, counted_desk_cash_amount,
                               request_key, created_by)
select :tenant_a, :a_branch_parent, app.tenant_today(:tenant_a) - d, 1000, 1000, gen_random_uuid(), :a_cashier
from generate_series(2, 201) d
on conflict do nothing;

-- 1,000 bills raised after completion, 1,000 lowered, and 1,000 orders cancelled with their advance taken
-- (DL-5706): every one is on "Balance due" or "Money to give back".
insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, amount, corrects_row_id, reason,
                                 business_date, request_key, created_by)
select r.tenant_id, r.branch_id, r.job_id, r.bill_id, 'correction', case when l.n % 2 = 0 then 10 else -10 end, r.id, 'Load',
       r.business_date, gen_random_uuid(), r.created_by
from load_jobs l join public.invoice_rows r on r.job_id = l.id and r.row_kind = 'invoice' where l.n between 4001 and 6000;
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text,
                         stage_id, stage_changed_at, cancelled_at, cancel_reason, first_entry_by, created_by)
select :tenant_a, :a_branch_parent, :ws_pd, 'PD-' || (850000 + g), 'd1d00000-0000-4000-8000-000000000001', 'phone', current_date - 5,
       'Load test cancelled', pg_temp.stage(:ws_pd, 'cancelled'), now(), now(), 'customer_cancelled', :a_reception, :a_reception
from generate_series(1, 1000) g;
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                             collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
select j.tenant_id, j.branch_id, j.id, j.id, 'advance', m.id, true, 50, :a_reception, true, current_date - 5, gen_random_uuid(), :a_reception
from public.jobs j join public.payment_modes m on m.tenant_id = j.tenant_id and m.base_key = 'cash'
where j.tenant_id = :tenant_a and j.needs_text = 'Load test cancelled';

-- 500 of the cancelled orders also had 30 on Pay Later, all of one customer: their account is read once, not per order.
insert into public.wallets (tenant_id, customer_id, created_by) values (:tenant_a, 'd1d00000-0000-4000-8000-000000000001', :a_owner) on conflict do nothing;
set local session_replication_role = replica;
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                             collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
select j.tenant_id, j.branch_id, j.id, j.id, 'final', m.id, false, 30, :a_reception, true, current_date - 5, gen_random_uuid(), :a_reception
from public.jobs j join public.payment_modes m on m.tenant_id = j.tenant_id and m.base_key = 'pay_later'
where j.tenant_id = :tenant_a and j.needs_text = 'Load test cancelled' and j.job_number <= 'PD-850500';
insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, entry_kind, amount, job_id, payment_id, business_date, request_key, created_by)
select p.tenant_id, p.branch_id, w.id, w.customer_id, 'charge', p.amount, p.job_id, p.id, p.business_date, gen_random_uuid(), p.created_by
from public.payments p join public.jobs j on j.id = p.job_id join public.wallets w on w.customer_id = 'd1d00000-0000-4000-8000-000000000001'
where j.needs_text = 'Load test cancelled' and p.kind = 'final';
set local session_replication_role = origin;

analyze public.jobs;
analyze public.wallet_entries;
analyze public.job_assignments;
analyze public.invoice_rows;
analyze public.payments;
analyze public.cash_handovers;
analyze public.cash_handover_attempts;
analyze public.day_closes;

select cmp_ok((select count(*) from public.payments where tenant_id = :tenant_a), '>', 39000::bigint,
  'the load holds about 40,000 payment lines');

-- ======================================================================== the timings
create temp table open_job as select id from load_jobs where n = 5;
create temp table done_job as select id from load_jobs where n = 1500;

create temp table speed (who text, what text, ms numeric);
insert into speed
select 'receptionist', 'payment panel of an open job',
  pg_temp.ms_as(:a_reception, format('select public.money_job_panel(%L)', (select id from open_job)))
union all select 'receptionist', 'payment panel of a completed job',
  pg_temp.ms_as(:a_reception, format('select public.money_job_panel(%L)', (select id from done_job)))
union all select 'receptionist', 'receive cash list',
  pg_temp.ms_as(:a_reception, format('select public.money_receive_list(%L)', :a_branch_parent))
union all select 'receptionist', 'own desk statement today',
  pg_temp.ms_as(:a_reception, format('select public.money_desk_statement(%L)', app.tenant_today(:tenant_a)))
union all select 'receptionist', 'read every payment line',
  pg_temp.ms_as(:a_reception, 'select count(*) from public.payments')
union all select 'receptionist', 'read every invoice row',
  pg_temp.ms_as(:a_reception, 'select count(*) from public.invoice_rows')
union all select 'field person (2,000 cash jobs)', 'cash in hand',
  pg_temp.ms_as(:a_field2, 'select public.money_my_cash()')
union all select 'field person (2,000 cash jobs)', 'read every payment line',
  pg_temp.ms_as(:a_field2, 'select count(*) from public.payments')
union all select 'field person (2,000 cash jobs)', 'read every handover',
  pg_temp.ms_as(:a_field2, 'select count(*) from public.cash_handovers')
union all select 'cashier', 'cash overview',
  pg_temp.ms_as(:a_cashier, format('select public.money_cash_overview(%L)', :a_branch_parent))
union all select 'cashier', 'balance due and money to give back',
  pg_temp.ms_as(:a_cashier, format('select public.money_balance_due(%L)', :a_branch_parent))
union all select 'cashier', 'day-end close preview',
  pg_temp.ms_as(:a_cashier, format('select public.money_day_close_preview(%L, %L)', :a_branch_parent, app.tenant_today(:tenant_a)))
union all select 'cashier', 'month-end statement',
  pg_temp.ms_as(:a_cashier, format('select public.report_month_statement(%L, %L, %L)', date_trunc('month', app.tenant_today(:tenant_a))::date, app.tenant_today(:tenant_a), :a_branch_parent))
union all select 'cashier', 'one holder''s cash detail',
  pg_temp.ms_as(:a_cashier, format('select public.money_holder_detail(%L, %L, null)', :a_branch_parent, :a_field2))
union all select 'cashier', 'read every day close',
  pg_temp.ms_as(:a_cashier, 'select count(*) from public.day_closes')
union all select 'database', 'completion blockers of a job',
  pg_temp.ms(format('select app.job_money_blockers(%L)', (select id from done_job)))
union all select 'database', 'reminder run (every 15 minutes)',
  pg_temp.ms('select app.run_money_reminders(now())');

select diag(who || ', ' || what || ': ' || ms || ' ms') from speed order by who, what;
select is((select string_agg(who || ' ' || what || ' ' || ms || ' ms', '; ') from speed where ms >= 500), null,
  'with 20,000 jobs every money screen and rule answers in under half a second');

-- The numbers are right at this size, too.
select is((pg_temp.read_as(:a_field2, 'select public.money_my_cash()') ->> 'cash_in_hand')::numeric,
          (select c.cash_in_hand_amount from app.money_staff_cash(:tenant_a, :a_field2) c),
  'the field person''s phone shows the same cash in hand as the rules');
select cmp_ok((select c.cash_in_hand_amount from app.money_staff_cash(:tenant_a, :a_field2) c), '>', 0::numeric,
  'and it is the cash of the jobs not yet handed over');

select * from finish();
rollback;
