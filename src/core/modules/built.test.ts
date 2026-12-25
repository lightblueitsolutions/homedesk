import { describe, expect, it } from "vitest";
import { MODULE_KEYS } from "@/modules/platform/model";
import { isBuiltModule, isBuiltOrderKind, isBuiltPermission } from "./built";

// Audit SCOPE-02 (DL-5320): nothing unbuilt is shown as a module, a permission or an upload rule.
describe("unbuilt features stay hidden", () => {
  it("hides recurring orders from plan modules and keeps every built module", () => {
    expect(isBuiltModule("recurring_orders")).toBe(false);
    expect(MODULE_KEYS.filter(isBuiltModule)).toEqual(
      MODULE_KEYS.filter((k) => k !== "recurring_orders"),
    );
  });

  it("hides the three permission keys with no feature", () => {
    for (const k of [
      "jobs.manage_recurring",
      "insights.view_money_reports",
      "insights.reconciliation_upload",
    ]) {
      expect(isBuiltPermission(k)).toBe(false);
    }
    expect(isBuiltPermission("jobs.create")).toBe(true);
  });

  it("hides the recurring-order upload rule", () => {
    expect(isBuiltOrderKind("recurring")).toBe(false);
    expect(isBuiltOrderKind("one_off")).toBe(true);
  });
});
