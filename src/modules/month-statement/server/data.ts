import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import { parseStatement, type MonthStatement } from "../model";

/** The statement as the signed-in person may see it, or null when they may not open it. */
export async function loadStatement(
  db: SupabaseClient,
  days: { from: string; to: string },
  place: { branchId: string | null; typeLabel?: string },
): Promise<MonthStatement | null> {
  const { data, error } = await db.rpc("report_month_statement", {
    p_from: days.from,
    p_to: days.to,
    p_branch_id: place.branchId,
    p_type_label: place.branchId ? null : (place.typeLabel ?? null),
  });
  return error ? null : parseStatement(data);
}
