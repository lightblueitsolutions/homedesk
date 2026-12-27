-- Who runs a location follows the person's role and locations (DL-6030, card TC-P22M13-05).
begin;
\ir _fixtures.psql

select plan(26);

create function pg_temp.save_staff(p_who uuid, p_role uuid, p_branches uuid[]) returns text language plpgsql as $$
declare s public.staff_profiles; v_hint text;
begin
  select * into s from public.staff_profiles where id = p_who;
  perform pg_temp.login_as('d1c00000-0000-4000-8000-000000000001');
  perform app.admin_save_staff(jsonb_build_object('staff_id', s.id, 'full_name', s.full_name, 'username', s.username, 'mobile', s.mobile, 'email', coalesce(s.email, s.username || '@test.invalid'),
    'role_id', p_role, 'branch_ids', to_jsonb(p_branches), 'is_incentive_approval_needed', s.is_incentive_approval_needed, 'incentive_approver_staff_id', s.incentive_approver_staff_id));
  perform set_config('request.jwt.claims', '', true);
  return 'ok';
exception when others then get stacked diagnostics v_hint = pg_exception_hint; return coalesce(nullif(v_hint, ''), sqlerrm);
end;
$$;
create function pg_temp.manages(p_who uuid) returns text language sql as $$
  select coalesce(string_agg(b.name, ', ' order by b.name), '-') from public.branch_managers m join public.branches b on b.id = m.branch_id where m.staff_id = p_who and m.is_active $$;
-- What the person may see and run, as they are signed in.
create function pg_temp.runs(p_who uuid) returns text language plpgsql as $$
declare v text;
begin
  perform pg_temp.login_as(p_who);
  select coalesce(string_agg(b.name || case when app.manages_branch(b.id) then ' (manager)' else '' end, ', ' order by b.name), '-') into v
  from public.branches b where b.id = any (app.visible_branch_ids());
  perform set_config('request.jwt.claims', '', true);
  return v;
end;
$$;
select role_id as r_manager from public.staff_profiles where id = :a_manager \gset
select role_id as r_desk from public.staff_profiles where id = :a_reception \gset
\set one '''d1b00000-0000-4000-8000-000000000001'''
\set two '''d1b00000-0000-4000-8000-000000000002'''
-- The second location stands alone here, and a second manager runs the first one too.
update public.branches set parent_branch_id = null, in_charge_staff_id = null where id = :two;
insert into public.roles (id, tenant_id, name, copied_from_role_id) values ('d1e00000-0000-4000-8000-0000000007c1', :tenant_a, 'Area lead', :'r_manager');
insert into public.role_permissions (tenant_id, role_id, permission_key, scope, is_granted)
select tenant_id, 'd1e00000-0000-4000-8000-0000000007c1', permission_key, scope, is_granted from public.role_permissions where role_id = :'r_manager';
update public.staff_profiles set role_id = :'r_manager' where id = :a_cashier;
insert into public.branch_managers (tenant_id, branch_id, staff_id) values (:tenant_a, :one, :a_cashier);

select is(pg_temp.runs(:a_manager), 'Central Clinic (manager)', 'the manager runs the first location');

-- ---------------------------------------------------------------- the role
select is(pg_temp.save_staff(:a_manager, 'd1e00000-0000-4000-8000-0000000007c1', array[:one::uuid]), 'ok', 'a copy of the manager''s role');
select is(pg_temp.manages(:a_manager), 'Central Clinic', '... keeps the location');
select is(pg_temp.save_staff(:a_manager, :'r_desk', array[:one::uuid]), 'ok', 'a role at the front desk');
select is(pg_temp.manages(:a_manager), '-', '... ends it');
select is(pg_temp.runs(:a_manager), 'Central Clinic', 'they still work there, but do not run it');
select is(pg_temp.manages(:a_cashier), 'Central Clinic', 'the other manager stays');
select is((select count(*)::int from public.activity_log a join public.branch_managers m on m.id::text = a.record_id::text
           where a.record_type = 'branch_managers' and m.staff_id = :a_manager and a.created_by = :a_owner and a.new_values ->> 'is_active' = 'false'), 1, 'the activity log tells who did it');
select is(pg_temp.save_staff(:a_manager, :'r_manager', array[:one::uuid]), 'ok', 'the manager''s role again');
select is(pg_temp.manages(:a_manager), '-', '... does not bring the location back: the location''s page does');

-- ---------------------------------------------------------------- the location
update public.branch_managers set is_active = true where staff_id = :a_manager and branch_id = :one;
insert into public.branch_managers (tenant_id, branch_id, staff_id) values (:tenant_a, :two, :a_manager);
select is(pg_temp.save_staff(:a_manager, :'r_manager', array[:one::uuid, :two::uuid]), 'ok', 'two locations');
select is(pg_temp.manages(:a_manager), 'Central Clinic, North Collection Centre', '... and manager of both');
select is(pg_temp.save_staff(:a_manager, :'r_manager', array[:two::uuid]), 'ok', 'the first is taken off');
select is(pg_temp.runs(:a_manager), 'North Collection Centre (manager)', '... and only the second is left');

-- ---------------------------------------------------------------- the in-charge
update public.branches set parent_branch_id = :one where id = :two;
update public.staff_branches set is_active = true where staff_id = :a_reception;
insert into public.staff_branches (tenant_id, staff_id, branch_id) values (:tenant_a, :a_reception, :two) on conflict (staff_id, branch_id) do update set is_active = true;
update public.branches set in_charge_staff_id = :a_reception where id = :two;
select pg_temp.save_staff(:a_reception, :'r_desk', array[:one::uuid, :two::uuid]);
select is((select in_charge_staff_id from public.branches where id = :two), :a_reception::uuid, 'the in-charge who keeps the location stays');
select pg_temp.save_staff(:a_reception, :'r_desk', array[:one::uuid]);
select is((select in_charge_staff_id from public.branches where id = :two), null, 'the in-charge who leaves it does not');

-- ---------------------------------------------------------------- the table itself, without the pages
create function pg_temp.direct(p_who uuid, p_sql text) returns text language plpgsql as $$
declare n int; v_hint text;
begin
  perform pg_temp.login_as(p_who);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
    get diagnostics n = row_count;
  exception when others then get stacked diagnostics v_hint = pg_exception_hint; n := -1;
  end;
  perform set_config('role', 'none', true);
  perform set_config('request.jwt.claims', '', true);
  return case n when -1 then v_hint else n::text end;
end;
$$;
select pg_temp.save_staff(:a_manager, :'r_manager', array[:one::uuid]);
update public.branch_managers set is_active = true where staff_id = :a_manager and branch_id = :one;
select pg_temp.direct(:a_manager, format('update public.staff_branches set is_active = false where staff_id = %L and branch_id = %L', :a_cashier, :one));
select is(pg_temp.manages(:a_cashier), 'Central Clinic', 'a manager does not end the place of another manager');
update public.staff_branches set is_active = true where staff_id = :a_cashier and branch_id = :one;
select is(pg_temp.direct(:a_owner, format('update public.staff_branches set is_active = false where staff_id = %L and branch_id = %L', :a_cashier, :one)), '1', 'the Owner takes the location off');
select is(pg_temp.manages(:a_cashier), '-', '... and ends it');
select is(pg_temp.direct(:a_owner, format('insert into public.branch_managers (tenant_id, branch_id, staff_id) values (%L, %L, %L)', :tenant_a, :one, :a_verifier)), 'managers_invalid', 'nobody without the role becomes manager');
update public.staff_profiles set role_id = :'r_desk' where id = :a_cashier;
select is(pg_temp.direct(:a_owner, format('update public.branch_managers set is_active = true where staff_id = %L', :a_cashier)), 'managers_invalid', 'or is made one again');
select is(pg_temp.direct(:a_owner, format('update public.branch_managers set is_active = false where staff_id = %L', :a_manager)), '2', 'an entry can always be switched off');

-- ---------------------------------------------------------------- not on the list, and a closed location
update public.branch_managers set is_active = true where staff_id = :a_manager and branch_id = :two;
select pg_temp.save_staff(:a_manager, :'r_manager', array[:one::uuid]);
select is(pg_temp.manages(:a_manager), 'North Collection Centre', 'a location that was never on their list is taken away on its own page');
select is(pg_temp.save_staff(:a_manager, :'r_desk', array[:one::uuid]), 'ok', 'another role');
select is(pg_temp.manages(:a_manager), '-', '... ends every place');

select is((select count(*)::int from public.branch_managers where tenant_id = :tenant_b and is_active),
          (select count(*)::int from public.branch_managers where tenant_id = :tenant_b), 'nothing changes in another company');

select * from finish();
rollback;
