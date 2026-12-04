import { describe, expect, it, vi } from "vitest";
import type { SupabaseClient } from "@supabase/supabase-js";
import { CHART_MAX_PAGES, CHART_PAGE, loadMoneyCharts, readPayments } from "./charts";

vi.mock("server-only", () => ({}));

const NOW = new Date("2026-12-04T06:00:00Z");
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;

/**
 * A fake data service over `total` payment rows (ids 1..total), answering keyset pages and
 * returning at most `cap` rows per request whatever was asked (as a lower server limit would).
 * It records every request's date range and page start.
 */
function fakeDb(
  total: number,
  opts: { cap?: number; failOnCall?: number; date?: (n: number) => string } = {},
) {
  const calls: Array<{
    gt: string | null;
    limit: number;
    from?: string;
    to?: string;
    select?: string;
  }> = [];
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
      let from: string | undefined;
      let to: string | undefined;
      let select: string | undefined;
      const q = {
        select: (s: string) => {
          select = s;
          return q;
        },
        in: () => q,
        gte: (_c: string, v: string) => {
          from = v;
          return q;
        },
        lte: (_c: string, v: string) => {
          to = v;
          return q;
        },
        gt: (_c: string, v: string) => {
          gt = v;
          return q;
        },
        order: () => q,
        limit: async (n: number) => {
          calls.push({ gt, limit: n, from, to, select });
          if (opts.failOnCall === calls.length) return { data: null, error: { message: "x" } };
          const start = gt ? Number(gt.slice(-12)) : 0;
          const size = Math.min(n, opts.cap ?? n, Math.max(0, total - start));
          const data = Array.from({ length: size }, (_, i) => ({
            id: id(start + i + 1),
            business_date: opts.date ? opts.date(start + i + 1) : "2026-12-04",
            payment_mode_id: "cash",
            is_cash_like: true,
            signed_amount: 1,
            kind: "final",
            job_id: `j${start + i + 1}`,
          }));
          return { data, error: null };
        },
      };
      return q;
    },
  };
  return { db: db as unknown as SupabaseClient, calls };
}

describe("readPayments (paged read)", () => {
  it("reads every page by id and stops on an empty page", async () => {
    const { db, calls } = fakeDb(2500);
    const r = await readPayments(db, ["b"], "2026-11-01", "2026-12-04");
    expect(r?.rows).toHaveLength(2500);
    expect(r?.partial).toBe(false);
    expect(calls.map((x) => x.gt)).toEqual([null, id(1000), id(2000), id(2500)]);
  });

  it("still reads to the end when the service returns fewer rows than asked", async () => {
    const r = await readPayments(fakeDb(2500, { cap: 300 }).db, ["b"], "a", "b");
    expect(r?.rows).toHaveLength(2500);
    expect(r?.partial).toBe(false);
  });

  it("exactly the limit is complete; one more row is marked partial", async () => {
    const limit = CHART_PAGE * CHART_MAX_PAGES;
    const exact = await readPayments(fakeDb(limit).db, ["b"], "a", "b");
    expect(exact?.partial).toBe(false);
    expect(exact?.rows).toHaveLength(limit);
    const over = await readPayments(fakeDb(limit + 1).db, ["b"], "a", "b");
    expect(over?.partial).toBe(true);
    expect(over?.rows).toHaveLength(limit);
  });

  it("gives up (null) on an error mid-read", async () => {
    expect(await readPayments(fakeDb(2500, { failOnCall: 2 }).db, ["b"], "a", "b")).toBeNull();
  });
});

describe("loadMoneyCharts (pictures and tiles)", () => {
  it("reads the pictures' 14 days and the tiles' two months separately, each with its own limit", async () => {
    const { db, calls } = fakeDb(10, {
      date: (n) => (n <= 4 ? "2026-11-02" : "2026-12-03"),
    });
    const c = await loadMoneyCharts(db, ["b"], "Asia/Kolkata", NOW);
    const ranges = new Set(calls.map((x) => `${x.from}..${x.to}`));
    expect(ranges).toEqual(new Set(["2026-11-21..2026-12-04", "2026-11-01..2026-12-04"]));
    // The tile read carries what the tiles need (kinds, orders, corrections).
    expect(calls[0]!.select).toContain("kind");
    expect(calls[0]!.select).toContain("corrects_payment_id");
    expect(c?.tiles?.recorded).toBe(6);
    expect(c?.tiles?.recordedPrev).toBe(4);
    expect(c?.tiles?.deliveryOrders).toBe(6);
    expect(c?.tiles?.partial).toBe(false);
  });

  it("marks the tiles partial when their own read is cut", async () => {
    const limit = CHART_PAGE * CHART_MAX_PAGES;
    const c = await loadMoneyCharts(fakeDb(limit + 1).db, ["b"], "UTC", NOW);
    expect(c?.tiles?.partial).toBe(true);
    expect(c?.partial).toBe(true);
  });

  it("reads nothing for no branches, and gives up when a read fails", async () => {
    const { db, calls } = fakeDb(10);
    const c = await loadMoneyCharts(db, [], "UTC", NOW);
    expect(c?.tiles?.recorded).toBe(0);
    expect(calls).toHaveLength(0);
    expect(await loadMoneyCharts(fakeDb(10, { failOnCall: 1 }).db, ["b"], "UTC", NOW)).toBeNull();
  });
});
