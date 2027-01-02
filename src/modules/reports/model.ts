import { t, textOr } from "@/core/i18n";
import { formatPhone } from "@/core/phone";
import type { Formats } from "@/core/regional/bound";
import type { ReportFilters } from "./address";
import { cellText, isNumeric, type Cell, type ValueType } from "./files/document";

// The Reports page's shapes and small rules (docs/reports.md). No framework and no database here, so
// the screens, the files and the tests read a report the same way. What a person may see is decided
// in the database; nothing here widens it.

export * from "./address";

/** The groups of the Reports page, in the order they show. */
export const REPORT_GROUPS = ["orders", "money", "customers", "leads", "staff", "loyalty"] as const;

export interface ReportEntry {
  key: string;
  group: string;
}
export interface ReportList {
  can_export: boolean;
  reports: ReportEntry[];
}
export interface ReportColumn {
  key: string;
  type: string;
  choice?: string;
}
/** A list is people: a name for each, and an empty text for a colleague who may not be seen. */
export type Raw = string | number | boolean | string[] | null;

export interface ReportPage {
  kind: "table";
  columns: ReportColumn[];
  rows: Raw[][];
  totals: Record<string, Raw>;
  count: number;
  page: number;
  size: number;
  from: string;
  to: string;
  today: string;
  branch_id: string | null;
  type_label: string | null;
  workspace_ids: string[] | null;
  stage_ids: string[] | null;
  mode_ids: string[] | null;
  staff_id: string | null;
  as_of: string;
  name?: string;
  base?: string;
  is_mine?: boolean;
}
export interface ReportSection {
  key: string;
  columns: ReportColumn[];
  rows: Raw[][];
  totals: Record<string, Raw> | null;
  count: number;
}
export interface CustomerReport {
  kind: "sections";
  customer_name: string | null;
  sections: ReportSection[];
  as_of: string;
}
export interface Named {
  id: string;
  name: string;
}
export interface ReportOptions {
  key: string;
  kind: "table" | "sections" | "payload";
  group: string;
  date_kind: "range" | "day" | "now";
  can_export: boolean;
  can_compare: boolean;
  views: string[] | null;
  branches: (Named & { type_label: string })[];
  workspaces: Named[] | null;
  staff: Named[] | null;
  stages: (Named & { workspace: string })[] | null;
  modes: Named[] | null;
}
export interface OwnReport {
  id: string;
  name: string;
  base: string;
  is_mine: boolean;
  made_by?: string;
  columns?: string[];
  filters?: ReportFilters;
  shared_role_ids?: string[];
}
export interface OwnOptions {
  bases: { base: string; columns: ReportColumn[] }[];
  roles: Named[];
}

// ---------------------------------------------------------------- words

/** The company's own word for a customer, as the language file asks for it. */
export type Words = Record<"Customer" | "customer" | "Customers" | "customers", string>;
export function customerWords(singular?: string | null, plural?: string | null): Words {
  const one = singular?.trim() || "Customer";
  const many = plural?.trim() || "Customers";
  const lower = (s: string) => (/^[A-Z][a-z]/.test(s) ? s[0]!.toLowerCase() + s.slice(1) : s);
  return { Customer: one, customer: lower(one), Customers: many, customers: lower(many) };
}

export const reportTitle = (key: string, w: Words) => t(`reports.list.${key}.title`, w);
export const reportAbout = (key: string, w: Words) => t(`reports.list.${key}.about`, w);

export function columnLabel(c: Pick<ReportColumn, "key">, w: Words): string {
  const hour = /^h(\d+)$/.exec(c.key);
  return hour
    ? t("reports.hour", { hour: hour[1]!.padStart(2, "0") })
    : t(`reports.columns.${c.key}`, w);
}

const VALUE_TYPE: Readonly<Record<string, ValueType>> = {
  int: "int",
  heat: "heat",
  decimal: "decimal",
  money: "money",
  percent: "percent",
  date: "date",
  datetime: "datetime",
  month: "month",
  duration: "duration",
};
/** How a column is written. Names, orders, phones and chosen words are text. */
export const valueType = (type: string): ValueType => VALUE_TYPE[type] ?? "text";
export const isNumberColumn = (c: ReportColumn): boolean => isNumeric(valueType(c.type));

/** Values that must stay in one piece: dates, amounts, phone numbers, order numbers. */
export const isWholeColumn = (c: ReportColumn): boolean =>
  isNumberColumn(c) || /^(date|datetime|phone|order)$/.test(c.type);

export function choiceText(choice: string, value: string, w: Words): string {
  // A company's own cancel reason arrives as its name.
  if (!/^[a-z0-9_]+$/.test(value)) return value;
  return textOr(`reports.choices.${choice}.${value}`, value, w);
}

/** A value as the files take it: chosen words in words, phones as people write them, numbers as numbers. */
export function toCell(v: Raw | undefined, c: ReportColumn, w: Words): Cell {
  if (v === null || v === undefined) return null;
  if (Array.isArray(v))
    return v.length ? v.map((name) => name || t("reports.hiddenPerson")).join(", ") : null;
  if (c.type === "person" && v === "") return t("reports.hiddenPerson");
  if (typeof v === "boolean") return v ? "1" : "0";
  if (v === "") return null;
  if (c.type === "choice" && c.choice) return choiceText(c.choice, String(v), w);
  if (c.type === "choices" && c.choice)
    return String(v)
      .split(",")
      .map((x) => choiceText(c.choice!, x, w))
      .join(", ");
  // A number the company hides arrives as its last four digits.
  if (c.type === "phone") return /^\+\d/.test(String(v)) ? formatPhone(String(v)) : String(v);
  return v;
}

/** A value as a person reads it on the screen. */
export function showValue(v: Raw | undefined, c: ReportColumn, f: Formats, w: Words): string {
  return cellText(toCell(v, c, w), valueType(c.type), f, {
    hour: t("reports.units.hour"),
    minute: t("reports.units.minute"),
  });
}

/** The total row in the order of the columns, or null when nothing in it adds up. */
export function totalCells(
  columns: ReportColumn[],
  totals: Record<string, Raw> | null | undefined,
): Raw[] | null {
  if (!totals || !columns.some((c) => totals[c.key] !== undefined && totals[c.key] !== null))
    return null;
  return columns.map((c) => totals[c.key] ?? null);
}

// ---------------------------------------------------------------- files

export const FILE_FORMATS = ["pdf", "xlsx", "csv"] as const;
export type FileFormat = (typeof FILE_FORMATS)[number];
export const isFileFormat = (v: unknown): v is FileFormat =>
  (FILE_FORMATS as readonly unknown[]).includes(v);

export interface ReportFile {
  id: string;
  key: string;
  format: FileFormat;
  asked_at: string;
  status: "queued" | "preparing" | "ready" | "failed" | "expired";
  error: string | null;
  rows: number | null;
  expires_at: string | null;
  from: string | null;
  to: string | null;
  /** An own report's name. */
  name: string | null;
}

export const fileTitle = (key: string, name: string | null | undefined, w: Words): string =>
  key === "own_report" ? (name ?? t("reports.own.title")) : reportTitle(key, w);

/** "All time" is sent as the days from here on. */
export const ALL_TIME_FROM = "2000-01-01";

/** The days of a file in words: one day, two days with "to", or all time. */
export const periodText = (
  from: string | null | undefined,
  to: string | null | undefined,
  day: (d: string) => string,
): string =>
  !from || !to
    ? ""
    : from === ALL_TIME_FROM
      ? t("reports.file.allTime", { to: day(to) })
      : from === to
        ? t("reports.file.onDay", { day: day(from) })
        : t("reports.file.between", { from: day(from), to: day(to) });

/** "collections-2026-12-01-to-2026-12-24.pdf". Letters of every script stay; the rest becomes "-". */
export function fileName(
  title: string,
  from: string | null | undefined,
  to: string | null | undefined,
  format: string,
): string {
  const name =
    title
      .normalize("NFC")
      .toLowerCase()
      .replace(/[^\p{L}\p{M}\p{N}]+/gu, "-")
      .replace(/^-+|-+$/g, "")
      .slice(0, 60) || "report";
  const days =
    !from || !to
      ? ""
      : from === ALL_TIME_FROM
        ? `-up-to-${to}`
        : from === to
          ? `-${from}`
          : `-${from}-to-${to}`;
  return `${name}${days}.${format}`;
}

// ---------------------------------------------------------------- answers and refusals

export const ERROR_KEYS = [
  "not_signed_in",
  "not_allowed",
  "value_invalid",
  "name_invalid",
  "name_taken",
  "not_found",
  "too_many",
  "not_ready",
  "link_ended",
  "signed_out",
  "too_large",
  "rows_missing",
  "failed",
] as const;
export type ReportsError = (typeof ERROR_KEYS)[number];
export type Answer<T> = { ok: true; data: T } | { ok: false; error: ReportsError };

export function errorFrom(e: { hint?: string | null; code?: string | null } | null): ReportsError {
  const known = ERROR_KEYS.find((k) => k === e?.hint);
  return known ?? (e?.code === "42501" ? "not_allowed" : "failed");
}
/** The words for a refusal, or for why a file failed. */
export const errorText = (e: string | null | undefined): string =>
  t(
    `reports.errors.${e === "no_connection" || (ERROR_KEYS as readonly string[]).includes(e ?? "") ? e : "failed"}`,
  );

/** The location choices: every location of a type together only for people who may compare them. */
export function placeChoices(
  o: Pick<ReportOptions, "branches" | "can_compare">,
): { value: string; label: string }[] {
  const types = [...new Set(o.branches.map((b) => b.type_label))];
  const together = o.can_compare
    ? types.map((type) => ({
        value: `type:${type}`,
        label:
          types.length > 1
            ? t("reports.filters.allOfType", { type })
            : t("reports.filters.allOfOne"),
      }))
    : [];
  return [...together, ...o.branches.map((b) => ({ value: b.id, label: b.name }))];
}
