"use server";

import { headers } from "next/headers";
import type { SupabaseClient } from "@supabase/supabase-js";
import { getAccess, type StaffAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient, userClient } from "@/core/auth/supabase";
import { isRequestKey, partKey } from "@/core/idempotency/server";
import type { UploadTicket } from "@/modules/jobs/direct-upload";
import {
  BILL_PHOTO_EXTENSIONS,
  BILL_PHOTO_MAX_BYTES,
  errorKeysFrom,
  isUuid,
  parseAmount,
  type MoneyResult,
} from "@/modules/money/model";

// Photos of the bill (DL-5730). Same design as the order files (DL-400): the database records the
// file first, through the one money door, as the person's live session; only then does storage
// accept the upload, at that record's own random path. The database checks who may add it, the
// type, the size and the limit again.

type Ctx = { me: StaffAccess; db: SupabaseClient; sessionId: string; ip: string | null };

async function ctx(): Promise<Ctx | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return null;
  const sessionId = await currentSessionId();
  if (!sessionId) return null;
  return { me, db: await userClient(), sessionId, ip: visitorIp(await headers()) };
}

async function door<T>(
  c: Ctx,
  action: string,
  args: Record<string, unknown>,
): Promise<MoneyResult<T>> {
  const { data, error } = await serverKeyClient().rpc("money_action", {
    p_session_id: c.sessionId,
    p_ip: c.ip,
    p_action: action,
    p_args: args,
  });
  if (error) return { ok: false, errors: errorKeysFrom(error) };
  return { ok: true, data: (data as { data: T }).data };
}

const invalid = <T>(): MoneyResult<T> => ({ ok: false, errors: ["value_invalid"] });
const notSignedIn = <T>(): MoneyResult<T> => ({ ok: false, errors: ["not_signed_in"] });
const NOT_FINISHED = "Upload did not finish";

export async function prepareBillPhoto(
  input: unknown,
  requestKey: string,
): Promise<MoneyResult<UploadTicket>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = input && typeof input === "object" ? (input as Record<string, unknown>) : {};
  const size = a.size;
  if (!isUuid(a.jobId) || !isRequestKey(requestKey)) return invalid();
  if (typeof size !== "number" || !Number.isInteger(size) || size <= 0) return invalid();
  if (size > BILL_PHOTO_MAX_BYTES) return { ok: false, errors: ["file_too_big"] };
  const mime = typeof a.mimeType === "string" ? a.mimeType : "";
  const ext = Object.hasOwn(BILL_PHOTO_EXTENSIONS, mime) ? BILL_PHOTO_EXTENSIONS[mime] : undefined;
  if (!ext) return { ok: false, errors: ["file_type_invalid"] };
  const { data: job } = await c.db
    .from("jobs")
    .select("customer_id")
    .eq("id", a.jobId)
    .maybeSingle();
  if (!job) return { ok: false, errors: ["not_found"] };
  // A random name only; the same tap sent twice gives the same path, so it is one file.
  const path = `${c.me.tenantId}/customers/${job.customer_id}/jobs/${a.jobId}/${partKey(requestKey, "file")}.${ext}`;
  const recorded = await door<{ id: string }>(c, "add_bill_photo", {
    job_id: a.jobId,
    storage_path: path,
    file_name: typeof a.fileName === "string" ? a.fileName.trim().slice(0, 200) : "",
    mime_type: mime,
    size_bytes: size,
  });
  if (!recorded.ok) return recorded;
  // Signed as the person: storage grants the ticket only if its rules let them add this file.
  const signed = await c.db.storage.from("attachments").createSignedUploadUrl(path);
  if (signed.error || !signed.data) {
    await door(c, "remove_bill_photo", { attachment_id: recorded.data.id, reason: NOT_FINISHED });
    return { ok: false, errors: ["failed"] };
  }
  return { ok: true, data: { attachmentId: recorded.data.id, path, token: signed.data.token } };
}

/** Clears away a photo whose file never reached storage. */
export async function abandonBillPhoto(attachmentId: unknown): Promise<MoneyResult<unknown>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!isUuid(attachmentId)) return invalid();
  return door(c, "remove_bill_photo", { attachment_id: attachmentId, reason: NOT_FINISHED });
}

export async function removeBillPhoto(input: unknown): Promise<MoneyResult<unknown>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = input && typeof input === "object" ? (input as Record<string, unknown>) : {};
  const reason = typeof a.reason === "string" ? a.reason.trim() : "";
  if (!isUuid(a.attachmentId)) return invalid();
  if (!reason || reason.length > 300) return { ok: false, errors: ["reason_required"] };
  return door(c, "remove_bill_photo", { attachment_id: a.attachmentId, reason });
}

/** What the person's browser read on the photo: kept as a hint, refused while the check is off. */
export async function sendBillPhotoCheck(input: unknown): Promise<MoneyResult<unknown>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = input && typeof input === "object" ? (input as Record<string, unknown>) : {};
  if (!isUuid(a.attachmentId) || typeof a.numberSeen !== "boolean") return invalid();
  if (a.answer !== "matches" && a.answer !== "differs" && a.answer !== "unread") return invalid();
  const amount = typeof a.readAmount === "string" ? parseAmount(a.readAmount) : null;
  if (a.answer !== "unread" && !amount) return invalid();
  return door(c, "check_bill_photo", {
    attachment_id: a.attachmentId,
    answer: a.answer,
    read_amount: amount,
    number_seen: a.numberSeen,
  });
}

/**
 * The company's switch for the photo check (DL-5741): only the Super Admin, who saves it as
 * themselves. The database's row rules decide again and its activity log records the change.
 */
export async function saveBillPhotoCheck(isOn: unknown): Promise<MoneyResult<{ isOn: boolean }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!c.me.isOwner) return { ok: false, errors: ["not_allowed"] };
  if (typeof isOn !== "boolean") return invalid();
  const { data, error } = await c.db
    .from("tenant_settings")
    .update({ is_bill_photo_check_on: isOn })
    .eq("tenant_id", c.me.tenantId)
    .select("is_bill_photo_check_on");
  if (error) return { ok: false, errors: errorKeysFrom(error) };
  // The row rules hide a refused row instead of raising: no row means not allowed.
  if (!data?.length) return { ok: false, errors: ["not_allowed"] };
  return { ok: true, data: { isOn } };
}

/** Someone in the office has looked at a photo that differs from the bill. */
export async function markBillPhotoSeen(attachmentId: unknown): Promise<MoneyResult<unknown>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!isUuid(attachmentId)) return invalid();
  return door(c, "bill_photo_looked_at", { attachment_id: attachmentId });
}
