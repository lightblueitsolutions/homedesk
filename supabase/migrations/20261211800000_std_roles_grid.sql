-- Standard v4.1 step 12a (sections 6.1, 6.3, 6.5): the roles grid, one right per report and the
-- strict "nobody gives what they do not hold" rule. DL-2950..2969, cards TC-P9M12-01..05.
--
--   1. roles.description: the optional description of the two-step New role screen (6.3).
--   2. Six report keys: view and download for each of the points, offers and campaign reports
--      (6.1 "reports are catalogued individually"). "View reports" and "Download data" stay as the
--      grid's "Full access to all reports" master switch, so a report added later is on for roles
--      that hold the master switch and off for every other role (6.3).
--   3. app.report_scope_for / app.report_may_export: the report reads and the download log check
--      the master switch OR the report's own key. Nothing anyone can see today is taken away.
--   4. app.permission_scopes: "Redeem points" may be limited to own jobs (the Field Staff default
--      already holds it that way; before this a copy of Field Staff could not be saved).
--   5. app.role_assignable_by_caller: strict 6.5. A person who is not the Owner may give or manage
--      a role only when every right in it is one they hold themselves. The old exception for the
--      built-in staff roles (DL-241) is gone.
--   6. Branch Managers get "Mark staff pay settled" (Ibrahim's card, DL-2953), so they can still give
--      the Cashier role under the strict rule.
--   7. app.admin_save_role: also creates a role (New role, step 2 saves it) and saves the description.
--
-- The permission list itself now lives in code (src/core/permissions/catalogue.ts). This table stays
-- as the database's copy for foreign keys; a unit test fails when the two lists differ (DL-2951).

-- 1. Description ---------------------------------------------------------------------------------
alter table public.roles
  add column if not exists description text
    constraint roles_description_len check (description is null or char_length(description) <= 300);

comment on column public.roles.description is
  'Optional words about the role, shown in the role list and editor (standard 6.3). DL-2955.';

-- 2. One key per report and verb ------------------------------------------------------------------
insert into public.permission_keys (key, module, sort_order) values
  ('insights.report_points',            'insights', 540),
  ('insights.report_points_export',     'insights', 541),
  ('insights.report_vouchers',          'insights', 542),
  ('insights.report_vouchers_export',   'insights', 543),
  ('insights.report_campaigns',         'insights', 544),
  ('insights.report_campaigns_export',  'insights', 545)
on conflict (key) do nothing;

-- The Owner role row list stays complete (the Owner holds everything in any case).
insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select r.tenant_id, r.id, pk.key, 'full'
from public.roles r cross join public.permission_keys pk
where r.is_built_in and r.base_key = 'owner' and pk.sort_order between 540 and 545
on conflict (role_id, permission_key) do nothing;

-- 3. Report checks ---------------------------------------------------------------------------------
-- Branches the signed-in person may see in report p_report: null when they may not view it. The
-- master switch ("View reports") or the report's own key opens it; branches as before (DL-1490).
create or replace function app.report_scope_for(p_report text, p_branch_id uuid default null)
returns uuid[]
language plpgsql stable security definer
set search_path = ''
as $$
begin
  if app.current_tenant_id() is null or p_report is null
     or p_report not in ('points', 'vouchers', 'campaigns') then
    return null;
  end if;
  if not (app.is_owner()
          or app.has_permission('insights.view_reports')
          or app.has_permission('insights.report_' || p_report)) then
    return null;
  end if;
  if p_branch_id is null then
    return app.visible_branch_ids();
  end if;
  if p_branch_id = any (app.visible_branch_ids()) then
    return array[p_branch_id];
  end if;
  return '{}'::uuid[];
end;
$$;

comment on function app.report_scope_for(text, uuid) is
  'Branches the signed-in person may see in one report; null when they may not view it (DL-2952).';
revoke execute on function app.report_scope_for(text, uuid) from public, anon;
grant execute on function app.report_scope_for(text, uuid) to authenticated, service_role;

-- True when the signed-in person may download report p_report: "Download data" (the master switch)
-- or the report's own download key. Viewing is checked separately by app.report_scope_for.
create or replace function app.report_may_export(p_report text) returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
begin
  if app.current_tenant_id() is null or p_report is null
     or p_report not in ('points', 'vouchers', 'campaigns') then
    return false;
  end if;
  return coalesce(app.is_owner()
                  or app.has_permission('insights.export_data')
                  or app.has_permission('insights.report_' || p_report || '_export'), false);
end;
$$;

comment on function app.report_may_export(text) is
  'True when the signed-in person may download one report (DL-2952).';
revoke execute on function app.report_may_export(text) from public, anon;
grant execute on function app.report_may_export(text) to authenticated, service_role;

create or replace function public.report_points(p_from date default null, p_to date default null, p_branch_id uuid default null)
returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_scope   uuid[] := app.report_scope_for('points', p_branch_id);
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
    'branch_id', case when p_branch_id is not null and cardinality(v_scope) = 1 then p_branch_id end,
    'branches', app.report_branch_list(v_tenant, app.report_scope_for('points', null)),
    'can_export', app.report_may_export('points'),
    'can_compare', app.can_compare_branches(),
    'has_data', v_has, 'totals', v_totals, 'rows', case when app.can_compare_branches() then v_rows else '[]'::jsonb end, 'months', v_months, 'expiring', v_expiry,
    'server_time', now());
end;
$$;

create or replace function public.report_vouchers(p_from date default null, p_to date default null, p_branch_id uuid default null)
returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_scope   uuid[] := app.report_scope_for('vouchers', p_branch_id);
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
  v_more    boolean;
  v_all     boolean := app.is_owner() or app.has_permission('access.all_branches');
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
    from app.report_voucher_uses(v_tenant, v_scope, '-infinity'::timestamptz, 'infinity'::timestamptz) x
    where not x.is_released group by 1
  ),
  -- Codes used are counted from the uses in the person's branches; codes made (a company-wide
  -- count) only for people who see every branch (review of PR 70, B1).
  codes as (
    select x.voucher_id, count(distinct x.code_id) filter (where not x.is_released) as used
    from app.report_voucher_uses(v_tenant, v_scope, '-infinity'::timestamptz, 'infinity'::timestamptz) x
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
  capped as (select l.* from listed l order by l.discount desc, l.name, l.id limit 500)
  select
    (select coalesce(jsonb_agg(jsonb_build_object(
           'id', c.id, 'name', c.name, 'kind', c.kind, 'value_amount', c.value_amount, 'how_applied', c.how_applied,
           'is_coupon', c.is_coupon, 'is_active', c.is_active, 'valid_from', c.valid_from, 'valid_to', c.valid_to,
           'uses', c.uses, 'released', c.released, 'net_uses', c.uses - c.released, 'discount', c.discount,
           'customers', c.customers, 'sales', c.sales, 'budget_amount', c.budget_amount,
           'discount_to_date', c.discount_to_date, 'uses_limit', c.uses_limit,
           'codes_made', c.codes_made, 'codes_used', c.codes_used)
           order by c.discount desc, c.name, c.id), '[]'::jsonb) from capped c),
    (select count(*) > 500 from listed),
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
  into v_rows, v_more, v_totals, v_by_br;

  return jsonb_build_object(
    'from', v_from, 'to', v_to, 'today', v_today, 'time_zone', v_tz, 'currency', coalesce(v_cur, 'INR'),
    'branch_id', case when p_branch_id is not null and cardinality(v_scope) = 1 then p_branch_id end,
    'branches', app.report_branch_list(v_tenant, app.report_scope_for('vouchers', null)),
    'can_export', app.report_may_export('vouchers'),
    'can_compare', app.can_compare_branches(),
    'has_data', v_has, 'totals', v_totals, 'rows', v_rows, 'truncated', v_more,
    'by_branch', case when app.can_compare_branches() then v_by_br else '[]'::jsonb end,
    'server_time', now());
end;
$$;

create or replace function public.report_campaigns(p_from date default null, p_to date default null, p_branch_id uuid default null)
returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_scope   uuid[] := app.report_scope_for('campaigns', p_branch_id);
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
    order by per.discount desc, v.name, v.id limit 500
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
           coalesce(sum((select sum(i.amount) from public.invoice_rows i
                         where i.tenant_id = l.tenant_id and i.job_id = l.converted_job_id and i.branch_id = any (v_scope))) filter (where l.status = 'converted'), 0) as sales
    from public.leads l
    where l.tenant_id = v_tenant and l.branch_id = any (v_scope) and l.campaign_name is not null
      and l.created_at >= v_start and l.created_at < v_end
    group by 1
  ),
  capped as (select g.* from g order by g.leads desc, g.name limit 200)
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
    'sales', coalesce(sum((select sum(i.amount) from public.invoice_rows i
                           where i.tenant_id = r.tenant_id and i.job_id = r.first_job_id and i.branch_id = any (v_scope))) filter (where r.status <> 'cancelled'), 0),
    'reward_points', coalesce((select sum(p.points) from public.point_entries p
                               where p.tenant_id = v_tenant and p.branch_id = any (v_scope) and p.entry_kind = 'referral'
                                 and p.business_date between v_from and v_to), 0))
  into v_refs
  from public.referrals r
  where r.tenant_id = v_tenant and r.branch_id = any (v_scope) and r.created_at >= v_start and r.created_at < v_end;

  return jsonb_build_object(
    'from', v_from, 'to', v_to, 'today', v_today, 'time_zone', v_tz, 'currency', coalesce(v_cur, 'INR'),
    'branch_id', case when p_branch_id is not null and cardinality(v_scope) = 1 then p_branch_id end,
    'branches', app.report_branch_list(v_tenant, app.report_scope_for('campaigns', null)),
    'can_export', app.report_may_export('campaigns'),
    'can_compare', app.can_compare_branches(),
    'offers', jsonb_build_object('has_data', v_has_v, 'rows', v_offers, 'totals', v_offer_t),
    'lead_campaigns', jsonb_build_object('has_data', v_has_l, 'rows', v_leads, 'totals', v_lead_t),
    'referrals', jsonb_build_object('has_data', v_has_r) || v_refs,
    'server_time', now());
end;
$$;

create or replace function public.report_export_log(p_session_id uuid, p_ip inet, p_report_key text, p_filters jsonb)
returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid;
  v_f      jsonb := coalesce(p_filters, '{}'::jsonb);
  v_branch uuid;
begin
  perform app.auth_act_as_session(p_session_id);
  perform app.auth_note_visitor_ip(p_ip);
  v_tenant := app.current_tenant_id();
  if p_report_key is null or p_report_key not in ('points', 'vouchers', 'campaigns') then
    perform app.admin_fail('value_invalid', 'Unknown report.', '22023');
  end if;
  if v_tenant is null or app.report_scope_for(p_report_key, null) is null
     or not app.report_may_export(p_report_key) then
    perform app.admin_fail('not_allowed', 'You may not download reports.', '42501');
  end if;
  v_branch := nullif(v_f ->> 'branch_id', '')::uuid;
  if v_branch is not null and not (v_branch = any (app.report_scope_for(p_report_key, null))) then
    perform app.admin_fail('not_allowed', 'You may not download this location.', '42501');
  end if;
  perform app.log_activity(v_tenant, 'insights.report.exported', 'report', null, v_branch, null,
                           jsonb_build_object('report', p_report_key, 'format', 'csv', 'from', v_f ->> 'from',
                                              'to', v_f ->> 'to', 'branch_id', v_f ->> 'branch_id'));
  return jsonb_build_object('ok', true);
end;
$$;

-- 4. "Redeem points" may be limited to own jobs ----------------------------------------------------
create or replace function app.permission_scopes(p_key text) returns text[]
language sql immutable
set search_path = ''
as $$
  select case p_key
    when 'jobs.move_stage' then array['full', 'own', 'verification_only']
    when 'jobs.cancel' then array['full', 'own']
    when 'money.record_payment' then array['full', 'own']
    when 'customers.view' then array['full', 'own']
    when 'loyalty.redeem_points' then array['full', 'own']
    else array['full']
  end
$$;

-- 5. Strict no-escalation (standard 6.5, DL-2954) -------------------------------------------------
create or replace function app.role_assignable_by_caller(p_role_id uuid) returns boolean
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
begin
  if app.current_staff_id() is null or v_tenant is null or p_role_id is null then
    return false;
  end if;
  if not exists (select 1 from public.roles r where r.id = p_role_id and r.tenant_id = v_tenant) then
    return false;
  end if;
  if app.is_owner() then
    return true;
  end if;
  if app.is_elevated_role(p_role_id) then
    return false;
  end if;
  -- Every right in the role must be one the caller holds, at least as widely.
  return not exists (
    select 1
    from public.role_permissions rp
    where rp.role_id = p_role_id and rp.is_granted
      and not app.scope_covers(app.permission_scope(rp.permission_key), rp.scope));
end;
$$;

comment on function app.role_assignable_by_caller(uuid) is
  'True when the signed-in person may give (or manage someone with) this role: the Owner always; '
  'anyone else only for a role that is not elevated and holds nothing they lack (standard 6.5, DL-2954).';

-- 6. Branch Managers may mark staff pay settled (DL-2953) ------------------------------------------
create or replace function app.default_role_grants()
returns table (base_key text, permission_key text, scope text)
language sql immutable
set search_path = ''
as $$
  values
    -- Branch Manager (earnings.mark_settled added by DL-2953, so a manager may still give the
    -- Cashier role under the strict no-escalation rule)
    ('branch_manager', 'earnings.mark_settled', 'full'),
    ('branch_manager', 'jobs.create_first_entry', 'full'),
    ('branch_manager', 'jobs.view_queue', 'full'),
    ('branch_manager', 'jobs.move_stage', 'full'),
    ('branch_manager', 'jobs.approve_verification', 'full'),
    ('branch_manager', 'jobs.dispatch', 'full'),
    ('branch_manager', 'jobs.cancel', 'full'),
    ('branch_manager', 'jobs.approve_cancellation', 'full'),
    ('branch_manager', 'jobs.edit_completed', 'full'),
    ('branch_manager', 'money.record_payment', 'full'),
    ('branch_manager', 'money.make_correction', 'full'),
    ('branch_manager', 'money.receive_handover', 'full'),
    ('branch_manager', 'money.view_all_cash', 'full'),
    ('branch_manager', 'money.close_day', 'full'),
    ('branch_manager', 'customers.view', 'full'),
    ('branch_manager', 'customers.edit', 'full'),
    ('branch_manager', 'customers.remove_flag', 'full'),
    ('branch_manager', 'customers.change_mobile', 'full'),
    ('branch_manager', 'customers.merge', 'full'),
    ('branch_manager', 'customers.import', 'full'),
    ('branch_manager', 'access.manage_staff', 'full'),
    ('branch_manager', 'access.unblock_accounts', 'full'),
    ('branch_manager', 'access.issue_reset_links', 'full'),
    ('branch_manager', 'earnings.approve', 'full'),
    ('branch_manager', 'earnings.view_own', 'full'),
    ('branch_manager', 'field.manage_vehicles', 'full'),
    ('branch_manager', 'messaging.view_ratings', 'full'),
    ('branch_manager', 'access.view_activity_log', 'full'),
    ('branch_manager', 'jobs.restore_recycle_bin', 'full'),
    -- Receptionist
    ('receptionist', 'jobs.create_first_entry', 'full'),
    ('receptionist', 'jobs.view_queue', 'full'),
    ('receptionist', 'jobs.move_stage', 'full'),
    ('receptionist', 'jobs.dispatch', 'full'),
    ('receptionist', 'jobs.cancel', 'full'),
    ('receptionist', 'money.record_payment', 'full'),
    ('receptionist', 'money.receive_handover', 'full'),
    ('receptionist', 'customers.view', 'full'),
    ('receptionist', 'customers.edit', 'full'),
    ('receptionist', 'earnings.view_own', 'full'),
    -- Cashier
    ('cashier', 'jobs.create_first_entry', 'full'),
    ('cashier', 'jobs.view_queue', 'full'),
    ('cashier', 'jobs.cancel', 'full'),
    ('cashier', 'money.record_payment', 'full'),
    ('cashier', 'money.make_correction', 'full'),
    ('cashier', 'money.receive_handover', 'full'),
    ('cashier', 'money.view_all_cash', 'full'),
    ('cashier', 'money.close_day', 'full'),
    ('cashier', 'customers.view', 'full'),
    ('cashier', 'customers.edit', 'full'),
    ('cashier', 'earnings.mark_settled', 'full'),
    ('cashier', 'earnings.view_own', 'full'),
    -- Verifier
    ('verifier', 'jobs.view_queue', 'full'),
    ('verifier', 'jobs.move_stage', 'verification_only'),
    ('verifier', 'jobs.approve_verification', 'full'),
    ('verifier', 'customers.view', 'full'),
    ('verifier', 'earnings.view_own', 'full'),
    -- Field Staff
    ('field_staff', 'jobs.create_first_entry', 'full'),
    ('field_staff', 'jobs.move_stage', 'own'),
    ('field_staff', 'jobs.cancel', 'own'),
    ('field_staff', 'money.record_payment', 'own'),
    ('field_staff', 'customers.view', 'own'),
    ('field_staff', 'earnings.view_own', 'full'),
    -- Phase 2 section 12. "Branch" cells are 'full' (branch scope is enforced for everyone without
    -- "See all branches"). Rows the Owner may give away (payment profiles, export data) are granted to no built-in role: the Owner has them and can give them to a
    -- custom role. "Write off Pay Later" and "Leaver incentive override" are not keys at all
    -- (DL-212): only the Owner, checked as "is the Owner", never given to any role.
    ('branch_manager', 'leads.work_own', 'full'),
    ('branch_manager', 'leads.import_assign', 'full'),
    ('branch_manager', 'jobs.manage_recurring', 'full'),
    ('branch_manager', 'money.set_pay_later_limits', 'full'),
    ('branch_manager', 'earnings.settle_driver_payouts', 'full'),
    ('branch_manager', 'insights.view_reports', 'full'),
    ('branch_manager', 'insights.view_money_reports', 'full'),
    ('branch_manager', 'insights.reconciliation_upload', 'full'),
    ('receptionist', 'leads.work_own', 'full'),
    ('receptionist', 'jobs.manage_recurring', 'full'),
    ('cashier', 'earnings.settle_driver_payouts', 'full'),
    ('cashier', 'insights.view_money_reports', 'full'),
    ('cashier', 'insights.reconciliation_upload', 'full'),
    -- Phase 3 section 16a (DL-903). "Branch" cells are 'full' (branch scope applies to everyone
    -- without "See all branches"). Owner-only rows ("Manage loyalty settings", "Create and change
    -- vouchers", "View staff documents") are granted to no built-in role: the Owner has them and may
    -- give them to a custom role. "Apply vouchers" is not a key: each voucher lists who may apply it.
    ('branch_manager', 'loyalty.redeem_points', 'full'),
    ('branch_manager', 'customers.set_vip', 'full'),
    ('branch_manager', 'loyalty.sell_membership', 'full'),
    ('branch_manager', 'customers.manage_free_delivery', 'full'),
    ('branch_manager', 'loyalty.approve_compensation', 'full'),
    ('branch_manager', 'jobs.manage_complaints', 'full'),
    ('branch_manager', 'messaging.send_announcements', 'full'),
    ('receptionist', 'loyalty.redeem_points', 'full'),
    ('receptionist', 'loyalty.sell_membership', 'full'),
    ('receptionist', 'jobs.manage_complaints', 'full'),
    ('cashier', 'loyalty.redeem_points', 'full'),
    ('cashier', 'loyalty.sell_membership', 'full'),
    ('field_staff', 'loyalty.redeem_points', 'own')
$$;

insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select r.tenant_id, r.id, 'earnings.mark_settled', 'full'
from public.roles r
where r.is_built_in and r.base_key = 'branch_manager'
on conflict (role_id, permission_key) do nothing;

revoke execute on function app.default_role_grants() from public, anon, authenticated;
grant execute on function app.default_role_grants() to service_role;

-- 7. Save or create a role --------------------------------------------------------------------------
-- No role_id: a new role (step 2 of New role). Otherwise as before, plus the description.
create or replace function app.admin_save_role(p jsonb) returns jsonb
language plpgsql volatile security definer
set search_path = ''
as $$
declare
  v_tenant uuid := app.current_tenant_id();
  v_role   public.roles%rowtype;
  v_name   text := app.admin_text(p, 'name');
  v_desc   text := app.admin_text(p, 'description');
  v_perms  jsonb := coalesce(p -> 'permissions', '{}'::jsonb);
  v_is_new boolean := nullif(p ->> 'role_id', '') is null;
  v_key    text;
  v_scope  text;
begin
  if not app.is_owner() then
    perform app.admin_fail('not_allowed', 'Only the Owner manages roles.', '42501');
  end if;
  if not v_is_new then
    select * into v_role from public.roles where id = (p ->> 'role_id')::uuid and tenant_id = v_tenant for update;
    if not found then
      perform app.admin_fail('role_invalid', 'That role does not exist.');
    end if;
    if v_role.is_built_in then
      perform app.admin_fail('role_built_in', 'Built-in roles cannot be changed. Copy the role instead.', '42501');
    end if;
  end if;
  if v_name is null or char_length(v_name) not between 2 and 60 then
    perform app.admin_fail('name_invalid', 'Give a role name of 2 to 60 characters.');
  end if;
  if v_desc is not null and char_length(v_desc) > 300 then
    perform app.admin_fail('value_invalid', 'Keep the description to 300 characters.', '22023');
  end if;
  if exists (select 1 from public.roles r where r.tenant_id = v_tenant and lower(r.name) = lower(v_name)
             and (v_is_new or r.id <> v_role.id)) then
    perform app.admin_fail('name_taken', 'Another role has that name.');
  end if;
  if jsonb_typeof(v_perms) <> 'object' then
    perform app.admin_fail('value_invalid', 'Permissions are not valid.', '22023');
  end if;
  for v_key, v_scope in select key, value #>> '{}' from jsonb_each(v_perms) loop
    if not exists (select 1 from public.permission_keys pk where pk.key = v_key)
       or v_scope is null or not (v_scope = any (app.permission_scopes(v_key))) then
      perform app.admin_fail('permission_invalid', 'A permission is not valid.', '22023');
    end if;
  end loop;

  if v_is_new then
    insert into public.roles (tenant_id, name, description, is_driver, is_active)
    values (v_tenant, v_name, v_desc, coalesce((p ->> 'is_driver')::boolean, false), true)
    returning * into v_role;
  else
    if not coalesce((p ->> 'is_active')::boolean, true) and v_role.is_active
       and exists (select 1 from public.staff_profiles s where s.role_id = v_role.id and s.status <> 'disabled') then
      perform app.admin_fail('role_in_use', 'Staff still have this role. Give them another role first.');
    end if;
    -- updated_at moves on every save, so "New" badges clear once the Owner saves the role (6.3).
    update public.roles
    set name = v_name, description = v_desc, is_driver = coalesce((p ->> 'is_driver')::boolean, false),
        is_active = coalesce((p ->> 'is_active')::boolean, true), updated_at = now()
    where id = v_role.id;
  end if;

  -- Permission toggles: switched on (with scope) or off, never deleted.
  insert into public.role_permissions (tenant_id, role_id, permission_key, scope, is_granted)
  select v_tenant, v_role.id, e.key, e.value #>> '{}', true from jsonb_each(v_perms) e
  on conflict (role_id, permission_key) do update
    set scope = excluded.scope, is_granted = true
    where public.role_permissions.scope is distinct from excluded.scope
       or public.role_permissions.is_granted is distinct from true;
  update public.role_permissions set is_granted = false
  where role_id = v_role.id and is_granted and not (v_perms ? permission_key);
  return jsonb_build_object('role_id', v_role.id);
end;
$$;

revoke execute on function app.admin_save_role(jsonb) from public, anon, authenticated;
