-- Gate G6: two-tenant separation, for every tenant table, in both directions and for several roles.
-- A table that has a tenant_id but no fixture rows for both tenants fails here, so a new table
-- cannot ship without its separation test (Playbook 10.1 item 7).
begin;
\ir _fixtures.psql

create temp table sep_results as
  select 'A owner' as who, r.* from pg_temp.separation_checks(:a_owner, :tenant_a, :tenant_b, true) r
  union all
  select 'A manager', r.* from pg_temp.separation_checks(:a_manager, :tenant_a, :tenant_b) r
  union all
  select 'A field staff', r.* from pg_temp.separation_checks(:a_field1, :tenant_a, :tenant_b) r
  union all
  select 'B owner', r.* from pg_temp.separation_checks(:b_owner, :tenant_b, :tenant_a, true) r
  union all
  select 'B field staff', r.* from pg_temp.separation_checks(:b_field, :tenant_b, :tenant_a) r;
grant select on sep_results to authenticated;

-- Signed-out visitors (anon) can read nothing at all from any table.
create temp table anon_results as
  select c.relname::text as table_name from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind = 'r';

create function pg_temp.anon_reads(p_table text) returns text
language plpgsql as $$
declare v_count bigint;
begin
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  perform set_config('role', 'anon', true);
  begin
    execute format('select count(*) from public.%I', p_table) into v_count;
    perform set_config('role', 'none', true);
    return 'read ' || v_count || ' rows';
  exception when insufficient_privilege then
    perform set_config('role', 'none', true);
    return 'refused';
  end;
end;
$$;

select plan(
  (select count(*)::int from sep_results)
  + (select count(*)::int from anon_results)
  + (select count(*)::int from sep_results where who = 'A owner' and check_name = 'read')
  + 3
);

select ok(passed, format('%s: %s %s (%s)', who, check_name, table_name, detail))
from sep_results order by table_name, who, check_name;

select is(pg_temp.anon_reads(table_name), 'refused', format('signed-out visitor cannot read %s', table_name))
from anon_results order by table_name;

-- The super admin sees rows of both tenants in every tenant table (Phase 1 section 3.3).
select pg_temp.login_as(:super_admin);
set local role authenticated;
create function pg_temp.tenant_count(p_table text) returns bigint
language plpgsql as $$
declare v bigint;
begin
  execute format('select count(distinct tenant_id) from public.%I', p_table) into v;
  return v;
end;
$$;
select is(pg_temp.tenant_count(table_name), 2::bigint, format('super admin sees both tenants in %s', table_name))
from sep_results where who = 'A owner' and check_name = 'read' order by table_name;
reset role;

-- A Locked or Disabled user belongs to no tenant and sees nothing.
update public.staff_profiles set status = 'locked' where id = :a_reception;
select pg_temp.login_as(:a_reception);
set local role authenticated;
select is((select count(*) from public.tenant_settings), 0::bigint, 'a locked user sees no tenant data');
reset role;
update public.staff_profiles set status = 'disabled', disabled_at = now(), disabled_reason = 'Left' where id = :a_cashier;
select pg_temp.login_as(:a_cashier);
set local role authenticated;
select is((select count(*) from public.branches), 0::bigint, 'a disabled user sees no tenant data');
reset role;

-- A user with a sign-in but no staff profile and no platform role sees nothing.
insert into auth.users (id, email) values ('0f000000-0000-4000-8000-000000000001', 'stranger@test.invalid');
select pg_temp.login_as('0f000000-0000-4000-8000-000000000001');
set local role authenticated;
select is((select count(*) from public.staff_profiles), 0::bigint, 'a stranger with a sign-in sees no staff');
reset role;

select * from finish();
rollback;
