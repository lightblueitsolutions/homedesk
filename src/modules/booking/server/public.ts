import "server-only";
import { linkAnswer } from "@/core/auth/link-read";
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
  type PhotoState,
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
  const answer = await serverKeyClient().rpc("booking_page", { p_code: code, p_ip: ip });
  const d = linkAnswer<PageData>("booking_page", answer);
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
): Promise<SessionInfo | { state: "failed" }> {
  if (!isSessionToken(token)) return { state: "expired" } as SessionInfo;
  const { data, error } = await serverKeyClient().rpc("booking_session_info", {
    p_token: token,
    p_ip: ip,
  });
  if (error || !data) return { state: "failed" };
  return data as SessionInfo;
}

export async function freeSlots(
  token: string | undefined,
  workspaceId: unknown,
  day: unknown,
): Promise<{ state: "open" | "expired" | "invalid" | "failed"; slots?: FreeSlot[] }> {
  if (!isSessionToken(token)) return { state: "expired" };
  if (!isUuid(workspaceId) || !isIsoDay(day)) return { state: "invalid" };
  const { data, error } = await serverKeyClient().rpc("booking_slots", {
    p_token: token,
    p_workspace_id: workspaceId,
    p_day: day,
  });
  if (error || !data) return { state: "failed" };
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

/**
 * Puts one photo on the request this session just made (DL-6420). The database says first whether and
 * where; only then is the photo read and cleaned. The private store takes it and the database writes
 * it down. When anything goes wrong the file is deleted and its place is free again (DL-6424); if
 * this server stops in between, the hourly clean-up does that.
 */
export async function addPhoto(
  token: string | undefined,
  ip: string | null,
  requestKey: string,
  read: () => Promise<Uint8Array | PhotoState>,
): Promise<PhotoState> {
  if (!isSessionToken(token)) return "expired";
  const db = serverKeyClient();
  const start = await db.rpc("booking_photo_start", {
    p_token: token,
    p_ip: ip,
    p_request_key: requestKey,
  });
  if (start.error || !start.data) return "failed";
  const place = start.data as { state: PhotoState; id: string; path: string };
  if (place.state !== "ok") return place.state;
  const store = db.storage.from("attachments");
  let sent = false;
  let state: PhotoState = "failed";
  try {
    const photo = await read();
    if (typeof photo === "string") state = photo;
    else {
      sent = true;
      const put = await store.upload(place.path, photo, {
        contentType: "image/jpeg",
        upsert: false,
      });
      if (!put.error) {
        const saved = await db.rpc("booking_photo_saved", {
          p_token: token,
          p_photo_id: place.id,
          p_size_bytes: photo.length,
        });
        if (!saved.error) state = (saved.data as { state: PhotoState }).state;
      }
    }
  } finally {
    if (state !== "ok") {
      // The photo may be on the order although the answer got lost. Without an answer here either, the
      // file stays, and the clean-up of the database deletes it if no order has it.
      const dropped = await db.rpc("booking_photo_dropped", {
        p_token: token,
        p_photo_id: place.id,
      });
      const now = (dropped.data as { state?: string } | null)?.state;
      if (now === "kept") state = "ok";
      else if (sent && now === "dropped") await store.remove([place.path]);
    }
  }
  return state;
}
