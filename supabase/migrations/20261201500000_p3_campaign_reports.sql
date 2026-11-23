-- Phase 3 step 8: Points issued, redeemed and expiring (report 17), Voucher and offer usage
-- (report 18) and Campaign results (report 28). Read only; no Tier C card (no money write and no
-- new permission key). Decisions DL-1490 to DL-1499.
--
-- What it adds:
--   1. Four indexes so the three reports stay fast at 20,000 jobs and a long history.
--   2. app.report_scope: the branches the signed-in person may see in a report, or null when they
--      may not view reports at all ("View reports", the key Phase 2 section 12 already defines).
--   3. Three reads: public.report_points, public.report_vouchers, public.report_campaigns. Each
--      runs as definer (a reports person has no right to read the loyalty tables row by row), and
--      hands out counts and totals only: no customer name, mobile or address (DL-1491).
--   4. One server-only door, public.report_export_log, that checks "Export data" and writes the
--      activity log entry every download needs (Phase 2 section 11.8); the server builds the file.
--
-- Nothing here writes a points, voucher, referral or money row. A source table that is empty (the
-- step that fills it is not built yet, or the company does not use it) gives has_data = false and
-- empty lists: the screens show an empty state, never a made-up number (DL-1492).

-- ---------------------------------------------------------------------------
-- 1. Indexes
-- ---------------------------------------------------------------------------

-- Points by branch and business day (issued, redeemed, expired, balance).
create index if not exists point_entries_report_idx on public.point_entries (tenant_id, branch_id, business_date);
-- Batches that still expire (the expiring-soon windows), whichever customer holds them.
create index if not exists point_entries_expiring_idx on public.point_entries (tenant_id, expires_on)
  where batch_id is null and expires_on is not null;
-- Voucher uses by moment (usage in a period).
create index if not exists voucher_uses_report_idx on public.voucher_uses (tenant_id, created_at);
-- Lead campaigns and referrals by moment.
create index if not exists leads_campaign_report_idx on public.leads (tenant_id, created_at) where campaign_name is not null;
create index if not exists referrals_report_idx on public.referrals (tenant_id, created_at);

-- ---------------------------------------------------------------------------
-- 2. Who may see what
-- ---------------------------------------------------------------------------

-- The branches the signed-in person may see in the reports (DL-1490): everyone with "View reports"
-- (the Owner always) sees the branches they can see; a branch asked for that they cannot see gives
-- an empty list, and a person without the key gets null. Closed branches stay in: reports keep
-- history (Phase 2 section 11.1).
create or replace function app.report_scope(p_branch_id uuid default null) returns uuid[]
language sql stable security definer
set search_path = ''
as $$
  select case
    when app.current_tenant_id() is null then null
    when not (app.is_owner() or app.has_permission('insights.view_reports')) then null
    when p_branch_id is null then app.visible_branch_ids()
    when p_branch_id = any (app.visible_branch_ids()) then array[p_branch_id]
    else '{}'::uuid[]
  end
$$;

comment on function app.report_scope(uuid) is
  'Branches the signed-in person may see in a report (DL-1490); null when they may not view reports.';

revoke execute on function app.report_scope(uuid) from public, anon;
grant execute on function app.report_scope(uuid) to authenticated, service_role;

-- The branches a person may pick in the filter, with their names.
create or replace function app.report_branch_list(p_tenant_id uuid, p_scope uuid[]) returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'type_label', b.type_label) order by b.name, b.id), '[]'::jsonb)
  from public.branches b
  where b.tenant_id = p_tenant_id and b.id = any (p_scope)
$$;

revoke execute on function app.report_branch_list(uuid, uuid[]) from public, anon, authenticated;
grant execute on function app.report_branch_list(uuid, uuid[]) to service_role;

-- ---------------------------------------------------------------------------
-- Voucher uses of a set of branches in a period: one row per use, with whether it was released and
-- the recorded sales of its job (invoice rows, corrections included: the Today board's rule).
-- Trusted helper: callers pass only branches the person may see.
-- ---------------------------------------------------------------------------

drop function if exists app.report_voucher_uses(uuid, uuid[], timestamptz, timestamptz);
create function app.report_voucher_uses(p_tenant_id uuid, p_scope uuid[], p_start timestamptz, p_end timestamptz)
returns table (voucher_id uuid, branch_id uuid, customer_id uuid, job_id uuid, discount numeric, is_released boolean, job_sales numeric, code_id uuid)
language sql stable security definer
set search_path = ''
as $$
  select u.voucher_id, u.branch_id, u.customer_id, u.job_id, u.discount_amount,
         exists (select 1 from public.voucher_uses r where r.tenant_id = u.tenant_id and r.releases_use_id = u.id),
         coalesce((select sum(i.amount) from public.invoice_rows i where i.tenant_id = u.tenant_id and i.job_id = u.job_id
                   and i.branch_id = any (p_scope)), 0),
         u.voucher_code_id
  from public.voucher_uses u
  where u.tenant_id = p_tenant_id and u.branch_id = any (p_scope) and u.entry_kind = 'use'
    and u.created_at >= p_start and u.created_at < p_end
$$;

revoke execute on function app.report_voucher_uses(uuid, uuid[], timestamptz, timestamptz) from public, anon, authenticated;
grant execute on function app.report_voucher_uses(uuid, uuid[], timestamptz, timestamptz) to service_role;

-- ---------------------------------------------------------------------------
-- 3a. Report 17: points issued, redeemed and expiring
-- ---------------------------------------------------------------------------

-- Issued = earned at Completed, advance turned into points, referral and compensation rewards and
-- plus corrections. Redeemed, expired, given back (reversed) and minus corrections take points away.
-- Balance = every entry up to the end day. Expiring = what is left of each batch that expires in
-- the next 30, 60 and 90 days (as of today, whatever period is chosen). Per branch, per month and
-- as a company total. Points are counted as numbers; 1 point = 1 unit of the company's currency
-- (assumption 03-2).
create or replace function public.report_points(p_from date default null, p_to date default null, p_branch_id uuid default null)
returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_scope   uuid[] := app.report_scope(p_branch_id);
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
    'branches', app.report_branch_list(v_tenant, app.report_scope(null)),
    'can_export', app.is_owner() or app.has_permission('insights.export_data'),
    'can_compare', app.can_compare_branches(),
    'has_data', v_has, 'totals', v_totals, 'rows', case when app.can_compare_branches() then v_rows else '[]'::jsonb end, 'months', v_months, 'expiring', v_expiry,
    'server_time', now());
end;
$$;

comment on function public.report_points(date, date, uuid) is
  'Report 17 (DL-1490 to DL-1492): points issued, redeemed, expired and expiring, by branch and month. Figures only.';

revoke execute on function public.report_points(date, date, uuid) from public, anon;
grant execute on function public.report_points(date, date, uuid) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3b. Report 18: voucher and offer usage
-- ---------------------------------------------------------------------------

-- One row per voucher, coupon or flash sale that was used in the period or is still running:
-- uses, uses released (the job was cancelled), net uses, the discount given in the billing software
-- (kept for limits and reports, assumption 03-5), customers, the recorded sales of the jobs that
-- used it, and the discount so far against its budget. Coupons add how many codes were made and used.
create or replace function public.report_vouchers(p_from date default null, p_to date default null, p_branch_id uuid default null)
returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_scope   uuid[] := app.report_scope(p_branch_id);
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
    'branches', app.report_branch_list(v_tenant, app.report_scope(null)),
    'can_export', app.is_owner() or app.has_permission('insights.export_data'),
    'can_compare', app.can_compare_branches(),
    'has_data', v_has, 'totals', v_totals, 'rows', v_rows, 'truncated', v_more,
    'by_branch', case when app.can_compare_branches() then v_by_br else '[]'::jsonb end,
    'server_time', now());
end;
$$;

comment on function public.report_vouchers(date, date, uuid) is
  'Report 18 (DL-1490 to DL-1493): voucher, coupon and flash sale usage, discount, customers and sales. Figures only.';

revoke execute on function public.report_vouchers(date, date, uuid) from public, anon;
grant execute on function public.report_vouchers(date, date, uuid) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3c. Report 28: campaign results
-- ---------------------------------------------------------------------------

-- The documents give only the name, so a "campaign" is defined here (DL-1494) as one of three
-- things a company does to win or keep customers, each shown on its own:
--   offers          every voucher, coupon or flash sale: net uses, customers, the recorded sales of the
--                   jobs that used it, the discount given and the discount as a share of the sales
--                   before discount;
--   lead campaigns  leads grouped by campaign name (imports default the name to the file name):
--                   leads, converted, open, closed, the conversion rate and the recorded sales of the
--                   jobs the converted leads became;
--   referrals       customers brought by other customers or promoters: waiting, rewarded, cancelled,
--                   the recorded sales of their first jobs and the reward points given.
create or replace function public.report_campaigns(p_from date default null, p_to date default null, p_branch_id uuid default null)
returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  v_tenant  uuid := app.current_tenant_id();
  v_scope   uuid[] := app.report_scope(p_branch_id);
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
    'branches', app.report_branch_list(v_tenant, app.report_scope(null)),
    'can_export', app.is_owner() or app.has_permission('insights.export_data'),
    'can_compare', app.can_compare_branches(),
    'offers', jsonb_build_object('has_data', v_has_v, 'rows', v_offers, 'totals', v_offer_t),
    'lead_campaigns', jsonb_build_object('has_data', v_has_l, 'rows', v_leads, 'totals', v_lead_t),
    'referrals', jsonb_build_object('has_data', v_has_r) || v_refs,
    'server_time', now());
end;
$$;

comment on function public.report_campaigns(date, date, uuid) is
  'Report 28 (DL-1490 to DL-1494): campaign results: offers, lead campaigns and referrals. Figures only.';

revoke execute on function public.report_campaigns(date, date, uuid) from public, anon;
grant execute on function public.report_campaigns(date, date, uuid) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 4. Downloads: the check and the activity log entry
-- ---------------------------------------------------------------------------

-- Server only. Every download needs "Export data" and writes one activity log entry (Phase 2
-- section 11.8) BEFORE the server builds the file; a person who may not view the report is refused.
-- Phase 2 step 11 builds the full exporter (PDF, Excel, background files); until then the server
-- builds a CSV file straight from the report read (DL-1495).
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
  if v_tenant is null or app.report_scope(null) is null
     or not (app.is_owner() or app.has_permission('insights.export_data')) then
    perform app.admin_fail('not_allowed', 'You may not download reports.', '42501');
  end if;
  if p_report_key not in ('points', 'vouchers', 'campaigns') then
    perform app.admin_fail('value_invalid', 'Unknown report.', '22023');
  end if;
  v_branch := nullif(v_f ->> 'branch_id', '')::uuid;
  if v_branch is not null and not (v_branch = any (app.report_scope(null))) then
    perform app.admin_fail('not_allowed', 'You may not download this location.', '42501');
  end if;
  perform app.log_activity(v_tenant, 'insights.report.exported', 'report', null, v_branch, null,
                           jsonb_build_object('report', p_report_key, 'format', 'csv', 'from', v_f ->> 'from',
                                              'to', v_f ->> 'to', 'branch_id', v_f ->> 'branch_id'));
  return jsonb_build_object('ok', true);
end;
$$;

comment on function public.report_export_log(uuid, inet, text, jsonb) is
  'Server only: checks "Export data" for a report download and writes its activity log entry (DL-1495).';

revoke execute on function public.report_export_log(uuid, inet, text, jsonb) from public, anon, authenticated;
grant execute on function public.report_export_log(uuid, inet, text, jsonb) to service_role;
