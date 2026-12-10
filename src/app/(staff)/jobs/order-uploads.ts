"use server";

import { headers } from "next/headers";
import { getAccess, type StaffAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { userClient } from "@/core/auth/supabase";
import type { SupabaseClient } from "@supabase/supabase-js";
import { errorKeysFrom, isUuid, type JobsResult } from "@/modules/jobs/model";
import {
  ORDER_UPLOAD_EXTENSIONS,
  ORDER_UPLOAD_MAX_BYTES,
  maxBytesFor,
  type OrderUploads,
} from "@/modules/jobs/order-uploads";
import type { UploadTicket } from "@/modules/jobs/direct-upload";
import { isRequestKey, keyedDoor, partKey } from "@/core/idempotency/server";

// Order uploads (P1-M8, DL-400 to DL-409). Same design as the other job files (DL-065): the
// database records the file first, through ONE server-only door that acts as the person's live
// session and keeps the verified visitor address; only then does storage accept the upload, at
// that record's own random path in the order's folder, sent straight from the browser. The database checks the rule, the type, the
// limit and the person again; storage checks the tenant and the record.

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
  action: "add" | "remove",
  args: Record<string, unknown>,
  requestKey?: unknown,
): Promise<JobsResult<T>> {
  const { data, error } = await keyedDoor(
    "order_uploads_action",
    c.sessionId,
    c.ip,
    action,
    args,
    requestKey ?? (args as { request_key?: unknown }).request_key,
  );
  if (error) return { ok: false, errors: errorKeysFrom(error) };
  return { ok: true, data: (data as { data: T }).data };
}

/**
 * Records a photo or file for an order and returns a one-time upload ticket for its own path, asked
 * of storage as the signed-in person; the browser then sends the file straight to storage (review
 * of PR 36, B1: a file sent through the server was capped at 1 MB).
 */
export async function prepareOrderUpload(
  input: unknown,
  requestKey: string,
): Promise<JobsResult<UploadTicket>> {
  const c = await ctx();
  if (!c) return { ok: false, errors: ["not_signed_in"] };
  const a = input && typeof input === "object" ? (input as Record<string, unknown>) : {};
  const size = a.size;
  if (!isUuid(a.jobId) || typeof size !== "number" || !Number.isInteger(size) || size <= 0)
    return { ok: false, errors: ["value_invalid"] };
  if (size > ORDER_UPLOAD_MAX_BYTES) return { ok: false, errors: ["file_too_big"] };
  const mime = typeof a.mimeType === "string" ? a.mimeType : "";
  const ext = ORDER_UPLOAD_EXTENSIONS[mime];
  if (!ext) return { ok: false, errors: ["file_type_invalid"] };
  if (!isRequestKey(requestKey)) return { ok: false, errors: ["value_invalid"] };
  const name = typeof a.fileName === "string" ? a.fileName.trim().slice(0, 200) : "";

  const { data: job } = await c.db
    .from("jobs")
    .select("customer_id")
    .eq("id", a.jobId)
    .maybeSingle();
  if (!job) return { ok: false, errors: ["not_found"] };
  // The company's limits, checked here too before any ticket is asked for (DL-409); the database
  // checks them again when recording, and only a stored file of the recorded size ever counts.
  const { data: rule } = await c.db.rpc("order_uploads", { p_job_id: a.jobId });
  const u = rule as OrderUploads | null;
  if (!u || !u.is_on) return { ok: false, errors: ["upload_off"] };
  if (size > maxBytesFor(u.max_file_mb)) return { ok: false, errors: ["file_too_big"] };
  if (u.files.length >= u.max_files) return { ok: false, errors: ["upload_limit"] };
  // A random name only: the original file name never reaches the stored path.
  const path = `${c.me.tenantId}/customers/${job.customer_id}/jobs/${a.jobId}/${partKey(requestKey, "file")}.${ext}`;
  const recorded = await door<string>(
    c,
    "add",
    {
      job_id: a.jobId,
      storage_path: path,
      file_name: name || "file",
      mime_type: mime,
      size_bytes: size,
    },
    requestKey,
  );
  if (!recorded.ok) return recorded;
  // Signed as the person: storage grants the ticket only if its rules let them add this file.
  const signed = await c.db.storage.from("attachments").createSignedUploadUrl(path);
  if (signed.error || !signed.data) {
    await door(
      c,
      "remove",
      { attachment_id: recorded.data, reason: "Upload did not finish" },
      partKey(requestKey, "undo"),
    );
    return { ok: false, errors: ["failed"] };
  }
  return { ok: true, data: { attachmentId: recorded.data, path, token: signed.data.token } };
}

/** Clears away an order upload whose file never reached storage (the person who started it). */
export async function abandonOrderUpload(
  attachmentId: unknown,
  requestKey: string,
): Promise<JobsResult> {
  const c = await ctx();
  if (!c) return { ok: false, errors: ["not_signed_in"] };
  if (!isUuid(attachmentId)) return { ok: false, errors: ["value_invalid"] };
  return door(
    c,
    "remove",
    { attachment_id: attachmentId, reason: "Upload did not finish" },
    requestKey,
  );
}

/** Removes an order upload with a reason (to the recycle bin). */
export async function removeOrderFile(input: unknown, requestKey: string): Promise<JobsResult> {
  const c = await ctx();
  if (!c) return { ok: false, errors: ["not_signed_in"] };
  const a = input && typeof input === "object" ? (input as Record<string, unknown>) : {};
  const reason = typeof a.reason === "string" ? a.reason.trim() : "";
  if (!isUuid(a.attachmentId)) return { ok: false, errors: ["value_invalid"] };
  if (!reason || reason.length > 300) return { ok: false, errors: ["reason_required"] };
  return door(c, "remove", { attachment_id: a.attachmentId, reason }, requestKey);
}
