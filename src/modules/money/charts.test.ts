import { describe, expect, it } from "vitest";
import {
  addDays,
  buildMoneyCharts,
  chartWindow,
  niceMax,
  wholePercents,
  type ChartMode,
  type ChartRow,
} from "./charts";

const modes: ChartMode[] = [
  { id: "cash", name: "Cash", sort_order: 1 },
  { id: "upi", name: "UPI", sort_order: 2 },
  { id: "card", name: "Card", sort_order: 3 },
  { id: "bank", name: "Bank transfer", sort_order: 4 },
  { id: "cheque", name: "Cheque", sort_order: 5 },
];
const row = (
  business_date: string,
  payment_mode_id: string,
  money_in: number | string,
  is_cash_like = payment_mode_id === "cash",
  tip_amount: number | string = 0,
): ChartRow => ({ business_date, payment_mode_id, is_cash_like, money_in, tip_amount });

describe("money overview pictures: the numbers", () => {
  it("covers 14 business days ending today, month and year ends included", () => {
    expect(chartWindow("2026-12-04")).toEqual({ from: "2026-11-21", to: "2026-12-04" });
    expect(addDays("2026-12-31", 1)).toBe("2027-01-01");
    const c = buildMoneyCharts([], modes, "2027-01-03");
    expect(c.days).toHaveLength(14);
    expect(c.days[0]!.date).toBe("2026-12-21");
    expect(c.days.at(-1)!.date).toBe("2027-01-03");
    expect(c.total).toBe(0);
    expect(c.slices).toEqual([]);
  });

  it("adds cash-like and other ways per day, refunds taken off, rows outside the window ignored", () => {
    const c = buildMoneyCharts(
      [
        row("2026-12-04", "cash", "1250.50"),
        row("2026-12-04", "upi", 2340),
        row("2026-12-04", "cash", -250.5), // a refund
        row("2026-12-03", "card", 960),
        row("2026-11-20", "cash", 99999), // the day before the window
        row("2026-12-05", "cash", 99999), // tomorrow
      ],
      modes,
      "2026-12-04",
    );
    const today = c.days.at(-1)!;
    expect(today).toEqual({ date: "2026-12-04", cash: 1000, other: 2340, total: 3340, tips: 0 });
    expect(c.days.at(-2)).toEqual({ date: "2026-12-03", cash: 0, other: 960, total: 960, tips: 0 });
    expect(c.total).toBe(4300);
  });

  it("keeps the company's mode order for slices (so colours stay put) and folds the rest into Other ways", () => {
    const c = buildMoneyCharts(
      [
        row("2026-12-04", "cheque", 100),
        row("2026-12-04", "bank", 50),
        row("2026-12-04", "card", 300),
        row("2026-12-04", "upi", 5000),
        row("2026-12-04", "cash", 1000),
      ],
      modes,
      "2026-12-04",
    );
    expect(c.slices.map((s) => [s.key, s.slot, s.amount])).toEqual([
      ["cash", 1, 1000],
      ["upi", 2, 5000],
      ["card", 3, 300],
      ["other", 4, 150],
    ]);
    expect(c.slices.at(-1)!.name).toBeNull();
    expect(c.slices.reduce((a, s) => a + s.percent, 0)).toBe(100);
  });

  it("a mode keeps its colour whatever the 14 days hold; never-used modes take no colour (review S1)", () => {
    const withCash = buildMoneyCharts(
      [row("2026-12-04", "cash", 10), row("2026-12-04", "upi", 10), row("2026-12-04", "card", 10)],
      modes,
      "2026-12-04",
    );
    const noCash = buildMoneyCharts(
      [row("2026-12-04", "upi", 10), row("2026-12-04", "card", 10), row("2026-12-04", "bank", 10)],
      modes,
      "2026-12-04",
    );
    const slot = (c: ReturnType<typeof buildMoneyCharts>, key: string) =>
      c.slices.find((s) => s.key === key)?.slot;
    expect(slot(withCash, "upi")).toBe(2);
    expect(slot(noCash, "upi")).toBe(2);
    expect(slot(noCash, "card")).toBe(3);
    expect(slot(noCash, "other")).toBe(4); // bank folds even though cash took nothing
    const unused = buildMoneyCharts(
      [row("2026-12-04", "card", 10), row("2026-12-04", "bank", 10)],
      [
        { id: "cash", name: "Cash", sort_order: 1 },
        { id: "points", name: "Points", sort_order: 2, first_used_at: null },
        { id: "card", name: "Card", sort_order: 3, first_used_at: "2026-11-01T00:00:00Z" },
        { id: "bank", name: "Bank", sort_order: 4, first_used_at: "2026-11-01T00:00:00Z" },
      ],
      "2026-12-04",
    );
    expect(unused.slices.map((s) => [s.key, s.slot])).toEqual([
      ["card", 2],
      ["bank", 3],
    ]);
  });

  it("leaves out a mode whose refunds cancel what it took in", () => {
    const c = buildMoneyCharts(
      [
        row("2026-12-04", "upi", 500),
        row("2026-12-04", "upi", -500),
        row("2026-12-04", "card", 10),
      ],
      modes,
      "2026-12-04",
    );
    expect(c.slices.map((s) => s.key)).toEqual(["card"]);
    expect(c.slices[0]!.percent).toBe(100);
  });

  it("Pay Later, points and prepaid balance bring no money in and take no colour (DL-5245)", () => {
    const c = buildMoneyCharts(
      [
        row("2026-12-03", "later", 0), // the database counts no money for it
        row("2026-12-04", "cash", 1000), // the same order's balance, paid
        row("2026-12-04", "wallet", 0),
      ],
      [
        { id: "later", name: "Credit", sort_order: 0, base_key: "pay_later" },
        { id: "wallet", name: "Prepaid", sort_order: 1, base_key: "prepaid_balance" },
        { id: "cash", name: "Cash", sort_order: 2, base_key: "cash" },
      ],
      "2026-12-04",
    );
    expect(c.total).toBe(1000);
    expect(c.slices).toEqual([
      expect.objectContaining({ key: "cash", amount: 1000, percent: 100, slot: 1 }),
    ]);
  });

  it("whole-number shares always add up to 100", () => {
    expect(wholePercents([1, 1, 1])).toEqual([34, 33, 33]);
    expect(wholePercents([0, 0])).toEqual([0, 0]);
    expect(wholePercents([2, 1]).reduce((a, b) => a + b, 0)).toBe(100);
  });

  it("rounds the scale top to an easy number", () => {
    expect(niceMax(0)).toBe(1);
    expect(niceMax(46820)).toBe(50000);
    expect(niceMax(1200)).toBe(1500);
    expect(niceMax(100)).toBe(100);
  });

  it("tips stand on their own: never in a day's total, the ring or the sum (DL-5835)", () => {
    const c = buildMoneyCharts(
      [row("2026-12-04", "cash", 500, true, 30), row("2026-12-03", "upi", 0, false, "20.50")],
      modes,
      "2026-12-04",
    );
    expect(c.days.at(-1)).toEqual({
      date: "2026-12-04",
      cash: 500,
      other: 0,
      total: 500,
      tips: 30,
    });
    expect(c.days.at(-2)).toMatchObject({ total: 0, tips: 20.5 });
    expect(c.total).toBe(500);
    expect(c.tips).toBe(50.5);
    expect(c.slices.map((s) => [s.key, s.amount])).toEqual([["cash", 500]]);
  });
});
