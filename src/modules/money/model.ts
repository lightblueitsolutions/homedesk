// Money (Phase 1 section 9): the shapes the screens read, the refusals the database gives, and
// small pure helpers. HomeDesk records money; it never moves it.

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
import { errorCodesFrom } from "@/core/errors/codes";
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
  "company_read_only",
  "correct_original",
  "correction_too_large",
  "prepaid_package_ended",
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
  "invoice_number_used",
  "job_ended",
  "mode_inactive",
  "mode_invalid",
  "more_than_due",
  "more_than_in_hand",
  "more_than_owed",
  "more_than_paid",
  "no_mobile",
  "not_allowed",
  "not_found",
  "not_signed_in",
  "nothing_due",
  "nothing_in_hand",
  "points_refund_first",
  "prepaid_final_only",
  "prepaid_no_customer",
  "prepaid_not_enough",
  "prepaid_refund_first",
  "membership_sale_fixed",
  "nothing_owed",
  "pay_later_already_paid",
  "pay_later_written_off",
  "pay_later_entry_missing",
  "pay_later_final_only",
  "pay_later_job_customer",
  "pay_later_no_customer",
  "pay_later_number_pending",
  "pay_later_off",
  "pay_later_over_limit",
  "pay_later_override_not_allowed",
  "pay_later_switch",
  "pending_lead",
  "reason_required",
  "voucher_free_delivery",
  "reference_invalid",
  "request_key_invalid",
  "request_key_used",
  "staff_invalid",
  "code_needed",
  "start_again",
  "value_invalid",
  "invoice_missing",
  "balance_due",
  "fields_missing",
  "mobile_pending",
  "proof_needed",
  "upload_needed",
  "checklist_needed",
  "verification_required",
  // Workspace payment stage and desk-only payment (DL-1901, DL-1903).
  "payment_due",
  "field_payment_off",
  "verification_not_approved",
  "cancel_pending",
  "stage_invalid",
  "due_changed",
  "confirm_groups",
  "figures_changed",
  "bill_missing",
  "office_bills",
  "not_your_bill",
  "below_paid",
  "office_refunds",
  "pay_later_refund_first",
  "file_type_invalid",
  "file_too_big",
  "photo_limit",
  "invoice_exists",
  "free_delivery_active",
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
  // One shared parser for every module (standard 6.1 §1.9, DL-3643); same answers as before.
  return errorCodesFrom<MoneyErrorKey>(e, KNOWN, { "42501": "not_allowed" });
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
  is_mine: boolean;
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
    /** May enter the bill or "No invoice" (DL-5701). */
    bill: boolean;
    /** May set or change the delivery fee as it stands now (DL-5701). */
    fee: boolean;
    /** May record money given back to the customer: the office only (DL-5708). */
    refund: boolean;
    /** May put right the bill they entered, until completion (DL-5702). */
    correct_own: boolean;
    /** May record what a customer pays later on a completed order (DL-5705). */
    late_payment: boolean;
  };
  /** The last time this bill was completed with money still due (DL-5704). */
  short: { amount: number; reason: string; by: string | null; at: string } | null;
  /** Of what was paid above the bill, how much can go back as money (DL-5708). */
  money_back: number;
  /** The part that goes back by correcting a Pay Later, points or prepaid payment. */
  other_back: number;
  /** Only for the Owner and the branch's managers (else null). */
  driver_limit: DriverLimitInfo | null;
  /** The customer's Pay Later account (Phase 2 section 7); absent when Pay Later is off or there is no customer. */
  pay_later?: PanelPayLater | null;
}

/** The one bill of this order a photo can be compared with, corrections included; null when none or several. */
export function oneBillOf(panel: JobPanel): { amount: number; number: string } | null {
  const bills = liveBills(panel).filter((b) => b.job_id === panel.job_id);
  return bills.length === 1 ? { amount: bills[0]!.amount, number: bills[0]!.number } : null;
}

/** The bills that count now, each with its corrections; those of cancelled orders are left out. */
export function liveBills(
  panel: Pick<JobPanel, "jobs" | "invoice_rows">,
): Array<{ id: string; job_id: string; number: string; amount: number }> {
  const cancelled = new Set(panel.jobs.filter((j) => j.is_cancelled).map((j) => j.id));
  return panel.invoice_rows
    .filter((r) => r.kind === "invoice" && !cancelled.has(r.job_id))
    .map((bill) => ({
      id: bill.id,
      job_id: bill.job_id,
      number: bill.invoice_number ?? "",
      amount:
        panel.invoice_rows
          .filter((r) => r.id === bill.id || r.corrects_row_id === bill.id)
          .reduce((sum, r) => sum + toPaise(r.amount), 0) / 100,
    }));
}

/** One photo or PDF of the order's bill (DL-5730). */
export interface BillPhoto {
  id: string;
  file_name: string | null;
  mime_type: string;
  storage_path: string;
  at: string;
  by: string | null;
  is_stored: boolean;
  can_remove: boolean;
  /** The last answer of the photo check, when the company uses it. */
  check: { answer: string; read_amount: number | null; bill_amount: number } | null;
}

export interface BillPhotos {
  photos: BillPhoto[];
  max_photos: number;
  can_change: boolean;
  can_add: boolean;
  /** The company's switch for the automatic check, off at the start (Settings, Orders, DL-5741). */
  is_check_on: boolean;
}

/**
 * What the check says of one photo now, against the order's one bill as it stands: a bill corrected
 * after the check is compared with what was read then, and "looked at" counts only for the amount
 * the office looked at. Null when there is nothing to say.
 */
export function photoAnswer(
  check: BillPhoto["check"],
  bill: { amount: number } | null,
): "matches" | "differs" | "unread" | "lookedAt" | null {
  if (!check || !bill) return null;
  if (check.answer === "looked_at") {
    return toPaise(check.bill_amount) === toPaise(bill.amount) ? "lookedAt" : null;
  }
  if (check.read_amount === null) return "unread";
  return toPaise(check.read_amount) === toPaise(bill.amount) ? "matches" : "differs";
}

/** A photo that shows another amount than the bill (DL-5734). */
export interface BillToCheck {
  attachment_id: string;
  job_id: string;
  job_number: string;
  bill_amount: number;
  read_amount: number;
  at: string;
}

export const BILL_PHOTO_MAX_BYTES = 5 * 1024 * 1024;
export const BILL_PHOTO_EXTENSIONS: Record<string, string> = {
  "image/jpeg": "jpg",
  "image/png": "png",
  "image/webp": "webp",
  "image/heic": "heic",
  "application/pdf": "pdf",
};

export interface PanelPayLater {
  balance: number;
  limit: number;
  available: number;
  /** This person may take a Pay Later final above the limit, with a reason. */
  may_override: boolean;
}

/** What a Pay Later final of `amount` needs: fine, an override reason, or it is refused. */
export function payLaterCheck(
  info: PanelPayLater | null | undefined,
  amount: string,
): "ok" | "override" | "over_limit" | "off" {
  if (!info) return "off";
  const n = Number(parseAmount(amount) ?? 0);
  if (n <= Number(info.available)) return "ok";
  return info.may_override ? "override" : "over_limit";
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
  recent: Array<{
    id: string;
    kind: string;
    amount: number;
    at: string;
    to_name: string;
    /** Received after the person had left, without their code (DL-6049). */
    is_without_code?: boolean;
    expected_amount?: number | null;
  }>;
  /** Still with this person when a day was closed and not received since (DL-5724). */
  day_closed?: Array<{ branch: string; day: string; amount: number }>;
  server_time: string;
}

/** Orders finished or cancelled whose bill is not even: money still due, or owed back (DL-5706). */
export interface BalanceDue {
  branches: Array<{ id: string; name: string }>;
  branch_id: string;
  due: Array<{
    job_id: string;
    job_number: string;
    customer_name: string | null;
    balance: number;
    reason: string | null;
    /** Who completed the order with this still due. */
    by: string | null;
    since: string;
  }>;
  give_back: Array<{
    job_id: string;
    job_number: string;
    customer_name: string | null;
    amount: number;
    /** Paid above the bill, but not in money: that payment is corrected (DL-5708). */
    other: number;
    since: string;
  }>;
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
      /** Their account is deactivated: nobody can type a code for this cash (DL-6049). */
      has_left?: boolean;
    }
  >;
  /** May this person take in the cash of somebody who left? */
  can_receive_left?: boolean;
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
  | {
      outcome: "confirmed";
      handover_id: string;
      amount: number;
      confirmed_at: string;
      from_name: string;
      to_name: string;
    }
  | { outcome: "wrong_code"; tries_left: number }
  | { outcome: "too_many_tries" | "expired" | "amount_changed" | "cancelled" | "waiting" };

/** What the desk's record of an outside driver's cash answers; a repeated save gives the id alone. */
export interface DriverHandover {
  id: string;
  received_at?: string;
  to_name?: string;
}

/** The cash of somebody who left, taken in without a code; a repeated save gives the id alone. */
export interface LeftHandover {
  id: string;
  left_in_hand?: number;
  received_at?: string;
  to_name?: string;
}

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
    is_without_code?: boolean;
    expected_amount?: number | null;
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
    is_without_code?: boolean;
    expected_amount?: number | null;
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
    groups?: Partial<Record<DayGroup, GroupAnswer>>;
  } | null;
  checklist: DayChecklist;
  recent_closes: Array<{ day: string; difference: number }>;
}

/**
 * The day the close page opens on when none was chosen (DL-5711): the first day still to close, but
 * never a day to come. Once today is closed that is today itself, shown as closed.
 */
export async function openDayClose(
  read: (day: string | null) => Promise<DayClosePreview | null>,
  day: string | null,
): Promise<DayClosePreview | null> {
  const p = await read(day);
  return p && day === null && p.day > p.today ? read(p.today) : p;
}

/** The groups a person confirms one by one before a day closes (docs/bills-and-day-close.md). */
export const DAY_GROUPS = [
  "orders",
  "billed",
  "received",
  "tips",
  "handed_over",
  "held",
  "receivables",
] as const;
export type DayGroup = (typeof DAY_GROUPS)[number];
export type GroupAnswer = { ok: boolean; reason?: string };

type JobRef = { id: string; job_number: string };
type DayHolder = { name: string; amount: number; overdue_amount?: number; mobile?: string | null };

/** What the day-end page shows. A day closed before the groups existed keeps only some of these. */
export interface DayChecklist {
  /** Changes when any figure does, so a day never closes on figures nobody saw. */
  figures?: string;
  finished?: JobRef[];
  unfinished?: Array<JobRef & { stage?: string }>;
  /** Orders sent out or started, with the person who has each (DL-5411). */
  out_with_staff?: Array<JobRef & { person_name?: string | null }>;
  /** Only in days closed before DL-5411. */
  in_progress?: Array<JobRef & { person_name?: string | null }>;
  number_pending?: JobRef[];
  billed?: {
    invoices: number;
    delivery_fees: number;
    surcharges?: number;
    /** Of these bills, what is on orders cancelled later. For information only. */
    cancelled?: number;
  };
  received?: Array<{ mode_id: string; name: string; amount: number }>;
  tips?: number;
  handed_over?: number;
  field_cash?: Array<DayHolder & { staff_id?: string }>;
  driver_cash?: Array<DayHolder & { driver_id?: string }>;
  receivables?: { count: number; amount: number };
  give_back?: Array<JobRef & { amount: number; other?: number }>;
  corrections?: Array<{
    type: string;
    kind: string;
    amount: number;
    job_number: string | null;
    /** A membership sale that was cancelled has a package instead of an order. */
    package?: string | null;
    at: string;
  }>;
  expected_desk_cash?: number;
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

// ---------------------------------------------------------------------------- Pay Later (Phase 2 section 7)

export type PayLaterEntryKind =
  | "charge"
  | "settlement"
  | "correction_plus"
  | "correction_minus"
  | "cancel_reversal"
  | "write_off"
  | "transfer_in"
  | "transfer_out";

export interface PayLaterEntry {
  id: string;
  kind: PayLaterEntryKind;
  amount: number;
  signed_amount: number;
  job_id: string | null;
  job_number: string | null;
  mode_name: string | null;
  reason: string | null;
  override_reason: string | null;
  is_over_limit: boolean;
  payment_id: string | null;
  branch_name: string | null;
  business_date: string;
  created_at: string;
  created_by_name: string | null;
}

export interface PayLaterCustomer {
  customer_id: string;
  is_on: boolean;
  is_active_customer: boolean;
  balance: number;
  /** The customer's own limit; null means the company default applies. */
  own_limit: number | null;
  default_limit: number;
  limit: number;
  available: number;
  oldest_unpaid_at: string | null;
  last_reminder_at: string | null;
  last_reminder_by: string | null;
  entries: PayLaterEntry[];
  branches: Array<{ id: string; name: string }>;
  modes: Array<{ id: string; name: string; is_cash_like: boolean }>;
  collectors: Array<{ staff_id: string; name: string; branch_id: string }>;
  can: { set_limit: boolean; settle: boolean; write_off: boolean; remind: boolean };
}

export interface PayLaterListRow {
  customer_id: string;
  name: string | null;
  mobile: string | null;
  balance: number;
  limit: number;
  has_own_limit: boolean;
  oldest_unpaid_at: string | null;
  last_reminder_at: string | null;
}

export interface PayLaterList {
  rows: PayLaterListRow[];
  total_owed: number;
  customers_owing: number;
  is_on: boolean;
}

export interface PayLaterSettings {
  is_on: boolean;
  default_limit: number;
  total_owed: number;
}

export interface PayLaterReminder {
  /** The filled template, or null when the workspace has no Pay Later reminder template. */
  text: string | null;
  empty: string[];
  number: string;
  customer_name: string;
  amount: string;
  trade_name: string;
  template_name: string | null;
}

/** Whole days since a moment (0 on the same day), by the server's clock. */
export function daysSince(iso: string | null, nowMs: number): number | null {
  if (!iso) return null;
  const ms = nowMs - Date.parse(iso);
  return Number.isFinite(ms) ? Math.max(0, Math.floor(ms / 86_400_000)) : null;
}

// ---------------------------------------------------------------- how an order is paid (DL-850 to DL-858)

/** money_job_payment: how one order is paid and what its last step still needs. */
export interface JobPayment {
  job_id: string;
  workspace_type: "product_delivery" | "service";
  /** True: Advance payment. False: Pay on delivery (the default). */
  is_advance: boolean;
  is_advance_default: boolean;
  can_choose: boolean;
  can_collect: boolean;
  /** The bill has no invoice row and the job is not marked "No invoice". */
  needs_invoice: boolean;
  balance_due: number | string;
  paid: number | string;
  /** The workspace's payment stage (DL-1901); null or missing = at Completed. */
  collect_stage?: { id: string; name: string } | null;
  /** False: this workspace takes payment at the desk only (DL-1903). */
  field_payment_allowed?: boolean;
}

/** One payment line at the last step: a mode and an amount typed by the person. */
export interface CollectLine {
  key: string;
  modeId: string;
  amount: string;
  reference: string;
}

/** Amounts in paise, so adding lines never drifts (0.1 + 0.2). */
export const toPaise = (v: string | number): number => Math.round(Number(v) * 100);

/**
 * Where the last step stands: what is due (the invoice typed now when there was none), what the
 * lines add up to, and what is left. `ok` only when every line is a valid amount with a mode and
 * together they settle the balance exactly.
 */
export function collectCheck(
  balanceDue: number | string,
  newInvoiceAmount: string | null,
  lines: CollectLine[],
): { due: number; entered: number; left: number; ok: boolean; badLine: boolean } {
  const invoice = newInvoiceAmount ? parseAmount(newInvoiceAmount) : null;
  const duePaise = toPaise(balanceDue) + (invoice ? toPaise(invoice) : 0);
  let entered = 0;
  let badLine = false;
  for (const l of lines) {
    const a = parseAmount(l.amount);
    if (!a || !l.modeId) {
      badLine = true;
      continue;
    }
    entered += toPaise(a);
  }
  const left = duePaise - entered;
  return {
    due: duePaise / 100,
    entered: entered / 100,
    left: left / 100,
    // Nothing to take: also when an advance was more than the bill (it is given back afterwards).
    ok: !badLine && (left === 0 || (duePaise < 0 && !lines.length)),
    badLine,
  };
}
