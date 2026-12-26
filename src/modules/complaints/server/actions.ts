"use server";

import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { userClient } from "@/core/auth/supabase";
import type { UploadTicket } from "@/modules/jobs/direct-upload";
import {
  COMPLAINT_PHOTO_EXTENSIONS,
  COMPLAINT_PHOTO_MAX_BYTES,
  COMPLAINT_STATUSES,
  LIST_VIEWS,
  PRIORITIES,
  complaintErrorKeys,
  hoursProblems,
  isUuid,
  type ComplaintDetail,
  type ComplaintList,
  type ComplaintsResult,
  type ListView,
  type Priority,
  type ComplaintStatus,
  type ComplaintOptions,
  type OrderPick,
} from "../model";
import { loadComplaint, loadComplaints, loadCustomerOrders, loadOptions } from "./data";
import { isRequestKey, keyedDoor, partKey } from "@/core/idempotency/server";

// Server actions for the complaint screens (Phase 3 section 10). Each one checks who is signed in
// and the shape of what the screen sent. Every change then goes through ONE server-only database
// call (complaints_action) that acts as the person's live session, checks every permission and rule
// again, and records the visitor address verified from the hosting platform's own headers (PR 5's
// one-call pattern). Reads run as the signed-in person (row level security).

type Ctx = { sessionId: string; ip: string | null };

async function ctx(): Promise<Ctx | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return null;
  const sessionId = await currentSessionId();
  if (!sessionId) return null;
  return { sessionId, ip: visitorIp(await headers()) };
}

const invalid = <T>(): ComplaintsResult<T> => ({ ok: false, errors: ["value_invalid"] });
const notSignedIn = <T>(): ComplaintsResult<T> => ({ ok: false, errors: ["not_signed_in"] });

async function door<T>(
  c: Ctx,
  action: string,
  args: Record<string, unknown>,
  requestKey?: unknown,
): Promise<ComplaintsResult<T>> {
  const { data, error } = await keyedDoor(
    "complaints_action",
    c.sessionId,
    c.ip,
    action,
    args,
    requestKey ?? (args as { request_key?: unknown }).request_key,
  );
  if (error) return { ok: false, errors: complaintErrorKeys(error) };
  return { ok: true, data: (data as { data: T }).data };
}

/** Optional text: undefined when absent, null when empty, false when not text or too long. */
const text = (v: unknown, max: number): string | null | undefined | false => {
  if (v === undefined) return undefined;
  if (v === null || v === "") return null;
  if (typeof v !== "string" || v.length > max) return false;
  return v.trim() || null;
};

// ---------------------------------------------------------------- reads

/** The list again, after a filter change or a refresh. */
export async function refreshComplaints(input: {
  view: ListView;
  mine: boolean;
  q: string;
  branchId: string;
}): Promise<ComplaintList | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff" || !input || typeof input !== "object") return null;
  const view = (LIST_VIEWS as readonly string[]).includes(input.view) ? input.view : "open";
  const q = typeof input.q === "string" ? input.q.slice(0, 80) : "";
  return loadComplaints(await userClient(), {
    view,
    mine: input.mine === true,
    q,
    branchId: isUuid(input.branchId) ? input.branchId : undefined,
  });
}

export async function refreshComplaint(id: string): Promise<ComplaintDetail | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff" || !isUuid(id)) return null;
  return loadComplaint(await userClient(), id);
}

/** Categories and people for a branch (the form changes branch). */
export async function optionsForBranch(branchId: string): Promise<ComplaintOptions | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff" || !isUuid(branchId)) return null;
  return loadOptions(await userClient(), branchId);
}

/** Customers matching what was typed (name or mobile), as the person's own session sees them. */
export async function searchCustomers(
  q: string,
): Promise<Array<{ id: string; name: string | null; mobile: string | null }>> {
  const me = await getAccess();
  if (!me || me.kind !== "staff" || typeof q !== "string") return [];
  const term = q.trim().slice(0, 40);
  if (term.length < 3) return [];
  // The customers module's own search: it leaves out merged-away and removed customers and applies
  // the person's customer rights.
  const { data } = await (await userClient()).rpc("find_customers", { p_query: term, p_limit: 8 });
  return (
    (data ?? []) as Array<{
      id: string;
      name: string | null;
      mobile: string | null;
      status: string;
    }>
  )
    .filter((r) => r.status === "active")
    .map((r) => ({ id: r.id, name: r.name, mobile: r.mobile }));
}

/** The chosen customer's orders, to say which one the complaint is about. */
export async function customerOrders(customerId: string): Promise<OrderPick[]> {
  const me = await getAccess();
  if (!me || me.kind !== "staff" || !isUuid(customerId)) return [];
  return loadCustomerOrders(await userClient(), customerId, me.branchIds);
}

// ---------------------------------------------------------------- changes

export interface NewComplaintInput {
  requestKey: string;
  customerId: string | null;
  branchId: string | null;
  jobId: string | null;
  ratingId: string | null;
  categoryId: string;
  priority: Priority;
  description: string;
  assignedStaffId: string | null;
}

export async function createComplaint(
  input: NewComplaintInput,
): Promise<ComplaintsResult<{ id: string; complaint_number: string }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!input || typeof input !== "object" || !isUuid(input.requestKey)) return invalid();
  const opt = (v: unknown) => (v === null || v === undefined || v === "" ? null : v);
  for (const v of [
    input.customerId,
    input.branchId,
    input.jobId,
    input.ratingId,
    input.assignedStaffId,
  ]) {
    if (opt(v) !== null && !isUuid(v)) return invalid();
  }
  const desc = text(input.description, 4000);
  if (desc === false) return { ok: false, errors: ["description_invalid"] };
  if (!isUuid(input.categoryId) || !(PRIORITIES as readonly string[]).includes(input.priority)) {
    return invalid();
  }
  return door(c, "create_complaint", {
    request_key: input.requestKey,
    customer_id: opt(input.customerId),
    branch_id: opt(input.branchId),
    job_id: opt(input.jobId),
    rating_id: opt(input.ratingId),
    category_id: input.categoryId,
    priority: input.priority,
    description: desc,
    assigned_staff_id: opt(input.assignedStaffId),
  });
}

export async function setComplaintStatus(
  complaintId: string,
  toStatus: ComplaintStatus,
  note: string,
  requestKey: string,
): Promise<ComplaintsResult<{ id: string }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const n = text(note, 4000);
  if (
    !isUuid(complaintId) ||
    !isUuid(requestKey) ||
    !(COMPLAINT_STATUSES as readonly string[]).includes(toStatus)
  ) {
    return invalid();
  }
  if (n === false) return { ok: false, errors: ["note_invalid"] };
  return door(c, "set_status", {
    complaint_id: complaintId,
    to_status: toStatus,
    note: n,
    request_key: requestKey,
  });
}

export async function addComplaintNote(
  complaintId: string,
  note: string,
  requestKey: string,
): Promise<ComplaintsResult<{ id: string }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const n = text(note, 4000);
  if (!isUuid(complaintId) || !isUuid(requestKey)) return invalid();
  if (n === false) return { ok: false, errors: ["note_invalid"] };
  return door(c, "add_note", { complaint_id: complaintId, note: n, request_key: requestKey });
}

export async function assignComplaint(
  complaintId: string,
  staffId: string,
  note: string,
  requestKey: string,
): Promise<ComplaintsResult<{ id: string }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const n = text(note, 4000);
  if (!isUuid(complaintId) || !isUuid(staffId) || !isUuid(requestKey)) return invalid();
  if (n === false) return { ok: false, errors: ["note_invalid"] };
  return door(c, "assign", {
    complaint_id: complaintId,
    staff_id: staffId,
    note: n,
    request_key: requestKey,
  });
}

export async function saveEscalationSettings(
  input: {
    toBmHours: number;
    toOwHours: number;
    isRedoIncentive: boolean;
    isRedoInvoiceNeeded: boolean;
    isRedoDriverPay: boolean;
  },
  requestKey: string,
): Promise<ComplaintsResult<{ id: string }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (
    !input ||
    typeof input.isRedoIncentive !== "boolean" ||
    typeof input.isRedoInvoiceNeeded !== "boolean" ||
    typeof input.isRedoDriverPay !== "boolean"
  ) {
    return invalid();
  }
  const problems = hoursProblems(input.toBmHours, input.toOwHours);
  if (problems.length) return { ok: false, errors: problems };
  return door(
    c,
    "save_settings",
    {
      to_bm_hours: input.toBmHours,
      to_ow_hours: input.toOwHours,
      is_redo_incentive: input.isRedoIncentive,
      is_redo_invoice_needed: input.isRedoInvoiceNeeded,
      is_redo_driver_pay: input.isRedoDriverPay,
    },
    requestKey,
  );
}

export async function saveComplaintCategory(
  input: {
    id: string | null;
    label: string;
    isActive: boolean;
    sortOrder: number;
  },
  requestKey: string,
): Promise<ComplaintsResult<{ id: string }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!input || typeof input.label !== "string" || typeof input.isActive !== "boolean") {
    return invalid();
  }
  if (input.id !== null && !isUuid(input.id)) return invalid();
  const label = input.label.trim();
  if (!label || label.length > 60) return { ok: false, errors: ["label_invalid"] };
  const sort = Number.isInteger(input.sortOrder) ? input.sortOrder : 0;
  return door(
    c,
    "save_category",
    {
      id: input.id,
      label,
      is_active: input.isActive,
      sort_order: Math.max(0, Math.min(32000, sort)),
    },
    requestKey,
  );
}

export async function createRedoVisit(
  jobId: string,
  reason: string,
  requestKey: string,
): Promise<ComplaintsResult<{ id: string; job_number: string }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!isUuid(jobId) || typeof reason !== "string") return invalid();
  const r = text(reason, 300);
  if (r === false) return { ok: false, errors: ["reason_invalid"] };
  return door(c, "create_redo", { job_id: jobId, reason: r }, requestKey);
}

// ---------------------------------------------------------------- photos (DL-1320 to DL-1327)
// Same design as the other files (DL-065): the database records the photo first through ONE
// server-only door (complaint_photos_action) that acts as the person's live session; only then does
// storage accept the upload, at that record's own random path in the complaint's folder, sent
// straight from the browser with a one-time ticket asked for as the signed-in person.

async function photoDoor<T>(
  c: Ctx,
  action: "add" | "remove",
  args: Record<string, unknown>,
  requestKey: unknown,
): Promise<ComplaintsResult<T>> {
  const { data, error } = await keyedDoor(
    "complaint_photos_action",
    c.sessionId,
    c.ip,
    action,
    args,
    requestKey,
  );
  if (error) return { ok: false, errors: complaintErrorKeys(error) };
  return { ok: true, data: (data as { data: T }).data };
}

/** Records a photo for a complaint and returns a one-time upload ticket for its own path. */
export async function prepareComplaintPhoto(
  input: unknown,
  requestKey: string,
): Promise<ComplaintsResult<UploadTicket>> {
  const me = await getAccess();
  const c = await ctx();
  if (!me || me.kind !== "staff" || !c) return notSignedIn();
  const a = input && typeof input === "object" ? (input as Record<string, unknown>) : {};
  const size = a.size;
  // The screen's shared upload helper names the record's owner "jobId"; here it is the complaint.
  if (!isUuid(a.jobId) || typeof size !== "number" || !Number.isInteger(size) || size <= 0)
    return invalid();
  if (size > COMPLAINT_PHOTO_MAX_BYTES) return { ok: false, errors: ["file_too_big"] };
  const mime = typeof a.mimeType === "string" ? a.mimeType : "";
  const ext = COMPLAINT_PHOTO_EXTENSIONS[mime];
  if (!ext) return { ok: false, errors: ["file_type_invalid"] };
  const name = typeof a.fileName === "string" ? a.fileName.trim().slice(0, 200) : "";
  const db = await userClient();
  const { data: complaint } = await db
    .from("complaints")
    .select("customer_id")
    .eq("id", a.jobId)
    .maybeSingle();
  if (!complaint) return { ok: false, errors: ["not_found"] };
  // A random name only: the original file name never reaches the stored path.
  if (!isRequestKey(requestKey)) return invalid();
  // The file name comes from the one-time key, so a repeated tap gets the same path as its first
  // answer (still random: the key is a random UUID made by the screen).
  const path = `${me.tenantId}/customers/${complaint.customer_id}/complaints/${a.jobId}/${partKey(requestKey, "file")}.${ext}`;
  const recorded = await photoDoor<{ id: string }>(
    c,
    "add",
    {
      complaint_id: a.jobId,
      storage_path: path,
      file_name: name || "photo",
      mime_type: mime,
      size_bytes: size,
    },
    requestKey,
  );
  if (!recorded.ok) return recorded;
  const signed = await db.storage.from("attachments").createSignedUploadUrl(path);
  if (signed.error || !signed.data) {
    await photoDoor(
      c,
      "remove",
      {
        attachment_id: recorded.data.id,
        reason: "Upload did not finish",
      },
      partKey(requestKey, "undo"),
    );
    return { ok: false, errors: ["failed"] };
  }
  return { ok: true, data: { attachmentId: recorded.data.id, path, token: signed.data.token } };
}

/** Clears away a photo whose file never reached storage. */
export async function abandonComplaintPhoto(
  attachmentId: unknown,
  requestKey: string,
): Promise<ComplaintsResult> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!isUuid(attachmentId)) return invalid();
  const r = await photoDoor(
    c,
    "remove",
    {
      attachment_id: attachmentId,
      reason: "Upload did not finish",
    },
    requestKey,
  );
  return r.ok ? { ok: true, data: undefined } : r;
}

/** Removes a photo with a reason (to the recycle bin). */
export async function removeComplaintPhoto(
  input: unknown,
  requestKey: string,
): Promise<ComplaintsResult> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = input && typeof input === "object" ? (input as Record<string, unknown>) : {};
  const reason = typeof a.reason === "string" ? a.reason.trim() : "";
  if (!isUuid(a.attachmentId)) return invalid();
  if (!reason || reason.length > 300) return { ok: false, errors: ["reason_required"] };
  const r = await photoDoor(c, "remove", { attachment_id: a.attachmentId, reason }, requestKey);
  return r.ok ? { ok: true, data: undefined } : r;
}

/** A 10-minute link to view one photo of this company. */
export async function complaintPhotoLink(storagePath: unknown): Promise<string | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff" || typeof storagePath !== "string") return null;
  if (storagePath.includes("..") || !storagePath.startsWith(`${me.tenantId}/customers/`))
    return null;
  const { data } = await (
    await userClient()
  ).storage
    .from("attachments")
    .createSignedUrl(storagePath, 600);
  return data?.signedUrl ?? null;
}
