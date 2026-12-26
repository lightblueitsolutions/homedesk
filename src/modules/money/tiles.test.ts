import { describe, expect, it } from "vitest";
import type { ChartPaymentRow } from "./charts";
import {
  buildMoneyTiles,
  changePercent,
  payLaterTile,
  prevMonthStartOf,
  prevSameDayOf,
  tilesFrom,
} from "./tiles";

const row = (
  id: string,
  business_date: string,
  kind: string,
  signed_amount: number,
  job_id = "j1",
  corrects_payment_id: string | null = null,
): ChartPaymentRow => ({
  id,
  business_date,
  kind,
  signed_amount,
  job_id,
  corrects_payment_id,
  payment_mode_id: "m",
  is_cash_like: true,
});

describe("money overview tiles: the numbers", () => {
  it("compares this month so far with the same days of last month, short months included", () => {
    expect(prevMonthStartOf("2026-12-04")).toBe("2026-11-01");
    expect(prevSameDayOf("2026-12-04")).toBe("2026-11-04");
    expect(prevSameDayOf("2027-03-31")).toBe("2027-02-28");
    expect(prevSameDayOf("2028-03-31")).toBe("2028-02-29");
    expect(prevMonthStartOf("2027-01-15")).toBe("2026-12-01");
    expect(tilesFrom("2026-12-04")).toBe("2026-11-01");
  });

  it("adds up recorded, on-delivery and advance money with corrections and refunds", () => {
    const t = buildMoneyTiles(
      [
        row("a1", "2026-12-01", "advance", 500, "j1"),
        row("f1", "2026-12-02", "final", 1000, "j1"),
        row("f2", "2026-12-04", "final", 300, "j2"),
        row("c1", "2026-12-04", "correction_minus", -100, "j2", "f2"), // corrects a final
        row("c2", "2026-12-03", "correction_plus", 50, "j1", "a1"), // corrects an advance
        row("r1", "2026-12-04", "refund", -200, "j3"),
        row("a2", "2026-12-03", "advance", 400, "j4"),
        row("p1", "2026-11-02", "final", 1000, "j9"), // last month, inside the same days
        row("p2", "2026-11-20", "final", 9999, "j9"), // last month, after the same day
      ],
      "2026-12-04",
    );
    expect(t.recorded).toBe(1950);
    expect(t.recordedDays).toEqual([500, 1000, 450, 0]);
    expect(t.recordedPrev).toBe(1000);
    expect(t.delivery).toBe(1200);
    expect(t.deliveryDays).toEqual([0, 1000, 0, 200]);
    expect(t.advance).toBe(950);
    expect(t.advanceOrders).toBe(2);
    expect(t.deliveryOrders).toBe(2);
    // j1, j2 and j4 had money on delivery or in advance; j1 and j2 on delivery.
    expect(t.paidOrders).toBe(3);
  });

  it("a correction of an older payment counts with that payment's kind (DL-5250)", () => {
    const originals = new Map([
      ["old-tip", "tip"],
      ["old-advance", "advance"],
      ["old-final", "final"],
    ]);
    const t = buildMoneyTiles(
      [
        row("f", "2026-12-02", "final", 1000, "j1"),
        row("c1", "2026-12-02", "correction_minus", -200, "j2", "old-tip"),
        row("c2", "2026-12-03", "correction_minus", -50, "j3", "old-advance"),
        row("c3", "2026-12-03", "correction_plus", 30, "j4", "old-final"),
        row("c4", "2026-11-02", "correction_minus", -70, "j5", "old-tip"),
      ],
      "2026-12-04",
      { originals },
    );
    expect(t.tips).toBe(-200);
    expect(t.recorded).toBe(980);
    expect(t.advance).toBe(-50);
    expect(t.delivery).toBe(1030);
    expect(t.recordedPrev).toBe(0);
  });

  it("a correction whose payment the person may not read counts only in Recorded", () => {
    const t = buildMoneyTiles(
      [row("c", "2026-12-02", "correction_minus", -40, "j", "gone")],
      "2026-12-04",
    );
    expect(t.recorded).toBe(-40);
    expect(t.delivery).toBe(0);
    expect(t.advance).toBe(0);
  });

  it("change is whole percent, and none when last month had nothing", () => {
    expect(changePercent(112, 100)).toBe(12);
    expect(changePercent(95, 100)).toBe(-5);
    expect(changePercent(10, 0)).toBeNull();
  });

  it("Pay Later totals: limit share over the listed rows only", () => {
    expect(payLaterTile(null)).toBeNull();
    expect(
      payLaterTile({
        total_owed: "8870.00",
        customers_owing: 5,
        is_on: true,
        rows: [
          { balance: 2000, limit: 5000 },
          { balance: "500", limit: "5000" },
          { balance: 0, limit: 5000 },
        ],
      }),
    ).toEqual({ owed: 8870, customers: 5, limitUsed: 25, isOn: true });
    expect(payLaterTile({ total_owed: 0, customers_owing: 0, is_on: false, rows: [] })).toEqual({
      owed: 0,
      customers: 0,
      limitUsed: null,
      isOn: false,
    });
  });
});

describe("money overview tiles: only money that came in (DL-5245)", () => {
  const later = new Set(["later", "points", "prepaid"]);
  const inMode = (r: ChartPaymentRow, mode: string): ChartPaymentRow => ({
    ...r,
    payment_mode_id: mode,
  });
  const build = (rows: ChartPaymentRow[]) =>
    buildMoneyTiles(rows, "2026-12-10", { notMoney: later });

  it("a Pay Later order counts once, on the day it is paid, and not as paid on delivery", () => {
    const t = build([
      inMode(row("f1", "2026-12-02", "final", 1000, "j1"), "later"),
      row("s1", "2026-12-10", "pay_later_settlement", 1000, "j1"),
    ]);
    expect(t.recorded).toBe(1000);
    expect(t.recordedDays[1]).toBe(0);
    expect(t.recordedDays[9]).toBe(1000);
    expect(t.delivery).toBe(0);
    expect(t.deliveryOrders).toBe(0);
    expect(t.paidOrders).toBe(0);
  });

  it("points and prepaid balance are not money; the package sold is", () => {
    const t = build([
      row("m1", "2026-12-01", "membership_sale", 900, "j1"),
      inMode(row("f1", "2026-12-02", "final", 300, "j2"), "prepaid"),
      inMode(row("f2", "2026-12-02", "final", 45, "j3"), "points"),
      row("t1", "2026-12-02", "tip", 25, "j3"),
      row("f3", "2026-12-02", "final", 55, "j3"),
    ]);
    expect(t.recorded).toBe(955);
    expect(t.tips).toBe(25);
    expect(t.delivery).toBe(55);
    expect(t.deliveryOrders).toBe(1);
  });

  it("tips stand beside Recorded, this month and in the comparison, a corrected tip too (DL-5250)", () => {
    const t = build([
      row("f1", "2026-12-02", "final", 100, "j1"),
      row("t1", "2026-12-02", "tip", 30, "j1"),
      row("c1", "2026-12-03", "correction_minus", -10, "j1", "t1"),
      row("f0", "2026-11-02", "final", 80, "j0"),
      row("t0", "2026-11-02", "tip", 40, "j0"),
    ]);
    expect(t.recorded).toBe(100);
    expect(t.recordedDays[1]).toBe(100);
    expect(t.tips).toBe(20);
    expect(t.recordedPrev).toBe(80);
  });

  it("a payment moved from Pay Later to cash by a correction counts as cash on delivery", () => {
    const t = build([
      inMode(row("f1", "2026-12-02", "final", 700, "j1"), "later"),
      inMode(row("c1", "2026-12-03", "correction_minus", -700, "j1", "f1"), "later"),
      row("c2", "2026-12-03", "correction_plus", 700, "j1", "f1"),
    ]);
    expect(t.recorded).toBe(700);
    expect(t.delivery).toBe(700);
    expect(t.deliveryOrders).toBe(1);
  });

  it("an order whose payment was corrected away is no longer counted", () => {
    const t = build([
      row("f1", "2026-12-02", "final", 700, "j1"),
      row("c1", "2026-12-03", "correction_minus", -700, "j1", "f1"),
      row("a1", "2026-12-03", "advance", 100, "j2"),
    ]);
    expect(t.deliveryOrders).toBe(0);
    expect(t.paidOrders).toBe(1);
  });
});
