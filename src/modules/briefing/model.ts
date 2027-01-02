import { isDay, reportHref } from "@/modules/reports/address";
import { shiftDay } from "@/modules/today/model";

// The morning briefing: what public.morning_briefing answers, and the list each number opens. The
// numbers come from the same figures as those lists, so a number and its list always agree.

export interface OpenDays {
  branch_id: string;
  branch_name: string;
  can_close: boolean;
  /** Oldest first. */
  days: string[];
}

export interface Holder {
  kind: "staff" | "driver";
  name: string | null;
  amount: number;
}

/** One location. A line the person may not open is left out by the database. */
export interface BriefingBranch {
  id: string;
  name: string;
  completed?: number;
  late?: number;
  cancelled?: number;
  planned?: number;
  billed?: number;
  received?: number;
  held?: number;
  driver_held?: number;
  holders?: Holder[];
  complaints?: number;
  /** Recurring orders that end within 7 days; missing on an earlier day or with the module off. */
  plans_ending?: number;
}

export interface Briefing {
  /** The morning it is for; its figures are those of the day before. */
  day: string;
  today: string;
  is_on: boolean;
  at: string;
  not_closed: OpenDays[];
  branches: BriefingBranch[];
  follow_ups?: number;
}

/** A briefing can be opened for the last 31 days, as in the database. */
export const DAYS_BACK = 31;

export const dayFromQuery = (v: string | string[] | undefined): string | null =>
  isDay(v) ? v : null;

export const briefingHref = (day?: string) => (day ? `/briefing?day=${day}` : "/briefing");

/** The way to a day that nobody closed: the close itself, or its figures for who may only look. */
export const openDayHref = (o: OpenDays, day: string) =>
  o.can_close
    ? `/money/close?branch=${o.branch_id}&day=${day}`
    : reportHref("day_end", { branch_id: o.branch_id, from: day, to: day });

export interface Line {
  key:
    | "completed"
    | "late"
    | "cancelled"
    | "billed"
    | "received"
    | "held"
    | "driver_held"
    | "complaints"
    | "planned"
    | "plans_ending";
  value: number;
  isMoney: boolean;
  href: string;
}
export interface LineGroup {
  key: "before" | "now" | "day";
  lines: Line[];
}

/** A location's lines, in the order they are read: the day before, how things stand now, the day. */
export function groupsOf(b: BriefingBranch, day: string): LineGroup[] {
  const before = shiftDay(day, -1);
  const past = { branch_id: b.id, from: before, to: before };
  const line = (key: Line["key"], isMoney: boolean, href: string): Line[] => {
    const value = b[key];
    return value === undefined ? [] : [{ key, value: Number(value), isMoney, href }];
  };
  const groups: LineGroup[] = [
    {
      key: "before",
      lines: [
        ...line("completed", false, reportHref("jobs_completed", past)),
        ...line("late", false, reportHref("jobs_late", past)),
        ...line("cancelled", false, reportHref("jobs_cancelled", past)),
        ...line("billed", true, reportHref("day_end", past)),
        ...line("received", true, reportHref("day_end", past)),
      ],
    },
    {
      key: "now",
      lines: [
        ...line("held", true, reportHref("cash_handover", past)),
        ...line("driver_held", true, reportHref("driver_cash", past)),
        ...line("complaints", false, `/complaints?branch=${b.id}`),
      ],
    },
    {
      key: "day",
      lines: [
        ...line("planned", false, reportHref("jobs_planned", { ...past, from: day, to: day })),
        // Named only when there is one to talk about.
        ...(b.plans_ending
          ? line("plans_ending", false, `/recurring?status=ending&branch=${b.id}`)
          : []),
      ],
    },
  ];
  return groups.filter((g) => g.lines.length > 0);
}

/** No order finished, late or cancelled the day before; money may still have moved. */
export const isQuiet = (b: BriefingBranch): boolean =>
  b.completed !== undefined && [b.completed, b.late, b.cancelled].every((n) => !Number(n ?? 0));

/** The Complaints list shows at most this many; above it the number says so. */
export const COMPLAINTS_SHOWN = 200;

/** The order counts of several locations together; null where the person sees none. */
export function totalsOf(branches: BriefingBranch[]) {
  const seen = branches.filter((b) => b.completed !== undefined);
  if (!seen.length) return null;
  const sum = (k: "completed" | "late" | "cancelled" | "planned") =>
    seen.reduce((n, b) => n + Number(b[k] ?? 0), 0);
  return {
    completed: sum("completed"),
    late: sum("late"),
    cancelled: sum("cancelled"),
    planned: sum("planned"),
  };
}

export const BRIEFING_ERRORS = [
  "not_signed_in",
  "not_allowed",
  "value_invalid",
  "briefing_time_invalid",
  "failed",
] as const;
export type BriefingError = (typeof BRIEFING_ERRORS)[number];
export type SaveAnswer =
  { ok: true; data: { isOn: boolean; at: string } } | { ok: false; error: BriefingError };

/** From 4:00 AM to 11:59 AM: a briefing is for the morning. */
export const isMorning = (time: string) => time >= "04:00" && time <= "11:59";
