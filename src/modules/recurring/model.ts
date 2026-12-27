import { t } from "@/core/i18n";

/** Recurring orders (Phase 2 section 5): what the screens know. No database access here. */

export const PLAN_STATUSES = [
  "awaiting_confirmation",
  "active",
  "paused",
  "expired",
  "cancelled",
  "declined",
] as const;
export type PlanStatus = (typeof PLAN_STATUSES)[number];
export type PlanType = "standing_order" | "reminder";
export type RepeatUnit = "day" | "week" | "month";
export const REPEAT_UNITS: readonly RepeatUnit[] = ["day", "week", "month"];
export type PauseKind =
  "person" | "unreachable" | "workspace_closed" | "location_closed" | "no_contact" | "address_gone";

/** The views of the list, in the order of the buttons. */
export const LIST_VIEWS = [
  "all",
  "awaiting_confirmation",
  "active",
  "ending",
  "paused",
  "declined",
  "expired",
  "cancelled",
] as const;
export type ListView = (typeof LIST_VIEWS)[number];

export const DECLINED_REASONS = [
  "price",
  "not_needed_regularly",
  "prefers_to_call",
  "other",
] as const;
export type DeclinedReason = (typeof DECLINED_REASONS)[number];

export const CALL_OUTCOMES = [
  "confirmed",
  "declined",
  "call_later",
  "no_answer",
  "not_reachable",
] as const;
export type CallOutcome = (typeof CALL_OUTCOMES)[number];

/** After so many calls in a row that nobody answered, HomeDesk pauses the recurring order. */
export const MAX_UNANSWERED = 3;

export interface Repeat {
  repeat_every: number;
  repeat_unit: RepeatUnit;
  day_of_month: number | null;
}

export interface PlanRow extends Repeat {
  id: string;
  plan_type: PlanType;
  status: PlanStatus;
  pause_kind: PauseKind | null;
  is_ending: boolean;
  customer_id: string;
  customer_name: string | null;
  mobile: string | null;
  person_name: string | null;
  branch_name: string | null;
  workspace_name: string | null;
  first_on: string;
  ends_on: string;
  next_on: string | null;
  needs_text: string;
  signed_by: string | null;
  ended_at: string | null;
  declined_reason: DeclinedReason | null;
  declined_reason_text: string | null;
  call_back_on: string | null;
  call_id: string | null;
}

export interface PlanList {
  today: string;
  page: number;
  page_size: number;
  total: number;
  counts: Record<ListView, number>;
  rows: PlanRow[];
}

export interface ListFilters {
  view: ListView;
  planType: "" | PlanType;
  workspaceId: string;
  branchId: string;
  search: string;
  page: number;
}

export interface Plan extends Repeat {
  id: string;
  branch_id: string;
  workspace_id: string;
  customer_id: string;
  person_id: string | null;
  address_id: string | null;
  plan_type: PlanType;
  status: PlanStatus;
  pause_kind: PauseKind | null;
  first_on: string;
  ends_on: string;
  began_on: string;
  next_on: string | null;
  days_ahead: number;
  needs_text: string;
  expected_amount: number | string | null;
  signed_by_staff_id: string;
  approval_note: string | null;
  confirmed_at: string | null;
  ended_at: string | null;
  end_reason: string | null;
  declined_reason: DeclinedReason | null;
  declined_reason_text: string | null;
  call_back_on: string | null;
  unreachable_in_row: number;
  edits: number;
}

export interface ComingDate {
  original_on: string;
  state: "planned" | "moved" | "skipped" | "missed";
  /** The day it really happens; a closed day has already moved to the next open one. */
  day?: string;
  target?: string;
  reason?: string;
  missed_why?: "late" | "paused" | "switched_off" | "no_open_day";
  by?: string;
}

export interface MadeOrder {
  id: string;
  job_number: string;
  planned_on: string;
  requested_on: string;
  stage: string | null;
  tag: string | null;
  completed_at: string | null;
  cancelled_at: string | null;
}

export interface PlanCall {
  id: string;
  call_purpose: "confirm" | "before_job" | "reminder";
  for_on?: string | null;
  outcome: CallOutcome;
  declined_reason: DeclinedReason | null;
  reason_text: string | null;
  call_back_at: string | null;
  at: string;
  by: string | null;
  /** The order typed on a reminder call, for a reader who may open it. */
  made_order?: { id: string; job_number: string } | null;
}

export interface PlanChange {
  id: string;
  change_kind: string;
  affected_on: string | null;
  new_on: string | null;
  reason: string | null;
  details: Record<string, unknown>;
  at: string;
  by: string | null;
}

export type ItemKind =
  | "recurring_confirm"
  | "reminder_plan_call"
  | "declined_recurring_callback"
  | "plan_expired_message"
  | "plan_expiry_reminder"
  | "recurring_problem";

export interface OpenItem {
  id: string;
  kind: ItemKind;
  due_at: string;
  note: string | null;
}

export interface ApprovalFile {
  id: string;
  file_name: string | null;
  mime_type: string;
  storage_path: string;
  at: string;
}

export type Unfit = "location_closed" | "workspace_closed" | "no_contact" | "address_gone";

export interface PlanPage {
  plan: Plan;
  today: string;
  coming: ComingDate[];
  more: number;
  unfit: Unfit | null;
  can_manage: boolean;
  customer: { id: string; name: string | null; mobile: string | null; status: string } | null;
  person_name: string | null;
  address: { address_text: string | null; landmark: string | null; pin_code: string | null } | null;
  branch_name: string | null;
  workspace_name: string | null;
  signed_by: string | null;
  approval_file: ApprovalFile | null;
  orders: MadeOrder[];
  items: OpenItem[];
  calls: PlanCall[];
  history: PlanChange[];
}

export interface Option {
  id: string;
  name: string;
}

export interface FormData {
  today: string;
  max_months: number;
  me: string;
  customer: {
    id: string;
    name: string | null;
    mobile: string | null;
    stops_contact: boolean;
  } | null;
  plan: Plan | null;
  start: {
    first_on: string;
    preferred_branch_id: string | null;
    branch_id?: string;
    workspace_id?: string;
    person_id?: string;
    address_id?: string;
    needs_text?: string;
    from_job?: string;
  };
  branches: Array<Option & { workspaces: Option[] }>;
  addresses: Array<{
    id: string;
    label: string | null;
    address_text: string | null;
    is_default: boolean;
  }>;
  people: Array<{ id: string; name: string; relation: string | null }>;
  staff: Option[];
}

export interface CallRow {
  id: string;
  kind: ItemKind;
  due_at: string;
  is_overdue: boolean;
  note: string | null;
  name: string | null;
  mobile: string | null;
  branch_name: string | null;
  workspace_name: string | null;
  owner_name: string | null;
  /** A reminder call: the date it is about. */
  for_on?: string | null;
  href: string | null;
}

export interface CallList {
  rows: CallRow[];
  total: number;
}

export interface CallPage {
  id: string;
  kind: ItemKind;
  status: "open" | "done" | "cancelled";
  outcome: string | null;
  due_at: string;
  done_at: string | null;
  note: string | null;
  can_open_plan: boolean;
  /** An open reminder call this person may turn into an order. */
  can_make_order: boolean;
  /** A reminder call: the date it is about; the recurring order itself points at the one after. */
  for_on?: string | null;
  plan: Repeat & {
    id: string;
    plan_type: PlanType;
    status: PlanStatus;
    pause_kind: PauseKind | null;
    needs_text: string;
    first_on: string;
    ends_on: string;
    expected_amount: number | string | null;
    branch_id: string;
    address_id: string | null;
    person_id: string | null;
    unreachable_in_row: number;
    next_on: string | null;
  };
  customer: { id: string; name: string | null; mobile: string | null; status: string } | null;
  person_name: string | null;
  address_text: string | null;
  branch_name: string | null;
  workspace_name: string | null;
  signed_by: string | null;
  calls: PlanCall[];
}

/** What the form sends, exactly as typed; the database checks every value again. */
export interface PlanInput {
  plan_type: PlanType;
  branch_id: string;
  workspace_id: string;
  person_id: string;
  address_id: string;
  repeat_every: string;
  repeat_unit: RepeatUnit;
  day_of_month: string;
  first_on: string;
  ends_on: string;
  days_ahead: string;
  needs_text: string;
  expected_amount: string;
  signed_by_staff_id: string;
  approval_note: string;
}

export interface CallInput {
  itemId: string | null;
  planId: string | null;
  outcome: CallOutcome;
  declinedReason: DeclinedReason | null;
  reason: string;
  nextCallAt: string | null;
  callBackOn: string;
}

export interface ReadyMessage {
  text: string;
  empty: string[];
  number: string;
  template_name: string;
}
export type MessageEvent = "plan_confirmed" | "plan_ended";

export const ERROR_KEYS = [
  "not_signed_in",
  "not_allowed",
  "value_invalid",
  "failed",
  "plan_not_found",
  "plan_ended",
  "plan_changed",
  "reason_required",
  "repeat_invalid",
  "day_of_month_invalid",
  "days_ahead_invalid",
  "needs_required",
  "amount_invalid",
  "first_date_past",
  "end_date_required",
  "end_before_first",
  "plan_too_long",
  "no_dates",
  "signer_invalid",
  "signer_fixed",
  "address_required",
  "address_invalid",
  "person_invalid",
  "customer_invalid",
  "nothing_changed",
  "date_invalid",
  "date_made",
  "date_past",
  "date_too_late",
  "date_closed",
  "plan_not_active",
  "plan_not_paused",
  "item_kind_invalid",
  "item_closed",
  "item_not_found",
  "outcome_invalid",
  "next_call_required",
  "call_back_invalid",
  "module_off",
  "location_closed",
  "workspace_closed",
  "no_contact",
  "address_gone",
  "file_type_invalid",
  "file_too_big",
  "file_not_found",
  "path_invalid",
  "message_not_now",
  "no_mobile",
  "no_template",
  "text_too_long",
  "months_invalid",
] as const;
export type RecurringErrorKey = (typeof ERROR_KEYS)[number];
export type RecurringResult<T = undefined> =
  { ok: true; data: T } | { ok: false; errors: RecurringErrorKey[] };

const KNOWN = new Set<string>(ERROR_KEYS);
export function recurringErrorKeys(
  e: { hint?: string | null; code?: string | null } | null,
): RecurringErrorKey[] {
  const hint = (e?.hint ?? "").trim();
  if (KNOWN.has(hint)) return [hint as RecurringErrorKey];
  if (e?.code === "42501") return ["not_allowed"];
  if (e?.code === "22023") return ["value_invalid"];
  return ["failed"];
}

export const isUuid = (v: unknown): v is string =>
  typeof v === "string" &&
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v);

export const isDay = (v: unknown): v is string =>
  typeof v === "string" &&
  /^\d{4}-\d{2}-\d{2}$/.test(v) &&
  !Number.isNaN(Date.parse(v)) &&
  new Date(`${v}T00:00:00Z`).toISOString().slice(0, 10) === v;

/** "Every month on day 5", "Every 2 weeks". */
export function repeatText(r: Repeat): string {
  const every = t(`recurring.every.${r.repeat_unit}`, { n: r.repeat_every });
  return r.repeat_unit === "month" && r.day_of_month
    ? t("recurring.every.onDay", { every, day: r.day_of_month })
    : every;
}

const iso = (d: Date) => d.toISOString().slice(0, 10);

/** So many months later; the 31st becomes the last day of a shorter month, as the database counts. */
export function addMonths(day: string, months: number): string {
  const [y = 0, m = 1, d = 1] = day.split("-").map(Number);
  const last = new Date(Date.UTC(y, m - 1 + months + 1, 0)).getUTCDate();
  return iso(new Date(Date.UTC(y, m - 1 + months, Math.min(d, last))));
}

/** The day of the month the form starts with: that of the first order, never past the 28th. */
export const dayOfMonth = (day: string): number => Math.min(Number(day.slice(8, 10)) || 1, 28);

const addDays = (day: string, n: number) =>
  iso(new Date(Date.parse(`${day}T00:00:00Z`) + n * 86_400_000));

/**
 * The first dates of what is typed in the form, so the person sees what they are about to make.
 * The same rule as the database (app.recurring_dates); closed days are only known there.
 */
export function previewDates(
  p: Pick<PlanInput, "repeat_every" | "repeat_unit" | "day_of_month" | "first_on" | "ends_on">,
  count: number,
): string[] {
  const every = Number(p.repeat_every);
  if (!isDay(p.first_on) || !isDay(p.ends_on) || !Number.isInteger(every) || every < 1) return [];
  const out: string[] = [];
  if (p.repeat_unit === "month") {
    const dom = Number(p.day_of_month);
    if (!Number.isInteger(dom) || dom < 1 || dom > 28) return [];
    let day = `${p.first_on.slice(0, 8)}${String(dom).padStart(2, "0")}`;
    if (day < p.first_on) day = addMonths(day, 1);
    for (; day <= p.ends_on && out.length < count; day = addMonths(day, every)) out.push(day);
    return out;
  }
  const step = p.repeat_unit === "week" ? every * 7 : every;
  for (let day = p.first_on; day <= p.ends_on && out.length < count; day = addDays(day, step))
    out.push(day);
  return out;
}

const known = (rows: ReadonlyArray<{ id: string }>, id: string | null): string =>
  rows.some((r) => r.id === id) ? (id ?? "") : "";

/** The parts of an ended recurring order that a new one starts with. */
export const startAgain = (p: Plan): Partial<FormData["start"]> => ({
  branch_id: p.branch_id,
  workspace_id: p.workspace_id,
  person_id: p.person_id ?? undefined,
  address_id: p.address_id ?? undefined,
  needs_text: p.needs_text,
});

/** What the form starts with (Phase 2 section 5.3), or what the recurring order says now. */
export function startInput(f: FormData): PlanInput {
  if (f.plan) {
    const p = f.plan;
    return {
      plan_type: p.plan_type,
      // What is gone since then is asked again instead of being shown as something else.
      branch_id: known(f.branches, p.branch_id),
      workspace_id: p.workspace_id,
      person_id: known(f.people, p.person_id),
      address_id: known(f.addresses, p.address_id),
      repeat_every: String(p.repeat_every),
      repeat_unit: p.repeat_unit,
      day_of_month: String(p.day_of_month ?? dayOfMonth(p.first_on)),
      first_on: p.first_on,
      ends_on: p.ends_on,
      days_ahead: String(p.days_ahead),
      needs_text: p.needs_text,
      expected_amount: p.expected_amount === null ? "" : String(p.expected_amount),
      signed_by_staff_id: p.signed_by_staff_id,
      approval_note: p.approval_note ?? "",
    };
  }
  const s = f.start;
  const branch =
    f.branches.find((b) => b.id === s.branch_id) ??
    f.branches.find((b) => b.id === s.preferred_branch_id) ??
    f.branches[0];
  const workspace =
    branch?.workspaces.find((w) => w.id === s.workspace_id) ?? branch?.workspaces[0];
  const address =
    f.addresses.find((a) => a.id === s.address_id) ??
    f.addresses.find((a) => a.is_default) ??
    f.addresses[0];
  return {
    plan_type: "standing_order",
    branch_id: branch?.id ?? "",
    workspace_id: workspace?.id ?? "",
    person_id: known(f.people, s.person_id ?? null),
    address_id: address?.id ?? "",
    repeat_every: "1",
    repeat_unit: "month",
    day_of_month: String(dayOfMonth(s.first_on)),
    first_on: s.first_on,
    ends_on: addMonths(s.first_on, f.max_months),
    days_ahead: "2",
    needs_text: s.needs_text ?? "",
    expected_amount: "",
    signed_by_staff_id: known(f.staff, f.me),
    approval_note: "",
  };
}

/** What is missing before the save is even sent. The database checks everything again. */
export function inputProblems(i: PlanInput, f: FormData): RecurringErrorKey[] {
  const out: RecurringErrorKey[] = [];
  const every = Number(i.repeat_every);
  if (!Number.isInteger(every) || every < 1 || every > 366) out.push("repeat_invalid");
  const dom = Number(i.day_of_month);
  if (i.repeat_unit === "month" && (!Number.isInteger(dom) || dom < 1 || dom > 28))
    out.push("day_of_month_invalid");
  const ahead = Number(i.days_ahead);
  if (i.days_ahead.trim() === "" || !Number.isInteger(ahead) || ahead < 0 || ahead > 30)
    out.push("days_ahead_invalid");
  if (!i.needs_text.trim()) out.push("needs_required");
  if (!isDay(i.first_on) || (!f.plan && i.first_on < f.today)) out.push("first_date_past");
  if (!i.ends_on) out.push("end_date_required");
  else if (!isDay(i.ends_on) || (isDay(i.first_on) && i.ends_on < i.first_on))
    out.push("end_before_first");
  else if (
    isDay(i.first_on) &&
    i.ends_on !== f.plan?.ends_on &&
    i.ends_on > addMonths(f.plan?.began_on ?? i.first_on, f.max_months)
  )
    out.push("plan_too_long");
  else if (!out.length && !previewDates(i, 1).length) out.push("no_dates");
  if (!i.branch_id) out.push("location_closed");
  if (!i.workspace_id) out.push("workspace_closed");
  if (i.plan_type === "standing_order" && !i.address_id) out.push("address_required");
  if (i.expected_amount.trim() && !/^\d{1,11}(\.\d{1,2})?$/.test(i.expected_amount.trim()))
    out.push("amount_invalid");
  if (!i.signed_by_staff_id) out.push("signer_invalid");
  return out;
}

export const FILE_ACCEPT = "image/jpeg,image/png,image/webp,image/heic,application/pdf";
export const FILE_MAX_BYTES = 5 * 1024 * 1024;
export const FILE_EXTENSIONS: Readonly<Record<string, string>> = {
  "image/jpeg": "jpg",
  "image/png": "png",
  "image/webp": "webp",
  "image/heic": "heic",
  "application/pdf": "pdf",
};

/** WhatsApp on the person's own phone or computer, with the text ready to send. */
export const whatsAppLink = (m: ReadyMessage): string =>
  `https://wa.me/${m.number.replace(/\D/g, "")}?text=${encodeURIComponent(m.text)}`;

/** The parts of a changed recurring order that can be named in the history. */
export const EDIT_FIELDS = [
  "branch_id",
  "address_id",
  "person_id",
  "repeat_every",
  "repeat_unit",
  "day_of_month",
  "first_on",
  "ends_on",
  "days_ahead",
  "needs_text",
  "expected_amount",
  "signed_by_staff_id",
  "approval_note",
] as const;
export const editedFields = (details: Record<string, unknown>): string[] =>
  EDIT_FIELDS.filter((k) => k in details);

const PROBLEMS = [
  "late",
  "paused",
  "no_open_day",
  "workspace_closed",
  "location_closed",
  "no_contact",
  "address_gone",
] as const;

/** Why HomeDesk could not make an order, in words; the database keeps only the kind. */
export const problemText = (kind: string | null): string | null =>
  (PROBLEMS as readonly (string | null)[]).includes(kind) ? t(`recurring.problem.${kind}`) : kind;
