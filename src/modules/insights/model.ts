// The dashboard's shared shapes and small pure helpers (DL-350 to DL-359). No framework and no
// database here, so the screens and the unit tests use the same rules.

type Amount = number | string;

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

/** The further figures of one type of location (DL-5832). A part the person may not see is missing. */
export interface DashboardMoreGroup {
  type_label: string;
  sales: { today: Amount; week: Amount; month: Amount };
  stages: { workspace: string; stage: string | null; tag: string | null; orders: number }[];
  late: number;
  cancelled: { reason: string; orders: number }[];
  cash?: { held: Amount; overdue: Amount; drivers: Amount };
  leads?: { entered: number; converted: number; became: number; rate: Amount | null };
  ratings?: { count: number; average: Amount | null; low: number };
  /** Recurring orders now (P2-061 to P2-065); missing with the module or the orders switched off. */
  recurring?: { active: number; paused: number; waiting: number; ending: number };
}
export interface DashboardMore {
  groups: DashboardMoreGroup[];
  /** Owed on Pay Later to the whole company; missing for a person who may not see balances. */
  pay_later: { owed: Amount; customers: number; oldest: string | null } | null;
}

/** What the dashboard is asked for: days, one location (or none), one workspace (or none). */
export interface DashboardQuery {
  from: string | null;
  to: string | null;
  branchId: string | null;
  workspaceId: string | null;
}

export interface Dashboard {
  server_time: string;
  /** The first day shown; the same as `day` for one day. */
  from: string;
  /** The last day shown. */
  day: string;
  /** The days it is compared with: as many days, just before. */
  previous_from: string;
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
  workspaces: { id: string; name: string }[];
  /** The workspace the figures are limited to; null for all. */
  workspace_id: string | null;
  more: DashboardMore | null;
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

/** The dashboard's address: ?d= for one day, ?from= and ?to= for more, nothing for today. */
export function dashboardHref(q: DashboardQuery, today?: string): string {
  const p = new URLSearchParams();
  if (q.branchId) p.set("b", q.branchId);
  if (q.workspaceId) p.set("w", q.workspaceId);
  if (q.from && q.to && q.from !== q.to) {
    p.set("from", q.from);
    p.set("to", q.to);
  } else if (q.to && q.to !== today) p.set("d", q.to);
  const s = p.toString();
  return s ? `/dashboard?${s}` : "/dashboard";
}

/** What an address asks for. Anything that is not a real day or id is left out. */
export function dashboardQuery(p: Record<string, unknown>): DashboardQuery {
  const day = isDay(p.d) ? p.d : null;
  const range = !day && isDay(p.from) && isDay(p.to) && p.from <= p.to;
  return {
    from: range ? (p.from as string) : day,
    to: range ? (p.to as string) : day,
    branchId: isUuid(p.b) ? p.b : null,
    workspaceId: isUuid(p.w) ? p.w : null,
  };
}

/**
 * What to ask for, in order, until something may be shown: what the address says; the same days at
 * the person's own location, when the one asked for has no dashboard for them; today.
 */
export function dashboardTries(q: DashboardQuery): DashboardQuery[] {
  const none = { from: null, to: null, branchId: null, workspaceId: null };
  return [
    q,
    ...(q.from && (q.branchId || q.workspaceId) ? [{ ...none, from: q.from, to: q.to }] : []),
    ...(q.from || q.branchId || q.workspaceId ? [none] : []),
  ];
}

/** The number of days from the first to the last, both counted. */
export const daysIn = (from: string, to: string): number =>
  Math.round((Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) / 86_400_000) + 1;

export const DASHBOARD_PERIODS = ["today", "yesterday", "last7", "thisMonth", "lastMonth"] as const;
export type DashboardPeriod = (typeof DASHBOARD_PERIODS)[number];

/** The first and last day of a named period. */
export function periodDays(p: DashboardPeriod, today: string): { from: string; to: string } {
  const first = `${today.slice(0, 8)}01`;
  switch (p) {
    case "today":
      return { from: today, to: today };
    case "yesterday":
      return { from: shiftDay(today, -1), to: shiftDay(today, -1) };
    case "last7":
      return { from: shiftDay(today, -6), to: today };
    case "thisMonth":
      return { from: first, to: today };
    case "lastMonth": {
      const last = shiftDay(first, -1);
      return { from: `${last.slice(0, 8)}01`, to: last };
    }
  }
}

/** Which named period the shown days are, or null for chosen days. */
export const periodOf = (from: string, to: string, today: string): DashboardPeriod | null =>
  DASHBOARD_PERIODS.find((p) => {
    const d = periodDays(p, today);
    return d.from === from && d.to === to;
  }) ?? null;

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
