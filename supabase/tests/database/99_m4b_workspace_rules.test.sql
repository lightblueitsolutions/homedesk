-- M4B, card TC-P22M4-05 (DL-5920, DL-5921): proof of delivery and the team rules are the Super Admin's to
-- set, and a change counts for orders finished after it.
begin;
\ir _fixtures.psql

select plan(27);

\set ws_ls '''d1a00000-0000-4000-8000-000000000002'''
\set ws_iv '''d1a00000-0000-4000-8000-000000000003'''
\set ws_td '''e2a00000-0000-4000-8000-000000000001'''

create function pg_temp.session_of(p_user uuid) returns uuid
language plpgsql as $$
begin
  perform pg_temp.login_as(p_user);
  return (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
end;
$$;
-- A save through a server door: 'ok', or the rule that refused.
create function pg_temp.act(p_door text, p_user uuid, p_action text, p_args jsonb) returns text
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid := pg_temp.session_of(p_user);
begin
  execute format('select public.%I($1, $2, $3, $4)', p_door) using v_session, '198.51.100.46'::inet, p_action, p_args;
  return 'ok';
exception when others then
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return case when v_hint ~ '^[a-z_,]+$' then v_hint else v_state end;
end;
$$;
-- A read or a write on a table, or a browser function, as a signed-in person.
create function pg_temp.read_as(p_user uuid, p_sql text) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_user);
  set local role authenticated;
  execute p_sql into v;
  reset role;
  return v;
end;
$$;
create function pg_temp.write_as(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v_state text; v_rows integer;
begin
  perform pg_temp.login_as(p_user);
  set local role authenticated;
  begin
    execute p_sql;
    get diagnostics v_rows = row_count;
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    reset role;
    return v_state;
  end;
  reset role;
  return v_rows::text;
end;
$$;

create function pg_temp.set_rule(p_user uuid, p_set text) returns text language sql as $$
  select pg_temp.write_as(p_user, 'update public.workspaces set ' || p_set || ' where id = ''d1a00000-0000-4000-8000-000000000002''')
$$;

-- ---------------------------------------------------------------- who may change them
insert into public.role_permissions (tenant_id, role_id, permission_key, scope)
select sp.tenant_id, sp.role_id, k, 'full' from public.staff_profiles sp cross join unnest(array['settings.workspaces.view', 'settings.workspaces.manage']) k
where sp.id = :a_manager on conflict do nothing;
select is(pg_temp.set_rule(:a_manager, 'display_name = ''Sample collection'''), '1', 'a person with the workspaces permission renames a workspace');
select is(pg_temp.set_rule(:a_manager, 'proof_of_delivery = ''photo'''), '42501', 'but does not set the proof of delivery');
select is(pg_temp.set_rule(:a_manager, 'is_team_allowed = false'), '42501', 'nor several staff on one order');
select is(pg_temp.set_rule(:a_manager, 'is_lead_worker_used = true'), '42501', 'nor the lead worker');
select is(pg_temp.set_rule(:a_manager, 'lead_worker_share_percent = 70'), '42501', 'nor the share of the lead worker');
select is(pg_temp.set_rule(:a_manager, 'team_split = ''set_percentages'''), '42501', 'nor how a team is paid');
select is(pg_temp.set_rule(:a_reception, 'proof_of_delivery = ''photo'''), '0', 'a person without the permission changes nothing');
select is(pg_temp.set_rule(:b_owner, 'proof_of_delivery = ''photo'''), '0', 'nor does the Super Admin of another company');
select is((select proof_of_delivery || is_team_allowed || is_lead_worker_used || team_split from public.workspaces where id = :ws_ls), 'nonetruefalseequal', 'so the rules stand as they were');
select is((select count(*)::int from public.workspace_team_rule_changes where workspace_id = :ws_ls), 0, 'and there is no history yet');
select is(pg_temp.set_rule(:a_owner, 'proof_of_delivery = ''photo_or_note'', is_team_allowed = true'), '1', 'the Super Admin sets the proof of delivery');
select is((select count(*)::int from public.workspace_team_rule_changes where workspace_id = :ws_ls), 0, 'which is not a pay rule, so no pay history');
select is(pg_temp.set_rule(:a_owner, 'lead_worker_share_percent = 101'), '23514', 'a share above 100 is refused');

-- ---------------------------------------------------------------- a change counts for orders finished after it
create function pg_temp.rule_at(p_at timestamptz) returns text language sql as $$
  select w.is_lead_worker_used || ' ' || w.team_split || ' ' || w.lead_worker_share_percent
  from public.workspaces x cross join lateral app.workspace_with_team_rule_at(x, p_at) w where x.id = 'd1a00000-0000-4000-8000-000000000002'
$$;
select is(pg_temp.set_rule(:a_owner, 'is_lead_worker_used = true, lead_worker_share_percent = 70'), '1', 'the Super Admin turns the lead worker on');
select is((select count(*)::int from public.workspace_team_rule_changes where workspace_id = :ws_ls and created_by = :a_owner and tenant_id = :tenant_a), 1, 'and the rule before it is kept, with who changed it');
select is(pg_temp.rule_at(now() - interval '1 hour'), 'false equal 50.00', 'an order finished an hour ago keeps the old rule');
select is(pg_temp.rule_at(now() + interval '1 minute'), 'true equal 70.00', 'one finished later has the new rule');
select is(pg_temp.rule_at(null), 'true equal 70.00', 'and so has one still open');
select is(pg_temp.write_as(:a_owner, 'update public.workspace_team_rule_changes set old_lead_worker_share_percent = 1'), '42501', 'nobody rewrites the history');
select is(pg_temp.write_as(:a_owner, 'delete from public.workspace_team_rule_changes'), '42501', 'or removes it');
select throws_ok('delete from public.workspace_team_rule_changes', '42501', null, 'not even past the permissions');
select is(pg_temp.read_as(:b_owner, 'select to_jsonb(count(*)) from public.workspace_team_rule_changes where workspace_id = ''d1a00000-0000-4000-8000-000000000002'''), '0'::jsonb, 'another company sees none of it');
select is(pg_temp.read_as(:a_owner, 'select to_jsonb(count(*)) from public.workspace_team_rule_changes where workspace_id = ''d1a00000-0000-4000-8000-000000000002'''), '1'::jsonb, 'the Super Admin does');

-- ---------------------------------------------------------------- the pay itself
-- Two people on an order finished before the change, two on one finished after it.
create function pg_temp.team_job(p_number text, p_done timestamptz) returns uuid language plpgsql as $$
declare v_id uuid;
begin
  insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text, stage_id, stage_changed_at,
                           first_entry_by, created_by, completed_at, completed_by)
  select 'd1000000-0000-4000-8000-000000000000', 'd1b00000-0000-4000-8000-000000000001', 'd1a00000-0000-4000-8000-000000000002', p_number,
         (select c.id from public.customers c where c.tenant_id = 'd1000000-0000-4000-8000-000000000000' order by c.created_at limit 1), 'phone', current_date, 'Team test',
         (select s.id from public.workspace_stages s where s.workspace_id = 'd1a00000-0000-4000-8000-000000000002' and s.tag = 'completed'), now(),
         'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003', p_done, 'd1c00000-0000-4000-8000-000000000001'
  returning id into v_id;
  insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role, is_lead_worker, created_by)
  values ('d1000000-0000-4000-8000-000000000000', v_id, 'd1c00000-0000-4000-8000-000000000006', 'assigned', true, 'd1c00000-0000-4000-8000-000000000003'),
         ('d1000000-0000-4000-8000-000000000000', v_id, 'd1c00000-0000-4000-8000-000000000007', 'accompanying', false, 'd1c00000-0000-4000-8000-000000000003');
  return v_id;
end;
$$;
update public.staff_profiles set is_incentive_approval_needed = false where tenant_id = :tenant_a;
select is(pg_temp.act('earnings_action', :a_owner, 'save_rule', jsonb_build_object('rule_name', 'Per order', 'workspace_ids', jsonb_build_array(:ws_ls),
  'basis', 'flat_per_job', 'flat_amount', 100, 'active_from', (current_date - 40)::text)), 'ok', 'an incentive of 100 for each order');
create temp table j as select pg_temp.team_job('LS-990001', now() - interval '2 hours') as before, pg_temp.team_job('LS-990002', now() + interval '1 second') as after;
create function pg_temp.pay(p_job uuid) returns text language sql as $$
  select coalesce(string_agg(split_part(s.full_name, ' ', 2) || ' ' || l.amount, ', ' order by s.full_name desc), '') from public.incentive_lines l
  join public.staff_profiles s on s.id = l.staff_id where l.job_id = p_job and l.status <> 'rejected'
$$;
select pg_temp.login_as(:a_owner);
select app.incentive_recalc_job(before, null), app.incentive_recalc_job(after, null) from j;
select is((select pg_temp.pay(before) from j), 'Field 50.00, Driver 50.00', 'worked out again, the older order is still shared equally');
select is((select pg_temp.pay(after) from j), 'Field 70.00, Driver 30.00', 'the newer one gives the lead worker 70 percent');
select is((pg_temp.read_as(:a_owner, format('select public.earnings_job(%L)', (select before from j))) -> 'shares'), 'null'::jsonb, 'and nobody is asked for shares on it');

select * from finish();
rollback;
