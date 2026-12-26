-- Phase 2 schema (P2 step 1): the structure and the rules the database keeps by itself.
-- Separation of every new table runs in 10_separation (fixture rows in _fixtures.psql), the
-- permission table in 20_permissions, append-only refusals in 00_catalogue. This file covers:
--   A. tables, no direct write rights, default rows, setting defaults
--   B. recurring plans: end date and maximum length, no job before the confirm call
--   C. wallets and Pay Later: balance from entries only, limit, never below zero
--   D. payment profiles and driver payouts: drivers only, once per trip, forward-only status
--   E. leads, follow-up items, downloads, reconciliation
--   F. who reads what (row level security, per role)
--   G. earnings: incentive disputes and the leaver override
begin;
\ir _fixtures.psql

select plan(181);

-- ---------------------------------------------------------------------------- helpers
-- The error code a statement raises as the test runner, or 'ok'.
create function pg_temp.err(p_sql text) returns text
language plpgsql as $$
begin
  execute p_sql;
  return 'ok';
exception when others then
  return sqlstate;
end;
$$;

-- The same, as a signed-in user.
create function pg_temp.err_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
    v := 'ok';
  exception when others then
    v := sqlstate;
  end;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

-- How many rows a query returns, as a signed-in user.
create function pg_temp.count_as(p_user uuid, p_sql text) returns bigint
language plpgsql as $$
declare v bigint;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  execute 'select count(*) from (' || p_sql || ') q' into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set cust1 '''d1d00000-0000-4000-8000-000000000001'''
\set cust2 '''d1d00000-0000-4000-8000-000000000002'''
\set addr1 '''d1d10000-0000-4000-8000-000000000001'''

create temp table p2_tables (t text primary key);
insert into p2_tables values
  ('branch_hours'), ('branch_holidays'), ('leads'), ('follow_up_items'), ('lead_calls'), ('recurring_plans'),
  ('recurring_plan_changes'), ('recurring_plan_calls'), ('next_step_rules'), ('next_step_answers'), ('wallets'),
  ('wallet_entries'), ('payment_profiles'), ('payment_profile_rules'), ('driver_profile_assignments'), ('driver_payouts'),
  ('scorecard_settings'), ('delay_alert_settings'), ('saved_reports'), ('reconciliation_uploads'), ('reconciliation_rows'),
  ('export_jobs'), ('incentive_disputes'), ('recurring_incentive_overrides');

-- ============================================================================ A. structure
select is((select count(*)::int from p2_tables p
           join information_schema.tables t on t.table_schema = 'public' and t.table_name = p.t), 24,
  'all 24 Phase 2 tables exist');

select is_empty($$
  select table_name, grantee, privilege_type from information_schema.role_table_grants
  where table_schema = 'public' and table_name in (select t from p2_tables)
    and grantee in ('authenticated', 'service_role', 'anon', 'PUBLIC')
    and privilege_type in ('INSERT', 'UPDATE', 'DELETE', 'TRUNCATE')
$$, 'no signed-in user and not even the server key can write a Phase 2 table directly');

select is_empty($$
  select tablename, policyname, cmd from pg_policies
  where schemaname = 'public' and tablename in (select t from p2_tables) and cmd <> 'SELECT'
$$, 'Phase 2 tables have read rules only');

select is((select count(*) from public.branches b
           where (select count(*) from public.branch_hours h where h.branch_id = b.id) <> 7), 0::bigint,
  'every branch has its 7 weekday rows');
select is((select count(*) from public.workspaces w
           where not exists (select 1 from public.delay_alert_settings d where d.workspace_id = w.id)), 0::bigint,
  'every workspace has its delay alert settings');
select is((select count(*) from public.tenant_settings ts
           where not exists (select 1 from public.scorecard_settings s where s.tenant_id = ts.tenant_id)), 0::bigint,
  'every company has its scorecard settings');

-- A new branch gets Monday to Saturday 09:00 to 21:00 and Sunday closed (section 3.1).
insert into public.branches (id, tenant_id, name, trade_name, type_label, address, pin_code, phone)
values ('d1b00000-0000-4000-8000-0000000000f1', :tenant_a, 'Hours Test Branch', 'Demo', 'Clinic', 'H Road, Kochi', '682010', '4840000010');
select is((select string_agg(weekday || ':' || case when is_open then to_char(opens_at, 'HH24:MI') || '-' || to_char(closes_at, 'HH24:MI')
                                               else 'closed' end, ' ' order by weekday)
           from public.branch_hours where branch_id = 'd1b00000-0000-4000-8000-0000000000f1'),
  '1:09:00-21:00 2:09:00-21:00 3:09:00-21:00 4:09:00-21:00 5:09:00-21:00 6:09:00-21:00 7:closed',
  'a new branch gets the default hours');

insert into public.workspaces (id, tenant_id, display_name, workspace_type, job_number_prefix)
values ('d1a00000-0000-4000-8000-0000000000f1', :tenant_a, 'Delay Test', 'service', 'DT');
select is((select row(dispatch_within_minutes, complete_within_minutes, is_assigned_alerted, is_branch_manager_alerted,
                      is_receptionist_alerted)::text
           from public.delay_alert_settings where workspace_id = 'd1a00000-0000-4000-8000-0000000000f1'),
  '(60,120,f,t,t)', 'a new workspace gets 60 and 120 minutes, branch manager and receptionists alerted');

select app.create_tenant('f3000000-0000-4000-8000-000000000000', 'Third Test Company', 'Third');
select is((select row(driver_delivery_weight_percent, driver_review_weight_percent, is_public_leaderboard)::text
           from public.scorecard_settings where tenant_id = 'f3000000-0000-4000-8000-000000000000'),
  '(50,50,f)', 'a new company gets driver weights 50/50 and the public leaderboard off');
select ok((select count(*) from public.role_permissions rp join public.roles r on r.id = rp.role_id
           where r.tenant_id = 'f3000000-0000-4000-8000-000000000000' and r.base_key = 'owner'
             and rp.permission_key in ('insights.view_reports', 'insights.view_money_reports',
                                       'insights.export_data', 'insights.reconciliation_upload')) = 4,
  'a new company''s Owner role shows the Phase 2 keys');

select is((select row(is_pay_later_on, pay_later_default_limit_amount, recurring_max_months, win_back_lapse_days,
                      is_win_back_per_workspace)::text
           from public.tenant_settings where tenant_id = :tenant_b),
  '(f,0.00,12,60,f)', 'company defaults: Pay Later off, limit 0, plans up to 12 months, lapsed after 60 days');
select is((select bool_or(is_next_step_compulsory) from public.workspaces), false, 'next-step panel is not compulsory by default');

select is(pg_temp.err($$update public.branch_hours set opens_at = null where branch_id = 'd1b00000-0000-4000-8000-0000000000f1' and weekday = 1$$),
  '23514', 'an open day needs both times');
select is(pg_temp.err($$update public.branch_hours set opens_at = '22:00' where branch_id = 'd1b00000-0000-4000-8000-0000000000f1' and weekday = 1$$),
  '23514', 'opening must be before closing');
select is(pg_temp.err($$update public.branch_hours set is_open = false, opens_at = null, closes_at = null
                        where branch_id = 'd1b00000-0000-4000-8000-0000000000f1' and weekday = 6$$),
  'ok', 'a day can be switched to closed');
select is(pg_temp.err($$delete from public.branch_hours where branch_id = 'd1b00000-0000-4000-8000-0000000000f1' and weekday = 7$$),
  '42501', 'branch hours rows are never deleted');
select is(pg_temp.err($$update public.branch_hours set weekday = 7 where branch_id = 'd1b00000-0000-4000-8000-0000000000f1' and weekday = 1$$),
  '42501', 'a weekday row cannot move to another day');
select is(pg_temp.err($$delete from public.delay_alert_settings where workspace_id = 'd1a00000-0000-4000-8000-0000000000f1'$$),
  '42501', 'delay alert settings are never deleted');
select is(pg_temp.err($$update public.scorecard_settings set driver_delivery_weight_percent = 70 where tenant_id = 'd1000000-0000-4000-8000-000000000000'$$),
  '23514', 'driver weights must add up to 100');

select ok(pg_get_constraintdef((select oid from pg_constraint where conname = 'payments_kind_check')) like '%pay_later_settlement%tip%',
  'payments accept the kinds "Pay Later settlement" and "Tip"');
select ok(pg_get_constraintdef((select oid from pg_constraint where conname = 'jobs_order_source_check')) like '%recurring%',
  'jobs accept the source "Recurring"');

-- ============================================================================ B. recurring plans
create function pg_temp.plan_sql(p_first text, p_ends text, p_extra text default '') returns text
language sql as $$
  select format($f$insert into public.recurring_plans (tenant_id, branch_id, workspace_id, customer_id, plan_type, address_id,
                    repeat_unit, day_of_month, first_on, ends_on, needs_text, signed_by_staff_id %s)
                  values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001',
                          'd1a00000-0000-4000-8000-000000000001', 'd1d00000-0000-4000-8000-000000000002', 'standing_order',
                          'd1d10000-0000-4000-8000-000000000002', 'month', 10, %s, %s, 'Monthly refill',
                          'd1c00000-0000-4000-8000-000000000003' %s)$f$,
                case when p_extra = '' then '' else ', status, confirmed_at' end, p_first, p_ends,
                case when p_extra = '' then '' else ', ' || p_extra end)
$$;

select is(pg_temp.err(pg_temp.plan_sql('date ''2027-01-10''', 'null')), '23502', 'a plan cannot be saved without an end date');
select is(pg_temp.err(pg_temp.plan_sql('date ''2027-01-10''', 'date ''2028-01-11''')), '23514',
  'an end date one day beyond 12 months is refused');
select is(pg_temp.err(pg_temp.plan_sql('date ''2027-01-10''', 'date ''2028-01-10''')), 'ok', 'an end date exactly 12 months later is allowed');
select is(pg_temp.err(pg_temp.plan_sql('date ''2027-01-10''', 'date ''2027-01-09''')), '23514', 'the end date cannot be before the first date');
update public.tenant_settings set recurring_max_months = 6 where tenant_id = :tenant_a;
select is(pg_temp.err(pg_temp.plan_sql('date ''2027-01-10''', 'date ''2027-08-10''')), '23514',
  'with a 6-month maximum, a 7-month plan is refused');
select is(pg_temp.err(pg_temp.plan_sql('date ''2027-01-10''', 'date ''2027-07-10''')), 'ok', 'with a 6-month maximum, 6 months is allowed');
select is(pg_temp.err($$update public.recurring_plans set ends_on = date '2028-01-10' where needs_text = 'Monthly refill' and first_on = '2027-01-10' and ends_on = '2028-01-10'$$),
  'ok', 'a plan whose dates do not change is not re-checked when the maximum is lowered');
select is(pg_temp.err($$update public.recurring_plans set ends_on = date '2028-01-09' where needs_text = 'Monthly refill' and first_on = '2027-01-10' and ends_on = '2028-01-10'$$),
  '23514', 'changing a plan''s end date is checked against the maximum in force');
update public.tenant_settings set recurring_max_months = 12 where tenant_id = :tenant_a;

select is(pg_temp.err($$insert into public.recurring_plans (tenant_id, branch_id, workspace_id, customer_id, plan_type, repeat_unit,
                        day_of_month, first_on, ends_on, needs_text, signed_by_staff_id)
                        values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', 'd1a00000-0000-4000-8000-000000000001', 'd1d00000-0000-4000-8000-000000000002', 'standing_order', 'month', 1,
                                current_date, current_date + 30, 'No address', 'd1c00000-0000-4000-8000-000000000003')$$),
  '23514', 'a standing order needs an address');
select is(pg_temp.err($$insert into public.recurring_plans (tenant_id, branch_id, workspace_id, customer_id, plan_type, repeat_unit,
                        first_on, ends_on, needs_text, signed_by_staff_id)
                        values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', 'd1a00000-0000-4000-8000-000000000001', 'd1d00000-0000-4000-8000-000000000002', 'reminder', 'month',
                                current_date, current_date + 30, 'No day', 'd1c00000-0000-4000-8000-000000000003')$$),
  '23514', 'a monthly plan needs its day of the month');
select is(pg_temp.err($$insert into public.recurring_plans (tenant_id, branch_id, workspace_id, customer_id, plan_type, repeat_unit,
                        repeat_every, first_on, ends_on, needs_text, signed_by_staff_id)
                        values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', 'd1a00000-0000-4000-8000-000000000001', 'd1d00000-0000-4000-8000-000000000002', 'reminder', 'week', 2,
                                current_date, current_date + 60, 'Fortnightly call', 'd1c00000-0000-4000-8000-000000000003')$$),
  'ok', 'a reminder plan every 2 weeks needs no address');

-- No job before the confirm call: a job made for a plan still awaiting confirmation is refused.
create function pg_temp.recurring_job_sql(p_plan uuid, p_for date, p_number text) returns text
language sql as $$
  select format($f$insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, address_id, order_source,
                    requested_on, needs_text, stage_id, first_entry_by, recurring_plan_id, recurring_for_on)
                  select p.tenant_id, p.branch_id, p.workspace_id, %L, p.customer_id, p.address_id, 'recurring', %L,
                         'Recurring job', (select s.id from public.workspace_stages s where s.workspace_id = p.workspace_id and s.tag = 'new'),
                         p.signed_by_staff_id, p.id, %L
                  from public.recurring_plans p where p.id = %L$f$, p_number, p_for, p_for, p_plan)
$$;

create temp table plan_x as
  select id from public.recurring_plans where tenant_id = :tenant_a and needs_text = 'Fixture monthly order';
select is(pg_temp.err(pg_temp.recurring_job_sql((select id from plan_x), app.tenant_today(:tenant_a) + 5, 'PD-700001')), '23514',
  'no job is made for a plan before its confirm call says Confirmed');
update public.recurring_plans set status = 'active', confirmed_at = now(), next_on = app.tenant_today(:tenant_a) + 5
where id = (select id from plan_x);
select is(pg_temp.err(pg_temp.recurring_job_sql((select id from plan_x), app.tenant_today(:tenant_a) + 5, 'PD-700001')), 'ok',
  'once confirmed, the plan''s job can be made');
select is(pg_temp.err(pg_temp.recurring_job_sql((select id from plan_x), app.tenant_today(:tenant_a) + 5, 'PD-700002')), '23505',
  'the same plan date never gets a second job');
select is(pg_temp.err(pg_temp.recurring_job_sql((select id from plan_x), app.tenant_today(:tenant_a) + 200, 'PD-700003')), '23514',
  'no job for a date after the plan''s end date');
select is(pg_temp.err($$update public.jobs set recurring_plan_id = null, recurring_for_on = null, order_source = 'phone' where job_number = 'PD-700001'$$),
  '42501', 'a job''s plan link cannot be changed');
select is(pg_temp.err($$insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source,
                        requested_on, needs_text, stage_id, first_entry_by, recurring_plan_id)
                        select tenant_id, branch_id, workspace_id, 'PD-700004', customer_id, 'phone', current_date, 'x', stage_id,
                               first_entry_by, recurring_plan_id from public.jobs where job_number = 'PD-700001'$$),
  '23514', 'a plan link needs the source Recurring and the plan date');

update public.recurring_plans set status = 'cancelled', ended_at = now(), end_reason = 'Customer moved' where id = (select id from plan_x);
select is(pg_temp.err($$update public.recurring_plans set needs_text = 'Changed' where id = (select id from plan_x)$$),
  '42501', 'an ended plan cannot change');
select is(pg_temp.err($$delete from public.recurring_plans where id = (select id from plan_x)$$), '42501', 'plans are never deleted');
select is(pg_temp.err($$update public.recurring_plans set customer_id = 'd1d00000-0000-4000-8000-000000000003'
                        where tenant_id = 'd1000000-0000-4000-8000-000000000000' and needs_text = 'Fortnightly call'$$),
  '42501', 'a plan''s customer cannot change');
select is(pg_temp.err($$insert into public.recurring_plan_changes (tenant_id, branch_id, plan_id, change_kind, affected_on, request_key)
                        select tenant_id, branch_id, id, 'skip_date', current_date + 5, gen_random_uuid() from plan_x p
                        join public.recurring_plans r using (id)$$),
  '23514', 'skipping a date needs a reason');

-- ============================================================================ C. wallets and Pay Later
-- Step 5 unlocked the Pay Later payment mode; it is switched on only with the company's Pay Later
-- switch. Section C tests the wallet rules with the switch itself off, so the mode is switched on
-- here directly (as the step 5 switch does) and off again at the end.
select set_config('app.pay_later_mode_writer', 'on', true);
update public.payment_modes set is_active = true where tenant_id = :tenant_a and base_key = 'pay_later';
select set_config('app.pay_later_mode_writer', '', true);
create temp table w as select id, customer_id from public.wallets where tenant_id = :tenant_a;
-- A payment on job LS-000001 (customer 1) of tenant A: in the Pay Later mode for a final payment,
-- in cash otherwise. Returns its id.
create function pg_temp.pay(p_kind text, p_amount numeric, p_mode text default null, p_job text default 'LS-000001') returns uuid
language sql as $$
  insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
                               collected_by_staff_id, is_desk_collection, business_date, request_key, created_by)
  select j.tenant_id, j.branch_id, j.id, coalesce(j.trip_id, j.id), p_kind, m.id, m.is_cash_like, p_amount,
         'd1c00000-0000-4000-8000-000000000003', true, current_date, gen_random_uuid(), 'd1c00000-0000-4000-8000-000000000003'
  from public.jobs j join public.payment_modes m on m.tenant_id = j.tenant_id
   and m.base_key = coalesce(p_mode, case when p_kind = 'final' then 'pay_later' else 'cash' end)
  where j.job_number = p_job
  returning id
$$;
-- An entry on tenant A's fixture wallet (customer 1). A charge brings its own Pay Later final
-- payment and a settlement its own Pay Later settlement payment, each for the entry's amount.
create function pg_temp.entry_sql(p_kind text, p_amount numeric, p_extra_cols text default '', p_extra_vals text default '') returns text
language sql as $$
  select format($f$insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, entry_kind, amount, job_id,
                    payment_id, business_date, request_key, created_by %s)
                  select 'd1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', w.id, w.customer_id, %L, %s,
                         case when %L in ('charge', 'cancel_reversal') then (select id from public.jobs where job_number = 'LS-000001') end,
                         case %L when 'charge' then pg_temp.pay('final', %s)
                                 when 'settlement' then pg_temp.pay('pay_later_settlement', %s) end,
                         current_date, gen_random_uuid(), 'd1c00000-0000-4000-8000-000000000002' %s
                  from w$f$, p_extra_cols, p_kind, p_amount, p_kind, p_kind, p_amount, p_amount, p_extra_vals)
$$;
-- An entry naming its own job and payment, for the refusals below.
create function pg_temp.entry_with(p_kind text, p_amount numeric, p_customer uuid, p_job text, p_payment uuid) returns text
language sql as $$
  select format($f$insert into public.wallet_entries (tenant_id, branch_id, wallet_id, customer_id, entry_kind, amount, job_id,
                    payment_id, business_date, request_key, created_by)
                  select w.tenant_id, 'd1b00000-0000-4000-8000-000000000001', w.id, w.customer_id, %L, %s,
                         (select id from public.jobs where job_number = %L), %L::uuid, current_date, gen_random_uuid(),
                         'd1c00000-0000-4000-8000-000000000002'
                  from public.wallets w where w.customer_id = %L$f$, p_kind, p_amount, p_job, p_payment, p_customer)
$$;

select is((select pay_later_balance_amount from public.wallets where id = (select id from w)), 100.00::numeric(14,2),
  'the fixture charge of 100 is the balance');
select is(pg_temp.err($$insert into public.wallets (tenant_id, customer_id) values ('d1000000-0000-4000-8000-000000000000', 'd1d00000-0000-4000-8000-000000000001')$$),
  '23505', 'one wallet per customer');
insert into public.wallets (tenant_id, customer_id, pay_later_balance_amount) values (:tenant_a, :cust2, 500);
select is((select pay_later_balance_amount from public.wallets where customer_id = :cust2), 0.00::numeric(14,2),
  'a new wallet starts at zero whatever is sent');
select is(pg_temp.err(pg_temp.entry_sql('charge', 50)), '23514', 'with Pay Later switched off, no charge is accepted');
update public.tenant_settings set is_pay_later_on = true where tenant_id = :tenant_a;
select is(pg_temp.err(pg_temp.entry_sql('charge', 900)), 'ok', 'a charge up to the limit is accepted');
select is((select pay_later_balance_amount from public.wallets where id = (select id from w)), 1000.00::numeric(14,2),
  'the balance follows the entries (100 + 900)');
select is(pg_temp.err(pg_temp.entry_sql('charge', 1)), '23514', 'Pay Later above the limit is refused without an override');
select is(pg_temp.err(pg_temp.entry_sql('charge', 1, ', is_over_limit', ', true')), '23514', 'an override needs a reason');
select is(pg_temp.err(pg_temp.entry_sql('charge', 1, ', is_over_limit, override_reason', ', true, ''Regular customer, manager agreed''')),
  'ok', 'with a manager''s reason, a charge above the limit is accepted');
select is(pg_temp.err(pg_temp.entry_sql('settlement', 1002)), '23514', 'paying off more than is owed is refused');
select is(pg_temp.err(pg_temp.entry_sql('settlement', 501)), 'ok', 'a settlement lowers the balance');
select is(pg_temp.err(pg_temp.entry_sql('write_off', 100)), '23514', 'a write-off needs a reason');
select is(pg_temp.err(pg_temp.entry_sql('write_off', 100, ', reason', ', ''Customer passed away''')), 'ok', 'a write-off with a reason');
select is((select pay_later_balance_amount from public.wallets where id = (select id from w)), 400.00::numeric(14,2),
  'balance after 100 + 900 + 1 - 501 - 100');
select is((select sum(signed_amount) from public.wallet_entries where wallet_id = (select id from w)),
          (select pay_later_balance_amount from public.wallets where id = (select id from w)),
  'the balance always equals the sum of the entries');
select is(pg_temp.err($$update public.wallets set pay_later_balance_amount = 0 where id = (select id from w)$$), '42501',
  'a wallet balance cannot be typed, even by the database owner');
select is(pg_temp.err($$update public.wallets set pay_later_limit_amount = 2000 where id = (select id from w)$$), 'ok',
  'the limit can be changed');
select is(pg_temp.err($$delete from public.wallets where id = (select id from w)$$), '42501', 'wallets are never deleted');
select is(pg_temp.err($$update public.wallet_entries set amount = 1 where wallet_id = (select id from w)$$), '42501',
  'wallet entries never change');
-- The company default limit (0) applies to a wallet without its own limit.
-- A job of customer 2, for customer 2's own Pay Later charges.
insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text,
                         stage_id, stage_changed_at, first_entry_by, created_by)
select :tenant_a, :a_branch_parent, :ws_pd, 'PD-990002', :cust2, 'phone', current_date, 'Customer 2 job',
       (select s.id from public.workspace_stages s where s.workspace_id = :ws_pd and s.tag = 'new'), now(), :a_reception, :a_reception;
select is(pg_temp.err(pg_temp.entry_with('charge', 10, :cust2, 'PD-990002', pg_temp.pay('final', 10, null, 'PD-990002'))),
  '23514', 'with the default limit 0, a customer without a limit cannot use Pay Later');
update public.tenant_settings set pay_later_default_limit_amount = 200 where tenant_id = :tenant_a;
select is(pg_temp.err(pg_temp.entry_with('charge', 150, :cust2, 'PD-990002', pg_temp.pay('final', 150, null, 'PD-990002'))),
  'ok', 'a company default limit of 200 allows 150');
select is(pg_temp.err(replace(pg_temp.entry_sql('charge', 10), 'w.id, w.customer_id', 'w.id, ''d1d00000-0000-4000-8000-000000000002''')),
  '23514', 'an entry must be for the wallet''s own customer');
select is(pg_temp.err(pg_temp.entry_with('charge', 10, :cust1, 'LS-000001', pg_temp.pay('final', 10, null, 'PD-900001'))),
  '23514', 'an entry cannot point at a payment of another job');
-- The reviewer's probe: customer 2's wallet, customer 1's job, an advance payment of 200 (a charge
-- of 10, inside customer 2's limit, so only the job and payment rule can refuse it).
select is(pg_temp.err(pg_temp.entry_with('charge', 10, :cust2, 'LS-000001', pg_temp.pay('advance', 200))),
  '23514', 'a charge cannot name another customer''s job');
select is(pg_temp.err(pg_temp.entry_with('settlement', 10, :cust2, null, pg_temp.pay('pay_later_settlement', 10))),
  '23514', 'a settlement cannot use a payment for another customer''s job');
select is(pg_temp.err(pg_temp.entry_with('charge', 10, :cust1, 'LS-000001', pg_temp.pay('advance', 10))),
  '23514', 'a charge cannot point at an advance payment');
select is(pg_temp.err(pg_temp.entry_with('charge', 10, :cust1, 'LS-000001', pg_temp.pay('final', 10, 'cash'))),
  '23514', 'a charge must be a payment in the Pay Later mode');
select is(pg_temp.err(pg_temp.entry_with('charge', 15, :cust1, 'LS-000001', pg_temp.pay('final', 10))),
  '23514', 'a charge must be for the payment''s own amount');
select is(pg_temp.err(pg_temp.entry_with('settlement', 10, :cust1, null, pg_temp.pay('final', 10))),
  '23514', 'a settlement must be a Pay Later settlement payment');
select is(pg_temp.err(pg_temp.entry_with('settlement', 10, :cust1, null, (select payment_id from public.wallet_entries
                                                                           where customer_id = :cust1 and entry_kind = 'charge'
                                                                           order by created_at limit 1))),
  '23505', 'a settlement cannot reuse a charge''s payment');
create temp table twice as select pg_temp.pay('final', 5) as id;
select is(pg_temp.err(pg_temp.entry_with('charge', 5, :cust1, 'LS-000001', (select id from twice))), 'ok',
  'a Pay Later final payment of the customer''s own job is charged');
select is(pg_temp.err(pg_temp.entry_with('charge', 5, :cust1, 'LS-000001', (select id from twice))), '23505',
  'the same payment is never charged twice');
update public.tenant_settings set is_pay_later_on = false, pay_later_default_limit_amount = 0 where tenant_id = :tenant_a;

-- ============================================================================ D. driver pay
create temp table prof as select id from public.payment_profiles where tenant_id = :tenant_a;
select is(pg_temp.err($$insert into public.driver_profile_assignments (tenant_id, profile_id, staff_id)
                        values ('d1000000-0000-4000-8000-000000000000', (select id from prof), 'd1c00000-0000-4000-8000-000000000003')$$),
  '23514', 'a non-driver cannot be assigned to a profile');
select is(pg_temp.err($$insert into public.driver_profile_assignments (tenant_id, profile_id, staff_id)
                        values ('d1000000-0000-4000-8000-000000000000', (select id from prof), 'd1c00000-0000-4000-8000-000000000007')$$),
  'ok', 'a staff member whose role is a driver can be assigned');
insert into public.payment_profiles (id, tenant_id, name) values ('d1f40000-0000-4000-8000-000000000002', :tenant_a, 'Second profile');
select is(pg_temp.err($$insert into public.driver_profile_assignments (tenant_id, profile_id, staff_id)
                        values ('d1000000-0000-4000-8000-000000000000', 'd1f40000-0000-4000-8000-000000000002', 'd1c00000-0000-4000-8000-000000000007')$$),
  '23505', 'a driver has one active profile at a time');
update public.driver_profile_assignments set is_active = false, ended_at = now() where staff_id = :a_field2;
select is(pg_temp.err($$update public.driver_profile_assignments set is_active = true, ended_at = null where staff_id = 'd1c00000-0000-4000-8000-000000000007'$$),
  '42501', 'an ended assignment does not restart');
update public.payment_profiles set is_active = false where id = 'd1f40000-0000-4000-8000-000000000002';
select is(pg_temp.err($$insert into public.driver_profile_assignments (tenant_id, profile_id, staff_id)
                        values ('d1000000-0000-4000-8000-000000000000', 'd1f40000-0000-4000-8000-000000000002', 'd1c00000-0000-4000-8000-000000000007')$$),
  '23514', 'no one is assigned to a paused profile');
select is(pg_temp.err($$insert into public.payment_profile_rules (tenant_id, profile_id, rule_type, minimum_amount, included_km)
                        values ('d1000000-0000-4000-8000-000000000000', (select id from prof), 'distance_minimum', 100, 5)$$),
  '23514', 'a distance rule needs its per-km rate');
select is(pg_temp.err($$insert into public.payment_profile_rules (tenant_id, profile_id, rule_type, from_value, amount, percent)
                        values ('d1000000-0000-4000-8000-000000000000', (select id from prof), 'order_value_band', 0, 10, 5)$$),
  '23514', 'an order-value band pays an amount or a percent, not both');

create temp table pay as select * from public.driver_payouts where tenant_id = :tenant_a;
select ok((select trip_id is not null and job_id is null from pay), 'the fixture payout is for the trip');
select is(pg_temp.err($$insert into public.driver_payouts (tenant_id, branch_id, external_driver_id, trip_id, calculated_amount,
                        business_date, request_key)
                        select tenant_id, branch_id, external_driver_id, trip_id, 50, current_date, gen_random_uuid() from pay$$),
  '23505', 'a trip with two jobs makes one payout line');
select is(pg_temp.err($$insert into public.driver_payouts (tenant_id, branch_id, staff_id, job_id, calculated_amount, status,
                          approved_at, approved_by, business_date, request_key)
                        select 'd1000000-0000-4000-8000-000000000000', branch_id, 'd1c00000-0000-4000-8000-000000000007', id, 50,
                               'approved', now(), 'd1c00000-0000-4000-8000-000000000002', current_date, gen_random_uuid()
                        from public.jobs where job_number = 'PD-900001'$$),
  '23514', 'a payout line cannot be made already approved');
select is(pg_temp.err($$insert into public.driver_payouts (tenant_id, branch_id, staff_id, job_id, calculated_amount, business_date,
                          request_key)
                        select 'd1000000-0000-4000-8000-000000000000', branch_id, 'd1c00000-0000-4000-8000-000000000003', id, 50,
                               current_date, gen_random_uuid()
                        from public.jobs where job_number = 'PD-900001'$$),
  '23514', 'only drivers have payout lines');
select is(pg_temp.err($$update public.driver_payouts set override_amount = 150 where id = (select id from pay)$$), '23514',
  'an override needs a reason');
update public.driver_payouts set override_amount = 150, override_reason = 'Driver stated a different rate', tip_amount = 20
where id = (select id from pay);
select is((select payout_amount from public.driver_payouts where id = (select id from pay)), 170.00::numeric(14,2),
  'payout = override (else calculation) + tips passed through');
select is(pg_temp.err($$update public.driver_payouts set status = 'settled', settled_at = now(), settled_by = 'd1c00000-0000-4000-8000-000000000004',
                        approved_at = now(), approved_by = 'd1c00000-0000-4000-8000-000000000002' where id = (select id from pay)$$),
  '42501', 'a payout cannot jump from Calculated to Settled');
select is(pg_temp.err($$update public.driver_payouts set status = 'approved', approved_at = now(), approved_by = 'd1c00000-0000-4000-8000-000000000002'
                        where id = (select id from pay)$$), 'ok', 'Calculated to Approved');
select is(pg_temp.err($$update public.driver_payouts set override_amount = 10 where id = (select id from pay)$$), '42501',
  'the amount cannot change after approval');
select is(pg_temp.err($$update public.driver_payouts set calculated_amount = 1 where id = (select id from pay)$$), '42501',
  'the calculation never changes');
select is(pg_temp.err($$update public.driver_payouts set status = 'settled', settled_at = now(), settled_by = 'd1c00000-0000-4000-8000-000000000004'
                        where id = (select id from pay)$$), 'ok', 'Approved to Settled');
select is(pg_temp.err($$update public.driver_payouts set status = 'approved', settled_at = null, settled_by = null where id = (select id from pay)$$),
  '42501', 'a settled line never changes');
select is(pg_temp.err($$delete from public.driver_payouts where id = (select id from pay)$$), '42501', 'payout lines are never deleted');
select is(pg_temp.err($$insert into public.driver_payouts (tenant_id, branch_id, line_kind, external_driver_id, calculated_amount,
                        corrects_payout_id, reason, business_date, request_key)
                        select tenant_id, branch_id, 'correction', external_driver_id, -20, id, 'Paid 20 too much',
                               current_date, gen_random_uuid() from pay$$),
  'ok', 'a settled line is changed by a correction line');

-- ============================================================================ E. leads, follow-ups, downloads, reconciliation
select is(pg_temp.err($$insert into public.leads (tenant_id, branch_id, owner_staff_id, mobile) values
                        ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', 'd1c00000-0000-4000-8000-000000000003', '9700000001')$$),
  '23505', 'a mobile already an open lead cannot be a second open lead');
update public.leads set status = 'closed_invalid' where tenant_id = :tenant_a and mobile = '+919700000001';
select is(pg_temp.err($$insert into public.leads (tenant_id, branch_id, owner_staff_id, mobile) values
                        ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', 'd1c00000-0000-4000-8000-000000000003', '9700000001')$$),
  'ok', 'after the lead is closed, the mobile can be a lead again');
select is(pg_temp.err($$update public.leads set status = 'closed_unreachable' where tenant_id = 'd1000000-0000-4000-8000-000000000000' and mobile = '+919700000001' and status = 'new'$$),
  '23514', 'a lead closes as unreachable only after 5 unanswered calls');
select is(pg_temp.err($$update public.leads set status = 'converted' where tenant_id = 'd1000000-0000-4000-8000-000000000000' and mobile = '+919700000001' and status = 'new'$$),
  '23514', 'a converted lead links to its job');
select is(pg_temp.err($$delete from public.leads where tenant_id = 'd1000000-0000-4000-8000-000000000000'$$), '42501', 'leads are never deleted');
select is(pg_temp.err($$insert into public.lead_calls (tenant_id, branch_id, outcome, request_key, created_by)
                        values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', 'no_answer',
                                gen_random_uuid(), 'd1c00000-0000-4000-8000-000000000003')$$),
  '23514', 'a call belongs to a lead or a follow-up item');
select is(pg_temp.err($$insert into public.lead_calls (tenant_id, branch_id, lead_id, outcome, request_key, created_by)
                        select tenant_id, branch_id, id, 'interested_later', gen_random_uuid(), owner_staff_id from public.leads
                        where tenant_id = 'd1000000-0000-4000-8000-000000000000' and status = 'new' limit 1$$),
  '23514', '"Call later" needs the next call time');

create temp table item as select * from public.follow_up_items where tenant_id = :tenant_a;
select is(pg_temp.err($$insert into public.follow_up_items (tenant_id, branch_id, kind, customer_id, recurring_plan_id, due_at, dedupe_key)
                        select tenant_id, branch_id, kind, customer_id, recurring_plan_id, now(), dedupe_key from item$$),
  '23505', 'the scheduled run cannot add the same item twice');
update public.follow_up_items set status = 'done', done_at = now(), done_by = :a_reception, outcome = 'confirmed' where id = (select id from item);
select is(pg_temp.err($$update public.follow_up_items set status = 'open', done_at = null, done_by = null where id = (select id from item)$$),
  '42501', 'a finished follow-up item stays finished');
select is(pg_temp.err($$delete from public.follow_up_items where id = (select id from item)$$), '42501', 'follow-up items are never deleted');

create temp table ex as select * from public.export_jobs where tenant_id = :tenant_a;
select is(pg_temp.err($$update public.export_jobs set status = 'ready' where id = (select id from ex)$$), '42501',
  'a download goes through Preparing before Ready');
update public.export_jobs set status = 'preparing' where id = (select id from ex);
select is(pg_temp.err($$update public.export_jobs set status = 'ready', storage_path = 'exports/fixture/jobs.csv', ready_at = now(),
                        expires_at = now() + interval '25 hours' where id = (select id from ex)$$),
  '23514', 'a download link is valid at most 24 hours');
select is(pg_temp.err($$update public.export_jobs set status = 'ready', storage_path = 'exports/fixture/jobs.csv', ready_at = now(),
                        expires_at = now() + interval '24 hours' where id = (select id from ex)$$), 'ok', 'Preparing to Ready');
select is(pg_temp.err($$update public.export_jobs set report_key = 'pay_later_list' where id = (select id from ex)$$), '42501',
  'a download request cannot change what it asked for');
select is(pg_temp.err($$delete from public.export_jobs$$), '42501', 'download records are never deleted');
select is(pg_temp.err($$insert into public.export_jobs (tenant_id, kind, file_format, request_key, created_by)
                        values ('d1000000-0000-4000-8000-000000000000', 'owner_full_download', 'csv', gen_random_uuid(),
                                'd1c00000-0000-4000-8000-000000000001')$$),
  '23514', 'the Owner full download is a zip');

select is(pg_temp.err($$update public.reconciliation_uploads set row_count = 0$$), '42501', 'reconciliation runs never change');
select is(pg_temp.err($$delete from public.reconciliation_uploads$$), '42501', 'reconciliation runs are never deleted');
select isnt(pg_temp.err($$truncate public.reconciliation_uploads$$), 'ok', 'reconciliation runs cannot be truncated');

-- ============================================================================ F. who reads what
-- A lead owned by field staff 1 (section 4.6: field staff with leads see only their own).
insert into public.leads (tenant_id, branch_id, owner_staff_id, mobile, name) values (:tenant_a, :a_branch_parent, :a_field1, '9700000055', 'Field lead');
select is(pg_temp.count_as(:a_field1, 'select 1 from public.leads'), 1::bigint, 'field staff see only their own leads');
select is(pg_temp.count_as(:a_reception, 'select 1 from public.leads'), 1::bigint,
  'a receptionist sees only the lead assigned to them, not the branch''s other leads');
select is(pg_temp.count_as(:a_manager, 'select 1 from public.leads where tenant_id = ''d1000000-0000-4000-8000-000000000000'''),
          (select count(*) from public.leads where tenant_id = :tenant_a), 'the branch manager sees all leads of their branches');
select is(pg_temp.count_as(:a_field1, 'select 1 from public.lead_calls'), 0::bigint, 'field staff do not see calls on other people''s leads');
select is(pg_temp.count_as(:a_manager, 'select 1 from public.lead_calls'), 1::bigint, 'the branch manager sees the calls of the branch''s leads');

select is(pg_temp.count_as(:a_reception, 'select 1 from public.follow_up_items'), 1::bigint, 'the desk sees the branch''s follow-up items');
select is(pg_temp.count_as(:a_field1, 'select 1 from public.follow_up_items'), 0::bigint, 'field staff do not see the desk''s follow-up items');
insert into public.follow_up_items (tenant_id, branch_id, kind, customer_id, assigned_staff_id, due_at, dedupe_key)
values (:tenant_a, :a_branch_parent, 'next_step_call', :cust1, :a_field1, now(), 'next-step-test');
select is(pg_temp.count_as(:a_field1, 'select 1 from public.follow_up_items'), 1::bigint, 'field staff see items assigned to them');
-- A win-back call shows only where the person works the calls, also when it names them (docs/win-back-and-scorecards.md section 2).
insert into public.follow_up_items (tenant_id, branch_id, kind, customer_id, assigned_staff_id, due_at, dedupe_key)
values (:tenant_a, :a_branch_parent, 'win_back', :cust1, :a_field1, now(), 'win-back-test');
select is(pg_temp.count_as(:a_field1, 'select 1 from public.follow_up_items'), 1::bigint, 'but not a win-back call');

select is(pg_temp.count_as(:a_reception, 'select 1 from public.recurring_plans'),
          (select count(*) from public.recurring_plans where tenant_id = :tenant_a), 'the desk sees the branch''s plans');
select is(pg_temp.count_as(:a_field1, 'select 1 from public.recurring_plans'), 0::bigint, 'field staff do not see plans');
select is(pg_temp.count_as(:a_field1, 'select 1 from public.recurring_plan_changes'), 0::bigint, 'field staff do not see plan changes');

select is(pg_temp.count_as(:a_reception, 'select 1 from public.wallets'), 2::bigint, 'the desk sees wallets (Customer 360, final payment)');
select is(pg_temp.count_as(:a_field1, 'select 1 from public.wallets'), 0::bigint, 'field staff do not read wallets');
select is(pg_temp.count_as(:a_field1, 'select 1 from public.wallet_entries'), 0::bigint, 'field staff do not read wallet entries');
select is(pg_temp.count_as(:a_cashier, 'select 1 from public.wallet_entries where tenant_id = ''d1000000-0000-4000-8000-000000000000'''),
          (select count(*) from public.wallet_entries where tenant_id = :tenant_a), 'the cashier reads wallet entries');

select is(pg_temp.count_as(:a_cashier, 'select 1 from public.payment_profiles'), 2::bigint, 'the cashier (settles driver pay) reads profiles');
select is(pg_temp.count_as(:a_reception, 'select 1 from public.payment_profiles'), 0::bigint, 'a receptionist does not read profiles');
-- A staff driver's payout line (field staff 2 drives) next to the external driver's lines.
insert into public.driver_payouts (tenant_id, branch_id, staff_id, job_id, calculated_amount, business_date, request_key)
select :tenant_a, j.branch_id, :a_field2, j.id, 80, current_date, gen_random_uuid()
from public.jobs j where j.tenant_id = :tenant_a and j.trip_id is null
  and not exists (select 1 from public.driver_payouts d where d.job_id = j.id)
order by j.created_at limit 1;
select is(pg_temp.count_as(:a_reception, 'select 1 from public.driver_payouts'), 2::bigint,
  'the desk that dispatches sees the external drivers'' payout lines of its branch');
select is(pg_temp.count_as(:a_reception, 'select 1 from public.driver_payouts where staff_id is not null'), 0::bigint,
  'the desk never sees a staff driver''s pay (section 8.1: OW, BM, CA only)');
select is(pg_temp.count_as(:a_cashier, 'select 1 from public.driver_payouts where staff_id is not null'), 1::bigint,
  'the cashier (settles driver pay) sees staff drivers'' lines');
select is(pg_temp.count_as(:a_field2, 'select 1 from public.driver_payouts'), 1::bigint, 'a staff driver sees only their own line');
select is(pg_temp.count_as(:a_verifier, 'select 1 from public.driver_payouts'), 0::bigint, 'a verifier does not see payout lines');
select is(pg_temp.count_as(:a_field2, 'select 1 from public.driver_profile_assignments'), 1::bigint,
  'a driver sees their own profile assignment');

update public.saved_reports set shared_role_ids = array[(select role_id from public.staff_profiles where id = :a_cashier),
                                                        (select role_id from public.staff_profiles where id = :a_reception)]
where tenant_id = :tenant_a;
select is(pg_temp.count_as(:a_cashier, 'select 1 from public.saved_reports'), 1::bigint, 'a report shared with the cashier role is seen by a cashier');
select is(pg_temp.count_as(:a_reception, 'select 1 from public.saved_reports'), 0::bigint,
  'a role without report permission does not see a report shared with it');

select is(pg_temp.count_as(:a_cashier, 'select 1 from public.reconciliation_rows'), 1::bigint, 'reconciliation users see the branch''s results');
select is(pg_temp.count_as(:a_reception, 'select 1 from public.reconciliation_uploads'), 0::bigint, 'a receptionist does not see reconciliation runs');
select is(pg_temp.count_as(:a_manager, 'select 1 from public.export_jobs'), 0::bigint, 'downloads are seen only by the person who asked');
select is(pg_temp.count_as(:a_owner, 'select 1 from public.export_jobs'), 1::bigint, 'the person who asked sees their download');

select is(pg_temp.count_as(:a_reception, 'select 1 from public.branch_hours'), 7::bigint, 'a receptionist reads the hours of their branch');
select is(pg_temp.count_as(:a_field1, 'select 1 from public.next_step_rules'), 1::bigint, 'every staff member reads the next-step rules');

-- Nobody writes directly, not even the Owner: changes come only through the step actions.
select is(pg_temp.err_as(:a_owner, $$insert into public.leads (tenant_id, branch_id, owner_staff_id, mobile)
                                     values ('d1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001',
                                             'd1c00000-0000-4000-8000-000000000001', '9700000077')$$),
  '42501', 'the Owner cannot insert a lead directly');
select is(pg_temp.err_as(:a_owner, $$update public.scorecard_settings set is_public_leaderboard = true$$), '42501',
  'the Owner cannot change a setting directly');
select is(pg_temp.err_as(:a_owner, $$update public.wallets set pay_later_limit_amount = 5$$), '42501',
  'the Owner cannot change a limit directly');

-- Review fixes: a recurring job always has its plan; declined next-step offers; Owner-only actions.
select is((select count(*)::int from pg_constraint where conname = 'jobs_recurring_link_check'
           and pg_get_constraintdef(oid) like '%(order_source = ''recurring''::text) = (recurring_plan_id IS NOT NULL)%'), 1,
  'a job with the source Recurring always names its plan');
create temp table nsr as select id, workspace_id from public.next_step_rules where tenant_id = :tenant_a;
create function pg_temp.answer_sql(p_answer text, p_extra_cols text, p_extra_vals text) returns text
language sql as $$
  select format($f$insert into public.next_step_answers (tenant_id, branch_id, rule_id, customer_id, answer, request_key, created_by %s)
                  select 'd1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', id,
                         'd1d00000-0000-4000-8000-000000000001', %L, gen_random_uuid(), 'd1c00000-0000-4000-8000-000000000003' %s
                  from nsr$f$, p_extra_cols, p_answer, p_extra_vals)
$$;
select is(pg_temp.err(pg_temp.answer_sql('customer_declined', ', workspace_id', ', workspace_id')), '23514',
  '"Customer declined" needs a reason');
select is(pg_temp.err(pg_temp.answer_sql('customer_declined', ', declined_reason', ', ''price''')), '23514',
  '"Customer declined" names the workspace offered');
select is(pg_temp.err(pg_temp.answer_sql('customer_declined', ', workspace_id, declined_reason', ', workspace_id, ''other''')), '23514',
  'the reason Other needs its text');
select is(pg_temp.err(pg_temp.answer_sql('done', ', call_back_on', ', current_date + 30')), '23514',
  'a call-back date belongs only to a declined offer');
select is(pg_temp.err(pg_temp.answer_sql('customer_declined', ', workspace_id, declined_reason, call_back_on',
                                         ', workspace_id, ''prefers_to_call'', current_date + 30')), 'ok',
  'a declined offer keeps the workspace, reason and call-back date (Declined recurring list)');
select is((select count(*)::int from public.permission_keys where key in ('money.write_off_pay_later', 'earnings.leaver_override')), 0,
  'write-off and the leaver override are Owner-only, never keys a role could be given');

-- ============================================================================ G. earnings
-- The fixture line of tenant A (field staff 2, approved, 25) already has a decided dispute, and a line can
-- be disputed once (DL-6201), so the checks use a second line of the same person.
select is(pg_temp.err($$insert into public.incentive_disputes (tenant_id, branch_id, line_id, staff_id, reason, old_amount, request_key)
                        select tenant_id, branch_id, id, staff_id, 'Once more', amount, gen_random_uuid()
                        from public.incentive_lines where rule_id = 'd1e80000-0000-4000-8000-000000000001'$$),
  '23505', 'a line whose dispute was decided cannot be disputed again');
insert into public.incentive_lines (tenant_id, branch_id, workspace_id, job_id, rule_id, staff_id, line_kind, amount, status, earned_on, decided_at)
select tenant_id, branch_id, workspace_id, job_id, rule_id, staff_id, 'correction', 30, 'approved', earned_on, now()
from public.incentive_lines where rule_id = 'd1e80000-0000-4000-8000-000000000001';
create temp table ln as select * from public.incentive_lines where rule_id = 'd1e80000-0000-4000-8000-000000000001' and amount = 30;
grant select on ln to authenticated;
select is(pg_temp.err($$insert into public.incentive_disputes (tenant_id, branch_id, line_id, staff_id, reason, old_amount, request_key)
                        select tenant_id, branch_id, id, staff_id, 'Wrong', amount + 1, gen_random_uuid() from ln$$),
  '23514', 'a dispute keeps the line''s own amount as the old value');
select is(pg_temp.err($$insert into public.incentive_disputes (tenant_id, branch_id, line_id, staff_id, reason, old_amount, request_key)
                        select tenant_id, branch_id, id, 'd1c00000-0000-4000-8000-000000000001', 'Wrong', amount, gen_random_uuid() from ln$$),
  '23514', 'a dispute is raised only for the line''s own person');
select is(pg_temp.err($$insert into public.incentive_disputes (tenant_id, branch_id, line_id, staff_id, reason, old_amount, request_key)
                        select tenant_id, branch_id, id, staff_id, 'Should be 40', amount, gen_random_uuid() from ln$$),
  'ok', 'the line''s person disputes an approved line');
select is(pg_temp.err($$insert into public.incentive_disputes (tenant_id, branch_id, line_id, staff_id, reason, old_amount, request_key)
                        select tenant_id, branch_id, id, staff_id, 'Again', amount, gen_random_uuid() from ln$$),
  '23505', 'one dispute per line');
select is(pg_temp.err($$update public.incentive_lines set status = 'settled', settled_at = now(),
                        settled_by = 'd1c00000-0000-4000-8000-000000000001' where id = (select id from ln)$$),
  '23514', 'a disputed line cannot be settled until the dispute is decided');
create temp table dp as select * from public.incentive_disputes where line_id = (select id from ln) and status = 'open';
select is(pg_temp.err($$update public.incentive_disputes set reason = 'Changed my mind' where id = (select id from dp)$$),
  '42501', 'what a dispute is about never changes');
select is(pg_temp.err($$update public.incentive_disputes set status = 'changed', new_amount = 40, decided_at = now(),
                        decided_by = 'd1c00000-0000-4000-8000-000000000001' where id = (select id from dp)$$),
  '23514', 'changing the amount needs a reason');
select is(pg_temp.err($$update public.incentive_disputes set status = 'kept', new_amount = 40, decided_at = now(),
                        decided_by = 'd1c00000-0000-4000-8000-000000000001' where id = (select id from dp)$$),
  '23514', 'only a "changed" decision carries a new amount');
select is(pg_temp.err($$update public.incentive_disputes set status = 'changed', new_amount = 40, decision_note = 'Two visits',
                        decided_at = now(), decided_by = 'd1c00000-0000-4000-8000-000000000001' where id = (select id from dp)$$),
  'ok', 'the approver changes the amount with a reason');
select is(pg_temp.err($$update public.incentive_disputes set status = 'rejected', new_amount = null where id = (select id from dp)$$),
  '42501', 'a decided dispute never changes');
select is(pg_temp.err($$delete from public.incentive_disputes$$), '42501', 'disputes are never deleted');
select isnt(pg_temp.err($$truncate public.incentive_disputes$$), 'ok', 'disputes cannot be truncated');
select is(pg_temp.err($$update public.incentive_lines set status = 'settled', settled_at = now(),
                        settled_by = 'd1c00000-0000-4000-8000-000000000001' where id = (select id from ln)$$),
  'ok', 'once decided, the line can be settled');
select is(pg_temp.err($$insert into public.incentive_disputes (tenant_id, branch_id, line_id, staff_id, reason, old_amount, request_key)
                        select tenant_id, branch_id, id, staff_id, 'Late', amount, gen_random_uuid() from ln$$),
  '23514', 'a settled line cannot be disputed');

create temp table pl as select * from public.recurring_plans where tenant_id = :tenant_a and needs_text = 'Fixture monthly order';
select is(pg_temp.err($$insert into public.recurring_incentive_overrides (tenant_id, branch_id, plan_id, original_signer_staff_id,
                          pay_to_staff_id, ends_on, reason, request_key)
                        select tenant_id, branch_id, id, signed_by_staff_id, signed_by_staff_id, ends_on + 1, 'Too long',
                               gen_random_uuid() from pl$$),
  '23514', 'a leaver override never pays past the plan''s end date');
select is(pg_temp.err($$insert into public.recurring_incentive_overrides (tenant_id, branch_id, plan_id, original_signer_staff_id,
                          pay_to_staff_id, ends_on, reason, request_key)
                        select tenant_id, branch_id, id, 'd1c00000-0000-4000-8000-000000000006', signed_by_staff_id, ends_on,
                               'Wrong signer', gen_random_uuid() from pl$$),
  '23514', 'a leaver override names the plan''s own signer');
select is(pg_temp.err($$insert into public.recurring_incentive_overrides (tenant_id, branch_id, plan_id, original_signer_staff_id,
                          pay_to_staff_id, ends_on, reason, request_key)
                        select tenant_id, branch_id, id, signed_by_staff_id, signed_by_staff_id, ends_on, 'Second',
                               gen_random_uuid() from pl$$),
  '23505', 'one leaver override per plan, given once');
select is(pg_temp.err($$update public.recurring_incentive_overrides set ends_on = current_date$$), '42501',
  'a leaver override never changes');
select is(pg_temp.err($$delete from public.recurring_incentive_overrides$$), '42501', 'a leaver override is never deleted');

select is(pg_temp.count_as(:a_field2, 'select 1 from public.incentive_disputes'), 2::bigint, 'staff see their own disputes');
select is(pg_temp.count_as(:a_field1, 'select 1 from public.incentive_disputes'), 0::bigint, 'staff do not see other people''s disputes');
select is(pg_temp.count_as(:a_manager, 'select 1 from public.incentive_disputes'),
          (select count(*) from public.incentive_disputes where tenant_id = :tenant_a),
  'the branch manager (approves incentives) sees the branch''s disputes');
select is(pg_temp.count_as(:a_reception, 'select 1 from public.incentive_disputes'), 0::bigint, 'a receptionist does not see disputes');
select is(pg_temp.count_as(:a_field1, 'select 1 from public.recurring_incentive_overrides'), 0::bigint,
  'field staff do not see leaver overrides');

select * from finish();
rollback;
