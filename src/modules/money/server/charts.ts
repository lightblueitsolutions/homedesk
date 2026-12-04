import type { SupabaseClient } from "@supabase/supabase-js";
import {
  buildMoneyCharts,
  chartWindow,
  type ChartMode,
  type ChartPaymentRow,
  type MoneyCharts,
} from "../charts";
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
  if (!branchIds.length) return buildMoneyCharts([], [], today);
  const { from, to } = chartWindow(today);

  const modes = await db.from("payment_modes").select("id, name, sort_order, created_at");
  if (modes.error) return null;

  const rows: ChartPaymentRow[] = [];
  let partial = false;
  for (let page = 0; ; page += 1) {
    if (page >= CHART_MAX_PAGES) {
      partial = true;
      break;
    }
    const start = page * CHART_PAGE;
    const { data, error } = await db
      .from("payments")
      .select("business_date, payment_mode_id, is_cash_like, signed_amount")
      .in("branch_id", branchIds)
      .gte("business_date", from)
      .lte("business_date", to)
      .order("id", { ascending: true })
      .range(start, start + CHART_PAGE - 1);
    if (error) return null;
    const batch = (data ?? []) as ChartPaymentRow[];
    rows.push(...batch);
    if (batch.length < CHART_PAGE) break;
  }

  return buildMoneyCharts(rows, (modes.data ?? []) as ChartMode[], today, { partial });
}
