-- A new customer belongs to the branch where they were created (Phase 1 section 6.2, DL-5417).
begin;
\ir _fixtures.psql

select no_plan();

create function pg_temp.as_user(p_user uuid, p_sql text) returns text
language plpgsql as $$
declare v text; v_hint text;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql into v;
  exception when others then
    get stacked diagnostics v_hint = pg_exception_hint;
    perform set_config('role', 'none', true);
    return 'error ' || coalesce(nullif(v_hint, ''), sqlstate);
  end;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

-- One order recorded by reception through the server-only door, as the app does.
create function pg_temp.entry(p_mobile text, p_branch uuid) returns uuid
language plpgsql as $$
declare v jsonb; v_session uuid := gen_random_uuid();
begin
  insert into app_auth.sessions (session_id, user_id, kind, tenant_id, staff_id, needs_code)
  select v_session, sp.user_id, 'staff', sp.tenant_id, sp.id, false
  from public.staff_profiles sp where sp.id = 'd1c00000-0000-4000-8000-000000000001';
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform set_config('role', 'service_role', true);
  v := public.jobs_action(v_session, '198.51.100.80'::inet, 'create_first_entry', jsonb_build_object('entry',
    jsonb_build_object('branch_id', p_branch, 'workspace_ids', jsonb_build_array('d1a00000-0000-4000-8000-000000000002'),
      'mobile', p_mobile, 'customer_name', 'Branch Test', 'order_source', 'phone', 'needs_text', 'Test request',
      'new_address', jsonb_build_object('address_text', '7 Field Road', 'pin_code', '682020'))));
  perform set_config('role', 'none', true);
  return (v -> 'data' -> 'jobs' -> 0 ->> 'id')::uuid;
end;
$$;

create temp table t (k text primary key, id uuid);
insert into t values ('new', pg_temp.entry('9700011001', :a_branch_parent));
select is((select c.preferred_branch_id from public.customers c where c.mobile = '+919700011001' and c.tenant_id = :tenant_a),
  :a_branch_parent::uuid, 'a customer created with an order gets that order''s branch');

insert into public.customers (tenant_id, mobile, name, source, created_at)
values (:tenant_a, '+919700011002', 'Known before', 'phone', now() - interval '1 day');
insert into t values ('old', pg_temp.entry('9700011002', :a_branch_parent));
select ok((select c.preferred_branch_id is null and c.last_job_at is not null from public.customers c
           where c.mobile = '+919700011002' and c.tenant_id = :tenant_a),
  'a customer who was already there is left as they were');

insert into public.customers (tenant_id, mobile, name, source, preferred_branch_id)
values (:tenant_a, '+919700011003', 'Has a branch', 'phone', :a_branch_child);
insert into t values ('own', pg_temp.entry('9700011003', :a_branch_parent));
select is((select c.preferred_branch_id from public.customers c where c.mobile = '+919700011003' and c.tenant_id = :tenant_a),
  :a_branch_child::uuid, 'a branch already chosen is never replaced');

-- The file import: the branch chosen on the screen.
select is(pg_temp.as_user(:a_owner, format($$select public.import_customers(
  '[{"line": 2, "mobile": "9700011004", "name": "From a file"}]'::jsonb, false, %L) ->> 'new'$$, :a_branch_child)), '1',
  'a file is imported for one branch');
select is((select c.preferred_branch_id from public.customers c where c.mobile = '+919700011004' and c.tenant_id = :tenant_a),
  :a_branch_child::uuid, 'its new customers belong to that branch');
select is(pg_temp.as_user(:a_owner, $$select public.import_customers(
  '[{"line": 2, "mobile": "9700011005", "name": "Old app"}]'::jsonb, false) ->> 'new'$$), '1',
  'an app that sends no branch still imports');
select is(pg_temp.as_user(:a_owner, $$select public.import_customers(
  '[{"line": 2, "mobile": "9700011006", "name": "Elsewhere"}]'::jsonb, false, 'e2b00000-0000-4000-8000-000000000001') ->> 'new'$$),
  'error branch_invalid', 'another company''s branch is refused');
select is((select count(*) from public.customers where mobile = '+919700011006'), 0::bigint, 'and nothing is saved');
select ok(not has_function_privilege('anon', 'public.import_customers(jsonb, boolean, uuid)', 'execute'),
  'the import is not open to visitors');

select * from finish();
rollback;
