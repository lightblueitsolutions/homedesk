"use server";

import { headers } from "next/headers";
import { getAccess, type StaffAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient, userClient } from "@/core/auth/supabase";
import type { SupabaseClient } from "@supabase/supabase-js";
import { errorKeysFrom, isUuid, type JobsResult } from "@/modules/jobs/model";
import { ORDER_UPLOAD_EXTENSIONS, ORDER_UPLOAD_MAX_BYTES } from "@/modules/jobs/order-uploads";

// Order uploads (P1-M8, DL-400 to DL-409). Same design as the other job files (DL-065): the
// database records the file first, through ONE server-only door that acts as the person's live
// session and keeps the verified visitor address; only then does storage accept the upload, at
// that record's own random path in the order's folder. The database checks the rule, the type, the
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
): Promise<JobsResult<T>> {
  const { data, error } = await serverKeyClient().rpc("order_uploads_action", {
    p_session_id: c.sessionId,
    p_ip: c.ip,
    p_action: action,
    p_args: args,
  });
  if (error) return { ok: false, errors: errorKeysFrom(error) };
  return { ok: true, data: (data as { data: T }).data };
}

/** Adds a photo or file to an order (form fields: jobId, file). */
export async function uploadOrderFile(form: FormData): Promise<JobsResult> {
  const c = await ctx();
  if (!c) return { ok: false, errors: ["not_signed_in"] };
  const jobId = form.get("jobId");
  const file = form.get("file");
  if (!isUuid(jobId) || !(file instanceof File) || file.size === 0)
    return { ok: false, errors: ["value_invalid"] };
  if (file.size > ORDER_UPLOAD_MAX_BYTES) return { ok: false, errors: ["file_too_big"] };
  const ext = ORDER_UPLOAD_EXTENSIONS[file.type];
  if (!ext) return { ok: false, errors: ["file_type_invalid"] };

  const { data: job } = await c.db.from("jobs").select("customer_id").eq("id", jobId).maybeSingle();
  if (!job) return { ok: false, errors: ["not_found"] };
  // A random name only: the original file name never reaches the stored path.
  const path = `${c.me.tenantId}/customers/${job.customer_id}/jobs/${jobId}/${crypto.randomUUID()}.${ext}`;
  const recorded = await door<string>(c, "add", {
    job_id: jobId,
    storage_path: path,
    file_name: file.name.trim().slice(0, 200) || "file",
    mime_type: file.type,
    size_bytes: file.size,
  });
  if (!recorded.ok) return recorded;
  const up = await c.db.storage
    .from("attachments")
    .upload(path, file, { contentType: file.type, upsert: false });
  if (up.error) {
    // Storage does not hold the file, so the person who started it may always tidy it away.
    await door(c, "remove", { attachment_id: recorded.data, reason: "Upload did not finish" });
    return { ok: false, errors: ["failed"] };
  }
  return { ok: true, data: undefined };
}

/** Removes an order upload with a reason (to the recycle bin). */
export async function removeOrderFile(input: unknown): Promise<JobsResult> {
  const c = await ctx();
  if (!c) return { ok: false, errors: ["not_signed_in"] };
  const a = input && typeof input === "object" ? (input as Record<string, unknown>) : {};
  const reason = typeof a.reason === "string" ? a.reason.trim() : "";
  if (!isUuid(a.attachmentId)) return { ok: false, errors: ["value_invalid"] };
  if (!reason || reason.length > 300) return { ok: false, errors: ["reason_required"] };
  return door(c, "remove", { attachment_id: a.attachmentId, reason });
}
