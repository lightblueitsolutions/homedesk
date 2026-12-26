-- M5, reports: the Money overview draws the shared figures (docs/reports.md section 1, DL-5835).
-- What it draws is the money that came in: an order put on Pay Later, or paid with points or prepaid
-- balance, brings none that day, so an order paid later is counted once, on the day it is paid.
-- Until now the page added up payment rows by itself, with tips inside the takings, and stopped at
-- 20,000 rows. It now gets one line per day and way of paying, from the same rule as the reports and
-- the day-end close, however many payments there are. Same right and same locations as before.
--
-- The four totals on top of the page (DL-2180 to DL-2185, DL-5853) come from the same figures: one line
-- per day from the first day of last month, and how many orders of this month they belong to. An order
-- counts while its payments of that kind, corrections included, are above zero.
create function app.money_month_figures(p_tenant_id uuid, p_branch_ids uuid[], p_today date) returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with p as materialized (
    select x.business_date, x.job_id, x.counts_as, x.money_in_amount, x.tip_amount from app.fig_payments x
    where x.tenant_id = p_tenant_id and x.branch_id = any (p_branch_ids)
      and x.business_date between (date_trunc('month', p_today) - interval '1 month')::date and p_today
  ), o as (
    select sum(p.money_in_amount) filter (where p.counts_as = 'final') > 0 as on_delivery,
           sum(p.money_in_amount) filter (where p.counts_as = 'advance') > 0 as in_advance
    from p where p.business_date >= date_trunc('month', p_today)::date and p.job_id is not null and p.counts_as in ('final', 'advance')
    group by p.job_id
  )
  select jsonb_build_object(
    'days', coalesce((
      select jsonb_agg(to_jsonb(d) order by d.business_date)
      from (select p.business_date, sum(p.money_in_amount) as received, sum(p.tip_amount) as tips,
                   coalesce(sum(p.money_in_amount) filter (where p.counts_as = 'final'), 0) as delivery,
                   coalesce(sum(p.money_in_amount) filter (where p.counts_as = 'advance'), 0) as advance
            from p group by p.business_date) d), '[]'),
    'delivery_orders', (select count(*) from o where o.on_delivery),
    'advance_orders', (select count(*) from o where o.in_advance),
    'paid_orders', (select count(*) from o where o.on_delivery or o.in_advance))
$$;
revoke all on function app.money_month_figures(uuid, uuid[], date) from public, anon, authenticated;

create function public.money_overview_days(p_branch_id uuid default null) returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_tenant   uuid := app.current_tenant_id();
  v_branches uuid[];
  v_today    date;
  v_days     constant integer := 14;
begin
  if v_tenant is null or not coalesce(app.has_permission('money.view_all_cash'), false) then
    return null;
  end if;
  v_branches := array(select unnest(app.visible_branch_ids_for('money')) intersect select unnest(app.money_branch_ids()));
  if p_branch_id is not null then
    if not p_branch_id = any (v_branches) then
      return null;
    end if;
    v_branches := array[p_branch_id];
  end if;
  v_today := app.tenant_today(v_tenant);
  return jsonb_build_object('today', v_today, 'month', app.money_month_figures(v_tenant, v_branches, v_today), 'rows', coalesce((
    select jsonb_agg(to_jsonb(x) order by x.business_date, x.payment_mode_id, x.is_cash_like)
    from (select p.business_date, p.payment_mode_id, p.is_cash_like, sum(p.money_in_amount) as money_in, sum(p.tip_amount) as tip_amount
          from app.fig_payments p
          where p.tenant_id = v_tenant and p.branch_id = any (v_branches) and p.business_date between v_today - (v_days - 1) and v_today
          group by p.business_date, p.payment_mode_id, p.is_cash_like) x), '[]'));
end;
$$;
revoke all on function public.money_overview_days(uuid) from public, anon;
grant execute on function public.money_overview_days(uuid) to authenticated, service_role;
comment on function public.money_overview_days(uuid) is
  'M5: money in and tips of the last 14 days per way of paying, from the shared figures, and the totals of this month and the last, for the Money overview.';
