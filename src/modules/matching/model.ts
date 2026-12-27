// What the matching screens and the server share. No database access here.
import type { RegionalSettings } from "@/core/regional/formats";
import type { ColumnMap } from "./lib/columns";
import type { PackedLines, SentLine } from "./lib/lines";

export const RESULT_KINDS = [
  "amount_differs",
  "billing_only",
  "homedesk_only",
  "duplicate",
  "unreadable",
  "matched",
] as const;
export type ResultKind = (typeof RESULT_KINDS)[number];

export interface Place {
  id: string;
  name: string;
  is_active: boolean;
  own_format: boolean;
  columns: ColumnMap | null;
  /** The location's own formats, only when it has them: its billing software writes the same way. */
  settings?: RegionalSettings | null;
}

export type Amount = string | number;
export interface Upload {
  id: string;
  branch_id: string;
  branch_name: string;
  file_name: string;
  compared_from: string;
  compared_to: string;
  row_count: number;
  matched_count: number;
  amount_differs_count: number;
  billing_only_count: number;
  homedesk_only_count: number;
  duplicate_count: number;
  unreadable_count: number;
  outside_count: number;
  withdrawn_count: number;
  matched_total: Amount;
  differs_billing_total: Amount;
  differs_homedesk_total: Amount;
  billing_only_total: Amount;
  homedesk_only_total: Amount;
  duplicate_total: Amount;
  created_at: string;
  made_by: string;
}
export interface History {
  total: number;
  items: Upload[];
}

export interface ResultRow {
  id: string;
  result: ResultKind;
  invoice_number: string | null;
  homedesk_number: string | null;
  file_row_number: number | null;
  file_lines: number[] | null;
  billing_amount: Amount | null;
  billing_on: string | null;
  homedesk_amount: Amount | null;
  orders: Array<{ id: string; number: string; amount: Amount; cancelled: boolean }>;
  problem: "number_missing" | "number_unreadable" | "amount_unreadable" | "date_unreadable" | null;
  hint: "other_date" | "other_location" | "leading_zeros" | null;
  hint_value: string | null;
}

export interface MatchInput {
  branchId: string;
  from: string;
  to: string;
  fileName: string;
  columns: ColumnMap;
  lines: PackedLines;
}

export const MATCHING_ERRORS = [
  "not_allowed",
  "dates_invalid",
  "period_too_long",
  "value_invalid",
  "file_empty",
  "too_many_rows",
  "not_signed_in",
  "request_key_invalid",
  "failed",
] as const;
export type MatchingError = (typeof MATCHING_ERRORS)[number];
export type MatchingResult<T> = { ok: true; data: T } | { ok: false; error: MatchingError };

export const HISTORY_PAGE = 20;
export const ROWS_PAGE = 100;

export const countOf = (u: Upload, kind: ResultKind): number => u[`${kind}_count`];
/** Everything a person has to look at: all but the bills that match. */
export const openCount = (u: Upload): number =>
  RESULT_KINDS.reduce((n, k) => n + (k === "matched" ? 0 : countOf(u, k)), 0);

/** The result to show: the one asked for, else the first one that holds anything. */
export function kindToShow(u: Upload, asked: string | undefined): ResultKind {
  const known = RESULT_KINDS.find((k) => k === asked);
  return known ?? RESULT_KINDS.find((k) => countOf(u, k) > 0) ?? "matched";
}

export const isDayText = (v: unknown): v is string =>
  typeof v === "string" && /^\d{4}-\d\d-\d\d$/.test(v);

/** A page number from the address: 1 when missing or not a number. */
export const pageOf = (v: string | undefined): number => {
  const n = Number(v);
  return Number.isInteger(n) && n >= 1 && n <= 100_000 ? n : 1;
};

/**
 * The dates to compare when a file has just been read: the file's own first and last day. A file that
 * begins and ends within three days of whole months is taken as whole months, so a day with bills only
 * in HomeDesk is not missed.
 * Without days in the file: this month until today.
 */
export function suggestPeriod(lines: SentLine[], today: string): { from: string; to: string } {
  let from = "";
  let to = "";
  for (const [, , , day] of lines) {
    if (!day) continue;
    if (!from || day < from) from = day;
    if (!to || day > to) to = day;
  }
  if (!from) return { from: `${today.slice(0, 8)}01`, to: today };
  const end = new Date(Date.UTC(Number(to.slice(0, 4)), Number(to.slice(5, 7)), 0))
    .toISOString()
    .slice(0, 10);
  const last = end > today && to <= today ? today : end;
  const wholeMonths =
    Number(from.slice(8)) <= 3 && Number(last.slice(8)) - Number(to.slice(8)) <= 3;
  const long = Date.parse(to) - Date.parse(from) >= 24 * 86_400_000;
  return wholeMonths && long ? { from: `${from.slice(0, 8)}01`, to: last } : { from, to };
}

export const outsideCount = (lines: SentLine[], from: string, to: string): number =>
  lines.filter(([, , , d]) => d && (d < from || d > to)).length;

/** The total of the amounts that could be read, exact to the last decimal. */
export function readTotal(lines: SentLine[]): string {
  let cents = 0n;
  for (const [, , a] of lines) if (a) cents += BigInt(a.replace(".", ""));
  const abs = cents < 0n ? -cents : cents;
  return `${cents < 0n ? "-" : ""}${abs / 100n}.${String(abs % 100n).padStart(2, "0")}`;
}
