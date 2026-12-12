import { describe, expect, it } from "vitest";
import {
  buildGroups,
  buildReports,
  cleanGrants,
  columnState,
  groupState,
  isNewFor,
  masterState,
  MASTER_EXPORT,
  MASTER_VIEW,
  reportCellByMaster,
  reportCellOn,
  rowState,
  setColumn,
  setGroupFull,
  setMaster,
  setReportCell,
  setRowFull,
  setRowKey,
  summary,
  defOf,
  type Grants,
} from "./role-grid";

const groups = buildGroups();
const daily = groups.find((g) => g.id === "daily")!;
const jobs = daily.rows.find((r) => r.id === "jobs")!;
const customers = groups.flatMap((g) => g.rows).find((r) => r.id === "customers")!;
const reports = buildReports().flatMap((g) => g.rows);
const points = reports.find((r) => r.id === "points")!;
const money = reports.find((r) => r.id === "money")!;

describe("role grid (standard 6.3)", () => {
  it("rows sit under their group with the standard columns first", () => {
    expect(daily.columns.slice(0, 7)).toEqual([
      "view",
      "create",
      "edit",
      "delete",
      "approve",
      "export",
      "manage",
    ]);
    expect(jobs.cells.view).toBe("jobs.view_queue");
    expect(jobs.access).toContain("jobs.edit_completed");
  });

  it("Auto-View: turning on any action or sub-permission turns View on", () => {
    expect(setRowKey(jobs, {}, "jobs.dispatch", true)).toEqual({
      "jobs.dispatch": "full",
      "jobs.view_queue": "full",
    });
    expect(setRowKey(jobs, {}, "jobs.edit_completed", true)).toHaveProperty("jobs.view_queue");
  });

  it("turning View off clears the row, sub-permissions included", () => {
    const g = setRowFull(jobs, {}, true);
    const off = setRowKey(jobs, { ...g, "money.close_day": "full" }, "jobs.view_queue", false);
    expect(off).toEqual({ "money.close_day": "full" });
  });

  it("Full access is three-way and keeps a narrower scope already chosen", () => {
    expect(rowState(jobs, {})).toBe("off");
    const some: Grants = { "jobs.view_queue": "full" };
    expect(rowState(jobs, some)).toBe("some");
    const own: Grants = { "jobs.cancel": "own" };
    const full = setRowFull(jobs, own, true);
    expect(rowState(jobs, full)).toBe("on");
    expect(full["jobs.cancel"]).toBe("own");
    expect(setRowFull(jobs, full, false)).toEqual({});
  });

  it("the group heading and per-group Select All act on that group only", () => {
    const g = setGroupFull(daily, {}, true);
    expect(groupState(daily, g)).toBe("on");
    expect(Object.keys(g).every((k) => !k.startsWith("money."))).toBe(true);
    const v = setColumn([daily], "manage", {}, true);
    expect(columnState([daily], "manage", v)).toBe("on");
    expect(v).toHaveProperty("jobs.manage_recurring");
    expect(v).not.toHaveProperty("money.set_pay_later_limits");
  });

  it("a row without View still takes actions (no Auto-View to add)", () => {
    const recurring = daily.rows.find((r) => r.id === "recurring")!;
    expect(setRowKey(recurring, {}, "jobs.manage_recurring", true)).toEqual({
      "jobs.manage_recurring": "full",
    });
  });

  it("customers keep their own reach (all or own) when switched on", () => {
    expect(setRowKey(customers, {}, "customers.view", true)["customers.view"]).toBe("full");
  });
});

describe("reports section (standard 6.3, DL-3204)", () => {
  it("View reports alone (Branch Manager default) reads View on for every report it covers", () => {
    const bm: Grants = { [MASTER_VIEW]: "full", "insights.view_money_reports": "full" };
    expect(reportCellOn(points, "view", bm)).toBe(true);
    expect(reportCellByMaster(points, "view", bm)).toBe(true);
    expect(reportCellOn(points, "export", bm)).toBe(false);
    expect(masterState(reports, bm)).toBe("some");
  });

  it("money reports are not covered by the master keys", () => {
    expect(reportCellOn(money, "view", { [MASTER_VIEW]: "full", [MASTER_EXPORT]: "full" })).toBe(
      false,
    );
  });

  it("Full access to all reports turns on both masters and money reports", () => {
    const g = setMaster(reports, {}, true);
    expect(masterState(reports, g)).toBe("on");
    expect(g).toHaveProperty("insights.view_money_reports");
    expect(setMaster(reports, g, false)).toEqual({});
  });

  it("Download turns the report's View on", () => {
    expect(setReportCell(points, {}, "export", true)).toEqual({
      "reports.points.export": "full",
      "reports.points.view": "full",
    });
  });
});

describe("summary, New badges, cleaning", () => {
  it("counts every catalogue key", () => {
    const s = summary({ "jobs.view_queue": "full" });
    expect(s.on).toBe(1);
    expect(s.total).toBeGreaterThan(50);
  });

  it("a key added after the role was saved is New", () => {
    expect(isNewFor(defOf("reports.points.view"), "2026-12-01T10:00:00Z")).toBe(true);
    expect(isNewFor(defOf("reports.points.view"), "2026-12-12T10:00:00Z")).toBe(false);
    expect(isNewFor(defOf("jobs.view_queue"), "2026-12-01T10:00:00Z")).toBe(false);
    expect(isNewFor(defOf("reports.points.view"), null)).toBe(false);
  });

  it("drops unknown keys and scopes a key may not have", () => {
    expect(
      cleanGrants({ "jobs.view_queue": "full", "nope.key": "full", "jobs.dispatch": "own" }),
    ).toEqual({ "jobs.view_queue": "full" });
    expect(cleanGrants({ "loyalty.redeem_points": "own" })).toEqual({
      "loyalty.redeem_points": "own",
    });
  });
});
