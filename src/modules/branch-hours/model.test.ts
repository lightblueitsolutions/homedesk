import { describe, expect, it } from "vitest";
import {
  branchHoursErrorKeys,
  closedReason,
  companyDay,
  isIsoDate,
  weekdayOf,
  weekFromRows,
  weekProblems,
  type DayHours,
} from "./model";

const week = (open: number[], opens = "09:00", closes = "21:00"): DayHours[] =>
  ([1, 2, 3, 4, 5, 6, 7] as const).map((w) => ({
    weekday: w,
    isOpen: open.includes(w),
    opensAt: open.includes(w) ? opens : "",
    closesAt: open.includes(w) ? closes : "",
  }));

describe("branch hours rules (Phase 2 section 3)", () => {
  it("accepts the default week", () => {
    expect(weekProblems(week([1, 2, 3, 4, 5, 6]))).toEqual([]);
  });
  it("needs one open day, closing after opening, and real times", () => {
    expect(weekProblems(week([]))).toEqual(["no_open_day"]);
    expect(weekProblems(week([1], "18:00", "09:00"))).toEqual(["closes_before_opens"]);
    expect(weekProblems(week([1], "10:00", "10:00"))).toEqual(["closes_before_opens"]);
    expect(weekProblems(week([1], "9am", "21:00"))).toEqual(["time_invalid"]);
    expect(weekProblems(week([1]).slice(0, 6))).toContain("week_invalid");
  });
  it("finds the weekday of a calendar date", () => {
    expect(weekdayOf("2030-01-06")).toBe(7);
    expect(weekdayOf("2030-01-07")).toBe(1);
  });
  it("says why a day is closed: holiday first, then weekday", () => {
    const cal = {
      branchId: "b",
      closedWeekdays: [7 as const],
      holidays: [{ on: "2030-01-07", name: "Festival" }],
    };
    expect(closedReason(cal, "2030-01-07")).toEqual({ kind: "holiday", name: "Festival" });
    expect(closedReason(cal, "2030-01-06")).toEqual({ kind: "weekday" });
    expect(closedReason(cal, "2030-01-08")).toBeNull();
    expect(closedReason(undefined, "2030-01-06")).toBeNull();
    expect(closedReason(cal, "")).toBeNull();
  });
  it("reads database rows, showing a missing day as closed", () => {
    const w = weekFromRows([
      { weekday: 1, is_open: true, opens_at: "09:00:00", closes_at: "21:00:00" },
    ]);
    expect(w[0]).toEqual({ weekday: 1, isOpen: true, opensAt: "09:00", closesAt: "21:00" });
    expect(w[6]).toEqual({ weekday: 7, isOpen: false, opensAt: "", closesAt: "" });
  });
  it("checks dates strictly", () => {
    expect(isIsoDate("2031-02-28")).toBe(true);
    expect(isIsoDate("2031-02-30")).toBe(false);
    expect(isIsoDate("next friday")).toBe(false);
  });
  it("counts days in the company's time zone", () => {
    const late = new Date("2030-01-06T20:00:00Z"); // 01:30 on 7 Jan in Kolkata
    expect(companyDay("Asia/Kolkata", 0, late)).toBe("2030-01-07");
    expect(companyDay("UTC", 0, late)).toBe("2030-01-06");
    expect(companyDay("Asia/Kolkata", 731, late)).toBe("2032-01-08");
  });
  it("turns database refusals into language keys", () => {
    expect(branchHoursErrorKeys({ hint: "no_open_day" })).toEqual(["no_open_day"]);
    expect(branchHoursErrorKeys({ hint: "something", code: "42501" })).toEqual(["not_allowed"]);
    expect(branchHoursErrorKeys({ code: "22023" })).toEqual(["value_invalid"]);
    expect(branchHoursErrorKeys(null)).toEqual(["failed"]);
  });
});
