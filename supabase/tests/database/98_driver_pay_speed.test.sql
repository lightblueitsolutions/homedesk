-- Driver pay: speed at realistic counts (review rule: 20,000 jobs). With 20,000 dispatched jobs,
-- 20,000 payout lines (half to the staff driver, half to the external driver) and 2,000 tips, the
-- payouts list, a driver's own pay, the job page card and the line made at dispatch each answer in
-- under half a second.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set auto '''d1f10000-0000-4000-8000-000000000001'''

-- Fastest of three runs, in milliseconds, as a signed-in user.
create function pg_temp.ms_as(p_user uuid, p_sql text) returns numeric
language plpgsql as $$
declare t0 timestamptz; v_best numeric := 1e9; i integer;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  for i in 1..3 loop
    t0 := clock_timestamp();
    execute p_sql;
    v_best := least(v_best, extract(epoch from clock_timestamp() - t0) * 1000);
  end loop;
  perform set_config('role', 'none', true);
  return round(v_best, 1);
end;
$$;

-- ======================================================================== the load
-- Loaded directly: this is about speed, not the dispatch rules.
insert into public.payment_profiles (id, tenant_id, name, created_by)
values ('d1980000-0000-4000-8000-000000000001', :tenant_a, 'Speed profile', :a_owner);
insert into public.payment_profile_rules (tenant_id, profile_id, rule_type, minimum_amount, included_km, per_km_amount, created_by)
values (:tenant_a, 'd1980000-0000-4000-8000-000000000001', 'distance_minimum', 100, 5, 22, :a_owner);
update public.driver_profile_assignments set is_active = false, ended_at = now() where tenant_id = :tenant_a and is_active;
insert into public.driver_profile_assignments (tenant_id, profile_id, staff_id, external_driver_id, created_by) values
  (:tenant_a, 'd1980000-0000-4000-8000-000000000001', :a_field2, null, :a_owner),
  (:tenant_a, 'd1980000-0000-4000-8000-000000000001', null, :auto, :a_owner);

insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, order_source, requested_on,
                         needs_text, stage_id, stage_changed_at, completed_at, completed_by, first_entry_by, created_by, created_at,
                         dispatched_at, dispatched_by)
select :tenant_a, case when g % 5 = 0 then :a_branch_child::uuid else :a_branch_parent::uuid end, :ws_ls,
       'LS-' || lpad((700000 + g)::text, 6, '0'), 'd1d00000-0000-4000-8000-000000000001',
       'd1d10000-0000-4000-8000-000000000001', 'phone', current_date, 'Driver pay load job',
       (select id from public.workspace_stages where workspace_id = :ws_ls and tag = 'completed'),
       now() - make_interval(mins => g * 14), now() - make_interval(mins => g * 14), :a_owner, :a_reception, :a_reception,
       now() - make_interval(mins => g * 14 + 30), now() - make_interval(mins => g * 14 + 20), :a_manager
from generate_series(1, 20000) g;

create temp table load_jobs as
select j.id, j.branch_id, j.created_at, row_number() over (order by j.job_number) as n
from public.jobs j where j.tenant_id = :tenant_a and j.needs_text = 'Driver pay load job';

insert into public.driver_payouts (tenant_id, branch_id, profile_id, staff_id, external_driver_id, job_id, calculated_amount,
                                   calculation, status, approved_at, approved_by, settled_at, settled_by, business_date,
                                   request_key, created_by, created_at)
select :tenant_a, l.branch_id, 'd1980000-0000-4000-8000-000000000001',
       case when l.n % 2 = 0 then :a_field2::uuid end, case when l.n % 2 = 1 then :auto::uuid end, l.id, 100 + l.n % 50,
       jsonb_build_object('amount', 100 + l.n % 50, 'distance_km', 3 + l.n % 7, 'order_value', 500, 'delivery_fee', 0,
                          'tips_pass_through', true, 'profile_name', 'Speed profile'),
       'calculated', null, null, null, null, (l.created_at at time zone 'Asia/Kolkata')::date, gen_random_uuid(), :a_manager,
       l.created_at
from load_jobs l;
-- Older lines approved and settled, as they would be in real life (status moves forward only).
alter table public.driver_payouts disable trigger driver_payouts_activity;
update public.driver_payouts d set status = 'approved', approved_at = d.created_at + interval '1 day', approved_by = :a_cashier
from load_jobs l where d.job_id = l.id and l.n > 1000;
update public.driver_payouts d set status = 'settled', settled_at = d.created_at + interval '2 days', settled_by = :a_cashier
from load_jobs l where d.job_id = l.id and l.n > 2000;
alter table public.driver_payouts enable trigger driver_payouts_activity;

insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                             collected_by_staff_id, is_desk_collection, business_date, request_key, created_by, created_at)
select :tenant_a, l.branch_id, l.id, l.id, 'tip', m.id, true, 20, :a_reception, true,
       (l.created_at at time zone 'Asia/Kolkata')::date, gen_random_uuid(), :a_reception, l.created_at
from load_jobs l join public.payment_modes m on m.tenant_id = :tenant_a and m.base_key = 'cash'
where l.n % 10 = 0;
analyze public.driver_payouts;
analyze public.payments;
analyze public.jobs;

-- ======================================================================== the screens
select cmp_ok(pg_temp.ms_as(:a_cashier, 'select public.driver_pay_payouts()'), '<', 500::numeric,
  'the payouts list (newest 500 of 20,000 lines) answers in under half a second');
select cmp_ok(pg_temp.ms_as(:a_cashier, $$select public.driver_pay_payouts('calculated')$$), '<', 500::numeric,
  'the Calculated tab answers in under half a second');
select cmp_ok(pg_temp.ms_as(:a_reception, 'select public.driver_pay_payouts()'), '<', 500::numeric,
  'the desk''s list (external drivers only) answers in under half a second');
select cmp_ok(pg_temp.ms_as(:a_field2, 'select public.driver_pay_mine()'), '<', 500::numeric,
  'a driver''s own pay (10,000 lines) answers in under half a second');
select cmp_ok(pg_temp.ms_as(:a_cashier, format('select public.driver_pay_job(%L)',
                                               (select id from load_jobs where n = 10))), '<', 200::numeric,
  'the job page card answers in under a fifth of a second');
select cmp_ok(pg_temp.ms_as(:a_owner, 'select public.driver_pay_profiles()'), '<', 500::numeric,
  'the profiles screen (profile line counts over 20,000 lines) answers in under half a second');

-- The line made at dispatch, timed inside the dispatch.
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, requested_on, needs_text,
                         stage_id, first_entry_by, created_by, external_driver_id)
values (:tenant_a, :a_branch_parent, :ws_ls, 'LS-799999', 'd1d00000-0000-4000-8000-000000000001',
        'd1d10000-0000-4000-8000-000000000001', current_date, 'Speed dispatch',
        (select id from public.workspace_stages where workspace_id = :ws_ls and tag = 'new'), :a_reception, :a_reception, :auto);
create temp table t_dispatch as select clock_timestamp() as t0;
update public.jobs set dispatched_at = now(), dispatched_by = :a_manager,
  stage_id = (select id from public.workspace_stages where workspace_id = :ws_ls and tag = 'dispatched')
where job_number = 'LS-799999';
select cmp_ok((extract(epoch from clock_timestamp() - (select t0 from t_dispatch)) * 1000)::numeric, '<', 200::numeric,
  'dispatching a job and making its payout line takes under a fifth of a second');
select is((select count(*) from public.driver_payouts d join public.jobs j on j.id = d.job_id where j.job_number = 'LS-799999'),
  1::bigint, 'and the line was made');

select * from finish();
rollback;
