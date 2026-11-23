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
