import { describe, expect, it } from "vitest";
import {
  dayFromQuery,
  groupsOf,
  isMorning,
  isQuiet,
  openDayHref,
  totalsOf,
  type BriefingBranch,
} from "./model";

const ID = "d1b00000-0000-4000-8000-000000000001";
const full: BriefingBranch = {
  id: ID,
  name: "North",
  completed: 4,
  late: 1,
  cancelled: 0,
  planned: 6,
  billed: 1200,
  received: 900.5,
  held: 300,
  driver_held: 0,
  complaints: 2,
};

describe("the morning briefing", () => {
  it("opens the list behind every number, for that location and that day", () => {
    const lines = groupsOf(full, "2026-03-01").flatMap((g) => g.lines);
    const before = `from=2026-02-28&to=2026-02-28&b=${ID}`;
    expect(Object.fromEntries(lines.map((l) => [l.key, l.href]))).toEqual({
      completed: `/reports/jobs_completed?${before}`,
      late: `/reports/jobs_late?${before}`,
      cancelled: `/reports/jobs_cancelled?${before}`,
      billed: `/reports/day_end?${before}`,
      received: `/reports/day_end?${before}`,
      held: `/reports/cash_handover?${before}`,
      driver_held: `/reports/driver_cash?${before}`,
      complaints: `/complaints?branch=${ID}`,
      planned: `/reports/jobs_planned?from=2026-03-01&to=2026-03-01&b=${ID}`,
    });
  });

  it("shows only the lines the database gave", () => {
    const b = { id: ID, name: "North", complaints: 0 };
    expect(groupsOf(b, "2026-03-01")).toEqual([
      {
        key: "now",
        lines: [{ key: "complaints", value: 0, isMoney: false, href: `/complaints?branch=${ID}` }],
      },
    ]);
    expect(totalsOf([b])).toBeNull();
  });

  it("names recurring orders that end soon only when there are some (DL-6111)", () => {
    const ending = (n?: number) =>
      groupsOf({ id: ID, name: "North", planned: 1, plans_ending: n }, "2026-03-01")
        .flatMap((g) => g.lines)
        .find((l) => l.key === "plans_ending");
    expect(ending(2)).toEqual({
      key: "plans_ending",
      value: 2,
      isMoney: false,
      href: `/recurring?status=ending&branch=${ID}`,
    });
    expect(ending(0)).toBeUndefined();
    expect(ending()).toBeUndefined();
  });

  it("adds the locations up", () => {
    expect(totalsOf([full, full, { id: "x", name: "Y" }])).toEqual({
      completed: 8,
      late: 2,
      cancelled: 0,
      planned: 12,
    });
  });

  it("says that no order was finished, late or cancelled only when that is known", () => {
    expect(isQuiet(full)).toBe(false);
    expect(isQuiet({ ...full, completed: 0, late: 0 })).toBe(true);
    expect(isQuiet({ id: ID, name: "North", billed: 0, received: 0 })).toBe(false);
  });

  it("opens the close for who may close, and the figures for who may only look", () => {
    const o = { branch_id: ID, branch_name: "North", days: ["2026-02-27"], can_close: true };
    expect(openDayHref(o, "2026-02-27")).toBe(`/money/close?branch=${ID}&day=2026-02-27`);
    expect(openDayHref({ ...o, can_close: false }, "2026-02-27")).toBe(
      `/reports/day_end?from=2026-02-27&to=2026-02-27&b=${ID}`,
    );
  });

  it("takes only a real day from the address, and only a morning time", () => {
    expect(dayFromQuery("2026-02-30")).toBeNull();
    expect(dayFromQuery(["2026-02-28"])).toBeNull();
    expect(dayFromQuery("2026-02-28")).toBe("2026-02-28");
    expect(["03:59", "04:00", "11:59", "12:00"].map(isMorning)).toEqual([false, true, true, false]);
  });
});
