import { t } from "@/core/i18n";

/**
 * A permission's label: from access.json, or from the owning module's own language file
 * (`<module>.permissions.<rest of key>`), so a module adding permissions keeps its labels with it.
 */
export function permissionLabel(key: string): string {
  const own = `access.permissions.${key}`;
  const fromAccess = t(own);
  if (fromAccess !== own) return fromAccess;
  const [module, ...rest] = key.split(".");
  const theirs = `${module}.permissions.${rest.join(".")}`;
  const fromModule = t(theirs);
  return fromModule !== theirs ? fromModule : key;
}
