// Audit SCOPE-02 (DL-5320): modules and permissions whose feature is not built yet are never
// shown, so no plan, page, role or setting promises something that does not exist. The rows stay
// in the database (plans keep their module flags, roles keep their grants) and nothing reads
// them; when a feature is built, remove its key here in the same change.
// No database access here, so the browser may import it.

/** Plan modules with no feature behind them yet: none since recurring orders were built (DL-6113). */
export const UNBUILT_MODULES: readonly string[] = [];

/** Permission keys with no feature behind them yet: none. */
export const UNBUILT_PERMISSION_KEYS: readonly string[] = [];

/** Order kinds of the order upload rules with no feature behind them yet: none. */
export const UNBUILT_ORDER_KINDS: readonly string[] = [];

export function isBuiltModule(key: string): boolean {
  return !UNBUILT_MODULES.includes(key);
}

export function isBuiltPermission(key: string): boolean {
  return !UNBUILT_PERMISSION_KEYS.includes(key);
}

export function isBuiltOrderKind(kind: string): boolean {
  return !UNBUILT_ORDER_KINDS.includes(kind);
}
