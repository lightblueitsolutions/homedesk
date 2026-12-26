// Turns the code catalogue (src/core/permissions/catalogue.ts) into the SQL that loads it into the
// database (standard 6.1, "Catalogues generated from code"). Pure: the generator script writes the
// result to supabase/catalogue/permission_keys.sql, and a unit test fails when that file differs.
import {
  ALL_PERMISSIONS,
  SETTINGS_LEGACY,
  areaOf,
  moduleOf,
} from "../src/core/permissions/catalogue.ts";

const q = (s: string) => `'${s.replace(/'/g, "''")}'`;

export function permissionCatalogueSql(): string {
  const PERMISSIONS = ALL_PERMISSIONS;
  const rows = PERMISSIONS.map((p, i) => `  (${q(p.key)}, ${q(moduleOf(p.key))}, ${(i + 1) * 10})`);
  const keys = PERMISSIONS.map((p) => q(p.key)).join(", ");
  const scoped = PERMISSIONS.filter((p) => p.scopes && p.scopes.length > 1);
  const cases = scoped
    .map((p) => `    when ${q(p.key)} then array[${(p.scopes ?? []).map(q).join(", ")}]`)
    .join("\n");
  const areas = PERMISSIONS.filter((p) => areaOf(p.key))
    .map((p) => `    when ${q(p.key)} then ${q(areaOf(p.key)!)}`)
    .join("\n");
  const legacy = Object.entries(SETTINGS_LEGACY)
    .filter(([, k]) => k)
    .map(([screen, k]) => `    when ${q(screen)} then ${q(k!)}`)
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

-- Standard 6.1 §8.5: the key that already opens and changes each Settings screen (null: Owner only).
create or replace function app.settings_legacy_key(p_screen text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case p_screen
${legacy}
    else null
  end
$$;
revoke all on function app.settings_legacy_key(text) from public, anon;
grant execute on function app.settings_legacy_key(text) to authenticated, service_role;

-- May the signed-in person use this Settings screen (view, manage or delete)? The Owner; or the
-- screen's own key (manage or delete also give view); or, unless p_legacy is false (parts that
-- are the Owner's alone today), the key that already gave the screen. Only ever adds to today.
create or replace function app.may_setting(p_screen text, p_action text, p_legacy boolean default true)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_legacy text;
begin
  if app.current_tenant_id() is null then
    return false;
  end if;
  if coalesce(app.is_owner(), false) then
    return true;
  end if;
  -- An AI app never reaches the parts that are the Owner's alone, even when the Owner's own session
  -- started it: app.is_owner() already says no to it, and the Owner's keys must not say yes.
  if not p_legacy and app.session_is_ai_connector() then
    return false;
  end if;
  if app.has_permission('settings.' || p_screen || '.' || p_action) then
    return true;
  end if;
  if p_action = 'view' and (app.has_permission('settings.' || p_screen || '.manage')
                            or app.has_permission('settings.' || p_screen || '.delete')) then
    return true;
  end if;
  if p_legacy then
    v_legacy := app.settings_legacy_key(p_screen);
    if v_legacy is not null and app.has_permission(v_legacy) then
      return true;
    end if;
  end if;
  return false;
end;
$$;
revoke all on function app.may_setting(text, text, boolean) from public, anon;
grant execute on function app.may_setting(text, text, boolean) to authenticated, service_role;
`;
}
