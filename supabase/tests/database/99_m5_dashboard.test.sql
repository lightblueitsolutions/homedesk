-- M5: the dashboard for a period and the figures it lacked (docs/reports.md section 1, DL-5830 to DL-5834).
-- Covers: any period and chosen workspaces, against the period before it; sales of today, the week
-- and the month; open orders by stage, late, cancelled with reasons; cash held, overdue and with
-- outside drivers; Pay Later; leads; ratings; each the same as its report; who sees which figure;
-- location types never added up; two-company separation.
begin;
\ir _fixtures.psql
\ir _m5_month.psql
select no_plan();

create function pg_temp.rng(p_user uuid, p_from date, p_to date, p_branch uuid default null, p_ws uuid[] default null) returns jsonb
language sql as $$ select pg_temp.read_as(p_user, format('select public.dashboard_range(%L, %L, %L, %L)', p_from, p_to, p_branch, p_ws)) $$;
create function pg_temp.more(p_user uuid, p_from date, p_to date, p_branch uuid default null, p_ws uuid[] default null) returns jsonb
language sql as $$ select pg_temp.read_as(p_user, format('select public.dashboard_more(%L, %L, %L, %L)', p_from, p_to, p_branch, p_ws)) $$;
create function pg_temp.f(p_more jsonb, p_type int default 0) returns jsonb language sql as $$ select p_more -> 'groups' -> p_type $$;
create function pg_temp.grant_key(p_user uuid, p_key text, p_on boolean) returns void
language plpgsql as $$
declare v_role uuid := (select role_id from public.staff_profiles where id = p_user);
begin
  update public.role_permissions set is_granted = p_on where role_id = v_role and permission_key = p_key;
  if not found then
    insert into public.role_permissions (tenant_id, role_id, permission_key, is_granted, created_by)
    select tenant_id, v_role, p_key, p_on, 'd1c00000-0000-4000-8000-000000000001' from public.staff_profiles where id = p_user;
  end if;
end;
$$;
\set f1 ':today - 20'
\set f2 ':today - 1'

-- ======================================================================== a period
create temp table r as select pg_temp.rng(:a_owner, :today - 20, :today - 1, :a_branch_parent) as v;
select is((v -> 'groups' -> 0 -> 'totals' ->> 'sales')::numeric, 1850.50, 'recorded sales of a period') from r;
select is((v -> 'groups' -> 0 -> 'totals' ->> 'orders')::int, 5, 'orders entered in it') from r;
select is((v -> 'groups' -> 0 -> 'totals' ->> 'cancelled')::int, 1, 'and cancelled') from r;
select is(v ->> 'from' || ' ' || (v ->> 'to') || ' ' || (v ->> 'previous_from') || ' ' || (v ->> 'previous_day'),
  concat_ws(' ', :today - 20, :today - 1, :today - 40, :today - 21), 'compared with the same number of days before it') from r;
select is(v -> 'services', null, 'the list of orders is for one day only') from r;
select is((pg_temp.rng(:a_owner, :today - 20, :today - 1, :a_branch_parent, array[:ws_ls]::uuid[]) -> 'groups' -> 0 -> 'totals' ->> 'sales')::numeric, 250.50, 'one workspace');
select is(pg_temp.rng(:a_owner, :today - 9, :today - 9, :a_branch_parent) - 'server_time', pg_temp.read_as(:a_owner, format('select public.dashboard_day(%L, %L)', :today - 9, :a_branch_parent)) - 'server_time', 'one day gives the day''s dashboard');
select is((pg_temp.rng(:a_owner, :today - 8, :today - 9, :a_branch_parent)), null, 'a period that ends before it starts gives nothing');
select is((pg_temp.rng(:a_owner, :today, :today + 5, :a_branch_parent)) ->> 'to', (:today)::text, 'no future days');

-- ======================================================================== the missing figures
create temp table m as select pg_temp.more(:a_owner, :today - 20, :today - 1, :a_branch_parent) as v;
select is((pg_temp.f(v) -> 'sales' ->> 'today')::numeric,
  (pg_temp.rng(:a_owner, :today, :today, :a_branch_parent) -> 'groups' -> 0 -> 'totals' ->> 'sales')::numeric, 'sales today') from m;
select is((pg_temp.f(v) -> 'sales' ->> 'month')::numeric,
  (pg_temp.rng(:a_owner, date_trunc('month', :today)::date, :today, :a_branch_parent) -> 'groups' -> 0 -> 'totals' ->> 'sales')::numeric, 'sales this month') from m;
select is((pg_temp.f(v) -> 'sales' ->> 'week')::numeric,
  (pg_temp.rng(:a_owner, date_trunc('week', :today)::date, :today, :a_branch_parent) -> 'groups' -> 0 -> 'totals' ->> 'sales')::numeric, 'sales this week, from Monday') from m;
select is((select sum((s ->> 'orders')::int) from m, jsonb_array_elements(pg_temp.f(v) -> 'stages') s),
  (select count(*) from app.fig_orders o where o.tenant_id = :tenant_a and o.branch_id = :a_branch_parent and o.is_open), 'open orders by stage: every open order once');
select is(pg_temp.f(v) ->> 'late', pg_temp.run(:a_owner, 'jobs_late', jsonb_build_object('branch_id', :a_branch_parent)) ->> 'count', 'late orders, as in the report') from m;
select is(pg_temp.f(v) -> 'cancelled', '[{"reason": "customer_cancelled", "orders": 1}]'::jsonb, 'cancelled orders with the reason') from m;
select is((pg_temp.f(v) -> 'cash' ->> 'held')::numeric, pg_temp.total(pg_temp.run(:a_owner, 'cash_handover', jsonb_build_object('branch_id', :a_branch_parent)), 'held'), 'cash held, as in the report') from m;
select is((pg_temp.f(v) -> 'cash' ->> 'overdue')::numeric, pg_temp.total(pg_temp.run(:a_owner, 'cash_handover', jsonb_build_object('branch_id', :a_branch_parent)), 'overdue'), 'and overdue') from m;
select is((pg_temp.f(v) -> 'cash' ->> 'drivers')::numeric, pg_temp.total(pg_temp.run(:a_owner, 'driver_cash', jsonb_build_object('branch_id', :a_branch_parent)), 'held'), 'and with outside drivers') from m;
select cmp_ok((pg_temp.f(v) -> 'cash' ->> 'held')::numeric, '>', 0::numeric, 'which is not nothing') from m;
select is((v -> 'pay_later' ->> 'owed')::numeric, pg_temp.total(pg_temp.run(:a_owner, 'pay_later', '{}'), 'balance'), 'Pay Later owed, as in the report') from m;
select is(pg_temp.f(v) -> 'leads', '{"entered": 3, "converted": 2, "became": 1, "rate": 33.3}'::jsonb, 'leads: entered, turned into orders in the period, and of those entered how many') from m;
select is((pg_temp.f(v) -> 'ratings' ->> 'count')::int, (select count(*)::int from public.ratings r where r.tenant_id = :tenant_a and r.branch_id = :a_branch_parent and r.created_at >= pg_temp.noon(20) - interval '12 hours' and r.created_at < pg_temp.noon(1) + interval '12 hours'), 'ratings') from m;
select is(pg_temp.f(pg_temp.more(:a_owner, :today - 20, :today - 1, :a_branch_parent, array[:ws_ls]::uuid[])) ->> 'late', '0', 'a chosen workspace limits these too');

-- Ratings: the average, how many, and how many are low.
with l as (
  insert into public.rating_links (tenant_id, job_id, branch_id, token_hash, expires_at, used_at)
  select :tenant_a, pg_temp.job(j), :a_branch_parent, extensions.digest('m5-' || j, 'sha256'), now() + interval '7 days', now()
  from unnest(array['PD-950001', 'PD-950002']) j returning id, job_id)
insert into public.ratings (tenant_id, branch_id, job_id, rating_link_id, workspace_type, product_stars, driver_stars, created_at)
select :tenant_a, :a_branch_parent, l.job_id, l.id, 'product_delivery', x.s, x.s, pg_temp.noon(6)
from l join (values ('PD-950001', 5), ('PD-950002', 2)) x(j, s) on pg_temp.job(x.j) = l.job_id;
select is(pg_temp.f(pg_temp.more(:a_owner, :today - 6, :today - 6, :a_branch_parent)) -> 'ratings', '{"count": 2, "average": 3.50, "low": 1}'::jsonb, 'average, count and low ratings');

-- ======================================================================== who sees what
create temp table mm as select pg_temp.more(:a_manager, :today - 20, :today - 1, :a_branch_parent) as v;
select ok(v is not null, 'the manager of a location sees its figures') from mm;
select pg_temp.grant_key(:a_manager, 'money.view_all_cash', false);
select is(pg_temp.f(pg_temp.more(:a_manager, :today - 20, :today - 1, :a_branch_parent)) -> 'cash', null, 'cash needs "See all cash"');
update public.tenant_settings set rating_visibility = 'by_named_users' where tenant_id = :tenant_a;
delete from public.rating_viewers where tenant_id = :tenant_a and staff_id = :a_manager;
select is(pg_temp.f(pg_temp.more(:a_manager, :today - 20, :today - 1, :a_branch_parent)) -> 'ratings', null, 'ratings need the right to see ratings');
select is(pg_temp.more(:a_reception, :today - 20, :today - 1, :a_branch_parent), null, 'nobody without the dashboard gets any of it');
select is(pg_temp.more(:a_owner, :today - 20, :today - 1, :b_branch), null, 'another company''s location gives nothing');
select is(pg_temp.rng(:a_owner, :today - 20, :today - 1, :b_branch), null, 'nor its period');
select ok(not pg_temp.more(:a_owner, :today - 20, :today - 1)::text like '%8888%', 'and their sales are in no figure');

-- Two types of location side by side, never added up.
update public.branches set type_label = 'Warehouse' where id = :a_branch_child;
create temp table t2 as select pg_temp.more(:a_owner, :today - 20, :today - 1) as v;
select is((select string_agg(g ->> 'type_label', ' ' order by n) from t2, jsonb_array_elements(v -> 'groups') with ordinality x(g, n)),
  (select string_agg(distinct type_label, ' ' order by type_label) from public.branches where tenant_id = :tenant_a and is_active), 'one block for each type of location');

select * from finish();
rollback;
