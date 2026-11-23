-- Incentive calculator (cards TC-P3M12-01 to 04, DL-1100 to DL-1110): who sees which plans, the
-- month's arithmetic, that the preview equals what the real run pays, the company switch, the
-- server-only door, two-tenant separation, and that a preview changes nothing.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set ws_iv '''d1a00000-0000-4000-8000-000000000003'''
\set ws_td '''e2a00000-0000-4000-8000-000000000001'''

-- One action through a server door as the server calls it: 'ok', or the rule key (HINT), else the code.
create function pg_temp.door(p_user uuid, p_fn text, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    execute format('select public.%I(%L, %L::inet, %L, %L::jsonb)', p_fn, v_session, '198.51.100.77', p_action, p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    perform app.set_visitor_ip(null);
    return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return 'ok';
end;
$$;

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

create function pg_temp.read_try(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v_hint text; v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return case when v_hint ~ '^[a-z_]+(,[a-z_]+)*$' then v_hint else v_state end;
  end;
  perform set_config('role', 'none', true);
  return 'ok';
end;
$$;

create function pg_temp.as_role(p_user uuid, p_role text, p_sql text) returns text
language plpgsql as $$
declare v_state text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', p_role, true);
  begin
    execute p_sql;
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    perform set_config('role', 'none', true);
    return v_state;
  end;
  perform set_config('role', 'none', true);
  return 'ok';
end;
$$;

-- A rule saved by the Owner through the earnings door (its rules are tested in 88).
create function pg_temp.rule(p_args jsonb) returns uuid
language plpgsql as $$
declare v jsonb; v_session uuid;
begin
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  v := public.earnings_action(v_session, '198.51.100.77'::inet, 'save_rule',
         jsonb_build_object('active_from', (current_date - 40)::text) || p_args);
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return (v -> 'data' ->> 'rule_id')::uuid;
end;
$$;

create function pg_temp.stage(p_ws uuid, p_tag text) returns uuid
language sql as $$ select id from public.workspace_stages where workspace_id = p_ws and tag = p_tag $$;

-- A job done by one person alone, invoiced at an amount and completed now (as 88 loads them).
create function pg_temp.solo_job(p_ws uuid, p_number text, p_staff uuid, p_amount numeric,
                                 p_branch uuid default 'd1b00000-0000-4000-8000-000000000001') returns uuid
language plpgsql as $$
declare v_id uuid; v_tenant uuid;
begin
  select tenant_id into v_tenant from public.workspaces where id = p_ws;
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on,
                           needs_text, stage_id, stage_changed_at, first_entry_by, created_by)
  values (v_tenant, p_branch, p_ws, p_number,
          (select c.id from public.customers c where c.tenant_id = v_tenant order by c.created_at limit 1),
          'phone', current_date, 'Calculator test job', pg_temp.stage(p_ws, 'new'), now(),
          'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003')
  returning id into v_id;
  insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, is_lead_worker, created_by)
  values (v_tenant, v_id, p_staff, 'assigned', false, 'd1c00000-0000-4000-8000-000000000003');
  insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount, business_date,
                                   request_key, created_by)
  values (v_tenant, p_branch, v_id, v_id, 'invoice', 'C-' || p_number, p_amount, current_date,
          gen_random_uuid(), 'd1c00000-0000-4000-8000-000000000003');
  update public.jobs set stage_id = pg_temp.stage(p_ws, 'completed'), stage_changed_at = now(),
                         completed_at = now(), completed_by = 'd1c00000-0000-4000-8000-000000000002'
  where id = v_id;
  return v_id;
end;
$$;

-- The plans a person's options list (rule names, sorted), across departments.
create function pg_temp.plan_names(p_user uuid) returns text
language sql as $$
  select coalesce(string_agg(distinct p ->> 'name', ', ' order by p ->> 'name'), '')
  from jsonb_array_elements(coalesce(pg_temp.read_as(p_user, 'select public.incentive_calculator_options()') -> 'departments', '[]')) d,
       jsonb_array_elements(d -> 'plans') p
$$;

update public.staff_profiles set is_incentive_approval_needed = false where tenant_id = :tenant_a;

-- ======================================================================== rights and the door
select is(pg_temp.as_role(:a_owner, 'authenticated',
  format($$select public.incentive_calculator_action(%L, '1.2.3.4', 'save_settings', '{"is_on": false}')$$, gen_random_uuid())),
  '42501', 'signed-in users cannot call the calculator door (server only)');
select is(pg_temp.as_role(:a_owner, 'anon', 'select public.incentive_calculator_options()'), '42501',
  'signed-out visitors cannot read the calculator');
select is_empty($$
  select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'app' and p.proname like 'incentive_calc%'
    and (has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute'))
$$, 'the calculator''s inner functions are not callable by users');
select ok(not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                      where n.nspname = 'public' and p.proname in ('incentive_calculator_options', 'incentive_calculator')
                        and p.provolatile = 'v'),
  'the calculator reads are not volatile: they cannot change data');

-- ======================================================================== the plans
\set field_role '(select id from public.roles where tenant_id = ''d1000000-0000-4000-8000-000000000000'' and base_key = ''field_staff'')'
select pg_temp.rule(jsonb_build_object('rule_name', 'Flat delivery', 'workspace_ids', jsonb_build_array(:ws_pd),
                                       'basis', 'flat_per_job', 'flat_amount', '50')) as r_flat \gset
select pg_temp.rule(jsonb_build_object('rule_name', 'Lab levels', 'workspace_ids', jsonb_build_array(:ws_ls),
  'is_all_roles', false, 'role_ids', jsonb_build_array(:field_role),
  'basis', 'tiered', 'tier_measure', 'jobs_this_month', 'tiers', jsonb_build_array(
    jsonb_build_object('from_value', '1', 'to_value', '10', 'tier_amount', '20'),
    jsonb_build_object('from_value', '11', 'to_value', '20', 'tier_amount', '40'),
    jsonb_build_object('from_value', '21', 'tier_amount', '60')))) as r_tier \gset
select pg_temp.rule(jsonb_build_object('rule_name', 'Child branch injections', 'workspace_ids', jsonb_build_array(:ws_iv),
  'is_all_branches', false, 'branch_ids', jsonb_build_array(:a_branch_child),
  'basis', 'percent_of_sales', 'percent', '10')) as r_pct \gset
select pg_temp.rule(jsonb_build_object('rule_name', 'Lab sales levels', 'workspace_ids', jsonb_build_array(:ws_ls),
  'is_all_roles', false, 'role_ids', jsonb_build_array(:field_role),
  'basis', 'tiered', 'tier_measure', 'sales_this_month', 'tiers', jsonb_build_array(
    jsonb_build_object('from_value', '0', 'to_value', '9999.99', 'tier_percent', '5'),
    jsonb_build_object('from_value', '10000', 'tier_percent', '8')))) as r_sales \gset
select pg_temp.rule(jsonb_build_object('rule_name', 'Paused plan', 'workspace_ids', jsonb_build_array(:ws_pd),
  'basis', 'flat_per_job', 'flat_amount', '5', 'is_active', false)) as r_paused \gset
select pg_temp.rule(jsonb_build_object('rule_name', 'Future plan', 'workspace_ids', jsonb_build_array(:ws_pd),
  'basis', 'flat_per_job', 'flat_amount', '5', 'active_from', (current_date + 5)::text)) as r_future \gset

select is(pg_temp.plan_names(:a_field1), 'Child branch injections, Flat delivery, Lab levels, Lab sales levels',
  'a field person sees the current plans that cover their role and branches');
select is(pg_temp.plan_names(:a_reception), 'Flat delivery',
  'a receptionist sees neither field-only plans nor a plan of a branch they are not in');
select is(pg_temp.plan_names(:a_owner), 'Child branch injections, Flat delivery, Lab levels, Lab sales levels',
  'the Owner (rule manager) may preview every current plan; paused and future plans are not listed');
select is(pg_temp.read_as(:a_owner, 'select public.incentive_calculator_options()') -> 'departments' -> 0 -> 'name',
  '"Pharmacy delivery"'::jsonb, 'plans are grouped by department (workspace)');

-- A manager previewing a plan that is not theirs gets no person's numbers.
select is(pg_temp.read_as(:a_owner, format($$select p from jsonb_array_elements(public.incentive_calculator_options() -> 'departments') d,
                                                  jsonb_array_elements(d -> 'plans') p where p ->> 'rule_id' = %L$$, :'r_tier'))
          - array['rule_id', 'tiers', 'name', 'basis', 'percent', 'flat_amount', 'tier_measure', 'who_earns', 'needs_sale'],
  '{"is_mine": false, "avg_sale": null, "recent_jobs": null, "jobs_this_month": null}'::jsonb,
  'a plan that is not the Owner''s own shows no person''s month or average');

-- Refusals.
select is(pg_temp.read_try(:a_reception, format('select public.incentive_calculator(%L, %L)', :'r_tier', :ws_ls)),
  'plan_not_found', 'a person cannot preview a plan that does not cover them');
select is(pg_temp.read_try(:a_field1, format('select public.incentive_calculator(%L, %L)', :'r_paused', :ws_pd)),
  'plan_not_found', 'a paused plan cannot be previewed');
select is(pg_temp.read_try(:a_field1, format('select public.incentive_calculator(%L, %L)', :'r_future', :ws_pd)),
  'plan_not_found', 'a plan that has not started cannot be previewed');
select is(pg_temp.read_try(:a_field1, format('select public.incentive_calculator(%L, %L)', :'r_flat', :ws_ls)),
  'plan_not_found', 'a plan is previewed only in one of its own departments');
select is(pg_temp.read_try(:a_field1, format('select public.incentive_calculator(%L, %L, %L)', :'r_pct', :ws_iv, 'abc')),
  'amount_invalid', 'a typed average sale must be a number');

-- Two tenants: the other company sees none of these plans and cannot preview them by id.
select is(pg_temp.plan_names(:b_field), '', 'another company''s field person sees none of this company''s plans');
select is(pg_temp.plan_names(:b_owner), '', 'another company''s Owner sees none of this company''s plans');
select is(pg_temp.read_try(:b_owner, format('select public.incentive_calculator(%L, %L)', :'r_flat', :ws_pd)),
  'plan_not_found', 'another company''s Owner cannot preview this company''s plan by its id');
select is(pg_temp.read_try(:b_field, format('select public.incentive_calculator(%L, %L)', :'r_tier', :ws_ls)),
  'plan_not_found', 'another company''s field person cannot preview this company''s plan by its id');

-- ======================================================================== the arithmetic
select is(pg_temp.read_as(:a_field1, format('select public.incentive_calculator(%L, %L)', :'r_tier', :ws_ls)) -> 'curve' -> 25,
  '900.00'::jsonb, 'tiers by jobs: 25 jobs = 10 x 20 + 10 x 40 + 5 x 60');
select is(pg_temp.read_as(:a_field1, format('select public.incentive_calculator(%L, %L)', :'r_tier', :ws_ls)) -> 'levels',
  '[{"tier": 1, "per_job": 20.00, "from_job": 1}, {"tier": 2, "per_job": 40.00, "from_job": 11},
    {"tier": 3, "per_job": 60.00, "from_job": 21}]'::jsonb, 'each level and where it starts');
select is(pg_temp.read_as(:a_field1, format('select public.incentive_calculator(%L, %L)', :'r_tier', :ws_ls)) -> 'max',
  '40'::jsonb, 'the slider reaches well past where the top level starts (21 x 1.5, rounded up to 10)');
select is(pg_temp.read_as(:a_field1, format('select public.incentive_calculator(%L, %L)', :'r_flat', :ws_pd)) -> 'curve' -> 7,
  '350'::jsonb, 'flat per job: 7 jobs = 7 x 50');
select is(pg_temp.read_as(:a_field1, format('select public.incentive_calculator(%L, %L, %L)', :'r_flat', :ws_pd, '999')) -> 'avg_sale',
  '0'::jsonb, 'a flat plan ignores the average sale');
select is(pg_temp.read_as(:a_field1, format('select public.incentive_calculator(%L, %L, %L)', :'r_pct', :ws_iv, '1500')) -> 'curve' -> 3,
  '450.00'::jsonb, 'percent of sales: 3 jobs of 1,500 at 10%');
select is(pg_temp.read_as(:a_field1, format('select public.incentive_calculator(%L, %L, %L)', :'r_sales', :ws_ls, '2000')) -> 'curve' -> 5,
  '560.00'::jsonb, 'tiers by sales: jobs 1 to 4 at 5% of 2,000, the 5th reaches 10,000 and pays 8%');
select is(pg_temp.read_as(:a_field1, format('select public.incentive_calculator(%L, %L, %L)', :'r_sales', :ws_ls, '2000')) -> 'max',
  '30'::jsonb, 'tiers by sales: the slider top uses the average sale');
select is(jsonb_array_length(pg_temp.read_as(:a_field1, format('select public.incentive_calculator(%L, %L)', :'r_tier', :ws_ls)) -> 'curve'),
  41, 'the running total covers 0 to the slider top');

-- ======================================================================== preview = real payout
select is(pg_temp.read_as(:a_field1, format('select public.incentive_calculator(%L, %L)', :'r_tier', :ws_ls)) -> 'jobs_this_month',
  '0'::jsonb, 'before: no Lab jobs this month');
select pg_temp.read_as(:a_field1, format('select public.incentive_calculator(%L, %L)', :'r_tier', :ws_ls)) -> 'curve' -> 12 as preview_12 \gset
select pg_temp.read_as(:a_field1, format('select public.incentive_calculator(%L, %L, %L)', :'r_sales', :ws_ls, '1000')) -> 'curve' -> 12 as preview_sales_12 \gset
select count(*) from (select pg_temp.solo_job(:ws_ls, 'LS-99' || lpad(g::text, 4, '0'), :a_field1, 1000) from generate_series(1, 12) g) x;

select is((select sum(amount) from public.incentive_lines where rule_id = :'r_tier' and staff_id = :a_field1 and status <> 'rejected'),
  (:'preview_12')::numeric, 'the preview of 12 jobs equals what the real run paid for 12 jobs (tiers by jobs)');
select is((select sum(amount) from public.incentive_lines where rule_id = :'r_sales' and staff_id = :a_field1 and status <> 'rejected'),
  (:'preview_sales_12')::numeric, 'the preview of 12 jobs of 1,000 equals the real run (tiers by sales)');
select is(pg_temp.read_as(:a_field1, format('select public.incentive_calculator(%L, %L)', :'r_tier', :ws_ls)) -> 'jobs_this_month',
  '12'::jsonb, 'after: the person''s own month so far');
select is(pg_temp.read_as(:a_field1, format('select public.incentive_calculator(%L, %L)', :'r_sales', :ws_ls)) -> 'avg_sale',
  '1000.00'::jsonb, 'with nothing typed, the average sale is the person''s own recent average');
select is(pg_temp.plan_names(:a_field2), 'Flat delivery',
  'someone in another role sees only the plan for all roles (not the field-only ones)');
select is(pg_temp.read_as(:a_field2, format($$select p from jsonb_array_elements(public.incentive_calculator_options() -> 'departments') d,
                                                  jsonb_array_elements(d -> 'plans') p where p ->> 'rule_id' = %L$$, :'r_flat')) -> 'recent_jobs',
  '0'::jsonb, 'their own numbers only: field one''s jobs are not counted for them');

-- The recent average counts only jobs in the plan's own branches, as the real run does (review S1):
-- "Child branch injections" covers only the child branch.
select count(*) from (select pg_temp.solo_job(:ws_iv, 'IV-990001', :a_field1, 5000)) x;
select is(pg_temp.read_as(:a_field1, format('select public.incentive_calculator(%L, %L)', :'r_pct', :ws_iv)) -> 'avg_sale',
  '0'::jsonb, 'a job in a branch the plan does not cover is not in the recent average');
select count(*) from (select pg_temp.solo_job(:ws_iv, 'IV-990002', :a_field1, 3000, :a_branch_child)) x;
select is(pg_temp.read_as(:a_field1, format('select public.incentive_calculator(%L, %L)', :'r_pct', :ws_iv)) -> 'avg_sale',
  '3000.00'::jsonb, 'a job in the plan''s own branch is');

-- ======================================================================== a preview changes nothing
create temp table before_counts as
  select (select count(*) from public.incentive_lines) as lines, (select count(*) from public.activity_log) as log;
select count(*) from (select pg_temp.read_as(:a_field1, format('select public.incentive_calculator(%L, %L, %L)', :'r_pct', :ws_iv, '2500'))
                      union all select pg_temp.read_as(:a_field1, 'select public.incentive_calculator_options()')) x;
select is((select count(*) from public.incentive_lines), (select lines from before_counts), 'a preview makes no incentive line');
select is((select count(*) from public.activity_log), (select log from before_counts), 'a preview writes nothing to the activity log');

-- ======================================================================== the company switch
select is(pg_temp.door(:a_manager, 'incentive_calculator_action', 'save_settings', '{"is_on": false}'),
  'not_allowed', 'a branch manager cannot switch the calculator');
select is(pg_temp.door(:a_owner, 'incentive_calculator_action', 'save_settings', '{"is_on": "no"}'),
  'value_invalid', 'the switch is on or off');
select is(pg_temp.door(:a_owner, 'incentive_calculator_action', 'nope', '{}'), 'value_invalid', 'unknown actions are refused');
select is(pg_temp.door(:a_owner, 'incentive_calculator_action', 'save_settings', '{"is_on": false}'), 'ok',
  'the Owner switches the calculator off');
select ok(exists (select 1 from public.activity_log where tenant_id = :tenant_a and record_type = 'tenant_settings'
                    and created_at = now()),
  'switching is written to the activity log');
select is(pg_temp.read_as(:a_field1, 'select public.incentive_calculator_options()'),
  '{"is_on": false, "is_manager": false, "departments": []}'::jsonb, 'switched off: staff see no plans');
select is(pg_temp.read_try(:a_field1, format('select public.incentive_calculator(%L, %L)', :'r_tier', :ws_ls)),
  'calculator_off', 'switched off: staff cannot preview');
select is(pg_temp.read_as(:a_owner, 'select public.incentive_calculator_options()') ->> 'is_on', 'false',
  'switched off: the Owner still sees it, told it is off');
select is(pg_temp.read_try(:a_owner, format('select public.incentive_calculator(%L, %L)', :'r_tier', :ws_ls)), 'ok',
  'switched off: the Owner can still preview');
select is((select is_incentive_calculator_on from public.tenant_settings where tenant_id = :tenant_b), true,
  'the other company''s switch is untouched');
select is(pg_temp.door(:a_owner, 'incentive_calculator_action', 'save_settings', '{"is_on": true}'), 'ok', 'and back on');
select is(pg_temp.plan_names(:a_field1), 'Child branch injections, Flat delivery, Lab levels, Lab sales levels', 'switched on again');

-- Without "View own incentives" the calculator is closed.
delete from public.role_permissions where role_id = (select role_id from public.staff_profiles where id = :a_field1)
  and permission_key = 'earnings.view_own';
select is(pg_temp.read_as(:a_field1, 'select public.incentive_calculator_options()'), null::jsonb,
  'without "View own incentives" there is no calculator');
select is(pg_temp.read_try(:a_field1, format('select public.incentive_calculator(%L, %L)', :'r_tier', :ws_ls)),
  'not_allowed', 'and no preview');

-- Only the Owner switches it, even if a copied role is given "Manage incentive rules" (review S3, DL-1110).
insert into public.role_permissions (tenant_id, role_id, permission_key)
select :tenant_a, role_id, 'earnings.manage_rules' from public.staff_profiles where id = :a_field2;
select is(pg_temp.door(:a_field2, 'incentive_calculator_action', 'save_settings', '{"is_on": false}'),
  'not_allowed', 'a rule manager who is not the Owner cannot switch the calculator');

select * from finish();
rollback;
