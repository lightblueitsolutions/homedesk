// Money (Phase 1 section 9): the shapes the screens read, the refusals the database gives, and
// small pure helpers. HomeDesk records money; it never moves it.

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
export const isUuid = (v: unknown): v is string => typeof v === "string" && UUID.test(v);
export const isDay = (v: unknown): v is string =>
  typeof v === "string" &&
  /^\d{4}-\d{2}-\d{2}$/.test(v) &&
  !Number.isNaN(Date.parse(`${v}T00:00:00Z`));

/** Every reason the database gives for refusing a money action; each has a sentence in money.errors. */
export const ERROR_KEYS = [
  "amount_invalid",
  "assigned_only",
  "collector_invalid",
  "correct_original",
  "correction_too_large",
  "date_invalid",
  "day_closed",
  "day_not_started",
  "day_too_early",
  "difference_reason_required",
  "driver_cash_limit",
  "driver_invalid",
  "edit_window_closed",
  "has_invoice",
  "invoice_number_required",
  "job_ended",
  "mode_inactive",
  "mode_invalid",
  "more_than_due",
  "more_than_in_hand",
  "more_than_paid",
  "not_allowed",
  "not_found",
  "not_signed_in",
  "nothing_due",
  "nothing_in_hand",
  "pending_lead",
  "reason_required",
  "reference_invalid",
  "request_key_invalid",
  "request_key_used",
  "staff_invalid",
  "start_again",
  "value_invalid",
  "failed",
] as const;
export type MoneyErrorKey = (typeof ERROR_KEYS)[number];
export type MoneyResult<T = undefined> =
  { ok: true; data: T } | { ok: false; errors: MoneyErrorKey[] };

const KNOWN = new Set<string>(ERROR_KEYS);

/** A database refusal as error keys; unknown reasons become "failed", never raw text. */
export function errorKeysFrom(
  e: { hint?: string | null; code?: string | null } | null,
): MoneyErrorKey[] {
  if (!e) return ["failed"];
  const parts = (e.hint ?? "")
    .split(",")
    .map((p) => p.trim())
    .filter((p) => KNOWN.has(p)) as MoneyErrorKey[];
  if (parts.length) return parts;
  if (e.code === "42501") return ["not_allowed"];
  return ["failed"];
}

/** The database's own amount rule: up to 9 digits and 2 decimals, more than zero. */
export function parseAmount(input: string): string | null {
  const s = input.trim().replace(/,/g, "");
  if (!/^[0-9]{1,9}(\.[0-9]{1,2})?$/.test(s)) return null;
  return Number(s) > 0 ? s : null;
}

/** Money as the screens show it, in the company's currency ("₹1,250.00"). */
export function formatMoney(amount: number | string | null | undefined, currency = "INR"): string {
  const n = typeof amount === "string" ? Number(amount) : (amount ?? 0);
  try {
    return new Intl.NumberFormat("en-IN", {
      style: "currency",
      currency,
      minimumFractionDigits: 2,
      maximumFractionDigits: 2,
    }).format(Number.isFinite(n) ? n : 0);
  } catch {
    return (Number.isFinite(n) ? n : 0).toFixed(2);
  }
}

/** Seconds left until a moment, by the server's clock (never below zero). */
export function secondsLeft(untilIso: string, nowMs: number): number {
  return Math.max(0, Math.ceil((Date.parse(untilIso) - nowMs) / 1000));
}

/** A 6-digit handover code as it is typed: digits only, at most 6. */
export const cleanCode = (input: string): string => input.replace(/\D/g, "").slice(0, 6);

// ---------------------------------------------------------------------------- shapes the reads return

export interface PanelInvoiceRow {
  id: string;
  job_id: string;
  kind: "invoice" | "correction" | "no_invoice";
  invoice_number: string | null;
  amount: number;
  corrects_row_id: string | null;
  reason: string | null;
  created_at: string;
  created_by_name: string | null;
}

export interface PanelPayment {
  id: string;
  job_id: string;
  kind: "advance" | "final" | "refund" | "correction_plus" | "correction_minus";
  mode_id: string;
  mode_name: string;
  is_cash_like: boolean;
  amount: number;
  signed_amount: number;
  reference: string | null;
  collected_by_name: string | null;
  is_driver: boolean;
  is_desk: boolean;
  corrects_payment_id: string | null;
  reason: string | null;
  business_date: string;
  created_at: string;
  created_by_name: string | null;
}

export interface PanelMode {
  id: string;
  name: string;
  is_cash_like: boolean;
  base_key: string | null;
}

export interface JobPanel {
  job_id: string;
  bill_id: string;
  is_trip: boolean;
  job_status: "open" | "pending_lead" | "completed" | "cancelled";
  totals: {
    invoice: number;
    delivery_fee: number;
    grand_total: number;
    paid: number;
    balance_due: number;
  };
  jobs: Array<{
    id: string;
    job_number: string;
    workspace_id: string;
    workspace_name: string;
    is_cancelled: boolean;
    is_completed: boolean;
  }>;
  invoice_rows: PanelInvoiceRow[];
  delivery_fee: { is_customer_paying: boolean; amount: number; created_at: string } | null;
  payments: PanelPayment[];
  modes: PanelMode[];
  collectors: Array<{ staff_id: string; name: string; is_me: boolean; on_job: boolean }>;
  external_driver: { id: string; name: string } | null;
  me: { staff_id: string; on_job: boolean };
  can: {
    record: boolean;
    correct: boolean;
    final: boolean;
    advance: boolean;
    edit_number: boolean;
    override_driver_limit: boolean;
  };
  /** Only for the Owner and the branch's managers (else null). */
  driver_limit: DriverLimitInfo | null;
}

export interface DriverLimitInfo {
  limit: number;
  drivers: Array<{ id: string; name: string; pending: number; is_over_limit: boolean }>;
  overrides: Array<{ driver_name: string; reason: string; by: string | null; at: string }>;
}

export interface HeldPayment {
  payment_id: string;
  job_id: string;
  job_number: string;
  amount: number;
  kind: string;
  collected_at: string;
  /** Someone else recorded this cash as collected by you. */
  recorded_by: string | null;
}

export interface MyCash {
  cash_in_hand: number;
  overdue: number;
  oldest_collected_at: string | null;
  overdue_after_hours: number;
  held: HeldPayment[];
  waiting: {
    attempt_id: string;
    counted_amount: number;
    expected_amount: number;
    expires_at: string;
    wrong_tries: number;
    desk_name: string;
    branch_name: string;
  } | null;
  recent: Array<{ id: string; kind: string; amount: number; at: string; to_name: string }>;
  server_time: string;
}

export interface Holder {
  staff_id?: string;
  driver_id?: string;
  name: string;
  cash_in_hand?: number;
  pending?: number;
  overdue?: number;
  oldest_collected_at?: string | null;
}

export interface ReceiveList {
  staff: Array<
    Required<Pick<Holder, "staff_id" | "name" | "cash_in_hand" | "overdue">> & {
      oldest_collected_at: string | null;
    }
  >;
  drivers: Array<{ driver_id: string; name: string; pending: number }>;
  server_time: string;
}

export interface HolderDetail {
  cash_in_hand: number;
  overdue: number;
  held: HeldPayment[];
}

export interface Attempt {
  attempt_id: string;
  status: "waiting" | "confirmed" | "cancelled" | "expired" | "too_many_tries";
  counted_amount: number;
  expected_amount: number;
  expires_at: string;
  wrong_tries: number;
  from_name: string;
  to_name: string;
  confirmed_at: string | null;
  handover_id: string | null;
  server_time: string;
}

export interface StartedHandover {
  attempt_id: string;
  code: string;
  expires_at: string;
  expected_amount: number;
  counted_amount: number;
}

export type ConfirmOutcome =
  | { outcome: "confirmed"; handover_id: string; amount: number }
  | { outcome: "wrong_code"; tries_left: number }
  | { outcome: "too_many_tries" | "expired" | "amount_changed" | "cancelled" | "waiting" };

export interface DeskStatement {
  staff_id: string;
  name: string;
  day: string;
  received: Array<{
    id: string;
    kind: "staff" | "external_driver" | "reverse";
    amount: number;
    signed_amount: number;
    from_name: string | null;
    is_driver_unverified: boolean;
    branch_name: string;
    reason: string | null;
    at: string;
  }>;
  collected: Array<{
    mode_id: string;
    mode_name: string;
    is_cash_like: boolean;
    amount: number;
    count: number;
  }>;
  staff_options: Array<{ staff_id: string; name: string }> | null;
}

export interface CashOverview {
  branches: Array<{ id: string; name: string }>;
  staff: Array<{
    staff_id: string;
    name: string;
    branch_id: string;
    branch_name: string;
    cash_in_hand: number;
    overdue: number;
    oldest_collected_at: string | null;
  }>;
  drivers: Array<{ driver_id: string; name: string; pending: number; is_over_limit: boolean }>;
  waiting: Array<{
    attempt_id: string;
    from_name: string;
    to_name: string;
    counted_amount: number;
    expires_at: string;
  }>;
  handovers: Array<{
    id: string;
    kind: "staff" | "external_driver" | "reverse";
    amount: number;
    from_name: string | null;
    to_name: string;
    branch_name: string;
    at: string;
    reversed: number;
    reason: string | null;
  }>;
  server_time: string;
}

export interface ChecklistItem {
  key: string;
  count?: number;
  amount?: number;
  [k: string]: unknown;
}

export interface DayClosePreview {
  branch_id: string;
  day: string;
  open_day: string;
  today: string;
  closed: {
    at: string;
    by: string | null;
    expected: number;
    counted: number;
    difference: number;
    reason: string | null;
  } | null;
  checklist: Record<string, unknown>;
  recent_closes: Array<{ day: string; difference: number }>;
}

export interface MoneyBranch {
  id: string;
  name: string;
  can_receive: boolean;
  can_close: boolean;
  is_level2: boolean;
}

/** Sums of a desk statement: cash received in handovers, and what the desk collected itself. */
export function statementTotals(s: DeskStatement): {
  received: number;
  deskCash: number;
  deskOther: number;
} {
  const received = s.received.reduce((a, r) => a + Number(r.signed_amount), 0);
  const deskCash = s.collected
    .filter((c) => c.is_cash_like)
    .reduce((a, c) => a + Number(c.amount), 0);
  const deskOther = s.collected
    .filter((c) => !c.is_cash_like)
    .reduce((a, c) => a + Number(c.amount), 0);
  return { received, deskCash, deskOther };
}

/** Difference between counted and expected cash (counted − expected), rounded to paise. */
export const difference = (counted: number, expected: number): number =>
  Math.round((counted - expected) * 100) / 100;
