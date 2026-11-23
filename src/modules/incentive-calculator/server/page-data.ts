import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import { loadMoneySettings, todayIn } from "@/modules/money/server/data";
import type { CalcOptions, Month } from "../model";

export interface CalculatorPageData {
  options: CalcOptions | null;
  initialMonth: Month | null;
  currency: string;
  dayOfMonth: number;
  daysInMonth: number;
}

/** What the calculator page needs, read as the signed-in person (the database decides the plans). */
export async function loadCalculatorPage(
  db: SupabaseClient,
  tenantId: string,
): Promise<CalculatorPageData> {
  const [settings, opts] = await Promise.all([
    loadMoneySettings(db, tenantId),
    db.rpc("incentive_calculator_options"),
  ]);
  const options = opts.error ? null : ((opts.data as CalcOptions | null) ?? null);
  const first = options?.departments[0];
  const plan = first?.plans[0];
  let initialMonth: Month | null = null;
  if (first && plan) {
    const { data, error } = await db.rpc("incentive_calculator", {
      p_rule_id: plan.rule_id,
      p_workspace_id: first.id,
      p_avg_sale: null,
    });
    initialMonth = error ? null : ((data as Month | null) ?? null);
  }
  const today = todayIn(settings.timeZone);
  const [y, m, d] = today.split("-").map(Number);
  return {
    options,
    initialMonth,
    currency: settings.currency,
    dayOfMonth: d ?? 1,
    daysInMonth: new Date(Date.UTC(y ?? 2000, m ?? 1, 0)).getUTCDate(),
  };
}
