// What a report is asked for and the address that says so. Apart from the rest of the report's rules
// (model.ts), because other pages only need the link to a report (DL-5751).

/** Reports with a page of their own, from before the Reports page. */
export const OWN_PAGES: Readonly<Record<string, string>> = {
  points: "/reports/points",
  vouchers: "/reports/vouchers",
  campaigns: "/reports/campaigns",
};

/** What a page or a file is asked for. Only known names go to the database. */
export interface ReportFilters {
  from?: string;
  to?: string;
  period?: string;
  day?: string;
  branch_id?: string;
  type_label?: string;
  workspace_ids?: string[];
  stage_ids?: string[];
  mode_ids?: string[];
  staff_id?: string;
  customer_id?: string;
}
export const PERIODS = [
  "today",
  "last_7",
  "last_30",
  "this_month",
  "last_month",
  "this_year",
  "this_financial_year",
  "all",
] as const;

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const isUuid = (v: unknown): v is string => typeof v === "string" && UUID.test(v);
/** A calendar day written as YYYY-MM-DD that really exists. */
export function isDay(v: unknown): v is string {
  if (typeof v !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(v)) return false;
  const d = new Date(`${v}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === v;
}

/** "Everything", said in words in an address. */
export const ALL = "all";
const LISTS = [
  ["w", "workspace_ids"],
  ["s", "stage_ids"],
  ["m", "mode_ids"],
] as const;

type Query = Record<string, string | string[] | undefined>;
const one = (v: string | string[] | undefined) => (Array.isArray(v) ? v[0] : v);

/** The filters in a page's address. Anything that is not a real day or id is left out. */
export function filtersFromQuery(q: Query): ReportFilters {
  const f: ReportFilters = {};
  const period = one(q.period);
  if (period && (PERIODS as readonly string[]).includes(period)) f.period = period;
  else {
    if (isDay(one(q.from))) f.from = one(q.from);
    if (isDay(one(q.to))) f.to = one(q.to);
  }
  if (isDay(one(q.day))) f.day = one(q.day);
  const place: string = one(q.b) ?? "";
  if (place.startsWith("type:") && place.length <= 85) f.type_label = place.slice(5);
  else if (isUuid(place)) f.branch_id = place;
  for (const [name, key] of LISTS) {
    const v = one(q[name]);
    // "all" is said in words only where a report of one's own keeps a choice that "all" must beat.
    if (v === ALL) f[key] = [];
    else if (isUuid(v)) f[key] = [v];
  }
  if (one(q.p) === ALL) f.staff_id = "";
  else if (isUuid(one(q.p))) f.staff_id = one(q.p);
  if (isUuid(one(q.c))) f.customer_id = one(q.c);
  return f;
}
export const pageFromQuery = (q: Query): number => {
  const n = Number(one(q.page));
  return Number.isInteger(n) && n > 0 && n < 1_000_000 ? n : 1;
};

/** The same choices as an address. */
export function filtersToQuery(f: ReportFilters): URLSearchParams {
  const q = new URLSearchParams();
  if (f.period) q.set("period", f.period);
  if (f.from) q.set("from", f.from);
  if (f.to) q.set("to", f.to);
  if (f.day) q.set("day", f.day);
  if (f.branch_id) q.set("b", f.branch_id);
  else if (f.type_label) q.set("b", `type:${f.type_label}`);
  for (const [name, key] of LISTS) if (f[key]) q.set(name, f[key][0] ?? ALL);
  if (f.staff_id !== undefined) q.set("p", f.staff_id || ALL);
  if (f.customer_id) q.set("c", f.customer_id);
  return q;
}
export function hrefWith(path: string, f: ReportFilters, page = 1): string {
  const q = filtersToQuery(f);
  if (page > 1) q.set("page", String(page));
  const s = q.toString();
  return s ? `${path}?${s}` : path;
}
export const reportHref = (key: string, f: ReportFilters = {}): string =>
  hrefWith(OWN_PAGES[key] ?? `/reports/${key}`, f);

/** Only what a filter may hold, from anything a browser sends. Null when a part of it is wrong. */
export function cleanFilters(v: unknown): ReportFilters | null {
  if (v === null || v === undefined) return {};
  if (typeof v !== "object" || Array.isArray(v)) return null;
  const r = v as Record<string, unknown>;
  const f: ReportFilters = {};
  for (const k of ["from", "to", "day"] as const) {
    if (r[k] === undefined || r[k] === null || r[k] === "") continue;
    if (!isDay(r[k])) return null;
    f[k] = r[k];
  }
  if (r.period) {
    if (!(PERIODS as readonly unknown[]).includes(r.period)) return null;
    f.period = r.period as string;
  }
  for (const k of ["branch_id", "staff_id", "customer_id"] as const) {
    if (r[k] === undefined || r[k] === null) continue;
    if (r[k] === "" && k !== "staff_id") continue;
    if (r[k] !== "" && !isUuid(r[k])) return null;
    f[k] = r[k] as string;
  }
  if (r.type_label) {
    if (typeof r.type_label !== "string" || r.type_label.length > 80) return null;
    f.type_label = r.type_label;
  }
  for (const k of ["workspace_ids", "stage_ids", "mode_ids"] as const) {
    const list = r[k];
    if (list === undefined || list === null) continue;
    if (!Array.isArray(list) || list.length > 200 || !list.every(isUuid)) return null;
    f[k] = list;
  }
  return f;
}
