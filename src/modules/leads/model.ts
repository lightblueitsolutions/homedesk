// Leads & Follow-ups (Phase 2 section 4, Module 10). Types, choices and checks shared by the
// screens, the server actions and the tests. The database checks every rule again.
import { isoToZoned } from "@/core/regional/days";

export const LEAD_SOURCES = ["import", "campaign", "walk_in_enquiry", "referral", "other"] as const;
export type LeadSource = (typeof LEAD_SOURCES)[number];

export const LEAD_STATUSES = [
  "new",
  "follow_up",
  "converted",
  "closed_not_interested",
  "closed_invalid",
  "closed_existing_customer",
  "closed_unreachable",
] as const;
export type LeadStatus = (typeof LEAD_STATUSES)[number];

/** Outcomes a call can be saved with (section 4.3). "Convert now" opens First entry instead. */
export const CALL_OUTCOMES = [
  "interested_later",
  "no_answer",
  "not_reachable",
  "not_interested",
  "wrong_number",
  "already_customer",
] as const;
export type CallOutcome = (typeof CALL_OUTCOMES)[number];
export type AnyOutcome = CallOutcome | "interested_convert";

/** Filters of the list screens. */
export const STATUS_FILTERS = ["open", "converted", "closed", "any"] as const;
export type StatusFilter = (typeof STATUS_FILTERS)[number];
export const DUE_FILTERS = ["any", "today", "overdue"] as const;
export type DueFilter = (typeof DUE_FILTERS)[number];

/** Follow-up items called with the lead outcomes (DL-606). Others open their own screens. */
export const CALLABLE_ITEM_KINDS = [
  "win_back",
  "declined_recurring_callback",
  "reminder_plan_call",
  "next_step_call",
] as const;

/** After this many unanswered calls a lead closes as unreachable (assumption 02-3). */
export const MAX_UNANSWERED = 5;
export const MAX_IMPORT_ROWS = 5000;
export const MAX_ASSIGN = 500;

export interface CustomerNote {
  customer_id: string;
  last_job_at: string | null;
}

export interface Lead {
  id: string;
  /** Null once the person's details were removed (DL-6046); such a lead is always closed. */
  mobile: string | null;
  name: string | null;
  area_text: string | null;
  pin_code: string | null;
  workspace_id: string | null;
  workspace_name: string | null;
  source: LeadSource;
  campaign_name: string | null;
  status: LeadStatus;
  unanswered_attempts: number;
  next_call_at: string | null;
  notes: string | null;
  closed_reason: string | null;
  owner_staff_id: string;
  owner_name: string | null;
  branch_id: string;
  branch_name: string | null;
  converted_job_id: string | null;
  converted_at: string | null;
  customer: CustomerNote | null;
  created_at: string;
}

export interface LeadCall {
  id: string;
  outcome: AnyOutcome;
  next_call_at: string | null;
  reason: string | null;
  note: string | null;
  converted_job_id: string | null;
  created_at: string;
  by_name: string | null;
}

export interface LeadDetail extends Lead {
  can_work: boolean;
  can_manage: boolean;
  converted_job_number: string | null;
  calls: LeadCall[];
}

export interface LeadList {
  rows: Lead[];
  total: number;
  limit?: number;
  offset?: number;
  not_allowed?: boolean;
}

export interface FollowUpRow {
  kind: "lead" | "deferred_entry" | string;
  id: string;
  due_at: string;
  name: string | null;
  mobile: string | null;
  branch_id: string;
  workspace_name: string | null;
  owner_name?: string | null;
  attempts?: number;
  job_number?: string;
  reason?: string | null;
  note?: string | null;
  can_call?: boolean;
  href: string | null;
  is_overdue: boolean;
}

export interface FollowUpList {
  rows: FollowUpRow[];
  today?: string;
}

/** What a win-back call is about (docs/win-back-and-scorecards.md, section 2). */
export interface WinBackFacts {
  last_order: string | null;
  /** Null when the reader may not open that order. */
  last_order_id: string | null;
  last_on: string;
  days: number;
  orders: number;
  /** Null when the reader may not see money at that location. */
  spent: number | null;
  caller_id: string | null;
  caller: string | null;
  can_assign: boolean;
}

/** Why nobody needs to call, or may call, any more. */
export const WIN_BACK_GONE = [
  "no_contact",
  "customer_gone",
  "new_order",
  "has_plan",
  "replaced",
  // Closed for a reason at a location this reader may not see: the page gives no reason (DL-6358).
  "closed",
] as const;
export type WinBackGone = (typeof WIN_BACK_GONE)[number];

export interface FollowUpItem {
  id: string;
  kind: string;
  status: "open" | "done" | "cancelled";
  due_at: string;
  note: string | null;
  outcome: string | null;
  branch_id: string;
  customer_id: string;
  workspace_id: string | null;
  workspace_name: string | null;
  name: string | null;
  mobile: string | null;
  can_call: boolean;
  calls: LeadCall[];
  /** Only for a customer the win-back list made. */
  win_back?: WinBackFacts | null;
  gone?: WinBackGone | null;
}

export interface Option {
  id: string;
  name: string;
}

export interface ImportOutcome {
  batch_id: string;
  created: number;
  merged: number;
  skipped: Array<{ row: number; mobile: string }>;
  skipped_at_same_time: number;
  invalid: Array<{ row: number; mobile: string | null; problem: string }>;
}

export const LEADS_ERRORS = [
  "not_signed_in",
  "not_allowed",
  "value_invalid",
  "failed",
  "branch_invalid",
  "owner_invalid",
  "source_invalid",
  "mobile_invalid",
  "workspace_invalid",
  "pin_invalid",
  "text_too_long",
  "lead_exists",
  "lead_not_found",
  "lead_closed",
  "rows_required",
  "too_many_rows",
  "outcome_invalid",
  "next_call_required",
  "next_call_invalid",
  "reason_required",
  "job_invalid",
  "job_linked",
  "item_not_found",
  "item_closed",
  "item_kind_invalid",
  "link_failed",
  "no_contact",
  "lapse_days_invalid",
] as const;
export type LeadsErrorKey = (typeof LEADS_ERRORS)[number];
const KNOWN = new Set<string>(LEADS_ERRORS);

export type LeadsResult<T = undefined> =
  { ok: true; data: T } | { ok: false; errors: LeadsErrorKey[] };

/** The database's refusal as language keys (its HINT), or a general one. */
export function errorKeysFrom(
  e: { hint?: string | null; code?: string | null } | null,
): LeadsErrorKey[] {
  if (!e) return ["failed"];
  const parts = (e.hint ?? "")
    .split(",")
    .map((p) => p.trim())
    .filter((p) => KNOWN.has(p)) as LeadsErrorKey[];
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

export const isOpen = (s: LeadStatus): boolean => s === "new" || s === "follow_up";

/** What the outcome asks for on the call screen (section 4.3). */
export function outcomeNeeds(outcome: CallOutcome): { nextCall: boolean; reason: boolean } {
  return {
    nextCall: outcome === "interested_later",
    reason: outcome === "not_interested",
  };
}

/** Whether a call outcome counts as unanswered (adds one attempt). */
export const isUnanswered = (o: AnyOutcome): boolean => o === "no_answer" || o === "not_reachable";

/** "Tomorrow at this time", as a `datetime-local` value, for the next call field. */
export function tomorrowLocal(now: Date, timeZone: string): string {
  return isoToZoned(new Date(now.getTime() + 24 * 3600 * 1000).toISOString(), timeZone);
}

// ---------------------------------------------------------------- the win-back list

export const WIN_BACK_STATES = ["open", "new", "again", "done"] as const;
export type WinBackState = (typeof WIN_BACK_STATES)[number];
export const WIN_BACK_PAGE = 50;
export const LAPSE_DAYS_RANGE = [7, 730] as const;

/** The answers of a call to somebody who ordered before. "Ordered" opens First entry. */
export const WIN_BACK_OUTCOMES = CALL_OUTCOMES.filter((o) => o !== "already_customer");

export interface WinBackRow extends WinBackFacts {
  id: string;
  name: string | null;
  mobile: string | null;
  branch_id: string;
  branch_name: string;
  workspace_id: string | null;
  workspace_name: string | null;
  calls: number;
  last_outcome: string | null;
  call_at: string | null;
  done_at: string | null;
}

export interface WinBackList {
  rows: WinBackRow[];
  total: number;
  /** The read failed: an empty list would say that there is nobody to call. */
  failed?: boolean;
}

export interface WinBackSettings {
  lapseDays: number;
  perWorkspace: boolean;
}

export interface WinBackFilters {
  state: WinBackState;
  branchId?: string;
  workspaceId?: string;
  mine: boolean;
  page: number;
}

/** The filters in the address; anything unknown is dropped. */
export function winBackFrom(q: Record<string, string | string[] | undefined>): WinBackFilters {
  return {
    state: WIN_BACK_STATES.find((s) => s === q.state) ?? "open",
    ...(isUuid(q.loc) ? { branchId: q.loc } : {}),
    ...(isUuid(q.ws) ? { workspaceId: q.ws } : {}),
    mine: q.mine === "1",
    page: typeof q.page === "string" && /^[1-9]\d{0,4}$/.test(q.page) ? Number(q.page) : 1,
  };
}

export function winBackHref(f: WinBackFilters): string {
  const q = new URLSearchParams();
  if (f.state !== "open") q.set("state", f.state);
  if (f.branchId) q.set("loc", f.branchId);
  if (f.workspaceId) q.set("ws", f.workspaceId);
  if (f.mine) q.set("mine", "1");
  if (f.page > 1) q.set("page", String(f.page));
  const text = q.toString();
  return text ? `/follow-ups/win-back?${text}` : "/follow-ups/win-back";
}

/** Where to go for a page after the last one: the last page there is. Null when the page is fine. */
export function winBackPastEnd(f: WinBackFilters, list: WinBackList): string | null {
  if (f.page === 1 || list.rows.length > 0 || list.failed) return null;
  const last = Math.max(1, Math.ceil(list.total / WIN_BACK_PAGE));
  return last < f.page ? winBackHref({ ...f, page: last }) : null;
}

export const winBackArgs = (f: WinBackFilters) => ({
  state: f.state,
  branch_id: f.branchId ?? null,
  workspace_id: f.workspaceId ?? null,
  mine: f.mine,
  offset: (f.page - 1) * WIN_BACK_PAGE,
});

export const isLapseDays = (n: unknown): n is number =>
  typeof n === "number" &&
  Number.isInteger(n) &&
  n >= LAPSE_DAYS_RANGE[0] &&
  n <= LAPSE_DAYS_RANGE[1];
