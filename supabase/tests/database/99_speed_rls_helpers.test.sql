-- The row level security helpers keep their plans (DL-2835, card TC-P9M34-01).
begin;
\ir _fixtures.psql

select plan(6);

-- 1. Every app helper that a security rule calls is plpgsql (planned once per connection), apart
--    from those written with several statements, which stay as they were.
select is((
  select coalesce(string_agg(distinct p.proname, ', '), '')
  from pg_policies pol
  cross join lateral regexp_matches(coalesce(pol.qual, '') || ' ' || coalesce(pol.with_check, ''), 'app\.([a-z_0-9]+)\(', 'g') m
  join pg_proc p on p.proname = m[1]
  join pg_namespace n on n.oid = p.pronamespace and n.nspname = 'app'
  join pg_language l on l.oid = p.prolang
  where l.lanname = 'sql' and position(';' in btrim(p.prosrc, E' \n\t;')) = 0), '',
  'every helper the security rules call keeps its plan (plpgsql)');

-- 2. The conversion kept who the helpers run as and their fixed search path.
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'app' and p.proname in ('current_tenant_id', 'current_staff_id', 'has_permission',
             'is_owner', 'is_owner_person', 'permission_scope', 'visible_branch_ids', 'session_user_id',
             'session_is_ai_connector', 'is_super_admin', 'is_platform_support', 'can_see_job')
             and p.prosecdef and p.proconfig @> array['search_path=""']), 12,
          'the main helpers are still security definer with an empty search path');

-- 3. Signed-in people and visitors have the same rights on them as before.
select ok(not has_function_privilege('anon', 'app.session_user_id()', 'execute'), 'visitors still cannot run session_user_id');
select ok(has_function_privilege('authenticated', 'app.current_tenant_id()', 'execute'), 'signed-in people can still run current_tenant_id');

-- 4. Same answers: the AI-session clause is still in permission_scope and is_owner (DL-1005).
select ok(pg_get_functiondef('app.permission_scope(text)'::regprocedure) ~ 'is_owner_person'
          and pg_get_functiondef('app.permission_scope(text)'::regprocedure) !~ 'ai_connector_allows',
          'permission_scope has no AI allow-list any more (standard 6.1 §22, DL-3904)');
select ok(pg_get_functiondef('app.is_owner()'::regprocedure) ~ 'session_is_ai_connector',
          'is_owner keeps the AI-session clause');

select * from finish();
rollback;
