import { describe, expect, it, vi } from "vitest";
import type { SupabaseClient } from "@supabase/supabase-js";
import { loadMoneyCharts } from "./charts";

vi.mock("server-only", () => ({}));

/** A fake data service: the figures by day come added up from the database (DL-5835). */
function fakeDb(answer: unknown, error: unknown = null) {
  const asked: unknown[] = [];
  const db = {
    rpc: async (name: string, args: unknown) => {
      asked.push([name, args]);
      return { data: answer, error };
    },
    from: () => ({
      select: async () => ({ data: [{ id: "cash", name: "Cash", sort_order: 1 }], error: null }),
    }),
  };
  return { db: db as unknown as SupabaseClient, asked };
}

const row = {
  business_date: "2026-12-04",
  payment_mode_id: "cash",
  is_cash_like: true,
  money_in: 900,
  tip_amount: 30,
};

const month = {
  days: [
    { business_date: "2026-11-04", received: 400, tips: 0, delivery: 400, advance: 0 },
    { business_date: "2026-12-04", received: 900, tips: 30, delivery: 600, advance: 300 },
  ],
  delivery_orders: 2,
  advance_orders: 1,
  paid_orders: 3,
};

describe("loadMoneyCharts", () => {
  it("draws the shared figures for one location, ending on the company's own today", async () => {
    const { db, asked } = fakeDb({ today: "2026-12-04", rows: [row], month });
    const c = await loadMoneyCharts(db, "b1");
    expect(asked).toEqual([["money_overview_days", { p_branch_id: "b1" }]]);
    expect(c?.to).toBe("2026-12-04");
    expect(c?.total).toBe(900);
    expect(c?.tips).toBe(30);
    // The tiles come from the same answer.
    expect(c?.tiles?.recorded).toBe(900);
    expect(c?.tiles?.recordedPrev).toBe(400);
    expect(c?.tiles?.tips).toBe(30);
    expect(c?.tiles?.paidOrders).toBe(3);
  });

  it("asks for every location the person has when none is chosen", async () => {
    const { db, asked } = fakeDb({ today: "2026-12-04", rows: [], month });
    expect((await loadMoneyCharts(db, null))?.total).toBe(0);
    expect(asked).toEqual([["money_overview_days", { p_branch_id: null }]]);
  });

  it("gives nothing when the database refuses or fails", async () => {
    expect(await loadMoneyCharts(fakeDb(null).db, null)).toBeNull();
    expect(await loadMoneyCharts(fakeDb(null, { message: "x" }).db, null)).toBeNull();
  });
});
