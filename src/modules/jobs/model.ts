// The jobs module's shared shapes and small pure helpers. No framework and no database here, so
// the screens, the server actions and the unit tests all use the same rules.
import { displayPhone, telHref as coreTelHref } from "@/core/phone";
import { errorCodesFrom } from "@/core/errors/codes";
import { t } from "@/core/i18n";
import type { AddressLabel } from "@/modules/customers/types";

export type StageTag =
  | "new"
  | "verification"
  | "ready"
  | "dispatched"
  | "in_progress"
  | "on_hold"
  | "completed"
  | "cancelled";

export interface BoardStage {
  id: string;
  name: string;
  tag: StageTag;
  colour: string | null;
}

export interface BoardJob {
  id: string;
  job_number: string;
  branch_id: string;
  stage_id: string | null;
  is_pending_lead: boolean;
  is_number_pending: boolean;
  is_deferred: boolean;
  call_back_on: string | null;
  trip_id: string | null;
  cancel_requested: boolean;
  needs_text: string;
  requested_on: string;
  requested_window: string | null;
  order_source: string;
  entered_at: string;
  stage_changed_at: string;
  /** The person the job is for: someone under the number, else the number holder. */
  customer_name: string | null;
  /** The number holder's name when the job is for someone else on the number. */
  holder_name: string | null;
  /** Digits without the country code, for the dial button. */
  customer_mobile: string | null;
  location_kind: LocationKind;
  has_location_link: boolean;
  assigned_name: string | null;
  /** Urgent (Phase 3 section 8.2): first in its column, in red. */
  is_urgent?: boolean;
  /** The person it is assigned to, for "My orders only". Null when nobody is. */
  assigned_staff_id?: string | null;
  /** When the delay clock started and its limit in minutes (delay alert settings); null = none. */
  delay_started_at?: string | null;
  delay_limit_minutes?: number | null;
}

/** An order the search at the top found (public.find_orders, DL-5916). */
export interface FoundOrder {
  id: string;
  job_number: string;
  /** The bill numbers that matched; null when the order's own number did. */
  bill_numbers: string | null;
  customer_name: string | null;
  workspace_name: string;
  branch_name: string;
  stage_name: string | null;
  is_pending_lead: boolean;
  is_cancelled: boolean;
  is_completed: boolean;
  needs_text: string | null;
  requested_on: string | null;
}
export interface FoundOrders {
  rows: FoundOrder[];
  has_more: boolean;
}

/** How the delivery location came at first entry (DL-321). Fixed once the first entry is done. */
export const LOCATION_KINDS = ["map_link", "location_link", "whatsapp", "typed", "none"] as const;
export type LocationKind = (typeof LOCATION_KINDS)[number];

/** One of the company's cancel reasons (DL-322). */
export interface CancelCategory {
  id: string;
  name: string;
  is_text_required: boolean;
  is_active: boolean;
  sort_order: number;
}

/** A person under a customer's number (DL-320). */
export interface Person {
  id: string;
  name: string;
  relation: string | null;
}

export interface Board {
  server_time: string;
  stages: BoardStage[];
  jobs: BoardJob[];
  completed_today: number;
  /** The signed-in person, for "My orders only". */
  me_staff_id?: string | null;
  /** The workspace's Delivered column is on (the Owner can switch it off). */
  is_delivered_column_on?: boolean;
  /** The Delivered column's stage(s) and today's delivered orders; empty when it is off. */
  delivered?: BoardStage[];
  delivered_jobs?: BoardJob[];
}

export interface WorkspaceOption {
  id: string;
  name: string;
  type: "service" | "product_delivery";
  isPendingLeadsOn: boolean;
  /** How new orders are paid by default: advance (true) or on delivery (false, DL-850). */
  isAdvanceDefault?: boolean;
  branchIds: string[];
  /** The company's own details a new entry may fill (DL-5918). */
  fields?: Pick<SheetField, "id" | "label" | "type" | "options">[];
  /** The locations where this workspace works by time slot. */
  slotBranchIds?: string[];
}

export interface BranchOption {
  id: string;
  name: string;
}

export interface QuickButton {
  id: string;
  workspaceId: string;
  label: string;
  colour: string;
  icon: string;
  branchIds: string[];
}

export interface SheetStage {
  id: string;
  name: string;
  tag: StageTag;
  colour: string | null;
  sort_order: number;
  is_hidden: boolean;
}

export interface SheetHistory {
  event: string;
  from_stage_id: string | null;
  to_stage_id: string | null;
  reason: string | null;
  reason_text: string | null;
  at: string;
  by: string | null;
}

export interface SheetField {
  id: string;
  label: string;
  type: "text" | "long_text" | "number" | "money" | "date" | "dropdown" | "toggle" | "photo";
  options: string[] | null;
  required_before_stage_id: string | null;
  value: string | number | boolean | null;
}

export interface SheetFile {
  id: string;
  purpose: string;
  file_name: string | null;
  storage_path: string;
  at: string;
}

export interface Sheet {
  job: {
    id: string;
    job_number: string;
    branch_id: string;
    workspace_id: string;
    customer_id: string;
    stage_id: string | null;
    is_pending_lead: boolean;
    is_number_pending: boolean;
    is_deferred: boolean;
    defer_reason: string | null;
    defer_reason_text?: string | null;
    defer_offer?: string | null;
    call_back_on: string | null;
    trip_id: string | null;
    order_source: string;
    requested_on: string;
    requested_window: string | null;
    needs_text: string;
    created_at: string;
    stage_changed_at: string;
    cancel_requested_at: string | null;
    cancel_reason: string | null;
    cancel_reason_text: string | null;
    cancelled_at: string | null;
    completed_at: string | null;
    verification_decision: "approved" | "rejected" | null;
    person_id: string | null;
    location_kind: LocationKind;
    location_link: string | null;
    /** Set also when this person may not see the address itself. */
    address_id?: string | null;
    driver_staff_id: string | null;
    external_driver_id: string | null;
    transport_option_id: string | null;
    /** The recurring order that made it, and the date it was planned for (Phase 2 section 5). */
    recurring_plan_id?: string | null;
    recurring_for_on?: string | null;
  };
  person: Person | null;
  people: Person[];
  cancel_category: string | null;
  external_driver: { name: string } | null;
  workspace: {
    id: string;
    name: string;
    type: string;
    proof_of_delivery: string;
    is_team_allowed: boolean;
    is_lead_worker_used: boolean;
  };
  branch_name: string;
  customer: { id: string; name: string; mobile: string | null; status: string } | null;
  address: {
    id: string;
    address_text: string;
    landmark: string | null;
    pin_code: string | null;
    map_link: string | null;
    latitude: number | null;
    longitude: number | null;
    /** "pincode_centre" is the middle of the area, not an exact place. */
    location_source?: string | null;
  } | null;
  stages: SheetStage[];
  history: SheetHistory[];
  team: Array<{ staff_id: string; role: string; is_lead_worker: boolean; name: string }>;
  fields: SheetField[];
  files: SheetFile[];
  trip_jobs: Array<{ id: string; job_number: string }>;
  completion_blockers: string[];
  /** On an order on hold: the stage it was held at, where it goes back to (DL-5948). */
  held_from_stage_id?: string | null;
  can_edit: boolean;
}

export const CANCEL_REASONS = [
  "customer_cancelled",
  "not_reachable",
  "duplicate",
  "out_of_service_area",
  "other",
] as const;
export type CancelReason = (typeof CANCEL_REASONS)[number];

export const DEFER_REASONS = [
  "customer_not_ready",
  "out_of_stock",
  "will_call_back",
  "price",
  "other",
] as const;

export const ORDER_SOURCES = ["phone", "walk_in", "whatsapp", "field_staff", "other"] as const;

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const isUuid = (v: unknown): v is string => typeof v === "string" && UUID.test(v);

/**
 * Every reason the database gives for refusing a jobs action (the HINT of its error). Each one has
 * a plain-language sentence under jobs.errors in the language file.
 */
export const ERROR_KEYS = [
  "address_invalid",
  "address_required",
  "assigned_only",
  "auto_close_time_invalid",
  "back_one_step",
  "balance_due",
  "branch_invalid",
  "button_invalid",
  "cancel_pending",
  "company_read_only",
  "customer_removed",
  "date_invalid",
  "defer_invalid",
  "dispatch_incomplete",
  "driver_cash_limit",
  "driver_required",
  "duplicate_open_job",
  "edit_closed",
  "entry_changed",
  "erased",
  "external_driver_required",
  "field_invalid",
  "field_person_required",
  "fields_missing",
  "invoice_missing",
  "job_ended",
  "lead_invalid",
  "mobile_invalid",
  "mobile_pending",
  "name_required",
  "needs_required",
  "no_request",
  "not_allowed",
  "not_found",
  "not_in_verification",
  "not_number_pending",
  "not_pending",
  "own_request",
  "not_signed_in",
  "outcome_invalid",
  "path_invalid",
  "pending_lead",
  "photo_limit",
  "photo_not_stored",
  "photo_required",
  "photo_type_invalid",
  "proof_needed",
  "purpose_invalid",
  "reason_required",
  "source_invalid",
  "staff_invalid",
  "staff_required",
  "slot_booked",
  "request_changed",
  "stage_invalid",
  "team_not_allowed",
  "too_old",
  "transport_required",
  // Another order of the trip holds it up (DL-5910).
  "trip_other_order",
  "verified_waits",
  "use_cancel",
  "value_invalid",
  "vehicle_clash",
  "verification_not_approved",
  "verification_required",
  "workspace_invalid",
  "workspace_required",
  // Order uploads (P1-M8, DL-400).
  "upload_needed",
  "checklist_needed",
  "checklist_last_needed",
  // Workspace payment stage and desk-only payment (DL-1901, DL-1903).
  "payment_due",
  "field_payment_off",
  // Hold dispatch until the advance is paid (DL-5340).
  "advance_unpaid",
  "bill_missing",
  "upload_off",
  "upload_limit",
  "upload_last_needed",
  "file_type_invalid",
  "file_too_big",
  "already_removed",
  "person_invalid",
  "location_required",
  "location_link_invalid",
  "location_invalid",
  "location_locked",
  "reason_text_required",
  "category_name_invalid",
  "category_name_taken",
  "category_last_active",
  // The order page's own actions and "Other" when keeping for later (DL-5901..5906).
  "note_required",
  "note_too_long",
  "photo_in_use",
  "photo_last_needed",
  "defer_words_required",
  "failed",
] as const;
export type JobsErrorKey = (typeof ERROR_KEYS)[number];

/** An open job of the same customer in the same workspace (duplicate guard, Phase 1 section 6.4). */
export interface DuplicateJob {
  id: string;
  job_number: string;
}

export type JobsResult<T = undefined> =
  | { ok: true; data: T }
  | {
      ok: false;
      errors: JobsErrorKey[];
      duplicates?: DuplicateJob[];
      /** Another order of the same trip that may not go yet (DL-5910). */
      heldUpBy?: { id: string; number: string };
    };

/**
 * The open jobs a duplicate warning names (the database lists them in the error detail as JSON).
 * The list may be empty: the warning still stands, but names no job the person may not open.
 * Anything that is not a list gives undefined (a plain refusal).
 */
export function duplicatesFrom(
  e: { hint?: string | null; details?: string | null } | null,
): DuplicateJob[] | undefined {
  if (!e || e.hint !== "duplicate_open_job" || !e.details) return undefined;
  try {
    const list: unknown = JSON.parse(e.details);
    if (!Array.isArray(list)) return undefined;
    const out = list.filter(
      (x): x is DuplicateJob =>
        !!x &&
        typeof x === "object" &&
        isUuid((x as DuplicateJob).id) &&
        typeof (x as DuplicateJob).job_number === "string" &&
        /^[A-Z]{2,4}-[0-9]{6,9}$/.test((x as DuplicateJob).job_number),
    );
    return out.slice(0, 10);
  } catch {
    return undefined;
  }
}

const KNOWN = new Set<string>(ERROR_KEYS);

/**
 * Turns a database refusal into error keys. The completion check can give several reasons at
 * once ("mobile_pending,proof_needed"); unknown reasons become "failed", never raw text.
 */
export function errorKeysFrom(
  e: { hint?: string | null; code?: string | null } | null,
): JobsErrorKey[] {
  // One shared parser for every module (standard 6.1 §1.9, DL-3643); same answers as before.
  return errorCodesFrom<JobsErrorKey>(e, KNOWN, { "42501": "not_allowed" });
}

/**
 * Elapsed time as a live timer shows it: "45s", "12m 05s", "3h 04m 09s", "2d 03h 04m".
 * Never negative (a clock a little behind the server shows 0s).
 */
export function formatElapsed(ms: number): string {
  const total = Math.max(0, Math.floor(ms / 1000));
  const d = Math.floor(total / 86400);
  const h = Math.floor((total % 86400) / 3600);
  const m = Math.floor((total % 3600) / 60);
  const s = total % 60;
  const p = (n: number) => String(n).padStart(2, "0");
  if (d > 0) return `${d}d ${p(h)}h ${p(m)}m`;
  if (h > 0) return `${h}h ${p(m)}m ${p(s)}s`;
  if (m > 0) return `${m}m ${p(s)}s`;
  return `${s}s`;
}

/**
 * Reads a time of day typed in any common way and returns it as 24-hour "HH:MM", or null.
 * Accepts "3", "3am", "3 AM", "3:00 a.m.", "03:00", "15:30", "1530", "3.30pm", "noon", "midnight".
 */
export function parseTimeOfDay(input: string): string | null {
  const raw = input.trim().toLowerCase().replace(/\s+/g, " ");
  if (!raw) return null;
  if (raw === "noon" || raw === "midday") return "12:00";
  if (raw === "midnight") return "00:00";
  const m = raw.match(/^(\d{1,2})(?:[:.]?(\d{2}))?(?::(\d{2}))? ?(a\.?m\.?|p\.?m\.?|a|p)?$/);
  if (!m) return null;
  let hour = Number(m[1]);
  const minute = m[2] === undefined ? 0 : Number(m[2]);
  const second = m[3] === undefined ? 0 : Number(m[3]);
  const period = m[4]?.replace(/\./g, "");
  if (minute > 59 || second > 59) return null;
  if (period) {
    if (hour < 1 || hour > 12) return null;
    if (period.startsWith("a")) hour = hour === 12 ? 0 : hour;
    else hour = hour === 12 ? 12 : hour + 12;
  } else if (hour > 23) {
    return null;
  }
  return `${String(hour).padStart(2, "0")}:${String(minute).padStart(2, "0")}`;
}

/** "03:00" or "03:00:00" as "3:00 AM". */
export function formatTimeOfDay(hhmm: string): string {
  const [hs, ms] = hhmm.split(":");
  const h = Number(hs);
  const period = h < 12 ? "AM" : "PM";
  const h12 = h % 12 === 0 ? 12 : h % 12;
  return `${h12}:${(ms ?? "00").padStart(2, "0")} ${period}`;
}

export interface BoardColumn {
  stage: BoardStage;
  jobs: BoardJob[];
}

/**
 * Splits the board into the pending leads (oldest first: highest priority) and one column per
 * open stage, in the workspace's own order. Jobs keep the server's order (oldest first).
 */
const urgentFirst = <T extends { is_urgent?: boolean }>(jobs: T[]): T[] => [
  ...jobs.filter((j) => j.is_urgent),
  ...jobs.filter((j) => !j.is_urgent),
];

export function groupBoard(board: Board): { pending: BoardJob[]; columns: BoardColumn[] } {
  const pending = board.jobs
    .filter((j) => j.is_pending_lead)
    .sort(
      (a, b) =>
        a.entered_at.localeCompare(b.entered_at) || a.job_number.localeCompare(b.job_number),
    );
  const columns = board.stages.map((stage) => ({
    stage,
    // Urgent jobs first (Phase 3 section 8.2), each group oldest first as the server sent them.
    jobs: urgentFirst(board.jobs.filter((j) => !j.is_pending_lead && j.stage_id === stage.id)),
  }));
  return { pending, columns };
}

/**
 * The stages the job sheet offers as moves: the next visible stage forward (and, past it, any
 * later stage up to and including Verification, which cannot be skipped), and one step back.
 * The database checks every move again; this only keeps the screen from offering nonsense.
 */
export function stageMoves(
  stages: SheetStage[],
  currentId: string | null,
  heldFromId: string | null = null,
): { forward: SheetStage[]; back: SheetStage | null; onHold: SheetStage | null } {
  const visible = stages.filter((s) => !s.is_hidden).sort((a, b) => a.sort_order - b.sort_order);
  const current = visible.find((s) => s.id === currentId);
  if (!current) return { forward: [], back: null, onHold: null };
  // An order on hold keeps its place (DL-5948): the way counts from the stage it was held at.
  const held =
    current.tag === "on_hold" ? (visible.find((s) => s.id === heldFromId) ?? null) : null;
  const from = held ?? current;
  const forward: SheetStage[] = held ? [held] : [];
  for (const s of visible.filter((x) => x.sort_order > from.sort_order)) {
    if (held?.tag === "verification") break;
    if (s.tag === "cancelled" || s.tag === "on_hold") continue;
    forward.push(s);
    // Verification cannot be skipped, and nothing is offered past it until it is approved.
    if (s.tag === "verification" || from.tag === "verification") break;
  }
  const back =
    visible.findLast((s) => s.sort_order < from.sort_order && s.tag !== "on_hold") ?? null;
  const onHold =
    current.tag !== "on_hold" ? (visible.find((s) => s.tag === "on_hold") ?? null) : null;
  return { forward, back: back?.tag === "cancelled" ? null : back, onHold };
}

/**
 * The company's own details that are still empty and must be filled before a stage: the same rule
 * as the database (app.job_missing_fields), so a refusal can name them. Hidden stages ask nothing.
 */
export function missingFields(
  sheet: Pick<Sheet, "stages" | "fields">,
  targetStageId: string,
): SheetField[] {
  const target = sheet.stages.find((s) => s.id === targetStageId);
  if (!target) return [];
  return sheet.fields.filter((f) => {
    const before = sheet.stages.find((s) => s.id === f.required_before_stage_id);
    return (
      before !== undefined &&
      !before.is_hidden &&
      before.sort_order <= target.sort_order &&
      (f.value === null || f.value === undefined || String(f.value).trim() === "")
    );
  });
}

/** The page address of a detail's box, for a link straight to it. */
export const fieldBoxId = (fieldId: string) => `job-field-${fieldId}`;

/** True when a pending lead has been waiting longer than this many minutes (shown as urgent). */
export const PENDING_URGENT_MINUTES = 10;

/**
 * What the delivery slip says about money (Ibrahim: "already paid, or to collect with the
 * amount"). From the bill's totals: nothing entered yet, fully paid, or a balance to collect. No
 * bill at all: the amounts are switched off for whoever prints it, so the slip must not say that
 * nothing was entered.
 */
export type SlipPayment =
  | { kind: "hidden" }
  | { kind: "not_entered" }
  | { kind: "paid"; total: number }
  | { kind: "collect"; total: number; paid: number; balance: number };

export function slipPayment(
  totals: {
    grand_total: number | string;
    paid: number | string;
    balance_due: number | string;
  } | null,
): SlipPayment {
  if (!totals) return { kind: "hidden" };
  const total = Number(totals.grand_total);
  const paid = Number(totals.paid);
  const balance = Number(totals.balance_due);
  if (!(total > 0)) return { kind: "not_entered" };
  if (balance > 0) return { kind: "collect", total, paid, balance };
  return { kind: "paid", total };
}

/**
 * A mobile number written for reading aloud and dialling by hand: "98470 12345", or its last four
 * digits when the company hides numbers on screen (standard 6.1 section 12.6). The tel: link
 * (telHref) always keeps the full number.
 */
export function formatDialNumber(mobile: string): string {
  return displayPhone(mobile);
}

/** The tel: link for a stored +country number (an older national value takes the company's code). */
export function telHref(mobile: string, countryCode: string): string {
  return coreTelHref(mobile, countryCode);
}

/** The two filters above the board (both off by default). */
export interface BoardFilters {
  delayedOnly: boolean;
  myOnly: boolean;
  /** Only orders that still have no mobile number (Phase 1 section 7.1, DL-5917). */
  noMobileOnly?: boolean;
}

/** A job is delayed when its clock has run past its limit. Delivered orders never are. */
export function isDelayed(job: BoardJob, nowMs: number): boolean {
  if (!job.delay_started_at || !job.delay_limit_minutes) return false;
  return nowMs - new Date(job.delay_started_at).getTime() >= job.delay_limit_minutes * 60_000;
}

export interface BoardView {
  pending: BoardJob[];
  /** One column per stage in the workspace's own order; the Delivered column last, when on. */
  columns: Array<BoardColumn & { kind: "first" | "middle" | "delivered" }>;
  /** How many open orders are delayed (before the filters), for the summary. */
  delayedCount: number;
  /** How many open orders, leads included, still have no mobile number. */
  noMobileCount: number;
}

/**
 * What the board shows: the filters applied, the first stage marked (it holds the first entries and
 * is drawn larger), and the Delivered column added at the end when the workspace has it on.
 * Delayed first, then urgent, then the order the server sent (oldest first).
 */
export function boardView(board: Board, filters: BoardFilters, nowMs: number): BoardView {
  const mine = (j: BoardJob) =>
    !filters.myOnly || (!!board.me_staff_id && j.assigned_staff_id === board.me_staff_id);
  const shown = (j: BoardJob) =>
    mine(j) &&
    (!filters.delayedOnly || isDelayed(j, nowMs)) &&
    (!filters.noMobileOnly || j.is_number_pending);
  const base = groupBoard(board);
  const delayFirst = (jobs: BoardJob[]) => [
    ...jobs.filter((j) => isDelayed(j, nowMs)),
    ...jobs.filter((j) => !isDelayed(j, nowMs)),
  ];
  const columns: BoardView["columns"] = base.columns.map((c, i) => ({
    stage: c.stage,
    kind: i === 0 ? "first" : "middle",
    jobs: delayFirst(c.jobs.filter(shown)),
  }));
  if (board.is_delivered_column_on !== false) {
    for (const stage of board.delivered ?? []) {
      columns.push({
        stage,
        kind: "delivered",
        // Delivered orders are never delayed, so "Delayed only" leaves this column empty.
        jobs: (board.delivered_jobs ?? []).filter((j) => j.stage_id === stage.id).filter(shown),
      });
    }
  }
  return {
    // Pending leads are never filtered away: a lead must always be seen.
    pending: base.pending,
    columns,
    delayedCount: board.jobs.filter((j) => isDelayed(j, nowMs)).length,
    noMobileCount: board.jobs.filter((j) => j.is_number_pending).length,
  };
}

/** A saved address in a list to choose from. Two doors at one address differ only in their landmark or name. */
export const addressChoice = (a: {
  address_text?: string | null;
  pin_code?: string | null;
  landmark?: string | null;
  label?: AddressLabel | null;
  label_text?: string | null;
}) =>
  [
    a.address_text,
    a.pin_code,
    a.landmark,
    a.label === "other" && a.label_text
      ? a.label_text
      : a.label && t(`customers.address.labels.${a.label}`),
  ]
    .filter(Boolean)
    .join(" · ");
