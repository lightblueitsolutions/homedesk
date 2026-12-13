// Turns the code catalogue (src/core/permissions/catalogue.ts) into the SQL that loads it into the
// database (standard 6.1, "Catalogues generated from code"). Pure: the generator script writes the
// result to supabase/catalogue/permission_keys.sql, and a unit test fails when that file differs.
import { PERMISSIONS, areaOf, moduleOf } from "../src/core/permissions/catalogue.ts";

const q = (s: string) => `'${s.replace(/'/g, "''")}'`;

export function permissionCatalogueSql(): string {
  const rows = PERMISSIONS.map((p, i) => `  (${q(p.key)}, ${q(moduleOf(p.key))}, ${(i + 1) * 10})`);
  const keys = PERMISSIONS.map((p) => q(p.key)).join(", ");
  const scoped = PERMISSIONS.filter((p) => p.scopes && p.scopes.length > 1);
  const cases = scoped
    .map((p) => `    when ${q(p.key)} then array[${(p.scopes ?? []).map(q).join(", ")}]`)
    .join("\n");
  const areas = PERMISSIONS.filter((p) => areaOf(p.key))
    .map((p) => `    when ${q(p.key)} then ${q(areaOf(p.key)!)}`)
    .join("\n");
  return `-- GENERATED from src/core/permissions/catalogue.ts by scripts/generate-permission-catalogue.ts.
-- Do not edit by hand: change the catalogue and run \`npm run generate:permissions\`.
-- Idempotent (standard 6.1): upsert every key, then remove keys no longer in code, assignments first.

insert into public.permission_keys (key, module, sort_order) values
${rows.join(",\n")}
on conflict (key) do update
  set module = excluded.module, sort_order = excluded.sort_order
  where public.permission_keys.module is distinct from excluded.module
     or public.permission_keys.sort_order is distinct from excluded.sort_order;

delete from public.role_permissions where permission_key not in (${keys});
delete from public.permission_keys where key not in (${keys});

-- The reach each key may be given at (the catalogue's scopes).
create or replace function app.permission_scopes(p_key text)
returns text[]
language sql
immutable
set search_path = ''
as $$
  select case p_key
${cases}
    else array['full']
  end
$$;

-- The area each key belongs to (standard 6.4: a person can lose an area at one location).
create or replace function app.permission_area(p_key text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case p_key
${areas}
    else null
  end
$$;
revoke all on function app.permission_area(text) from public, anon;
grant execute on function app.permission_area(text) to authenticated, service_role;
`;
}
