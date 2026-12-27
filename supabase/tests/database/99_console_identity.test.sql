-- Product Admin Console (standard 8.1 §24.2): the Product ID and the locked, never reused numbers.
-- Never prints the Product ID: every check answers yes or no. Cards TC-P24M12-01, -02.
begin;
\ir _fixtures.psql

select plan(49);

-- ===========================================================================
-- 1. One Product ID, made once, following 24.2
-- ===========================================================================
select is((select count(*)::int from public.product_identity), 1, 'there is exactly one Product ID');
select ok((select app.product_id_is_valid(product_id) from public.product_identity), 'it follows every rule of 24.2');

select ok(app.product_id_is_valid('hT7mQz4KpW9xRb2'), 'a mixed 15-character ID is accepted');
select ok(not app.product_id_is_valid(v), 'refused: ' || why) from (values
  ('hT7mQz4KpW9xRb',   'one character short'),
  ('hT7mQz4KpW9xRb23', 'one character long'),
  ('hT7mQz4KpW9-Rb2',  'a symbol'),
  ('ht7mqz4kpw9xrb2',  'no capital'),
  ('HT7MQZ4KPW9XRB2',  'no small letter'),
  ('hTpmQzWKpWcxRbd',  'no digit'),
  ('hT7mQz4KpW9xR02',  'look-alike 0'),
  ('hT7mQz4KpW9xRO2',  'look-alike O'),
  ('hT7mQz4KpW9xRo2',  'look-alike o'),
  ('hT7mQz4KpW9xR12',  'look-alike 1'),
  ('hT7mQz4KpW9xRl2',  'look-alike l'),
  ('hT7mQz4KpW9xRI2',  'look-alike I'),
  ('hT777z4KpW9xRb2',  'three of the same in a row'),
  ('hT4567zKpW9xRb2',  'four digits going up'),
  ('hT7654zKpW9xRb2',  'four digits going down'),
  ('h7aBcD4KpW9xRb2',  'four letters going up, any case'),
  ('h7dCbA4KpW9xRb2',  'four letters going down'),
  ('h7DESK4KpW9xRb2',  'a word of four letters')) as x(v, why);

-- Locked forever, for everyone, the database owner included.
select throws_ok($$ update public.product_identity set product_id = 'hT7mQz4KpW9xRb2' $$, '42501', null, 'the Product ID cannot be changed');
select throws_ok($$ update public.product_identity set created_at = now() $$, '42501', null, 'not even its date');
select throws_ok($$ delete from public.product_identity $$, '42501', null, 'it cannot be deleted');
select throws_ok($$ truncate public.product_identity $$, '42501', null, 'it cannot be emptied');
select throws_ok($$ insert into public.product_identity (product_id) values ('hT7mQz4KpW9xRb2') $$, '23505', null, 'there can never be a second one');

-- No server or browser role reads it directly.
select is_empty($$ select grantee, privilege_type from information_schema.role_table_grants
                   where table_schema = 'public' and table_name = 'product_identity'
                     and grantee in ('anon', 'authenticated', 'service_role', 'PUBLIC') $$,
                'no app role has any right on the Product ID table');

-- ===========================================================================
-- 2. Organisation IDs: locked, never fancy, never used again
-- ===========================================================================
-- The server role opens no table any more (DL-5945). The right is given back inside this test, so that
-- the guard behind it still has to answer.
grant all on public.tenants to service_role;
set local role service_role;
select throws_ok(format('update public.tenants set organisation_id = %L where id = %L', '7294815360', :tenant_a), '42501', null,
                 'the service role cannot change an Organisation ID');
reset role;
select throws_ok(format('update public.tenants set organisation_id = %L where id = %L', '7294815360', :tenant_a), '42501', null,
                 'nor can the database owner');

alter table public.tenants disable trigger a0_p4_write_guard;
create function pg_temp.new_company(p_id uuid) returns text language sql as $$
  insert into public.tenants (id, organisation_id, legal_name, display_name) values (p_id, '7294815360', 'Gone Company', 'Gone Company') returning organisation_id $$;
create temp table org as select pg_temp.new_company('f3000000-0000-4000-8000-000000000000') as id;
select isnt((select id from org), '7294815360', 'nobody can choose an Organisation ID, the database owner included');
set local role service_role;
create temp table org2 as with x as (insert into public.tenants (organisation_id, legal_name, display_name) values ('7294815360', 'Chosen Ltd', 'Chosen Ltd') returning id)
  select id from x;
reset role;
select isnt((select organisation_id from public.tenants where id = (select id from org2)), '7294815360', 'nor the service role');
select is((select count(*)::int from public.retired_org_ids where organisation_id = (select id from org)), 0,
          'a number in use is not on the retired list');
-- A hard delete (never done by the product) still keeps the number away for good.
set local session_replication_role = replica;
delete from public.tenant_subscriptions where tenant_id = 'f3000000-0000-4000-8000-000000000000';
set local session_replication_role = origin;
create function pg_temp.wipe(p uuid) returns void language plpgsql as $$
declare t text;
begin
  -- As the removal does: the company's own rows first.
  perform app.p4_remove_tenant_data(p);
  set local session_replication_role = replica;
  for t in select c.table_name from information_schema.columns c join information_schema.tables x
             on x.table_schema = c.table_schema and x.table_name = c.table_name and x.table_type = 'BASE TABLE'
           where c.table_schema = 'public' and c.column_name = 'tenant_id' and c.table_name <> 'tenants' loop
    execute format('delete from public.%I where tenant_id = $1', t) using p;
  end loop;
  set local session_replication_role = origin;
  delete from public.tenants where id = p;
end $$;
select lives_ok($$ select pg_temp.wipe('f3000000-0000-4000-8000-000000000000') $$, 'the company row is gone');
select is((select count(*)::int from public.retired_org_ids where organisation_id = (select id from org)), 1,
          'its Organisation ID is on the retired list');
select throws_ok($$ delete from public.retired_org_ids $$, '42501', null, 'the retired list cannot be emptied');
select throws_ok($$ update public.retired_org_ids set organisation_id = '1' $$, '42501', null, 'nor changed');
select throws_ok($$ truncate public.retired_org_ids $$, '42501', null, 'nor truncated');
select is_empty($$ select grantee from information_schema.role_table_grants
                   where table_schema = 'public' and table_name = 'retired_org_ids'
                     and grantee in ('anon', 'authenticated', 'service_role', 'PUBLIC') $$,
                'no app role has any right on the retired list');

-- The one rule for numbers that look chosen (2.1, 7.3).
select ok(not app.number_is_fancy('7294815360') and not app.number_is_fancy('48210937'), 'ordinary numbers pass');
select ok(app.number_is_fancy(v), 'looks chosen: ' || v) from unnest(array['7222215360', '7123415360', '7294876530', '1829009281', '48888937', '43210937', '12344321']) v;

-- The two checks of the draw, each made to fail on purpose.
create temp table seen (n text);
create or replace function app.number_is_fancy(p_number text) returns boolean language plpgsql volatile set search_path = '' as $$
begin insert into pg_temp.seen values (p_number); return (select count(*) from pg_temp.seen) <= 3; end $$;
create temp table got as select app.generate_organisation_id() as v;
select is((select v from got), (select n from seen offset 3 limit 1), 'three draws that look chosen are thrown away, the fourth is used');
truncate seen; truncate got;
create or replace function app.number_is_fancy(p_number text) returns boolean language plpgsql volatile set search_path = '' as $$
begin
  insert into pg_temp.seen values (p_number);
  if (select count(*) from pg_temp.seen) = 1 then insert into public.retired_org_ids (organisation_id) values (p_number); end if;
  return false;
end $$;
insert into got select app.generate_organisation_id();
select is((select v from got), (select n from seen offset 1 limit 1), 'a draw that is on the retired list is thrown away: it is never issued again');
select is((select count(*)::int from seen), 2, 'one draw more, no other');
select * from finish();
rollback;
