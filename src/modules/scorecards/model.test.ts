import { describe, expect, it } from "vitest";
import { bindFormats, FALLBACK_REGIONAL } from "@/core/regional/bound";
import {
  askedFrom,
  groupsOf,
  hrefFor,
  isWeight,
  periodName,
  stepped,
  type Card,
  type Period,
} from "./model";

const f = bindFormats(FALLBACK_REGIONAL);
const place = "00000000-0000-4000-8000-000000000080";
const who = "00000000-0000-4000-8000-000000000090";
const card = (over: Partial<Card> = {}): Card => ({
  branch_id: place,
  branch_name: "Central",
  staff_id: who,
  can_open_ratings: true,
  deliveries: 0,
  driver_ratings: 0,
  driver_average: null,
  score: null,
  score_place: null,
  score_of: 0,
  finished: 0,
  finished_place: null,
  finished_of: 0,
  ratings: 0,
  average: null,
  overdue_days: 0,
  taken: 0,
  taken_place: null,
  taken_of: 0,
  sent: 0,
  sent_on_time: 0,
  leads: 0,
  leads_place: null,
  leads_of: 0,
  sales: 0,
  ...over,
});
const facts = { weight: 60, since: "2026-12-01" };

describe("the address of a scorecard", () => {
  it("reads only what it knows, and drops the rest", () => {
    expect(
      askedFrom({ period: "week", on: "2026-12-24", who, loc: place, what: "taken", page: "3" }),
    ).toEqual({ period: "week", on: "2026-12-24", who, loc: place, what: "taken", page: 3 });
    expect(
      askedFrom({
        period: "year",
        on: "24/12/2026",
        who: "x",
        loc: ["a"],
        what: "salary",
        page: "0",
      }),
    ).toEqual({ period: "month", page: 1 });
  });

  it("writes the same address back", () => {
    const asked = askedFrom({ period: "day", on: "2026-12-24", who });
    expect(hrefFor("/scorecards", asked)).toBe(`/scorecards?period=day&on=2026-12-24&who=${who}`);
    expect(hrefFor("/scorecards", { ...asked, who: undefined, on: undefined })).toBe(
      "/scorecards?period=day",
    );
    expect(hrefFor("/scorecards", { period: "month", page: 1 })).toBe("/scorecards");
  });
});

describe("the time of a scorecard", () => {
  const p = (period: Period["period"], from: string, to: string): Period => ({
    period,
    from,
    to,
    today: "2026-12-26",
  });

  it("is named as people say it", () => {
    expect(periodName(p("day", "2026-12-26", "2026-12-26"), f)).toBe("Sat 26 Dec 2026");
    expect(periodName(p("week", "2026-12-21", "2026-12-27"), f)).toBe("21 Dec 2026 to 27 Dec 2026");
    expect(periodName(p("month", "2026-12-01", "2026-12-31"), f)).toBe("December 2026");
  });

  it("steps back and forward, never past today", () => {
    expect(stepped(p("day", "2026-12-26", "2026-12-26"), -1)).toBe("2026-12-25");
    expect(stepped(p("day", "2026-12-26", "2026-12-26"), 1)).toBeNull();
    expect(stepped(p("week", "2026-12-14", "2026-12-20"), 1)).toBe("2026-12-21");
    expect(stepped(p("week", "2026-12-21", "2026-12-27"), 1)).toBeNull();
    expect(stepped(p("month", "2026-12-01", "2026-12-31"), -1)).toBe("2026-11-01");
    expect(stepped(p("month", "2026-01-01", "2026-01-31"), -1)).toBe("2025-12-01");
    expect(stepped(p("month", "2026-11-01", "2026-11-30"), 1)).toBe("2026-12-01");
    expect(stepped(p("month", "2026-12-01", "2026-12-31"), 1)).toBeNull();
  });
});

describe("the numbers of a card", () => {
  const find = (c: Card, key: string) =>
    groupsOf(c, f, facts)
      .flatMap((g) => g.numbers)
      .find((n) => n.key === key);

  it("shows only the parts where the person did something", () => {
    expect(groupsOf(card(), f, facts)).toEqual([]);
    expect(groupsOf(card({ taken: 2, sales: 300 }), f, facts).map((g) => g.key)).toEqual(["desk"]);
    expect(groupsOf(card({ deliveries: 1, finished: 1 }), f, facts).map((g) => g.key)).toEqual([
      "driving",
      "work",
    ]);
    expect(groupsOf(card({ overdue_days: 1 }), f, facts).map((g) => g.key)).toEqual(["work"]);
  });

  it("gives no driver score without a delivery, and says that this is why", () => {
    const rated = card({ deliveries: 0, driver_ratings: 6, driver_average: 4.5 });
    expect(find(rated, "score")).toMatchObject({ value: "No deliveries", missing: true });
    expect(find(rated, "driver_average")?.value).toBe("4.5");
  });

  it("says not enough ratings under five, with no score and no place", () => {
    const four = card({ deliveries: 9, driver_ratings: 4, finished: 9, ratings: 4 });
    for (const key of ["driver_average", "score", "average"]) {
      expect(find(four, key)).toMatchObject({ value: "Not enough ratings", missing: true });
      expect(find(four, key)?.place).toBeUndefined();
    }
    expect(find(four, "driver_average")?.note).toBe("4 ratings. An average needs 5.");
    expect(find(card({ deliveries: 1, driver_ratings: 1 }), "driver_average")?.note).toBe(
      "1 rating. An average needs 5.",
    );
  });

  it("says that ratings and the score come after the month, and not how many there are", () => {
    const now = card({ deliveries: 9, finished: 9, can_open_ratings: false, ratings_later: true });
    for (const key of ["driver_average", "score", "average"]) {
      const n = find(now, key);
      expect(n).toMatchObject({ value: "Shown later", missing: true });
      expect(n?.note).toBe("Shown for a month that is over.");
      expect(n?.what).toBeUndefined();
    }
  });

  it("shows the average, the score and the place from five ratings", () => {
    const five = card({
      deliveries: 9,
      driver_ratings: 5,
      driver_average: 4.6,
      score: 97,
      score_place: 1,
      score_of: 3,
    });
    expect(find(five, "driver_average")).toMatchObject({ value: "4.6", note: "From 5 ratings" });
    // Who may not see single ratings is not told how many there are.
    expect(find({ ...five, can_open_ratings: false }, "driver_average")?.note).toBe(
      "From 5 or more ratings",
    );
    expect(find(five, "score")).toMatchObject({ value: "97", place: "Place 1 of 3" });
    expect(find(five, "score")?.how).toContain("count 60%");
    expect(find(five, "score")?.how).toContain("counts 40%");
  });

  it("leaves out what the reader may not see", () => {
    const hidden = card({ deliveries: 4, finished: 4, taken: 1 });
    for (const k of [
      "driver_ratings",
      "driver_average",
      "score",
      "score_place",
      "score_of",
      "ratings",
      "average",
      "sales",
      "overdue_days",
    ] as const)
      delete (hidden as unknown as Record<string, unknown>)[k];
    const keys = groupsOf(hidden, f, facts).flatMap((g) => g.numbers.map((n) => n.key));
    expect(keys).toEqual(["deliveries", "finished", "taken", "leads"]);
  });

  it("opens the orders behind a number, and ratings only for people who may open them", () => {
    const c = card({
      deliveries: 6,
      driver_ratings: 6,
      driver_average: 4,
      score: 50,
      finished: 6,
      sent: 9,
      sent_on_time: 8,
      sales: 100,
    });
    expect(find(c, "deliveries")?.what).toBe("delivery");
    expect(find(c, "driver_average")?.what).toBe("driver_rating");
    expect(find(c, "sent_on_time")).toMatchObject({ value: "8 of 9", what: "sent" });
    expect(find(c, "sales")).toMatchObject({ value: "₹100.00", what: "sale" });
    expect(find(c, "score")?.what).toBeUndefined();
    expect(find(c, "taken")?.what).toBeUndefined();
    expect(
      groupsOf({ ...c, can_open_ratings: false }, f, facts)
        .flatMap((g) => g.numbers)
        .find((n) => n.key === "driver_average")?.what,
    ).toBeUndefined();
  });

  it("says from which day overdue cash is counted", () => {
    const c = card({ finished: 1, overdue_days: 2 });
    expect(find(c, "overdue_days")?.how).toContain("Counted from 1 Dec 2026");
    expect(
      groupsOf(c, f, { weight: 50, since: null })
        .flatMap((g) => g.numbers)
        .find((n) => n.key === "overdue_days")?.how,
    ).toContain("no such day on record");
  });
});

describe("the weight of deliveries", () => {
  it("is a whole number from 0 to 100", () => {
    expect([0, 50, 100].every(isWeight)).toBe(true);
    expect([-1, 101, 50.5, Number.NaN, "50", null].some(isWeight)).toBe(false);
  });
});
