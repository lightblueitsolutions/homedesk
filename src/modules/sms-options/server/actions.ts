"use server";

import { headers } from "next/headers";
import { getAccess, type StaffAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient, userClient } from "@/core/auth/supabase";
import { deliverAndStrip, type QueuedSms } from "@/modules/sms/server/deliver";
import { isSmsConfigured } from "@/modules/sms/server/gateway";
import { smsAvailable } from "@/modules/sms/server/status";
import {
  codeAnswerKey,
  isUuid,
  parseCode,
  smsOptionErrorKeys,
  type SmsOptionResult,
} from "../model";
import { smsLinkBase } from "./data";
import { keyedDoor } from "@/core/idempotency/server";

// Server actions for the SMS options (Phase 3 section 14). Same design as the points actions (PR 65):
// each checks who is signed in and the shape of what the screen sent, then ONE server-only database
// call (sms_options_action) acts as the person's live session with the visitor address verified
// from the hosting platform's headers. The database checks every permission and rule again.
//
// Codes (DL-973): a typed code is checked by the SERVER in its own database call first
// (public.sms_otp_verify), so a wrong try is saved for good; only then does the door use it once.
// The SMS text holds the code or a live link: it is sent here and never returned to a browser
// (deliverAndStrip).

type Ctx = { me: StaffAccess; sessionId: string; ip: string | null };

async function ctx(): Promise<Ctx | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return null;
  const sessionId = await currentSessionId();
  if (!sessionId) return null;
  return { me, sessionId, ip: visitorIp(await headers()) };
}

const invalid = <T>(): SmsOptionResult<T> => ({ ok: false, errors: ["value_invalid"] });
const notSignedIn = <T>(): SmsOptionResult<T> => ({ ok: false, errors: ["not_signed_in"] });
const rec = (v: unknown): Record<string, unknown> | null =>
  v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : null;
const text = (v: unknown, max: number): string | null =>
  typeof v === "string" && v.trim().length >= 1 && v.trim().length <= max ? v.trim() : null;

async function call<T>(
  c: Ctx,
  action: string,
  args: Record<string, unknown>,
  requestKey?: unknown,
): Promise<SmsOptionResult<T>> {
  const { data, error } = await keyedDoor(
    "sms_options_action",
    c.sessionId,
    c.ip,
    action,
    args,
    requestKey ?? (args as { request_key?: unknown }).request_key,
  );
  if (error) return { ok: false, ...smsOptionErrorKeys(error) };
  return { ok: true, data: (data as { data: T }).data };
}

/** Can an SMS of this kind be sent now (database answer AND gateway set up)? */
async function canSend(event: string): Promise<boolean> {
  return (await smsAvailable(await userClient())).events[event] === true;
}

/** Sends what the door queued; only the code's id (or nothing) goes back to the screen. */
async function sendQueued(
  r: SmsOptionResult<QueuedSms & { otp_id?: string }>,
): Promise<SmsOptionResult<{ otpId: string | null }>> {
  if (!r.ok) return r;
  const { sms, answer } = await deliverAndStrip(r.data);
  if (sms && !sms.sent) return { ok: false, errors: ["sms_not_sent"] };
  return { ok: true, data: { otpId: answer.otp_id ?? null } };
}

/** The server's own check of a typed code, in its own call (DL-973). Null when the code is right. */
async function checkCode(
  c: Ctx,
  input: {
    otpId: string;
    purpose: "cancel" | "mobile_change";
    code: string;
    customerId: string;
    jobId: string | null;
  },
): Promise<SmsOptionResult<never> | null> {
  const { data, error } = await serverKeyClient().rpc("sms_otp_verify", {
    p_tenant_id: c.me.tenantId,
    p_otp_id: input.otpId,
    p_purpose: input.purpose,
    p_code: input.code,
    p_customer_id: input.customerId,
    p_job_id: input.jobId,
  });
  if (error) return { ok: false, errors: ["failed"] };
  return data === "ok" ? null : { ok: false, errors: [codeAnswerKey(String(data))] };
}

/**
 * A code that was used already: perhaps by this very press, whose answer was lost. The database knows
 * its key then and gives that answer again; with any other key it refuses the used code itself.
 */
const isRefused = (r: SmsOptionResult<never> | null): r is SmsOptionResult<never> =>
  r !== null && !r.ok && !r.errors.includes("code_used");

// ---------------------------------------------------------------------------
// Cancel with the customer's code
// ---------------------------------------------------------------------------

/** Sends the job's customer a code to cancel it. */
export async function sendCancelCode(
  input: unknown,
): Promise<SmsOptionResult<{ otpId: string | null }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = rec(input);
  if (!a || !isUuid(a.jobId) || !isUuid(a.requestKey)) return invalid();
  if (!(await canSend("otp_cancel"))) return { ok: false, errors: ["sms_unavailable"] };
  return sendQueued(
    await call(c, "cancel_send_code", { job_id: a.jobId, request_key: a.requestKey }),
  );
}

/** Cancels the job with the customer's code: checked first, then used once by the door. */
export async function cancelWithCode(
  input: unknown,
  requestKey: string,
): Promise<SmsOptionResult<{ outcome: "cancelled" | "requested" }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = rec(input);
  if (!a || !isUuid(a.jobId) || !isUuid(a.otpId) || !isUuid(a.categoryId)) return invalid();
  const code = parseCode(a.code);
  if (!code) return { ok: false, errors: ["code_invalid"] };
  const note = a.text === null || a.text === undefined || a.text === "" ? null : text(a.text, 300);
  if (a.text && note === null) return invalid();
  // The job's customer, read as the signed-in person (row level security decides if they see it).
  const job = await (
    await userClient()
  )
    .from("jobs")
    .select("customer_id")
    .eq("id", a.jobId)
    .maybeSingle();
  const customerId = (job.data as { customer_id?: string } | null)?.customer_id;
  if (!customerId) return { ok: false, errors: ["not_found"] };
  const refused = await checkCode(c, {
    otpId: a.otpId,
    purpose: "cancel",
    code,
    customerId,
    jobId: a.jobId,
  });
  if (isRefused(refused)) return refused;
  return call(
    c,
    "cancel_with_code",
    {
      job_id: a.jobId,
      otp_id: a.otpId,
      category_id: a.categoryId,
      reason_text: note,
    },
    requestKey,
  );
}

// ---------------------------------------------------------------------------
// Change of a customer's mobile
// ---------------------------------------------------------------------------

/** Sends a code to the customer's NEW number. */
export async function sendMobileCode(
  input: unknown,
): Promise<SmsOptionResult<{ otpId: string | null }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = rec(input);
  const mobile = a ? text(a.newMobile, 30) : null;
  if (!a || !isUuid(a.customerId) || !isUuid(a.requestKey) || !mobile) return invalid();
  if (!(await canSend("otp_mobile_change"))) return { ok: false, errors: ["sms_unavailable"] };
  return sendQueued(
    await call(c, "mobile_send_code", {
      customer_id: a.customerId,
      new_mobile: mobile,
      request_key: a.requestKey,
    }),
  );
}

/**
 * Changes the mobile. With a code, the code is checked first. Without one, the door refuses while a
 * code is needed (mobile_code_required), unless no code can reach the new number: the SMS gateway
 * itself is not set up here (no_sms, DL-1561) or the number cannot get an SMS (the door decides,
 * DL-1560). Any other "cannot send" (credits, texts, a failed read) is left to the door, so a passing
 * error never skips the code.
 */
export async function changeMobile(
  input: unknown,
  requestKey: string,
): Promise<SmsOptionResult<{ changed: boolean; with_code: boolean }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = rec(input);
  const mobile = a ? text(a.newMobile, 30) : null;
  const reason = a ? text(a.reason, 300) : null;
  if (!a || !isUuid(a.customerId) || !mobile) return invalid();
  if (!reason || reason.length < 3) return { ok: false, errors: ["reason_required"] };
  const args: Record<string, unknown> = {
    customer_id: a.customerId,
    new_mobile: mobile,
    reason,
  };
  if (a.otpId !== undefined && a.otpId !== null) {
    if (!isUuid(a.otpId)) return invalid();
    const code = parseCode(a.code);
    if (!code) return { ok: false, errors: ["code_invalid"] };
    const refused = await checkCode(c, {
      otpId: a.otpId,
      purpose: "mobile_change",
      code,
      customerId: a.customerId,
      jobId: null,
    });
    if (isRefused(refused)) return refused;
    args.otp_id = a.otpId;
  } else if (!isSmsConfigured()) {
    args.no_sms = true;
  }
  return call(c, "change_mobile", args, requestKey);
}

// ---------------------------------------------------------------------------
// Rating and tracking link by SMS
// ---------------------------------------------------------------------------

async function sendLink(
  action: "rating_sms" | "tracking_sms",
  event: "rating_link" | "tracking_link",
  input: unknown,
): Promise<SmsOptionResult<{ sent: true }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = rec(input);
  if (!a || !isUuid(a.jobId) || !isUuid(a.requestKey)) return invalid();
  const base = smsLinkBase();
  if (!base) return { ok: false, errors: ["sms_link_unavailable"] };
  if (!(await canSend(event))) return { ok: false, errors: ["sms_unavailable"] };
  const r = await sendQueued(
    await call<QueuedSms>(c, action, {
      job_id: a.jobId,
      request_key: a.requestKey,
      link_base: base,
    }),
  );
  return r.ok ? { ok: true, data: { sent: true } } : r;
}

/** "Send rating link by SMS". */
export async function sendRatingSms(input: unknown): Promise<SmsOptionResult<{ sent: true }>> {
  return sendLink("rating_sms", "rating_link", input);
}

/** "Send tracking link by SMS". */
export async function sendTrackingSms(input: unknown): Promise<SmsOptionResult<{ sent: true }>> {
  return sendLink("tracking_sms", "tracking_link", input);
}

// ---------------------------------------------------------------------------
// The Owner's switches
// ---------------------------------------------------------------------------

export async function saveSmsSwitches(
  input: unknown,
  requestKey: string,
): Promise<SmsOptionResult<unknown>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!c.me.isOwner) return { ok: false, errors: ["not_allowed"] };
  const a = rec(input);
  const keys = ["ratingLinkBySms", "trackingLinkBySms", "mobileChangeCode"] as const;
  if (!a || keys.some((k) => typeof a[k] !== "boolean")) return invalid();
  return call(
    c,
    "save_settings",
    {
      is_rating_link_by_sms: a.ratingLinkBySms,
      is_tracking_link_by_sms: a.trackingLinkBySms,
      is_mobile_change_otp: a.mobileChangeCode,
    },
    requestKey,
  );
}
