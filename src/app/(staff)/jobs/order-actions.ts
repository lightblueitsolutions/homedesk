"use server";

import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { errorKeysFrom, isUuid, type JobsResult } from "@/modules/jobs/model";
import { keyedDoor } from "@/core/idempotency/server";

// The order page's own actions (M4B, DL-5901..5906): staff notes, and taking a wrong photo off an
// order. Same design as the other order actions: one server-only door that acts as the person's
// live session and checks every rule again in the database.

async function act<T>(
  action: "add_note" | "remove_note" | "remove_file",
  args: Record<string, unknown>,
  requestKey: string,
): Promise<JobsResult<T>> {
  const me = await getAccess();
  const sessionId = me && me.kind === "staff" ? await currentSessionId() : null;
  if (!sessionId) return { ok: false, errors: ["not_signed_in"] };
  const { data, error } = await keyedDoor(
    "order_action",
    sessionId,
    visitorIp(await headers()),
    action,
    args,
    requestKey,
  );
  if (error) return { ok: false, errors: errorKeysFrom(error) };
  return { ok: true, data: (data as { data: T }).data };
}

const record = (v: unknown) => (v && typeof v === "object" ? (v as Record<string, unknown>) : {});
const text = (v: unknown) => (typeof v === "string" ? v.trim() : "");

export async function addJobNote(input: unknown, requestKey: string): Promise<JobsResult<string>> {
  const a = record(input);
  if (!isUuid(a.jobId)) return { ok: false, errors: ["value_invalid"] };
  const body = text(a.body);
  if (!body) return { ok: false, errors: ["note_required"] };
  if (body.length > 1000) return { ok: false, errors: ["note_too_long"] };
  return act("add_note", { job_id: a.jobId, body }, requestKey);
}

export async function removeJobNote(input: unknown, requestKey: string): Promise<JobsResult<null>> {
  const a = record(input);
  const reason = text(a.reason);
  if (!isUuid(a.noteId)) return { ok: false, errors: ["value_invalid"] };
  if (!reason || reason.length > 300) return { ok: false, errors: ["reason_required"] };
  return act("remove_note", { note_id: a.noteId, reason }, requestKey);
}

/** Takes an order photo, verification photo or proof off the order (to the recycle bin). */
export async function removeJobFile(input: unknown, requestKey: string): Promise<JobsResult<null>> {
  const a = record(input);
  const reason = text(a.reason);
  if (!isUuid(a.attachmentId)) return { ok: false, errors: ["value_invalid"] };
  if (!reason || reason.length > 300) return { ok: false, errors: ["reason_required"] };
  return act("remove_file", { attachment_id: a.attachmentId, reason }, requestKey);
}
