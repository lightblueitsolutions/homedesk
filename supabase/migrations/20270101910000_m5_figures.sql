-- M5, reports: one rule per figure (docs/reports.md section 1, DL-5800, DL-5801).
-- The dashboard, every report, every download and the day-end close read these, so the same filters
-- can only give the same number. Views, not functions: the planner looks through them, so a report of
-- 100,000 orders uses the indexes. Nobody signed in may read them directly.

-- One row per order. Pending leads and leads dropped before they became an order are not orders.
create view app.fig_orders as
select j.tenant_id, j.branch_id, j.workspace_id, j.id as job_id, j.job_number, j.customer_id, j.trip_id,
       j.created_at, j.completed_at, j.cancelled_at,
       j.completed_at is not null and j.cancelled_at is null as is_completed,
       j.cancelled_at is not null as is_cancelled,
       j.completed_at is null and j.cancelled_at is null as is_open,
       j.stage_id, j.stage_changed_at, j.requested_on, j.requested_window, j.is_deferred, j.call_back_on,
       case when j.is_deferred then j.call_back_on else j.requested_on end as due_on,
       j.address_id, j.order_source, j.driver_staff_id, j.external_driver_id, j.first_entry_by, j.completed_by,
       j.cancelled_by, j.cancel_reason, j.cancel_reason_text, j.cancel_category_id, j.redo_of_job_id, j.redo_reason,
       -- Recorded sales: the bills of a completed order, corrections included.
       case when j.completed_at is not null and j.cancelled_at is null then
         coalesce((select sum(r.amount) from public.invoice_rows r
                   where r.tenant_id = j.tenant_id and r.job_id = j.id), 0)
       else 0 end as sales_amount
from public.jobs j
where not j.is_pending_lead
  and (j.cancelled_at is null or not app.dashboard_is_dropped_lead(j));

-- One row per payment row, split into the figures it belongs to. A correction belongs to what it
-- corrects: correcting a tip changes the tips, never what was received. "Money in" leaves out Pay
-- Later, points and prepaid balance: they settle a bill, but no money comes in with them.
create view app.fig_payments as
select p.tenant_id, p.branch_id, p.id as payment_id, p.job_id, p.bill_id, p.business_date, p.created_at, p.kind,
       coalesce(o.kind, p.kind) as counts_as, p.payment_mode_id, p.is_cash_like, p.is_desk_collection,
       p.collected_by_staff_id, p.collected_by_external_driver_id, p.reference, p.reason, p.created_by,
       -- A membership is bought without an order: its payment belongs to the customer who bought it.
       coalesce(j.customer_id, cm.customer_id) as customer_id,
       p.signed_amount,
       case when coalesce(o.kind, p.kind) = 'tip' then 0 else p.signed_amount end as received_amount,
       case when coalesce(o.kind, p.kind) = 'tip' then p.signed_amount else 0 end as tip_amount,
       case when p.kind = 'refund' then p.signed_amount else 0 end as refund_amount,
       case when p.corrects_payment_id is not null and coalesce(o.kind, p.kind) <> 'tip' then p.signed_amount else 0 end as correction_amount,
       case when coalesce(o.kind, p.kind) = 'tip' or coalesce(m.base_key, '') in ('pay_later', 'loyalty_points', 'prepaid_balance') then 0
            else p.signed_amount end as money_in_amount
from public.payments p
join public.payment_modes m on m.tenant_id = p.tenant_id and m.id = p.payment_mode_id
left join public.payments o on o.tenant_id = p.tenant_id and o.id = p.corrects_payment_id
left join public.jobs j on j.id = p.job_id and j.tenant_id = p.tenant_id
left join public.customer_memberships cm on cm.id = coalesce(p.customer_membership_id, o.customer_membership_id) and cm.tenant_id = p.tenant_id;

-- Where a person who still holds cash stands: the location where they last collected some, among the
-- locations the reader may see (p_seen). So one reader never finds anybody's cash at two locations, and
-- never misses cash because its holder last collected at a location this reader does not see (DL-5849).
-- A refund or a correction keeps the location of the payment it belongs to, so it decides only when the
-- reader sees no collection of that person: the correction of an old payment moves nobody's cash.
create function app.fig_cash_places(p_tenant_id uuid, p_seen uuid[])
returns table (staff_id uuid, driver_id uuid, branch_id uuid, last_collected_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select s.id, null::uuid, l.branch_id, l.created_at
  from public.staff_profiles s
  cross join lateral (select p.branch_id, p.created_at from public.payments p
                      where p.tenant_id = s.tenant_id and p.branch_id = any (p_seen) and p.collected_by_staff_id = s.id and p.is_cash_like and not p.is_desk_collection
                      order by p.kind in ('refund', 'correction_minus', 'correction_plus'), p.created_at desc, p.id desc limit 1) l
  where s.tenant_id = p_tenant_id
  union all
  select null, d.id, l.branch_id, l.created_at
  from public.external_drivers d
  cross join lateral (select p.branch_id, p.created_at from public.payments p
                      where p.tenant_id = d.tenant_id and p.branch_id = any (p_seen) and p.collected_by_external_driver_id = d.id and p.is_cash_like
                      order by p.kind in ('refund', 'correction_minus', 'correction_plus'), p.created_at desc, p.id desc limit 1) l
  where d.tenant_id = p_tenant_id
$$;
revoke all on function app.fig_cash_places(uuid, uuid[]) from public, anon, authenticated, service_role;

-- Every row that moves a money figure of a day.
create view app.fig_money_lines as
select r.tenant_id, r.branch_id, r.business_date, r.amount as billed, 0::numeric as delivery_fees, 0::numeric as surcharges,
       0::numeric as received, 0::numeric as money_in, 0::numeric as received_cash, 0::numeric as tips, 0::numeric as refunds,
       0::numeric as corrections, 0::numeric as handed_over
from public.invoice_rows r
union all
-- A delivery fee is replaced, not added to: the day counts by how much it moved.
select f.tenant_id, f.branch_id, f.business_date, 0,
       f.amount - coalesce((select e.amount from public.delivery_fees e
                            where e.tenant_id = f.tenant_id and e.bill_id = f.bill_id and (e.created_at, e.id) < (f.created_at, f.id)
                            order by e.created_at desc, e.id desc limit 1), 0),
       0, 0, 0, 0, 0, 0, 0, 0
from public.delivery_fees f
union all
-- So is the urgent surcharge of an order.
select u.tenant_id, u.branch_id, u.business_date, 0, 0,
       u.amount - coalesce((select e.amount from public.urgent_surcharges e
                            where e.tenant_id = u.tenant_id and e.job_id = u.job_id and (e.created_at, e.id) < (u.created_at, u.id)
                            order by e.created_at desc, e.id desc limit 1), 0),
       0, 0, 0, 0, 0, 0, 0
from public.urgent_surcharges u
union all
select p.tenant_id, p.branch_id, p.business_date, 0, 0, 0, p.received_amount, p.money_in_amount,
       case when p.is_cash_like then p.received_amount else 0 end, p.tip_amount, p.refund_amount, p.correction_amount, 0
from app.fig_payments p
union all
select h.tenant_id, h.branch_id, h.business_date, 0, 0, 0, 0, 0, 0, 0, 0, 0,
       case when h.kind = 'reverse' then -h.amount else h.amount end
from public.cash_handovers h;

revoke all on app.fig_orders, app.fig_payments, app.fig_money_lines from public, anon, authenticated;

-- The money figures of each location and day. The caller checks who may see them.
create function app.money_day_figures(p_tenant_id uuid, p_branch_ids uuid[], p_from date, p_to date)
returns table (branch_id uuid, business_date date, billed numeric, delivery_fees numeric, surcharges numeric, received numeric,
               money_in numeric, received_cash numeric,
               tips numeric, refunds numeric, corrections numeric, handed_over numeric)
language sql
stable
security definer
set search_path = ''
as $$
  select l.branch_id, l.business_date, sum(l.billed), sum(l.delivery_fees), sum(l.surcharges), sum(l.received), sum(l.money_in),
         sum(l.received_cash), sum(l.tips),
         sum(l.refunds), sum(l.corrections), sum(l.handed_over)
  from app.fig_money_lines l
  where l.tenant_id = p_tenant_id and l.branch_id = any (p_branch_ids) and l.business_date between p_from and p_to
  group by l.branch_id, l.business_date
$$;
revoke all on function app.money_day_figures(uuid, uuid[], date, date) from public, anon, authenticated;
grant execute on function app.money_day_figures(uuid, uuid[], date, date) to service_role;

-- The dashboard's figures, now from the shared rule. Same answer columns, same rights.
create or replace function app.dashboard_figures(p_tenant_id uuid, p_branch_ids uuid[], p_start timestamptz, p_end timestamptz)
returns table (branch_id uuid, workspace_id uuid, orders bigint, completed bigint, cancelled bigint, sales numeric)
language sql
stable
security definer
set search_path = ''
as $$
  with entered as (
    select o.branch_id, o.workspace_id, count(*) as n
    from app.fig_orders o
    where o.tenant_id = p_tenant_id and o.branch_id = any (p_branch_ids)
      and o.created_at >= p_start and o.created_at < p_end
    group by 1, 2
  ),
  done as (
    select o.branch_id, o.workspace_id, count(*) as n, coalesce(sum(o.sales_amount), 0) as sales
    from app.fig_orders o
    where o.tenant_id = p_tenant_id and o.branch_id = any (p_branch_ids)
      and o.is_completed and o.completed_at >= p_start and o.completed_at < p_end
    group by 1, 2
  ),
  dropped as (
    select o.branch_id, o.workspace_id, count(*) as n
    from app.fig_orders o
    where o.tenant_id = p_tenant_id and o.branch_id = any (p_branch_ids)
      and o.cancelled_at >= p_start and o.cancelled_at < p_end
    group by 1, 2
  ),
  keys as (
    select e.branch_id, e.workspace_id from entered e
    union select d.branch_id, d.workspace_id from done d
    union select x.branch_id, x.workspace_id from dropped x
  )
  select k.branch_id, k.workspace_id, coalesce(e.n, 0), coalesce(d.n, 0), coalesce(x.n, 0),
         coalesce(d.sales, 0)
  from keys k
  left join entered e on e.branch_id = k.branch_id and e.workspace_id = k.workspace_id
  left join done d on d.branch_id = k.branch_id and d.workspace_id = k.workspace_id
  left join dropped x on x.branch_id = k.branch_id and x.workspace_id = k.workspace_id
$$;
