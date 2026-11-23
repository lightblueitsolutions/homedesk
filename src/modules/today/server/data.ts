import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { DailySheet, TodayBoard } from "../model";

// Reads for the Today board and the daily job sheet. Both run as the signed-in person (the caller
// passes the user's database connection): the database decides every tile and every row.

export async function loadToday(
  db: SupabaseClient,
  branchId: string | null,
): Promise<TodayBoard | null> {
  const { data, error } = await db.rpc("today_board", { p_branch_id: branchId });
  if (error || !data) return null;
  return data as TodayBoard;
}

export async function loadDailySheet(
  db: SupabaseClient,
  branchId: string,
  day: string | null,
): Promise<DailySheet | null> {
  const { data, error } = await db.rpc("today_job_sheet", { p_branch_id: branchId, p_day: day });
  if (error || !data) return null;
  return data as DailySheet;
}
