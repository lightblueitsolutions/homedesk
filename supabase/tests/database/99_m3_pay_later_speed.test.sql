-- The Pay Later list at a realistic size (DL-5743): 5,000 owing customers with 20,000 orders on account, 500 of whom had
-- a received payment corrected later. What they owe depends on what was owed at each moment, so their account is followed
-- entry by entry; the list must still answer in under half a second.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''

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
create function pg_temp.list_as(p_user uuid, p_search text) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  v := public.pay_later_list(p_search, true);
  perform set_config('role', 'none', true);
  return v;
end;
$$;

-- ======================================================================== the load
-- Written directly, without the rules of entry: this is about reading.
update public.tenant_settings set is_pay_later_on = true where tenant_id = :tenant_a;
create temp table load_customers as
select g as n, gen_random_uuid() as id, gen_random_uuid() as wallet_id from generate_series(1, 5000) g;
create temp table load_orders as
select c.n, c.id as customer_id, c.wallet_id, k, gen_random_uuid() as job_id, gen_random_uuid() as payment_id,
       100 + (c.n * 7 + k * 13) % 400 as amount, now() - make_interval(days => 60 - k * 5, mins => c.n) as at
from load_customers c cross join generate_series(1, 4) k;
-- 500 customers paid 300 after their third order, and 60 of it was taken back after the fourth.
create temp table load_paid as
select c.n, c.id as customer_id, c.wallet_id, gen_random_uuid() as paid_id, gen_random_uuid() as back_id,
       gen_random_uuid() as entry_id,
       now() - make_interval(days => 43, mins => c.n) as paid_at, now() - make_interval(days => 20, mins => c.n) as back_at,
       (select o.job_id from load_orders o where o.n = c.n and o.k = 1) as job_id
from load_customers c where c.n <= 500;

set local session_replication_role = replica;
insert into public.customers (id, tenant_id, mobile, name, source)
select c.id, :tenant_a, '+91' || (9600000000 + c.n), 'Load customer ' || c.n, 'import' from load_customers c;
insert into public.wallets (id, tenant_id, customer_id, pay_later_limit_amount, pay_later_balance_amount, created_by)
select c.wallet_id, :tenant_a, c.id, 100000,
       (select sum(o.amount) from load_orders o where o.n = c.n) - case when c.n <= 500 then 240 else 0 end, :a_owner
from load_customers c;
insert into public.jobs (id, tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text,
                         stage_id, stage_changed_at, completed_at, completed_by, first_entry_by, created_by, created_at)
select o.job_id, :tenant_a, :a_branch_parent, :ws_pd, 'PD-' || (700000 + o.n * 4 + o.k), o.customer_id, 'phone', current_date - 60,
       'Load test job', (select s.id from public.workspace_stages s where s.workspace_id = :ws_pd and s.tag = 'completed'),
       o.at, o.at, :a_owner, :a_reception, :a_reception, o.at
from load_orders o;
insert into public.payments (id, tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, corrects_payment_id, reason,
                             collected_by_staff_id, is_desk_collection, business_date, request_key, created_by, created_at)
select x.id, :tenant_a, :a_branch_parent, x.job_id, x.job_id, x.kind, m.id, m.is_cash_like, x.amount, x.corrects, x.reason,
       :a_reception, true, current_date, gen_random_uuid(), :a_reception, x.at
from (select o.payment_id as id, o.job_id, 'final' as kind, 'pay_later' as mode, o.amount, null::uuid as corrects, null as reason, o.at from load_orders o
      union all select p.paid_id, p.job_id, 'pay_later_settlement', 'cash', 300, null, null, p.paid_at from load_paid p
      union all select p.back_id, p.job_id, 'correction_minus', 'cash', 60, p.paid_id, 'Counted again', p.back_at from load_paid p) x
join public.payment_modes m on m.tenant_id = :tenant_a and m.base_key = x.mode;
insert into public.wallet_entries (id, tenant_id, branch_id, wallet_id, customer_id, entry_kind, amount, job_id, payment_id, corrects_entry_id,
                                   reason, business_date, request_key, created_by, created_at)
select x.id, :tenant_a, :a_branch_parent, x.wallet_id, x.customer_id, x.kind, x.amount, x.job_id, x.payment_id, x.corrects,
       case when x.corrects is not null then 'Counted again' end, current_date, gen_random_uuid(), :a_reception, x.at
from (select gen_random_uuid() as id, o.wallet_id, o.customer_id, 'charge' as kind, o.amount, o.job_id, o.payment_id, null::uuid as corrects, o.at
      from load_orders o
      union all select p.entry_id, p.wallet_id, p.customer_id, 'settlement', 300, p.job_id, p.paid_id, null, p.paid_at from load_paid p
      union all select gen_random_uuid(), p.wallet_id, p.customer_id, 'correction_plus', 60, p.job_id, p.back_id, p.entry_id, p.back_at from load_paid p) x;
set local session_replication_role = origin;
analyze public.customers;
analyze public.wallets;
analyze public.wallet_entries;
analyze public.payments;
analyze public.jobs;

select is((select count(*) from public.wallets w join load_customers c on c.wallet_id = w.id
           where w.pay_later_balance_amount <> (select sum(e.signed_amount) from public.wallet_entries e where e.wallet_id = w.id)),
  0::bigint, 'the load is a true account: every balance is the sum of its entries');

-- ======================================================================== the timings
create temp table speed as
select pg_temp.ms_as(:a_owner, 'select public.pay_later_list(null, true)') as list_ms,
       pg_temp.ms_as(:a_owner, $$select public.pay_later_list('96000001', false)$$) as search_ms;
select cmp_ok((select list_ms from speed), '<', 500::numeric,
  format('the Pay Later list with 500 corrected accounts among 5,000 takes under 0.5 s (took %s ms)', (select list_ms from speed)));
select cmp_ok((select search_ms from speed), '<', 500::numeric,
  format('and so does a search in it (took %s ms)', (select search_ms from speed)));

select ok((select 'plan_cache_mode=force_generic_plan' = any (p.proconfig) and 'search_path=""' = any (p.proconfig)
           from pg_proc p where p.oid = 'app.money_pay_later_lines(uuid, uuid)'::regprocedure),
  'the function that follows an account keeps one plan for every customer');

-- The figures at this size: what is unpaid per order adds up to the balance, for every corrected account.
select is((select count(*) from load_paid p join public.wallets w on w.id = p.wallet_id
           where w.pay_later_balance_amount <> (select sum(l.unpaid) from app.money_pay_later_lines(:tenant_a, p.customer_id) l)),
  0::bigint, 'what is unpaid adds up to the balance of each corrected account');
-- The list shows its 500 oldest; a search brings the corrected accounts.
create temp table found as
select (r ->> 'customer_id')::uuid as customer_id, (r ->> 'balance')::numeric as balance, (r ->> 'oldest_unpaid_at')::timestamptz as oldest_at
from jsonb_array_elements(pg_temp.list_as(:a_owner, '96000001') -> 'rows') r;
select is((select count(*) from found f join load_paid p using (customer_id)), 100::bigint, 'a search shows a hundred corrected accounts');
select is((select count(*) from found f join load_paid p using (customer_id)
           cross join lateral (select sum(l.unpaid) as owed, min(l.charged_at) as since
                               from app.money_pay_later_lines(:tenant_a, p.customer_id) l where l.unpaid > 0) x
           where f.balance is distinct from x.owed or f.oldest_at is distinct from x.since),
  0::bigint, 'each with what it owes and the date of its oldest unpaid order');

-- The dashboard and the Pay Later report ask for every customer at once (DL-6044): the same days, as quickly.
create temp table figures as select clock_timestamp() as began, null::timestamptz as ended;
create temp table fig as select * from app.fig_pay_later(:tenant_a);
update figures set ended = clock_timestamp();
select cmp_ok((select extract(epoch from ended - began) * 1000 from figures), '<', 500::numeric,
  format('the same for the reports takes under 0.5 s (took %s ms)', (select round(extract(epoch from ended - began) * 1000) from figures)));
select is((select count(*) from fig f join load_customers c on c.id = f.customer_id where c.n <= 700
           and f.oldest_unpaid is distinct from (select min(l.charged_at) from app.money_pay_later_lines(:tenant_a, c.id) l where l.unpaid > 0)),
  0::bigint, 'and names the same oldest unpaid day as the account itself');

-- The kept plan must stay quick whatever else the company has. Where accounts are large and many payments were
-- corrected, the database would rather read every correction of the company, again for each customer. Told here to prefer
-- that, it must still look up one entry at a time: 20 accounts of 6 entries read 120 payments, not 20 times all 500.
create function pg_temp.payments_read() returns bigint language sql volatile as $$
  select coalesce(s.seq_tup_read, 0) + coalesce(s.idx_tup_fetch, 0) from pg_stat_xact_user_tables s where s.relid = 'public.payments'::regclass
$$;
set local enable_nestloop = off;
discard plans;
create temp table reads as select pg_temp.payments_read() as before, 0::bigint as after, 0::bigint as lines;
update reads set lines = (select count(*) from load_paid p cross join lateral app.money_pay_later_lines(:tenant_a, p.customer_id) l where p.n <= 20);
update reads set after = pg_temp.payments_read();
select is((select lines from reads), 80::bigint, 'twenty corrected accounts with four orders each are followed');
select cmp_ok((select after - before from reads), '<=', 120::bigint,
  format('and only their own payments are read (read %s)', (select after - before from reads)));
select * from finish();
rollback;
