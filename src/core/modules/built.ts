// Audit SCOPE-02 (DL-5320): modules and permissions whose feature is not built yet are never
// shown, so no plan, page, role or setting promises something that does not exist. The rows stay
// in the database (plans keep their module flags, roles keep their grants) and nothing reads
// them; when a feature is built, remove its key here in the same change.
// No database access here, so the browser may import it.

/** Plan modules with no feature behind them yet (recurring orders: Phase 2 step 4, DL-5304). */
export const UNBUILT_MODULES: readonly string[] = ["recurring_orders"];

/**
 * Permission keys with no feature behind them yet (Phase 2 steps 4, 11 and 12, DL-5304).
 * "View money reports" comes back with the reports work: take it off this list there.
 */
export const UNBUILT_PERMISSION_KEYS: readonly string[] = [
  "jobs.manage_recurring",
  "insights.view_money_reports",
  "insights.reconciliation_upload",
];

/** Order kinds of the order upload rules with no feature behind them yet. */
export const UNBUILT_ORDER_KINDS: readonly string[] = ["recurring"];

export function isBuiltModule(key: string): boolean {
  return !UNBUILT_MODULES.includes(key);
}

export function isBuiltPermission(key: string): boolean {
  return !UNBUILT_PERMISSION_KEYS.includes(key);
}

export function isBuiltOrderKind(kind: string): boolean {
  return !UNBUILT_ORDER_KINDS.includes(kind);
}
