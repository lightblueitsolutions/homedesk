import { t } from "@/core/i18n";

// Shapes and small pure helpers for the points, offer and campaign reports (Phase 3 step 8,
// DL-1490 to DL-1499). No framework and no database here, so the screens, the download and the
// unit tests use the same rules. Every figure arrives from a database read that already applied the
// person's permission and branches; nothing here widens it.

export const REPORT_KEYS = ["points", "vouchers", "campaigns"] as const;
export type ReportKey = (typeof REPORT_KEYS)[number];
export const isReportKey = (v: unknown): v is ReportKey =>
  typeof v === "string" && (REPORT_KEYS as readonly string[]).includes(v);

export interface ReportBranch {
  id: string;
  name: string;
  type_label: string;
}

/** What every report carries: the period, the company's clock and currency, the branches to pick. */
export interface ReportBase {
  from: string;
  to: string;
  today: string;
  time_zone: string;
  currency: string;
  branch_id: string | null;
  branches: ReportBranch[];
  can_export: boolean;
  /** Per-location lists only when the person may compare locations (review of PR 70, S1). */
  can_compare: boolean;
  server_time: string;
}

export interface PointsTotals {
  issued: number;
  earned: number;
  advance: number;
  referral: number;
  compensation: number;
  added_by_correction: number;
  redeemed: number;
  expired: number;
  reversed: number;
  taken_back: number;
  balance: number;
}
export interface PointsBranchRow {
  id: string;
  name: string;
  type_label: string;
  issued: number;
  redeemed: number;
  expired: number;
  reversed: number;
  taken_back: number;
  balance: number;
}
export interface PointsMonthRow {
  month: string;
  issued: number;
  redeemed: number;
  expired: number;
  reversed: number;
}
export interface ExpiringWindow {
  points: number;
  customers: number;
}
export interface PointsReport extends ReportBase {
  has_data: boolean;
  totals: PointsTotals;
  rows: PointsBranchRow[];
  months: PointsMonthRow[];
  expiring: { d30: ExpiringWindow; d60: ExpiringWindow; d90: ExpiringWindow };
}

export interface VoucherRow {
  id: string;
  name: string;
  kind: string;
  is_coupon: boolean;
  is_active: boolean;
  valid_from: string;
  valid_to: string;
  uses: number;
  released: number;
  net_uses: number;
  discount: number;
  customers: number;
  sales: number;
  budget_amount: number | null;
  discount_to_date: number;
  codes_made: number | null;
  codes_used: number | null;
}
export interface VoucherBranchRow {
  id: string;
  name: string;
  type_label: string;
  net_uses: number;
  discount: number;
  sales: number;
}
export interface VouchersReport extends ReportBase {
  has_data: boolean;
  totals: {
    uses: number;
    released: number;
    net_uses: number;
    discount: number;
    customers: number;
    jobs: number;
    sales: number;
  };
  rows: VoucherRow[];
  truncated: boolean;
  by_branch: VoucherBranchRow[];
}

export interface OfferResultRow {
  id: string;
  name: string;
  kind: string;
  net_uses: number;
  customers: number;
  sales: number;
  discount: number;
  discount_percent: number | null;
}
export interface LeadCampaignRow {
  name: string;
  leads: number;
  converted: number;
  open: number;
  closed: number;
  sales: number;
  conversion_percent: number | null;
}
export interface CampaignsReport extends ReportBase {
  offers: {
    has_data: boolean;
    rows: OfferResultRow[];
    totals: { net_uses: number; sales: number; discount: number };
  };
  lead_campaigns: {
    has_data: boolean;
    rows: LeadCampaignRow[];
    totals: { leads: number; converted: number; sales: number };
  };
  referrals: {
    has_data: boolean;
    total: number;
    waiting: number;
    rewarded: number;
    cancelled: number;
    from_customers: number;
    from_promoters: number;
    sales: number;
    reward_points: number;
  };
}

// ---------------------------------------------------------------------------------------------
// Reading what the database sent. A malformed answer is "no report", never a half-filled screen.
// ---------------------------------------------------------------------------------------------

const num = (v: unknown): number => {
  const n = typeof v === "number" ? v : typeof v === "string" ? Number(v) : 0;
  return Number.isFinite(n) ? n : 0;
};
const numOrNull = (v: unknown): number | null =>
  v === null || v === undefined ? null : Number.isFinite(Number(v)) ? Number(v) : null;
const str = (v: unknown): string => (typeof v === "string" ? v : "");
const rec = (v: unknown): Record<string, unknown> =>
  v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : {};
const list = (v: unknown): Record<string, unknown>[] => (Array.isArray(v) ? v.map(rec) : []);

function base(r: Record<string, unknown>): ReportBase | null {
  if (!str(r.from) || !str(r.to) || !str(r.today)) return null;
  return {
    from: str(r.from),
    to: str(r.to),
    today: str(r.today),
    time_zone: str(r.time_zone) || "Asia/Kolkata",
    currency: str(r.currency) || "INR",
    branch_id: typeof r.branch_id === "string" ? r.branch_id : null,
    branches: list(r.branches).map((b) => ({
      id: str(b.id),
      name: str(b.name),
      type_label: str(b.type_label),
    })),
    can_export: r.can_export === true,
    can_compare: r.can_compare === true,
    server_time: str(r.server_time),
  };
}

export function parsePoints(data: unknown): PointsReport | null {
  const r = rec(data);
  const b = base(r);
  if (!b) return null;
  const tot = rec(r.totals);
  const ex = rec(r.expiring);
  const win = (v: unknown): ExpiringWindow => ({
    points: num(rec(v).points),
    customers: num(rec(v).customers),
  });
  return {
    ...b,
    has_data: r.has_data === true,
    totals: {
      issued: num(tot.issued),
      earned: num(tot.earned),
      advance: num(tot.advance),
      referral: num(tot.referral),
      compensation: num(tot.compensation),
      added_by_correction: num(tot.added_by_correction),
      redeemed: num(tot.redeemed),
      expired: num(tot.expired),
      reversed: num(tot.reversed),
      taken_back: num(tot.taken_back),
      balance: num(tot.balance),
    },
    rows: list(r.rows).map((x) => ({
      id: str(x.id),
      name: str(x.name),
      type_label: str(x.type_label),
      issued: num(x.issued),
      redeemed: num(x.redeemed),
      expired: num(x.expired),
      reversed: num(x.reversed),
      taken_back: num(x.taken_back),
      balance: num(x.balance),
    })),
    months: list(r.months).map((x) => ({
      month: str(x.month),
      issued: num(x.issued),
      redeemed: num(x.redeemed),
      expired: num(x.expired),
      reversed: num(x.reversed),
    })),
    expiring: { d30: win(ex.d30), d60: win(ex.d60), d90: win(ex.d90) },
  };
}

export function parseVouchers(data: unknown): VouchersReport | null {
  const r = rec(data);
  const b = base(r);
  if (!b) return null;
  const tot = rec(r.totals);
  return {
    ...b,
    has_data: r.has_data === true,
    totals: {
      uses: num(tot.uses),
      released: num(tot.released),
      net_uses: num(tot.net_uses),
      discount: num(tot.discount),
      customers: num(tot.customers),
      jobs: num(tot.jobs),
      sales: num(tot.sales),
    },
    rows: list(r.rows).map((x) => ({
      id: str(x.id),
      name: str(x.name),
      kind: str(x.kind),
      is_coupon: x.is_coupon === true,
      is_active: x.is_active === true,
      valid_from: str(x.valid_from),
      valid_to: str(x.valid_to),
      uses: num(x.uses),
      released: num(x.released),
      net_uses: num(x.net_uses),
      discount: num(x.discount),
      customers: num(x.customers),
      sales: num(x.sales),
      budget_amount: numOrNull(x.budget_amount),
      discount_to_date: num(x.discount_to_date),
      codes_made: numOrNull(x.codes_made),
      codes_used: numOrNull(x.codes_used),
    })),
    truncated: r.truncated === true,
    by_branch: list(r.by_branch).map((x) => ({
      id: str(x.id),
      name: str(x.name),
      type_label: str(x.type_label),
      net_uses: num(x.net_uses),
      discount: num(x.discount),
      sales: num(x.sales),
    })),
  };
}

export function parseCampaigns(data: unknown): CampaignsReport | null {
  const r = rec(data);
  const b = base(r);
  if (!b) return null;
  const o = rec(r.offers);
  const l = rec(r.lead_campaigns);
  const f = rec(r.referrals);
  return {
    ...b,
    offers: {
      has_data: o.has_data === true,
      rows: list(o.rows).map((x) => ({
        id: str(x.id),
        name: str(x.name),
        kind: str(x.kind),
        net_uses: num(x.net_uses),
        customers: num(x.customers),
        sales: num(x.sales),
        discount: num(x.discount),
        discount_percent: numOrNull(x.discount_percent),
      })),
      totals: {
        net_uses: num(rec(o.totals).net_uses),
        sales: num(rec(o.totals).sales),
        discount: num(rec(o.totals).discount),
      },
    },
    lead_campaigns: {
      has_data: l.has_data === true,
      rows: list(l.rows).map((x) => ({
        name: str(x.name),
        leads: num(x.leads),
        converted: num(x.converted),
        open: num(x.open),
        closed: num(x.closed),
        sales: num(x.sales),
        conversion_percent: numOrNull(x.conversion_percent),
      })),
      totals: {
        leads: num(rec(l.totals).leads),
        converted: num(rec(l.totals).converted),
        sales: num(rec(l.totals).sales),
      },
    },
    referrals: {
      has_data: f.has_data === true,
      total: num(f.total),
      waiting: num(f.waiting),
      rewarded: num(f.rewarded),
      cancelled: num(f.cancelled),
      from_customers: num(f.from_customers),
      from_promoters: num(f.from_promoters),
      sales: num(f.sales),
      reward_points: num(f.reward_points),
    },
  };
}

// ---------------------------------------------------------------------------------------------
// The page's filters (taken from the address) and the report's links.
// ---------------------------------------------------------------------------------------------

export interface ReportFilters {
  from: string | null;
  to: string | null;
  branchId: string | null;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const isUuid = (v: unknown): v is string => typeof v === "string" && UUID.test(v);

/** A calendar day written as YYYY-MM-DD that really exists. */
export function isDay(v: unknown): v is string {
  if (typeof v !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(v)) return false;
  const d = new Date(`${v}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === v;
}

/** Anything that is not a real day or a real id is ignored, so the database picks its defaults. */
export function parseFilters(sp: { from?: unknown; to?: unknown; b?: unknown }): ReportFilters {
  return {
    from: isDay(sp.from) ? sp.from : null,
    to: isDay(sp.to) ? sp.to : null,
    branchId: isUuid(sp.b) ? sp.b : null,
  };
}

export function reportHref(path: string, f: ReportFilters): string {
  const q = new URLSearchParams();
  if (f.from) q.set("from", f.from);
  if (f.to) q.set("to", f.to);
  if (f.branchId) q.set("b", f.branchId);
  const s = q.toString();
  return s ? `${path}?${s}` : path;
}

export function downloadHref(key: ReportKey, f: ReportFilters): string {
  const q = new URLSearchParams({ report: key });
  if (f.from) q.set("from", f.from);
  if (f.to) q.set("to", f.to);
  if (f.branchId) q.set("b", f.branchId);
  return `/reports/download?${q.toString()}`;
}

export function shiftDay(day: string, by: number): string {
  const d = new Date(`${day}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + by);
  return d.toISOString().slice(0, 10);
}

/** The quick ranges, all ending today (the company's today). */
export function quickRanges(
  today: string,
): { key: string; labelKey: string; from: string; to: string }[] {
  const first = `${today.slice(0, 7)}-01`;
  return [
    {
      key: "last30",
      labelKey: "campaignReports.common.last30",
      from: shiftDay(today, -29),
      to: today,
    },
    { key: "thisMonth", labelKey: "campaignReports.common.thisMonth", from: first, to: today },
    {
      key: "last90",
      labelKey: "campaignReports.common.last90",
      from: shiftDay(today, -89),
      to: today,
    },
    {
      key: "lastYear",
      labelKey: "campaignReports.common.lastYear",
      from: shiftDay(today, -364),
      to: today,
    },
  ];
}

// ---------------------------------------------------------------------------------------------
// Formatting
// ---------------------------------------------------------------------------------------------

/** Points as a plain number; whole numbers drop the ".00". */
export function formatPoints(v: number): string {
  const n = Number.isFinite(v) ? v : 0;
  return new Intl.NumberFormat("en-IN", { maximumFractionDigits: 2 }).format(n);
}

export function formatCount(v: number): string {
  return new Intl.NumberFormat("en-IN", { maximumFractionDigits: 0 }).format(
    Number.isFinite(v) ? v : 0,
  );
}

/** "2026-11" as "Nov 2026". */
export function formatMonth(month: string): string {
  const d = new Date(`${month}-01T00:00:00Z`);
  if (Number.isNaN(d.getTime())) return month;
  return new Intl.DateTimeFormat("en-IN", {
    month: "short",
    year: "numeric",
    timeZone: "UTC",
  }).format(d);
}

/** "2026-11-24" as "24 Nov 2026". */
export function formatDayLabel(day: string): string {
  const d = new Date(`${day}T00:00:00Z`);
  if (Number.isNaN(d.getTime())) return day;
  return new Intl.DateTimeFormat("en-IN", {
    day: "numeric",
    month: "short",
    year: "numeric",
    timeZone: "UTC",
  }).format(d);
}

// ---------------------------------------------------------------------------------------------
// CSV download. Text a person typed (a campaign or offer name) can start with = + - or @, which a
// spreadsheet may run as a formula, so those cells are prefixed with an apostrophe (DL-1496).
// ---------------------------------------------------------------------------------------------

export function csvCell(v: string | number | boolean | null | undefined): string {
  if (v === null || v === undefined) return "";
  let s = typeof v === "number" ? String(v) : String(v);
  if (typeof v === "string" && /^[=+\-@\t\r]/.test(s)) s = `'${s}`;
  return /[",\n\r]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
}

export const csvRow = (cells: (string | number | boolean | null | undefined)[]): string =>
  cells.map(csvCell).join(",");

export function csvFileName(key: ReportKey, from: string, to: string): string {
  return `homedesk-${t(`campaignReports.csv.${key}`)}-${from}-to-${to}.csv`;
}

const kindLabel = (kind: string): string =>
  ["percent_off", "flat_off", "free_delivery"].includes(kind)
    ? t(`campaignReports.vouchers.kinds.${kind}`)
    : kind;

export function pointsCsv(r: PointsReport): string {
  const k = "campaignReports.points";
  const lines = [
    csvRow([t("campaignReports.points.title")]),
    csvRow([t("campaignReports.common.from"), r.from, t("campaignReports.common.to"), r.to]),
    "",
    csvRow([
      t(`${k}.byBranch.name`),
      t(`${k}.byBranch.issued`),
      t(`${k}.byBranch.redeemed`),
      t(`${k}.byBranch.expired`),
      t(`${k}.byBranch.reversed`),
      t(`${k}.byBranch.balance`),
    ]),
    ...r.rows.map((x) => csvRow([x.name, x.issued, x.redeemed, x.expired, x.reversed, x.balance])),
    csvRow([
      t("campaignReports.common.totalRow"),
      r.totals.issued,
      r.totals.redeemed,
      r.totals.expired,
      r.totals.reversed,
      r.totals.balance,
    ]),
    "",
    csvRow([
      t(`${k}.byMonth.month`),
      t(`${k}.byMonth.issued`),
      t(`${k}.byMonth.redeemed`),
      t(`${k}.byMonth.expired`),
      t(`${k}.byMonth.reversed`),
    ]),
    ...r.months.map((x) => csvRow([x.month, x.issued, x.redeemed, x.expired, x.reversed])),
    "",
    csvRow([
      t(`${k}.expiring.title`),
      t(`${k}.expiring.points`, { points: "" }).trim(),
      t(`${k}.expiring.customers`, { count: "" }).trim(),
    ]),
    csvRow([t(`${k}.expiring.d30`), r.expiring.d30.points, r.expiring.d30.customers]),
    csvRow([t(`${k}.expiring.d60`), r.expiring.d60.points, r.expiring.d60.customers]),
    csvRow([t(`${k}.expiring.d90`), r.expiring.d90.points, r.expiring.d90.customers]),
  ];
  return `${lines.join("\r\n")}\r\n`;
}

export function vouchersCsv(r: VouchersReport): string {
  const k = "campaignReports.vouchers.table";
  const lines = [
    csvRow([t("campaignReports.vouchers.title")]),
    csvRow([t("campaignReports.common.from"), r.from, t("campaignReports.common.to"), r.to]),
    "",
    csvRow([
      t(`${k}.name`),
      t(`${k}.kind`),
      t(`${k}.uses`),
      t(`${k}.released`),
      t(`${k}.netUses`),
      t(`${k}.discount`),
      t(`${k}.customers`),
      t(`${k}.sales`),
      t(`${k}.budget`),
      t(`${k}.toDate`),
      t(`${k}.codes`),
    ]),
    ...r.rows.map((x) =>
      csvRow([
        x.name,
        kindLabel(x.kind),
        x.uses,
        x.released,
        x.net_uses,
        x.discount,
        x.customers,
        x.sales,
        x.budget_amount,
        x.discount_to_date,
        x.codes_made === null ? "" : `${x.codes_used ?? 0}/${x.codes_made}`,
      ]),
    ),
    csvRow([
      t("campaignReports.common.totalRow"),
      "",
      r.totals.uses,
      r.totals.released,
      r.totals.net_uses,
      r.totals.discount,
      r.totals.customers,
      r.totals.sales,
    ]),
  ];
  return `${lines.join("\r\n")}\r\n`;
}

export function campaignsCsv(r: CampaignsReport): string {
  const o = "campaignReports.campaigns.offers";
  const l = "campaignReports.campaigns.leads";
  const f = "campaignReports.campaigns.referrals";
  const lines = [
    csvRow([t("campaignReports.campaigns.title")]),
    csvRow([t("campaignReports.common.from"), r.from, t("campaignReports.common.to"), r.to]),
    "",
    csvRow([t(`${o}.title`)]),
    csvRow([
      t(`${o}.name`),
      t(`${o}.kind`),
      t(`${o}.netUses`),
      t(`${o}.customers`),
      t(`${o}.sales`),
      t(`${o}.discount`),
      t(`${o}.discountPercent`),
    ]),
    ...r.offers.rows.map((x) =>
      csvRow([
        x.name,
        kindLabel(x.kind),
        x.net_uses,
        x.customers,
        x.sales,
        x.discount,
        x.discount_percent,
      ]),
    ),
    "",
    csvRow([t(`${l}.title`)]),
    csvRow([
      t(`${l}.name`),
      t(`${l}.leads`),
      t(`${l}.converted`),
      t(`${l}.open`),
      t(`${l}.closed`),
      t(`${l}.rate`),
      t(`${l}.sales`),
    ]),
    ...r.lead_campaigns.rows.map((x) =>
      csvRow([x.name, x.leads, x.converted, x.open, x.closed, x.conversion_percent, x.sales]),
    ),
    "",
    csvRow([t(`${f}.title`)]),
    csvRow([t(`${f}.total`), r.referrals.total]),
    csvRow([t(`${f}.waiting`), r.referrals.waiting]),
    csvRow([t(`${f}.rewarded`), r.referrals.rewarded]),
    csvRow([t(`${f}.cancelled`), r.referrals.cancelled]),
    csvRow([t(`${f}.fromCustomers`), r.referrals.from_customers]),
    csvRow([t(`${f}.fromPromoters`), r.referrals.from_promoters]),
    csvRow([t(`${f}.sales`), r.referrals.sales]),
    csvRow([t(`${f}.rewardPoints`), r.referrals.reward_points]),
  ];
  return `${lines.join("\r\n")}\r\n`;
}

export { kindLabel };

/** Rows of one type label together, in the order first seen: locations of different types are never added up. */
export function groupByType<R extends { type_label: string }>(
  rows: R[],
): { label: string; rows: R[] }[] {
  const out: { label: string; rows: R[] }[] = [];
  for (const r of rows) {
    const g = out.find((x) => x.label === r.type_label);
    if (g) g.rows.push(r);
    else out.push({ label: r.type_label, rows: [r] });
  }
  return out;
}
