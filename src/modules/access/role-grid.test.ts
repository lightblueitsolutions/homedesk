import { describe, expect, it } from "vitest";
import {
  MODULE_GROUPS,
  REPORT_GROUPS,
  REPORT_MASTER,
  catalogueKeys,
} from "@/core/permissions/catalogue";
import {
  cleanRights,
  columnState,
  groupState,
  isNewKey,
  masterOn,
  masterState,
  reportCellLocked,
  reportCellOn,
  reportRowState,
  reportGroupState,
  rowState,
  setCell,
  setColumn,
  setGroup,
  setMaster,
  setMasterExport,
  setMasterView,
  setReportCell,
  setRow,
  setSub,
  subEnabled,
  subOn,
  summary,
} from "./role-grid";

const group = (id: string) => MODULE_GROUPS.find((g) => g.id === id)!;
const row = (g: string, r: string) => group(g).rows.find((x) => x.id === r)!;
const customers = row("customers", "customers");
const jobs = row("work", "jobs");
const activity = row("company", "activity");

describe("role grid rules (standard 6.3)", () => {
  it("Auto-View: an action turns View on", () => {
    expect(setCell(customers, "edit", true, {})).toEqual({
      "customers.edit": "full",
      "customers.view": "full",
    });
    expect(setCell(activity, "export", true, {})).toEqual({
      "access.export_activity_log": "full",
      "access.view_activity_log": "full",
    });
  });

  it("Auto-View: a sub-permission turns View on too", () => {
    const merge = customers.subs.find((s) => s.kind === "access" && s.key === "customers.merge")!;
    expect(setSub(customers, merge, true, {})).toEqual({
      "customers.merge": "full",
      "customers.view": "full",
    });
  });

  it("turning View off clears the row, limits and sub-permissions included", () => {
    const r = {
      "customers.view": "own",
      "customers.edit": "full",
      "customers.merge": "full",
      other: "full",
    };
    expect(setCell(customers, "view", false, r)).toEqual({ other: "full" });
  });

  it("an action off leaves View on", () => {
    const r = setCell(customers, "edit", true, {});
    expect(setCell(customers, "edit", false, r)).toEqual({ "customers.view": "full" });
  });

  it("a row without a View column has no Auto-View (field staff create without the queue)", () => {
    expect(setCell(jobs, "create", true, {})).toEqual({ "jobs.create_first_entry": "full" });
  });

  it("Full access is tri-state and never turns a limit on", () => {
    expect(rowState(customers, {})).toBe("off");
    expect(rowState(customers, { "customers.view": "full" })).toBe("some");
    const all = setRow(customers, true, { "customers.view": "own" });
    expect(rowState(customers, all)).toBe("on");
    expect(all["customers.view"]).toBe("own"); // an existing limit is kept, not added
    const fresh = setRow(jobs, true, {});
    expect(Object.values(fresh).every((s) => s === "full")).toBe(true);
    expect(setRow(customers, false, all)).toEqual({});
  });

  it("limits need their right, and switch between full and the limited scope", () => {
    const own = jobs.subs.find(
      (s) => s.kind === "limit" && s.scope === "own" && s.key === "jobs.move_stage",
    )!;
    const check = jobs.subs.find((s) => s.kind === "limit" && s.scope === "verification_only")!;
    expect(subEnabled(own, {})).toBe(false);
    expect(setSub(jobs, own, true, {})).toEqual({});
    let r = setCell(jobs, "edit", true, {});
    r = setSub(jobs, own, true, r);
    expect(r["jobs.move_stage"]).toBe("own");
    expect(subOn(own, r)).toBe(true);
    r = setSub(jobs, check, true, r); // one limit at a time: the scope is a single value
    expect(r["jobs.move_stage"]).toBe("verification_only");
    expect(subOn(own, r)).toBe(false);
    expect(setSub(jobs, check, false, r)["jobs.move_stage"]).toBe("full");
  });

  it("group switch and per-group Select All act on that group only, with Auto-View", () => {
    const g = group("customers");
    const all = setGroup(g, true, {});
    expect(groupState(g, all)).toBe("on");
    expect(groupState(group("work"), all)).toBe("off");
    const col = setColumn([g], "edit", true, {});
    expect(col).toEqual({ "customers.edit": "full", "customers.view": "full" });
    expect(columnState([g], "edit", col)).toBe("on");
    expect(setGroup(g, false, all)).toEqual({});
  });

  it("grid-wide column switch acts on every group", () => {
    const r = setColumn(MODULE_GROUPS, "approve", true, {});
    expect(Object.keys(r).sort()).toEqual(
      [
        "earnings.approve",
        "earnings.view_own",
        "jobs.approve_verification",
        "loyalty.approve_compensation",
      ].sort(),
    );
    expect(columnState(MODULE_GROUPS, "approve", r)).toBe("on");
  });

  it("reports: own rights, Auto-View, and the master switch covers everything", () => {
    const points = REPORT_GROUPS[0]!.rows[0]!;
    expect(setReportCell(points, "export", true, {})).toEqual({
      "insights.report_points": "full",
      "insights.report_points_export": "full",
    });
    expect(setReportCell(points, "view", false, setReportCell(points, "export", true, {}))).toEqual(
      {},
    );
    const m = setMaster(true, {});
    expect(masterOn(m)).toBe(true);
    expect(m[REPORT_MASTER.view]).toBe("full");
    expect(reportCellOn(points, "export", m)).toBe(true);
    expect(reportGroupState(REPORT_GROUPS[1]!, m)).toBe("on");
    expect(setMaster(false, m)).toEqual({});
    // View reports alone (the built-in Branch Manager): every covered report shows viewable,
    // nothing downloadable, and the master reads "some".
    const viewOnly = { [REPORT_MASTER.view]: "full" };
    expect(masterOn(viewOnly)).toBe(false);
    expect(masterState(viewOnly)).toBe("some");
    expect(reportCellOn(points, "view", viewOnly)).toBe(true);
    expect(reportCellLocked(points, "view", viewOnly)).toBe(true);
    expect(reportCellOn(points, "export", viewOnly)).toBe(false);
    expect(reportRowState(points, viewOnly)).toBe("some");
    // Money reports has its own right: the master does not open it in the database.
    const money = REPORT_GROUPS[1]!.rows[0]!;
    expect(reportCellOn(money, "view", viewOnly)).toBe(false);
    expect(setMasterView(false, setMasterExport(true, {}))).toEqual({});
    expect(setMasterExport(true, {})).toEqual({
      [REPORT_MASTER.view]: "full",
      [REPORT_MASTER.export]: "full",
    });
  });

  it("summary counts columns, sub-permissions, switches and reports", () => {
    expect(summary({}).on).toBe(0);
    expect(summary({}).total).toBe(new Set(catalogueKeys()).size);
    expect(summary({ "customers.view": "own", "jobs.dispatch": "full", nonsense: "full" }).on).toBe(
      2,
    );
  });

  it("New: only rights added after the role was last saved", () => {
    const created = { a: "2026-12-11T10:00:00Z", b: "2026-11-01T00:00:00Z" };
    expect(isNewKey("a", created, "2026-12-01T00:00:00Z")).toBe(true);
    expect(isNewKey("b", created, "2026-12-01T00:00:00Z")).toBe(false);
    expect(isNewKey("a", created, null)).toBe(false);
  });

  it("cleanRights drops anything the catalogue does not know", () => {
    expect(cleanRights({ "customers.view": "full", "made.up": "full" })).toEqual({
      "customers.view": "full",
    });
  });
});
