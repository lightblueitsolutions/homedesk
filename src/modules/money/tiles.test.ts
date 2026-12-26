import { describe, expect, it } from "vitest";
import {
  buildMoneyTiles,
  changePercent,
  payLaterTile,
  prevMonthStartOf,
  prevSameDayOf,
} from "./tiles";

describe("money overview tiles: the numbers", () => {
  it("compares this month so far with the same days of last month, short months included", () => {
    expect(prevMonthStartOf("2026-12-04")).toBe("2026-11-01");
    expect(prevSameDayOf("2026-12-04")).toBe("2026-11-04");
    expect(prevSameDayOf("2027-03-31")).toBe("2027-02-28");
    expect(prevSameDayOf("2028-03-31")).toBe("2028-02-29");
    expect(prevMonthStartOf("2027-01-15")).toBe("2026-12-01");
  });

  // What counts as received, a tip, paid on delivery or an advance, and which orders count, is
  // decided in the database: supabase/tests/database/99_m5_money_totals.test.sql.
  it("shows this month day by day, and last month up to the same day", () => {
    const day = (business_date: string, received: number | string, delivery = 0, advance = 0) => ({
      business_date,
      received,
      tips: 5,
      delivery,
      advance,
    });
    const t = buildMoneyTiles(
      {
        days: [
          day("2026-11-02", 1000),
          day("2026-11-04", 80),
          day("2026-11-20", 9999), // last month, after the same day
          day("2026-12-01", "500.00", 0, 500),
          day("2026-12-02", 1000.1, 1000.1),
          day("2026-12-04", -200.05, 200),
        ],
        delivery_orders: 2,
        advance_orders: 1,
        paid_orders: 3,
      },
      "2026-12-04",
    );
    expect(t.recordedDays).toEqual([500, 1000.1, 0, -200.05]);
    expect(t.recorded).toBe(1300.05);
    expect(t.recordedPrev).toBe(1080);
    expect(t.tips).toBe(15);
    expect(t.delivery).toBe(1200.1);
    expect(t.deliveryDays).toEqual([0, 1000.1, 0, 200]);
    expect(t.advance).toBe(500);
    expect(t.advanceDays).toEqual([500, 0, 0, 0]);
    expect([t.deliveryOrders, t.advanceOrders, t.paidOrders]).toEqual([2, 1, 3]);
  });

  it("a month without payments reads zero on every day", () => {
    const none = { days: [], delivery_orders: 0, advance_orders: 0, paid_orders: 0 };
    const t = buildMoneyTiles(none, "2027-03-02");
    expect(t.recordedDays).toEqual([0, 0]);
    expect([t.recorded, t.recordedPrev, t.tips, t.delivery, t.advance]).toEqual([0, 0, 0, 0, 0]);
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
