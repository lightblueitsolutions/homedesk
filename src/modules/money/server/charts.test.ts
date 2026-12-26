import { describe, expect, it, vi } from "vitest";
import type { SupabaseClient } from "@supabase/supabase-js";
import {
  CHART_MAX_PAGES,
  CHART_PAGE,
  loadMoneyCharts,
  readOriginalKinds,
  readPayments,
} from "./charts";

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
  opts: {
    cap?: number;
    failOnCall?: number;
    date?: (n: number) => string;
    row?: (n: number) => Record<string, unknown>;
  } = {},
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
          // Answers only the columns asked for, as the real service does.
          select: async (columns: string) => ({
            data: [
              { id: "cash", name: "Cash", sort_order: 1, base_key: "cash" },
              { id: "later", name: "Pay Later", sort_order: 2, base_key: "pay_later" },
            ].map((m) =>
              Object.fromEntries(
                Object.entries(m).filter(([k]) => columns.split(/,\s*/).includes(k)),
              ),
            ),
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
          // Rows in id order inside the asked date range, after the last id read.
          const dateOf = (k: number) => (opts.date ? opts.date(k) : "2026-12-04");
          const start = gt ? Number(gt.slice(-12)) : 0;
          const ids: number[] = [];
          for (let k = start + 1; k <= total && ids.length < Math.min(n, opts.cap ?? n); k += 1) {
            const d = dateOf(k);
            if ((!from || d >= from) && (!to || d <= to)) ids.push(k);
          }
          const data = ids.map((k) => ({
            id: id(k),
            business_date: dateOf(k),
            payment_mode_id: "cash",
            is_cash_like: true,
            signed_amount: 1,
            kind: "final",
            job_id: `j${k}`,
            ...opts.row?.(k),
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
    const r = await readPayments(fakeDb(2500, { cap: 300 }).db, ["b"], "2026-11-01", "2026-12-04");
    expect(r?.rows).toHaveLength(2500);
    expect(r?.partial).toBe(false);
  });

  it("exactly the limit is complete; one more row is marked partial", async () => {
    const limit = CHART_PAGE * CHART_MAX_PAGES;
    const exact = await readPayments(fakeDb(limit).db, ["b"], "2026-11-01", "2026-12-04");
    expect(exact?.partial).toBe(false);
    expect(exact?.rows).toHaveLength(limit);
    const over = await readPayments(fakeDb(limit + 1).db, ["b"], "2026-11-01", "2026-12-04");
    expect(over?.partial).toBe(true);
    expect(over?.rows).toHaveLength(limit);
  });

  it("gives up (null) on an error mid-read", async () => {
    expect(
      await readPayments(fakeDb(2500, { failOnCall: 2 }).db, ["b"], "2026-11-01", "2026-12-04"),
    ).toBeNull();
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

  it("a cut tiles read is marked on the tiles even when the pictures' read is complete", async () => {
    const limit = CHART_PAGE * CHART_MAX_PAGES;
    // All but 10 rows fall in early November: outside the pictures' 14 days.
    const c = await loadMoneyCharts(
      fakeDb(limit + 11, { date: (k) => (k <= limit + 1 ? "2026-11-02" : "2026-12-03") }).db,
      ["b"],
      "UTC",
      NOW,
    );
    expect(c?.tiles?.partial).toBe(true);
    expect(c?.partial).toBe(false);
    expect(c?.total).toBe(10);
  });

  it("the pictures use their own 14 days, the tiles the two months", async () => {
    const c = await loadMoneyCharts(
      fakeDb(6, { date: (k) => (k <= 3 ? "2026-11-02" : "2026-12-03") }).db,
      ["b"],
      "UTC",
      NOW,
    );
    expect(c?.total).toBe(3); // pictures: only December rows
    expect(c?.tiles?.recordedPrev).toBe(3);
    expect(c?.tiles?.recorded).toBe(3);
  });

  it("reads nothing for no branches, and gives up when a read fails", async () => {
    const { db, calls } = fakeDb(10);
    const c = await loadMoneyCharts(db, [], "UTC", NOW);
    expect(c?.tiles?.recorded).toBe(0);
    expect(calls).toHaveLength(0);
    expect(await loadMoneyCharts(fakeDb(10, { failOnCall: 1 }).db, ["b"], "UTC", NOW)).toBeNull();
  });
});

describe("loadMoneyCharts: a Pay Later order counts once (DL-5245)", () => {
  it("leaves the Pay Later row out of the tiles and the pictures, and counts its settlement", async () => {
    const { db } = fakeDb(2, {
      row: (n) =>
        n === 1
          ? { payment_mode_id: "later", is_cash_like: false, signed_amount: 1000, job_id: "j1" }
          : { signed_amount: 1000, kind: "pay_later_settlement", job_id: "j1" },
    });
    const c = await loadMoneyCharts(db, ["b"], "Asia/Kolkata", NOW);
    expect(c?.total).toBe(1000);
    expect(c?.slices.map((s) => s.key)).toEqual(["cash"]);
    expect(c?.tiles?.recorded).toBe(1000);
    expect(c?.tiles?.delivery).toBe(0);
  });
});

describe("the kinds of older payments that corrections belong to (DL-5250)", () => {
  const correction = (n: number, corrects: string | null) => ({
    id: id(n),
    business_date: "2026-12-02",
    payment_mode_id: "cash",
    is_cash_like: true,
    signed_amount: -1,
    kind: "correction_minus",
    corrects_payment_id: corrects,
  });
  const lookup = (fail = false) => {
    const asked: string[][] = [];
    const db = {
      from: () => ({
        select: () => ({
          in: async (_c: string, ids: string[]) => {
            asked.push(ids);
            return fail
              ? { data: null, error: { message: "x" } }
              : { data: ids.map((i) => ({ id: i, kind: "tip" })), error: null };
          },
        }),
      }),
    } as unknown as SupabaseClient;
    return { db, asked };
  };

  it("asks only for payments that are not in the read, each once, in small groups", async () => {
    const { db, asked } = lookup();
    const rows = [
      correction(1, null),
      correction(2, id(1)),
      ...Array.from({ length: 150 }, (_, i) => correction(10 + i, id(1000 + i))),
      correction(500, id(1000)),
    ];
    const kinds = await readOriginalKinds(db, rows);
    expect(asked.map((a) => a.length)).toEqual([100, 50]);
    expect(kinds!.size).toBe(150);
    expect(kinds!.get(id(1000))).toBe("tip");
  });

  it("asks nothing when every original is there, and gives no figure when the look-up fails", async () => {
    const none = lookup();
    expect((await readOriginalKinds(none.db, [correction(2, null)]))!.size).toBe(0);
    expect(none.asked).toEqual([]);
    expect(await readOriginalKinds(lookup(true).db, [correction(2, id(1))])).toBeNull();
  });
});
