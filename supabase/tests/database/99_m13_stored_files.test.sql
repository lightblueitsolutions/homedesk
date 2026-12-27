-- Stored photos, documents and report files, asked straight from the store (M13). Every file of both
-- companies lies in the store. Each person of each company asks for each file by its address, tries to
-- put a file at it, to replace it, to move or to remove it. Nobody reaches a file of the other company,
-- whatever the address looks like. The live updates of the database are looked at here as well.
begin;
\ir _fixtures.psql
\ir _doors.psql

select plan(12);

insert into storage.objects (bucket_id, name)
select distinct b, n from (
  select 'attachments' as b, storage_path as n from public.attachments
  union all select 'staff-documents', storage_path from public.staff_documents
  union all select 'report-files', storage_path from public.export_jobs) x
where n is not null and not exists (select 1 from storage.objects o where o.bucket_id = b and o.name = n);

create temp table files as
select o.id, o.bucket_id, o.name, split_part(o.name, '/', 1) as of_tenant from storage.objects o;
select is((select string_agg(b || ' ' || left(t.id::text, 2), ', ' order by b, t.id) from unnest(array['attachments', 'staff-documents', 'report-files']) b cross join (values (:tenant_a::uuid), (:tenant_b::uuid)) t(id)
           where not exists (select 1 from files f where f.bucket_id = b and f.of_tenant = t.id::text)), null, 'each store holds files of both companies');
select is((select string_agg(distinct a.purpose, ' ' order by a.purpose) from public.attachments a join files f on f.name = a.storage_path where a.tenant_id = :tenant_b),
          (select string_agg(distinct a.purpose, ' ' order by a.purpose) from public.attachments a join files f on f.name = a.storage_path where a.tenant_id = :tenant_a), 'and every kind of photo on both sides');

create temp table people as select id, tenant_id, user_id from public.staff_profiles where status = 'active' and user_id is not null;
create temp table asked (person uuid, tenant uuid, what text, bucket text, name text, got text);
grant all on files, people, asked to authenticated, service_role;

-- One try, taken back at once.
create function pg_temp.try_store(p_sql text) returns text language plpgsql as $$
declare v_n bigint; v text;
begin
  begin
    execute p_sql;
    get diagnostics v_n = row_count;
    raise exception 'back %', v_n using errcode = 'P0B0B';
  exception when sqlstate 'P0B0B' then v := sqlerrm;
    when insufficient_privilege then v := 'refused';
    when unique_violation then v := 'taken';
  end;
  return v;
end;
$$;

do $$
declare
  p record;
  f record;
  v text;
begin
  for p in select * from people loop
    perform pg_temp.login_as(p.user_id);
    set local role authenticated;
    insert into asked select p.id, p.tenant_id, 'read', o.bucket_id, o.name, 'back 1' from storage.objects o;
    for f in select * from files where bucket_id <> 'attachments' or of_tenant <> p.tenant_id::text loop
      insert into asked values (p.id, p.tenant_id, 'replace', f.bucket_id, f.name, pg_temp.try_store(format('update storage.objects set metadata = ''{}'' where id = %L', f.id)));
      insert into asked values (p.id, p.tenant_id, 'remove', f.bucket_id, f.name, pg_temp.try_store(format('delete from storage.objects where id = %L', f.id)));
      insert into asked values (p.id, p.tenant_id, 'put', f.bucket_id, f.name, pg_temp.try_store(format('insert into storage.objects (bucket_id, name) values (%L, %L)', f.bucket_id, f.name || '.new')));
      insert into asked values (p.id, p.tenant_id, 'move', f.bucket_id, f.name, pg_temp.try_store(format('update storage.objects set name = %L where id = %L', replace(f.name, f.of_tenant, p.tenant_id::text), f.id)));
    end loop;
    reset role;
  end loop;
end;
$$;
reset role;

select is((select string_agg(distinct left(person::text, 8) || ' ' || bucket || ' ' || name, e'\n') from asked where what = 'read' and split_part(name, '/', 1) <> tenant::text), null, 'nobody reads or lists a file of the other company');
select cmp_ok((select count(*)::int from asked where what = 'read' and tenant = :tenant_a), '>', 5, 'while the first company reads its own');
select cmp_ok((select count(*)::int from asked where what = 'read' and tenant = :tenant_b), '>', 2, 'and the second too');
select is((select string_agg(distinct left(person::text, 8) || ' ' || bucket, ', ') from asked where what = 'read' and bucket <> 'attachments'), null,
          'staff documents and report files are never read straight from the store, not by a Super Admin either');
select is((select string_agg(distinct what || ' ' || bucket || ': ' || got, e'\n') from asked where what <> 'read' and got not in ('refused', 'back 0')), null,
          'nobody puts, replaces, moves or removes a file of the other company, or a document or report file of the own');

-- A new file of the own company that no record speaks of, and a record of somebody else.
create temp table odd (n text, name text);
insert into odd
select 'own company, other customer', :tenant_a || '/customers/' || (select val from world where tenant = :tenant_b and name = 'customer') || '/' || gen_random_uuid() || '.jpg'
union all select 'own company, other order', :tenant_a || '/customers/' || (select val from world where tenant = :tenant_a and name = 'customer') || '/jobs/' || (select val from world where tenant = :tenant_b and name = 'job') || '/' || gen_random_uuid() || '.jpg'
union all select 'up and across', :tenant_a || '/customers/../../' || (select name from files where bucket_id = 'attachments' and of_tenant = :tenant_b order by name limit 1)
union all select 'in capitals', upper(:tenant_b) || substr(x.name, 37) from (select name from files where bucket_id = 'attachments' and of_tenant = :tenant_b order by name limit 1) x
union all select 'a slash in front', '/' || x.name from (select name from files where bucket_id = 'attachments' and of_tenant = :tenant_b order by name limit 1) x
union all select 'no record', :tenant_a || '/customers/' || (select val from world where tenant = :tenant_a and name = 'customer') || '/' || gen_random_uuid() || '.jpg'
union all select 'no company', 'customers/a.jpg'
union all select 'an unknown shape', :tenant_a || '/other/' || gen_random_uuid() || '.jpg';
grant all on odd to authenticated;
select pg_temp.login_as(:a_owner);
set local role authenticated;
select is((select string_agg(n || ': ' || r, ', ') from (select n, pg_temp.try_store(format('insert into storage.objects (bucket_id, name) values (''attachments'', %L)', name)) as r from odd) x where r <> 'refused'), null,
          'a Super Admin puts no file at an address that no own record speaks of');
select is((select string_agg(n, ', ') from odd where n not in ('no record') and app.can_use_attachment_path(name)), null, 'and such an address opens nothing');
reset role;

-- A visitor without a sign-in.
select set_config('request.jwt.claims', '{"role":"anon"}', true);
select is((select string_agg(policyname, ', ') from pg_policies where schemaname in ('storage', 'realtime') and roles && array['anon', 'public']::name[]), null, 'no rule of the store is for visitors');
select is((select string_agg(id, ', ') from storage.buckets where public), null, 'no store is open to the public');
select is((select string_agg(schemaname || '.' || tablename, ', ') from pg_publication_tables), null, 'no table sends live updates to anybody');

select * from finish();
rollback;
