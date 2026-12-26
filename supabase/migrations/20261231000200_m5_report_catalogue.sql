-- M5, reports: the reports themselves (docs/reports.md section 1, DL-5807 to DL-5815). Each one is a
-- row in app.reports and its columns; the reader is in the migration before this one. Names and the
-- one-line explanations are in the language file reports.json.
-- Not here until they work: bill matching and month-end statement (M6), repeating orders (M7),
-- disputes (M8), win-back and scorecards (M9). Each is added with its own insert.
--
-- Values: $1 company, $2 locations, $3 and $4 first and last day, $5 and $6 the same as moments ($6 is
-- the start of the day after), $7 workspaces, $8 person, $9 stages, $10 payment modes, $11 names,
-- $12 hide phone numbers, $13 time zone, $14 today.

-- ---------------------------------------------------------------- shared pieces some reports need

-- Pay Later: what each customer owes and since when. The same rule as public.pay_later_list: what was
-- paid off, reversed or written off settles the oldest charges first, over the customer and every
-- record merged into it.
create function app.fig_pay_later(p_tenant_id uuid)
returns table (customer_id uuid, balance numeric, oldest_unpaid timestamptz, limit_amount numeric, last_reminder_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  with w as (
    select w.customer_id, w.pay_later_balance_amount, w.pay_later_limit_amount, w.last_reminder_at
    from public.wallets w
    join public.customers c on c.tenant_id = w.tenant_id and c.id = w.customer_id and c.status = 'active'
    where w.tenant_id = p_tenant_id and w.pay_later_balance_amount > 0
  ),
  fam as (
    select w.customer_id as root, w.customer_id as member from w
    union
    select w.customer_id, c.id from w join public.customers c on c.tenant_id = p_tenant_id and c.merged_into_customer_id = w.customer_id
  ),
  e as (
    select f.root, x.entry_kind, x.amount, x.created_at, x.id
    from fam f join public.wallet_entries x on x.tenant_id = p_tenant_id and x.customer_id = f.member and x.bucket = 'pay_later'
  ),
  paid as (
    select e.root, sum(e.amount) as paid from e
    where e.entry_kind in ('settlement', 'cancel_reversal', 'write_off', 'correction_minus') group by e.root
  ),
  runs as (
    select e.root, e.created_at, sum(e.amount) over (partition by e.root order by e.created_at, e.id) as running
    from e where e.entry_kind in ('charge', 'correction_plus')
  ),
  oldest as (
    select r.root, min(r.created_at) as at from runs r left join paid p on p.root = r.root
    where r.running > coalesce(p.paid, 0) group by r.root
  )
  select w.customer_id, w.pay_later_balance_amount, o.at,
         coalesce(w.pay_later_limit_amount, (select ts.pay_later_default_limit_amount from public.tenant_settings ts where ts.tenant_id = p_tenant_id), 0),
         w.last_reminder_at
  from w left join oldest o on o.root = w.customer_id
$$;

-- The delivery fee of a trip, shared equally by the orders that went (P1A-210). What does not divide
-- goes to the last order, so the shares add up to the fee to the paisa.
create view app.fig_fee_shares as
select s.tenant_id, s.job_id, s.bill_id, s.fee_amount,
       case when s.nr < s.n then round(s.fee_amount / s.n, 2)
            else s.fee_amount - round(s.fee_amount / s.n, 2) * (s.n - 1) end as fee_share
from (
  select j.tenant_id, j.id as job_id, coalesce(j.trip_id, j.id) as bill_id,
         coalesce((select f.amount from public.delivery_fees f
                   where f.tenant_id = j.tenant_id and f.bill_id = coalesce(j.trip_id, j.id)
                   order by f.created_at desc, f.id desc limit 1), 0) as fee_amount,
         case when j.trip_id is null then 1 else
           (select count(*) from public.jobs k where k.tenant_id = j.tenant_id and k.trip_id = j.trip_id and k.cancelled_at is null) end as n,
         case when j.trip_id is null then 1 else
           (select count(*) from public.jobs k where k.tenant_id = j.tenant_id and k.trip_id = j.trip_id and k.cancelled_at is null
              and k.job_number <= j.job_number) end as nr
  from public.jobs j
  where j.cancelled_at is null
) s;

-- A pay line that only brings a tip which came after the pay was approved.
create function app.fig_driver_line_is_tip(p_line_kind text, p_calculation jsonb) returns boolean
language sql
immutable
set search_path = ''
as $$ select p_line_kind = 'correction' and coalesce(p_calculation ->> 'kind', '') = 'tip' $$;

-- The driver's pay of a trip, shared by its orders the same way: by the orders that went, or, when every
-- one of them was cancelled, by all of them, so no pay is ever left out. Tips are the customer's money
-- passed on, not a cost of the delivery, and stand apart. The delivery fee is counted once, with the
-- first pay line of the trip: later lines correct the pay or bring a late tip.
create view app.fig_driver_pay_shares as
select l.tenant_id, l.branch_id, l.payout_id, l.business_date, l.profile_id, l.driver_id, j.id as job_id, j.job_number, j.workspace_id,
       case when t.nr < t.n then round(l.pay / t.n, 2) else l.pay - round(l.pay / t.n, 2) * (t.n - 1) end as pay_share,
       case when t.nr < t.n then round(l.tips / t.n, 2) else l.tips - round(l.tips / t.n, 2) * (t.n - 1) end as tip_share,
       l.is_first
from (
  select d.tenant_id, d.branch_id, d.id as payout_id, d.business_date, d.profile_id, coalesce(d.staff_id, d.external_driver_id) as driver_id,
         coalesce(d.trip_id, o.trip_id) as trip_id, coalesce(d.job_id, o.job_id) as job_id, x.tips, d.payout_amount - x.tips as pay,
         d.line_kind = 'payout' and not exists (
           select 1 from public.driver_payouts e where e.tenant_id = d.tenant_id and e.line_kind = 'payout'
             and coalesce(e.trip_id, e.job_id) = coalesce(d.trip_id, d.job_id) and (e.created_at, e.id) < (d.created_at, d.id)) as is_first
  from public.driver_payouts d
  left join public.driver_payouts o on o.tenant_id = d.tenant_id and o.id = d.corrects_payout_id
  cross join lateral (select d.tip_amount + case when app.fig_driver_line_is_tip(d.line_kind, d.calculation) then d.payout_amount else 0 end as tips) x
) l
join public.jobs j on j.tenant_id = l.tenant_id
  and case when l.trip_id is null then j.id = l.job_id
           else j.trip_id = l.trip_id and (j.cancelled_at is null or not exists (
             select 1 from public.jobs k where k.tenant_id = j.tenant_id and k.trip_id = j.trip_id and k.cancelled_at is null)) end
cross join lateral (
  select case when l.trip_id is null then 1 else
           (select count(*) from public.jobs k where k.tenant_id = j.tenant_id and k.trip_id = j.trip_id and (k.cancelled_at is null) = (j.cancelled_at is null)) end as n,
         case when l.trip_id is null then 1 else
           (select count(*) from public.jobs k where k.tenant_id = j.tenant_id and k.trip_id = j.trip_id and (k.cancelled_at is null) = (j.cancelled_at is null)
              and k.job_number <= j.job_number) end as nr
) t;
revoke all on function app.fig_pay_later(uuid), app.fig_driver_line_is_tip(text, jsonb) from public, anon, authenticated, service_role;
revoke all on app.fig_fee_shares, app.fig_driver_pay_shares from public, anon, authenticated;

-- The old function, which nothing called, now gives the same share as the report.
create or replace function app.money_job_delivery_fee_share(p_job_id uuid) returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((select s.fee_share from app.fig_fee_shares s where s.job_id = p_job_id), 0)
$$;

-- ---------------------------------------------------------------- the reports

insert into app.reports (report_key, sort_order, group_key, parent_key, kind, permission_keys, gate, area, module_key, branch_limit,
                         source, date_kind, base_where, is_company_wide, branch_expr, workspace_expr, staff_where, order_by)
values
  ('job_sheet', 100, 'orders', null, 'table', '{insights.view_reports,jobs.view_queue}', null, 'jobs', null, null,
   'app.fig_orders v', 'day',
   'v.tenant_id = $1 and not v.is_cancelled and ((not v.is_deferred and v.requested_on = $3) or (v.is_deferred and v.call_back_on = $3)
      or (v.completed_at >= $5 and v.completed_at < $6) or ($3 = $14 and v.is_open and v.due_on < $3))',
   false, 'v.branch_id', 'v.workspace_id',
   '(v.driver_staff_id = $8 or exists (select 1 from public.job_assignments ja where ja.tenant_id = v.tenant_id and ja.job_id = v.job_id
      and ja.staff_id = $8 and ja.removed_at is null))',
   'v.due_on, v.job_number'),

  ('jobs_by_stage', 200, 'orders', null, 'table', '{insights.view_reports}', null, 'jobs', null, null,
   'app.fig_orders v', 'range', 'v.tenant_id = $1 and v.created_at >= $5 and v.created_at < $6',
   false, 'v.branch_id', 'v.workspace_id', null,
   '(select w.sort_order from public.workspaces w where w.id = v.workspace_id), v.workspace_id,
    (select s.sort_order from public.workspace_stages s where s.id = v.stage_id), v.stage_id, v.branch_id'),

  ('jobs_by_workspace', 300, 'orders', null, 'table', '{insights.view_reports}', null, 'jobs', null, null,
   'app.fig_orders v', 'range',
   'v.tenant_id = $1 and ((v.created_at >= $5 and v.created_at < $6) or (v.completed_at >= $5 and v.completed_at < $6)
      or (v.cancelled_at >= $5 and v.cancelled_at < $6))',
   false, 'v.branch_id', 'v.workspace_id', null,
   '(select b.name from public.branches b where b.id = v.branch_id), v.branch_id,
    (select w.sort_order from public.workspaces w where w.id = v.workspace_id), v.workspace_id'),

  ('jobs_cancelled', 400, 'orders', null, 'table', '{insights.view_reports}', null, 'jobs', null, null,
   'app.fig_orders v left join public.customers c on c.tenant_id = v.tenant_id and c.id = v.customer_id', 'range',
   'v.tenant_id = $1 and v.cancelled_at >= $5 and v.cancelled_at < $6',
   false, 'v.branch_id', 'v.workspace_id', 'v.cancelled_by = $8', 'v.cancelled_at desc, v.job_number'),

  ('jobs_late', 500, 'orders', null, 'table', '{insights.view_reports}', null, 'jobs', null, null,
   -- An order with two alerts is one row: the limit and the time over it are both of the longest delay.
   '(select o.*, a.kinds, a.started_at, a.limit_seconds, a.late_seconds
     from (select y.job_id, string_agg(distinct y.kind, '','') as kinds, min(y.started_at) as started_at,
                  (array_agg(y.limit_seconds order by y.late_seconds desc, y.kind))[1] as limit_seconds, max(y.late_seconds) as late_seconds
           from (select x.job_id, x.kind, x.started_at, x.limit_minutes * 60 as limit_seconds,
                        greatest(0, app.branch_open_seconds(x.branch_id, x.started_at,
                          coalesce(case x.kind when ''not_dispatched'' then j.dispatched_at end, j.completed_at, j.cancelled_at, now()))
                          - x.limit_minutes * 60) as late_seconds
                 from app.delay_alerts_sent x join public.jobs j on j.tenant_id = x.tenant_id and j.id = x.job_id
                 where x.tenant_id = $1 and x.branch_id = any ($2) and x.started_at >= $5 and x.started_at < $6) y
           group by y.job_id) a
     join app.fig_orders o on o.tenant_id = $1 and o.job_id = a.job_id) v
     left join public.customers c on c.tenant_id = v.tenant_id and c.id = v.customer_id', 'range', null,
   false, 'v.branch_id', 'v.workspace_id',
   '(v.driver_staff_id = $8 or exists (select 1 from public.job_assignments ja where ja.tenant_id = v.tenant_id and ja.job_id = v.job_id
      and ja.staff_id = $8 and ja.removed_at is null))',
   'v.started_at desc, v.job_number'),

  ('redo_complaints', 600, 'orders', null, 'table', '{insights.view_reports}', null, 'jobs', null, null,
   '(select k.tenant_id, k.branch_id, j.workspace_id, ''complaint'' as what, k.complaint_number as number, j.job_number as about_order, k.customer_id,
            k.category_id as reason_id, null::text as reason_text, k.status as state, k.assigned_staff_id as staff_id, k.created_at, k.resolved_at
     from public.complaints k left join public.jobs j on j.tenant_id = k.tenant_id and j.id = k.job_id
     where k.tenant_id = $1 and k.created_at >= $5 and k.created_at < $6
       -- Complaints are read by people who handle them; anyone else sees the redos only.
       and k.branch_id = any ((select app.branch_ids_with(''jobs.manage_complaints''))::uuid[])
     union all
     select o.tenant_id, o.branch_id, o.workspace_id, ''redo'', o.job_number, p.job_number, o.customer_id,
            null, o.redo_reason, case when o.is_completed then ''completed'' when o.is_cancelled then ''cancelled'' else ''open'' end,
            o.driver_staff_id, o.created_at, o.completed_at
     from app.fig_orders o left join public.jobs p on p.tenant_id = o.tenant_id and p.id = o.redo_of_job_id
     where o.tenant_id = $1 and o.redo_of_job_id is not null and o.created_at >= $5 and o.created_at < $6) v
     left join public.customers c on c.tenant_id = v.tenant_id and c.id = v.customer_id', 'range', null,
   false, 'v.branch_id', 'v.workspace_id', 'v.staff_id = $8', 'v.created_at desc, v.number'),

  ('busiest_hours', 700, 'orders', null, 'table', '{insights.view_reports}', null, 'jobs', null, null,
   '(select d.n as weekday, o.job_id, o.hour
     from generate_series(1, 7) d(n)
     left join (select x.job_id, extract(isodow from x.created_at at time zone $13)::integer as dow,
                       extract(hour from x.created_at at time zone $13)::integer as hour
                from app.fig_orders x
                where x.tenant_id = $1 and x.branch_id = any ($2) and x.created_at >= $5 and x.created_at < $6
                  and ($7::uuid[] is null or x.workspace_id = any ($7))) o on o.dow = d.n) v', 'range', null,
   false, null, '$7[1]', null, 'v.weekday'),

  ('day_end', 800, 'money', null, 'table', '{insights.view_money_reports}', null, 'money', null, null,
   '(select l.branch_id, l.business_date as day, l.billed, l.delivery_fees, l.surcharges, l.received, l.money_in, l.received_cash, l.tips, l.refunds, l.handed_over,
            null::numeric as expected, null::numeric as counted, null::numeric as difference, null::text as reason, null::uuid as closed_by, false as is_close
     from app.fig_money_lines l where l.tenant_id = $1 and l.business_date between $3 and $4
     union all
     select d.branch_id, d.business_date, 0, 0, 0, 0, 0, 0, 0, 0, 0, d.expected_desk_cash_amount, d.counted_desk_cash_amount, d.difference_amount,
            -- Every reason of the close, in the order of its page: the cash first, then each group that differs,
            -- those for the people who may see that close.
            (select string_agg(r.reason, ''; '' order by r.n)
             from (select d.difference_reason as reason, 0 as n
                   union all
                   select d.groups -> g.name ->> ''reason'', g.n from unnest(app.money_day_groups()) with ordinality g(name, n)
                   where d.branch_id = any ((select app.money_close_branch_ids())::uuid[])) r),
            d.created_by, true
     from public.day_closes d where d.tenant_id = $1 and d.business_date between $3 and $4) v', 'range', null,
   false, 'v.branch_id', null, null, 'v.day desc, (select b.name from public.branches b where b.id = v.branch_id), v.branch_id'),

  -- The finished bills that are not even, from the rule of the day-end close (app.money_open_balances).
  ('balance_due', 810, 'money', 'day_end', 'table', '{insights.view_money_reports}', null, 'money', null, null,
   '(select b.id as at_branch, o.* from unnest($2::uuid[]) b(id) cross join lateral app.money_open_balances($1, b.id) o where o.balance > 0) v
    left join public.customers c on c.tenant_id = $1 and c.id = v.customer_id', 'now', null,
   false, 'v.at_branch', null, null, 'v.since, v.job_number, v.bill_id'),
  ('give_back', 820, 'money', 'day_end', 'table', '{insights.view_money_reports}', null, 'money', null, null,
   '(select b.id as at_branch, o.* from unnest($2::uuid[]) b(id) cross join lateral app.money_open_balances($1, b.id) o where o.balance < 0) v
    left join public.customers c on c.tenant_id = $1 and c.id = v.customer_id', 'now', null,
   false, 'v.at_branch', null, null, 'v.since, v.job_number, v.bill_id'),

  ('cash_handover', 900, 'money', null, 'table', '{insights.view_money_reports}', null, 'money', null, null,
   -- Everyone who collected or handed over cash at these locations in the period, or stands here with
   -- cash. What a person holds is one amount: it shows at the location where they stand, blank elsewhere.
   '(select m.staff_id, coalesce(pl.branch_id, m.branch_id) as branch_id, m.collected, m.handed_over,
            h.cash_in_hand_amount as held, h.overdue_amount as overdue, h.oldest_collected_at
     from (select x.staff_id, (array_agg(x.branch_id order by x.at desc))[1] as branch_id, sum(x.collected) as collected, sum(x.handed_over) as handed_over
           from (select p.collected_by_staff_id as staff_id, p.branch_id, p.created_at as at, p.signed_amount as collected, 0::numeric as handed_over
                 from public.payments p
                 where p.tenant_id = $1 and p.branch_id = any ($2) and p.business_date between $3 and $4
                   and p.is_cash_like and not p.is_desk_collection and p.collected_by_staff_id is not null
                 union all
                 select c.from_staff_id, c.branch_id, c.created_at, 0, case when c.kind = ''reverse'' then -c.amount else c.amount end
                 from public.cash_handovers c
                 where c.tenant_id = $1 and c.branch_id = any ($2) and c.business_date between $3 and $4 and c.from_staff_id is not null
                 union all
                 select s.staff_id, s.branch_id, s.last_collected_at, 0, 0 from app.fig_cash_places($1, app.report_branch_ids(''cash_handover'')) s where s.staff_id is not null and s.branch_id = any ($2)) x
           group by x.staff_id) m
     left join app.fig_cash_places($1, app.report_branch_ids(''cash_handover'')) pl on pl.staff_id = m.staff_id and pl.branch_id = any ($2)
     left join lateral app.money_staff_cash($1, pl.staff_id) h on pl.staff_id is not null) v', 'range',
   '(coalesce(v.held, 0) <> 0 or v.collected <> 0 or v.handed_over <> 0)',
   false, 'v.branch_id', null, 'v.staff_id = $8', 'v.overdue desc nulls last, v.held desc nulls last, v.staff_id'),
  ('cash_handover_list', 910, 'money', 'cash_handover', 'table', '{insights.view_money_reports}', null, 'money', null, null,
   'public.cash_handovers v', 'range', 'v.tenant_id = $1 and v.business_date between $3 and $4',
   false, 'v.branch_id', null, '(v.from_staff_id = $8 or v.received_by_staff_id = $8)', 'v.created_at desc, v.id'),

  ('collections', 1000, 'money', null, 'table', '{insights.view_money_reports}', null, 'money', null, null,
   'app.fig_payments v', 'range', 'v.tenant_id = $1 and v.business_date between $3 and $4',
   false, 'v.branch_id', null, 'v.collected_by_staff_id = $8',
   '(select b.name from public.branches b where b.id = v.branch_id), v.branch_id,
    (select m.sort_order from public.payment_modes m where m.id = v.payment_mode_id), v.payment_mode_id'),
  ('collections_by_day', 1010, 'money', 'collections', 'table', '{insights.view_money_reports}', null, 'money', null, null,
   'app.fig_payments v', 'range', 'v.tenant_id = $1 and v.business_date between $3 and $4',
   false, 'v.branch_id', null, 'v.collected_by_staff_id = $8',
   'v.business_date desc, v.branch_id, (select m.sort_order from public.payment_modes m where m.id = v.payment_mode_id), v.payment_mode_id'),

  ('pay_later', 1100, 'money', null, 'table', '{insights.view_money_reports}', 'app.can_read_wallets()', 'money', null, null,
   'app.fig_pay_later($1) v join public.customers c on c.tenant_id = $1 and c.id = v.customer_id', 'now',
   -- Someone who does not see every location sees the customers who owe at one of theirs.
   '(not exists (select 1 from public.branches b where b.tenant_id = $1 and not b.id = any ($2))
     or exists (select 1 from public.wallet_entries e where e.tenant_id = $1 and e.customer_id = v.customer_id and e.bucket = ''pay_later''
                and e.branch_id = any ($2)))',
   true, null, null, null, 'v.oldest_unpaid nulls last, v.balance desc, v.customer_id'),

  ('refunds_corrections', 1200, 'money', null, 'table', '{insights.view_money_reports}', null, 'money', null, null,
   '(select p.branch_id, p.business_date as day, p.created_at, p.job_id, p.payment_mode_id, p.reason, p.created_by,
            case when p.kind = ''refund'' then ''refund'' when p.counts_as = ''tip'' then ''tip_correction'' else ''payment_correction'' end as what,
            case when p.kind = ''refund'' then p.signed_amount end as refund,
            case when p.kind <> ''refund'' and p.counts_as <> ''tip'' then p.signed_amount end as payment_correction,
            case when p.kind <> ''refund'' and p.counts_as = ''tip'' then p.signed_amount end as tip_correction, null::numeric as bill_correction
     from app.fig_payments p
     where p.tenant_id = $1 and p.business_date between $3 and $4 and p.kind in (''refund'', ''correction_plus'', ''correction_minus'')
     union all
     select r.branch_id, r.business_date, r.created_at, r.job_id, null, r.reason, r.created_by, ''bill_correction'', null, null, null, r.amount
     from public.invoice_rows r where r.tenant_id = $1 and r.business_date between $3 and $4 and r.row_kind = ''correction'') v
     left join public.jobs j on j.tenant_id = $1 and j.id = v.job_id', 'range', null,
   false, 'v.branch_id', 'j.workspace_id', 'v.created_by = $8', 'v.created_at desc, v.job_id, v.what'),

  ('customers_new_returning', 1500, 'customers', null, 'table', '{insights.view_reports}', null, 'jobs', null, null,
   -- New: the month holds the customer''s first order ever, at any location. One rule for the rows and the total.
   '(select o.branch_id, o.workspace_id, o.job_id, f.root, to_char(o.created_at at time zone $13, ''YYYY-MM'') as month,
            to_char(f.first_at at time zone $13, ''YYYY-MM'') = to_char(o.created_at at time zone $13, ''YYYY-MM'') as is_new_month
     from app.fig_orders o
     join public.customers c on c.tenant_id = o.tenant_id and c.id = o.customer_id
     join (select coalesce(c1.merged_into_customer_id, c1.id) as root, min(o1.created_at) as first_at
           from app.fig_orders o1 join public.customers c1 on c1.tenant_id = o1.tenant_id and c1.id = o1.customer_id
           where o1.tenant_id = $1 group by 1) f on f.root = coalesce(c.merged_into_customer_id, c.id)
     where o.tenant_id = $1 and o.created_at >= $5 and o.created_at < $6) v', 'range', null,
   false, 'v.branch_id', 'v.workspace_id', null, 'v.month desc'),

  ('customer_360', 1600, 'customers', null, 'sections', '{insights.view_reports}', 'app.permission_scope(''customers.view'') = ''full''', null, null, null,
   -- Each of its tables follows its own part of HomeDesk (the next migration).
   null, 'now', null, true, null, null, null, null),

  ('points', 1700, 'loyalty', null, 'payload', '{insights.view_reports,reports.points.view}', null, 'loyalty', 'loyalty', null,
   null, 'range', null, false, null, null, null, null),
  ('vouchers', 1800, 'loyalty', null, 'payload', '{insights.view_reports,reports.vouchers.view}', null, 'loyalty', 'loyalty', null,
   null, 'range', null, false, null, null, null, null),

  ('ratings', 2000, 'customers', null, 'table', '{insights.view_reports}', 'app.can_view_ratings()', 'messages', null, null,
   'public.ratings v join public.jobs j on j.tenant_id = v.tenant_id and j.id = v.job_id
    left join public.customers c on c.tenant_id = v.tenant_id and c.id = j.customer_id', 'range',
   'v.tenant_id = $1 and v.created_at >= $5 and v.created_at < $6',
   false, 'v.branch_id', 'j.workspace_id',
   '(j.driver_staff_id = $8 or exists (select 1 from public.job_assignments ja where ja.tenant_id = j.tenant_id and ja.job_id = j.id
      and ja.staff_id = $8 and ja.removed_at is null))',
   'v.created_at desc, v.id'),

  ('incentives', 2100, 'staff', null, 'table', '{insights.view_money_reports}', null, 'earnings', null, 'app.earnings_branch_ids()',
   'public.incentive_lines v', 'range', 'v.tenant_id = $1 and v.earned_on between $3 and $4',
   false, 'v.branch_id', 'v.workspace_id', 'v.staff_id = $8', 'sum(v.amount) desc, v.staff_id, v.branch_id'),
  ('incentives_lines', 2110, 'staff', 'incentives', 'table', '{insights.view_money_reports}', null, 'earnings', null, 'app.earnings_branch_ids()',
   'public.incentive_lines v join public.jobs j on j.tenant_id = v.tenant_id and j.id = v.job_id
    join public.incentive_rules r on r.tenant_id = v.tenant_id and r.id = v.rule_id', 'range', 'v.tenant_id = $1 and v.earned_on between $3 and $4',
   false, 'v.branch_id', 'v.workspace_id', 'v.staff_id = $8', 'v.earned_on desc, v.created_at desc, v.id'),

  ('driver_payouts', 2300, 'staff', null, 'table', '{insights.view_money_reports}', null, 'earnings', null, 'app.branch_ids_with(''earnings.settle_driver_payouts'')',
   'public.driver_payouts v', 'range', 'v.tenant_id = $1 and v.business_date between $3 and $4',
   false, 'v.branch_id', null, 'v.staff_id = $8',
   '(select p.name from public.payment_profiles p where p.id = v.profile_id) nulls last, v.profile_id, sum(v.payout_amount) desc,
    coalesce(v.staff_id, v.external_driver_id)'),
  ('driver_payouts_by_order', 2310, 'staff', 'driver_payouts', 'table', '{insights.view_money_reports}', null, 'earnings', null,
   'app.branch_ids_with(''earnings.settle_driver_payouts'')',
   -- One person chosen: only their own pay lines are added up.
   '(select d.branch_id, d.job_id, d.job_number, d.workspace_id, max(d.business_date) as day, array_agg(distinct d.driver_id) as drivers,
            sum(d.pay_share) as pay_share, sum(d.tip_share) as tip_share,
            case when bool_or(d.is_first) then coalesce((select s.fee_share from app.fig_fee_shares s where s.tenant_id = $1 and s.job_id = d.job_id), 0)
                 else 0 end as fee_share
     from app.fig_driver_pay_shares d where d.tenant_id = $1 and d.business_date between $3 and $4 and ($8::uuid is null or d.driver_id = $8)
     group by d.branch_id, d.job_id, d.job_number, d.workspace_id) v', 'range', null,
   false, 'v.branch_id', 'v.workspace_id', 'true', 'v.day desc, v.job_number'),

  ('driver_cash', 2400, 'money', null, 'table', '{insights.view_money_reports}', null, 'money', null, null,
   -- As cash with staff: a driver stands at one location.
   '(select m.driver_id, coalesce(pl.branch_id, m.branch_id) as branch_id, m.collected, m.handed_over, pl.last_collected_at,
            case when pl.driver_id is not null then app.money_driver_cash($1, m.driver_id) end as held
     from (select x.driver_id, (array_agg(x.branch_id order by x.at desc))[1] as branch_id, sum(x.collected) as collected, sum(x.handed_over) as handed_over
           from (select p.collected_by_external_driver_id as driver_id, p.branch_id, p.created_at as at, p.signed_amount as collected, 0::numeric as handed_over
                 from public.payments p
                 where p.tenant_id = $1 and p.branch_id = any ($2) and p.business_date between $3 and $4
                   and p.is_cash_like and p.collected_by_external_driver_id is not null
                 union all
                 select c.from_external_driver_id, c.branch_id, c.created_at, 0, case when c.kind = ''reverse'' then -c.amount else c.amount end
                 from public.cash_handovers c
                 where c.tenant_id = $1 and c.branch_id = any ($2) and c.business_date between $3 and $4 and c.from_external_driver_id is not null
                 union all
                 select s.driver_id, s.branch_id, s.last_collected_at, 0, 0 from app.fig_cash_places($1, app.report_branch_ids(''driver_cash'')) s where s.driver_id is not null and s.branch_id = any ($2)) x
           group by x.driver_id) m
     left join app.fig_cash_places($1, app.report_branch_ids(''driver_cash'')) pl on pl.driver_id = m.driver_id and pl.branch_id = any ($2)) v', 'range',
   '(coalesce(v.held, 0) <> 0 or v.collected <> 0 or v.handed_over <> 0)',
   false, 'v.branch_id', null, null, 'v.held desc nulls last, v.driver_id'),

  ('leads', 2600, 'leads', null, 'table', '{insights.view_reports}', null, 'leads', 'leads', null,
   'public.leads v', 'range', 'v.tenant_id = $1 and ((v.created_at >= $5 and v.created_at < $6) or (v.converted_at >= $5 and v.converted_at < $6))',
   false, 'v.branch_id', 'v.interested_workspace_id', 'v.owner_staff_id = $8', 'count(*) desc, v.source'),
  ('leads_by_person', 2610, 'leads', 'leads', 'table', '{insights.view_reports}', null, 'leads', 'leads', null,
   'public.leads v', 'range', 'v.tenant_id = $1 and ((v.created_at >= $5 and v.created_at < $6) or (v.converted_at >= $5 and v.converted_at < $6))',
   false, 'v.branch_id', 'v.interested_workspace_id', 'v.owner_staff_id = $8', 'count(*) desc, v.owner_staff_id'),
  ('leads_by_workspace', 2620, 'leads', 'leads', 'table', '{insights.view_reports}', null, 'leads', 'leads', null,
   'public.leads v', 'range', 'v.tenant_id = $1 and ((v.created_at >= $5 and v.created_at < $6) or (v.converted_at >= $5 and v.converted_at < $6))',
   false, 'v.branch_id', 'v.interested_workspace_id', 'v.owner_staff_id = $8', 'count(*) desc, v.interested_workspace_id'),

  ('campaigns', 2800, 'loyalty', null, 'payload', '{insights.view_reports,reports.campaigns.view}', null, 'loyalty', 'loyalty', null,
   null, 'range', null, false, null, null, null, null);

-- The daily order list belongs to Orders, which every plan has; the points and offer reports belong to
-- Loyalty. The other reports are Insights.
update app.reports set needs_insights = false where report_key in ('job_sheet', 'points', 'vouchers', 'campaigns');

-- ---------------------------------------------------------------- the columns
insert into app.report_columns (report_key, sort_order, column_key, value_type, expr, choice_key, total, is_group, guard) values
  ('job_sheet', 1, 'order', 'order', 'v.job_number', null, null, false, null),
  ('job_sheet', 2, 'branch', 'branch', 'v.branch_id', null, null, false, null),
  ('job_sheet', 3, 'workspace', 'name', 'v.workspace_id', null, null, false, null),
  ('job_sheet', 4, 'customer', 'customer', '(select c.name from public.customers c where c.tenant_id = v.tenant_id and c.id = v.customer_id)', null, null, false, null),
  ('job_sheet', 5, 'address', 'text', '(select nullif(concat_ws('', '', a.address_text, a.landmark, a.pin_code), '''') from public.customer_addresses a
     where a.tenant_id = v.tenant_id and a.id = v.address_id and a.erased_at is null)', null, null, false, 'customer'),
  ('job_sheet', 6, 'staff', 'people', '(array(select ja.staff_id from public.job_assignments ja where ja.tenant_id = v.tenant_id and ja.job_id = v.job_id
     and ja.removed_at is null) || v.driver_staff_id || v.external_driver_id)', null, null, false, null),
  ('job_sheet', 7, 'stage', 'name', 'v.stage_id', null, null, false, null),
  ('job_sheet', 8, 'due', 'date', 'v.due_on', null, null, false, null),
  ('job_sheet', 9, 'window', 'text', 'v.requested_window', null, null, false, null),

  ('jobs_by_stage', 1, 'branch', 'branch', 'v.branch_id', null, null, true, null),
  ('jobs_by_stage', 2, 'workspace', 'name', 'v.workspace_id', null, null, true, null),
  ('jobs_by_stage', 3, 'stage', 'name', 'v.stage_id', null, null, true, null),
  ('jobs_by_stage', 4, 'orders', 'int', 'count(*)', null, 'same', false, null),

  ('jobs_by_workspace', 1, 'branch', 'branch', 'v.branch_id', null, null, true, null),
  ('jobs_by_workspace', 2, 'workspace', 'name', 'v.workspace_id', null, null, true, null),
  ('jobs_by_workspace', 3, 'entered', 'int', 'count(*) filter (where v.created_at >= $5 and v.created_at < $6)', null, 'same', false, null),
  ('jobs_by_workspace', 4, 'completed', 'int', 'count(*) filter (where v.is_completed and v.completed_at >= $5 and v.completed_at < $6)', null, 'same', false, null),
  ('jobs_by_workspace', 5, 'cancelled', 'int', 'count(*) filter (where v.cancelled_at >= $5 and v.cancelled_at < $6)', null, 'same', false, null),
  -- Blank for a location where Money is switched off for this person.
  ('jobs_by_workspace', 6, 'sales', 'money', 'sum(case when v.branch_id = any ((select app.area_off_branch_ids(''money''))::uuid[]) then null
               when v.is_completed and v.completed_at >= $5 and v.completed_at < $6 then v.sales_amount else 0 end)', null,
     'case when count(*) = 0 then 0 else sum(case when v.branch_id = any ((select app.area_off_branch_ids(''money''))::uuid[]) then null
               when v.is_completed and v.completed_at >= $5 and v.completed_at < $6 then v.sales_amount else 0 end) end', false, 'money'),

  ('jobs_cancelled', 1, 'cancelled_at', 'datetime', 'v.cancelled_at', null, null, false, null),
  ('jobs_cancelled', 2, 'order', 'order', 'v.job_number', null, null, false, null),
  ('jobs_cancelled', 3, 'branch', 'branch', 'v.branch_id', null, null, false, null),
  ('jobs_cancelled', 4, 'workspace', 'name', 'v.workspace_id', null, null, false, null),
  ('jobs_cancelled', 5, 'customer', 'customer', 'c.name', null, null, false, null),
  ('jobs_cancelled', 6, 'reason', 'choice', 'case when v.cancel_reason = ''category'' then coalesce($11 ->> v.cancel_category_id::text, v.cancel_reason) else v.cancel_reason end', 'cancel_reason', null, false, null),
  ('jobs_cancelled', 7, 'note', 'text', 'v.cancel_reason_text', null, null, false, null),
  ('jobs_cancelled', 8, 'cancelled_by', 'person', 'v.cancelled_by', null, null, false, null),

  ('jobs_late', 1, 'since', 'datetime', 'v.started_at', null, null, false, null),
  ('jobs_late', 2, 'order', 'order', 'v.job_number', null, null, false, null),
  ('jobs_late', 3, 'branch', 'branch', 'v.branch_id', null, null, false, null),
  ('jobs_late', 4, 'workspace', 'name', 'v.workspace_id', null, null, false, null),
  ('jobs_late', 5, 'customer', 'customer', 'c.name', null, null, false, null),
  ('jobs_late', 6, 'what', 'choices', 'v.kinds', 'late', null, false, null),
  ('jobs_late', 7, 'limit', 'duration', 'v.limit_seconds', null, null, false, null),
  ('jobs_late', 8, 'late_seconds', 'duration', 'v.late_seconds', null, null, false, null),
  ('jobs_late', 9, 'stage', 'name', 'v.stage_id', null, null, false, null),

  ('redo_complaints', 1, 'created_at', 'datetime', 'v.created_at', null, null, false, null),
  ('redo_complaints', 2, 'what', 'choice', 'v.what', 'redo_what', null, false, null),
  ('redo_complaints', 3, 'number', 'order', 'v.number', null, null, false, null),
  ('redo_complaints', 4, 'about_order', 'order', 'v.about_order', null, null, false, null),
  ('redo_complaints', 5, 'branch', 'branch', 'v.branch_id', null, null, false, null),
  ('redo_complaints', 6, 'customer', 'customer', 'c.name', null, null, false, null),
  ('redo_complaints', 7, 'reason', 'text', 'coalesce($11 ->> v.reason_id::text, v.reason_text)', null, null, false, null),
  ('redo_complaints', 8, 'state', 'choice', 'v.state', 'redo_state', null, false, null),
  ('redo_complaints', 9, 'staff', 'person', 'v.staff_id', null, null, false, null),
  ('redo_complaints', 10, 'finished_at', 'datetime', 'v.resolved_at', null, null, false, null),

  ('busiest_hours', 1, 'weekday', 'choice', 'v.weekday', 'weekday', null, true, null),
  ('busiest_hours', 30, 'orders', 'int', 'count(v.job_id)', null, 'same', false, null),

  ('day_end', 1, 'day', 'date', 'v.day', null, null, true, null),
  ('day_end', 2, 'branch', 'branch', 'v.branch_id', null, null, true, null),
  ('day_end', 3, 'billed', 'money', 'sum(v.billed)', null, 'same', false, null),
  ('day_end', 4, 'delivery_fees', 'money', 'sum(v.delivery_fees)', null, 'same', false, null),
  ('day_end', 5, 'surcharges', 'money', 'sum(v.surcharges)', null, 'same', false, null),
  ('day_end', 6, 'received', 'money', 'sum(v.received)', null, 'same', false, null),
  ('day_end', 7, 'money_in', 'money', 'sum(v.money_in)', null, 'same', false, null),
  ('day_end', 8, 'received_cash', 'money', 'sum(v.received_cash)', null, 'same', false, null),
  ('day_end', 9, 'tips', 'money', 'sum(v.tips)', null, 'same', false, null),
  ('day_end', 10, 'handed_over', 'money', 'sum(v.handed_over)', null, 'same', false, null),
  ('day_end', 11, 'closed', 'choice', 'case when bool_or(v.is_close) then ''closed'' else ''open'' end', 'day_state', null, false, null),
  ('day_end', 12, 'expected', 'money', 'max(v.expected)', null, null, false, null),
  ('day_end', 13, 'counted', 'money', 'max(v.counted)', null, null, false, null),
  ('day_end', 14, 'difference', 'money', 'max(v.difference)', null, 'coalesce(sum(v.difference), 0)', false, null),
  ('day_end', 15, 'reason', 'text', 'max(v.reason)', null, null, false, null),
  ('day_end', 16, 'closed_by', 'person', '(array_agg(v.closed_by) filter (where v.closed_by is not null))[1]', null, null, false, null),

  ('balance_due', 1, 'since', 'datetime', 'v.since', null, null, false, null),
  ('balance_due', 2, 'branch', 'branch', 'v.at_branch', null, null, false, null),
  ('balance_due', 3, 'order', 'order', 'v.job_number', null, null, false, null),
  ('balance_due', 4, 'customer', 'customer', 'c.name', null, null, false, null),
  ('balance_due', 5, 'phone', 'phone', 'c.mobile', null, null, false, null),
  ('balance_due', 6, 'balance_due', 'money', 'v.balance', null, 'sum', false, null),
  ('balance_due', 7, 'days', 'int', '$14 - (v.since at time zone $13)::date', null, null, false, null),
  ('balance_due', 8, 'reason', 'text', 'v.reason', null, null, false, null),
  ('balance_due', 9, 'by', 'person', 'v.recorded_by', null, null, false, null),

  ('give_back', 1, 'since', 'datetime', 'v.since', null, null, false, null),
  ('give_back', 2, 'branch', 'branch', 'v.at_branch', null, null, false, null),
  ('give_back', 3, 'order', 'order', 'v.job_number', null, null, false, null),
  ('give_back', 4, 'customer', 'customer', 'c.name', null, null, false, null),
  ('give_back', 5, 'phone', 'phone', 'c.mobile', null, null, false, null),
  ('give_back', 6, 'give_back', 'money', 'v.money_back', null, 'sum', false, null),
  ('give_back', 7, 'to_correct', 'money', 'v.other_back', null, 'sum', false, null),
  ('give_back', 8, 'days', 'int', '$14 - (v.since at time zone $13)::date', null, null, false, null),

  ('cash_handover', 1, 'person', 'person', 'v.staff_id', null, null, false, null),
  ('cash_handover', 2, 'branch', 'branch', 'v.branch_id', null, null, false, null),
  ('cash_handover', 3, 'collected', 'money', 'v.collected', null, 'sum', false, null),
  ('cash_handover', 4, 'handed_over', 'money', 'v.handed_over', null, 'sum', false, null),
  ('cash_handover', 5, 'held', 'money', 'v.held', null, 'sum', false, null),
  ('cash_handover', 6, 'overdue', 'money', 'v.overdue', null, 'sum', false, null),
  ('cash_handover', 7, 'oldest', 'datetime', 'v.oldest_collected_at', null, null, false, null),

  ('cash_handover_list', 1, 'at', 'datetime', 'v.created_at', null, null, false, null),
  ('cash_handover_list', 2, 'day', 'date', 'v.business_date', null, null, false, null),
  ('cash_handover_list', 3, 'branch', 'branch', 'v.branch_id', null, null, false, null),
  ('cash_handover_list', 4, 'person', 'person', 'coalesce(v.from_staff_id, v.from_external_driver_id)', null, null, false, null),
  ('cash_handover_list', 5, 'received_by', 'person', 'v.received_by_staff_id', null, null, false, null),
  ('cash_handover_list', 6, 'what', 'choice', 'v.kind', 'handover_kind', null, false, null),
  ('cash_handover_list', 7, 'amount', 'money', 'case when v.kind = ''reverse'' then -v.amount else v.amount end', null, 'sum', false, null),
  ('cash_handover_list', 8, 'reason', 'text', 'v.reason', null, null, false, null),

  ('collections', 1, 'branch', 'branch', 'v.branch_id', null, null, true, null),
  ('collections', 2, 'mode', 'name', 'v.payment_mode_id', null, null, true, null),
  ('collections_by_day', 1, 'day', 'date', 'v.business_date', null, null, true, null),
  ('collections_by_day', 2, 'branch', 'branch', 'v.branch_id', null, null, true, null),
  ('collections_by_day', 3, 'mode', 'name', 'v.payment_mode_id', null, null, true, null),

  ('pay_later', 1, 'customer', 'customer', 'c.name', null, null, false, null),
  ('pay_later', 2, 'phone', 'phone', 'c.mobile', null, null, false, null),
  ('pay_later', 3, 'balance', 'money', 'v.balance', null, 'sum', false, null),
  ('pay_later', 4, 'limit', 'money', 'v.limit_amount', null, null, false, null),
  ('pay_later', 5, 'oldest_unpaid', 'datetime', 'v.oldest_unpaid', null, null, false, null),
  ('pay_later', 6, 'days', 'int', '$14 - (v.oldest_unpaid at time zone $13)::date', null, null, false, null),
  ('pay_later', 7, 'last_reminder', 'datetime', 'v.last_reminder_at', null, null, false, null),

  ('refunds_corrections', 1, 'at', 'datetime', 'v.created_at', null, null, false, null),
  ('refunds_corrections', 2, 'day', 'date', 'v.day', null, null, false, null),
  ('refunds_corrections', 3, 'branch', 'branch', 'v.branch_id', null, null, false, null),
  ('refunds_corrections', 4, 'order', 'order', 'j.job_number', null, null, false, null),
  ('refunds_corrections', 5, 'what', 'choice', 'v.what', 'correction_kind', null, false, null),
  ('refunds_corrections', 6, 'mode', 'name', 'v.payment_mode_id', null, null, false, null),
  ('refunds_corrections', 7, 'refund', 'money', 'v.refund', null, 'sum', false, null),
  ('refunds_corrections', 8, 'payment_correction', 'money', 'v.payment_correction', null, 'sum', false, null),
  ('refunds_corrections', 9, 'tip_correction', 'money', 'v.tip_correction', null, 'sum', false, null),
  ('refunds_corrections', 12, 'bill_correction', 'money', 'v.bill_correction', null, 'sum', false, null),
  ('refunds_corrections', 13, 'reason', 'text', 'v.reason', null, null, false, null),
  ('refunds_corrections', 14, 'by', 'person', 'v.created_by', null, null, false, null),

  ('customers_new_returning', 1, 'month', 'month', 'v.month', null, null, true, null),
  ('customers_new_returning', 2, 'new_customers', 'int', 'count(distinct v.root) filter (where v.is_new_month)', null, 'same', false, null),
  ('customers_new_returning', 3, 'returning_customers', 'int', 'count(distinct v.root) filter (where not v.is_new_month)', null, 'same', false, null),
  ('customers_new_returning', 4, 'customers', 'int', 'count(distinct v.root)', null, 'same', false, null),
  ('customers_new_returning', 5, 'new_orders', 'int', 'count(*) filter (where v.is_new_month)', null, 'same', false, null),
  ('customers_new_returning', 6, 'returning_orders', 'int', 'count(*) filter (where not v.is_new_month)', null, 'same', false, null),
  ('customers_new_returning', 7, 'orders', 'int', 'count(*)', null, 'same', false, null),

  ('ratings', 1, 'at', 'datetime', 'v.created_at', null, null, false, null),
  ('ratings', 2, 'order', 'order', 'j.job_number', null, null, false, null),
  ('ratings', 3, 'branch', 'branch', 'v.branch_id', null, null, false, null),
  ('ratings', 4, 'workspace', 'name', 'j.workspace_id', null, null, false, null),
  ('ratings', 5, 'customer', 'customer', 'c.name', null, null, false, null),
  ('ratings', 6, 'driver', 'person', 'j.driver_staff_id', null, null, false, null),
  ('ratings', 7, 'product', 'decimal', 'v.product_stars', null, 'round(avg(v.product_stars), 2)', false, null),
  ('ratings', 8, 'delivery', 'decimal', 'v.driver_stars', null, 'round(avg(v.driver_stars), 2)', false, null),
  ('ratings', 9, 'service', 'decimal', 'v.service_stars', null, 'round(avg(v.service_stars), 2)', false, null),
  ('ratings', 10, 'lowest', 'decimal', 'v.lowest_stars', null, 'round(avg(v.lowest_stars), 2)', false, null),
  ('ratings', 11, 'comment', 'text', 'v.comment', null, null, false, null),

  ('incentives', 1, 'person', 'person', 'v.staff_id', null, null, true, null),
  ('incentives', 2, 'branch', 'branch', 'v.branch_id', null, null, true, null),
  ('incentives', 3, 'lines', 'int', 'count(*)', null, 'same', false, null),
  ('incentives', 4, 'pending', 'money', 'coalesce(sum(v.amount) filter (where v.status = ''pending_approval''), 0)', null, 'same', false, null),
  ('incentives', 5, 'approved', 'money', 'coalesce(sum(v.amount) filter (where v.status = ''approved''), 0)', null, 'same', false, null),
  ('incentives', 6, 'settled', 'money', 'coalesce(sum(v.amount) filter (where v.status = ''settled''), 0)', null, 'same', false, null),
  ('incentives', 7, 'earned', 'money', 'coalesce(sum(v.amount) filter (where v.status <> ''rejected''), 0)', null, 'same', false, null),
  ('incentives', 8, 'rejected', 'money', 'coalesce(sum(v.amount) filter (where v.status = ''rejected''), 0)', null, 'same', false, null),
  ('incentives_lines', 1, 'day', 'date', 'v.earned_on', null, null, false, null),
  ('incentives_lines', 2, 'person', 'person', 'v.staff_id', null, null, false, null),
  ('incentives_lines', 3, 'branch', 'branch', 'v.branch_id', null, null, false, null),
  ('incentives_lines', 4, 'order', 'order', 'j.job_number', null, null, false, null),
  ('incentives_lines', 5, 'rule', 'text', 'r.rule_name', null, null, false, null),
  ('incentives_lines', 6, 'state', 'choice', 'v.status', 'incentive_state', null, false, null),
  ('incentives_lines', 7, 'amount', 'money', 'v.amount', null, 'sum', false, null),
  ('incentives_lines', 8, 'paid_at', 'datetime', 'v.settled_at', null, null, false, null),

  ('driver_payouts', 1, 'profile', 'name', 'v.profile_id', null, null, true, null),
  ('driver_payouts', 2, 'driver', 'person', 'coalesce(v.staff_id, v.external_driver_id)', null, null, true, null),
  ('driver_payouts', 3, 'branch', 'branch', 'v.branch_id', null, null, true, null),
  ('driver_payouts', 4, 'trips', 'int', 'count(*) filter (where v.line_kind = ''payout'')', null, 'same', false, null),
  ('driver_payouts', 5, 'calculated', 'money', 'coalesce(sum(v.calculated_amount) filter (where not app.fig_driver_line_is_tip(v.line_kind, v.calculation)), 0)', null, 'same', false, null),
  ('driver_payouts', 6, 'tips', 'money', 'coalesce(sum(v.tip_amount), 0) + coalesce(sum(v.payout_amount) filter (where app.fig_driver_line_is_tip(v.line_kind, v.calculation)), 0)', null, 'same', false, null),
  ('driver_payouts', 7, 'payable', 'money', 'sum(v.payout_amount)', null, 'same', false, null),
  ('driver_payouts', 8, 'paid', 'money', 'coalesce(sum(v.payout_amount) filter (where v.status = ''settled''), 0)', null, 'same', false, null),
  ('driver_payouts', 9, 'unpaid', 'money', 'coalesce(sum(v.payout_amount) filter (where v.status <> ''settled''), 0)', null, 'same', false, null),
  ('driver_payouts_by_order', 1, 'day', 'date', 'v.day', null, null, false, null),
  ('driver_payouts_by_order', 2, 'order', 'order', 'v.job_number', null, null, false, null),
  ('driver_payouts_by_order', 3, 'branch', 'branch', 'v.branch_id', null, null, false, null),
  ('driver_payouts_by_order', 4, 'workspace', 'name', 'v.workspace_id', null, null, false, null),
  ('driver_payouts_by_order', 5, 'drivers', 'people', 'v.drivers', null, null, false, null),
  ('driver_payouts_by_order', 6, 'pay_share', 'money', 'v.pay_share', null, 'sum', false, null),
  ('driver_payouts_by_order', 9, 'tips', 'money', 'v.tip_share', null, 'sum', false, null),
  ('driver_payouts_by_order', 10, 'payable', 'money', 'v.pay_share + v.tip_share', null, 'sum', false, null),
  ('driver_payouts_by_order', 11, 'fee_share', 'money', 'case when v.branch_id = any ((select app.area_off_branch_ids(''money''))::uuid[]) then null else v.fee_share end', null,
     'case when count(*) = 0 then 0 else sum(case when v.branch_id = any ((select app.area_off_branch_ids(''money''))::uuid[]) then null else v.fee_share end) end', false, null),
  ('driver_payouts_by_order', 12, 'net_cost', 'money', 'case when v.branch_id = any ((select app.area_off_branch_ids(''money''))::uuid[]) then null else v.pay_share - v.fee_share end', null,
     'case when count(*) = 0 then 0 else sum(case when v.branch_id = any ((select app.area_off_branch_ids(''money''))::uuid[]) then null else v.pay_share - v.fee_share end) end', false, null),

  ('driver_cash', 1, 'driver', 'name', 'v.driver_id', null, null, false, null),
  ('driver_cash', 2, 'branch', 'branch', 'v.branch_id', null, null, false, null),
  ('driver_cash', 3, 'collected', 'money', 'v.collected', null, 'sum', false, null),
  ('driver_cash', 4, 'handed_over', 'money', 'v.handed_over', null, 'sum', false, null),
  ('driver_cash', 5, 'held', 'money', 'v.held', null, 'sum', false, null),
  ('driver_cash', 6, 'over_limit', 'choice', 'case when v.held is null then null when v.held > app.money_driver_limit($1) then ''yes'' else ''no'' end', 'yes_no', null, false, null),
  ('driver_cash', 7, 'last_collected', 'datetime', 'v.last_collected_at', null, null, false, null);

-- One column for each hour of the day.
insert into app.report_columns (report_key, sort_order, column_key, value_type, expr, total)
select 'busiest_hours', 2 + h, 'h' || h, 'heat', format('count(*) filter (where v.hour = %s)', h), 'same' from generate_series(0, 23) h;

-- The money columns both views of Collections share.
insert into app.report_columns (report_key, sort_order, column_key, value_type, expr, total)
select k, n, c, t, e, 'same'
from unnest(array['collections', 'collections_by_day']) k,
  (values (10, 'payments', 'int', 'count(*) filter (where v.counts_as <> ''tip'' and v.kind not in (''refund'', ''correction_plus'', ''correction_minus''))'),
          (11, 'collected', 'money', 'coalesce(sum(v.received_amount) filter (where v.kind not in (''refund'', ''correction_plus'', ''correction_minus'')), 0)'),
          (12, 'refunds', 'money', 'sum(v.refund_amount)'),
          (13, 'corrections', 'money', 'sum(v.correction_amount)'),
          (14, 'net', 'money', 'sum(v.received_amount)'),
          (15, 'money_in', 'money', 'sum(v.money_in_amount)'),
          (16, 'tips', 'money', 'sum(v.tip_amount)')) x(n, c, t, e);

-- The three views of leads: the same columns, a different first one.
insert into app.report_columns (report_key, sort_order, column_key, value_type, expr, choice_key, is_group) values
  ('leads', 1, 'source', 'choice', 'v.source', 'lead_source', true),
  ('leads_by_person', 1, 'person', 'person', 'v.owner_staff_id', null, true),
  ('leads_by_workspace', 1, 'workspace', 'name', 'v.interested_workspace_id', null, true);
insert into app.report_columns (report_key, sort_order, column_key, value_type, expr, total)
select k, n, c, t, e, 'same'
from unnest(array['leads', 'leads_by_person', 'leads_by_workspace']) k,
  (values (10, 'new_leads', 'int', 'count(*) filter (where v.created_at >= $5 and v.created_at < $6)'),
          (11, 'converted', 'int', 'count(*) filter (where v.created_at >= $5 and v.created_at < $6 and v.status = ''converted'')'),
          (12, 'rate', 'percent', 'round(100.0 * count(*) filter (where v.created_at >= $5 and v.created_at < $6 and v.status = ''converted'')
             / nullif(count(*) filter (where v.created_at >= $5 and v.created_at < $6), 0), 1)'),
          (13, 'still_open', 'int', 'count(*) filter (where v.created_at >= $5 and v.created_at < $6 and v.status in (''new'', ''follow_up''))'),
          (14, 'closed', 'int', 'count(*) filter (where v.created_at >= $5 and v.created_at < $6 and v.status like ''closed%'')'),
          (15, 'became_orders', 'int', 'count(*) filter (where v.converted_at >= $5 and v.converted_at < $6)')) x(n, c, t, e);
