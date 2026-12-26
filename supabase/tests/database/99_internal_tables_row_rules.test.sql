-- Every table of the internal schemas has its row rules on, and nobody signed in may touch one (DL-5255).
begin;
\ir _fixtures.psql
select plan(2);
select is((select string_agg(n.nspname || '.' || c.relname, ', ' order by 1) from pg_class c join pg_namespace n on n.oid = c.relnamespace
           where n.nspname in ('app', 'app_auth', 'booking_private', 'field_private', 'locate_private') and c.relkind in ('r', 'p') and not c.relrowsecurity),
  null, 'row rules are on for every internal table');
select is((select string_agg(distinct n.nspname || '.' || c.relname, ', ') from pg_class c join pg_namespace n on n.oid = c.relnamespace,
             unnest(array['anon', 'authenticated']) r, unnest(array['select', 'insert', 'update', 'delete']) p
           where n.nspname in ('app', 'app_auth', 'booking_private', 'field_private', 'locate_private') and c.relkind in ('r', 'p') and has_table_privilege(r, c.oid, p)),
  null, 'and no signed-in or signed-out visitor has a right on one');
select * from finish();
rollback;
