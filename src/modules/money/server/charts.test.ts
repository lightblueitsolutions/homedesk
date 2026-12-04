import { describe, expect, it, vi } from "vitest";
import type { SupabaseClient } from "@supabase/supabase-js";
import { CHART_MAX_PAGES, CHART_PAGE, loadMoneyCharts } from "./charts";

vi.mock("server-only", () => ({}));

const NOW = new Date("2026-12-04T06:00:00Z");
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;

/**
 * A fake data service over `total` payment rows (ids 1..total), answering keyset pages and
 * returning at most `cap` rows per request whatever was asked (as a lower server limit would).
 */
function fakeDb(total: number, opts: { cap?: number; failOnCall?: number } = {}) {
  const calls: Array<{ gt: string | null; limit: number }> = [];
  const db = {
    from(name: string) {
      if (name === "payment_modes") {
        return {
          select: async () => ({
            data: [{ id: "cash", name: "Cash", sort_order: 1 }],
            error: null,
          }),
        };
      }
      let gt: string | null = null;
      const q = {
        select: () => q,
        in: () => q,
        gte: () => q,
        lte: () => q,
        gt: (_c: string, v: string) => {
          gt = v;
          return q;
        },
        order: () => q,
        limit: async (n: number) => {
          calls.push({ gt, limit: n });
          if (opts.failOnCall === calls.length) return { data: null, error: { message: "x" } };
          const start = gt ? Number(gt.slice(-12)) : 0;
          const size = Math.min(n, opts.cap ?? n, Math.max(0, total - start));
          const data = Array.from({ length: size }, (_, i) => ({
            id: id(start + i + 1),
            business_date: "2026-12-04",
            payment_mode_id: "cash",
            is_cash_like: true,
            signed_amount: 1,
          }));
          return { data, error: null };
        },
      };
      return q;
    },
  };
  return { db: db as unknown as SupabaseClient, calls };
}

describe("loadMoneyCharts (paged read)", () => {
  it("reads every page by id and stops on an empty page", async () => {
    const { db, calls } = fakeDb(2500);
    const c = await loadMoneyCharts(db, ["b"], "Asia/Kolkata", NOW);
    expect(c?.total).toBe(2500);
    expect(c?.partial).toBe(false);
    expect(calls.map((x) => x.gt)).toEqual([null, id(1000), id(2000), id(2500)]);
  });

  it("still reads to the end when the service returns fewer rows than asked", async () => {
    const { db } = fakeDb(2500, { cap: 300 });
    const c = await loadMoneyCharts(db, ["b"], "Asia/Kolkata", NOW);
    expect(c?.total).toBe(2500);
    expect(c?.partial).toBe(false);
  });

  it("exactly the limit is complete; one more row is marked partial", async () => {
    const limit = CHART_PAGE * CHART_MAX_PAGES;
    const exact = await loadMoneyCharts(fakeDb(limit).db, ["b"], "Asia/Kolkata", NOW);
    expect(exact?.partial).toBe(false);
    expect(exact?.total).toBe(limit);
    const over = await loadMoneyCharts(fakeDb(limit + 1).db, ["b"], "Asia/Kolkata", NOW);
    expect(over?.partial).toBe(true);
    expect(over?.total).toBe(limit);
  });

  it("gives up (null) on an error mid-read, and reads nothing for no branches", async () => {
    expect(await loadMoneyCharts(fakeDb(2500, { failOnCall: 2 }).db, ["b"], "UTC", NOW)).toBeNull();
    const { db, calls } = fakeDb(10);
    const c = await loadMoneyCharts(db, [], "UTC", NOW);
    expect(c?.total).toBe(0);
    expect(calls).toHaveLength(0);
  });
});
