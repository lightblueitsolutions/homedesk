-- What Home reads of a large company (DL-5748, DL-5749): the cash tile places a person by their newest cash, and the
-- morning briefing finds yesterday's cancelled orders by their time. Same answers as the rules written out in full, and
-- the work does not grow with all that ever happened.
begin;
\ir _fixtures.psql

select no_plan();
\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''

create function pg_temp.cash_as(p_user uuid, p_branch uuid) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  v := public.money_cash_overview(p_branch);
  perform set_config('role', 'none', true);
  return v;
end;
$$;

-- ======================================================================== cash: the load
-- 12,000 orders. Every fourth is paid in cash to a field person, at either location, some at the same moment; every
-- fifth of those is a correction or money given back. The rest is paid by card at the desk.
create temp table load as
select g as n, gen_random_uuid() as job_id, gen_random_uuid() as payment_id, g % 4 = 0 as is_cash,
       case when g % 8 = 0 then :a_field1::uuid else :a_field2::uuid end as staff_id,
       case when (g / 4) % 3 = 0 then :a_branch_child::uuid else :a_branch_parent::uuid end as branch_id,
       case when g % 20 = 0 then case when g % 40 = 0 then 'correction_minus' else 'refund' end else 'final' end as kind,
       10 + g % 90 as amount, date_trunc('minute', now()) - make_interval(mins => (12000 - g) / 25) as at
from generate_series(1, 12000) g;
set local session_replication_role = replica;
insert into public.jobs (id, tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text,
                         stage_id, stage_changed_at, completed_at, completed_by, first_entry_by, created_by, created_at)
select l.job_id, :tenant_a, l.branch_id, :ws_pd, 'PD-' || (700000 + l.n), (select c.id from public.customers c where c.tenant_id = :tenant_a order by c.id limit 1),
       'phone', current_date, 'Load test job', (select s.id from public.workspace_stages s where s.workspace_id = :ws_pd and s.tag = 'completed'),
       l.at, l.at, :a_owner, :a_reception, :a_reception, l.at
from load l;
insert into public.payments (id, tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, corrects_payment_id, reason,
                             collected_by_staff_id, is_desk_collection, business_date, request_key, created_by, created_at)
select l.payment_id, :tenant_a, l.branch_id, l.job_id, l.job_id, l.kind, m.id, m.is_cash_like, l.amount,
       case when l.kind = 'correction_minus' then (select x.payment_id from load x where x.n = l.n - 8) end,
       case when l.kind <> 'final' then 'Counted again' end,
       case when l.is_cash then l.staff_id else :a_reception end, not l.is_cash, current_date, gen_random_uuid(), :a_reception, l.at
from load l join public.payment_modes m on m.tenant_id = :tenant_a and m.base_key = case when l.is_cash then 'cash' else 'card' end;
-- The verifier gave money back once and never took any: that is all there is to place them by.
insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount, reason,
                             collected_by_staff_id, is_desk_collection, business_date, request_key, created_by, created_at)
select :tenant_a, :a_branch_child, l.job_id, l.job_id, 'refund', m.id, true, 5, 'Given back', :a_verifier, false, current_date, gen_random_uuid(), :a_owner, now()
from load l join public.payment_modes m on m.tenant_id = :tenant_a and m.base_key = 'cash' where l.n = 4;
set local session_replication_role = origin;
analyze public.payments;
analyze public.jobs;

-- ======================================================================== cash: the same answer as the rule in full
create function pg_temp.placed(p_seen uuid[], p_branch uuid) returns text language sql stable as $$
  select string_agg(concat_ws(' ', x.staff_id, x.branch_id, c.cash_in_hand_amount, c.overdue_amount, c.oldest_collected_at), E'\n' order by x.staff_id)
  from (select p.collected_by_staff_id as staff_id,
               (array_agg(p.branch_id order by (p.kind in ('refund', 'correction_minus', 'correction_plus')), p.created_at desc, p.id desc))[1] as branch_id
        from public.payments p
        where p.tenant_id = 'd1000000-0000-4000-8000-000000000000' and p.branch_id = any (p_seen) and p.is_cash_like and not p.is_desk_collection
          and p.collected_by_staff_id is not null
        group by p.collected_by_staff_id) x
  cross join lateral app.money_staff_cash('d1000000-0000-4000-8000-000000000000', x.staff_id) c
  where c.cash_in_hand_amount <> 0 and (p_branch is null or x.branch_id = p_branch)
$$;
create function pg_temp.shown(p_user uuid, p_branch uuid) returns text language sql volatile as $$
  select string_agg(concat_ws(' ', s ->> 'staff_id', s ->> 'branch_id', s ->> 'cash_in_hand', s ->> 'overdue', (s ->> 'oldest_collected_at')::timestamptz),
                    E'\n' order by (s ->> 'staff_id')::uuid)
  from jsonb_array_elements(pg_temp.cash_as(p_user, p_branch) -> 'staff') s
$$;
create temp table both_seen as select array[:a_branch_parent, :a_branch_child]::uuid[] as ids;
select isnt(pg_temp.shown(:a_owner, null), null, 'people hold cash');
select is(pg_temp.shown(:a_owner, null), pg_temp.placed((select ids from both_seen), null), 'everybody stands where the rule puts them');
select is(pg_temp.shown(:a_owner, :a_branch_parent), pg_temp.placed((select ids from both_seen), :a_branch_parent), 'the same with the first location picked');
select is(pg_temp.shown(:a_owner, :a_branch_child), pg_temp.placed((select ids from both_seen), :a_branch_child), 'and with the second');
select ok(pg_temp.shown(:a_owner, :a_branch_child) ~ :a_verifier, 'a person who only gave money back stands where they gave it');
delete from public.staff_branches where staff_id = :a_cashier and branch_id = :a_branch_child;
select is(pg_temp.shown(:a_cashier, null), pg_temp.placed(array[:a_branch_parent]::uuid[], null), 'a reader of one location sees what was taken there');
select ok(pg_temp.shown(:a_cashier, null) !~ :a_verifier, 'and nobody who was only at the other');

-- ======================================================================== cash: the work
create function pg_temp.payments_read() returns bigint language sql volatile as $$
  select coalesce(s.seq_tup_read, 0) + coalesce(s.idx_tup_fetch, 0) from pg_stat_xact_user_tables s where s.relid = 'public.payments'::regclass
$$;
create temp table reads as select pg_temp.payments_read() as before, 0::bigint as after,
  (select count(*) from public.payments p where p.tenant_id = :tenant_a and p.is_cash_like and not p.is_desk_collection and p.collected_by_staff_id is not null) as cash,
  (select count(*) from public.payments p where p.tenant_id = :tenant_a) as whole;
update reads set before = pg_temp.payments_read();
do $$ begin perform pg_temp.cash_as('d1c00000-0000-4000-8000-000000000001', null); end $$;
update reads set after = pg_temp.payments_read();
-- What each person holds is still added up from their own cash, and walked back from the newest: at most twice.
select cmp_ok((select after - before from reads), '<', (select cash * 2 + 100 from reads),
  format('only the cash of the people is read, not all %s payments (read %s)', (select whole from reads), (select after - before from reads)));

-- ======================================================================== the briefing: cancelled orders
-- 600 of the orders were cancelled, two of them yesterday at each location; one of each pair was a lead that went cold.
create temp table gone as
select l.job_id, l.branch_id, row_number() over (partition by l.branch_id order by l.n) as k from load l where l.n <= 1800 and l.n % 3 = 0;
set local session_replication_role = replica;
update public.jobs j set completed_at = null, completed_by = null, cancelled_by = :a_owner, cancel_reason = case when g.k % 2 = 0 then 'pending_not_confirmed' else 'customer_cancelled' end,
       cancelled_at = case when g.k <= 2 then (app.tenant_today(:tenant_a) - 1)::timestamp at time zone 'Asia/Kolkata' + interval '10 hours'
                           else now() - make_interval(days => 5 + g.k::int % 200) end
from gone g where g.job_id = j.id;
set local session_replication_role = origin;
analyze public.jobs;
-- Counts how often an order is asked whether it was only a lead that went cold.
create temp sequence cold_calls minvalue 0 start 0;
do $$
declare v text := pg_get_functiondef('app.dashboard_is_dropped_lead(public.jobs)'::regprocedure);
begin
  execute replace(v, 'app.dashboard_is_dropped_lead(', 'app.dashboard_is_dropped_lead_itself(');
  create or replace function app.dashboard_is_dropped_lead(p_job public.jobs) returns boolean
  language plpgsql stable security definer set search_path = '' as $f$
  begin
    perform nextval('pg_temp.cold_calls');
    return app.dashboard_is_dropped_lead_itself(p_job);
  end;
  $f$;
end $$;

select is((select string_agg(concat_ws(' ', b.name, o.completed, o.cancelled), ', ' order by b.name)
           from app.briefing_orders(:tenant_a, array[:a_branch_parent, :a_branch_child]::uuid[], app.tenant_today(:tenant_a)) o join public.branches b on b.id = o.branch_id),
          (select string_agg(concat_ws(' ', b.name,
             (select count(*) from public.jobs j where j.branch_id = b.id and not j.is_pending_lead and j.cancelled_at is null
                and (j.completed_at at time zone 'Asia/Kolkata')::date = app.tenant_today(:tenant_a) - 1), 1), ', ' order by b.name)
           from public.branches b where b.id in (:a_branch_parent, :a_branch_child)),
  'yesterday at each location: what was completed, and the one order that was cancelled; the cold lead is not counted');
select setval('pg_temp.cold_calls', 0);
do $$ begin perform * from app.briefing_orders('d1000000-0000-4000-8000-000000000000',
  array['d1b00000-0000-4000-8000-000000000001', 'd1b00000-0000-4000-8000-000000000002']::uuid[], app.tenant_today('d1000000-0000-4000-8000-000000000000')); end $$;
select cmp_ok((select last_value from cold_calls), '<=', 8::bigint,
  format('only yesterday''s cancelled orders are looked at, not all 600 (looked at %s)', (select last_value from cold_calls)));

select * from finish();
rollback;
