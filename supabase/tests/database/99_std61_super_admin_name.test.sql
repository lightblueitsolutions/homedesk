-- Standard 6.1 §0.1 (Ibrahim's answer 3, DL-3310): the built-in base_key 'owner' role shows as
-- "Super Admin"; the database key stays 'owner'. Both test companies, made after the migration,
-- carry the new name, and no company has a role still called "Owner" by default.
begin;
\ir _fixtures.psql

select plan(3);

select is((select name from public.roles where tenant_id = :tenant_a and base_key = 'owner'),
  'Super Admin', 'company A: the main admin role is shown as Super Admin');
select is((select name from public.roles where tenant_id = :tenant_b and base_key = 'owner'),
  'Super Admin', 'company B: the same, the key stays owner');
select is((select count(*) from public.roles where is_built_in and name = 'Owner'), 0::bigint,
  'no built-in role keeps the old name');

select * from finish();
rollback;
