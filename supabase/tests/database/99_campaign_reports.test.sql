-- Phase 3 step 8: points issued, redeemed and expiring (report 17), voucher and offer usage
-- (report 18) and campaign results (report 28). Decisions DL-1490 to DL-1499.
-- Covers: who may open the reports (the "View reports" key, branches only as far as the person sees
-- them), the figures against the rows written directly (issued, redeemed, expired, given back,
-- balance, expiring windows; uses, releases, discount, customers and sales counted once per job;
-- lead campaigns and referrals), the date filter, the empty states, no customer details in any
-- answer, the download check and its activity log entry, and two-company separation.
-- Speed at 20,000 jobs is in 99_campaign_reports_speed.
begin;
\ir _fixtures.psql
-- Locations of different types are never added up (99_m5_review.test.sql). The sums over locations
-- below are over locations of one type.
update public.branches b set type_label = (select min(x.type_label) from public.branches x where x.tenant_id = b.tenant_id)
where b.tenant_id in (:tenant_a, :tenant_b);

select no_plan();

\set a_c1 '''d1d00000-0000-4000-8000-000000000001'''
\set a_c2 '''d1d00000-0000-4000-8000-000000000002'''
\set a_c3 '''d1d00000-0000-4000-8000-000000000003'''
\set today 'app.tenant_today(''d1000000-0000-4000-8000-000000000000'')'
\set a_viewer '''d1c00000-0000-4000-8000-0000000000b1'''
\set a_viewer_br '''d1c00000-0000-4000-8000-0000000000b2'''
\set a_exporter '''d1c00000-0000-4000-8000-0000000000b3'''

create function pg_temp.read_as(p_user uuid, p_sql text) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute p_sql into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

create function pg_temp.pts(p_user uuid, p_from date default null, p_to date default null, p_branch uuid default null) returns jsonb
language sql as $$ select pg_temp.read_as(p_user, format('select public.report_points(%L, %L, %L, null)', p_from, p_to, p_branch)) $$;
create function pg_temp.vch(p_user uuid, p_from date default null, p_to date default null, p_branch uuid default null) returns jsonb
language sql as $$ select pg_temp.read_as(p_user, format('select public.report_vouchers(%L, %L, %L, null)', p_from, p_to, p_branch)) $$;
create function pg_temp.cmp(p_user uuid, p_from date default null, p_to date default null, p_branch uuid default null) returns jsonb
language sql as $$ select pg_temp.read_as(p_user, format('select public.report_campaigns(%L, %L, %L, null)', p_from, p_to, p_branch)) $$;

-- The download door as the server calls it: 'ok', or the rule key (HINT), else the error code.
create function pg_temp.door(p_user uuid, p_key text, p_filters jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  perform public.report_export_log(v_session, '198.51.100.80'::inet, p_key, p_filters);
  perform set_config('role', 'none', true);
  return 'ok';
exception when others then
  perform set_config('role', 'none', true);
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_]+$' then v_hint else v_state end;
end;
$$;

create function pg_temp.job_sales(p_job text) returns numeric
language sql as $$
  select coalesce(sum(i.amount), 0) from public.invoice_rows i join public.jobs j on j.id = i.job_id and j.tenant_id = i.tenant_id
  where j.job_number = p_job and j.tenant_id = 'd1000000-0000-4000-8000-000000000000'
    -- Sales are the bills of completed orders, as in every report (docs/reports.md).
    and j.completed_at is not null and j.cancelled_at is null $$;

-- LS-000001 is completed, so that these reports have sales to count; the two others are still open.
set local session_replication_role = replica;
update public.jobs set completed_at = now() where job_number = 'LS-000001' and tenant_id = :tenant_a;
set local session_replication_role = origin;

-- The branch the fixture job sits in, and the other branch of the company.
create temp table fx as
select (select branch_id from public.jobs where job_number = 'LS-000001') as b0,
       (select id from public.branches where tenant_id = :tenant_a
          and id <> (select branch_id from public.jobs where job_number = 'LS-000001')) as b1,
       (select id from public.jobs where job_number = 'LS-000001') as j_ls,
       (select id from public.jobs where job_number = 'PD-000001') as j_pd,
       (select id from public.jobs where job_number = 'PD-900001') as j_pl,
       (select id from public.jobs where job_number = 'PD-900002') as j_pl2,
       (select id from public.payments where tenant_id = :tenant_a limit 1) as pay;

-- ======================================================================== the rows
-- One spare job (a copy of LS-000001) so every earn batch has its own job and every job its own voucher: main allows one of each per job.
create temp table spare_job on commit drop as select * from public.jobs where job_number = 'LS-000001';
update spare_job set id = gen_random_uuid(), job_number = 'PD-900003';
insert into public.jobs select * from spare_job;

-- Points, tenant A, branch b0 (the fixture already holds one 25-point batch earned today):
--   batch B1 100 earned 5 days ago, expires in 20 days; 30 used and 10 expired from it
--   batch B2  40 earned 3 days ago, expires in 45 days; 5 given back and 2 taken by a correction
--   advance 15 (never expires)
--   batch B3  50 earned 60 days ago (outside the default 30 days), expires in 85 days
insert into public.point_entries (id, tenant_id, branch_id, customer_id, entry_kind, points, expires_on, job_id, payment_id,
                                  batch_id, reason, business_date, request_key, created_by)
select v.id, :tenant_a, fx.b0, :a_c1, v.kind, v.points, v.expires_on, case v.id when 'd1900000-0000-4000-8000-000000000001'::uuid then fx.j_pd
                 when 'd1900000-0000-4000-8000-000000000002'::uuid then fx.j_pl2
                 when 'd1900000-0000-4000-8000-000000000004'::uuid then (select id from spare_job) end,
       case when v.kind = 'redeem' then fx.pay end, v.batch_id,
       case when v.kind like 'correction%' then 'test' end, v.day, gen_random_uuid(), :a_owner
from fx, (values
  ('d1900000-0000-4000-8000-000000000001'::uuid, 'earn', 100::numeric, (:today + 20), null::uuid, (:today - 5)),
  ('d1900000-0000-4000-8000-000000000002', 'earn', 40, (:today + 45), null, (:today - 3)),
  ('d1900000-0000-4000-8000-000000000003', 'advance', 15, null, null, (:today - 2)),
  ('d1900000-0000-4000-8000-000000000004', 'earn', 50, (:today + 85), null, (:today - 60))
) as v(id, kind, points, expires_on, batch_id, day);
insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, job_id, payment_id, batch_id, reason,
                                  business_date, request_key, created_by)
select :tenant_a, fx.b0, :a_c1, v.kind, v.points, case when v.kind = 'reverse' then fx.j_ls end,
       case when v.kind = 'redeem' then fx.pay end, v.batch_id, case when v.kind like 'correction%' then 'test' end,
       (:today - 1), gen_random_uuid(), :a_owner
from fx, (values
  ('redeem', 30::numeric, 'd1900000-0000-4000-8000-000000000001'::uuid),
  ('expire', 10, 'd1900000-0000-4000-8000-000000000001'),
  ('reverse', 5, 'd1900000-0000-4000-8000-000000000002'),
  ('correction_minus', 2, 'd1900000-0000-4000-8000-000000000002')
) as v(kind, points, batch_id);
-- One entry in the other branch, so the branch filter has something to leave out.
insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, expires_on, job_id, business_date, request_key, created_by)
select :tenant_a, fx.b1, :a_c3, 'earn', 7, (:today + 300), fx.j_pl, (:today - 1), gen_random_uuid(), :a_owner from fx;

-- Vouchers: the fixture coupon (one use of 50 on LS-000001), a 10 percent offer used on three jobs
-- (one released), an idle offer, and one old use of the coupon (60 days ago).
insert into public.vouchers (id, tenant_id, name, kind, value_amount, workspace_ids, branch_ids, how_applied, valid_from, valid_to,
                             apply_role_ids, budget_amount, created_by)
select 'd1a90000-0000-4000-8000-000000000001', :tenant_a, v.name, v.kind, v.val,
       array(select id from public.workspaces where tenant_id = :tenant_a), array[fx.b0, fx.b1], 'staff_picks',
       now() - interval '90 days', now() + interval '60 days', array[(select role_id from public.staff_profiles where id = :a_owner)],
       v.budget, :a_owner
from fx, (values ('Spring 10 percent', 'percent_off', 10::numeric, 5000::numeric)) as v(name, kind, val, budget);
insert into public.vouchers (id, tenant_id, name, kind, value_amount, workspace_ids, branch_ids, how_applied, valid_from, valid_to,
                             apply_role_ids, created_by)
select 'd1a90000-0000-4000-8000-000000000002', :tenant_a, 'Idle offer', 'flat_off', 25,
       array(select id from public.workspaces where tenant_id = :tenant_a), array[fx.b0], 'staff_picks',
       now() - interval '1 day', now() + interval '10 days', array[(select role_id from public.staff_profiles where id = :a_owner)], :a_owner
from fx;
select set_config('app.voucher_writer', 'on', true);
insert into public.voucher_uses (id, tenant_id, branch_id, voucher_id, job_id, customer_id, entry_kind, discount_amount, request_key, created_by)
select v.id, :tenant_a, fx.b0, 'd1a90000-0000-4000-8000-000000000001', v.job, v.cust, 'use', v.disc, gen_random_uuid(), :a_owner
from fx, (values
  ('d1b90000-0000-4000-8000-000000000001'::uuid, (select id from spare_job), :a_c1::uuid, 20::numeric),
  ('d1b90000-0000-4000-8000-000000000002', (select j_pd from fx), :a_c2::uuid, 30),
  ('d1b90000-0000-4000-8000-000000000003', (select j_pl from fx), :a_c3::uuid, 40)
) as v(id, job, cust, disc);
-- The third use is released (its job was cancelled).
insert into public.voucher_uses (tenant_id, branch_id, voucher_id, job_id, customer_id, entry_kind, discount_amount, releases_use_id,
                                 reason, request_key, created_by)
select :tenant_a, fx.b0, 'd1a90000-0000-4000-8000-000000000001', fx.j_pl, :a_c3, 'release', 40, 'd1b90000-0000-4000-8000-000000000003',
       'Job cancelled', gen_random_uuid(), :a_owner from fx;
-- An old use of the fixture coupon, 60 days ago.
insert into public.voucher_uses (tenant_id, branch_id, voucher_id, job_id, customer_id, entry_kind, discount_amount, request_key, created_by, created_at)
select :tenant_a, fx.b0, (select id from public.vouchers where tenant_id = :tenant_a and name = 'Fixture coupon'), fx.j_pl2, :a_c1,
       'use', 60, gen_random_uuid(), :a_owner, now() - interval '60 days' from fx;

-- Lead campaigns (the fixture adds one lead of its own, "Fixture campaign", in each company): Diwali (4 leads: 2 converted into the two jobs, 1 closed, 1 open), Summer (1 open), and one
-- lead with no campaign.
insert into public.leads (tenant_id, branch_id, owner_staff_id, mobile, name, source, campaign_name, status, closed_reason,
                          converted_job_id, converted_at, created_by)
select :tenant_a, fx.b0, :a_owner, v.mobile, 'Lead ' || v.mobile, 'campaign', v.camp, v.status,
       case when v.status = 'closed_not_interested' then 'Not interested' end,
       case v.status when 'converted' then v.job end, case v.status when 'converted' then now() end, :a_owner
from fx, (values
  ('9700010001', 'Diwali', 'converted', (select j_ls from fx)),
  ('9700010002', 'Diwali', 'converted', (select j_pd from fx)),
  ('9700010003', 'Diwali', 'closed_not_interested', null::uuid),
  ('9700010004', 'Diwali', 'new', null),
  ('9700010005', 'Summer', 'new', null)
) as v(mobile, camp, status, job);
insert into public.leads (tenant_id, branch_id, owner_staff_id, mobile, name, source, status, created_by)
select :tenant_a, fx.b0, :a_owner, '9700010009', 'No campaign', 'other', 'new', :a_owner from fx;

-- Referrals: the fixture one (waiting, customer 2 referred customer 1, first job LS-000001) and a
-- promoter one (rewarded, customer 3, first job PD-000001).
insert into public.referrals (tenant_id, branch_id, new_customer_id, promoter_id, first_job_id, status, rewarded_at,
                              rewarded_job_id, created_by)
select :tenant_a, fx.b0, :a_c3, (select id from public.promoters where tenant_id = :tenant_a), fx.j_pd, 'rewarded', now(),
       fx.j_pd, :a_owner from fx;
insert into public.point_entries (tenant_id, branch_id, customer_id, entry_kind, points, expires_on, business_date, request_key, created_by)
select :tenant_a, fx.b0, :a_c2, 'referral', 100, (:today + 365), (:today - 1), gen_random_uuid(), :a_owner from fx;

-- People: a view-only reports person over all locations, one at the centre only, and one who may export.
insert into public.roles (id, tenant_id, name) values
  ('d1e00000-0000-4000-8000-0000000000b1', :tenant_a, 'Report viewer'),
  ('d1e00000-0000-4000-8000-0000000000b2', :tenant_a, 'Report exporter'),
  ('d1e00000-0000-4000-8000-0000000000b3', :tenant_a, 'Centre report viewer');
insert into public.role_permissions (tenant_id, role_id, permission_key, scope) values
  (:tenant_a, 'd1e00000-0000-4000-8000-0000000000b1', 'insights.view_reports', 'full'),
  (:tenant_a, 'd1e00000-0000-4000-8000-0000000000b1', 'access.all_branches', 'full'),
  (:tenant_a, 'd1e00000-0000-4000-8000-0000000000b3', 'insights.view_reports', 'full'),
  (:tenant_a, 'd1e00000-0000-4000-8000-0000000000b2', 'insights.view_reports', 'full'),
  (:tenant_a, 'd1e00000-0000-4000-8000-0000000000b2', 'insights.export_data', 'full');
insert into public.staff_profiles (id, tenant_id, full_name, username, mobile, role_id) values
  (:a_viewer, :tenant_a, 'Report Viewer', 'demo.repviewer', '9000000081', 'd1e00000-0000-4000-8000-0000000000b1'),
  (:a_viewer_br, :tenant_a, 'Centre Report Viewer', 'demo.repviewer2', '9000000082', 'd1e00000-0000-4000-8000-0000000000b3'),
  (:a_exporter, :tenant_a, 'Report Exporter', 'demo.repexporter', '9000000083', 'd1e00000-0000-4000-8000-0000000000b2');
insert into public.staff_branches (tenant_id, staff_id, branch_id) select :tenant_a, :a_viewer_br, fx.b1 from fx;
insert into public.staff_branches (tenant_id, staff_id, branch_id) select :tenant_a, :a_exporter, fx.b0 from fx;
insert into auth.users (id, email) values (:a_viewer, 'repviewer@test.invalid'), (:a_viewer_br, 'repviewer2@test.invalid'),
                                            (:a_exporter, 'repexporter@test.invalid');
update public.staff_profiles set user_id = id where id in (:a_viewer, :a_viewer_br, :a_exporter);

analyze public.point_entries;
analyze public.voucher_uses;

-- ======================================================================== who may open them
select ok(not has_function_privilege('anon', 'public.report_points(date, date, uuid, text)', 'execute'), 'the points report is closed to signed-out visitors');
select ok(not has_function_privilege('anon', 'public.report_vouchers(date, date, uuid, text)', 'execute'), 'and the voucher report');
select ok(not has_function_privilege('anon', 'public.report_campaigns(date, date, uuid, text)', 'execute'), 'and the campaign report');
select ok(has_function_privilege('authenticated', 'public.report_points(date, date, uuid, text)', 'execute'), 'signed-in people can ask (the database then decides)');
select ok(not has_function_privilege('authenticated', 'public.report_export_log(uuid, inet, text, jsonb)', 'execute'),
  'signed-in people cannot call the download door themselves');
select ok(has_function_privilege('service_role', 'public.report_export_log(uuid, inet, text, jsonb)', 'execute'), 'the server can');
select ok(not has_function_privilege('authenticated', 'app.report_voucher_uses(uuid, uuid[], timestamptz, timestamptz)', 'execute'),
  'the helper that reads voucher uses is not callable by users');

select isnt(pg_temp.pts(:a_owner), null, 'the Owner opens the points report');
select isnt(pg_temp.pts(:a_manager), null, 'a branch manager opens it (View reports is in the role by default)');
select is(pg_temp.pts(:a_reception), null, 'a receptionist gets nothing');
select is(pg_temp.pts(:a_field1), null, 'a field person gets nothing');
select is(pg_temp.vch(:a_reception), null, 'the voucher report is closed to a receptionist');
select is(pg_temp.cmp(:a_reception), null, 'and the campaign report');
select isnt(pg_temp.vch(:a_viewer), null, 'a person with only View reports opens the voucher report');
select isnt(pg_temp.cmp(:a_viewer), null, 'and the campaign report');

-- ======================================================================== report 17
create temp table p as select pg_temp.pts(:a_owner) as d;
select is((select (d -> 'totals' ->> 'earned')::numeric from p), 25 + 100 + 40 + 7::numeric, 'earned points in the 30 days (the 60-day-old batch is left out)');
select is((select (d -> 'totals' ->> 'advance')::numeric from p), 15::numeric, 'advance points');
select is((select (d -> 'totals' ->> 'referral')::numeric from p), 100::numeric, 'referral reward points');
select is((select (d -> 'totals' ->> 'issued')::numeric from p), 25 + 100 + 40 + 7 + 15 + 100::numeric, 'issued = every kind that adds points');
select is((select (d -> 'totals' ->> 'redeemed')::numeric from p), 30::numeric, 'redeemed');
select is((select (d -> 'totals' ->> 'expired')::numeric from p), 10::numeric, 'expired');
select is((select (d -> 'totals' ->> 'reversed')::numeric from p), 5::numeric, 'given back by a cancelled job');
select is((select (d -> 'totals' ->> 'taken_back')::numeric from p), 2::numeric, 'taken by a minus correction');
select is((select (d -> 'totals' ->> 'balance')::numeric from p),
          (select sum(signed_points) from public.point_entries where tenant_id = :tenant_a), 'balance = every entry to the end day, the 60-day-old batch included');
select is((select (d -> 'expiring' -> 'd30' ->> 'points')::numeric from p), 60::numeric, 'expiring in 30 days: what is left of batch 1 (100 - 30 - 10)');
select is((select (d -> 'expiring' -> 'd60' ->> 'points')::numeric from p), 33::numeric, 'expiring in 31 to 60 days: batch 2 (40 - 5 - 2)');
select is((select (d -> 'expiring' -> 'd90' ->> 'points')::numeric from p), 50::numeric, 'expiring in 61 to 90 days: batch 3');
select is((select (d -> 'expiring' -> 'd30' ->> 'customers')::int from p), 1, 'customers with points expiring in 30 days');
select is((select jsonb_array_length(d -> 'rows') from p), 2, 'one row per branch');
select is((select (r ->> 'issued')::numeric from p, jsonb_array_elements(d -> 'rows') r where (r ->> 'id')::uuid = (select b1 from fx)),
          7::numeric, 'the other branch shows its own 7 issued');
select is((select sum((r ->> 'issued')::numeric) from p, jsonb_array_elements(d -> 'rows') r), (select (d -> 'totals' ->> 'issued')::numeric from p),
  'the branch rows add up to the company total');
select cmp_ok((select jsonb_array_length(d -> 'months') from p), '>=', 1, 'by month');
select is(pg_temp.pts(:a_owner, null, null, (select b1 from fx)) -> 'totals' ->> 'issued', '7.00', 'filtering by branch leaves the other branch out');
select is((pg_temp.pts(:a_owner, (:today - 90), (:today - 40)) -> 'totals' ->> 'earned')::numeric, 50::numeric, 'an earlier period shows the old batch');
select is((pg_temp.pts(:a_owner, (:today - 90), (:today - 40)) -> 'totals' ->> 'balance')::numeric, 50::numeric,
  'and the balance at the end of that period');
select is((pg_temp.pts(:a_owner, (:today + 5), (:today + 9)) ->> 'to')::date, :today, 'a period in the future stops at today');
select is((select (d ->> 'has_data')::boolean from p), true, 'points have data');

-- Branch rule: the centre person sees only their branch, and cannot ask for the clinic.
select is((pg_temp.pts(:a_viewer_br) -> 'totals' ->> 'issued')::numeric, 7::numeric, 'the centre report person sees only the centre');
select is(jsonb_array_length(pg_temp.pts(:a_viewer_br) -> 'branches'), 1, 'and only the centre in the branch list');
select is(pg_temp.pts(:a_viewer_br, null, null, (select b0 from fx)), null, 'asking for the clinic gives nothing');
select is((pg_temp.pts(:a_viewer) -> 'totals' ->> 'issued')::numeric, (select (r ->> 'issued')::numeric from p, jsonb_array_elements(d -> 'rows') r where (r ->> 'id')::uuid = (select b0 from fx)),
  'a report person of all locations who may not compare them sees one location at a time');

-- No customer details.
select ok(not (select d::text ~* '(Anita|Rahul|Fathima|9811100|customer_id|mobile)' from p), 'the points report holds no customer name, mobile or id');

-- ======================================================================== report 18
create temp table v as select pg_temp.vch(:a_owner) as d;
create function pg_temp.vrow(p_name text) returns jsonb language sql as $$
  select r from v, jsonb_array_elements(d -> 'rows') r where r ->> 'name' = p_name $$;
select is((pg_temp.vrow('Spring 10 percent') ->> 'uses')::int, 3, 'the offer was used 3 times');
select is((pg_temp.vrow('Spring 10 percent') ->> 'released')::int, 1, 'one use was released');
select is((pg_temp.vrow('Spring 10 percent') ->> 'net_uses')::int, 2, 'two net uses');
select is((pg_temp.vrow('Spring 10 percent') ->> 'discount')::numeric, 50::numeric, 'discount counts the unreleased uses only (20 + 30)');
select is((pg_temp.vrow('Spring 10 percent') ->> 'customers')::int, 2, 'two customers');
select is((pg_temp.vrow('Spring 10 percent') ->> 'sales')::numeric, pg_temp.job_sales('PD-900003') + pg_temp.job_sales('PD-000001'),
  'sales = the recorded sales of the two jobs that kept the offer');
select is((pg_temp.vrow('Spring 10 percent') ->> 'budget_amount')::numeric, 5000::numeric, 'budget shown');
select is((pg_temp.vrow('Spring 10 percent') ->> 'discount_to_date')::numeric, 50::numeric, 'discount to date');
select is((pg_temp.vrow('Fixture coupon') ->> 'net_uses')::int, 1, 'the coupon: one use in the 30 days (the 60-day-old use is left out)');
select is((pg_temp.vrow('Fixture coupon') ->> 'discount')::numeric, 50::numeric, 'its discount in the period');
select is((pg_temp.vrow('Fixture coupon') ->> 'discount_to_date')::numeric, 110::numeric, 'and to date, with the older use');
select is((pg_temp.vrow('Fixture coupon') ->> 'codes_made')::int, 1, 'coupons show the codes made');
select is((pg_temp.vrow('Fixture coupon') ->> 'codes_used')::int, 1, 'and used, counted from the uses of the person''s branches');
select is((pg_temp.vrow('Idle offer') ->> 'net_uses')::int, 0, 'an offer still running but unused is listed with zeros');
select is((select (d -> 'totals' ->> 'net_uses')::int from v), 3, 'total net uses');
select is((select (d -> 'totals' ->> 'discount')::numeric from v), 100::numeric, 'total discount');
select is((select (d -> 'totals' ->> 'jobs')::int from v), 3, 'three different jobs kept an offer');
select is((select (d -> 'totals' ->> 'sales')::numeric from v), pg_temp.job_sales('LS-000001') + pg_temp.job_sales('PD-900003') + pg_temp.job_sales('PD-000001'),
  'total sales add the recorded sales of each job that kept an offer, once');
select is((select (d -> 'totals' ->> 'customers')::int from v), 2, 'total customers counted once');
select is(pg_temp.vch(:a_owner, (:today - 90), (:today - 40)) -> 'totals' ->> 'net_uses', '1', 'an earlier period shows the old use');
select is((select jsonb_array_length(d -> 'by_branch') from v), 2, 'by branch');
select is((select (b ->> 'net_uses')::int from v, jsonb_array_elements(d -> 'by_branch') b where (b ->> 'id')::uuid = (select b0 from fx)), 3,
  'the clinic holds the net uses');
select is(pg_temp.vch(:a_viewer_br) -> 'totals' ->> 'net_uses', '0', 'the centre person sees no uses of the clinic');
select ok(not (select d::text ~* '(Anita|Rahul|Fathima|9811100|customer_id|mobile)' from v), 'the voucher report holds no customer details');
select is((pg_temp.vch(:a_owner, null, null, (select b1 from fx)) -> 'totals' ->> 'net_uses')::int, 0, 'filtering by the other branch');

-- ======================================================================== report 28
create temp table c as select pg_temp.cmp(:a_owner) as d;
select is((select (d -> 'offers' -> 'totals' ->> 'net_uses')::int from c), 3, 'campaigns: offers net uses');
select is((select (d -> 'offers' -> 'totals' ->> 'discount')::numeric from c), 100::numeric, 'offer discount');
select is((select (r ->> 'discount_percent')::numeric from c, jsonb_array_elements(d -> 'offers' -> 'rows') r where r ->> 'name' = 'Spring 10 percent'),
  round(50 * 100 / (50 + (pg_temp.job_sales('PD-900003') + pg_temp.job_sales('PD-000001')))::numeric, 1),
  'discount as a share of the sales before discount');
select is((select count(*)::int from c, jsonb_array_elements(d -> 'offers' -> 'rows')), 2, 'offers listed: only those used in the period');
select is((select (r ->> 'leads')::int from c, jsonb_array_elements(d -> 'lead_campaigns' -> 'rows') r where r ->> 'name' = 'Diwali'), 4, 'Diwali: 4 leads');
select is((select (r ->> 'converted')::int from c, jsonb_array_elements(d -> 'lead_campaigns' -> 'rows') r where r ->> 'name' = 'Diwali'), 2, 'converted');
select is((select (r ->> 'conversion_percent')::numeric from c, jsonb_array_elements(d -> 'lead_campaigns' -> 'rows') r where r ->> 'name' = 'Diwali'), 50.0, 'conversion rate');
select is((select (r ->> 'open')::int from c, jsonb_array_elements(d -> 'lead_campaigns' -> 'rows') r where r ->> 'name' = 'Diwali'), 1, 'open');
select is((select (r ->> 'closed')::int from c, jsonb_array_elements(d -> 'lead_campaigns' -> 'rows') r where r ->> 'name' = 'Diwali'), 1, 'closed');
select is((select (r ->> 'sales')::numeric from c, jsonb_array_elements(d -> 'lead_campaigns' -> 'rows') r where r ->> 'name' = 'Diwali'),
  pg_temp.job_sales('LS-000001') + pg_temp.job_sales('PD-000001'), 'sales of the jobs the converted leads became');
select is((select (r ->> 'leads')::int from c, jsonb_array_elements(d -> 'lead_campaigns' -> 'rows') r where r ->> 'name' = 'Summer'), 1, 'Summer: 1 lead');
select is((select (d -> 'lead_campaigns' -> 'totals' ->> 'leads')::int from c), 6, 'a lead with no campaign is not counted (5 here + the fixture''s)');
select is((select (d -> 'referrals' ->> 'total')::int from c), 2, 'referrals');
select is((select (d -> 'referrals' ->> 'waiting')::int from c), 1, 'waiting');
select is((select (d -> 'referrals' ->> 'rewarded')::int from c), 1, 'rewarded');
select is((select (d -> 'referrals' ->> 'from_customers')::int from c), 1, 'by a customer');
select is((select (d -> 'referrals' ->> 'from_promoters')::int from c), 1, 'by a promoter');
select is((select (d -> 'referrals' ->> 'reward_points')::numeric from c), 100::numeric, 'referral reward points given');
select is((select (d -> 'referrals' ->> 'sales')::numeric from c), pg_temp.job_sales('LS-000001') + pg_temp.job_sales('PD-000001'),
  'sales of the first jobs of referred customers');
select ok(not (select d::text ~* '(Anita|Rahul|Fathima|9811100|9700010|customer_id|mobile)' from c), 'the campaign report holds no customer details or lead numbers');
select is((pg_temp.cmp(:a_owner, null, null, (select b1 from fx)) -> 'lead_campaigns' -> 'totals' ->> 'leads')::int, 0, 'filtering by the other branch leaves the clinic leads out');
select is((pg_temp.cmp(:a_viewer_br) -> 'offers' -> 'totals' ->> 'net_uses')::int, 0, 'the centre person sees none of the clinic''s offers');

-- Review of PR 70: a branch-limited person sees only offers of their own branches, no company-wide codes,
-- no budget, and no per-location lists unless they may compare locations.
select is((select count(*)::int from jsonb_array_elements(pg_temp.vch(:a_viewer_br) -> 'rows') r where r ->> 'name' = 'Idle offer'), 0,
  'the centre person does not see the clinic-only Idle offer');
select is((select count(*)::int from jsonb_array_elements(pg_temp.vch(:a_viewer_br) -> 'rows') r where r ->> 'name' = 'Fixture coupon'), 0,
  'nor the clinic-only coupon');
select is((select count(*)::int from jsonb_array_elements(pg_temp.vch(:a_owner) -> 'rows') r where r ->> 'name' = 'Idle offer'), 1, 'the Owner does');
select is((select r -> 'codes_made' from jsonb_array_elements(pg_temp.vch(:a_manager) -> 'rows') r where r ->> 'name' = 'Fixture coupon'), 'null'::jsonb,
  'a person who does not see every branch gets no company-wide code count');
select is((select (r ->> 'codes_made')::int from jsonb_array_elements(pg_temp.vch(:a_viewer) -> 'rows') r where r ->> 'name' = 'Fixture coupon'), 1,
  'an all-branches person sees codes made');
select is((select r ->> 'budget_amount' from jsonb_array_elements(pg_temp.vch(:a_viewer_br) -> 'rows') r where r ->> 'name' = 'Spring 10 percent'), null,
  'a branch person sees no company-wide budget');
select is((select (r ->> 'budget_amount')::numeric from jsonb_array_elements(pg_temp.vch(:a_viewer) -> 'rows') r where r ->> 'name' = 'Spring 10 percent'), 5000::numeric,
  'an all-branches person does');
select is(pg_temp.pts(:a_owner) ->> 'can_compare', 'true', 'the Owner may compare locations');
select is(pg_temp.pts(:a_viewer) ->> 'can_compare', 'false', 'a reports person without the comparison key may not');
select is((pg_temp.pts(:a_viewer) ->> 'branch_id')::uuid, (select b0 from fx), 'the answer says which location it is');
select is((pg_temp.vch(:a_viewer) ->> 'branch_id')::uuid, (select b0 from fx), 'also for the offers');
select is((pg_temp.cmp(:a_viewer) ->> 'branch_id')::uuid, (select b0 from fx), 'and the campaigns');
select is(pg_temp.pts(:a_owner) ->> 'branch_id', null, 'nothing chosen and all of one type: no single location');
select is(jsonb_array_length(pg_temp.pts(:a_viewer) -> 'rows'), 0, 'so gets no per-location points rows');
select is(jsonb_array_length(pg_temp.vch(:a_viewer) -> 'by_branch'), 0, 'and no per-location offer rows');
select is((pg_temp.pts(:a_viewer) -> 'totals' ->> 'issued')::numeric, (select (r ->> 'issued')::numeric from p, jsonb_array_elements(d -> 'rows') r where (r ->> 'id')::uuid = (select b0 from fx)), 'and the totals are those of the one location');
select is((pg_temp.pts(:a_viewer, null, null, (select b1 from fx)) -> 'totals' ->> 'issued')::numeric, 7::numeric, 'the other location when they pick it');
select is((select count(*)::int from jsonb_array_elements(pg_temp.cmp(:a_viewer_br) -> 'offers' -> 'rows')), 0, 'campaigns: no clinic offers for the centre person');
select is(pg_temp.cmp(:a_viewer_br) -> 'offers' ->> 'has_data', 'true', 'campaigns: offers exist for the centre (Spring covers both)');

-- ======================================================================== two companies
create temp table b as select pg_temp.pts(:b_owner) as p, pg_temp.vch(:b_owner) as v, pg_temp.cmp(:b_owner) as c;
select is((select (p -> 'totals' ->> 'issued')::numeric from b), 25::numeric, 'company B sees only its own 25 points');
select is((select (v -> 'totals' ->> 'net_uses')::int from b), 1, 'company B sees only its own voucher use');
select is((select (v -> 'totals' ->> 'discount')::numeric from b), 50::numeric, 'and its own discount');
select is((select count(*)::int from b, jsonb_array_elements(v -> 'rows') r where r ->> 'name' in ('Spring 10 percent', 'Idle offer')), 0,
  'company A''s offers never show in company B');
select is((select jsonb_array_length(c -> 'lead_campaigns' -> 'rows') from b), 1, 'company B sees only its own lead campaign');
select is((select c -> 'lead_campaigns' -> 'rows' -> 0 ->> 'name' from b), 'Fixture campaign', 'which is not one of company A''s');
select is((select (c -> 'referrals' ->> 'total')::int from b), 1, 'company B sees only its own referral');
select is((select jsonb_array_length(p -> 'branches') from b), 1, 'company B sees only its own branch');
select is((select (d -> 'totals' ->> 'issued')::numeric from p), 25 + 100 + 40 + 7 + 15 + 100::numeric,
  'and company A''s totals hold nothing of company B');
select is(pg_temp.pts(:b_owner, null, null, (select b0 from fx)), null, 'company B cannot ask for one of A''s branches');

-- ======================================================================== empty states
-- Company B with its points removed: the report says there is no data and shows no number.
set local session_replication_role = replica;
delete from public.point_entries where tenant_id = :tenant_b;
delete from public.referrals where tenant_id = :tenant_b;
set local session_replication_role = origin;
select is(pg_temp.pts(:b_owner) ->> 'has_data', 'false', 'no points yet: has_data is false');
select is((pg_temp.pts(:b_owner) -> 'totals' ->> 'issued')::numeric, 0::numeric, 'and the figures are zero, never made up');
select is(pg_temp.pts(:b_owner) -> 'expiring' -> 'd30' ->> 'points', '0', 'nothing expiring');
select is(pg_temp.cmp(:b_owner) -> 'referrals' ->> 'has_data', 'false', 'no referrals yet: has_data is false');
select is(pg_temp.cmp(:b_owner) -> 'referrals' ->> 'total', '0', 'and the total is 0');
select is(pg_temp.cmp(:b_owner) -> 'lead_campaigns' ->> 'has_data', 'true', 'company B has its fixture lead campaign, so no empty state');

-- ======================================================================== downloads
select is(pg_temp.pts(:a_exporter) ->> 'can_export', 'true', 'the report says whether the person may download');
select is(pg_temp.vch(:a_viewer) ->> 'can_export', 'false', 'a viewer without Export data is told not to show download buttons');
select is(pg_temp.cmp(:a_owner) ->> 'can_export', 'true', 'the Owner may download');
select is(pg_temp.door(:a_exporter, 'points', jsonb_build_object('from', (:today - 29), 'to', :today)), 'ok', 'a person with Export data may download');
select is((select count(*)::int from public.activity_log where action = 'insights.report.exported' and tenant_id = :tenant_a), 1, 'and it writes one activity log entry');
select is((select new_values ->> 'report' from public.activity_log where action = 'insights.report.exported' and tenant_id = :tenant_a), 'points', 'naming the report');
select is((select host(ip_address) from public.activity_log where action = 'insights.report.exported' and tenant_id = :tenant_a), '198.51.100.80',
  'and the visitor''s verified address');
select is(pg_temp.door(:a_owner, 'vouchers', '{}'), 'ok', 'the Owner may download');
select is(pg_temp.door(:a_manager, 'points', '{}'), 'not_allowed', 'a branch manager may view but not download unless given Export data');
select is(pg_temp.door(:a_viewer, 'points', '{}'), 'not_allowed', 'a viewer without Export data may not download');
select is(pg_temp.door(:a_reception, 'points', '{}'), 'not_allowed', 'a receptionist may not');
select is(pg_temp.door(:a_exporter, 'invoices', '{}'), 'value_invalid', 'an unknown report is refused');
select is((select count(*)::int from public.activity_log where action = 'insights.report.exported' and tenant_id = :tenant_a), 2,
  'refused downloads write nothing');
select is(pg_temp.door(:a_exporter, 'points', jsonb_build_object('branch_id', (select b1 from fx))), 'not_allowed',
  'a download for a location the person cannot see is refused');
select is(pg_temp.door(:a_owner, 'points', jsonb_build_object('branch_id', (select b0 from fx))), 'ok', 'and one for their own location is logged');
select is((select branch_id from public.activity_log where action = 'insights.report.exported' and tenant_id = :tenant_a
           and new_values ->> 'branch_id' = (select b0::text from fx)), (select b0 from fx), 'with the location on the log entry');
select is(pg_temp.door(:b_owner, 'campaigns', '{}'), 'ok', 'company B''s Owner may download their own');
select is((select count(*)::int from public.activity_log where action = 'insights.report.exported' and tenant_id = :tenant_b), 1, 'logged in company B');

select * from finish();
rollback;
