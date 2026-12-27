-- Earnings module (Phase 1 section 10, step 9): incentive rules, the preview, how lines are made
-- (team split, lead worker, set percentages, first-entry, roles, tiers, dates, branches), approval,
-- settled, corrections, the door, and who may do what (gate G7 for the earnings permission keys).
-- Every acceptance line of section 10.4 has a test here, marked [10.4].
-- The two-tenant checks for the earnings tables run in 10_separation; the catalogue in 00.
begin;
\ir _fixtures.psql

select no_plan();

\set ws_pd '''d1a00000-0000-4000-8000-000000000001'''
\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set ws_iv '''d1a00000-0000-4000-8000-000000000003'''
\set ws_td '''e2a00000-0000-4000-8000-000000000001'''

-- One earnings action through the server door, as the server calls it: 'ok', or the rule key the
-- database gave (HINT), else the error code.
create function pg_temp.etry(p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    perform public.earnings_action(v_session, '198.51.100.77'::inet, p_action, p_args);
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

-- The same, returning the door's data (errors are raised).
create function pg_temp.edo(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v jsonb; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  v := public.earnings_action(v_session, '198.51.100.77'::inet, p_action, p_args);
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return v -> 'data';
end;
$$;

-- A read as a signed-in user.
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

-- A read as a signed-in user that may be refused: the HINT key or the error code.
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

-- A statement as a role: 'ok' or the error code.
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

-- A statement as the database owner: 'ok' or the error code.
create function pg_temp.as_owner_db(p_sql text) returns text
language plpgsql as $$
declare v_state text;
begin
  execute p_sql;
  return 'ok';
exception when others then
  get stacked diagnostics v_state = returned_sqlstate;
  return v_state;
end;
$$;

create function pg_temp.stage(p_ws uuid, p_tag text) returns uuid
language sql as $$ select id from public.workspace_stages where workspace_id = p_ws and tag = p_tag $$;

-- A job loaded directly (this file is about incentives, not the entry rules): workspace, number,
-- team (first = assigned), lead worker, first-entry person and branch.
create function pg_temp.mkjob(p_ws uuid, p_number text, p_team uuid[], p_lead uuid default null,
                              p_first uuid default 'd1c00000-0000-4000-8000-000000000003',
                              p_branch uuid default 'd1b00000-0000-4000-8000-000000000001') returns uuid
language plpgsql as $$
declare v_id uuid; v_tenant uuid; v_i integer;
begin
  select tenant_id into v_tenant from public.workspaces where id = p_ws;
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on,
                           needs_text, stage_id, stage_changed_at, first_entry_by, created_by)
  values (v_tenant, p_branch, p_ws, p_number,
          (select c.id from public.customers c where c.tenant_id = v_tenant order by c.created_at limit 1),
          'phone', current_date, 'Earnings test job', pg_temp.stage(p_ws, 'new'), now(), p_first, p_first)
  returning id into v_id;
  for v_i in 1..coalesce(cardinality(p_team), 0) loop
    insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, is_lead_worker, created_by)
    values (v_tenant, v_id, p_team[v_i], case when v_i = 1 then 'assigned' else 'accompanying' end,
            coalesce(p_team[v_i] = p_lead, false), p_first);
  end loop;
  return v_id;
end;
$$;

-- Invoice row typed for a job (loaded directly; the money module tests its own door).
create function pg_temp.inv(p_job uuid, p_amount numeric) returns uuid
language sql as $$
  insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount, business_date,
                                   request_key, created_by)
  select j.tenant_id, j.branch_id, j.id, j.id, 'invoice', 'T-' || left(gen_random_uuid()::text, 8), p_amount, current_date,
         gen_random_uuid(), j.first_entry_by
  from public.jobs j where j.id = p_job
  returning id
$$;
create function pg_temp.inv_fix(p_row uuid, p_amount numeric) returns void
language sql as $$
  insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, amount, corrects_row_id, reason,
                                   business_date, request_key, created_by)
  select r.tenant_id, r.branch_id, r.job_id, r.bill_id, 'correction', p_amount, r.id, 'Test correction', current_date,
         gen_random_uuid(), r.created_by
  from public.invoice_rows r where r.id = p_row
$$;

-- Completed, as the jobs module records it (the completion rules are tested in 75 to 78).
create function pg_temp.done(p_job uuid) returns void
language sql as $$
  update public.jobs j set stage_id = pg_temp.stage(j.workspace_id, 'completed'), stage_changed_at = now(),
                           completed_at = now(), completed_by = 'd1c00000-0000-4000-8000-000000000002'
  where j.id = p_job
$$;

-- The open (not rejected) lines of a job as "name amount status" in a stable order.
create function pg_temp.lines(p_job uuid) returns text
language sql as $$
  select coalesce(string_agg(split_part(s.full_name, ' ', 2) || ' ' || l.amount || ' ' || l.status, '; '
                             order by s.full_name, l.line_kind desc, l.amount), '')
  from public.incentive_lines l join public.staff_profiles s on s.id = l.staff_id
  where l.job_id = p_job and l.status <> 'rejected'
$$;
create function pg_temp.sum_lines(p_job uuid) returns numeric
language sql as $$ select coalesce(sum(amount), 0) from public.incentive_lines where job_id = p_job and status <> 'rejected' $$;
create function pg_temp.line_ids(p_job uuid, p_staff uuid, p_status text) returns jsonb
language sql as $$
  select coalesce(jsonb_agg(id), '[]') from public.incentive_lines where job_id = p_job and staff_id = p_staff and status = p_status
$$;

-- A rule saved through the door by the Owner.
create function pg_temp.rule(p_args jsonb) returns uuid
language sql as $$
  select (pg_temp.edo('d1c00000-0000-4000-8000-000000000001', 'save_rule',
          jsonb_build_object('active_from', (current_date - 40)::text) || p_args) ->> 'rule_id')::uuid
$$;

-- Nobody needs approval unless a test says so (most tests are about amounts).
update public.staff_profiles set is_incentive_approval_needed = false where tenant_id = :tenant_a;

-- ======================================================================== the door (Playbook 10.2)
select is(pg_temp.as_role(:a_owner, 'authenticated',
  format($$select public.earnings_action(%L, '1.2.3.4', 'save_rule', '{}')$$, gen_random_uuid())), '42501',
  'signed-in users cannot call the earnings door');
select is_empty($$
  select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'app' and (p.proname like 'earnings\_%' or p.proname like 'incentive\_%')
    and has_function_privilege('authenticated', p.oid, 'execute')
    and p.proname not in ('earnings_branch_ids', 'earnings_approvee_ids', 'earnings_can_manage_rules', 'earnings_can_view_own')
$$, 'no earnings action or calculation can be called directly by a signed-in user (only the read-rule lists)');
select is(pg_temp.as_role(:a_owner, 'authenticated',
  format($$insert into public.incentive_rules (tenant_id, rule_name, workspace_ids, flat_amount, active_from)
           values (%L, 'Direct', array[%L]::uuid[], 10, current_date)$$, :tenant_a, :ws_pd)), '42501',
  'the Owner cannot write a rule directly');
select is(pg_temp.as_role(:a_owner, 'service_role',
  format($$insert into public.incentive_lines (tenant_id, branch_id, workspace_id, job_id, rule_id, staff_id, line_kind,
           amount, status, earned_on) select tenant_id, branch_id, workspace_id, job_id, rule_id, staff_id, 'earning', 999,
           'approved', current_date from public.incentive_lines where tenant_id = %L limit 1$$, :tenant_a)), '42501',
  'nor can the server key write an incentive line: lines are made only by the calculation');
select is(pg_temp.as_role(:a_owner, 'authenticated',
  format($$update public.incentive_lines set status = 'settled' where tenant_id = %L$$, :tenant_a)), '42501',
  'the Owner cannot change a line directly');

-- ======================================================================== rules (10.1, 10.2)
select is(pg_temp.etry(:a_manager, 'save_rule', jsonb_build_object('rule_name', 'BM rule', 'workspace_ids', jsonb_build_array(:ws_pd),
                                                                   'basis', 'flat_per_job', 'flat_amount', '10')),
  'not_allowed', 'a branch manager cannot make incentive rules (only the Owner)');
select is(pg_temp.etry(:a_reception, 'save_rule', jsonb_build_object('rule_name', 'RC rule', 'workspace_ids', jsonb_build_array(:ws_pd),
                                                                     'basis', 'flat_per_job', 'flat_amount', '10')),
  'not_allowed', 'a receptionist cannot make incentive rules');
select is(pg_temp.read_as(:a_manager, 'select public.earnings_rules()'), null::jsonb, 'a branch manager cannot list the rules');
select is(pg_temp.read_as(:a_manager, 'select count(*)::text::jsonb from public.incentive_rules'), '0'::jsonb,
  'nor read them from the table');
select is(pg_temp.etry(:a_owner, 'save_rule', jsonb_build_object('rule_name', 'X', 'workspace_ids', jsonb_build_array(:ws_pd),
                                                                 'basis', 'flat_per_job', 'flat_amount', '10')),
  'rule_name_invalid', 'a rule needs a name');
select is(pg_temp.etry(:a_owner, 'save_rule', jsonb_build_object('rule_name', 'No workspace', 'workspace_ids', '[]'::jsonb,
                                                                 'basis', 'flat_per_job', 'flat_amount', '10')),
  'workspaces_required', 'a rule needs at least one workspace');
select is(pg_temp.etry(:a_owner, 'save_rule', jsonb_build_object('rule_name', 'Other tenant', 'workspace_ids', jsonb_build_array(:ws_td),
                                                                 'basis', 'flat_per_job', 'flat_amount', '10')),
  'rule_scope_invalid', 'a rule cannot name another company''s workspace');
select is(pg_temp.etry(:a_owner, 'save_rule', jsonb_build_object('rule_name', 'Bad percent', 'workspace_ids', jsonb_build_array(:ws_pd),
                                                                 'basis', 'percent_of_sales', 'percent', '120')),
  'percent_invalid', 'a percentage is at most 100');
select is(pg_temp.etry(:a_owner, 'save_rule', jsonb_build_object('rule_name', 'Bad flat', 'workspace_ids', jsonb_build_array(:ws_pd),
                                                                 'basis', 'flat_per_job', 'flat_amount', '-5')),
  'amount_invalid', 'a flat amount is above zero');
select is(pg_temp.etry(:a_owner, 'save_rule', jsonb_build_object('rule_name', 'Overlap', 'workspace_ids', jsonb_build_array(:ws_pd),
                                                                 'basis', 'tiered', 'tier_measure', 'jobs_this_month',
                                                                 'tiers', jsonb_build_array(
                                                                   jsonb_build_object('from_value', '1', 'to_value', '10', 'tier_amount', '5'),
                                                                   jsonb_build_object('from_value', '10', 'to_value', null, 'tier_amount', '8')))),
  'tiers_invalid', 'tiers cannot overlap');
select is(pg_temp.etry(:a_owner, 'save_rule', jsonb_build_object('rule_name', 'Bad dates', 'workspace_ids', jsonb_build_array(:ws_pd),
                                                                 'basis', 'flat_per_job', 'flat_amount', '10',
                                                                 'active_from', '2026-11-20', 'active_to', '2026-11-01')),
  'dates_invalid', 'the end date is on or after the start date');
select is(pg_temp.etry(:a_owner, 'save_rule', jsonb_build_object('rule_name', 'Fixture tier rule A', 'workspace_ids', jsonb_build_array(:ws_pd),
                                                                 'basis', 'flat_per_job', 'flat_amount', '10')),
  'rule_name_taken', 'two rules cannot share a name');

-- ======================================================================== team split [10.4]
-- Flat 300 per job on Injection visits; a three-person team, equal split.
create temp table r as select pg_temp.rule(jsonb_build_object('rule_name', 'Visit flat', 'workspace_ids', jsonb_build_array(:ws_iv),
                                                               'basis', 'flat_per_job', 'flat_amount', '300')) as flat_iv;
create temp table j as select pg_temp.mkjob(:ws_iv, 'IV-700001', array[:a_field1, :a_field2, :a_reception]::uuid[]) as team3;
select is(pg_temp.lines((select team3 from j)), '', 'no line before the job is completed');
select pg_temp.done((select team3 from j));
select is(pg_temp.lines((select team3 from j)), 'Driver 100.00 approved; Field 100.00 approved; Receptionist 100.00 approved',
  '[10.4] a three-person team with equal split gets three equal lines');
select is(pg_temp.sum_lines((select team3 from j)), 300.00::numeric, '[10.4] that add up to the rule amount');
select is((select count(*) from public.incentive_lines where job_id = (select team3 from j) and status = 'approved'), 3::bigint,
  '[10.4] a staff member with "needs approval" off gets Approved lines immediately');

-- 100 over three people: pennies shared out so the lines still add up exactly.
alter table r add column flat_100 uuid;
update r set flat_100 = pg_temp.rule(jsonb_build_object('rule_name', 'Lab flat 100', 'workspace_ids', jsonb_build_array(:ws_ls),
                                                         'basis', 'flat_per_job', 'flat_amount', '100'));
alter table j add column odd uuid;
update j set odd = pg_temp.mkjob(:ws_ls, 'LS-700001', array[:a_field1, :a_field2, :a_reception]::uuid[]);
select pg_temp.done((select odd from j));
select is(pg_temp.sum_lines((select odd from j)), 100.00::numeric, '100 split three ways still adds up to exactly 100.00');
select is((select string_agg(amount::text, ',' order by amount desc) from public.incentive_lines where job_id = (select odd from j)),
  '33.34,33.33,33.33', 'the left-over penny goes to one person');

-- Lead worker on (60%): the lead gets 60%, the other two share the rest equally.
update public.workspaces set is_lead_worker_used = true, lead_worker_share_percent = 60 where id = :ws_iv;
alter table j add column lead uuid;
update j set lead = pg_temp.mkjob(:ws_iv, 'IV-700002', array[:a_field1, :a_field2, :a_reception]::uuid[], :a_field2);
select pg_temp.done((select lead from j));
select is(pg_temp.lines((select lead from j)), 'Driver 180.00 approved; Field 60.00 approved; Receptionist 60.00 approved',
  'with lead worker on, the lead gets the lead share and the rest splits equally');
update public.workspaces set is_lead_worker_used = false where id = :ws_iv;

-- Set percentages: 70 / 30, set on the job through the door by the branch manager (dispatch).
update public.workspaces set team_split = 'set_percentages' where id = :ws_iv;
alter table j add column pct uuid;
update j set pct = pg_temp.mkjob(:ws_iv, 'IV-700003', array[:a_field1, :a_field2]::uuid[]);
select is(pg_temp.etry(:a_manager, 'set_job_shares', jsonb_build_object('job_id', (select pct from j), 'shares', jsonb_build_array(
  jsonb_build_object('staff_id', :a_field1, 'share_percent', '70'), jsonb_build_object('staff_id', :a_field2, 'share_percent', '20')))),
  'shares_total', 'the shares must add up to 100%');
select is(pg_temp.etry(:a_manager, 'set_job_shares', jsonb_build_object('job_id', (select pct from j), 'shares', jsonb_build_array(
  jsonb_build_object('staff_id', :a_field1, 'share_percent', '100')))),
  'shares_invalid', 'every person on the job needs a share');
select is(pg_temp.etry(:a_field1, 'set_job_shares', jsonb_build_object('job_id', (select pct from j), 'shares', jsonb_build_array(
  jsonb_build_object('staff_id', :a_field1, 'share_percent', '70'), jsonb_build_object('staff_id', :a_field2, 'share_percent', '30')))),
  'not_allowed', 'field staff on the job cannot set its shares');
select is(pg_temp.etry(:a_manager, 'set_job_shares', jsonb_build_object('job_id', (select pct from j), 'shares', jsonb_build_array(
  jsonb_build_object('staff_id', :a_field1, 'share_percent', '70'), jsonb_build_object('staff_id', :a_field2, 'share_percent', '30')))),
  'ok', 'the branch manager sets 70% and 30%');
select pg_temp.done((select pct from j));
select is(pg_temp.lines((select pct from j)), 'Driver 90.00 approved; Field 210.00 approved',
  'with "Set percentages" each person gets their share of the rule amount');
alter table j add column pct_unset uuid;
update j set pct_unset = pg_temp.mkjob(:ws_iv, 'IV-700004', array[:a_field1, :a_field2]::uuid[]);
select pg_temp.done((select pct_unset from j));
select is(pg_temp.lines((select pct_unset from j)), 'Driver 150.00 approved; Field 150.00 approved',
  'shares never set: the job is split equally');
select is((select calc ->> 'note' from public.incentive_lines where job_id = (select pct_unset from j) limit 1), 'shares_not_set',
  'and the line says the shares were not set');
-- Shares changed after Completed (branch manager, within the edit window): open lines follow.
select is(pg_temp.etry(:a_manager, 'set_job_shares', jsonb_build_object('job_id', (select pct_unset from j), 'shares', jsonb_build_array(
  jsonb_build_object('staff_id', :a_field1, 'share_percent', '60'), jsonb_build_object('staff_id', :a_field2, 'share_percent', '40')))),
  'ok', 'shares can be set after Completed by the branch manager');
select is(pg_temp.lines((select pct_unset from j)), 'Driver 120.00 approved; Field 180.00 approved',
  'and the open lines are recalculated');
update public.workspaces set team_split = 'equal' where id = :ws_iv;
select is(pg_temp.etry(:a_manager, 'set_job_shares', jsonb_build_object('job_id', (select pct from j), 'shares', jsonb_build_array(
  jsonb_build_object('staff_id', :a_field1, 'share_percent', '50'), jsonb_build_object('staff_id', :a_field2, 'share_percent', '50')))),
  'shares_not_used', 'shares are refused when the workspace splits equally');

-- ======================================================================== who earns, roles, dates, branches
-- First-entry incentive: 25 to whoever made the first entry, receptionists only.
alter table r add column first_entry uuid;
update r set first_entry = pg_temp.rule(jsonb_build_object(
  'rule_name', 'First entry bonus', 'workspace_ids', jsonb_build_array(:ws_pd), 'who_earns', 'first_entry',
  'is_all_roles', false, 'role_ids', jsonb_build_array((select id from public.roles where tenant_id = :tenant_a and base_key = 'receptionist')),
  'basis', 'flat_per_job', 'flat_amount', '25'));
alter table j add column fe uuid;
update j set fe = pg_temp.mkjob(:ws_pd, 'PD-700001', array[:a_field1]::uuid[]);
select pg_temp.done((select fe from j));
select is(pg_temp.lines((select fe from j)), 'Receptionist 25.00 approved',
  'a first-entry rule pays the person who made the first entry, not the team');
alter table j add column fe_owner uuid;
update j set fe_owner = pg_temp.mkjob(:ws_pd, 'PD-700002', array[:a_field1]::uuid[], null, :a_owner);
select pg_temp.done((select fe_owner from j));
select is(pg_temp.lines((select fe_owner from j)), '', 'only roles that can earn get a line (the Owner made this entry)');

-- Roles: a team rule for field staff only; the driver role on the team gets nothing, the field person all.
alter table r add column field_only uuid;
update r set field_only = pg_temp.rule(jsonb_build_object(
  'rule_name', 'Field only 3 percent', 'workspace_ids', jsonb_build_array(:ws_pd),
  'is_all_roles', false, 'role_ids', jsonb_build_array((select id from public.roles where tenant_id = :tenant_a and base_key = 'field_staff')),
  'basis', 'percent_of_sales', 'percent', '3'));
alter table j add column roles uuid;
update j set roles = pg_temp.mkjob(:ws_pd, 'PD-700003', array[:a_field1, :a_field2]::uuid[], null, :a_owner);
select pg_temp.inv((select roles from j), 1000);
select pg_temp.done((select roles from j));
select is(pg_temp.lines((select roles from j)), 'Field 30.00 approved',
  '% of recorded sales: 3% of 1,000.00, all to the one person whose role can earn');

-- Branches: a rule for the child branch only does not pay a job of the main branch.
alter table r add column child_only uuid;
update r set child_only = pg_temp.rule(jsonb_build_object(
  'rule_name', 'North only', 'workspace_ids', jsonb_build_array(:ws_ls), 'is_all_branches', false,
  'branch_ids', jsonb_build_array(:a_branch_child), 'basis', 'flat_per_job', 'flat_amount', '7'));
alter table j add column child uuid;
update j set child = pg_temp.mkjob(:ws_ls, 'LS-700002', array[:a_field1]::uuid[], null, :a_owner, :a_branch_child);
select pg_temp.done((select child from j));
select is(pg_temp.lines((select child from j)), 'Field 7.00 approved; Field 100.00 approved',
  'a branch rule pays jobs of its branch (with the all-branch rule)');
select is((select count(*) from public.incentive_lines where job_id = (select odd from j) and rule_id = (select child_only from r)), 0::bigint,
  'and not jobs of other branches');

-- Dates: a rule that starts tomorrow pays nothing today; a paused rule pays nothing.
select pg_temp.edo(:a_owner, 'save_rule', jsonb_build_object('rule_name', 'Starts tomorrow', 'workspace_ids', jsonb_build_array(:ws_pd),
                                                             'basis', 'flat_per_job', 'flat_amount', '5',
                                                             'active_from', (current_date + 2)::text));
alter table r add column paused uuid;
update r set paused = pg_temp.rule(jsonb_build_object('rule_name', 'Paused one', 'workspace_ids', jsonb_build_array(:ws_pd),
                                                       'basis', 'flat_per_job', 'flat_amount', '9'));
select is(pg_temp.etry(:a_owner, 'set_rule_active', jsonb_build_object('rule_id', (select paused from r), 'is_active', false)),
  'ok', 'the Owner pauses a rule');
alter table j add column dated uuid;
update j set dated = pg_temp.mkjob(:ws_pd, 'PD-700004', array[:a_field1]::uuid[], null, :a_owner);
select pg_temp.done((select dated from j));
select is(pg_temp.lines((select dated from j)), '', 'a rule not yet started and a paused rule make no lines');

-- Tiers by jobs this month: 1st job 10, 2nd job onwards 20 (each person's own count).
alter table r add column tier uuid;
update r set tier = pg_temp.rule(jsonb_build_object(
  'rule_name', 'Lab tiers', 'workspace_ids', jsonb_build_array(:ws_ls), 'basis', 'tiered', 'tier_measure', 'jobs_this_month',
  'is_all_roles', false, 'role_ids', jsonb_build_array((select id from public.roles where tenant_id = :tenant_a and base_key = 'verifier')),
  'tiers', jsonb_build_array(jsonb_build_object('from_value', '1', 'to_value', '1', 'tier_amount', '10'),
                             jsonb_build_object('from_value', '2', 'to_value', null, 'tier_amount', '20'))));
alter table j add column t1 uuid, add column t2 uuid;
update j set t1 = pg_temp.mkjob(:ws_ls, 'LS-700003', array[:a_verifier]::uuid[], null, :a_owner);
select pg_temp.done((select t1 from j));
update j set t2 = pg_temp.mkjob(:ws_ls, 'LS-700004', array[:a_verifier]::uuid[], null, :a_owner);
select pg_temp.done((select t2 from j));
select is((select amount from public.incentive_lines where job_id = (select t1 from j) and rule_id = (select tier from r)), 10.00::numeric,
  'tiered: the first job of the month is in the first tier');
select is((select amount from public.incentive_lines where job_id = (select t2 from j) and rule_id = (select tier from r)), 20.00::numeric,
  'tiered: the second job of the month reaches the second tier');

-- ======================================================================== the preview [10.4]
create temp table pv as
select pg_temp.read_as(:a_owner, format($$select public.earnings_preview(public.earnings_rule(%L), 'IV-700001')$$,
  (select flat_iv from r))) as by_job;
select is((select string_agg(x ->> 'amount', ',' order by x ->> 'staff_id') from jsonb_array_elements((select by_job from pv) -> 'lines') x),
          (select string_agg(amount::text, ',' order by staff_id::text) from public.incentive_lines
           where job_id = (select team3 from j) and rule_id = (select flat_iv from r)),
  '[10.4] the preview of a past job shows the same amounts the real lines got');
select is(pg_temp.read_as(:a_owner, format($$select public.earnings_preview(public.earnings_rule(%L), 'PD-700003') -> 'lines' -> 0 -> 'amount'$$,
  (select field_only from r))), '30.00'::jsonb, '[10.4] and so does the preview of a % rule');
select is(pg_temp.read_as(:a_owner, format($$select public.earnings_preview(public.earnings_rule(%L), 'LS-700004') -> 'lines' -> 0 -> 'amount'$$,
  (select tier from r))), '20.00'::jsonb, '[10.4] and of a tiered rule');
select is(pg_temp.read_as(:a_owner, $$select public.earnings_preview(jsonb_build_object('rule_name', 'Draft',
  'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000003'), 'basis', 'percent_of_sales', 'percent', '5'),
  null, '2000', 4) -> 'lines'$$) -> 0 -> 'amount', '25.00'::jsonb,
  'a typed amount: 5% of 2,000.00 over four people is 25.00 each');
select is(pg_temp.read_try(:a_manager, $$select public.earnings_preview('{}'::jsonb, 'IV-700001')$$), 'not_allowed',
  'only people who manage rules can preview');
select is(pg_temp.read_try(:a_owner, format($$select public.earnings_preview(public.earnings_rule(%L), 'TD-000001')$$, (select flat_iv from r))),
  'job_not_found', 'the preview cannot reach another company''s job');

-- ======================================================================== renaming [10.4]
update public.workspaces set display_name = 'Home injections' where id = :ws_iv;
alter table j add column renamed uuid;
update j set renamed = pg_temp.mkjob(:ws_iv, 'IV-700005', array[:a_field1]::uuid[], null, :a_owner);
select pg_temp.done((select renamed from j));
select is(pg_temp.lines((select renamed from j)), 'Field 300.00 approved', '[10.4] renaming a workspace does not break any rule');
select ok(pg_temp.read_as(:a_owner, 'select public.earnings_rules()') @> jsonb_build_array(jsonb_build_object(
  'rule_name', 'Visit flat', 'workspace_names', jsonb_build_array('Home injections'))),
  'and the rule shows the new name');

-- ======================================================================== used rules are fixed (DL-111)
select is(pg_temp.etry(:a_owner, 'save_rule', jsonb_build_object('rule_id', (select flat_iv from r), 'rule_name', 'Visit flat',
  'workspace_ids', jsonb_build_array(:ws_iv), 'basis', 'flat_per_job', 'flat_amount', '400', 'active_from', (current_date - 40)::text)),
  'rule_used', 'a rule that has made lines cannot change its amount');
select is(pg_temp.etry(:a_owner, 'save_rule', jsonb_build_object('rule_id', (select flat_iv from r), 'rule_name', 'Visit flat renamed',
  'workspace_ids', jsonb_build_array(:ws_iv), 'basis', 'flat_per_job', 'flat_amount', '300', 'active_from', (current_date - 40)::text,
  'active_to', (current_date + 30)::text)),
  'ok', 'but its name and end date can change');
select is(pg_temp.as_owner_db(format('update public.incentive_rules set flat_amount = 1 where id = %L', (select flat_iv from r))), '42501',
  'even the database owner cannot change a used rule''s terms');
select is(pg_temp.as_owner_db(format('delete from public.incentive_rules where id = %L', (select paused from r))), '42501',
  'rules are never deleted');

-- ======================================================================== approval and settled (10.3)
update public.staff_profiles set is_incentive_approval_needed = true where id in (:a_field1, :a_field2, :a_manager);
alter table j add column ap uuid;
update j set ap = pg_temp.mkjob(:ws_iv, 'IV-700006', array[:a_field1, :a_field2, :a_manager]::uuid[], null, :a_owner);
select pg_temp.done((select ap from j));
select is(pg_temp.lines((select ap from j)), 'Driver 100.00 pending_approval; Field 100.00 pending_approval; Manager 100.00 pending_approval',
  'a staff member who needs approval gets Pending approval lines');
select is(pg_temp.etry(:a_reception, 'approve_lines', jsonb_build_object('line_ids', pg_temp.line_ids((select ap from j), :a_field1, 'pending_approval'))),
  'not_allowed', 'a receptionist cannot approve');
select is(pg_temp.etry(:a_cashier, 'approve_lines', jsonb_build_object('line_ids', pg_temp.line_ids((select ap from j), :a_field1, 'pending_approval'))),
  'not_allowed', 'a cashier cannot approve');
select is(pg_temp.etry(:a_field1, 'approve_lines', jsonb_build_object('line_ids', pg_temp.line_ids((select ap from j), :a_field1, 'pending_approval'))),
  'not_allowed', 'field staff cannot approve their own line');
select is(pg_temp.etry(:a_manager, 'approve_lines', jsonb_build_object('line_ids', pg_temp.line_ids((select ap from j), :a_manager, 'pending_approval'))),
  'not_allowed', 'a branch manager cannot approve their own line');
select is(pg_temp.etry(:a_manager, 'reject_lines', jsonb_build_object('line_ids', pg_temp.line_ids((select ap from j), :a_field2, 'pending_approval'))),
  'reason_required', 'rejecting needs a reason');
select is(pg_temp.etry(:a_manager, 'approve_lines', jsonb_build_object('line_ids', pg_temp.line_ids((select ap from j), :a_field1, 'pending_approval'))),
  'ok', 'the branch manager approves a field person''s line');
select is(pg_temp.etry(:a_manager, 'reject_lines', jsonb_build_object('line_ids', pg_temp.line_ids((select ap from j), :a_field2, 'pending_approval'),
                                                                      'reason', 'Did not go on this job')),
  'ok', 'and rejects another with a reason');
select is(pg_temp.etry(:a_owner, 'approve_lines', jsonb_build_object('line_ids', pg_temp.line_ids((select ap from j), :a_manager, 'pending_approval'))),
  'ok', 'the Owner approves the branch manager''s line');
select is(pg_temp.etry(:a_manager, 'approve_lines', jsonb_build_object('line_ids', pg_temp.line_ids((select ap from j), :a_field1, 'approved'))),
  'line_status_changed', 'an approved line cannot be approved again');
select ok(exists (select 1 from public.activity_log a join public.incentive_lines l on l.id = a.record_id
                  where l.job_id = (select ap from j) and l.staff_id = :a_field1 and a.ip_address = '198.51.100.77'),
  'the activity log keeps the visitor address the server verified');

-- DL-3206 (Ibrahim's choice, 11 Dec): Branch Managers may mark incentives settled. Their permission
-- check now passes; only the line's state stops this one. The refusal moves to the receptionist.
select is(pg_temp.etry(:a_manager, 'settle_lines', jsonb_build_object('line_ids', pg_temp.line_ids((select ap from j), :a_field2, 'rejected'))),
  'line_status_changed', 'a branch manager may mark incentives settled (DL-3206); a rejected line is still refused');
select is(pg_temp.etry(:a_reception, 'settle_lines', jsonb_build_object('line_ids', pg_temp.line_ids((select ap from j), :a_field1, 'approved'))),
  'not_allowed', 'a receptionist cannot mark incentives settled (Phase 1 section 4.6)');
select is(pg_temp.etry(:a_field1, 'settle_lines', jsonb_build_object('line_ids', pg_temp.line_ids((select ap from j), :a_field1, 'approved'))),
  'not_allowed', 'field staff cannot mark their own line settled');
select is(pg_temp.etry(:a_cashier, 'settle_lines', jsonb_build_object('line_ids', pg_temp.line_ids((select ap from j), :a_field2, 'rejected'))),
  'line_status_changed', 'a rejected line cannot be settled');
select is(pg_temp.etry(:a_cashier, 'settle_lines', jsonb_build_object('line_ids', pg_temp.line_ids((select ap from j), :a_field1, 'approved'),
                                                                     'note', 'Paid with November salary')),
  'ok', 'the cashier marks an approved line settled');
select is(pg_temp.as_owner_db(format('update public.incentive_lines set amount = 1 where job_id = %L and status = %L', (select ap from j), 'settled')),
  '42501', '[10.4] a settled line never changes, even for the database owner');
select is(pg_temp.as_owner_db(format('update public.incentive_lines set status = %L, reject_reason = %L where job_id = %L and status = %L',
  'rejected', 'x', (select ap from j), 'settled')), '42501', 'not even its status');
select is(pg_temp.as_owner_db(format('delete from public.incentive_lines where job_id = %L', (select ap from j))), '42501',
  'incentive lines are never deleted');

-- ======================================================================== changes after Completed (10.3 item 7, 7.8) [10.4]
-- The branch manager takes field staff 1 (settled) and the manager (approved) off the job: the
-- manager's open line is rejected; field staff 1 gets a negative correction for the settled line;
-- field staff 2's approver-rejected line stays rejected (DL-116).
update public.job_assignments set removed_at = now(), removed_by = :a_manager
where job_id = (select ap from j) and staff_id in (:a_field1, :a_manager);
select is((select string_agg(line_kind || ' ' || amount || ' ' || status, '; ' order by line_kind desc, amount)
           from public.incentive_lines where job_id = (select ap from j) and staff_id = :a_field1),
  'earning 100.00 settled; correction -100.00 pending_approval',
  '[10.4] a settled line never changes: a correction line is added instead');
select is((select status || ' ' || reject_reason from public.incentive_lines where job_id = (select ap from j) and staff_id = :a_manager),
  'rejected Recalculated: team changed', 'an unsettled line is removed (Rejected, with the reason)');
select is((select count(*) from public.incentive_lines where job_id = (select ap from j) and staff_id = :a_field2), 1::bigint,
  'a line an approver rejected stays rejected when the job changes');

-- Invoice correction on a % job after one line is settled: the difference is a correction.
update public.staff_profiles set is_incentive_approval_needed = false where id in (:a_field1, :a_field2, :a_manager);
alter table j add column inv uuid;
update j set inv = pg_temp.mkjob(:ws_pd, 'PD-700005', array[:a_field1]::uuid[], null, :a_owner);
create temp table invrow as select pg_temp.inv((select inv from j), 500) as id;
select pg_temp.done((select inv from j));
select is(pg_temp.lines((select inv from j)), 'Field 15.00 approved', '3% of 500.00');
select pg_temp.edo(:a_cashier, 'settle_lines', jsonb_build_object('line_ids', pg_temp.line_ids((select inv from j), :a_field1, 'approved')));
select pg_temp.inv_fix((select id from invrow), 200);
select is(pg_temp.lines((select inv from j)), 'Field 15.00 settled; Field 6.00 approved',
  'raising the invoice after the line was settled adds a +6.00 correction (3% of the extra 200.00)');
select is((select line_kind from public.incentive_lines where job_id = (select inv from j) and status = 'approved'), 'correction',
  'and it is a correction line');
select pg_temp.inv_fix((select id from invrow), -100);
select is(pg_temp.lines((select inv from j)), 'Field 15.00 settled; Field 3.00 approved',
  'lowering it again replaces the open correction (6.00 rejected, 3.00 added)');
select is(app.incentive_recalc_job((select inv from j), 'Again'), 0, 'working it out again changes nothing');

-- ======================================================================== the real completion path
-- Through the jobs door: the assigned person completes the job; the line appears at once.
alter table j add column real_job uuid;
update j set real_job = pg_temp.mkjob(:ws_iv, 'IV-700007', array[:a_field1]::uuid[], null, :a_owner);
select pg_temp.money_settle(:a_manager, (select real_job from j));
create temp table real_args as select (select real_job from j) as job, pg_temp.stage(:ws_iv, 'completed') as stage;
grant select on real_args to service_role;
select pg_temp.login_as(:a_field1);
set local role service_role;
select public.move_job_stage((select job from real_args), (select stage from real_args));
reset role;
select is(pg_temp.lines((select real_job from j)), 'Field 300.00 approved', 'completing a job through the jobs module makes its lines');
select is((select created_by from public.incentive_lines where job_id = (select real_job from j)), :a_field1::uuid,
  'made in the name of whoever completed it');

-- ======================================================================== reading (10.1)
select is(pg_temp.read_as(:a_reception, 'select public.earnings_lines()'), null::jsonb, 'a receptionist has no incentive lines screen');
select ok((pg_temp.read_as(:a_manager, 'select public.earnings_lines()') -> 'totals' ->> 'count')::int > 10,
  'the branch manager sees the lines of their branches');
select is((pg_temp.read_as(:a_manager, format('select public.earnings_lines(null, %L)', :a_field1)) -> 'lines' -> 0 ->> 'staff_name'),
  'Demo Field One', 'and can filter by person');
select ok((pg_temp.read_as(:a_cashier, $$select public.earnings_lines('approved')$$) -> 'lines' -> 0 ->> 'can_settle')::boolean,
  'the cashier sees approved lines they can mark settled');
select is((select count(*) from jsonb_array_elements(pg_temp.read_as(:a_field1, 'select public.earnings_mine()') -> 'lines') x
           where x ->> 'staff_id' <> :a_field1), 0::bigint, 'My earnings shows only the person''s own lines');
select ok((pg_temp.read_as(:a_field1, 'select public.earnings_mine()') -> 'totals' ->> 'settled')::numeric >= 115,
  'with totals by status');
select is(pg_temp.read_as(:a_field1, 'select count(*)::text::jsonb from public.incentive_lines where staff_id <> app.current_staff_id()'),
  '0'::jsonb, 'field staff read no one else''s lines from the table');
select is(pg_temp.read_as(:a_reception, format('select count(*)::text::jsonb from public.incentive_lines where staff_id = %L', :a_field1)),
  '0'::jsonb, 'a receptionist cannot read a field person''s lines');
-- A custom role without "View own incentives" sees nothing of their own.
delete from public.role_permissions where role_id = (select role_id from public.staff_profiles where id = :a_field2)
  and permission_key = 'earnings.view_own';
select is(pg_temp.read_as(:a_field2, 'select public.earnings_mine()'), null::jsonb, 'without "View own incentives", no My earnings');
select is(pg_temp.read_as(:a_field2, 'select count(*)::text::jsonb from public.incentive_lines'), '0'::jsonb,
  'and no lines from the table');

-- ======================================================================== branch scope and the chosen approver (DL-117)
-- The demo seed makes the branch manager everyone's approver; take that away first.
update public.staff_profiles set is_incentive_approval_needed = true, incentive_approver_staff_id = null where id = :a_field1;
alter table j add column scope uuid;
update j set scope = pg_temp.mkjob(:ws_iv, 'IV-700020', array[:a_field1]::uuid[], null, :a_owner);
select pg_temp.done((select scope from j));
-- The branch manager loses the branch for a moment (no staff branch, no managed branch).
update public.staff_branches set is_active = false where staff_id = :a_manager;
update public.branch_managers set is_active = false where staff_id = :a_manager;
select is(pg_temp.etry(:a_manager, 'approve_lines', jsonb_build_object('line_ids', pg_temp.line_ids((select scope from j), :a_field1, 'pending_approval'))),
  'not_allowed', 'a branch manager cannot approve lines of a branch they cannot see');
update public.staff_profiles set incentive_approver_staff_id = :a_manager where id = :a_field1;
select is(pg_temp.etry(:a_manager, 'approve_lines', jsonb_build_object('line_ids', pg_temp.line_ids((select scope from j), :a_field1, 'pending_approval'))),
  'ok', 'but can when chosen as that person''s incentive approver');
update public.staff_profiles set is_incentive_approval_needed = false where id = :a_field1;
update public.staff_branches set is_active = true where staff_id = :a_manager;
update public.branch_managers set is_active = true where staff_id = :a_manager;

-- ======================================================================== review B2: a rule keeps paying what it paid
-- Shortening a used rule's end date, or the earner changing role, must never take back pay already
-- settled: the rule keeps applying to a job it has lines on (DL-120).
update public.staff_profiles set is_incentive_approval_needed = false where id = :a_field1;
create temp table b2 as
select pg_temp.rule(jsonb_build_object('rule_name', 'End date rule', 'workspace_ids', jsonb_build_array(:ws_iv),
         'basis', 'percent_of_sales', 'percent', '10', 'is_all_roles', false,
         'role_ids', jsonb_build_array((select role_id from public.staff_profiles where id = :a_field1)))) as rule_id,
       pg_temp.mkjob(:ws_iv, 'IV-700030', array[:a_field1]::uuid[], null, :a_owner) as job_id;
select pg_temp.inv((select job_id from b2), 1000);
select pg_temp.done((select job_id from b2));
create function pg_temp.b2_lines() returns text
language sql as $$
  select coalesce(string_agg(l.line_kind || ' ' || l.amount || ' ' || l.status, '; ' order by l.created_at, l.line_kind desc), '')
  from public.incentive_lines l, b2 where l.job_id = b2.job_id and l.rule_id = b2.rule_id and l.status <> 'rejected'
$$;
select is(pg_temp.b2_lines(), 'earning 100.00 approved', 'B2: the job earns 10% of 1,000');
select is(pg_temp.etry(:a_cashier, 'settle_lines', jsonb_build_object('line_ids',
            (select jsonb_agg(l.id) from public.incentive_lines l, b2 where l.job_id = b2.job_id and l.rule_id = b2.rule_id))),
  'ok', 'and it is settled');
select is(pg_temp.etry(:a_owner, 'save_rule', jsonb_build_object('rule_id', (select rule_id from b2), 'rule_name', 'End date rule',
            'workspace_ids', jsonb_build_array(:ws_iv), 'basis', 'percent_of_sales', 'percent', '10', 'is_all_roles', false,
            'role_ids', jsonb_build_array((select role_id from public.staff_profiles where id = :a_field1)),
            'active_from', (current_date - 40)::text, 'active_to', (current_date - 1)::text)),
  'end_before_lines', 'B2: a used rule''s end date cannot move before a day it already paid for');
-- Even if the date were moved (here by the database owner), the rule keeps applying to this job.
update public.incentive_rules set active_to = current_date - 1 where id = (select rule_id from b2);
select pg_temp.inv((select job_id from b2), 50);
select is(pg_temp.b2_lines(), 'earning 100.00 settled; correction 5.00 approved',
  'B2: an invoice edit after the end date moved adds +5, never takes back the settled 100');
-- The earner moves to a role the rule does not cover: what they earned on this job stays theirs.
alter table b2 add column old_role uuid;
update b2 set old_role = (select role_id from public.staff_profiles where id = :a_field1);
update public.staff_profiles set role_id = (select role_id from public.staff_profiles where id = :a_cashier) where id = :a_field1;
select pg_temp.inv((select job_id from b2), 50);
select is(pg_temp.b2_lines(), 'earning 100.00 settled; correction 10.00 approved',
  'B2: after a role change the person still earns on a job the rule already paid them for');
update public.staff_profiles set role_id = (select old_role from b2) where id = :a_field1;

-- ======================================================================== two tenants (G6 through the door)
select is(pg_temp.etry(:b_owner, 'approve_lines', jsonb_build_object('line_ids', pg_temp.line_ids((select team3 from j), :a_field1, 'approved'))),
  'not_found', 'another company''s Owner cannot touch these lines');
select is(pg_temp.etry(:b_owner, 'set_rule_active', jsonb_build_object('rule_id', (select flat_iv from r), 'is_active', false)),
  'not_found', 'nor pause these rules');
select is(pg_temp.read_as(:b_owner, format('select public.earnings_job(%L)', (select team3 from j))), null::jsonb,
  'nor read a job''s incentives');
select is(pg_temp.read_as(:b_owner, format('select public.earnings_rule(%L)', (select flat_iv from r))), null::jsonb,
  'nor read a rule');
select is((pg_temp.read_as(:b_owner, 'select public.earnings_lines()') -> 'totals' ->> 'count')::int, 1,
  'and sees only its own company''s lines');

-- ======================================================================== the refusals nothing else asks for (finding 36)
\set nobody '''00000000-0000-4000-8000-0000000000ff'''
select is(pg_temp.etry(:a_owner, 'pay_everyone', '{}'), 'value_invalid', 'an unknown earnings action is refused');
select is(pg_temp.etry(:a_owner, 'set_rule_active', '{"rule_id": "x", "is_active": true}'), 'value_invalid',
  'an id that is no id is a refusal, not a fault of the server');
create function pg_temp.rule_try(p_args jsonb, p_user uuid default 'd1c00000-0000-4000-8000-000000000001') returns text
language sql as $$
  select pg_temp.etry(p_user, 'save_rule', jsonb_build_object('rule_name', 'Refused rule', 'active_from', (current_date - 40)::text,
    'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000003'), 'basis', 'flat_per_job', 'flat_amount', '50') || p_args)
$$;
select is(pg_temp.rule_try('{"is_all_branches": false, "branch_ids": []}'), 'branches_required', 'some branches, but none named');
select is(pg_temp.rule_try('{"is_all_roles": false, "role_ids": null}'), 'roles_required', 'some roles, but none named');
select is(pg_temp.rule_try('{"workspace_ids": "all"}'), 'value_invalid', 'a list that is no list');
select is(pg_temp.rule_try('{"who_earns": "everyone"}'), 'value_invalid', 'who earns: the team or who took the order');
select is(pg_temp.rule_try('{"flat_amount": "0"}'), 'amount_invalid', 'an amount above zero');
select is(pg_temp.rule_try('{"basis": "mood"}'), 'value_invalid', 'a basis that is not one');
select is(pg_temp.rule_try('{"basis": "tiered", "tier_measure": "smiles", "tiers": [{"from_value": "1", "tier_amount": "5"}]}'), 'value_invalid',
  'tiers count orders or sales');
select is(pg_temp.rule_try('{"basis": "tiered", "tiers": []}'), 'tiers_invalid', 'at least one tier');
select is(pg_temp.rule_try('{"basis": "tiered", "tiers": [{"from_value": "1", "tier_amount": "5"}, {"from_value": "9", "tier_amount": "7"}]}'), 'tiers_invalid',
  'only the last tier is open');
select is(pg_temp.rule_try(jsonb_build_object('rule_id', :nobody)), 'not_found', 'a rule that is not there is not changed');
select is(pg_temp.etry(:a_owner, 'set_rule_active', jsonb_build_object('rule_id', :nobody, 'is_active', 'perhaps')), 'value_invalid', 'on or off, nothing else');
select is(pg_temp.etry(:a_field1, 'set_rule_active', jsonb_build_object('rule_id', (select flat_iv from r), 'is_active', false)), 'not_allowed',
  'a field person switches no rule');

-- A rule that has paid nobody yet can be changed as a whole, tiers too.
create temp table unused as
select pg_temp.rule(jsonb_build_object('rule_name', 'Unused tiers', 'workspace_ids', jsonb_build_array(:ws_pd), 'basis', 'tiered', 'is_active', false,
  'tiers', '[{"from_value": "1", "to_value": "9", "tier_amount": "5"}, {"from_value": "10", "tier_amount": "8"}]'::jsonb)) as id;
create function pg_temp.tiers(p_rule uuid) returns text
language sql as $$
  select coalesce(string_agg(from_value::float8 || '-' || coalesce(to_value::float8::text, '') || ':' || coalesce(tier_amount::float8 || '', tier_percent::float8 || '%'),
                             ' ' order by sort_order), 'none')
  from public.incentive_rule_tiers where rule_id = p_rule
$$;
select is(pg_temp.tiers((select id from unused)), '1-9:5 10-:8', 'a rule with two tiers');
select is(pg_temp.rule_try(jsonb_build_object('rule_id', (select id from unused), 'rule_name', 'Unused tiers, changed', 'basis', 'tiered', 'is_active', false,
  'tiers', '[{"from_value": "1", "to_value": "4", "tier_percent": "2"}, {"from_value": "5", "to_value": "8", "tier_amount": "6"}, {"from_value": "9", "tier_amount": "9"}]'::jsonb)),
  'ok', 'is saved again with three');
select is(pg_temp.tiers((select id from unused)), '1-4:2% 5-8:6 9-:9', 'which take the place of the old ones');
select is((select rule_name || ', ' || is_active from public.incentive_rules where id = (select id from unused)), 'Unused tiers, changed, false', 'with the new name');
select is(pg_temp.rule_try(jsonb_build_object('rule_id', (select id from unused), 'rule_name', 'Unused tiers, changed', 'flat_amount', '70')), 'ok',
  'and even as another kind of rule');
select is(pg_temp.tiers((select id from unused)), 'none', 'which then has no tiers');

-- A used rule's tiers, and a line's own facts, never change, not even inside the database.
update public.incentive_rules set first_used_at = now() where id = (select id from unused);
select throws_ok(format('insert into public.incentive_rule_tiers (tenant_id, rule_id, from_value, tier_amount, sort_order, created_by) values (%L, %L, 1, 5, 1, %L)',
    :tenant_a, (select id from unused), :a_owner), '42501', 'This rule has made incentive lines, so its tiers are fixed.', 'a used rule gets no other tier');
create temp table ln as
select (select id from public.incentive_lines where tenant_id = :tenant_a and status = 'pending_approval' limit 1) as waiting,
       (select id from public.incentive_lines where tenant_id = :tenant_a and status = 'approved' and decided_at is not null limit 1) as approved;
select ok((select waiting is not null and approved is not null from ln), 'one line waits and one is approved');
select throws_ok(format('update public.incentive_lines set status = status where id = %L', (select waiting from ln)), '42501',
  'An incentive line changes only by moving its status forward.', 'a line only moves forward');
select throws_ok(format('update public.incentive_lines set status = %L where id = %L', 'settled', (select waiting from ln)), '42501',
  'An incentive line cannot move from pending_approval to settled.', 'not past its approval');
select throws_ok(format('update public.incentive_lines set status = %L, decided_at = now() + interval %L where id = %L', 'settled', '1 day', (select approved from ln)),
  '42501', 'The approval of an incentive line never changes.', 'and when it was approved stays');
select throws_ok(format('update public.incentive_rules set workspace_ids = array[%L]::uuid[], first_used_at = null where id = %L', :ws_td,
    (select id from unused)), null, null, 'a rule never names a workspace of another company');

-- Lines and lists.
select is(pg_temp.etry(:a_owner, 'approve_lines', '{"line_ids": []}'), 'lines_required', 'approving names at least one line');
select is(pg_temp.etry(:a_owner, 'settle_lines', jsonb_build_object('line_ids', jsonb_build_array((select approved from ln)), 'note', repeat('n', 201))), 'note_invalid',
  'a note of at most 200 characters');
select is(pg_temp.read_try(:a_owner, 'select public.earnings_mine(''next month'')'), 'value_invalid', 'a month is a month');
select is(pg_temp.read_as(:a_field1, 'select public.earnings_options()'), null, 'a field person does not see the choices of a rule');
select is(pg_temp.read_as(:a_field1, format('select public.earnings_rule(%L)', (select flat_iv from r))), null, 'nor a rule');
select is(pg_temp.read_as(:super_admin, 'select public.earnings_lines()'), null, 'a Product Admin sees no lines');

-- The sums behind a team's shares.
select is((select string_agg(x ->> 'amount', ' ' order by o) || ' ' || max(x ->> 'note')
    from jsonb_array_elements(app.incentive_math('{"basis": "flat_per_job", "flat_amount": 100}', 0,
      '[{"share_percent": 30}, {"share_percent": 30}]', 'percent', null)) with ordinality t(x, o)), '50.00 50.00 shares_scaled',
  'shares that add up to 60 are scaled to the whole amount');
select is((select string_agg((x ->> 'amount') || ' ' || (x ->> 'split'), ', ' order by o)
    from jsonb_array_elements(app.incentive_math('{"basis": "flat_per_job", "flat_amount": 100}', 0, '[{}, {}, {}]', 'lead', 50)) with ordinality t(x, o)),
  '33.34 equal, 33.33 equal, 33.33 equal', 'a team without a lead person shares equally, to the last paisa');
-- The table keeps the scope of a rule clean by itself, whoever writes it.
select throws_ok(format('insert into public.incentive_rules (tenant_id, rule_name, workspace_ids, flat_amount, active_from) values (%L, ''Twice'', array[%L, %L]::uuid[], 10, current_date)',
    :tenant_a, :ws_pd, :ws_pd), '23503', 'A rule can only name workspaces, branches and roles of its own company, once each.', 'a workspace is named once');
select is(app.incentive_job_calc_core('{"tenant_id": "d1000000-0000-4000-8000-000000000000"}', :nobody) ->> 'reason', 'not_found', 'an order that is not there earns nothing');
select is(app.incentive_recalc_job(:nobody, 'test'), 0, 'and makes no line');

select * from finish();
rollback;
