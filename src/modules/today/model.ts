import type { BoardJob } from "@/modules/jobs/model";

// The Today board's shared shapes and small pure helpers (Phase 1 section 12). No framework and no
// database here, so the screens and the unit tests use the same rules.

/** The stage counts the board shows, in the order of the front-desk queue (Phase 1 section 7.1). */
export const STAGE_COUNT_KEYS = [
  "new",
  "verification",
  "ready",
  "dispatched",
  "in_progress",
  "on_hold",
  "deferred",
] as const;
/** Counts shown after the stages: the day's outcome and what still needs a mobile number. */
export const DAY_COUNT_KEYS = ["number_pending", "completed_today", "cancelled_today"] as const;

/** Counts that ask for someone to look, shown apart from the stage strip (DL-3011). */
export const ATTENTION_KEYS = ["number_pending", "on_hold", "deferred"] as const;

export type StageCountKey = (typeof STAGE_COUNT_KEYS)[number];
export type DayCountKey = (typeof DAY_COUNT_KEYS)[number];
export type CountKey = StageCountKey | DayCountKey | "pending_leads";
export type Counts = Record<CountKey, number>;

export interface TodayBranch {
  id: string;
  name: string;
}

export interface WorkspaceCount {
  workspace_id: string;
  name: string;
  count: number;
}

export interface OutNowJob {
  id: string;
  job_number: string;
  branch_id: string;
  branch_name: string;
  workspace_id: string;
  workspace_name: string;
  stage_name: string;
  customer_name: string | null;
  is_number_pending: boolean;
  person_name: string | null;
  entered_at: string;
  stage_changed_at: string;
  started_at: string | null;
  point: { latitude: number; longitude: number; recorded_at: string } | null;
}

export interface CashStaff {
  staff_id: string;
  name: string;
  branch_name: string;
  cash_in_hand: number;
  overdue: number;
}

export interface TodayBoard {
  server_time: string;
  today: string;
  time_zone: string;
  currency: string;
  branches: TodayBranch[];
  can: {
    stages: boolean;
    pending: boolean;
    out_now: boolean;
    sales: boolean;
    cash: boolean;
    verification: boolean;
    ratings: boolean;
  };
  stages: {
    branches: Array<{ branch_id: string; branch_name: string; counts: Counts }>;
    totals: Counts;
  } | null;
  pending: {
    count: number;
    oldest_at: string | null;
    newest_at: string | null;
    workspaces: Array<WorkspaceCount & { oldest_at: string }>;
  } | null;
  out_now: OutNowJob[] | null;
  sales: {
    total: number;
    jobs: number;
    workspaces: Array<{ workspace_id: string; name: string; total: number; jobs: number }>;
  } | null;
  cash: {
    total: number;
    overdue: number;
    staff_count: number;
    staff: CashStaff[];
    drivers_pending: number;
  } | null;
  verification: { count: number; workspaces: WorkspaceCount[] } | null;
  ratings: { count: number; average: number | null; low: number } | null;
}

export interface SheetJob {
  id: string;
  job_number: string;
  customer_name: string | null;
  is_number_pending: boolean;
  address: string | null;
  workspace_name: string;
  staff: string | null;
  stage_name: string;
  stage_tag: string;
  requested_on: string;
  requested_window: string | null;
  is_deferred: boolean;
  /** The day the job was due: its requested day, or its call-back day when deferred. */
  due_on: string;
  is_carried_over: boolean;
}

export interface DailySheet {
  branch: { id: string; name: string; trade_name: string };
  day: string;
  today: string;
  time_zone: string;
  generated_at: string;
  jobs: SheetJob[];
  /** True when the day had more than 2,000 jobs and the oldest 2,000 are shown. */
  truncated: boolean;
}

/** Every job open in a stage now (pending leads, completed and cancelled not counted). */
export function openTotal(counts: Counts): number {
  return STAGE_COUNT_KEYS.reduce((n, k) => n + (counts[k] ?? 0), 0);
}

/** The stages that hold at least one job, in queue order, for a compact one-line summary. */
export function busyStages(counts: Counts): Array<{ key: StageCountKey; count: number }> {
  return STAGE_COUNT_KEYS.filter((k) => (counts[k] ?? 0) > 0).map((k) => ({
    key: k,
    count: counts[k],
  }));
}

/** A phone point older than this shows as "last seen" (same rule as the field module, DL-081). */
export const LAST_SEEN_AFTER_MS = 10 * 60_000;

export function isLastSeen(recordedAt: string, nowMs: number): boolean {
  return nowMs - new Date(recordedAt).getTime() > LAST_SEEN_AFTER_MS;
}

/** True when any tile at all may show for this person. */
export function hasAnyTile(board: TodayBoard): boolean {
  const c = board.can;
  return c.stages || c.pending || c.out_now || c.sales || c.cash || c.verification || c.ratings;
}

/**
 * How many leads to announce after a refresh: a newer lead than the newest one seen means at least
 * one new lead, even when another was confirmed in the same refresh and the total did not grow.
 */
export function newLeadsSince(
  before: { count: number; newestAt: string | null },
  after: { count: number; newestAt: string | null },
): number {
  const newer =
    after.newestAt !== null &&
    (before.newestAt === null || Date.parse(after.newestAt) > Date.parse(before.newestAt));
  if (!newer) return 0;
  return Math.max(1, after.count - before.count);
}

/** Where a workspace tile links: the workspace home of that workspace. */
export function workspaceHref(workspaceId: string, branchId: string | null): string {
  const q = new URLSearchParams({ w: workspaceId });
  if (branchId) q.set("b", branchId);
  return `/jobs?${q.toString()}`;
}

/** Where the daily job sheet of a branch and day lives. */
export function sheetHref(branchId: string, day: string | null): string {
  const q = new URLSearchParams({ b: branchId });
  if (day) q.set("d", day);
  return `/today/sheet?${q.toString()}`;
}

/** "2026-11-23" for a valid calendar date, otherwise null. */
export function parseDay(value: unknown): string | null {
  if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return null;
  const d = new Date(`${value}T00:00:00Z`);
  return Number.isNaN(d.getTime()) || d.toISOString().slice(0, 10) !== value ? null : value;
}

/** A day before or after another one ("2026-11-23", -1 → "2026-11-22"). */
export function shiftDay(day: string, by: number): string {
  const d = new Date(`${day}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + by);
  return d.toISOString().slice(0, 10);
}

/** The file name the browser suggests when the sheet is saved as a PDF. */
export function sheetFileName(branchName: string, day: string): string {
  const safe = branchName
    .normalize("NFKD")
    .replace(/[^\p{L}\p{N}]+/gu, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 60);
  return `job-sheet-${safe || "branch"}-${day}`;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export function isUuid(v: unknown): v is string {
  return typeof v === "string" && UUID.test(v);
}

/** Map bounds that hold every point (null when there is none). */
export function boundsOf(
  points: Array<{ latitude: number; longitude: number }>,
): [[number, number], [number, number]] | null {
  if (!points.length) return null;
  const lats = points.map((p) => p.latitude);
  const lngs = points.map((p) => p.longitude);
  return [
    [Math.min(...lats), Math.min(...lngs)],
    [Math.max(...lats), Math.max(...lngs)],
  ];
}

// ------------------------------------------------------------------ home panels (DL-2140)

/**
 * One open order as the home panels need it: the workspace board's row (Phase 1 section 7) with
 * the workspace and stage names beside it. Read from each workspace board as the signed-in person.
 */
export interface HomeJob {
  id: string;
  job_number: string;
  workspace_id: string;
  workspace_name: string;
  stage_name: string;
  customer_name: string | null;
  is_number_pending: boolean;
  is_pending_lead: boolean;
  entered_at: string;
  delay_started_at: string | null;
  delay_limit_minutes: number | null;
}

export interface HomeWorkspace {
  id: string;
  name: string;
  /** Open orders (pending leads not counted). */
  open: number;
  delayed: number;
}

/** A waiting pending lead as the workspace board sends it, with its workspace. */
export interface HomeLead {
  job: BoardJob;
  workspace_id: string;
  workspace_name: string;
}

export interface HomeAnnouncement {
  id: string;
  title: string;
  showFrom: string;
  isRead: boolean;
}

/**
 * What the home page adds to the Today board (Ibrahim chose the full prototype layout, 4 Dec 2026).
 * Each part is null when the person may not see it; nothing here is a new permission.
 */
export interface HomePanels {
  /** Open orders across the workspaces the person may open (jobs.view_queue), else null. */
  workspaces: HomeWorkspace[] | null;
  /** Every waiting pending lead in those workspaces, oldest first. Null with workspaces. */
  leads: HomeLead[] | null;
  /** The company's daily auto-cancel time for pending leads ("03:00:00"), when leads show. */
  autoCancelAt: string | null;
  /** The company's dialling code, for the lead rows' call button. */
  countryCode: string;
  /** Delayed open orders, the longest past its limit first. Null with workspaces. */
  delayed: HomeJob[] | null;
  /** Orders entered per day, the last eight days ending today (oldest first). */
  orders: Array<{ day: string; count: number }> | null;
  /** The latest announcements addressed to the person (at most three). */
  announcements: HomeAnnouncement[] | null;
}

export const NO_PANELS: HomePanels = {
  workspaces: null,
  leads: null,
  autoCancelAt: null,
  countryCode: "+91",
  delayed: null,
  orders: null,
  announcements: null,
};

/** The instant a calendar day starts in a time zone ("2026-11-23", "Asia/Kolkata" → 18:30Z). */
export function zonedDayStart(day: string, timeZone: string): Date {
  const [y, m, d] = day.split("-").map(Number) as [number, number, number];
  const guess = Date.UTC(y, m - 1, d);
  const offsetAt = (ms: number) => {
    const parts = new Intl.DateTimeFormat("en-US", {
      timeZone,
      hourCycle: "h23",
      year: "numeric",
      month: "2-digit",
      day: "2-digit",
      hour: "2-digit",
      minute: "2-digit",
      second: "2-digit",
    }).formatToParts(new Date(ms));
    const get = (type: string) => Number(parts.find((p) => p.type === type)?.value ?? 0);
    const local = Date.UTC(
      get("year"),
      get("month") - 1,
      get("day"),
      get("hour"),
      get("minute"),
      get("second"),
    );
    return local - ms;
  };
  // Twice, so a day whose offset differs from the day before still lands on its first minute. (In
  // the rare zones that skip midnight itself, the day starts an hour early; none is common.)
  const first = guess - offsetAt(guess);
  return new Date(guess - offsetAt(first));
}

/** How far past its time limit an order is, in milliseconds (negative while inside it). */
export function overdueMs(job: HomeJob, nowMs: number): number {
  if (!job.delay_started_at || !job.delay_limit_minutes) return Number.NEGATIVE_INFINITY;
  return nowMs - Date.parse(job.delay_started_at) - job.delay_limit_minutes * 60_000;
}

/** Same rule as the workspace board (jobs model isDelayed): its clock has run past its limit. */
export function isHomeJobDelayed(job: HomeJob, nowMs: number): boolean {
  return !job.is_pending_lead && overdueMs(job, nowMs) >= 0;
}

/** The share of open orders inside their time limit, in percent to one decimal; null with none open. */
export function onTimePercent(workspaces: HomeWorkspace[]): number | null {
  const open = workspaces.reduce((n, w) => n + w.open, 0);
  if (open === 0) return null;
  const late = workspaces.reduce((n, w) => n + w.delayed, 0);
  return Math.round(((open - late) / open) * 1000) / 10;
}

export interface FieldPerson {
  name: string;
  jobs: number;
  /** The order this person most recently moved: its stage and workspace. */
  latest: OutNowJob;
  /** True when no phone point came in the last ten minutes for any of their orders. */
  isLastSeen: boolean;
}

/** Who is out now, one row per person, the busiest first (from the board's out-now list). */
export function fieldPeople(jobs: OutNowJob[], nowMs: number): FieldPerson[] {
  const byName = new Map<string, OutNowJob[]>();
  for (const j of jobs) {
    if (!j.person_name) continue;
    byName.set(j.person_name, [...(byName.get(j.person_name) ?? []), j]);
  }
  return [...byName.entries()]
    .map(([name, list]) => {
      const latest = list.reduce((a, b) =>
        Date.parse(b.stage_changed_at) > Date.parse(a.stage_changed_at) ? b : a,
      );
      const live = list.some((j) => j.point && !isLastSeen(j.point.recorded_at, nowMs));
      return { name, jobs: list.length, latest, isLastSeen: !live };
    })
    .sort((a, b) => b.jobs - a.jobs || a.name.localeCompare(b.name));
}

/** Two letters for a round name badge ("Anu Mathew" → "AM"). */
export function initials(name: string): string {
  const words = name.trim().split(/\s+/).filter(Boolean);
  const letters = words.length > 1 ? [words[0]![0], words[words.length - 1]![0]] : [name.trim()[0]];
  return letters.filter(Boolean).join("").toUpperCase();
}

/** The line of a small trend chart, in a 120 × 30 box (the prototype's sparkline). */
export function sparkPath(values: number[], width = 120, height = 30): string {
  if (values.length < 2) return "";
  const max = Math.max(...values);
  const min = Math.min(...values);
  const step = width / (values.length - 1);
  return values
    .map((v, i) => {
      const y = height - 3 - ((v - min) / (max - min || 1)) * (height - 8);
      return `${i ? "L" : "M"}${(i * step).toFixed(1)} ${y.toFixed(1)}`;
    })
    .join(" ");
}
