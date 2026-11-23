import { describe, expect, it } from "vitest";
import {
  compare,
  dashboardHref,
  dayKind,
  errorKeysFrom,
  isDay,
  isUuid,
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

  it("says which day is shown", () => {
    expect(dayKind("2026-11-23", "2026-11-23")).toBe("today");
    expect(dayKind("2026-11-22", "2026-11-23")).toBe("yesterday");
    expect(dayKind("2026-11-01", "2026-11-23")).toBe("other");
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
    expect(dashboardHref(null, null)).toBe("/dashboard");
    expect(dashboardHref("2026-11-23", null, "2026-11-23")).toBe("/dashboard");
    expect(dashboardHref("2026-11-22", "abc", "2026-11-23")).toBe("/dashboard?b=abc&d=2026-11-22");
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
