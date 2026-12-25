-- Audit SEC-07 (DL-5370, card TC-P17M1-06): staff see only names of people in the branches they can
-- see (now or before), those branches' managers and company-wide people. "All branches" sees the
-- whole company. Never another company.
begin;
\ir _fixtures.psql

select plan(23);

create function pg_temp.sees(p_viewer uuid, p_target uuid) returns boolean
language plpgsql as $$
declare v boolean;
begin
  perform pg_temp.login_as(p_viewer);
  perform set_config('role', 'authenticated', true);
  select exists (select 1 from public.staff_directory() d where d.id = p_target) into v;
  perform set_config('role', 'none', true);
  return v;
end;
$$;

-- A second top-level branch, "South", with its own person; field 1 works in the child branch only.
insert into public.branches (id, tenant_id, name, trade_name, address, pin_code, phone)
values ('d1b00000-0000-4000-8000-0000000000f7', :tenant_a, 'South', 'South trade', '7 South Road, Kochi', '682009', '4840000097');
delete from public.staff_branches where staff_id in (:a_field2, :a_field1);
insert into public.staff_branches (tenant_id, staff_id, branch_id) values
  (:tenant_a, :a_field2, 'd1b00000-0000-4000-8000-0000000000f7'),
  (:tenant_a, :a_field1, :a_branch_child);

select is(pg_temp.sees(:a_reception, :a_cashier), true, 'reception sees a colleague of the same branch');
select is(pg_temp.sees(:a_reception, :a_field2), false, 'reception does not see a name from another branch');
select is(pg_temp.sees(:a_field2, :a_reception), false, 'nor the other way round');
select is(pg_temp.sees(:a_field2, :a_field2), true, 'a person always sees their own name');
select is(pg_temp.sees(:a_reception, :a_field1), false, 'nor someone who works only in the branch below');

select is(pg_temp.sees(:a_field2, :a_owner), true, 'the Owner, who acts in every branch, is named everywhere');
select is(pg_temp.sees(:a_reception, :a_manager), true, 'the branch''s manager is named');
select is(pg_temp.sees(:a_field1, :a_manager), true, 'and so is the manager of the branch above');
select is(pg_temp.sees(:a_field2, :a_manager), false, 'but not another branch''s manager');

select is(pg_temp.sees(:a_manager, :a_field1), true, 'a branch manager sees the people of the branch below');
select is(pg_temp.sees(:a_manager, :a_field2), false, 'a branch manager does not see other branches, though the role manages staff');

select is(pg_temp.sees(:a_owner, :a_field2), true, 'the Owner sees every name');
select is(pg_temp.sees(:a_owner, :b_owner), false, 'never a name from another company');
select is(pg_temp.sees(:a_reception, :b_owner), false, 'nor does anyone else');
select is(pg_temp.sees(:b_owner, :a_owner), false, 'company B does not see company A');

-- Moved to South: old orders of the parent branch still show the name.
update public.staff_branches set is_active = false where staff_id = :a_cashier;
insert into public.staff_branches (tenant_id, staff_id, branch_id)
values (:tenant_a, :a_cashier, 'd1b00000-0000-4000-8000-0000000000f7');
select is(pg_temp.sees(:a_reception, :a_cashier), true, 'someone who worked in the branch before is still named there');
select is(pg_temp.sees(:a_cashier, :a_reception), false, 'but no longer sees the old branch''s names');

-- A manager who no longer manages the branch and has no branch link is still named on its old orders.
update public.staff_branches set is_active = false where staff_id = :a_manager;
delete from public.staff_branches where staff_id = :a_manager;
update public.branch_managers set is_active = false where staff_id = :a_manager;
select is(pg_temp.sees(:a_reception, :a_manager), true, 'a former manager is still named in the branch');
update public.branch_managers set is_active = true where staff_id = :a_manager;

-- Who has read an announcement to the whole company: names of own branches, a count of the rest.
insert into public.announcements (id, tenant_id, title, message, show_from, show_until, created_by)
values ('d1a10000-0000-4000-8000-0000000000f7', :tenant_a, 'To everyone', 'Hello', now(), now() + interval '1 day', :a_owner);
create function pg_temp.readers(p_viewer uuid) returns jsonb
language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.login_as(p_viewer);
  perform set_config('role', 'authenticated', true);
  v := public.announcements_readers('d1a10000-0000-4000-8000-0000000000f7');
  perform set_config('role', 'none', true);
  return v;
end;
$$;
select ok(not (pg_temp.readers(:a_manager) -> 'readers') @> (select jsonb_build_array(jsonb_build_object('name', full_name)) from public.staff_profiles where id = :a_field2)
          and (pg_temp.readers(:a_manager) -> 'readers') @> (select jsonb_build_array(jsonb_build_object('name', full_name)) from public.staff_profiles where id = :a_reception),
  'a branch manager reads the names of their own branches only');
select ok((pg_temp.readers(:a_manager) ->> 'others')::int > 0, 'and a count of the rest');
select is(jsonb_array_length(pg_temp.readers(:a_manager) -> 'readers') + (pg_temp.readers(:a_manager) ->> 'others')::int,
          jsonb_array_length(pg_temp.readers(:a_owner) -> 'readers'), 'together they are everyone it was sent to');
select is((pg_temp.readers(:a_owner) ->> 'others')::int, 0, 'the Owner reads every name');

insert into public.role_permissions (tenant_id, role_id, permission_key, scope, is_granted)
select :tenant_a, sp.role_id, 'access.all_branches', 'full', true from public.staff_profiles sp where sp.id = :a_reception
on conflict (role_id, permission_key) do update set is_granted = true, scope = 'full';
select is(pg_temp.sees(:a_reception, :a_field2), true, 'a role with "All branches" sees every name');

select * from finish();
rollback;
