-- Milestone 8: every report shows the amount to pay, and the report of incentive disputes (DL-6214).
begin;
\ir _fixtures.psql
\ir _m5_month.psql
select no_plan();
\set parent '''{"branch_id": "d1b00000-0000-4000-8000-000000000001"}'''
\set child '''{"branch_id": "d1b00000-0000-4000-8000-000000000002"}'''

-- One action through the server door: 'ok', or the name of the refusal.
create function pg_temp.etry(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    perform public.earnings_action(v_session, '198.51.100.78'::inet, p_action, p_args);
    v_hint := 'ok';
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
    v_hint := coalesce(nullif(v_hint, ''), sqlerrm);
  end;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return v_hint;
end;
$$;

-- Today only, so nothing of the test month is in the figures. Four lines of 100, 100, 100 and 100.
create function pg_temp.today_run(p_user uuid, p_key text, p_filters jsonb) returns jsonb language sql as $$
  select pg_temp.run(p_user, p_key, jsonb_build_object('from', d, 'to', d) || p_filters) from (select app.tenant_today('d1000000-0000-4000-8000-000000000000') as d) t $$;
create temp table before as select k, pg_temp.today_run(:a_owner, k, :parent) as v from unnest(array['incentives', 'incentives_lines']) k;
create temp table own as select (pg_temp.today_run(:a_owner, 'month_statement', :parent) #>> '{payload,incentives,earned}')::numeric as earned,
                                (pg_temp.today_run(:a_owner, 'month_statement', :parent) #>> '{payload,incentives,settled}')::numeric as settled,
                                (pg_temp.today_run(:a_owner, 'month_statement', :parent) #>> '{payload,left,amount}')::numeric as left_over;

insert into public.incentive_rules (id, tenant_id, rule_name, workspace_ids, basis, flat_amount, active_from, is_active, created_by)
values ('d8000000-0000-4000-8000-000000000001', :tenant_a, 'Report rule', array[:ws_pd]::uuid[], 'flat_per_job', 100, app.tenant_today(:tenant_a) - 60, false, :a_owner);
insert into public.incentive_lines (id, tenant_id, branch_id, workspace_id, job_id, rule_id, staff_id, line_kind, amount, status, earned_on)
select ('d8100000-0000-4000-8000-00000000000' || n)::uuid, :tenant_a, :a_branch_parent, :ws_pd, x.id, 'd8000000-0000-4000-8000-000000000001', :a_field1, 'earning', 100, 'pending_approval', app.tenant_today(:tenant_a)
from (select id, row_number() over (order by job_number) as n from public.jobs where tenant_id = :tenant_a and branch_id = :a_branch_parent and workspace_id = :ws_pd) x where n <= 4;
\set l1 '''d8100000-0000-4000-8000-000000000001'''
\set l2 '''d8100000-0000-4000-8000-000000000002'''
\set l3 '''d8100000-0000-4000-8000-000000000003'''
\set l4 '''d8100000-0000-4000-8000-000000000004'''
select is((select count(*) from public.incentive_lines where rule_id = 'd8000000-0000-4000-8000-000000000001'), 4::bigint, 'four lines of 100 to work with');

select is(pg_temp.etry(:a_field1, 'dispute_line', jsonb_build_object('line_id', l, 'reason', 'Not right ' || n)), 'ok', 'disputed ' || n)
from unnest(array[:l1, :l2, :l3, :l4]) with ordinality x(l, n);
create function pg_temp.d(p_line uuid) returns uuid language sql as $$ select id from public.incentive_disputes where line_id = p_line $$;
select is(pg_temp.etry(:a_manager, 'decide_dispute', jsonb_build_object('dispute_id', pg_temp.d(:l1), 'decision', 'change', 'new_amount', '180', 'note', 'Two visits')), 'ok', 'the first becomes 180');
select is(pg_temp.etry(:a_manager, 'decide_dispute', jsonb_build_object('dispute_id', pg_temp.d(:l2), 'decision', 'keep', 'note', 'One visit')), 'ok', 'the second stays');
select is(pg_temp.etry(:a_manager, 'decide_dispute', jsonb_build_object('dispute_id', pg_temp.d(:l3), 'decision', 'reject', 'note', 'Not on it')), 'ok', 'the third is rejected');

-- ======================================================================== the amount to pay
create temp table inc as select pg_temp.today_run(:a_owner, 'incentives', :parent) as v;
select is(pg_temp.total(v, 'earned') - pg_temp.total((select b.v from before b where k = 'incentives'), 'earned'), 380.00, 'by person: 180, 100 and 100 are earned, not 300') from inc;
select is(pg_temp.total(v, 'rejected') - pg_temp.total((select b.v from before b where k = 'incentives'), 'rejected'), 100.00, 'and the rejected one stands apart') from inc;
create temp table lns as select pg_temp.today_run(:a_owner, 'incentives_lines', :parent) as v;
select is(pg_temp.total(v, 'amount') - pg_temp.total((select b.v from before b where k = 'incentives_lines'), 'amount'), 480.00, 'line by line: the same amounts') from lns;
select is((select string_agg((r ->> pg_temp.col(v, 'amount')) || ' first ' || (r ->> pg_temp.col(v, 'first_amount')), ',') from jsonb_array_elements(v -> 'rows') r where r ->> pg_temp.col(v, 'first_amount') is not null),
  '180.00 first 100.00', 'only the changed line shows what it was first') from lns;
select is((select string_agg(c ->> 'key', ' ' order by n) from jsonb_array_elements(v -> 'columns') with ordinality x(c, n)), 'day person order rule state amount first_amount paid_at', 'the first amount stands beside the amount') from lns;
select is((pg_temp.today_run(:a_owner, 'month_statement', :parent) #>> '{payload,incentives,earned}')::numeric - earned, 380.00, 'the month-end statement says the same as the report') from own;
select is(left_over - (pg_temp.today_run(:a_owner, 'month_statement', :parent) #>> '{payload,left,amount}')::numeric, 380.00, 'and what is left is less by it') from own;

-- A person's own report on incentive lines.
create function pg_temp.save_own(p_user uuid) returns jsonb language plpgsql as $$
declare v_session uuid; v_out jsonb;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  v_out := public.reports_action(v_session, '198.51.100.80', 'save_own', '{"name": "My lines", "base": "incentive_lines", "columns": ["rule", "amount"], "filters": {}, "shared_role_ids": []}');
  perform set_config('role', 'none', true);
  return v_out;
end;
$$;
create temp table mine as select pg_temp.save_own(:a_owner) as v;
select is((select sum((r ->> 1)::numeric) from mine, lateral (select pg_temp.read_as(:a_owner, format('select public.own_report_run(%L, %L)', mine.v ->> 'id',
    jsonb_build_object('from', app.tenant_today(:tenant_a), 'to', app.tenant_today(:tenant_a)) || :parent)) as run) x, jsonb_array_elements(x.run -> 'rows') r where r ->> 0 = 'Report rule'),
  480.00, 'a report somebody made themselves shows the same amounts');

-- The decision approved it as well. Paid: 180 once, and 100 is still in its history.
select is(pg_temp.etry(:a_owner, 'settle_lines', jsonb_build_object('line_ids', jsonb_build_array(:l1), 'total', '180.00')), 'ok', 'and paid with 180');
select is(pg_temp.total(pg_temp.today_run(:a_owner, 'incentives', :parent), 'settled') - pg_temp.total((select b.v from before b where k = 'incentives'), 'settled'), 180.00, 'paid: 180 in the report');
select is((pg_temp.today_run(:a_owner, 'month_statement', :parent) #>> '{payload,incentives,settled}')::numeric - settled, 180.00, 'and in the statement') from own;
select is((select amount || ' ' || override_amount from public.incentive_lines where id = :l1), '100.00 180.00', 'the line still says what it was');

-- ======================================================================== the disputes
create temp table dis as select pg_temp.today_run(:a_owner, 'incentive_disputes', :parent) as v;
-- One dispute, kept, is in the fixtures.
select is((v ->> 'count')::int, 5, 'every dispute of these days') from dis;
select is((select string_agg(concat_ws(' ', r ->> pg_temp.col(v, 'reason'), r ->> pg_temp.col(v, 'state'), r ->> pg_temp.col(v, 'first_amount'), r ->> pg_temp.col(v, 'new_amount'), r ->> pg_temp.col(v, 'difference'), r ->> pg_temp.col(v, 'note')), ' | '
                             order by r ->> pg_temp.col(v, 'reason')) from jsonb_array_elements(v -> 'rows') r),
  'Fixture dispute kept 25.00 0 | Not right 1 changed 100.00 180.00 80.00 Two visits | Not right 2 kept 100.00 0 One visit | Not right 3 rejected 100.00 -100.00 Not on it | Not right 4 open 100.00', 'each with its reason, decision, amounts and note') from dis;
select is(pg_temp.total(v, 'difference'), -20.00, 'the decisions took 20 away together') from dis;
select is(pg_temp.cell(v, 'reason', 'Not right 1', 'decided_by'), (select full_name from public.staff_profiles where id = :a_manager), 'and who decided') from dis;
select is(pg_temp.cell(v, 'reason', 'Not right 1', 'person'), (select full_name from public.staff_profiles where id = :a_field1), 'and whose it is') from dis;
select is((pg_temp.today_run(:a_owner, 'incentive_disputes', :child) ->> 'count')::int, 0, 'nothing of another location');
select is((pg_temp.today_run(:a_owner, 'incentive_disputes', :parent || jsonb_build_object('staff_id', :a_field2)) ->> 'count')::int, 1, 'of another person only their own');
select is(pg_temp.today_run(:a_field1, 'incentive_disputes', :parent), null, 'field staff do not open it');
select is(pg_temp.today_run(:a_reception, 'incentive_disputes', :parent), null, 'nor does reception');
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
-- Whoever has the money reports without the right to see incentives sees none of it.
select pg_temp.grant_key(:a_cashier, 'insights.view_money_reports', true);
select pg_temp.grant_key(:a_cashier, k, false) from (select distinct permission_key as k from public.role_permissions where permission_key like 'earnings.%') x;
select is(coalesce((pg_temp.today_run(:a_cashier, 'incentive_disputes', :parent) ->> 'count')::int, 0), 0, 'money reports without the right to see incentives: no disputes');
-- The other company has one of its own in the fixtures, on its own order, and sees that one only.
create temp table disb as select pg_temp.today_run(:b_owner, 'incentive_disputes', '{}') as v;
select is((select jsonb_agg(r ->> pg_temp.col(v, 'order')) from jsonb_array_elements(v -> 'rows') r),
  (select jsonb_agg(j.job_number) from public.incentive_disputes d join public.incentive_lines l on l.id = d.line_id join public.jobs j on j.id = l.job_id where d.tenant_id = :tenant_b),
  'another company sees its own disputes only') from disb;
select ok(v::text not like '%Not right%', 'and none of these') from disb;

select * from finish();
rollback;
