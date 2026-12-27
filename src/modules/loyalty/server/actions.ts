"use server";

import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { isUuid } from "@/core/auth/route";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient, userClient } from "@/core/auth/supabase";
import { deliverAndStrip, type QueuedSms } from "@/modules/sms/server/deliver";
import { smsAvailable } from "@/modules/sms/server/status";
import {
  codeAnswerKey,
  parseMinimum,
  parseMonths,
  parsePercent,
  parsePoints,
  pointsErrorKeys,
  type PointsResult,
} from "../model";
import { keyedDoor } from "@/core/idempotency/server";

// Server actions for loyalty points (Phase 3 section 4). Same design as the money actions: each
// checks who is signed in and the shape of what the screen sent, then ONE server-only database call
// (points_action) acts as the person's live session with the visitor address verified from the
// hosting platform's headers. The database checks every permission and points rule again.

const invalid = <T>(): PointsResult<T> => ({ ok: false, errors: ["value_invalid"] });

async function call<T>(
  action: string,
  args: Record<string, unknown>,
  requestKey?: unknown,
): Promise<PointsResult<T>> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, errors: ["not_signed_in"] };
  const sessionId = await currentSessionId();
  if (!sessionId) return { ok: false, errors: ["not_signed_in"] };
  const { data, error } = await keyedDoor(
    "points_action",
    sessionId,
    visitorIp(await headers()),
    action,
    args,
    requestKey ?? (args as { request_key?: unknown }).request_key,
  );
  if (error) return { ok: false, errors: pointsErrorKeys(error) };
  return { ok: true, data: (data as { data: T }).data };
}

const rec = (v: unknown): Record<string, unknown> | null =>
  v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : null;
const text = (v: unknown, max: number): string | null =>
  typeof v === "string" && v.trim().length >= 1 && v.trim().length <= max ? v.trim() : null;

export async function saveLoyaltySettings(
  input: unknown,
  requestKey: string,
): Promise<PointsResult<unknown>> {
  const a = rec(input);
  if (!a) return invalid();
  const bools = ["isLoyaltyOn", "isEarnOnPayLater", "isVoucherWithPoints", "neverExpires"] as const;
  if (bools.some((b) => typeof a[b] !== "boolean")) return invalid();
  if (!Array.isArray(a.noEarnWorkspaceIds) || !a.noEarnWorkspaceIds.every(isUuid)) return invalid();
  const pct = parsePercent(a.earnPercent);
  if (pct === null) return { ok: false, errors: ["earn_percent_invalid"] };
  const months = a.neverExpires ? null : parseMonths(a.expiryMonths);
  if (!a.neverExpires && months === null) return { ok: false, errors: ["expiry_months_invalid"] };
  const min = parseMinimum(a.minRedeemPoints);
  if (min === null) return { ok: false, errors: ["amount_invalid"] };
  return call(
    "save_settings",
    {
      is_loyalty_on: a.isLoyaltyOn,
      earn_percent: pct,
      no_earn_workspace_ids: a.noEarnWorkspaceIds,
      is_earn_on_pay_later: a.isEarnOnPayLater,
      expiry_months: months,
      is_voucher_with_points: a.isVoucherWithPoints,
      min_redeem_points: min,
    },
    requestKey,
  );
}

/** Whether a points code can be sent now: the database's answer and the gateway being set up. */
async function canSendCode(): Promise<boolean> {
  return (await smsAvailable(await userClient())).events.otp_points_redeem === true;
}

/**
 * Sends the customer a code. The database queues the SMS and returns its real text; this server
 * hands it to the gateway and returns only the code's id to the browser, never the text.
 */
export async function sendPointsCode(input: unknown): Promise<PointsResult<{ otpId: string }>> {
  const a = rec(input);
  if (!a || !isUuid(a.jobId) || !isUuid(a.requestKey)) return invalid();
  if (!(await canSendCode())) return { ok: false, errors: ["points_sms_unavailable"] };
  const r = await call<QueuedSms & { otp_id: string }>("send_code", {
    job_id: a.jobId,
    request_key: a.requestKey,
  });
  if (!r.ok) return r;
  const { sms, answer } = await deliverAndStrip(r.data);
  if (sms && !sms.sent) return { ok: false, errors: ["points_sms_not_sent"] };
  return { ok: true, data: { otpId: answer.otp_id } };
}

/**
 * Checks the typed code in its OWN database call, before the points are used (DL-973): the try is
 * saved for good even when using the points is then refused. Returns null when the code is right.
 */
async function checkCode(
  jobId: string,
  otpId: string,
  code: string,
): Promise<PointsResult<never> | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, errors: ["not_signed_in"] };
  // The job's customer, read as the signed-in person (row level security decides if they see it).
  const job = await (
    await userClient()
  )
    .from("jobs")
    .select("customer_id")
    .eq("id", jobId)
    .maybeSingle();
  const customerId = (job.data as { customer_id?: string } | null)?.customer_id;
  if (!customerId) return { ok: false, errors: ["not_found"] };
  const { data, error } = await serverKeyClient().rpc("sms_otp_verify", {
    p_tenant_id: me.tenantId,
    p_otp_id: otpId,
    p_purpose: "points_redeem",
    p_code: code,
    p_customer_id: customerId,
    p_job_id: jobId,
  });
  if (error) return { ok: false, errors: ["failed"] };
  return data === "ok" ? null : { ok: false, errors: [codeAnswerKey(String(data))] };
}

export async function redeemPoints(
  input: unknown,
): Promise<PointsResult<{ id: string; points: number; left: number }>> {
  const a = rec(input);
  if (!a || !isUuid(a.jobId) || !isUuid(a.requestKey)) return invalid();
  const points = parsePoints(a.points);
  if (!points) return { ok: false, errors: ["amount_invalid"] };
  const args: Record<string, unknown> = { job_id: a.jobId, points, request_key: a.requestKey };
  if (a.otpId !== undefined && a.otpId !== null) {
    if (!isUuid(a.otpId)) return invalid();
    if (typeof a.code !== "string" || !/^[0-9]{6}$/.test(a.code.trim()))
      return { ok: false, errors: ["points_code_invalid"] };
    const refused = await checkCode(a.jobId, a.otpId, a.code.trim());
    // "Used": perhaps by this very press, whose answer was lost. The database knows its key then and
    // gives that answer again; with any other key it refuses the used code itself.
    if (refused && !refused.ok && !refused.errors.includes("points_code_used")) return refused;
    args.otp_id = a.otpId;
  } else if (!(await canSendCode())) {
    // No SMS can reach the customer: a manager may use the points without a code.
    args.no_sms = true;
  }
  return call<{ id: string; points: number; left: number }>("redeem", args);
}

export async function givePointsBack(input: unknown): Promise<PointsResult<unknown>> {
  const a = rec(input);
  if (!a || !isUuid(a.paymentId) || !isUuid(a.requestKey)) return invalid();
  const points = parsePoints(a.points);
  if (!points) return { ok: false, errors: ["amount_invalid"] };
  const reason = text(a.reason, 300);
  if (!reason) return { ok: false, errors: ["reason_required"] };
  return call("give_back", {
    payment_id: a.paymentId,
    points,
    reason,
    request_key: a.requestKey,
  });
}

export async function correctPoints(input: unknown): Promise<PointsResult<{ balance: number }>> {
  const a = rec(input);
  if (!a || !isUuid(a.customerId) || !isUuid(a.requestKey)) return invalid();
  if (a.direction !== "plus" && a.direction !== "minus") return invalid();
  const points = parsePoints(a.points);
  if (!points) return { ok: false, errors: ["amount_invalid"] };
  const reason = text(a.reason, 300);
  if (!reason) return { ok: false, errors: ["reason_required"] };
  return call("correct", {
    customer_id: a.customerId,
    direction: a.direction,
    points,
    reason,
    request_key: a.requestKey,
  });
}

/** A person opened WhatsApp with the reminder: noted, so that nobody reminds the customer twice. */
export async function noteExpiryReminder(input: unknown): Promise<PointsResult<unknown>> {
  const a = rec(input);
  if (!a || !isUuid(a.customerId) || !isUuid(a.requestKey)) return invalid();
  return call("note_reminder", { customer_id: a.customerId, request_key: a.requestKey });
}

/** Money paid above a closed job's bill given back as points that never expire (DL-940). */
export async function advanceToPoints(input: unknown): Promise<PointsResult<{ points: number }>> {
  const a = rec(input);
  if (!a || !isUuid(a.jobId) || !isUuid(a.requestKey)) return invalid();
  const points = parsePoints(a.points);
  if (!points) return { ok: false, errors: ["amount_invalid"] };
  const reason = text(a.reason, 300);
  if (!reason) return { ok: false, errors: ["reason_required"] };
  return call("advance_to_points", {
    job_id: a.jobId,
    points,
    reason,
    request_key: a.requestKey,
  });
}
