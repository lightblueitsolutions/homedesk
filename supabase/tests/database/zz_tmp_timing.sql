-- Phase 2 schema: speed at realistic counts (review rule: 20,000 jobs). The read rules of the new
-- tables and the lists the Phase 2 screens will need answer in under half a second, as the people
-- who use them, with 20,000 jobs, 20,000 leads and 20,000 calls, 20,000 follow-up items,
-- 5,000 recurring plans, 5,000 wallets with 20,000 entries and 20,000 driver payout lines in one
-- tenant. The step threads add their own speed tests for their actions on top of these.
begin;
\ir _fixtures.psql

select plan(15);

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set ws_iv '''d1a00000-0000-4000-8000-000000000003'''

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
-- 5,000 customers (one wallet each, four load jobs each).
insert into public.customers (tenant_id, mobile, name, source)
select :tenant_a, (9600000000 + g)::text, 'Load customer ' || g, 'phone' from generate_series(1, 5000) g;
create temp table load_customers as
  select id, row_number() over (order by mobile) as n from public.customers where tenant_id = :tenant_a and name like 'Load customer %';
insert into public.customer_addresses (tenant_id, customer_id, address_text, pin_code, is_default)
select :tenant_a, c.id, 'Load address ' || c.n, '682001', true from load_customers c;

-- 20,000 jobs over three workspaces and two branches, as in the money speed test.
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on,
                         needs_text, stage_id, stage_changed_at, completed_at, completed_by, first_entry_by, created_by, created_at)
select :tenant_a,
       case when g % 5 = 0 and w.id = :ws_ls then :a_branch_child::uuid else :a_branch_parent::uuid end,
       w.id, w.job_number_prefix || '-' || lpad((800000 + g)::text, 6, '0'),
       (select c.id from load_customers c where c.n = 1 + g % 5000), 'phone', current_date, 'Load test job',
       (select s.id from public.workspace_stages s where s.workspace_id = w.id and s.tag = case when g <= 300 then 'new' else 'completed' end),
       now() - make_interval(mins => g),
       case when g > 300 then now() - make_interval(mins => g * 14) end,
       case when g > 300 then :a_owner::uuid end,
       :a_reception::uuid, :a_reception::uuid, now() - make_interval(mins => g * 14 + 30)
from generate_series(1, 20000) g
join public.workspaces w on w.id = (array[:ws_pd, :ws_ls, :ws_iv]::uuid[])[1 + g % 3];

-- 20,000 leads: owners spread over the manager, receptionist and field staff 1; 20,000 calls.
insert into public.leads (tenant_id, branch_id, owner_staff_id, mobile, name, source, status, next_call_at, unanswered_attempts, closed_reason)
select :tenant_a, case when g % 4 = 0 then :a_branch_child::uuid else :a_branch_parent::uuid end,
       (array[:a_manager, :a_reception, :a_field1]::uuid[])[1 + g % 3], (9500000000 + g)::text, 'Lead ' || g, 'import',
       (array['new', 'follow_up', 'closed_not_interested', 'closed_invalid']::text[])[1 + g % 4], now() + make_interval(mins => g),
       0, case when g % 4 = 2 then 'Load: not interested' end
from generate_series(1, 20000) g;
insert into public.lead_calls (tenant_id, branch_id, lead_id, outcome, next_call_at, request_key, created_by)
select l.tenant_id, l.branch_id, l.id, 'no_answer', now() + interval '1 day', gen_random_uuid(), l.owner_staff_id
from public.leads l where l.tenant_id = :tenant_a;

-- 5,000 standing orders (one per load customer), most active, due over the next 60 days.
insert into public.recurring_plans (tenant_id, branch_id, workspace_id, customer_id, plan_type, address_id, repeat_unit, day_of_month,
                                    first_on, ends_on, needs_text, signed_by_staff_id, status, confirmed_at, next_on)
select :tenant_a, :a_branch_parent, :ws_pd, c.id, 'standing_order', a.id, 'month', 1 + (c.n % 28)::int,
       current_date - 30, current_date + 10 + (c.n % 300)::int, 'Monthly refill', :a_reception,
       case when c.n % 10 = 0 then 'paused' else 'active' end, now(), current_date + (c.n % 60)::int
from load_customers c join public.customer_addresses a on a.customer_id = c.id;

-- 20,000 follow-up items, half due already.
insert into public.follow_up_items (tenant_id, branch_id, kind, customer_id, recurring_plan_id, assigned_staff_id, due_at, dedupe_key)
select :tenant_a, p.branch_id, 'recurring_confirm', p.customer_id, p.id,
       case when g % 2 = 0 then :a_reception::uuid end, now() + make_interval(hours => (g % 48) - 24), p.id || '-' || g
from public.recurring_plans p cross join generate_series(1, 4) g
where p.tenant_id = :tenant_a and p.needs_text = 'Monthly refill';

-- 5,000 wallets with four Pay Later charges each (20,000 entries, through the balance rule): each
-- load job's final payment taken in the Pay Later mode, charged to its own customer's wallet.
update public.tenant_settings set is_pay_later_on = true where tenant_id = :tenant_a;
-- (Since step 5 the switch above also switches the Pay Later payment mode on.)
insert into public.wallets (tenant_id, customer_id, pay_later_limit_amount) select :tenant_a, c.id, 100000 from load_customers c;
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                             collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
select j.tenant_id, j.branch_id, j.id, j.id, 'final', m.id, m.is_cash_like, 10 + (abs(hashtext(j.id::text)) % 90),
       :a_reception, true, current_date, gen_random_uuid(), :a_reception
from public.jobs j join public.payment_modes m on m.tenant_id = j.tenant_id and m.base_key = 'pay_later'
where j.tenant_id = :tenant_a and j.needs_text = 'Load test job';
insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, entry_kind, amount, job_id, payment_id,
                                   business_date, request_key, created_by)
select :tenant_a, j.branch_id, w.id, w.customer_id, 'charge', p.amount, j.id, p.id, current_date, gen_random_uuid(), :a_manager
from public.payments p
join public.jobs j on j.id = p.job_id and j.needs_text = 'Load test job'
join public.wallets w on w.tenant_id = j.tenant_id and w.customer_id = j.customer_id
where p.tenant_id = :tenant_a and p.kind = 'final';

-- 20,000 driver payout lines, one per load job, a third approved, a third settled (each made
-- Calculated, then moved forward, as the payout actions will).
insert into public.driver_payouts (tenant_id, branch_id, staff_id, job_id, calculated_amount, business_date, request_key)
select j.tenant_id, j.branch_id, :a_field2, j.id, 100, (j.created_at at time zone 'Asia/Kolkata')::date, gen_random_uuid()
from public.jobs j
where j.tenant_id = :tenant_a and j.needs_text = 'Load test job';
update public.driver_payouts d set status = 'approved', approved_at = now(), approved_by = :a_manager
where d.tenant_id = :tenant_a and d.job_id is not null and abs(hashtext(d.job_id::text)) % 3 <> 0;
update public.driver_payouts d set status = 'settled', settled_at = now(), settled_by = :a_cashier
where d.tenant_id = :tenant_a and d.status = 'approved' and abs(hashtext(d.job_id::text)) % 3 = 2;

analyze;

-- ======================================================================== the reads
select cmp_ok(pg_temp.ms_as(:a_field1,
  $$select * from public.leads where owner_staff_id = 'd1c00000-0000-4000-8000-000000000006' and status in ('new', 'follow_up')
    order by next_call_at limit 50$$), '<', 500::numeric, 'My leads (field staff, about 5,000 own) in under 0.5 s');
select cmp_ok(pg_temp.ms_as(:a_manager, $$select status, count(*) from public.leads group by status$$), '<', 500::numeric,
  'All leads by status (branch manager, 20,000) in under 0.5 s');
select cmp_ok(pg_temp.ms_as(:a_manager,
  $$select c.* from public.lead_calls c join public.leads l on l.id = c.lead_id where l.mobile = '9500012345'$$), '<', 500::numeric,
  'a lead''s calls (branch manager) in under 0.5 s');
select cmp_ok(pg_temp.ms_as(:a_reception,
  $$select * from public.follow_up_items where status = 'open' and due_at < now() + interval '1 day' order by due_at limit 100$$),
  '<', 500::numeric, 'Follow-up list due today (receptionist, 20,000 items) in under 0.5 s');
select cmp_ok(pg_temp.ms_as(:a_field1,
  $$select * from public.follow_up_items where status = 'open' order by due_at limit 100$$),
  '<', 500::numeric, 'Follow-up items of field staff (none visible) in under 0.5 s');
select cmp_ok(pg_temp.ms_as(:a_reception,
  $$select * from public.recurring_plans where status in ('active', 'paused') and ends_on <= current_date + 30 order by ends_on limit 100$$),
  '<', 500::numeric, 'Plans expiring in 30 days (receptionist, 5,000 plans) in under 0.5 s');
select cmp_ok(pg_temp.ms(
  $$select p.id from public.recurring_plans p where p.status = 'active' and p.next_on <= current_date + p.days_ahead$$),
  '<', 500::numeric, 'the hourly run finds due plans in under 0.5 s');
select cmp_ok(pg_temp.ms_as(:a_cashier,
  $$select * from public.wallets where pay_later_balance_amount > 0 order by pay_later_balance_amount desc limit 100$$),
  '<', 500::numeric, 'Pay-later list (cashier, 5,000 wallets) in under 0.5 s');
select cmp_ok(pg_temp.ms_as(:a_owner, $$select public.pay_later_list()$$),
  '<', 500::numeric, 'the Pay-later list screen read (Owner, 5,000 owing customers, 20,000 entries) in under 0.5 s');
select cmp_ok(pg_temp.ms_as(:a_owner, $$select public.pay_later_list('9600', false)$$),
  '<', 500::numeric, 'the Pay-later list with a search and everyone shown in under 0.5 s');
select cmp_ok(pg_temp.ms_as(:a_reception,
  $$select e.* from public.wallet_entries e join public.wallets w on w.id = e.wallet_id
    join public.customers c on c.id = w.customer_id where c.mobile = '9600004321' order by e.created_at$$),
  '<', 500::numeric, 'one customer''s Pay Later entries (receptionist, 20,000 entries) in under 0.5 s');
select cmp_ok(pg_temp.ms_as(:a_cashier,
  $$select staff_id, sum(payout_amount) from public.driver_payouts where status = 'approved' group by staff_id$$),
  '<', 500::numeric, 'Driver payouts waiting to settle (cashier, 20,000 lines) in under 0.5 s');
select cmp_ok(pg_temp.ms_as(:a_field2,
  $$select * from public.driver_payouts where staff_id = 'd1c00000-0000-4000-8000-000000000007' order by business_date desc limit 50$$),
  '<', 500::numeric, 'a driver''s own payouts in under 0.5 s');
select cmp_ok(pg_temp.ms(
  $$with p as (
      insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                                   collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
      select j.tenant_id, j.branch_id, j.id, j.id, 'final', m.id, m.is_cash_like, 1,
             'd1c00000-0000-4000-8000-000000000003', true, current_date, gen_random_uuid(), 'd1c00000-0000-4000-8000-000000000003'
      from public.jobs j join public.customers c on c.id = j.customer_id and c.mobile = '9600000777'
      join public.payment_modes m on m.tenant_id = j.tenant_id and m.base_key = 'pay_later'
      order by j.created_at limit 1
      returning id, job_id, amount)
    insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, entry_kind, amount, job_id, payment_id,
                                       business_date, request_key, created_by)
    select w.tenant_id, 'd1b00000-0000-4000-8000-000000000001', w.id, w.customer_id, 'charge', p.amount, p.job_id, p.id,
           current_date, gen_random_uuid(), 'd1c00000-0000-4000-8000-000000000002'
    from p, public.wallets w join public.customers c on c.id = w.customer_id where c.mobile = '9600000777'$$),
  '<', 100::numeric, 'one Pay Later payment and its charge, with every wallet check, in under 0.1 s');
select is((select count(*) from public.wallets w
           where w.pay_later_balance_amount <> (select coalesce(sum(e.signed_amount), 0) from public.wallet_entries e where e.wallet_id = w.id)),
  0::bigint, 'after 20,000 entries every wallet balance equals the sum of its entries');

select diag(pg_temp.ms_as(:a_owner, $$select public.pay_later_list()$$)::text || $$ ms list$$); select diag(pg_temp.ms_as(:a_owner, $$select public.pay_later_list()$$)::text || $$ ms list again$$); select * from finish();
rollback;
