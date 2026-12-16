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

  it("a correction whose payment is outside the read counts only in Recorded", () => {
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
