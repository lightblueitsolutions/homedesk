import { describe, expect, it } from "vitest";
import {
  compare,
  dashboardHref,
  dashboardQuery,
  dashboardTries,
  daysIn,
  errorKeysFrom,
  isDay,
  isUuid,
  periodDays,
  periodOf,
  shiftDay,
  sumFigures,
} from "./model";

describe("dashboard model", () => {
  it("compares a figure with the day before", () => {
    expect(compare(150, 100)).toEqual({ direction: "up", percent: 50, difference: 50 });
    expect(compare("80.00", "100.00")).toEqual({
      direction: "down",
      percent: -20,
      difference: -20,
    });
    expect(compare(0, 0)).toEqual({ direction: "flat", percent: null, difference: 0 });
    // Nothing the day before: no percent can be given.
    expect(compare(300, 0)).toEqual({ direction: "up", percent: null, difference: 300 });
    expect(compare(1, 3).percent).toBe(-66.7);
  });

  it("moves between days across months and years", () => {
    expect(shiftDay("2026-03-01", -1)).toBe("2026-02-28");
    expect(shiftDay("2026-12-31", 1)).toBe("2027-01-01");
  });

  it("says which period is shown", () => {
    const today = "2026-11-23";
    expect(periodOf(today, today, today)).toBe("today");
    expect(periodOf("2026-11-22", "2026-11-22", today)).toBe("yesterday");
    expect(periodOf("2026-11-17", today, today)).toBe("last7");
    expect(periodOf("2026-11-01", "2026-11-01", today)).toBeNull();
    // The month before a short one, and the first day of a month.
    expect(periodDays("lastMonth", "2027-03-31")).toEqual({ from: "2027-02-01", to: "2027-02-28" });
    expect(periodDays("thisMonth", "2026-12-01")).toEqual({ from: "2026-12-01", to: "2026-12-01" });
    expect(daysIn("2026-11-01", "2026-11-30")).toBe(30);
  });

  it("checks days and ids", () => {
    expect(isDay("2026-02-29")).toBe(false);
    expect(isDay("2028-02-29")).toBe(true);
    expect(isDay("23-11-2026")).toBe(false);
    expect(isDay(null)).toBe(false);
    expect(isUuid("00000000-0000-4000-8000-000000000001")).toBe(true);
    expect(isUuid("x")).toBe(false);
  });

  it("builds the address, leaving out today", () => {
    const q = { from: null, to: null, branchId: null, workspaceId: null };
    const today = "2026-11-23";
    expect(dashboardHref(q)).toBe("/dashboard");
    expect(dashboardHref({ ...q, from: today, to: today }, today)).toBe("/dashboard");
    expect(
      dashboardHref({ ...q, from: "2026-11-22", to: "2026-11-22", branchId: "abc" }, today),
    ).toBe("/dashboard?b=abc&d=2026-11-22");
    const w = "d1a00000-0000-4000-8000-000000000001";
    const month = { ...q, from: "2026-11-01", to: today, workspaceId: w };
    expect(dashboardHref(month, today)).toBe(`/dashboard?w=${w}&from=2026-11-01&to=2026-11-23`);
    // And back again; nonsense is left out.
    expect(dashboardQuery({ w, from: "2026-11-01", to: today })).toEqual(month);
    expect(dashboardQuery({ b: "abc", from: today, to: "2026-11-01", d: "soon" })).toEqual(q);
  });

  it("a location without a dashboard for the person keeps the days that were chosen", () => {
    const none = { from: null, to: null, branchId: null, workspaceId: null };
    const days = { from: "2026-10-01", to: "2026-10-31" };
    expect(dashboardTries({ ...days, branchId: "b", workspaceId: "w" })).toEqual([
      { ...days, branchId: "b", workspaceId: "w" },
      { ...none, ...days },
      none,
    ]);
    expect(dashboardTries({ ...none, branchId: "b" })).toEqual([{ ...none, branchId: "b" }, none]);
    expect(dashboardTries({ ...none, ...days })).toEqual([{ ...none, ...days }, none]);
    expect(dashboardTries(none)).toEqual([none]);
  });

  it("adds figures", () => {
    expect(
      sumFigures([
        { orders: 1, completed: 1, cancelled: 0, sales: "10.50", prev_orders: 2, prev_sales: 5 },
        { orders: 2, completed: 0, cancelled: 1, sales: 4, prev_orders: 0, prev_sales: "1.25" },
      ]),
    ).toEqual({
      orders: 3,
      completed: 1,
      cancelled: 1,
      sales: 14.5,
      prev_orders: 2,
      prev_sales: 6.25,
    });
  });

  it("turns database refusals into language keys", () => {
    expect(errorKeysFrom({ hint: "name_taken", code: "23505" })).toEqual(["name_taken"]);
    expect(errorKeysFrom({ hint: null, code: "42501" })).toEqual(["not_allowed"]);
    expect(errorKeysFrom({ hint: "something_else", code: "P0001" })).toEqual(["failed"]);
    expect(errorKeysFrom(null)).toEqual(["failed"]);
  });
});
