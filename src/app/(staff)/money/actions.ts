"use server";

import type { SupabaseClient } from "@supabase/supabase-js";
import { headers } from "next/headers";
import { can, getAccess, type StaffAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient, userClient } from "@/core/auth/supabase";
import { readAnswer } from "@/core/auth/link-read";
import {
  errorKeysFrom,
  isDay,
  openDayClose,
  isUuid,
  parseAmount,
  type Attempt,
  type BalanceDue,
  type BillToCheck,
  type CashOverview,
  type ConfirmOutcome,
  DAY_GROUPS,
  type DayClosePreview,
  type DayGroup,
  type DeskStatement,
  type GroupAnswer,
  type DriverHandover,
  type LeftHandover,
  type HolderDetail,
  type JobPanel,
  type JobPayment,
  type MoneyResult,
  type MyCash,
  type PayLaterCustomer,
  type PayLaterList,
  type PayLaterReminder,
  type ReceiveList,
  type StartedHandover,
} from "@/modules/money/model";
import { parseTimeOfDay } from "@/modules/jobs/model";
import type { MoneyCharts } from "@/modules/money/charts";
import { loadMoneyCharts } from "@/modules/money/server/charts";

// Server actions for the money screens. Same design as the jobs actions (PR 5's one-call pattern):
// each checks who is signed in and the shape of what the screen sent, then every change goes
// through ONE server-only database call (money_action) that acts as the person's live session and
// records the visitor address verified from the hosting platform's own headers. The database checks
// every permission and money rule again; its refusals come back as language keys. Reads run as the
// signed-in person and the database decides what they may see.

type Ctx = { me: StaffAccess; db: SupabaseClient; sessionId: string; ip: string | null };

async function ctx(): Promise<Ctx | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return null;
  const sessionId = await currentSessionId();
  if (!sessionId) return null;
  return { me, db: await userClient(), sessionId, ip: visitorIp(await headers()) };
}

const invalid = <T>(): MoneyResult<T> => ({ ok: false, errors: ["value_invalid"] });
const badAmount = <T>(): MoneyResult<T> => ({ ok: false, errors: ["amount_invalid"] });
const notSignedIn = <T>(): MoneyResult<T> => ({ ok: false, errors: ["not_signed_in"] });

/** One money change through the server-only door, as the person, with their verified address. */
async function call<T>(
  c: Ctx,
  action: string,
  args: Record<string, unknown>,
  door: "money_action" | "pay_later_action" = "money_action",
): Promise<MoneyResult<T>> {
  const { data, error } = await serverKeyClient().rpc(door, {
    p_session_id: c.sessionId,
    p_ip: c.ip,
    p_action: action,
    p_args: args,
  });
  if (error) return { ok: false, errors: errorKeysFrom(error) };
  return { ok: true, data: (data as { data: T }).data };
}

/** A read as the signed-in person: null when they may not see it, thrown when no answer came. */
async function read<T>(fn: string, args: Record<string, unknown>): Promise<T | null> {
  const c = await ctx();
  if (!c) return null;
  return readAnswer<T>(fn, await c.db.rpc(fn, args));
}

const asRecord = (v: unknown): Record<string, unknown> | null =>
  v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : null;
/** Optional short text: null when empty, undefined when it is not text or too long. */
const optText = (v: unknown, max: number): string | null | undefined => {
  if (v === undefined || v === null) return null;
  if (typeof v !== "string" || v.length > max) return undefined;
  return v.trim() === "" ? null : v.trim();
};
const amountOf = (v: unknown): string | null => (typeof v === "string" ? parseAmount(v) : null);

// ---------------------------------------------------------------- reads

export async function loadJobPanel(jobId: unknown): Promise<JobPanel | null> {
  return isUuid(jobId) ? read<JobPanel>("money_job_panel", { p_job_id: jobId }) : null;
}

export async function loadMyCash(): Promise<MyCash | null> {
  return read<MyCash>("money_my_cash", {});
}

export async function loadAttempt(attemptId: unknown): Promise<Attempt | null> {
  return isUuid(attemptId) ? read<Attempt>("money_attempt", { p_attempt_id: attemptId }) : null;
}

export async function loadReceiveList(branchId: unknown): Promise<ReceiveList | null> {
  return isUuid(branchId)
    ? read<ReceiveList>("money_receive_list", { p_branch_id: branchId })
    : null;
}

export async function loadHolderDetail(input: unknown): Promise<HolderDetail | null> {
  const a = asRecord(input);
  if (!a || !isUuid(a.branchId)) return null;
  const staff = isUuid(a.staffId) ? a.staffId : null;
  const driver = isUuid(a.driverId) ? a.driverId : null;
  if (!staff === !driver) return null;
  return read<HolderDetail>("money_holder_detail", {
    p_branch_id: a.branchId,
    p_staff_id: staff,
    p_driver_id: driver,
  });
}

export async function loadDeskStatement(input: unknown): Promise<DeskStatement | null> {
  const a = asRecord(input);
  if (!a || !isDay(a.day)) return null;
  if (a.staffId !== null && a.staffId !== undefined && !isUuid(a.staffId)) return null;
  return read<DeskStatement>("money_desk_statement", {
    p_day: a.day,
    p_staff_id: a.staffId ?? null,
  });
}

export async function loadCashOverview(branchId: unknown): Promise<CashOverview | null> {
  if (branchId !== null && branchId !== undefined && !isUuid(branchId)) return null;
  return read<CashOverview>("money_cash_overview", { p_branch_id: branchId ?? null });
}

/** Photos of one location that read as another amount than their bill (DL-5734); empty while the check is off. */
export async function loadBillsToCheck(branchId: unknown): Promise<BillToCheck[]> {
  if (!isUuid(branchId)) return [];
  // A second list on its page: when it cannot be read, the balances are shown without it.
  const bills = read<BillToCheck[]>("money_bills_to_check", { p_branch_id: branchId });
  return (await bills.catch(() => null)) ?? [];
}

/** Who still owes at one location, and what the company owes back (DL-5706). */
export async function loadBalanceDue(
  branchId: unknown,
): Promise<{ list: BalanceDue; toCheck: BillToCheck[] } | null> {
  if (!isUuid(branchId)) return null;
  const [list, toCheck] = await Promise.all([
    read<BalanceDue>("money_balance_due", { p_branch_id: branchId }),
    loadBillsToCheck(branchId),
  ]);
  return list ? { list, toCheck } : null;
}

/**
 * The money overview pictures for one branch or all the overview's branches (DL-2160). Same door
 * as the overview itself: "View all cash" and the person's own branches, checked in the database.
 */
export async function loadOverviewCharts(branchId: unknown): Promise<MoneyCharts | null> {
  if (branchId !== null && branchId !== undefined && !isUuid(branchId)) return null;
  const c = await ctx();
  if (!c || !can(c.me, "money.view_all_cash")) return null;
  return loadMoneyCharts(c.db, (branchId as string | null | undefined) ?? null);
}

export async function loadDayClose(input: unknown): Promise<DayClosePreview | null> {
  const a = asRecord(input);
  if (!a || !isUuid(a.branchId)) return null;
  if (a.day !== null && a.day !== undefined && !isDay(a.day)) return null;
  return openDayClose(
    (day) =>
      read<DayClosePreview>("money_day_close_preview", { p_branch_id: a.branchId, p_day: day }),
    isDay(a.day) ? a.day : null,
  );
}

// ---------------------------------------------------------------- the bill

export async function addInvoiceRow(input: unknown): Promise<MoneyResult<unknown>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.jobId) || !isUuid(a.requestKey)) return invalid();
  const number = optText(a.invoiceNumber, 60);
  const reason = optText(a.reason, 300);
  if (number === undefined || reason === undefined) return invalid();
  if (!number) return { ok: false, errors: ["invoice_number_required"] };
  const amount = amountOf(a.amount);
  if (!amount) return badAmount();
  return call(c, "add_invoice_row", {
    job_id: a.jobId,
    invoice_number: number,
    amount,
    reason,
    request_key: a.requestKey,
  });
}

export async function correctInvoiceRow(input: unknown): Promise<MoneyResult<unknown>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.rowId) || !isUuid(a.requestKey)) return invalid();
  if (a.direction !== "plus" && a.direction !== "minus") return invalid();
  const reason = optText(a.reason, 300);
  if (reason === undefined) return invalid();
  if (!reason) return { ok: false, errors: ["reason_required"] };
  const amount = amountOf(a.amount);
  if (!amount) return badAmount();
  return call(c, "correct_invoice_row", {
    row_id: a.rowId,
    direction: a.direction,
    amount,
    reason,
    request_key: a.requestKey,
  });
}

export async function setInvoiceNumber(input: unknown): Promise<MoneyResult<unknown>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.rowId)) return invalid();
  const number = optText(a.invoiceNumber, 60);
  const reason = optText(a.reason, 300);
  if (number === undefined || reason === undefined) return invalid();
  if (!number) return { ok: false, errors: ["invoice_number_required"] };
  return call(c, "set_invoice_number", { row_id: a.rowId, invoice_number: number, reason });
}

export async function markNoInvoice(input: unknown): Promise<MoneyResult<unknown>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.jobId) || !isUuid(a.requestKey)) return invalid();
  const reason = optText(a.reason, 300);
  if (reason === undefined) return invalid();
  return call(c, "mark_no_invoice", { job_id: a.jobId, reason, request_key: a.requestKey });
}

export async function setDeliveryFee(input: unknown): Promise<MoneyResult<unknown>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.jobId) || !isUuid(a.requestKey) || typeof a.isCustomerPaying !== "boolean")
    return invalid();
  const reason = optText(a.reason, 300);
  if (reason === undefined) return invalid();
  const amount = a.isCustomerPaying ? amountOf(a.amount) : null;
  if (a.isCustomerPaying && !amount) return badAmount();
  return call(c, "set_delivery_fee", {
    job_id: a.jobId,
    is_customer_paying: a.isCustomerPaying,
    amount,
    reason,
    request_key: a.requestKey,
  });
}

// ---------------------------------------------------------------- payments

export async function recordPayment(input: unknown): Promise<MoneyResult<unknown>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.jobId) || !isUuid(a.modeId) || !isUuid(a.requestKey)) return invalid();
  if (a.kind !== "advance" && a.kind !== "final" && a.kind !== "refund") return invalid();
  const reference = optText(a.reference, 80);
  const reason = optText(a.reason, 300);
  if (reference === undefined || reason === undefined) return invalid();
  const amount = amountOf(a.amount);
  if (!amount) return badAmount();
  const staff = a.collectedByStaffId ?? null;
  const driver = a.collectedByDriverId ?? null;
  if ((staff !== null && !isUuid(staff)) || (driver !== null && !isUuid(driver))) return invalid();
  const override = optText(a.payLaterOverrideReason, 300);
  if (override === undefined) return invalid();
  return call(c, "record_payment", {
    job_id: a.jobId,
    kind: a.kind,
    payment_mode_id: a.modeId,
    amount,
    reference,
    reason,
    collected_by_staff_id: staff,
    collected_by_external_driver_id: driver,
    pay_later_override_reason: override,
    request_key: a.requestKey,
  });
}

export async function correctPayment(input: unknown): Promise<MoneyResult<unknown>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.paymentId) || !isUuid(a.requestKey)) return invalid();
  if (a.direction !== "plus" && a.direction !== "minus") return invalid();
  if (a.modeId !== null && a.modeId !== undefined && !isUuid(a.modeId)) return invalid();
  const reason = optText(a.reason, 300);
  if (reason === undefined) return invalid();
  if (!reason) return { ok: false, errors: ["reason_required"] };
  const amount = amountOf(a.amount);
  if (!amount) return badAmount();
  return call(c, "correct_payment", {
    payment_id: a.paymentId,
    direction: a.direction,
    payment_mode_id: a.modeId ?? null,
    amount,
    reason,
    request_key: a.requestKey,
  });
}

// ---------------------------------------------------------------- cash handover

export async function startHandover(input: unknown): Promise<MoneyResult<StartedHandover>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.branchId) || !isUuid(a.fromStaffId) || !isUuid(a.requestKey))
    return invalid();
  const amount = amountOf(a.countedAmount);
  if (!amount) return badAmount();
  return call<StartedHandover>(c, "start_handover", {
    branch_id: a.branchId,
    from_staff_id: a.fromStaffId,
    counted_amount: amount,
    request_key: a.requestKey,
  });
}

export async function confirmHandover(input: unknown): Promise<MoneyResult<ConfirmOutcome>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.attemptId) || typeof a.code !== "string" || !/^[0-9]{6}$/.test(a.code))
    return invalid();
  return call<ConfirmOutcome>(c, "confirm_handover", { attempt_id: a.attemptId, code: a.code });
}

export async function cancelHandover(
  attemptId: unknown,
): Promise<MoneyResult<{ outcome?: string }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!isUuid(attemptId)) return invalid();
  return call(c, "cancel_handover", { attempt_id: attemptId });
}

export async function recordDriverHandover(input: unknown): Promise<MoneyResult<DriverHandover>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.branchId) || !isUuid(a.driverId) || !isUuid(a.requestKey)) return invalid();
  const amount = amountOf(a.amount);
  if (!amount) return badAmount();
  return call(c, "record_driver_handover", {
    branch_id: a.branchId,
    external_driver_id: a.driverId,
    amount,
    request_key: a.requestKey,
  });
}

/** The cash of somebody whose account is deactivated: no code, but a reason (DL-6049). */
export async function receiveLeftStaff(input: unknown): Promise<MoneyResult<LeftHandover>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.branchId) || !isUuid(a.fromStaffId) || !isUuid(a.requestKey))
    return invalid();
  const reason = optText(a.reason, 300);
  if (reason === undefined) return invalid();
  if (!reason) return { ok: false, errors: ["reason_required"] };
  const amount = amountOf(a.countedAmount);
  if (!amount) return badAmount();
  return call<LeftHandover>(c, "receive_left_staff", {
    branch_id: a.branchId,
    from_staff_id: a.fromStaffId,
    counted_amount: amount,
    reason,
    request_key: a.requestKey,
  });
}

export async function reverseHandover(input: unknown): Promise<MoneyResult<unknown>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.handoverId) || !isUuid(a.requestKey)) return invalid();
  const reason = optText(a.reason, 300);
  if (reason === undefined) return invalid();
  if (!reason) return { ok: false, errors: ["reason_required"] };
  const amount = amountOf(a.amount);
  if (!amount) return badAmount();
  return call(c, "reverse_handover", {
    handover_id: a.handoverId,
    amount,
    reason,
    request_key: a.requestKey,
  });
}

// ---------------------------------------------------------------- day-end close and the driver limit

export async function closeDay(input: unknown): Promise<MoneyResult<unknown>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.branchId) || !isDay(a.day) || !isUuid(a.requestKey)) return invalid();
  const reason = optText(a.differenceReason, 300);
  if (reason === undefined) return invalid();
  const raw = typeof a.countedAmount === "string" ? a.countedAmount.trim() : "";
  const counted = /^0+(\.0{1,2})?$/.test(raw) ? "0" : parseAmount(raw);
  if (!counted) return badAmount();
  const groups = dayGroups(a.groups);
  if (!groups || (a.figures !== null && typeof a.figures !== "string")) return invalid();
  return call(c, "close_day", {
    branch_id: a.branchId,
    business_date: a.day,
    counted_amount: counted,
    difference_reason: reason,
    figures: a.figures,
    groups,
    request_key: a.requestKey,
  });
}

/** Each known group as "right", or "differs" with the reason. The database asks for every one. */
function dayGroups(input: unknown): Partial<Record<DayGroup, GroupAnswer>> | null {
  const given = asRecord(input);
  if (!given) return null;
  const out: Partial<Record<DayGroup, GroupAnswer>> = {};
  for (const name of DAY_GROUPS) {
    const g = asRecord(given[name]);
    if (!g) continue;
    const reason = optText(g.reason, 300);
    if (typeof g.ok !== "boolean" || reason === undefined) return null;
    out[name] = g.ok ? { ok: true } : { ok: false, reason: reason ?? "" };
  }
  return out;
}

export async function overrideDriverLimit(input: unknown): Promise<MoneyResult<unknown>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.jobId) || !isUuid(a.driverId)) return invalid();
  const reason = optText(a.reason, 300);
  if (reason === undefined) return invalid();
  if (!reason) return { ok: false, errors: ["reason_required"] };
  return call(c, "override_driver_limit", {
    job_id: a.jobId,
    external_driver_id: a.driverId,
    reason,
  });
}

// ---------------------------------------------------------------- Pay Later (Phase 2 section 7)
// Every change goes through the server-only Pay Later door (pay_later_action), which checks the
// person's permission, the company switch, the limit and the balance again under a lock.

export async function loadPayLaterCustomer(customerId: unknown): Promise<PayLaterCustomer | null> {
  return isUuid(customerId)
    ? read<PayLaterCustomer>("pay_later_customer", { p_customer_id: customerId })
    : null;
}

export async function loadPayLaterList(input: unknown): Promise<PayLaterList | null> {
  const a = asRecord(input) ?? {};
  const search = optText(a.search, 80);
  if (search === undefined || (a.owingOnly !== undefined && typeof a.owingOnly !== "boolean"))
    return null;
  return read<PayLaterList>("pay_later_list", {
    p_search: search,
    p_owing_only: a.owingOnly ?? true,
  });
}

/** A customer's own limit; an empty limit means "use the company default". */
export async function setPayLaterLimit(input: unknown): Promise<MoneyResult<unknown>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.customerId) || typeof a.limit !== "string") return invalid();
  const raw = a.limit.trim();
  const limit = raw === "" ? "" : /^0+(\.0{1,2})?$/.test(raw) ? "0" : parseAmount(raw);
  if (limit === null) return badAmount();
  return call(c, "set_limit", { customer_id: a.customerId, limit }, "pay_later_action");
}

export async function recordSettlement(input: unknown): Promise<MoneyResult<unknown>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (
    !a ||
    !isUuid(a.customerId) ||
    !isUuid(a.branchId) ||
    !isUuid(a.modeId) ||
    !isUuid(a.requestKey)
  )
    return invalid();
  const staff = a.collectedByStaffId ?? null;
  if (staff !== null && !isUuid(staff)) return invalid();
  const reference = optText(a.reference, 80);
  if (reference === undefined) return invalid();
  const amount = amountOf(a.amount);
  if (!amount) return badAmount();
  return call(
    c,
    "record_settlement",
    {
      customer_id: a.customerId,
      branch_id: a.branchId,
      payment_mode_id: a.modeId,
      amount,
      reference,
      collected_by_staff_id: staff,
      request_key: a.requestKey,
    },
    "pay_later_action",
  );
}

/** Owner only (Phase 2 DL-212); the database checks it again. */
export async function writeOffPayLater(input: unknown): Promise<MoneyResult<unknown>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.customerId) || !isUuid(a.requestKey)) return invalid();
  const reason = optText(a.reason, 300);
  if (reason === undefined) return invalid();
  if (!reason) return { ok: false, errors: ["reason_required"] };
  const amount = amountOf(a.amount);
  if (!amount) return badAmount();
  return call(
    c,
    "write_off",
    { customer_id: a.customerId, amount, reason, request_key: a.requestKey },
    "pay_later_action",
  );
}

/** The reminder text for a WhatsApp chat the person opens themselves (nothing is sent). */
export async function openPayLaterReminder(
  customerId: unknown,
): Promise<MoneyResult<PayLaterReminder>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!isUuid(customerId)) return invalid();
  return call<PayLaterReminder>(
    c,
    "open_reminder",
    { customer_id: customerId },
    "pay_later_action",
  );
}

/** Owner only: the company switch and the default limit. */
export async function savePayLaterSettings(input: unknown): Promise<MoneyResult<unknown>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || typeof a.isOn !== "boolean" || typeof a.defaultLimit !== "string") return invalid();
  const raw = a.defaultLimit.trim();
  const limit = /^0*(\.0{1,2})?$/.test(raw) ? "0" : parseAmount(raw);
  if (limit === null) return badAmount();
  return call(c, "save_settings", { is_on: a.isOn, default_limit: limit }, "pay_later_action");
}

// ---------------------------------------------------------------- how an order is paid (DL-850 to DL-858)

/** How an order is paid and what its last step still needs; null when the person may not see it. */
export async function loadJobPayment(jobId: unknown): Promise<JobPayment | null> {
  return isUuid(jobId) ? read<JobPayment>("money_job_payment", { p_job_id: jobId }) : null;
}

/** Advance payment or Pay on delivery for one open order (DL-852). */
export async function setPaymentChoice(input: unknown): Promise<MoneyResult<unknown>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.jobId) || typeof a.isAdvance !== "boolean") return invalid();
  return call(c, "set_payment_choice", { job_id: a.jobId, is_advance: a.isAdvance });
}

/** The same choice for several orders just saved together (one first entry, several workspaces). */
export async function setPaymentChoices(input: unknown): Promise<MoneyResult<unknown>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !Array.isArray(a.jobIds) || a.jobIds.length < 1 || a.jobIds.length > 10)
    return invalid();
  if (!a.jobIds.every(isUuid) || typeof a.isAdvance !== "boolean") return invalid();
  // One call, one transaction: saved on every order or on none (review S1).
  return call(c, "set_payment_choice", { job_ids: a.jobIds, is_advance: a.isAdvance });
}

/**
 * The last step in one save (DL-854 to DL-857): the invoice when it is still missing, the balance
 * in one or more payment modes, then Completed. If any part is refused, nothing is saved.
 */
export async function completeAndCollect(input: unknown): Promise<MoneyResult<unknown>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.jobId) || !isUuid(a.requestKey)) return invalid();
  // The balance the window showed; the database refuses the save if it has changed (review B1).
  // It is below zero when an advance was taken before the invoice (re-review B3).
  const expected =
    typeof a.expectedBalance === "number" ? String(a.expectedBalance) : a.expectedBalance;
  if (typeof expected !== "string" || !/^-?\d{1,12}(\.\d{1,2})?$/.test(expected)) return invalid();
  const invoiceNumber = optText(a.invoiceNumber, 60);
  const proofNote = optText(a.proofNote, 1000);
  const shortReason = optText(a.shortReason, 300);
  if (invoiceNumber === undefined || proofNote === undefined || shortReason === undefined)
    return invalid();
  let invoiceAmount: string | null = null;
  if (a.invoiceAmount !== null && a.invoiceAmount !== undefined && a.invoiceAmount !== "") {
    invoiceAmount = amountOf(a.invoiceAmount);
    if (!invoiceAmount) return badAmount();
  }
  if (invoiceAmount && !invoiceNumber) return { ok: false, errors: ["invoice_number_required"] };
  if (!Array.isArray(a.payments) || a.payments.length > 6) return invalid();
  const payments: Array<Record<string, unknown>> = [];
  for (const raw of a.payments) {
    const p = asRecord(raw);
    if (!p || !isUuid(p.modeId)) return invalid();
    const amount = amountOf(p.amount);
    if (!amount) return badAmount();
    const reference = optText(p.reference, 80);
    const override = optText(p.payLaterOverrideReason, 300);
    if (reference === undefined || override === undefined) return invalid();
    payments.push({
      payment_mode_id: p.modeId,
      amount,
      reference,
      pay_later_override_reason: override,
    });
  }
  const staff = a.collectedByStaffId ?? null;
  const driver = a.collectedByDriverId ?? null;
  if ((staff !== null && !isUuid(staff)) || (driver !== null && !isUuid(driver))) return invalid();
  return call(c, "complete_and_collect", {
    job_id: a.jobId,
    invoice_number: invoiceNumber,
    invoice_amount: invoiceAmount,
    payments,
    proof_note: proofNote,
    ...(shortReason ? { short_reason: shortReason } : {}),
    expected_balance: expected,
    ...(staff ? { collected_by_staff_id: staff } : {}),
    ...(driver ? { collected_by_external_driver_id: driver } : {}),
    request_key: a.requestKey,
  });
}

/** When managers are told that the day before was not closed (DL-5726). The Owner only; the database checks it. */
export async function saveDayCloseAlert(at: unknown): Promise<MoneyResult<{ at: string }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!c.me.isOwner) return { ok: false, errors: ["not_allowed"] };
  const time = typeof at === "string" ? parseTimeOfDay(at) : null;
  if (!time) return invalid();
  return call(c, "set_day_close_alert", { at: time });
}
