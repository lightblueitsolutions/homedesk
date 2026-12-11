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
-- (base, domain or enum) return type and a single statement. A body with any ';' in it (a second
-- statement, or a ';' inside a comment) is left as it is and named in the notice; none of those is
-- called by a rule.
-- Same answers are proven by the whole database test suite (separation, permissions, every module)
-- passing unchanged, and by 99_speed_rls_helpers, which keeps a list of the converted helpers.
-- New helpers that rules call should be written in LANGUAGE plpgsql (docs/decision-log.md DL-2835).

do $conv$
declare
  r record;
  v_body text;
  v_def text;
  v_head text;
  v_n int := 0;
begin
  for r in
    select p.oid, p.proname, pg_get_function_identity_arguments(p.oid) as args, p.prosrc
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace join pg_language l on l.oid = p.prolang
    join pg_type t on t.oid = p.prorettype
    where n.nspname = 'app' and l.lanname = 'sql' and p.provolatile = 's' and not p.proretset
      and p.prokind = 'f' and t.typtype in ('b', 'd', 'e') and p.prosrc <> ''
      and coalesce(p.proargmodes::text, '') !~ '[obt]'
      -- Only helpers Postgres can never inline (security definer or a SET clause); an inlinable
      -- one is already fast and would lose inlining as plpgsql.
      and (p.prosecdef or p.proconfig is not null)
  loop
    v_body := btrim(r.prosrc, E' \n\t;');
    if position(';' in v_body) > 0 then
      raise notice 'kept as it is (a semicolon in the body): app.%(%)', r.proname, r.args;
      continue;
    end if;
    -- The live definition, as Postgres prints it: name, arguments, return type, STABLE, SECURITY
    -- DEFINER, every SET clause, exactly as they are. Only the language and the body change.
    v_def := pg_get_functiondef(r.oid);
    v_head := split_part(v_def, E'AS $function$', 1);
    if v_head = v_def or position(E'\n LANGUAGE sql\n' in v_head) = 0 then
      raise exception 'Unexpected definition shape for app.%(%); conversion stopped.', r.proname, r.args;
    end if;
    v_head := replace(v_head, E'\n LANGUAGE sql\n', E'\n LANGUAGE plpgsql\n');
    execute v_head || 'AS ' || quote_literal(
      E'#variable_conflict use_column\nbegin\n  return (select q.v from (\n' || v_body || E'\n  ) as q(v) limit 1);\nend;');
    v_n := v_n + 1;
  end loop;
  raise notice 'converted % helpers to plpgsql', v_n;
end;
$conv$;
