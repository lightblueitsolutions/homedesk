import "server-only";
import { serverKeyClient } from "@/core/auth/supabase";
import { deliverAndStrip, type QueuedSms } from "@/modules/sms/server/deliver";
import { isSmsConfigured } from "@/modules/sms/server/gateway";
import {
  isBookingCode,
  isIsoDay,
  isSessionToken,
  isUuid,
  type BookingRequest,
  type FreeSlot,
  type PageState,
  type PublicView,
  type SendState,
  type SessionInfo,
  type SubmitState,
  type VerifyState,
} from "../model";

// The customer's side of the booking link (DL-1441, DL-1450). Nobody is signed in: the server asks
// server-only database functions with the server key, passing the verified visitor address so the
// database can count and lock out abuse. The browser never sees a number, a code or a table.

/** The session cookie: httpOnly, sent only to this link's own API routes, 30 minutes. */
export const SESSION_COOKIE = "hd_book";
export const sessionCookieOptions = (code: string) => ({
  httpOnly: true,
  sameSite: "strict" as const,
  secure: process.env.NODE_ENV === "production",
  path: `/api/b/${code}`,
  maxAge: 30 * 60,
});

type PageData = { state: PageState } & Partial<PublicView>;

/**
 * Whether the page can offer a code. Without the SMS gateway set up on the server, or when the
 * database says no SMS can go (no credits, no registered text, country), the page shows "Please
 * call the branch" instead (section 9.1 step 2).
 */
export async function loadBookingPage(code: string, ip: string | null): Promise<PageData> {
  if (!isBookingCode(code)) return { state: "not_found" };
  const { data, error } = await serverKeyClient().rpc("booking_page", { p_code: code, p_ip: ip });
  if (error || !data) return { state: "not_found" };
  const d = data as PageData;
  return { ...d, sms_ready: Boolean(d.sms_ready) && isSmsConfigured() };
}

/** Sends a one-time code. A filled hidden field (a bot) gets a "sent" with nothing sent. */
export async function sendCode(
  code: string,
  ip: string | null,
  body: Record<string, unknown>,
  cleanMobile: string | null,
): Promise<{ state: SendState; otpId?: string }> {
  if (typeof body.website === "string" && body.website !== "") {
    return { state: "sent", otpId: crypto.randomUUID() };
  }
  if (!cleanMobile) return { state: "mobile_invalid" };
  if (!isUuid(body.request_key)) return { state: "invalid" };
  // No gateway on this server: nothing is queued and no credit is taken.
  if (!isSmsConfigured()) return { state: "call_branch" };
  const { data, error } = await serverKeyClient().rpc("booking_send_code", {
    p_code: code,
    p_ip: ip,
    p_mobile: cleanMobile,
    p_request_key: body.request_key,
  });
  if (error || !data) return { state: "failed" };
  const d = data as QueuedSms & { state: SendState; otp_id?: string };
  if (d.state !== "sent") return { state: d.state };
  const { sms, answer } = await deliverAndStrip(d);
  // The gateway refused (its credit comes back in the database): the customer calls the branch.
  if (sms && !sms.sent) return { state: "call_branch" };
  return { state: "sent", otpId: (answer as { otp_id?: string }).otp_id };
}

/**
 * Checks the typed code in its own call (PR 57's rule: the try counts for good), and only when it
 * is right, uses it in a second call that opens the 30-minute session. Returns the token for the
 * cookie (never to the page).
 */
export async function verifyCode(
  code: string,
  ip: string | null,
  otpId: unknown,
  typed: string | null,
): Promise<{ state: VerifyState; token?: string }> {
  if (!isUuid(otpId) || !typed) return { state: "invalid" };
  const db = serverKeyClient();
  const v = await db.rpc("booking_verify", {
    p_code: code,
    p_ip: ip,
    p_otp_id: otpId,
    p_typed: typed,
  });
  if (v.error || !v.data) return { state: "failed" };
  const state = (v.data as { state: VerifyState }).state;
  if (state !== "ok") return { state };
  const s = await db.rpc("booking_open_session", { p_code: code, p_ip: ip, p_otp_id: otpId });
  if (s.error || !s.data) return { state: "failed" };
  const d = s.data as { state: string; token?: string };
  if (d.state !== "ok" || !isSessionToken(d.token)) return { state: "expired" };
  return { state: "ok", token: d.token };
}

export async function sessionInfo(
  token: string | undefined,
  ip: string | null,
): Promise<SessionInfo> {
  if (!isSessionToken(token)) return { state: "expired" } as SessionInfo;
  const { data, error } = await serverKeyClient().rpc("booking_session_info", {
    p_token: token,
    p_ip: ip,
  });
  if (error || !data) return { state: "expired" } as SessionInfo;
  return data as SessionInfo;
}

export async function freeSlots(
  token: string | undefined,
  workspaceId: unknown,
  day: unknown,
): Promise<{ state: "open" | "expired" | "invalid"; slots?: FreeSlot[] }> {
  if (!isSessionToken(token)) return { state: "expired" };
  if (!isUuid(workspaceId) || !isIsoDay(day)) return { state: "invalid" };
  const { data, error } = await serverKeyClient().rpc("booking_slots", {
    p_token: token,
    p_workspace_id: workspaceId,
    p_day: day,
  });
  if (error || !data) return { state: "expired" };
  return data as { state: "open" | "expired"; slots?: FreeSlot[] };
}

export async function submitRequest(
  token: string | undefined,
  ip: string | null,
  request: BookingRequest,
): Promise<{
  state: SubmitState;
  job_number?: string;
  requested_on?: string;
  slot?: string | null;
}> {
  if (!isSessionToken(token)) return { state: "expired" };
  const { data, error } = await serverKeyClient().rpc("booking_submit", {
    p_token: token,
    p_ip: ip,
    p_request: request,
  });
  if (error || !data) return { state: "failed" };
  return data as {
    state: SubmitState;
    job_number?: string;
    requested_on?: string;
    slot?: string | null;
  };
}
