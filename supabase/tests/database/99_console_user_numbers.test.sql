-- User IDs (standard 8.1 §7.3): 8 digits for every person, locked, never used again. Card TC-P24M12-03.
begin;
\ir _fixtures.psql
select plan(17);

select is((select count(*)::int from public.staff_profiles where user_number is null), 0, 'every person has a User ID');
select ok((select bool_and(user_number ~ '^[1-9][0-9]{7}$' and not app.number_is_fancy(user_number)) from public.staff_profiles),
          'each is 8 digits, never starts with 0 and never looks chosen');
select is((select count(*) from public.staff_profiles), (select count(distinct user_number) from public.staff_profiles),
          'no two people share one, across every company');

-- A new person gets one, whatever the caller sends.
create temp table made as select * from public.staff_profiles limit 0;
grant all on made to authenticated;
with x as (
  insert into public.staff_profiles (tenant_id, full_name, username, mobile, role_id, user_number)
  select :tenant_a, 'New Person', 'new.person.m12', '+919000000123', role_id, '48210937'
  from public.staff_profiles where id = :a_reception returning *)
insert into made select * from x;
select ok((select user_number ~ '^[1-9][0-9]{7}$' from made), 'a new person gets a User ID');
select isnt((select user_number from made), '48210937', 'nobody can choose one');

-- Locked for everyone.
select throws_ok(format('update public.staff_profiles set user_number = %L where id = %L', '48210937', :a_reception), '42501', null,
                 'the database owner cannot change a User ID');
select throws_ok(format('update public.staff_profiles set user_number = null where id = %L', :a_reception), '42501', null, 'nor clear it');
set local role service_role;
select throws_ok(format('update public.staff_profiles set user_number = %L where id = %L', '48210937', :a_reception), '42501', null,
                 'the service role cannot change a User ID');
reset role;
select lives_ok(format('update public.staff_profiles set full_name = %L where id = %L', 'Renamed Person', :a_reception), 'other changes still save');

-- Deleted: the number is retired for good.
select lives_ok($$ delete from public.staff_profiles where id = (select id from made) $$, 'a person''s row is hard-deleted');
select is((select count(*)::int from public.retired_user_numbers where user_number = (select user_number from made)), 1,
          'the User ID is on the retired list');
select throws_ok($$ delete from public.retired_user_numbers $$, '42501', null, 'the retired list cannot be emptied');
select throws_ok($$ update public.retired_user_numbers set user_number = '48210937' $$, '42501', null, 'nor changed');
select throws_ok($$ truncate public.retired_user_numbers $$, '42501', null, 'nor truncated');
select is_empty($$ select grantee from information_schema.role_table_grants
                   where table_schema = 'public' and table_name = 'retired_user_numbers'
                     and grantee in ('anon', 'authenticated', 'service_role', 'PUBLIC') $$, 'no app role has any right on it');

-- Removing a company retires every number of its people.
create temp table nums as select user_number from public.staff_profiles where tenant_id = :tenant_b;
select lives_ok(format('select app.p4_remove_tenant_data(%L)', :tenant_b), 'a company is removed');
select is((select count(*)::int from nums n where not exists (select 1 from public.retired_user_numbers r where r.user_number = n.user_number)), 0,
          'every User ID of a removed company is retired');
select * from finish();
rollback;
