import type { SupabaseClient } from "@supabase/supabase-js";
import {
  buildMoneyCharts,
  chartWindow,
  notMoneyModes,
  type ChartMode,
  type ChartPaymentRow,
  type MoneyCharts,
} from "../charts";
import { buildMoneyTiles, tilesFrom } from "../tiles";
import { todayIn } from "./data";

/** Rows asked for at a time (the data service returns at most 1,000 per request). */
export const CHART_PAGE = 1000;
/** Pages read before the pictures say they may be incomplete (DL-2164). */
export const CHART_MAX_PAGES = 20;

/**
 * The two money overview pictures for the given branches, read AS THE SIGNED-IN PERSON: the
 * payments table's own row rules decide which rows come back, and `branchIds` (the branches the
 * cash overview itself covers) narrows them further. Nothing is written and no server key is used.
 */
export async function loadMoneyCharts(
  db: SupabaseClient,
  branchIds: string[],
  timeZone: string,
  now = new Date(),
): Promise<MoneyCharts | null> {
  const today = todayIn(timeZone, now);
  if (!branchIds.length)
    return { ...buildMoneyCharts([], [], today), tiles: buildMoneyTiles([], today) };

  const modes = await db
    .from("payment_modes")
    .select("id, name, sort_order, base_key, created_at, first_used_at");
  if (modes.error) return null;
  const modeRows = (modes.data ?? []) as ChartMode[];

  // Two reads, each with its own row limit (review S1 of PR 115): the pictures' last 14 days, and
  // the tiles' last month and this month. Sharing one limit over the longer span would make the
  // pictures incomplete for busy companies sooner than before.
  const { from, to } = chartWindow(today);
  const [chartRead, tileRead] = await Promise.all([
    readPayments(db, branchIds, from, to),
    readPayments(db, branchIds, tilesFrom(today), to),
  ]);
  if (!chartRead || !tileRead) return null;
  const originals = await readOriginalKinds(db, tileRead.rows);
  if (!originals) return null;

  return {
    ...buildMoneyCharts(chartRead.rows, modeRows, today, {
      partial: chartRead.partial,
    }),
    tiles: buildMoneyTiles(tileRead.rows, today, {
      partial: tileRead.partial,
      notMoney: notMoneyModes(modeRows),
      originals,
    }),
  };
}

/** Payments looked up at a time: the ids travel in the address of the request. */
const LOOKUP = 100;

/**
 * The kinds of the payments that rows here correct but that are older than the read (a correction
 * has no age limit and takes the day it is made). An original the person may not read is left out;
 * its correction then counts in Recorded only.
 */
export async function readOriginalKinds(
  db: SupabaseClient,
  rows: ChartPaymentRow[],
): Promise<Map<string, string> | null> {
  const known = new Set(rows.map((r) => r.id));
  const missing = [
    ...new Set(
      rows.flatMap((r) =>
        r.corrects_payment_id && !known.has(r.corrects_payment_id) ? [r.corrects_payment_id] : [],
      ),
    ),
  ];
  const kinds = new Map<string, string>();
  for (let i = 0; i < missing.length; i += LOOKUP) {
    const { data, error } = await db
      .from("payments")
      .select("id, kind")
      .in("id", missing.slice(i, i + LOOKUP));
    if (error) return null;
    for (const r of (data ?? []) as Array<{ id: string; kind: string }>) kinds.set(r.id, r.kind);
  }
  return kinds;
}

/**
 * Payment rows of the branches between two business days, as the signed-in person. Paged by id
 * (keyset), not by offset: a payment recorded while the pages are read cannot shift rows between
 * pages, and a data service that returns fewer rows per request than asked still reads to the end
 * (the loop stops on an empty page, not a short one). Past CHART_MAX_PAGES pages it stops and
 * says the read is partial.
 */
export async function readPayments(
  db: SupabaseClient,
  branchIds: string[],
  from: string,
  to: string,
): Promise<{ rows: ChartPaymentRow[]; partial: boolean } | null> {
  const rows: ChartPaymentRow[] = [];
  let lastId: string | null = null;
  for (let page = 0; ; page += 1) {
    let q = db
      .from("payments")
      .select(
        "id, business_date, payment_mode_id, is_cash_like, signed_amount, job_id, kind, corrects_payment_id",
      )
      .in("branch_id", branchIds)
      .gte("business_date", from)
      .lte("business_date", to);
    if (lastId) q = q.gt("id", lastId);
    // After the last allowed page, ask for one row only: is there anything left?
    const size = page >= CHART_MAX_PAGES ? 1 : CHART_PAGE;
    const { data, error } = await q.order("id", { ascending: true }).limit(size);
    if (error) return null;
    const batch = (data ?? []) as Array<ChartPaymentRow & { id: string }>;
    if (!batch.length) return { rows, partial: false };
    if (page >= CHART_MAX_PAGES) return { rows, partial: true };
    rows.push(...batch);
    lastId = batch[batch.length - 1]!.id;
  }
}
