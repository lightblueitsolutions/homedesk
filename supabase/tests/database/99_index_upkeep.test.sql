-- Indexes: every link to another table can be followed without reading the whole table, also in the inner schemas (the
-- public one is checked table by table in 00_catalogue), and no index is kept twice (DL-5861).
begin;
select plan(2);

select is_empty($$
  select c.conrelid::regclass, c.conname
  from pg_constraint c
  where c.contype = 'f' and c.connamespace in ('public'::regnamespace, 'app'::regnamespace, 'app_auth'::regnamespace)
    and not exists (select 1 from pg_index i where i.indrelid = c.conrelid and i.indisvalid
                    and (i.indkey::int2[])[0:cardinality(c.conkey) - 1] @> c.conkey)
  order by 1, 2
$$, 'every foreign key of our own tables has an index');

select is_empty($$
  select a.indrelid::regclass, a.indexrelid::regclass, b.indexrelid::regclass
  from pg_index a
  join pg_index b on b.indrelid = a.indrelid and b.indexrelid > a.indexrelid and b.indkey = a.indkey and b.indclass = a.indclass
    and b.indcollation = a.indcollation and b.indoption = a.indoption
    and pg_get_expr(b.indpred, b.indrelid) is not distinct from pg_get_expr(a.indpred, a.indrelid)
    and pg_get_expr(b.indexprs, b.indrelid) is not distinct from pg_get_expr(a.indexprs, a.indrelid)
  join pg_class t on t.oid = a.indrelid and t.relnamespace in ('public'::regnamespace, 'app'::regnamespace, 'app_auth'::regnamespace)
  order by 1, 2
$$, 'no table has the same index twice');

select * from finish();
rollback;
