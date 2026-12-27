// Branch hours and holidays (Phase 2 section 3): shapes and pure rules shared by the screen, the
// server actions and the first entry warning. The database applies the same rules again
// (public.branch_hours_action); these only give quick, friendly answers on the screen.

/** ISO weekday: 1 Monday ... 7 Sunday (the database's numbering). */
export type Weekday = 1 | 2 | 3 | 4 | 5 | 6 | 7;
import { errorCodesFrom } from "@/core/errors/codes";
import { dayIn } from "@/core/regional/days";
export const WEEKDAYS: Weekday[] = [1, 2, 3, 4, 5, 6, 7];

export interface DayHours {
  weekday: Weekday;
  isOpen: boolean;
  /** "HH:MM", 24-hour; empty when closed. */
  opensAt: string;
  closesAt: string;
}

export interface Holiday {
  id: string;
  /** YYYY-MM-DD */
  on: string;
  name: string;
  /** The location, or null for a holiday of the whole company (DL-5868). */
  branchId: string | null;
  isYearly: boolean;
}

/** What the first entry form needs to warn about a closed day, per branch. */
export interface BranchCalendar {
  branchId: string;
  closedWeekdays: Weekday[];
  /** Holidays in the window the form offers. */
  holidays: Array<{ on: string; name: string }>;
}

export const BRANCH_HOURS_ERRORS = [
  "not_signed_in",
  "not_allowed",
  "value_invalid",
  "week_invalid",
  "time_invalid",
  "closes_before_opens",
  "no_open_day",
  "date_invalid",
  "date_out_of_range",
  "holiday_name_invalid",
  "holiday_exists",
  "holiday_not_found",
  "holiday_past",
  "failed",
] as const;
export type BranchHoursErrorKey = (typeof BRANCH_HOURS_ERRORS)[number];
const KNOWN = new Set<string>(BRANCH_HOURS_ERRORS);

export type BranchHoursResult<T> =
  { ok: true; data: T } | { ok: false; errors: BranchHoursErrorKey[] };

/** The database's refusal (its hint carries the rule key) as language keys. */
export function branchHoursErrorKeys(
  e: { hint?: string | null; code?: string | null } | null,
): BranchHoursErrorKey[] {
  // One shared parser for every module (standard 6.1 §1.9, DL-3643); same answers as before.
  return errorCodesFrom<BranchHoursErrorKey>(e, KNOWN, {
    "42501": "not_allowed",
    "22023": "value_invalid",
  });
}

const TIME = /^([01][0-9]|2[0-3]):[0-5][0-9]$/;
export const isTime = (v: unknown): v is string => typeof v === "string" && TIME.test(v);
export const isIsoDate = (v: unknown): v is string =>
  typeof v === "string" &&
  /^\d{4}-\d{2}-\d{2}$/.test(v) &&
  !Number.isNaN(Date.parse(`${v}T00:00:00Z`)) &&
  new Date(`${v}T00:00:00Z`).toISOString().slice(0, 10) === v;

/** Problems with a week as typed, in the database's words (empty when it is fine). */
export function weekProblems(days: DayHours[]): BranchHoursErrorKey[] {
  const out = new Set<BranchHoursErrorKey>();
  const seen = new Set<number>();
  if (days.length !== 7) out.add("week_invalid");
  for (const d of days) {
    if (!WEEKDAYS.includes(d.weekday) || seen.has(d.weekday)) out.add("week_invalid");
    seen.add(d.weekday);
    if (!d.isOpen) continue;
    if (!isTime(d.opensAt) || !isTime(d.closesAt)) out.add("time_invalid");
    else if (d.opensAt >= d.closesAt) out.add("closes_before_opens");
  }
  if (!days.some((d) => d.isOpen)) out.add("no_open_day");
  return [...out];
}

/** ISO weekday of a YYYY-MM-DD date (calendar date, no time zone involved). */
export function weekdayOf(isoDate: string): Weekday {
  const js = new Date(`${isoDate}T12:00:00Z`).getUTCDay(); // 0 Sunday
  return (js === 0 ? 7 : js) as Weekday;
}

/**
 * Why the branch is closed on a day, or null when it is open (or we know nothing about the branch).
 * A holiday wins over a closed weekday, because its name says more.
 */
export function closedReason(
  calendar: BranchCalendar | undefined,
  isoDate: string,
): { kind: "holiday"; name: string } | { kind: "weekday" } | null {
  if (!calendar || !isIsoDate(isoDate)) return null;
  const holiday = calendar.holidays.find((h) => h.on === isoDate);
  if (holiday) return { kind: "holiday", name: holiday.name };
  if (calendar.closedWeekdays.includes(weekdayOf(isoDate))) return { kind: "weekday" };
  return null;
}

/** The database rows of a week, as the screen shows them (missing days show closed). */
export function weekFromRows(
  rows: Array<{
    weekday: number;
    is_open: boolean;
    opens_at: string | null;
    closes_at: string | null;
  }>,
): DayHours[] {
  return WEEKDAYS.map((w) => {
    const r = rows.find((x) => x.weekday === w);
    return {
      weekday: w,
      isOpen: Boolean(r?.is_open),
      opensAt: r?.opens_at ? r.opens_at.slice(0, 5) : "",
      closesAt: r?.closes_at ? r.closes_at.slice(0, 5) : "",
    };
  });
}

/** "Today" in a time zone as YYYY-MM-DD, and the day `addDays` later. */
export function companyDay(timeZone: string, addDays = 0, now: Date = new Date()): string {
  const today = dayIn(timeZone, now);
  if (!addDays) return today;
  const d = new Date(`${today}T12:00:00Z`);
  d.setUTCDate(d.getUTCDate() + addDays);
  return d.toISOString().slice(0, 10);
}

/** Holidays may be added up to two years ahead (DL-503; the database allows today + 731 days). */
export const HOLIDAY_DAYS_AHEAD = 731;
