-- M5, reports: the points, offer and campaign reports use the shared rules (docs/reports.md section 1,
-- DL-5847, DL-5848). They were made before the shared figures, and differed from the other reports:
--   1. Sales counted every bill of an order that used an offer or came from a campaign, also when the
--      order was cancelled or is still open. Now: completed orders, as in every report (app.fig_orders).
--   2. The tables stopped at 500 offers and 200 campaigns, and so did their totals. Now: every one.
--   3. Without a location chosen they added up locations of every type, also for a person who may not
--      compare locations. Now: one location, or the locations of one type, by the rule of every report.
--   4. A location where Loyalty is switched off for the person was still counted. Now: left out.
-- Everything else in them is as it was. Who may open and download them does not change.

create or replace function app.report_voucher_uses(p_tenant_id uuid, p_scope uuid[], p_start timestamptz, p_end timestamptz)
returns table (voucher_id uuid, branch_id uuid, customer_id uuid, job_id uuid, discount numeric, is_released boolean, job_sales numeric, code_id uuid)
language sql
stable
security definer
set search_path = ''
as $$
  select u.voucher_id, u.branch_id, u.customer_id, u.job_id, u.discount_amount,
         exists (select 1 from public.voucher_uses r where r.tenant_id = u.tenant_id and r.releases_use_id = u.id),
         coalesce((select o.sales_amount from app.fig_orders o where o.tenant_id = u.tenant_id and o.job_id = u.job_id
                   and o.branch_id = any (p_scope)), 0),
         u.voucher_code_id
  from public.voucher_uses u
  where u.tenant_id = p_tenant_id and u.branch_id = any (p_scope) and u.entry_kind = 'use'
    and u.created_at >= p_start and u.created_at < p_end
$$;

-- The locations one of these reports counts, chosen as in every report. Null: may not open it. A star for the type is
-- the form of before (at the end of this file): every location the person may see in this report.
create function app.report_payload_ids(p_key text, p_branch_id uuid, p_type_label text) returns uuid[]
language sql
stable
security definer
set search_path = ''
as $$
  select case when not app.report_may_open(p_key) then null
    when p_type_label = '*' and p_branch_id is null then app.report_branch_ids(p_key)
    else array(select x::uuid from jsonb_array_elements_text(app.report_filters(p_key, jsonb_build_object('branch_id', p_branch_id, 'type_label', p_type_label)) -> 'branch_ids') x) end
$$;
revoke all on function app.report_payload_ids(text, uuid, text) from public, anon, authenticated, service_role;

-- The new form always names the type (or null for the one with the most locations). The old form, without a type, is at
-- the end of this file.

create function public.report_points(p_from date, p_to date, p_branch_id uuid, p_type_label text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_scope   uuid[] := app.report_payload_ids('points', p_branch_id, p_type_label);
  v_tz      text;
  v_cur     text;
  v_today   date;
  v_from    date;
  v_to      date;
  v_has     boolean;
  v_totals  jsonb;
  v_rows    jsonb;
  v_months  jsonb;
  v_expiry  jsonb;
begin
  if v_scope is null or cardinality(v_scope) = 0 then
    return null;
  end if;
  select ts.time_zone, ts.currency_code into v_tz, v_cur from public.tenant_settings ts where ts.tenant_id = v_tenant;
  v_tz := coalesce(v_tz, 'Asia/Kolkata');
  v_today := (now() at time zone v_tz)::date;
  v_to := least(coalesce(p_to, v_today), v_today);
  v_from := least(coalesce(p_from, v_to - 29), v_to);
  v_from := greatest(v_from, v_to - 1095);

  v_has := exists (select 1 from public.point_entries p where p.tenant_id = v_tenant and p.branch_id = any (v_scope));

  with k as (
    select p.branch_id, p.entry_kind, sum(p.points) as pts
    from public.point_entries p
    where p.tenant_id = v_tenant and p.branch_id = any (v_scope) and p.business_date between v_from and v_to
    group by 1, 2
  ),
  bal as (
    select p.branch_id, sum(p.signed_points) as pts
    from public.point_entries p
    where p.tenant_id = v_tenant and p.branch_id = any (v_scope) and p.business_date <= v_to
    group by 1
  ),
  br as (
    select b.id, b.name, b.type_label from public.branches b where b.tenant_id = v_tenant and b.id = any (v_scope)
  ),
  per as (
    select br.id, br.name, br.type_label,
           coalesce(sum(k.pts) filter (where k.entry_kind in ('earn', 'advance', 'referral', 'compensation', 'correction_plus')), 0) as issued,
           coalesce(sum(k.pts) filter (where k.entry_kind = 'redeem'), 0) as redeemed,
           coalesce(sum(k.pts) filter (where k.entry_kind = 'expire'), 0) as expired,
           coalesce(sum(k.pts) filter (where k.entry_kind = 'reverse'), 0) as reversed,
           coalesce(sum(k.pts) filter (where k.entry_kind = 'correction_minus'), 0) as taken_back,
           coalesce((select bal.pts from bal where bal.branch_id = br.id), 0) as balance
    from br left join k on k.branch_id = br.id
    group by br.id, br.name, br.type_label
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', per.id, 'name', per.name, 'type_label', per.type_label, 'issued', per.issued, 'redeemed', per.redeemed,
           'expired', per.expired, 'reversed', per.reversed, 'taken_back', per.taken_back, 'balance', per.balance)
           order by per.issued desc, per.name, per.id), '[]'::jsonb)
  into v_rows
  from per;

  select jsonb_build_object(
    'issued', coalesce(sum(k.pts) filter (where k.entry_kind in ('earn', 'advance', 'referral', 'compensation', 'correction_plus')), 0),
    'earned', coalesce(sum(k.pts) filter (where k.entry_kind = 'earn'), 0),
    'advance', coalesce(sum(k.pts) filter (where k.entry_kind = 'advance'), 0),
    'referral', coalesce(sum(k.pts) filter (where k.entry_kind = 'referral'), 0),
    'compensation', coalesce(sum(k.pts) filter (where k.entry_kind = 'compensation'), 0),
    'added_by_correction', coalesce(sum(k.pts) filter (where k.entry_kind = 'correction_plus'), 0),
    'redeemed', coalesce(sum(k.pts) filter (where k.entry_kind = 'redeem'), 0),
    'expired', coalesce(sum(k.pts) filter (where k.entry_kind = 'expire'), 0),
    'reversed', coalesce(sum(k.pts) filter (where k.entry_kind = 'reverse'), 0),
    'taken_back', coalesce(sum(k.pts) filter (where k.entry_kind = 'correction_minus'), 0),
    'balance', coalesce((select sum(p.signed_points) from public.point_entries p
                         where p.tenant_id = v_tenant and p.branch_id = any (v_scope) and p.business_date <= v_to), 0))
  into v_totals
  from (select p.entry_kind, sum(p.points) as pts
        from public.point_entries p
        where p.tenant_id = v_tenant and p.branch_id = any (v_scope) and p.business_date between v_from and v_to
        group by 1) k;

  select coalesce(jsonb_agg(jsonb_build_object('month', m.month, 'issued', m.issued, 'redeemed', m.redeemed,
                                               'expired', m.expired, 'reversed', m.reversed) order by m.month), '[]'::jsonb)
  into v_months
  from (
    select to_char(p.business_date, 'YYYY-MM') as month,
           coalesce(sum(p.points) filter (where p.entry_kind in ('earn', 'advance', 'referral', 'compensation', 'correction_plus')), 0) as issued,
           coalesce(sum(p.points) filter (where p.entry_kind = 'redeem'), 0) as redeemed,
           coalesce(sum(p.points) filter (where p.entry_kind = 'expire'), 0) as expired,
           coalesce(sum(p.points) filter (where p.entry_kind = 'reverse'), 0) as reversed
    from public.point_entries p
    where p.tenant_id = v_tenant and p.branch_id = any (v_scope) and p.business_date between v_from and v_to
    group by 1
  ) m;

  -- What is left of each batch that expires within 90 days, in three windows.
  select jsonb_build_object(
    'd30', jsonb_build_object('points', coalesce(sum(x.remaining) filter (where x.expires_on <= v_today + 30), 0),
                              'customers', count(distinct x.customer_id) filter (where x.expires_on <= v_today + 30)),
    'd60', jsonb_build_object('points', coalesce(sum(x.remaining) filter (where x.expires_on > v_today + 30 and x.expires_on <= v_today + 60), 0),
                              'customers', count(distinct x.customer_id) filter (where x.expires_on > v_today + 30 and x.expires_on <= v_today + 60)),
    'd90', jsonb_build_object('points', coalesce(sum(x.remaining) filter (where x.expires_on > v_today + 60), 0),
                              'customers', count(distinct x.customer_id) filter (where x.expires_on > v_today + 60)))
  into v_expiry
  from (
    select b.expires_on, b.customer_id,
           b.points - coalesce((select sum(mv.points) from public.point_entries mv
                                where mv.tenant_id = b.tenant_id and mv.batch_id = b.id), 0) as remaining
    from public.point_entries b
    where b.tenant_id = v_tenant and b.branch_id = any (v_scope) and b.batch_id is null
      and b.expires_on is not null and b.expires_on >= v_today and b.expires_on <= v_today + 90
  ) x
  where x.remaining > 0;

  return jsonb_build_object(
    'from', v_from, 'to', v_to, 'today', v_today, 'time_zone', v_tz, 'currency', coalesce(v_cur, 'INR'),
    'branch_id', case when cardinality(v_scope) = 1 and (p_branch_id is not null or not app.can_compare_branches()) then v_scope[1] end,
    'branches', app.report_branch_list(v_tenant, app.report_branch_ids('points')),
    'type_label', (select b.type_label from public.branches b where b.id = v_scope[1]),
    'can_export', app.report_may_export('points'),
    'can_compare', app.can_compare_branches(),
    'has_data', v_has, 'totals', v_totals, 'rows', case when app.can_compare_branches() then v_rows else '[]'::jsonb end, 'months', v_months, 'expiring', v_expiry,
    'server_time', now());
end;
$$
;

create function public.report_vouchers(p_from date, p_to date, p_branch_id uuid, p_type_label text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_scope   uuid[] := app.report_payload_ids('vouchers', p_branch_id, p_type_label);
  v_tz      text;
  v_cur     text;
  v_today   date;
  v_from    date;
  v_to      date;
  v_start   timestamptz;
  v_end     timestamptz;
  v_has     boolean;
  v_rows    jsonb;
  v_totals  jsonb;
  v_by_br   jsonb;
  v_count   integer;
  -- Every location of the company, closed ones too, also where only this report is switched off for the person.
  v_all     boolean := app.sees_every_branch_for('loyalty')
    and not exists (select 1 from public.branches b where b.tenant_id = v_tenant and not b.id = any (app.report_branch_ids('vouchers')));
  -- An offer's budget and its codes are the company's: beside them stands what every location gave so
  -- far. A person who does not see every location gets no budget, and only their own locations' part.
  v_ever    uuid[] := case when v_all then app.report_branch_ids('vouchers') else v_scope end;
begin
  if v_scope is null or cardinality(v_scope) = 0 then
    return null;
  end if;
  select ts.time_zone, ts.currency_code into v_tz, v_cur from public.tenant_settings ts where ts.tenant_id = v_tenant;
  v_tz := coalesce(v_tz, 'Asia/Kolkata');
  v_today := (now() at time zone v_tz)::date;
  v_to := least(coalesce(p_to, v_today), v_today);
  v_from := least(coalesce(p_from, v_to - 29), v_to);
  v_from := greatest(v_from, v_to - 1095);
  v_start := v_from::timestamp at time zone v_tz;
  v_end := (v_to + 1)::timestamp at time zone v_tz;

  v_has := exists (select 1 from public.vouchers v where v.tenant_id = v_tenant and v.branch_ids && v_scope);

  with u as materialized (
    select * from app.report_voucher_uses(v_tenant, v_scope, v_start, v_end)
  ),
  per as (
    select x.voucher_id,
           count(*) as uses,
           count(*) filter (where x.is_released) as released,
           coalesce(sum(x.discount) filter (where not x.is_released), 0) as discount,
           count(distinct x.customer_id) filter (where not x.is_released) as customers,
           coalesce(sum(x.job_sales) filter (where not x.is_released), 0) as sales
    from u x group by 1
  ),
  todate as (
    select x.voucher_id, coalesce(sum(x.discount), 0) as discount
    from app.report_voucher_uses(v_tenant, v_ever, '-infinity'::timestamptz, 'infinity'::timestamptz) x
    where not x.is_released group by 1
  ),
  -- Codes used are counted from the uses in the person's branches; codes made (a company-wide
  -- count) only for people who see every branch (review of PR 70, B1).
  codes as (
    select x.voucher_id, count(distinct x.code_id) filter (where not x.is_released) as used
    from app.report_voucher_uses(v_tenant, v_ever, '-infinity'::timestamptz, 'infinity'::timestamptz) x
    where x.code_id is not null group by 1
  ),
  made as (
    select c.voucher_id, count(*) as made from public.voucher_codes c where c.tenant_id = v_tenant group by 1
  ),
  listed as (
    select v.id, v.name, v.kind, v.value_amount, v.how_applied, v.is_coupon, v.is_active, v.valid_from, v.valid_to,
           case when v_all then v.budget_amount end as budget_amount, v.uses_limit,
           coalesce(per.uses, 0) as uses, coalesce(per.released, 0) as released, coalesce(per.discount, 0) as discount,
           coalesce(per.customers, 0) as customers, coalesce(per.sales, 0) as sales,
           coalesce(todate.discount, 0) as discount_to_date,
           case when v_all then made.made end as codes_made, coalesce(codes.used, 0) as codes_used
    from public.vouchers v
    left join per on per.voucher_id = v.id
    left join todate on todate.voucher_id = v.id
    left join codes on codes.voucher_id = v.id
    left join made on made.voucher_id = v.id
    where v.tenant_id = v_tenant
      and (per.voucher_id is not null
           or (v.branch_ids && v_scope and v.is_active and v.valid_to >= v_start))
  ),
  capped as (select l.* from listed l)
  select
    (select coalesce(jsonb_agg(jsonb_build_object(
           'id', c.id, 'name', c.name, 'kind', c.kind, 'value_amount', c.value_amount, 'how_applied', c.how_applied,
           'is_coupon', c.is_coupon, 'is_active', c.is_active, 'valid_from', c.valid_from, 'valid_to', c.valid_to,
           'uses', c.uses, 'released', c.released, 'net_uses', c.uses - c.released, 'discount', c.discount,
           'customers', c.customers, 'sales', c.sales, 'budget_amount', c.budget_amount,
           'discount_to_date', c.discount_to_date, 'uses_limit', c.uses_limit,
           'codes_made', c.codes_made, 'codes_used', c.codes_used)
           order by c.discount desc, c.name, c.id), '[]'::jsonb) from capped c),
    (select count(*) from listed),
    (select jsonb_build_object(
       'uses', count(*), 'released', count(*) filter (where x.is_released), 'net_uses', count(*) filter (where not x.is_released),
       'discount', coalesce(sum(x.discount) filter (where not x.is_released), 0),
       'customers', count(distinct x.customer_id) filter (where not x.is_released),
       'jobs', count(distinct x.job_id) filter (where not x.is_released),
       -- A job that took two offers counts once.
       'sales', coalesce((select sum(j.job_sales) from (select distinct on (y.job_id) y.job_sales from u y
                                                         where not y.is_released order by y.job_id) j), 0))
     from u x),
    (select coalesce(jsonb_agg(jsonb_build_object(
           'id', b.id, 'name', b.name, 'type_label', b.type_label, 'net_uses', coalesce(p.net_uses, 0),
           'discount', coalesce(p.discount, 0), 'sales', coalesce(p.sales, 0))
           order by coalesce(p.discount, 0) desc, b.name, b.id), '[]'::jsonb)
     from public.branches b
     left join (select x.branch_id, count(*) filter (where not x.is_released) as net_uses,
                       coalesce(sum(x.discount) filter (where not x.is_released), 0) as discount,
                       coalesce(sum(x.job_sales) filter (where not x.is_released), 0) as sales
                from u x group by 1) p on p.branch_id = b.id
     where b.tenant_id = v_tenant and b.id = any (v_scope))
  into v_rows, v_count, v_totals, v_by_br;

  return jsonb_build_object(
    'from', v_from, 'to', v_to, 'today', v_today, 'time_zone', v_tz, 'currency', coalesce(v_cur, 'INR'),
    'branch_id', case when cardinality(v_scope) = 1 and (p_branch_id is not null or not app.can_compare_branches()) then v_scope[1] end,
    'branches', app.report_branch_list(v_tenant, app.report_branch_ids('vouchers')),
    'type_label', (select b.type_label from public.branches b where b.id = v_scope[1]),
    'can_export', app.report_may_export('vouchers'),
    'can_compare', app.can_compare_branches(),
    'has_data', v_has, 'totals', v_totals, 'rows', v_rows, 'count', v_count, 'truncated', false,
    'by_branch', case when app.can_compare_branches() then v_by_br else '[]'::jsonb end,
    'server_time', now());
end;
$$
;

create function public.report_campaigns(p_from date, p_to date, p_branch_id uuid, p_type_label text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_scope   uuid[] := app.report_payload_ids('campaigns', p_branch_id, p_type_label);
  v_tz      text;
  v_cur     text;
  v_today   date;
  v_from    date;
  v_to      date;
  v_start   timestamptz;
  v_end     timestamptz;
  v_offers  jsonb;
  v_offer_t jsonb;
  v_leads   jsonb;
  v_lead_t  jsonb;
  v_refs    jsonb;
  v_has_v   boolean;
  v_has_l   boolean;
  v_has_r   boolean;
begin
  if v_scope is null or cardinality(v_scope) = 0 then
    return null;
  end if;
  select ts.time_zone, ts.currency_code into v_tz, v_cur from public.tenant_settings ts where ts.tenant_id = v_tenant;
  v_tz := coalesce(v_tz, 'Asia/Kolkata');
  v_today := (now() at time zone v_tz)::date;
  v_to := least(coalesce(p_to, v_today), v_today);
  v_from := least(coalesce(p_from, v_to - 29), v_to);
  v_from := greatest(v_from, v_to - 1095);
  v_start := v_from::timestamp at time zone v_tz;
  v_end := (v_to + 1)::timestamp at time zone v_tz;

  v_has_v := exists (select 1 from public.vouchers v where v.tenant_id = v_tenant and v.branch_ids && v_scope);
  v_has_l := exists (select 1 from public.leads l where l.tenant_id = v_tenant and l.branch_id = any (v_scope) and l.campaign_name is not null);
  v_has_r := exists (select 1 from public.referrals r where r.tenant_id = v_tenant and r.branch_id = any (v_scope));

  -- Offers.
  with per as (
    select u.voucher_id,
           count(*) filter (where not u.is_released) as net_uses,
           count(distinct u.customer_id) filter (where not u.is_released) as customers,
           coalesce(sum(u.job_sales) filter (where not u.is_released), 0) as sales,
           coalesce(sum(u.discount) filter (where not u.is_released), 0) as discount
    from app.report_voucher_uses(v_tenant, v_scope, v_start, v_end) u group by 1
  ),
  capped as (
    select v.id, v.name, v.kind, per.net_uses, per.customers, per.sales, per.discount
    from per join public.vouchers v on v.tenant_id = v_tenant and v.id = per.voucher_id
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', c.id, 'name', c.name, 'kind', c.kind, 'net_uses', c.net_uses, 'customers', c.customers,
           'sales', c.sales, 'discount', c.discount,
           'discount_percent', case when c.sales + c.discount > 0 then round(c.discount * 100 / (c.sales + c.discount), 1) end)
           order by c.discount desc, c.name, c.id), '[]'::jsonb),
         jsonb_build_object('net_uses', coalesce(sum(c.net_uses), 0), 'sales', coalesce(sum(c.sales), 0), 'discount', coalesce(sum(c.discount), 0))
  into v_offers, v_offer_t
  from capped c;

  -- Lead campaigns.
  with g as (
    select l.campaign_name as name,
           count(*) as leads,
           count(*) filter (where l.status = 'converted') as converted,
           count(*) filter (where l.status in ('new', 'follow_up')) as open,
           count(*) filter (where l.status like 'closed%') as closed,
           coalesce(sum((select o.sales_amount from app.fig_orders o
                         where o.tenant_id = l.tenant_id and o.job_id = l.converted_job_id and o.branch_id = any (v_scope))) filter (where l.status = 'converted'), 0) as sales
    from public.leads l
    where l.tenant_id = v_tenant and l.branch_id = any (v_scope) and l.campaign_name is not null
      and l.created_at >= v_start and l.created_at < v_end
    group by 1
  ),
  capped as (select g.* from g)
  select coalesce(jsonb_agg(jsonb_build_object(
           'name', c.name, 'leads', c.leads, 'converted', c.converted, 'open', c.open, 'closed', c.closed, 'sales', c.sales,
           'conversion_percent', case when c.leads > 0 then round(c.converted * 100.0 / c.leads, 1) end)
           order by c.leads desc, c.name), '[]'::jsonb),
         jsonb_build_object('leads', coalesce(sum(c.leads), 0), 'converted', coalesce(sum(c.converted), 0),
                            'sales', coalesce(sum(c.sales), 0))
  into v_leads, v_lead_t
  from capped c;

  -- Referrals.
  select jsonb_build_object(
    'total', count(*),
    'waiting', count(*) filter (where r.status = 'waiting'),
    'rewarded', count(*) filter (where r.status = 'rewarded'),
    'cancelled', count(*) filter (where r.status = 'cancelled'),
    'from_customers', count(*) filter (where r.referrer_customer_id is not null),
    'from_promoters', count(*) filter (where r.promoter_id is not null),
    'sales', coalesce(sum((select o.sales_amount from app.fig_orders o
                           where o.tenant_id = r.tenant_id and o.job_id = r.first_job_id and o.branch_id = any (v_scope))) filter (where r.status <> 'cancelled'), 0),
    'reward_points', coalesce((select sum(p.points) from public.point_entries p
                               where p.tenant_id = v_tenant and p.branch_id = any (v_scope) and p.entry_kind = 'referral'
                                 and p.business_date between v_from and v_to), 0))
  into v_refs
  from public.referrals r
  where r.tenant_id = v_tenant and r.branch_id = any (v_scope) and r.created_at >= v_start and r.created_at < v_end;

  return jsonb_build_object(
    'from', v_from, 'to', v_to, 'today', v_today, 'time_zone', v_tz, 'currency', coalesce(v_cur, 'INR'),
    'branch_id', case when cardinality(v_scope) = 1 and (p_branch_id is not null or not app.can_compare_branches()) then v_scope[1] end,
    'branches', app.report_branch_list(v_tenant, app.report_branch_ids('campaigns')),
    'type_label', (select b.type_label from public.branches b where b.id = v_scope[1]),
    'can_export', app.report_may_export('campaigns'),
    'can_compare', app.can_compare_branches(),
    'offers', jsonb_build_object('has_data', v_has_v, 'rows', v_offers, 'totals', v_offer_t),
    'lead_campaigns', jsonb_build_object('has_data', v_has_l, 'rows', v_leads, 'totals', v_lead_t),
    'referrals', jsonb_build_object('has_data', v_has_r) || v_refs,
    'server_time', now());
end;
$$
;

revoke all on function public.report_points(date, date, uuid, text), public.report_vouchers(date, date, uuid, text), public.report_campaigns(date, date, uuid, text)
  from public, anon;
grant execute on function public.report_points(date, date, uuid, text), public.report_vouchers(date, date, uuid, text), public.report_campaigns(date, date, uuid, text)
  to authenticated, service_role;
-- The form of before, for the pages still open or running when this goes live: they write "all" above the answer when no
-- location is chosen, so they get all (DL-5854). It goes in a later change, once nothing asks for it.
create or replace function public.report_points(p_from date default null, p_to date default null, p_branch_id uuid default null) returns jsonb
language sql stable security definer set search_path = ''
as $$ select public.report_points(p_from, p_to, p_branch_id, '*') $$;
create or replace function public.report_vouchers(p_from date default null, p_to date default null, p_branch_id uuid default null) returns jsonb
language sql stable security definer set search_path = ''
as $$ select public.report_vouchers(p_from, p_to, p_branch_id, '*') $$;
create or replace function public.report_campaigns(p_from date default null, p_to date default null, p_branch_id uuid default null) returns jsonb
language sql stable security definer set search_path = ''
as $$ select public.report_campaigns(p_from, p_to, p_branch_id, '*') $$;
comment on function public.report_points(date, date, uuid, text) is 'Report 17: loyalty points in a period, for one location or the locations of one type.';
comment on function public.report_vouchers(date, date, uuid, text) is 'Report 18: offers and vouchers in a period, for one location or the locations of one type.';
comment on function public.report_campaigns(date, date, uuid, text) is 'Report 28: offers, lead campaigns and referrals in a period, for one location or the locations of one type.';
