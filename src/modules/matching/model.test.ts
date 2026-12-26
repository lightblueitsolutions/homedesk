import { describe, expect, it } from "vitest";
import type { SentLine } from "./lib/lines";
import { kindToShow, outsideCount, pageOf, readTotal, suggestPeriod, type Upload } from "./model";

const line = (day: string | null, amount = "1.00"): SentLine => [2, "A", amount, day];

describe("the dates that are suggested", () => {
  it("are the file's own for a short file", () => {
    expect(suggestPeriod([line("2026-04-09"), line(""), line("2026-04-03")], "2026-05-02")).toEqual(
      {
        from: "2026-04-03",
        to: "2026-04-09",
      },
    );
  });
  it("are whole months for a file of about a month, but not beyond today", () => {
    const f = [line("2026-04-02"), line("2026-04-29")];
    expect(suggestPeriod(f, "2026-05-02")).toEqual({ from: "2026-04-01", to: "2026-04-30" });
    expect(suggestPeriod(f, "2026-04-29")).toEqual({ from: "2026-04-01", to: "2026-04-29" });
  });
  it("are not widened for a file that starts or ends in the middle of a month", () => {
    const f = [line("2026-03-15"), line("2026-04-14")];
    expect(suggestPeriod(f, "2026-05-02")).toEqual({ from: "2026-03-15", to: "2026-04-14" });
  });
  it("are this month until today when the file has no days", () => {
    expect(suggestPeriod([line(null)], "2026-05-02")).toEqual({
      from: "2026-05-01",
      to: "2026-05-02",
    });
  });
});

it("counts the lines outside the dates", () => {
  const f = [line("2026-04-02"), line("2026-05-01"), line(""), line(null)];
  expect(outsideCount(f, "2026-04-01", "2026-04-30")).toBe(1);
});

it("adds up amounts without rounding dust, also below zero", () => {
  expect(
    readTotal([line(null, "0.10"), line(null, "0.20"), line(null, ""), line(null, "-1.05")]),
  ).toBe("-0.75");
  expect(readTotal([line(null, "999999999999.99"), line(null, "0.01")])).toBe("1000000000000.00");
});

it("shows first what needs a look", () => {
  const u = {
    amount_differs_count: 0,
    billing_only_count: 2,
    homedesk_only_count: 0,
    duplicate_count: 0,
    unreadable_count: 0,
    matched_count: 5,
  } as Upload;
  expect(kindToShow(u, undefined)).toBe("billing_only");
  expect(kindToShow(u, "matched")).toBe("matched");
  expect(kindToShow(u, "nonsense")).toBe("billing_only");
  expect(kindToShow({ ...u, billing_only_count: 0 }, undefined)).toBe("matched");
  expect([pageOf(undefined), pageOf("3"), pageOf("-1"), pageOf("x")]).toEqual([1, 3, 1, 1]);
});
