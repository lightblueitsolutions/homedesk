-- M5: people's own reports (docs/reports.md section 4, DL-5816 to DL-5819).
-- Covers: the bases and columns offered to each person; making, changing and removing; columns in any
-- order; filters and moving periods; sharing with roles of the same company only; a reader's own rows
-- and columns; wrong use; two-company separation.
begin;
\ir _fixtures.psql
\ir _m5_month.psql
select no_plan();

\set parent_id '''d1b00000-0000-4000-8000-000000000001'''
create function pg_temp.door(p_user uuid, p_action text, p_args jsonb) returns jsonb
language plpgsql as $$
declare v_hint text; v_state text; v_session uuid; v_out jsonb;
begin
  perform pg_temp.login_as(p_user);
  v_session := (current_setting('request.jwt.claims')::jsonb ->> 'session_id')::uuid;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
  v_out := public.reports_action(v_session, '198.51.100.80', p_action, p_args);
  perform set_config('role', 'none', true);
  return v_out;
exception when others then
  perform set_config('role', 'none', true);
  get stacked diagnostics v_hint = pg_exception_hint, v_state = returned_sqlstate;
  return jsonb_build_object('error', case when v_hint ~ '^[a-z_]+$' then v_hint else v_state || ' ' || sqlerrm end);
end;
$$;
create function pg_temp.save(p_user uuid, p_more jsonb) returns jsonb language sql as $$ select pg_temp.door(p_user, 'save_own', jsonb_build_object(
  'name', 'My orders', 'base', 'jobs', 'columns', '["stage", "job_number", "sales"]'::jsonb, 'filters', '{}'::jsonb, 'shared_role_ids', '[]'::jsonb) || p_more) $$;
create function pg_temp.own(p_user uuid, p_id text, p_filters jsonb default '{}', p_page int default 1, p_size int default 50) returns jsonb
language sql as $$ select pg_temp.read_as(p_user, format('select public.own_report_run(%L, %L, %L, %L)', p_id,
  jsonb_build_object('from', app.tenant_today('d1000000-0000-4000-8000-000000000000') - 20, 'to', app.tenant_today('d1000000-0000-4000-8000-000000000000') - 1) || p_filters, p_page, p_size)) $$;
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
create function pg_temp.role_of(p_user uuid) returns uuid language sql as $$ select role_id from public.staff_profiles where id = p_user $$;
create function pg_temp.mine(p_user uuid) returns jsonb language sql as $$ select pg_temp.read_as(p_user, 'select public.own_report_list()') $$;
create function pg_temp.col_keys(p_run jsonb) returns text language sql as $$ select string_agg(x ->> 'key', ' ' order by n) from jsonb_array_elements(p_run -> 'columns') with ordinality c(x, n) $$;

-- ======================================================================== what is offered
create temp table op as select pg_temp.read_as(:a_owner, 'select public.own_report_options()') as v;
select is((select string_agg(b ->> 'base', ' ' order by n) from op, jsonb_array_elements(v -> 'bases') with ordinality x(b, n)), 'jobs invoice_rows payments customers incentive_lines', 'the Owner picks from five bases');
select is((select count(*) from op, jsonb_array_elements(v -> 'roles') r where not exists (select 1 from public.roles ro where ro.id = (r ->> 'id')::uuid and ro.tenant_id = :tenant_a)), 0::bigint, 'and shares with roles of this company');
select is((select string_agg(b ->> 'base', ' ' order by n) from jsonb_array_elements(pg_temp.read_as(:a_cashier, 'select public.own_report_options()') -> 'bases') with ordinality x(b, n)), 'invoice_rows payments incentive_lines', 'the cashier only the money bases');
select is(pg_temp.read_as(:a_reception, 'select public.own_report_options()'), null, 'without a report permission there is nothing to make');
select is(pg_temp.mine(:a_field1), null, 'nor a list');

-- ======================================================================== making one
create temp table a as select pg_temp.save(:a_owner, '{}') as v;
select ok((v ->> 'id') is not null, 'the Owner makes a report') from a;
create temp table r as select pg_temp.own(:a_owner, a.v ->> 'id', jsonb_build_object('branch_id', :parent_id)) as v from a;
select is(pg_temp.col_keys(v), 'stage job_number sales', 'the columns come in the chosen order') from r;
select is((v ->> 'count')::int, 5, 'every order entered in the period') from r;
select is(pg_temp.total(v, 'sales'), 1850.50, 'with the same recorded sales as every other report') from r;
select is(pg_temp.cell(v, 'job_number', 'PD-950001', 'sales')::numeric, 900.00, 'per order') from r;
select is(v ->> 'name', 'My orders', 'under its own name') from r;
select is(pg_temp.save(:a_owner, '{}') ->> 'error', 'name_taken', 'a second one with the same name is refused');
select is(pg_temp.save(:a_owner, '{"name": " x "}') ->> 'error', 'name_invalid', 'and a name too short');
select is(pg_temp.save(:a_owner, '{"name": "Wrong base", "base": "staff_profiles"}') ->> 'error', 'value_invalid', 'and a base that is not offered');
select is(pg_temp.save(:a_owner, '{"name": "Wrong column", "columns": ["stage", "password"]}') ->> 'error', 'value_invalid', 'and a column that does not exist');
select is(pg_temp.save(:a_owner, '{"name": "Twice", "columns": ["stage", "stage"]}') ->> 'error', 'value_invalid', 'and a column chosen twice');
select is(pg_temp.save(:a_owner, '{"name": "None", "columns": []}') ->> 'error', 'value_invalid', 'and no column at all');
select is(pg_temp.save(:a_owner, '{"name": "Odd filter", "filters": {"from": "yesterday"}}') ->> 'error', 'value_invalid', 'and a filter that makes no sense');
select is(pg_temp.save(:a_owner, '{"name": "Odd period", "filters": {"period": "always"}}') ->> 'error', 'value_invalid', 'or an unknown period');
select is(pg_temp.save(:a_reception, '{"name": "No right"}') ->> 'error', 'not_allowed', 'reception may not make reports');
select is(pg_temp.save(:a_cashier, '{"name": "Orders"}') ->> 'error', 'not_allowed', 'nor the cashier one on orders');

-- Every base answers, every column of it.
select isnt(pg_temp.read_as(:a_owner, format('select public.own_report_preview(%L, %L, %L)', b ->> 'base',
  (select array_agg(c ->> 'key') from jsonb_array_elements(b -> 'columns') c), '{"period": "all"}')) ->> 'count', null, (b ->> 'base') || ': every column can be shown')
from op, jsonb_array_elements(v -> 'bases') b;

-- ======================================================================== filters and moving periods
create temp table f as select pg_temp.save(:a_owner, jsonb_build_object('name', 'Last 30 days, other workspace', 'filters', jsonb_build_object('period', 'last_30', 'workspace_ids', jsonb_build_array(:ws_ls), 'branch_id', :parent_id))) as v;
create temp table fr as select pg_temp.read_as(:a_owner, format('select public.own_report_run(%L)', v ->> 'id')) as v from f;
select is(v ->> 'to' || ' ' || (v ->> 'from'), (:today)::text || ' ' || (:today - 29)::text, 'a moving period ends today') from fr;
select ok((v ->> 'count')::int >= 1 and not exists (select 1 from jsonb_array_elements(v -> 'rows') x where x ->> 1 not like 'LS-%'), 'and the kept workspace filter works') from fr;
select is(pg_temp.read_as(:a_owner, $$select public.own_report_preview('jobs', '{job_number}', '{"period": "last_month"}')$$) ->> 'to', (date_trunc('month', :today)::date - 1)::text, 'last month ends on its last day');

-- ======================================================================== sharing
select is(pg_temp.save(:a_owner, jsonb_build_object('name', 'Foreign role', 'shared_role_ids', jsonb_build_array(pg_temp.role_of(:b_owner)))) ->> 'error', 'value_invalid', 'a role of another company is refused');
select is(pg_temp.save(:a_owner, '{"name": "No such role", "shared_role_ids": ["d1fe0000-0000-4000-8000-00000000dead"]}') ->> 'error', 'value_invalid', 'and a role that does not exist');
select is(pg_temp.own(:a_manager, v ->> 'id'), null, 'not shared: a colleague gets nothing') from a;
create temp table sh as select pg_temp.save(:a_owner, jsonb_build_object('id', a.v ->> 'id', 'name', 'My orders', 'columns', '["job_number", "branch", "customer", "sales"]'::jsonb,
  'filters', jsonb_build_object('branch_id', :a_branch_child), 'shared_role_ids', jsonb_build_array(pg_temp.role_of(:a_manager), pg_temp.role_of(:a_cashier), pg_temp.role_of(:a_field1)))) as v from a;
select is(sh.v ->> 'id', a.v ->> 'id', 'the Owner changes and shares it') from sh, a;
select ok(exists (select 1 from jsonb_array_elements(pg_temp.mine(:a_manager)) x where x ->> 'id' = a.v ->> 'id' and not (x ->> 'is_mine')::boolean), 'the manager sees it in the list, as shared') from a;
select is((select x -> 'shared_role_ids' from jsonb_array_elements(pg_temp.mine(:a_manager)) x where x ->> 'id' = a.v ->> 'id'), null, 'without who else has it') from a;
create temp table mr as select pg_temp.own(:a_manager, a.v ->> 'id', '{}') as v from a;
select ok((select bool_and((b)::uuid = any (array(select branch_id from public.branch_managers where staff_id = :a_manager union select branch_id from public.staff_branches where staff_id = :a_manager
    union select c.id from public.branches c join public.branch_managers m on m.branch_id = c.parent_branch_id where m.staff_id = :a_manager)))
  from mr, jsonb_array_elements_text(v -> 'branch_ids') b), 'the reader gets rows of their own locations');
select is(pg_temp.own(:a_cashier, v ->> 'id'), null, 'the cashier has no right to orders: nothing, although it is shared') from a;
select is(pg_temp.own(:a_field1, v ->> 'id'), null, 'nor field staff') from a;
select ok(not coalesce(pg_temp.mine(:a_cashier), '[]') @> jsonb_build_array(jsonb_build_object('id', a.v ->> 'id')), 'and it is not in the cashier''s list') from a;
select pg_temp.grant_key(:a_manager, 'insights.view_money_reports', false);

select is(pg_temp.col_keys(pg_temp.own(:a_manager, v ->> 'id')) like '%sales%', false, 'a reader without money reports does not get the money column') from a;
select is(pg_temp.own(:a_manager, v ->> 'id') -> 'totals', '{}'::jsonb, 'nor its total') from a;
select is(pg_temp.save(:a_manager, jsonb_build_object('id', v ->> 'id', 'name', 'Taken over', 'columns', '["stage"]'::jsonb)) ->> 'error', 'not_found', 'only the person who made it changes it') from a;
select is(pg_temp.save(:a_manager, '{"name": "With money"}') ->> 'error', 'value_invalid', 'nobody picks a column they may not see');
select is(pg_temp.door(:a_manager, 'remove_own', jsonb_build_object('id', v ->> 'id')) ->> 'error', 'not_found', 'or removes it') from a;

-- ======================================================================== removing
select is(pg_temp.door(:a_owner, 'remove_own', jsonb_build_object('id', v ->> 'id')) ->> 'ok', 'true', 'the Owner removes it') from a;
select is(pg_temp.own(:a_owner, v ->> 'id'), null, 'then it is gone for them') from a;
select is(pg_temp.own(:a_manager, v ->> 'id'), null, 'and for readers') from a;
select ok((select archived_at is not null from public.saved_reports where id = (v ->> 'id')::uuid), 'the record is kept') from a;
select ok((pg_temp.save(:a_owner, '{}') ->> 'id') is not null, 'and the name is free again');
select is((select count(*) from public.activity_log where action like 'insights.saved_report%' and record_id = (v ->> 'id')::uuid), 3::bigint, 'made, changed and removed are in the audit trail') from a;

-- ======================================================================== another company
create temp table b as select pg_temp.save(:b_owner, '{"name": "B orders"}') as v;
select is(pg_temp.own(:a_owner, v ->> 'id'), null, 'another company''s own report answers nothing') from b;
select is(pg_temp.save(:a_owner, jsonb_build_object('id', v ->> 'id', 'name', 'Mine now')) ->> 'error', 'not_found', 'and cannot be changed') from b;
select ok(not pg_temp.own(:b_owner, v ->> 'id')::text like '%PD-95%', 'their report holds their orders only') from b;
select ok(pg_temp.own(:b_owner, v ->> 'id')::text like '%TD-950001%', 'which are there') from b;
select pg_temp.login_as(:a_owner);
set local role authenticated;
select throws_ok($$insert into public.saved_reports (tenant_id, owner_staff_id, name, base, columns) values ('d1000000-0000-4000-8000-000000000000', 'd1c00000-0000-4000-8000-000000000001', 'Direct', 'jobs', '["stage"]')$$, '42501', null, 'nobody writes to the table directly');
reset role;

select * from finish();
rollback;
