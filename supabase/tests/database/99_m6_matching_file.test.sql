-- M6, bill matching: who may download a saved result, and that every download is in the audit trail.
begin;
\ir _fixtures.psql
select no_plan();

-- The server-only door: the answer, or {"error": rule key}.
create function pg_temp.door(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v jsonb; v_hint text; v_state text; v_session uuid;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  begin
    v := public.reconciliation_action(v_session, '198.51.100.60'::inet, p_action, p_args);
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
    v := jsonb_build_object('error', coalesce(nullif(v_hint, ''), v_state));
  end;
  perform set_config('role', 'none', true);
  perform app.set_visitor_ip(null);
  return v;
end;
$$;
create function pg_temp.exported() returns integer language sql as $$
  select count(*)::int from public.activity_log where action = 'insights.report.exported' and new_values ->> 'report' = 'bill_matching' $$;
create function pg_temp.save(p_tenant uuid, p_branch uuid, p_by uuid) returns uuid language sql as $$
  insert into public.reconciliation_uploads (tenant_id, branch_id, file_name, column_map, compared_from, compared_to, row_count, request_key, created_by)
  values (p_tenant, p_branch, 'bills.csv', '{}', '2024-03-01', '2024-03-31', 1, gen_random_uuid(), p_by) returning id $$;
create temp table made as select pg_temp.save(:tenant_a, :a_branch_parent, :a_owner) as here, pg_temp.save(:tenant_b, :b_branch, :b_owner) as theirs;
insert into public.reconciliation_rows (tenant_id, upload_id, result, invoice_number, file_row_number, billing_amount, created_by)
select :tenant_a, here, 'billing_only', 'X-' || n, n, 5, :a_owner from made, generate_series(1, 3) n;
-- The rights are set here, so the test does not hang on which roles have them at the start.
delete from public.role_permissions where permission_key = 'insights.export_data' and tenant_id = :tenant_a;
insert into public.role_permissions (tenant_id, role_id, permission_key, scope, is_granted)
select distinct :tenant_a::uuid, sp.role_id, k, 'full', true from public.staff_profiles sp, unnest(array['insights.reconciliation_upload', 'insights.export_data']) k
where sp.id = :a_manager::uuid on conflict (role_id, permission_key) do update set is_granted = true;

create function pg_temp.ask(p_user uuid, p_format text default 'xlsx', p_id uuid default null) returns text language sql as $$
  select coalesce(d ->> 'error', case when d ->> 'id' = x.id::text then 'given' end)
  from (select coalesce(p_id, (select here from made)) as id) x, pg_temp.door(p_user, 'file', jsonb_build_object('id', x.id, 'format', p_format)) d $$;

select is(pg_temp.ask(:a_owner), 'given', 'the Owner may');
select is(pg_temp.ask(:a_manager, 'pdf'), 'given', 'a manager with both rights may');
select is(pg_temp.exported(), 2, 'each one is in the audit trail');
select is((select new_values - 'report' from public.activity_log where action = 'insights.report.exported' and new_values ->> 'format' = 'pdf' order by created_at desc limit 1),
  '{"to": "2024-03-31", "from": "2024-03-01", "rows": 3, "format": "pdf"}'::jsonb, 'with the kind of file, the dates and how many lines');
select is(pg_temp.ask(:a_cashier), 'not_allowed', 'matching without "Export data" is not enough');
select is(pg_temp.ask(:a_field1), 'not_allowed', 'nor is neither');
select is(pg_temp.ask(:a_owner, 'xlsx', (select theirs from made)), 'not_allowed', 'nobody gets another company''s');
select is(pg_temp.ask(:a_owner, 'exe'), 'value_invalid', 'only the three kinds of file');
select is(pg_temp.door(:a_owner, 'file', '{"id": "x", "format": "csv"}') ->> 'error', 'value_invalid', 'only a real result');
select is(pg_temp.door(:a_owner, 'other', '{}') ->> 'error', 'value_invalid', 'an unknown action');
create function pg_temp.may(p_user uuid, p_id uuid default null) returns boolean language plpgsql as $$
declare v boolean;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  v := public.reconciliation_may_download(coalesce(p_id, (select here from made)));
  perform set_config('role', 'none', true);
  return v;
end;
$$;
grant select on made to authenticated;
select is(pg_temp.may(:a_manager), true, 'the button is there for who may');
select is(pg_temp.may(:a_cashier), false, 'and not for who may not');
select is(pg_temp.may(:a_owner, (select theirs from made)), false, 'nor on another company''s');
insert into public.staff_module_exclusions (tenant_id, staff_id, branch_id, area) values (:tenant_a, :a_manager, :a_branch_parent, 'insights');
select is(pg_temp.ask(:a_manager), 'not_allowed', 'Insights switched off at that location: not any more');
select is(pg_temp.may(:a_manager), false, 'and the button goes');
select is(pg_temp.exported(), 2, 'what was refused is not in the trail');

-- The report files belong to the Insights part of the plan, this one too.
insert into public.tenant_module_overrides (tenant_id, module_key, override_state) values (:tenant_a, 'insights', 'off')
on conflict (tenant_id, module_key) do update set override_state = 'off';
select is(pg_temp.may(:a_owner), false, 'Insights not in the plan: no file, as with every report');
select is(pg_temp.ask(:a_owner), 'not_allowed', 'also when asked for directly');

select * from finish();
rollback;
