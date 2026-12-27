-- Standard 8.1 §7.3: everybody sees the Organisation ID of their own company on My profile, next to
-- their User ID. Decision DL-5942, card TC-P22M4-27.
begin;
\ir _fixtures.psql
select plan(9);
create function pg_temp.id_as(p_user uuid) returns text language plpgsql as $$
declare v text;
begin
  if p_user is null then
    perform set_config('request.jwt.claims', '', true);
    perform set_config('role', 'anon', true);
  else
    perform pg_temp.login_as(p_user);
    perform set_config('role', 'authenticated', true);
  end if;
  begin
    execute 'select public.my_organisation_id()' into v;
  exception when others then
    v := 'error ' || sqlstate;
  end;
  reset role;
  return v;
end $$;
select organisation_id as org_a from public.tenants where id = :tenant_a \gset
select organisation_id as org_b from public.tenants where id = :tenant_b \gset

select is(pg_temp.id_as(:a_owner), :'org_a', 'the Super Admin');
select is(pg_temp.id_as(:a_manager), :'org_a', 'a manager');
select is(pg_temp.id_as(:a_field1), :'org_a', 'and field staff read their own company''s ID');
select is(pg_temp.id_as(:b_owner), :'org_b', 'another company''s people read theirs, never this one');
select is(pg_temp.id_as(null), 'error 42501', 'a visitor may not ask');
select is(pg_temp.id_as(:super_admin), null, 'a platform person has no company of their own');
update public.staff_profiles set status = 'suspended', suspended_at = now() where id = :a_field1;
select is(pg_temp.id_as(:a_field1), null, 'a suspended person reads nothing');
-- What was closed stays closed.
select pg_temp.login_as(:a_manager);
set local role authenticated;
select is((select count(*)::int from public.organisation_ids()), 0, 'the list of organisation IDs stays with the Super Admin');
select throws_ok('select organisation_id from public.tenants', '42501', null, 'and the column itself is read by nobody');
reset role;
select * from finish();
rollback;
