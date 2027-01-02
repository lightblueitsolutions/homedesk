// The activity log screens (standard 10.2, 10.3): filters read from the address bar, the area
// (module) list, and the download file. Framework-free so it can be tested without a browser.
import { t, textOr } from "@/core/i18n";
import { ACTION_PREFIX_RE, DATE_RE, splitAction } from "./admin-model";
import { changedFields } from "./activity-changes";

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const RECORD_TYPE_RE = /^[a-z_]{1,40}$/;

/** The first part of every action HomeDesk logs (module.record.verb). */
export const LOG_MODULES = [
  "access",
  "company",
  "customers",
  "earnings",
  "field",
  "insights",
  "jobs",
  "leads",
  "locate",
  "loyalty",
  "messaging",
  "money",
  "platform",
  "settings",
  "setup",
  "subscription",
] as const;

export const MODULE_RE = /^[a-z_]{1,40}$/;

/** Rows in one download, at most (pages of 200). */
export const EXPORT_MAX_ROWS = 10000;

export interface ActivityFilters {
  staffId: string | null;
  recordType: string | null;
  recordId: string | null;
  action: string | null;
  from: string | null;
  to: string | null;
  branchId: string | null;
  module: string | null;
  aboutStaffId: string | null;
  before: string | null;
  beforeId: string | null;
}

type Params = Record<string, string | string[] | undefined>;
const one = (v: string | string[] | undefined): string | undefined => (Array.isArray(v) ? v[0] : v);

/** Reads the filters from the address bar; anything malformed is ignored. */
export function parseActivityFilters(sp: Params): ActivityFilters {
  const get = (k: string) => one(sp[k]);
  const uuid = (k: string) => {
    const v = get(k);
    return v && UUID_RE.test(v) ? v : null;
  };
  const before = get("before");
  const type = get("type");
  const action = get("action");
  const area = get("module");
  const from = get("from");
  const to = get("to");
  return {
    staffId: uuid("who"),
    recordType: type && RECORD_TYPE_RE.test(type) ? type : null,
    recordId: uuid("record"),
    action: action && ACTION_PREFIX_RE.test(action) ? action : null,
    from: from && DATE_RE.test(from) ? from : null,
    to: to && DATE_RE.test(to) ? to : null,
    branchId: uuid("branch"),
    module: area && MODULE_RE.test(area) ? area : null,
    aboutStaffId: uuid("about"),
    before: before && !Number.isNaN(Date.parse(before)) ? before : null,
    beforeId: uuid("beforeId"),
  };
}

/** The address-bar form of the filters (no paging), for links and the download. */
export function filterParams(f: ActivityFilters): URLSearchParams {
  return new URLSearchParams(
    Object.entries({
      who: f.staffId,
      type: f.recordType,
      record: f.recordId,
      action: f.action,
      from: f.from,
      to: f.to,
      branch: f.branchId,
      module: f.module,
      about: f.aboutStaffId,
    }).filter((e): e is [string, string] => Boolean(e[1])),
  );
}

/** A language label, or the key itself made readable when no label exists. */
export function labelOr(prefix: string, key: string): string {
  return textOr(`${prefix}.${key}`, key.replace(/_/g, " "));
}

export interface ExportRow {
  created_at: string;
  created_by: string | null;
  actor_kind: string;
  action: string;
  record_type: string;
  record_id: string | null;
  branch_id: string | null;
  old_values: Record<string, unknown> | null;
  new_values: Record<string, unknown> | null;
  ip_address: string | null;
  actor_display_name: string | null;
  user_agent: string | null;
  via?: string | null;
  ai_app?: string | null;
}

/** "AI assistant (Claude)" for a row written through an AI app (standard 6.1 §22.7), else "". */
export function viaAiText(r: { via?: string | null; ai_app?: string | null }): string {
  if (r.via !== "ai_connector") return "";
  return r.ai_app ? t("audit.download.viaAiApp", { app: r.ai_app }) : t("audit.download.viaAi");
}

/**
 * One spreadsheet cell. Text that starts with = + - or @ could run as a formula in a spreadsheet,
 * so it gets an apostrophe in front (as the report downloads do, DL-1496).
 */
export function csvCell(v: string | number | null | undefined): string {
  if (v === null || v === undefined) return "";
  let s = String(v);
  if (typeof v === "string" && /^[=+\-@\t\r]/.test(s)) s = `'${s}`;
  return /[",\n\r]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
}

export const csvLine = (cells: (string | number | null | undefined)[]): string =>
  cells.map(csvCell).join(",");

export function exportHeader(): string {
  const c = (k: string) => t(`audit.download.columns.${k}`);
  return csvLine([
    c("time"),
    c("person"),
    c("kind"),
    c("area"),
    c("record"),
    c("action"),
    c("recordId"),
    c("location"),
    c("changes"),
    c("address"),
    c("device"),
    c("via"),
  ]);
}

/** One download line: who (name then, or today's name), what, where, and the changed fields. */
export function exportLine(
  r: ExportRow,
  ctx: {
    when: (iso: string) => string;
    nameOf: (id: string) => string | undefined;
    branchOf: (id: string) => string | undefined;
  },
): string {
  const a = splitAction(r.action);
  const who =
    r.actor_kind === "staff"
      ? (r.actor_display_name ?? (r.created_by ? ctx.nameOf(r.created_by) : undefined) ?? "")
      : (r.actor_display_name ?? t(`access.admin.activity.actors.${r.actor_kind}`));
  const changes = changedFields(r.old_values, r.new_values)
    .map((c) => `${c.field}: ${c.from !== null ? `${c.from} -> ${c.to}` : c.to}`)
    .join("; ");
  return csvLine([
    ctx.when(r.created_at),
    who,
    t(`access.admin.activity.actors.${r.actor_kind}`),
    labelOr("audit.modules", a.module),
    labelOr("access.admin.activity.records", r.record_type),
    labelOr("access.admin.activity.verbs", a.verb),
    r.record_id,
    r.branch_id ? (ctx.branchOf(r.branch_id) ?? "") : "",
    changes,
    r.ip_address,
    r.user_agent,
    viaAiText(r),
  ]);
}
