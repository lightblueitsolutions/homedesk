import { scopesOf, type Scope } from "@/core/permissions/catalogue";

/** Scopes a role may give a permission (the catalogue's list, also app.permission_scopes). */
export function permissionScopes(key: string): Scope[] {
  return [...scopesOf(key)];
}

/** Permission keys grouped by module, in catalogue order. */
export function groupPermissions(
  keys: Array<{ key: string; module: string; sort_order: number }>,
): Array<{ module: string; keys: string[] }> {
  const groups = new Map<string, string[]>();
  for (const k of [...keys].sort((a, b) => a.sort_order - b.sort_order)) {
    groups.set(k.module, [...(groups.get(k.module) ?? []), k.key]);
  }
  return [...groups].map(([module, ks]) => ({ module, keys: ks }));
}
