import type { SupabaseClient } from "@supabase/supabase-js";
import {
  buildMoneyCharts,
  chartWindow,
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
  // From the first day of last month: the tiles compare this month with last month (DL-2181);
  // the pictures use their own last 14 days of the same rows.
  const { to } = chartWindow(today);
  const from = tilesFrom(today);

  const modes = await db
    .from("payment_modes")
    .select("id, name, sort_order, created_at, first_used_at");
  if (modes.error) return null;

  // Paged by id (keyset), not by offset: a payment recorded while the pages are read cannot shift
  // rows between pages, and a data service that returns fewer rows per request than asked still
  // reads to the end (the loop stops on an empty page, not a short one).
  const rows: ChartPaymentRow[] = [];
  let lastId: string | null = null;
  let partial = false;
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
    if (!batch.length) break;
    if (page >= CHART_MAX_PAGES) {
      partial = true;
      break;
    }
    rows.push(...batch);
    lastId = batch[batch.length - 1]!.id;
  }

  return {
    ...buildMoneyCharts(rows, (modes.data ?? []) as ChartMode[], today, { partial }),
    tiles: buildMoneyTiles(rows, today),
  };
}
