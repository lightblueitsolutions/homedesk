-- Slow-clicks audit, steps 6 and 9b: the security rule helpers keep their plans (DL-2835).
-- Tier C (tenant separation, permissions). Card TC-P9M34-01.
--
-- What was slow: every row level security rule asks small helper functions (current_tenant_id,
-- has_permission, is_owner, visible_branch_ids, can_see_job, ...), written in LANGUAGE sql. A
-- LANGUAGE sql function that cannot be inlined (all of them: they are security definer or set
-- search_path) is planned again on every single call. One call took about 0.2 ms, almost all of it
-- planning, and a page's queries make hundreds of them: a workspace board took about 115 ms on the
-- test database with two orders, and grew with every row.
--
-- The fix: the same helpers in LANGUAGE plpgsql, whose plans are kept for the whole connection.
-- Nothing else changes. Each helper keeps its exact query (the text is copied from the live
-- definition, not retyped), its name and arguments, its return type, STABLE, SECURITY DEFINER or
-- INVOKER, its SET search_path (and any other SET), its grants and its comment. Two details keep
-- the answer identical to the SQL version:
--   * "#variable_conflict use_column": a name that is both a column and an argument means the
--     column, as in LANGUAGE sql;
--   * "limit 1" over the query: LANGUAGE sql returns the first row and ignores the rest, where a
--     bare plpgsql RETURN (subquery) would fail on a second row.
-- Which helpers: every non-set-returning, STABLE, LANGUAGE sql function in schema app with a plain
-- (base, domain or enum) return type and a single statement. The few with several statements are
-- left as they are and named in the notice.
-- Same answers are proven by the whole database test suite (separation, permissions, every module)
-- passing unchanged, and by 99_speed_rls_helpers, which keeps a list of the converted helpers.
-- New helpers that rules call should be written in LANGUAGE plpgsql (docs/decision-log.md DL-2835).

do $conv$
declare
  r record;
  v_body text;
  v_sql text;
  v_n int := 0;
begin
  for r in
    select p.oid, p.proname, pg_get_function_identity_arguments(p.oid) as args,
           pg_get_function_arguments(p.oid) as fullargs,
           format_type(p.prorettype, null) as rettype, p.prosrc, p.prosecdef, p.provolatile, p.proconfig, p.proleakproof
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace join pg_language l on l.oid = p.prolang
    join pg_type t on t.oid = p.prorettype
    where n.nspname = 'app' and l.lanname = 'sql' and p.provolatile = 's' and not p.proretset
      and p.prokind = 'f' and t.typtype in ('b', 'd', 'e') and p.prosrc <> ''
      and coalesce(p.proargmodes::text, '') !~ '[obt]'
  loop
    v_body := btrim(r.prosrc, E' \n\t;');
    if position(';' in v_body) > 0 then
      raise notice 'skipped (several statements): app.%(%)', r.proname, r.args;
      continue;
    end if;
    v_sql := format(
      'create or replace function app.%I(%s) returns %s language plpgsql %s %s %s as %L',
      r.proname, r.fullargs, r.rettype,
      case r.provolatile when 's' then 'stable' end,
      case when r.prosecdef then 'security definer' else 'security invoker' end,
      coalesce((select string_agg(format('set %s = %L', split_part(c, '=', 1), substr(c, position('=' in c) + 1)), ' ')
                from unnest(r.proconfig) c), ''),
      E'#variable_conflict use_column\nbegin\n  return (select q.v from (\n' || v_body || E'\n  ) as q(v) limit 1);\nend;');
    execute v_sql;
    v_n := v_n + 1;
  end loop;
  raise notice 'converted % functions', v_n;
end;
$conv$;
