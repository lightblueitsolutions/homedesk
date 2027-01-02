import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import { holidaysBetween, type HolidayRow } from "../holidays";
import { WEEKDAYS, weekFromRows, type BranchCalendar, type DayHours, type Holiday } from "../model";
import { fetchAllRows } from "@/core/data/fetch-all";

// Reads for branch hours. Every one runs as the signed-in person (the caller passes the user's
// database connection), so row level security decides what comes back: staff read the hours of
// branches they can see.

type Row = Record<string, unknown>;
const rows = (r: { data: unknown }): Row[] => (Array.isArray(r.data) ? (r.data as Row[]) : []);

const HOLIDAY_COLUMNS = "id, branch_id, holiday_on, name, is_yearly, ends_on";
const holidayRow = (r: Row): HolidayRow => ({
  id: r.id as string,
  branchId: (r.branch_id as string | null) ?? null,
  on: r.holiday_on as string,
  name: r.name as string,
  isYearly: r.is_yearly === true,
  endsOn: (r.ends_on as string | null) ?? null,
});

/** The rows that can give a holiday between two days: the company's own and those of these branches. */
async function holidayRows(
  db: SupabaseClient,
  branchIds: string[],
  fromDay: string,
  toDay: string,
): Promise<HolidayRow[]> {
  // Every row, page by page: no quiet cut at 1,000 (audit PERF-01, DL-5350).
  const r = await fetchAllRows((from, to) => {
    const q = db.from("branch_holidays").select(HOLIDAY_COLUMNS);
    return (
      branchIds.length
        ? q.or(`branch_id.is.null,branch_id.in.(${branchIds.join(",")})`)
        : q.is("branch_id", null)
    )
      .lte("holiday_on", toDay)
      .or(`holiday_on.gte.${fromDay},is_yearly.is.true`)
      .order("holiday_on")
      .order("id")
      .range(from, to);
  });
  return rows({ data: r.rows }).map(holidayRow);
}

/** The holidays of the whole company between two days, as they are stored (DL-5868). */
export const loadCompanyHolidays = (
  db: SupabaseClient,
  fromDay: string,
  toDay: string,
): Promise<HolidayRow[]> => holidayRows(db, [], fromDay, toDay);

/** One branch's week and its holidays, the company's too, between two days (YYYY-MM-DD). */
export async function loadBranchHours(
  db: SupabaseClient,
  branchId: string,
  fromDay: string,
  toDay: string,
): Promise<{ week: DayHours[]; holidays: Holiday[] }> {
  const [h, x] = await Promise.all([
    db
      .from("branch_hours")
      .select("weekday, is_open, opens_at, closes_at")
      .eq("branch_id", branchId),
    holidayRows(db, [branchId], fromDay, toDay),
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
    holidays: holidaysBetween(x, fromDay, toDay),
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
    holidayRows(db, branchIds, fromDay, toDay),
  ]);
  const closed = rows(h);
  const off = holidaysBetween(x, fromDay, toDay);
  return branchIds.map((id) => ({
    branchId: id,
    closedWeekdays: WEEKDAYS.filter((w) =>
      closed.some((r) => r.branch_id === id && r.weekday === w),
    ),
    holidays: off
      .filter((r) => r.branchId === null || r.branchId === id)
      .map((r) => ({ on: r.on, name: r.name })),
  }));
}
