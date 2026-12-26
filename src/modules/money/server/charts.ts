import type { SupabaseClient } from "@supabase/supabase-js";
import { buildMoneyCharts, type ChartMode, type ChartRow, type MoneyCharts } from "../charts";
import { buildMoneyTiles, type MonthFigures } from "../tiles";

/**
 * The two money overview pictures and the number tiles for one location, or for every location the person has (null).
 * The figures come added up from the shared money figures (DL-5835), the
 * same ones the reports and the day-end close read; the database decides who may see them.
 */
export async function loadMoneyCharts(
  db: SupabaseClient,
  branchId: string | null,
): Promise<MoneyCharts | null> {
  const [figures, modes] = await Promise.all([
    db.rpc("money_overview_days", { p_branch_id: branchId }),
    db.from("payment_modes").select("id, name, sort_order, base_key, created_at, first_used_at"),
  ]);
  const answer = figures.data as {
    today: string;
    rows: ChartRow[];
    month: MonthFigures;
  } | null;
  if (figures.error || modes.error || !answer) return null;
  return {
    ...buildMoneyCharts(answer.rows, (modes.data ?? []) as ChartMode[], answer.today),
    tiles: buildMoneyTiles(answer.month, answer.today),
  };
}
