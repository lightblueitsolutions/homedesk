// The dashboard's shared shapes and small pure helpers (DL-350 to DL-359). No framework and no
// database here, so the screens and the unit tests use the same rules.

export interface DashboardFigures {
  orders: number;
  completed: number;
  cancelled: number;
  sales: number | string;
  prev_orders: number;
  prev_sales: number | string;
}

export interface DashboardBranchRow extends DashboardFigures {
  id: string;
  name: string;
}

export interface DashboardWorkspaceRow extends DashboardFigures {
  id: string;
  name: string;
}

/** Branches of one type label. Branches of different types are never added up together. */
export interface DashboardGroup {
  type_label: string;
  totals: DashboardFigures;
  branches: DashboardBranchRow[];
  workspaces: DashboardWorkspaceRow[];
}

export type ServiceStatus = "open" | "completed" | "cancelled";

export interface DashboardService {
  id: string;
  job_number: string;
  workspace_name: string;
  stage_name: string | null;
  stage_tag: string | null;
  status: ServiceStatus;
  requested_window: string | null;
  sales: number | string | null;
}

export interface DashboardBranch {
  id: string;
  name: string;
  type_label: string;
}

export interface Dashboard {
  server_time: string;
  day: string;
  previous_day: string;
  today: string;
  time_zone: string;
  currency: string;
  can_compare: boolean;
  /** The branch shown; null means all locations. */
  branch_id: string | null;
  branches: DashboardBranch[];
  groups: DashboardGroup[];
  services?: DashboardService[];
  services_truncated?: boolean;
}

export interface AccessRole {
  id: string;
  name: string;
  base_key: string | null;
  is_built_in: boolean;
  is_driver: boolean;
  view_dashboard: boolean;
  compare_branches: boolean;
  all_branches: boolean;
  is_view_only: boolean;
  staff_count: number;
}

export interface DashboardAccess {
  roles: AccessRole[];
}

/** The keys a custom role's toggles switch on the access screen (the database accepts only these). */
export const ROLE_KEYS = [
  "insights.view_dashboard",
  "insights.compare_branches",
  "access.all_branches",
] as const;
export type RoleKey = (typeof ROLE_KEYS)[number];

export const VIEW_DASHBOARD = "insights.view_dashboard";

export type ActionResult<T> = { ok: true; data: T } | { ok: false; errors: InsightsErrorKey[] };

export const ERROR_KEYS = [
  "not_allowed",
  "not_found",
  "built_in_role",
  "name_invalid",
  "name_taken",
  "value_invalid",
  "not_signed_in",
  "failed",
] as const;
export type InsightsErrorKey = (typeof ERROR_KEYS)[number];
const KNOWN = new Set<string>(ERROR_KEYS);

/** The database's refusal (its HINT) as language keys. */
export function errorKeysFrom(
  e: { hint?: string | null; code?: string | null } | null,
): InsightsErrorKey[] {
  if (!e) return ["failed"];
  const parts = (e.hint ?? "")
    .split(",")
    .map((p) => p.trim())
    .filter((p) => KNOWN.has(p)) as InsightsErrorKey[];
  if (parts.length) return parts;
  if (e.code === "42501") return ["not_allowed"];
  return ["failed"];
}

export function isUuid(v: unknown): v is string {
  return (
    typeof v === "string" &&
    /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v)
  );
}

/** A calendar day written as YYYY-MM-DD that really exists. */
export function isDay(v: unknown): v is string {
  if (typeof v !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(v)) return false;
  const d = new Date(`${v}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === v;
}

/** The day before or after, as YYYY-MM-DD. */
export function shiftDay(day: string, by: number): string {
  const d = new Date(`${day}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + by);
  return d.toISOString().slice(0, 10);
}

export const num = (v: number | string | null | undefined): number => {
  const n = typeof v === "string" ? Number(v) : (v ?? 0);
  return Number.isFinite(n) ? n : 0;
};

export type Trend = "up" | "down" | "flat";

/**
 * How a figure moved against the day before: the direction, and the change in percent (null when
 * the day before was zero, so no percent can be given).
 */
export function compare(
  now: number | string,
  before: number | string,
): { direction: Trend; percent: number | null; difference: number } {
  const a = num(now);
  const b = num(before);
  const difference = Math.round((a - b) * 100) / 100;
  const direction: Trend = difference > 0 ? "up" : difference < 0 ? "down" : "flat";
  const percent = b === 0 ? null : Math.round(((a - b) / Math.abs(b)) * 1000) / 10;
  return { direction, percent, difference };
}

/** The dashboard's address for a day and a branch (null branch: all locations, or the default). */
export function dashboardHref(day: string | null, branchId: string | null, today?: string): string {
  const q = new URLSearchParams();
  if (branchId) q.set("b", branchId);
  if (day && day !== today) q.set("d", day);
  const s = q.toString();
  return s ? `/dashboard?${s}` : "/dashboard";
}

/** Totals of every group together (only used for a single group, or counts that are not money). */
export function sumFigures(rows: DashboardFigures[]): DashboardFigures {
  return rows.reduce<DashboardFigures>(
    (acc, r) => ({
      orders: acc.orders + num(r.orders),
      completed: acc.completed + num(r.completed),
      cancelled: acc.cancelled + num(r.cancelled),
      sales: num(acc.sales) + num(r.sales),
      prev_orders: acc.prev_orders + num(r.prev_orders),
      prev_sales: num(acc.prev_sales) + num(r.prev_sales),
    }),
    { orders: 0, completed: 0, cancelled: 0, sales: 0, prev_orders: 0, prev_sales: 0 },
  );
}

/** Which day the person is looking at, in words: today, yesterday, or none. */
export function dayKind(day: string, today: string): "today" | "yesterday" | "other" {
  if (day === today) return "today";
  if (day === shiftDay(today, -1)) return "yesterday";
  return "other";
}
