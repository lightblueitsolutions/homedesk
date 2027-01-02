-- What a page refuses, a request without the page is refused too (DL-6050, card TC-P22M13-32).
begin;
\ir _fixtures.psql

select plan(15);

create function pg_temp.try_as(p_user uuid, p_sql text) returns text language plpgsql as $$
declare v_count bigint;
begin
  perform pg_temp.login_as(p_user);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql;
    get diagnostics v_count = row_count;
  exception when others then
    perform set_config('role', 'none', true);
    return sqlstate || ' ' || sqlerrm;
  end;
  perform set_config('role', 'none', true);
  return v_count::text;
end;
$$;
create function pg_temp.leave(p_user uuid, p_staff uuid) returns text language sql as $$
  select pg_temp.try_as(p_user, format($q$update public.staff_branches set is_active = not is_active where staff_id = %L and branch_id = 'd1b00000-0000-4000-8000-000000000001'$q$, p_staff)) $$;

-- ------------------------------------------------------------------ who works where
insert into public.staff_branches (tenant_id, staff_id, branch_id) values
  (:tenant_a, :a_owner, :a_branch_parent), (:tenant_a, :a_manager, :a_branch_parent), (:tenant_a, :a_field1, :a_branch_parent)
on conflict (staff_id, branch_id) do update set is_active = true;
select is(pg_temp.leave(:a_manager, :a_owner), '42501 Only the Owner can change the locations of a person in a manager-level or higher role.', 'a manager cannot take the Owner off a location');
select is((select is_active from public.staff_branches where staff_id = :a_owner and branch_id = :a_branch_parent), true, 'the Owner stays there');
select is(pg_temp.leave(:a_manager, :a_manager), '42501 You cannot change your own locations.', 'nor change their own locations');
select is(pg_temp.leave(:a_manager, :a_field1), '1', 'a person whose role they may give is theirs to place, as on the staff page');
select is(pg_temp.leave(:a_manager, :a_field1), '1', 'and to place back');
select is(pg_temp.leave(:a_owner, :a_manager), '1', 'the Owner places everybody');
select is(pg_temp.leave(:a_owner, :a_manager), '1', 'and places them back');
select is(pg_temp.leave(:a_field1, :a_field2), '0', 'somebody without the right changes nothing');

-- ------------------------------------------------------------------ the list of vouchers
set local session_replication_role = replica;
insert into public.vouchers (tenant_id, name, value_amount, workspace_ids, branch_ids, how_applied, code, budget_amount, valid_from, valid_to)
values (:tenant_a, 'Direct request test', 50, '{}', '{}', 'code', 'SECRET-50', 5000, now() - interval '1 day', now() + interval '30 days');
set local session_replication_role = origin;
select is(pg_temp.try_as(:a_field1, 'select id from public.vouchers'), '0', 'field staff read no voucher');
select is(pg_temp.try_as(:a_owner, $$select id, name from public.vouchers where name = 'Direct request test'$$), '1', 'who may open the vouchers or the referrals page reads the names');
select is(pg_temp.try_as(:b_owner, $$select id from public.vouchers where name = 'Direct request test'$$), '0', 'of their own company');
select matches(pg_temp.try_as(:a_owner, 'select code from public.vouchers'), '^42501 ', 'the code is not read from the table');
select matches(pg_temp.try_as(:a_field1, 'select budget_amount from public.vouchers'), '^42501 ', 'nor the budget');
select pg_temp.login_as(:a_owner);
select is((select x ->> 'code' from jsonb_array_elements(public.voucher_list()) x where x ->> 'name' = 'Direct request test'), 'SECRET-50', 'the vouchers page shows it as before');
select pg_temp.login_as(:a_field1);
select is(public.voucher_list(), null, 'and is closed for field staff');

select * from finish();
rollback;
