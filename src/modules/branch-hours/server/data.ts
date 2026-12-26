import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import { WEEKDAYS, weekFromRows, type BranchCalendar, type DayHours, type Holiday } from "../model";
import { fetchAllRows } from "@/core/data/fetch-all";

// Reads for branch hours. Every one runs as the signed-in person (the caller passes the user's
// database connection), so row level security decides what comes back: staff read the hours of
// branches they can see.

type Row = Record<string, unknown>;
const rows = (r: { data: unknown }): Row[] => (Array.isArray(r.data) ? (r.data as Row[]) : []);

/** One branch's week and its holidays from `fromDay` on (YYYY-MM-DD, the company's today). */
export async function loadBranchHours(
  db: SupabaseClient,
  branchId: string,
  fromDay: string,
): Promise<{ week: DayHours[]; holidays: Holiday[] }> {
  const [h, x] = await Promise.all([
    db
      .from("branch_hours")
      .select("weekday, is_open, opens_at, closes_at")
      .eq("branch_id", branchId),
    db
      .from("branch_holidays")
      .select("id, holiday_on, name")
      .eq("branch_id", branchId)
      .gte("holiday_on", fromDay)
      .order("holiday_on")
      .limit(200),
  ]);
  return {
    week: weekFromRows(
      rows(h) as Array<{
        weekday: number;
        is_open: boolean;
        opens_at: string | null;
        closes_at: string | null;
      }>,
    ),
    holidays: rows(x).map((r) => ({
      id: r.id as string,
      on: r.holiday_on as string,
      name: r.name as string,
    })),
  };
}

/** Closed weekdays and holidays between two days, for each branch (first entry warning). */
export async function loadCalendars(
  db: SupabaseClient,
  branchIds: string[],
  fromDay: string,
  toDay: string,
): Promise<BranchCalendar[]> {
  if (!branchIds.length) return [];
  const [h, x] = await Promise.all([
    db
      .from("branch_hours")
      .select("branch_id, weekday, is_open")
      .in("branch_id", branchIds)
      .eq("is_open", false),
    // Every row, page by page: no quiet cut at 1,000 (audit PERF-01, DL-5350).
    fetchAllRows((from, to) =>
      db
        .from("branch_holidays")
        .select("branch_id, holiday_on, name")
        .in("branch_id", branchIds)
        .gte("holiday_on", fromDay)
        .lte("holiday_on", toDay)
        .order("holiday_on")
        .order("branch_id")
        .range(from, to),
    ).then((r) => ({ data: r.rows, error: r.error })),
  ]);
  const closed = rows(h);
  const off = rows(x);
  return branchIds.map((id) => ({
    branchId: id,
    closedWeekdays: WEEKDAYS.filter((w) =>
      closed.some((r) => r.branch_id === id && r.weekday === w),
    ),
    holidays: off
      .filter((r) => r.branch_id === id)
      .map((r) => ({ on: r.holiday_on as string, name: r.name as string })),
  }));
}
