"use server";

import type { SupabaseClient } from "@supabase/supabase-js";
import { can, getAccess, type StaffAccess } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import {
  CANCEL_REASONS,
  DEFER_REASONS,
  ORDER_SOURCES,
  errorKeysFrom,
  isUuid,
  parseTimeOfDay,
  type Board,
  type JobsResult,
} from "@/modules/jobs/model";
import { loadBoard } from "@/modules/jobs/server/data";

// Server actions for the jobs screens. Each one checks who is signed in, checks the shape of what
// the screen sent, then calls the database as that person. The database functions check every
// permission and rule again (Playbook 10.2); their refusals come back as language keys.

type Ctx = { me: StaffAccess; db: SupabaseClient };

async function ctx(): Promise<Ctx | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return null;
  return { me, db: await userClient() };
}

const refuse = <T>(...errors: Parameters<typeof errorKeysFrom>[0][]): JobsResult<T> => ({
  ok: false,
  errors: errors.length ? errors.flatMap((e) => errorKeysFrom(e)) : ["failed"],
});
const invalid = <T>(): JobsResult<T> => ({ ok: false, errors: ["value_invalid"] });
const notSignedIn = <T>(): JobsResult<T> => ({ ok: false, errors: ["not_signed_in"] });

async function call<T>(
  db: SupabaseClient,
  fn: string,
  args: Record<string, unknown>,
): Promise<JobsResult<T>> {
  const { data, error } = await db.rpc(fn, args);
  if (error) return refuse<T>(error);
  return { ok: true, data: data as T };
}

const asRecord = (v: unknown): Record<string, unknown> | null =>
  v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : null;
const str = (v: unknown, max: number): string | null =>
  typeof v === "string" && v.length <= max ? v : null;
const optStr = (v: unknown, max: number): string | null | undefined =>
  v === undefined || v === null || v === "" ? null : (str(v, max) ?? undefined);
const isDate = (v: unknown): v is string => typeof v === "string" && /^\d{4}-\d{2}-\d{2}$/.test(v);

// ---------------------------------------------------------------- reads

export async function refreshBoard(input: unknown): Promise<Board | null> {
  const c = await ctx();
  const a = asRecord(input);
  if (!c || !a || !isUuid(a.workspaceId)) return null;
  const branch = a.branchId === null || a.branchId === undefined ? null : a.branchId;
  if (branch !== null && !isUuid(branch)) return null;
  return loadBoard(c.db, a.workspaceId, branch);
}

/** The existing-customer card for a typed mobile (the customers module's own lookup). */
export async function lookupCustomer(mobile: unknown): Promise<unknown> {
  const c = await ctx();
  if (!c || typeof mobile !== "string" || !/^\+?[0-9]{6,15}$/.test(mobile)) return null;
  const { data, error } = await c.db.rpc("customer_by_mobile", { p_mobile: mobile });
  return error ? null : (data ?? null);
}

// ---------------------------------------------------------------- first entry

export interface EntryInput {
  branchId: string;
  workspaceIds: string[];
  mobile: string | null;
  isNumberPending: boolean;
  customerName: string | null;
  addressId: string | null;
  newAddress: {
    label: string;
    label_text: string | null;
    address_text: string;
    map_link: string | null;
    landmark: string | null;
    pin_code: string;
  } | null;
  isAtCustomerHome: boolean;
  orderSource: string;
  requestedOn: string | null;
  requestedWindow: string | null;
  needsText: string;
  isDeferred: boolean;
  deferReason: string | null;
  deferReasonText: string | null;
  deferOffer: string | null;
  callBackOn: string | null;
}

export type CreatedJobs = {
  customer_id: string;
  trip_id: string | null;
  jobs: Array<{ id: string; job_number: string; workspace_id: string; is_pending_lead: boolean }>;
};

export async function createEntry(input: unknown): Promise<JobsResult<CreatedJobs>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.branchId) || !Array.isArray(a.workspaceIds)) return invalid();
  if (!a.workspaceIds.every(isUuid) || a.workspaceIds.length > 10) return invalid();
  if (!ORDER_SOURCES.includes(a.orderSource as (typeof ORDER_SOURCES)[number])) return invalid();
  if (a.isDeferred && !DEFER_REASONS.includes(a.deferReason as (typeof DEFER_REASONS)[number]))
    return { ok: false, errors: ["defer_invalid"] };
  if (a.addressId !== null && a.addressId !== undefined && !isUuid(a.addressId)) return invalid();
  if (a.requestedOn !== null && a.requestedOn !== undefined && !isDate(a.requestedOn))
    return { ok: false, errors: ["date_invalid"] };
  if (a.callBackOn !== null && a.callBackOn !== undefined && !isDate(a.callBackOn))
    return { ok: false, errors: ["defer_invalid"] };
  const needs = str(a.needsText, 2000);
  if (needs === null) return invalid();
  const addr = asRecord(a.newAddress);

  return call<CreatedJobs>(c.db, "create_first_entry", {
    p_entry: {
      branch_id: a.branchId,
      workspace_ids: a.workspaceIds,
      mobile: optStr(a.mobile, 20) ?? null,
      is_number_pending: a.isNumberPending === true,
      customer_name: optStr(a.customerName, 120) ?? null,
      address_id: a.addressId ?? null,
      new_address: addr
        ? {
            label: str(addr.label, 20),
            label_text: optStr(addr.label_text, 40) ?? null,
            address_text: str(addr.address_text, 500),
            map_link: optStr(addr.map_link, 500) ?? null,
            landmark: optStr(addr.landmark, 120) ?? null,
            pin_code: str(addr.pin_code, 10),
          }
        : null,
      is_at_customer_home: a.isAtCustomerHome !== false,
      order_source: a.orderSource,
      requested_on: a.requestedOn ?? null,
      requested_window: optStr(a.requestedWindow, 80) ?? null,
      needs_text: needs,
      is_deferred: a.isDeferred === true,
      defer_reason: a.isDeferred ? a.deferReason : null,
      defer_reason_text: a.isDeferred ? (optStr(a.deferReasonText, 300) ?? null) : null,
      defer_offer: a.isDeferred ? (optStr(a.deferOffer, 300) ?? null) : null,
      call_back_on: a.isDeferred ? (a.callBackOn ?? null) : null,
    },
  });
}

export async function createQuickEntry(input: unknown): Promise<JobsResult<CreatedJobs>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.buttonId) || !isUuid(a.branchId)) return invalid();
  const pending = a.isNumberPending === true;
  const mobile = pending ? null : str(a.mobile, 20);
  if (!pending && !mobile) return { ok: false, errors: ["mobile_invalid"] };
  return call<CreatedJobs>(c.db, "create_quick_entry", {
    p_button_id: a.buttonId,
    p_branch_id: a.branchId,
    p_mobile: mobile,
    p_is_number_pending: pending,
    p_customer_name: optStr(a.customerName, 120) ?? null,
  });
}

// ---------------------------------------------------------------- stage actions

export async function confirmLead(jobId: unknown): Promise<JobsResult> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!isUuid(jobId)) return invalid();
  const r = await call<null>(c.db, "confirm_pending_lead", { p_job_id: jobId });
  return r.ok ? { ok: true, data: undefined } : r;
}

export async function moveStage(input: unknown): Promise<JobsResult> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.jobId) || !isUuid(a.stageId)) return invalid();
  const reason = optStr(a.reason, 300);
  if (reason === undefined) return invalid();
  const r = await call<null>(c.db, "move_job_stage", {
    p_job_id: a.jobId,
    p_to_stage_id: a.stageId,
    p_reason_text: reason,
  });
  return r.ok ? { ok: true, data: undefined } : r;
}

export async function cancelJob(input: unknown): Promise<JobsResult<"requested" | "cancelled">> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.jobId)) return invalid();
  if (!CANCEL_REASONS.includes(a.reason as (typeof CANCEL_REASONS)[number]))
    return { ok: false, errors: ["reason_required"] };
  const text = optStr(a.text, 300);
  if (text === undefined) return invalid();
  return call(c.db, "cancel_job", { p_job_id: a.jobId, p_reason: a.reason, p_reason_text: text });
}

export async function decideCancellation(input: unknown): Promise<JobsResult> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.jobId) || typeof a.approve !== "boolean") return invalid();
  const note = optStr(a.note, 300);
  if (note === undefined) return invalid();
  const r = await call<null>(c.db, "decide_cancellation", {
    p_job_id: a.jobId,
    p_approve: a.approve,
    p_note: note,
  });
  return r.ok ? { ok: true, data: undefined } : r;
}

export async function decideVerification(input: unknown): Promise<JobsResult> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.jobId) || typeof a.approve !== "boolean") return invalid();
  const note = optStr(a.note, 500);
  if (note === undefined) return invalid();
  const outcome = a.approve ? null : a.outcome;
  if (!a.approve && outcome !== "cancel" && outcome !== "back_to_new")
    return { ok: false, errors: ["outcome_invalid"] };
  const r = await call<null>(c.db, "decide_verification", {
    p_job_id: a.jobId,
    p_approve: a.approve,
    p_note: note,
    p_reject_outcome: outcome ?? "cancel",
  });
  return r.ok ? { ok: true, data: undefined } : r;
}

// ---------------------------------------------------------------- job details

export async function setJobMobile(input: unknown): Promise<JobsResult> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.jobId)) return invalid();
  const mobile = str(a.mobile, 20);
  if (!mobile) return { ok: false, errors: ["mobile_invalid"] };
  const r = await call<string>(c.db, "set_job_mobile", { p_job_id: a.jobId, p_mobile: mobile });
  return r.ok ? { ok: true, data: undefined } : r;
}

export async function setCustomValue(input: unknown): Promise<JobsResult> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.jobId) || !isUuid(a.fieldId)) return invalid();
  const v = a.value;
  if (!(v === null || ["string", "number", "boolean"].includes(typeof v))) return invalid();
  if (typeof v === "string" && v.length > 2000) return invalid();
  const reason = optStr(a.reason, 300);
  if (reason === undefined) return invalid();
  const r = await call<null>(c.db, "set_job_custom_value", {
    p_job_id: a.jobId,
    p_field_id: a.fieldId,
    p_value: v,
    p_reason: reason,
  });
  return r.ok ? { ok: true, data: undefined } : r;
}

const FILE_PURPOSES = ["job_photo", "verification_photo", "proof_of_delivery"] as const;
const MAX_FILE_BYTES = 10 * 1024 * 1024;

/**
 * Stores a photo in the job's own folder as the signed-in person (the storage rules check the
 * folder), then records it. The database checks the purpose, the person and the 5-photo limit.
 */
export async function uploadJobFile(form: FormData): Promise<JobsResult> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const jobId = form.get("jobId");
  const purpose = form.get("purpose");
  const file = form.get("file");
  if (!isUuid(jobId) || !FILE_PURPOSES.includes(purpose as (typeof FILE_PURPOSES)[number]))
    return invalid();
  if (!(file instanceof File) || file.size === 0 || file.size > MAX_FILE_BYTES) return invalid();
  if (!/^image\/(jpeg|png|webp|heic|heif)$/.test(file.type)) return invalid();

  const { data: job } = await c.db.from("jobs").select("customer_id").eq("id", jobId).maybeSingle();
  if (!job) return { ok: false, errors: ["not_found"] };
  const ext = file.type.split("/")[1] === "jpeg" ? "jpg" : file.type.split("/")[1];
  const path = `${c.me.tenantId}/customers/${job.customer_id}/jobs/${jobId}/${crypto.randomUUID()}.${ext}`;
  const up = await c.db.storage
    .from("attachments")
    .upload(path, file, { contentType: file.type, upsert: false });
  if (up.error) return { ok: false, errors: ["failed"] };
  const r = await call<string>(c.db, "add_job_attachment", {
    p_job_id: jobId,
    p_purpose: purpose,
    p_storage_path: path,
    p_file_name: file.name.slice(0, 200) || null,
    p_mime_type: file.type,
    p_size_bytes: file.size,
  });
  return r.ok ? { ok: true, data: undefined } : r;
}

/** A 10-minute link to view one of the job's files. */
export async function fileLink(storagePath: unknown): Promise<string | null> {
  const c = await ctx();
  if (!c || typeof storagePath !== "string" || storagePath.includes("..")) return null;
  if (!storagePath.startsWith(`${c.me.tenantId}/customers/`)) return null;
  const { data } = await c.db.storage.from("attachments").createSignedUrl(storagePath, 600);
  return data?.signedUrl ?? null;
}

export async function restoreBinItem(id: unknown): Promise<JobsResult> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!isUuid(id)) return invalid();
  const r = await call<null>(c.db, "restore_recycle_bin_item", { p_item_id: id });
  return r.ok ? { ok: true, data: undefined } : r;
}

// ---------------------------------------------------------------- company settings (Owner)

/**
 * The daily auto-cancel time (typed in any common format) and who may complete jobs. Only the
 * Owner may change company settings; the database's row rules check that again.
 */
export async function saveJobSettings(input: unknown): Promise<JobsResult<{ autoCancelAt: string }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!c.me.isOwner) return { ok: false, errors: ["not_allowed"] };
  const a = asRecord(input);
  if (!a || typeof a.autoCancelAt !== "string" || typeof a.isCompletionAssignedOnly !== "boolean")
    return invalid();
  const time = parseTimeOfDay(a.autoCancelAt);
  if (!time) return { ok: false, errors: ["value_invalid"] };
  const { error } = await c.db
    .from("tenant_settings")
    .update({ pending_auto_cancel_at: time, is_completion_assigned_only: a.isCompletionAssignedOnly })
    .eq("tenant_id", c.me.tenantId);
  if (error) return refuse(error);
  return { ok: true, data: { autoCancelAt: time } };
}

/** Whether the signed-in person may see the recycle bin (for the menu and the page). */
export async function canRestore(): Promise<boolean> {
  return can(await getAccess(), "jobs.restore_recycle_bin");
}
