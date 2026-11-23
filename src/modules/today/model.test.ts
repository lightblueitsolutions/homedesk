import { describe, expect, it } from "vitest";
import {
  STAGE_COUNT_KEYS,
  boundsOf,
  hasAnyTile,
  isLastSeen,
  isUuid,
  newLeadsSince,
  parseDay,
  sheetFileName,
  sheetHref,
  shiftDay,
  workspaceHref,
  type TodayBoard,
} from "./model";

const none = {
  stages: false,
  pending: false,
  out_now: false,
  sales: false,
  cash: false,
  verification: false,
  ratings: false,
};

describe("today model", () => {
  it("lists the stage counts in the front-desk queue order", () => {
    expect(STAGE_COUNT_KEYS).toEqual([
      "new",
      "verification",
      "ready",
      "dispatched",
      "in_progress",
      "on_hold",
      "deferred",
    ]);
  });

  it("knows when a person has no tile at all", () => {
    expect(hasAnyTile({ can: none } as TodayBoard)).toBe(false);
    expect(hasAnyTile({ can: { ...none, cash: true } } as TodayBoard)).toBe(true);
  });

  it("shows a point older than 10 minutes as last seen", () => {
    const now = Date.parse("2026-11-23T10:00:00Z");
    expect(isLastSeen("2026-11-23T09:55:00Z", now)).toBe(false);
    expect(isLastSeen("2026-11-23T09:49:59Z", now)).toBe(true);
  });

  it("links workspaces and sheets with only safe query values", () => {
    const ws = "d1a00000-0000-4000-8000-000000000001";
    expect(workspaceHref(ws, null)).toBe(`/jobs?w=${ws}`);
    expect(workspaceHref(ws, "b1")).toBe(`/jobs?w=${ws}&b=b1`);
    expect(sheetHref("b1", "2026-11-23")).toBe("/today/sheet?b=b1&d=2026-11-23");
    expect(sheetHref("b1", null)).toBe("/today/sheet?b=b1");
  });

  it("accepts only real calendar days", () => {
    expect(parseDay("2026-11-23")).toBe("2026-11-23");
    expect(parseDay("2026-02-30")).toBeNull();
    expect(parseDay("23-11-2026")).toBeNull();
    expect(parseDay(undefined)).toBeNull();
    expect(parseDay("2026-11-23'; drop")).toBeNull();
  });

  it("moves a day forward and back across months", () => {
    expect(shiftDay("2026-11-30", 1)).toBe("2026-12-01");
    expect(shiftDay("2026-03-01", -1)).toBe("2026-02-28");
  });

  it("names the saved file after the branch and day, in any script", () => {
    expect(sheetFileName("Kozhikode Main / Clinic", "2026-11-23")).toBe(
      "job-sheet-Kozhikode-Main-Clinic-2026-11-23",
    );
    expect(sheetFileName("കോഴിക്കോട്", "2026-11-23")).toMatch(/^job-sheet-.+-2026-11-23$/);
    expect(sheetFileName("***", "2026-11-23")).toBe("job-sheet-branch-2026-11-23");
  });

  it("checks ids", () => {
    expect(isUuid("d1a00000-0000-4000-8000-000000000001")).toBe(true);
    expect(isUuid("x")).toBe(false);
    expect(isUuid(null)).toBe(false);
  });

  it("works out map bounds that hold every point", () => {
    expect(boundsOf([])).toBeNull();
    expect(
      boundsOf([
        { latitude: 11, longitude: 75 },
        { latitude: 12, longitude: 76.5 },
      ]),
    ).toEqual([
      [11, 75],
      [12, 76.5],
    ]);
  });

  it("announces a newer lead even when the total did not grow", () => {
    const before = { count: 2, newestAt: "2026-11-23T10:00:00Z" };
    expect(newLeadsSince(before, { count: 2, newestAt: "2026-11-23T10:00:00Z" })).toBe(0);
    expect(newLeadsSince(before, { count: 2, newestAt: "2026-11-23T10:01:00Z" })).toBe(1);
    expect(newLeadsSince(before, { count: 4, newestAt: "2026-11-23T10:01:00Z" })).toBe(2);
    expect(newLeadsSince(before, { count: 1, newestAt: "2026-11-23T09:00:00Z" })).toBe(0);
    expect(
      newLeadsSince({ count: 0, newestAt: null }, { count: 1, newestAt: "2026-11-23T09:00:00Z" }),
    ).toBe(1);
  });
});
