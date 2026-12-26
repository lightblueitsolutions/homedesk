import { describe, expect, it } from "vitest";
import { MODULE_KEYS } from "@/modules/platform/model";
import { isBuiltModule, isBuiltOrderKind, isBuiltPermission } from "./built";

// Audit SCOPE-02 (DL-5320): nothing unbuilt is shown as a module, a permission or an upload
// rule. Recurring orders were the last thing on the list; they are built (DL-6113).
describe("everything that is built is offered", () => {
  it("offers every plan module, recurring orders included", () => {
    expect(MODULE_KEYS).toContain("recurring_orders");
    expect(MODULE_KEYS.filter(isBuiltModule)).toEqual([...MODULE_KEYS]);
  });

  it("offers every permission key", () => {
    expect(isBuiltPermission("jobs.manage_recurring")).toBe(true);
    expect(isBuiltPermission("jobs.create")).toBe(true);
    expect(isBuiltPermission("insights.reconciliation_upload")).toBe(true);
    expect(isBuiltPermission("insights.view_money_reports")).toBe(true);
  });

  it("offers the upload rule of both kinds of order", () => {
    expect(isBuiltOrderKind("recurring")).toBe(true);
    expect(isBuiltOrderKind("one_off")).toBe(true);
  });
});
