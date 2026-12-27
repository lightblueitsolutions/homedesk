-- Standard 8.1 §1.1 and §6.7: the server key opens no table directly, today or later. Everything
-- the server does with it goes through a database function. Decision DL-5945, card TC-P22M4-39.
begin;
\ir _fixtures.psql
select plan(10);

-- Every table, view and counter of HomeDesk, in whatever schema: all that belongs to the role the
-- migrations run as. Left out is what Supabase and its extensions made.
create temp table ours as
select c.oid, c.oid::regclass::text as name, c.relkind, n.nspname
from pg_class c join pg_namespace n on n.oid = c.relnamespace
where c.relkind in ('r', 'p', 'v', 'm', 'f', 'S') and pg_get_userbyid(c.relowner) = 'postgres'
  and n.nspname !~ '^pg_' and n.nspname not in ('information_schema', 'supabase_migrations', '_realtime')
  and not exists (select 1 from pg_depend d where d.objid = c.oid and d.deptype = 'e');
create temp table rights as
select string_agg(distinct a.privilege_type, ', ') as every_right from aclexplode(acldefault('r', 'postgres'::regrole)) a;

select cmp_ok((select count(*)::int from ours where relkind = 'r'), '>', 180, 'the walk sees the tables');
select is((select string_agg(name, ', ' order by name) from ours
           where relkind <> 'S' and has_table_privilege('service_role', oid, (select every_right from rights))),
          null, 'the server key reads and writes no table');
select is((select string_agg(o.name || '.' || a.attname, ', ') from ours o
           join pg_attribute a on a.attrelid = o.oid and a.attnum > 0 and not a.attisdropped
           where o.relkind <> 'S' and has_column_privilege('service_role', o.oid, a.attnum, 'select, insert, update, references')),
          null, 'nor any single column');
select is((select string_agg(name, ', ' order by name) from ours
           where case when relkind = 'S' then has_sequence_privilege('service_role', oid, 'usage, select, update') end),
          null, 'nor a counter');

create table public.zz_later (id bigserial primary key);
select is(has_table_privilege('service_role', 'public.zz_later', (select every_right from rights)),
          false, 'a table that comes later is closed too');
select is(has_sequence_privilege('service_role', 'public.zz_later_id_seq', 'usage, select, update'), false, 'and its counter');

select is((select string_agg(distinct coalesce(n.nspname, 'everywhere'), ', ') from pg_default_acl d
           left join pg_namespace n on n.oid = d.defaclnamespace, aclexplode(d.defaclacl) a
           where d.defaclrole = 'postgres'::regrole and d.defaclobjtype in ('r', 'S')
             and a.grantee in ('service_role'::regrole, 0) and (n.nspname is null or n.nspname in (select nspname from ours))),
          null, 'no schema hands out rights to the key when a table is made');

-- What it looks like for the server itself.
set local role service_role;
select throws_ok('select 1 from public.customers', '42501', null, 'the key cannot read a customer directly');
select throws_ok('update public.staff_profiles set status = status', '42501', null, 'or change a person');
select lives_ok($$select public.service_health()$$, 'and still runs its functions');
reset role;
select * from finish();
rollback;
