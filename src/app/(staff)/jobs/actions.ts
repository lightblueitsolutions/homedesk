"use server";

import type { SupabaseClient } from "@supabase/supabase-js";
import { getAccess, type StaffAccess } from "@/core/auth/access";
import { headers } from "next/headers";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { userClient } from "@/core/auth/supabase";
import {
  CANCEL_REASONS,
  DEFER_REASONS,
  LOCATION_KINDS,
  ORDER_SOURCES,
  duplicatesFrom,
  errorKeysFrom,
  isUuid,
  parseTimeOfDay,
  type Board,
  type CancelCategory,
  type JobsResult,
  type LocationKind,
  type Person,
} from "@/modules/jobs/model";
import { loadBoard } from "@/modules/jobs/server/data";
import { heldUpBy } from "@/modules/jobs/trip";
import { isAlreadyStored, type UploadTicket } from "@/modules/jobs/direct-upload";
import { expandShortMapLink, isMapLink } from "@/modules/customers/lib/mapLink";
import { isRequestKey, keyedDoor, keyedRpc, keyedWrite, partKey } from "@/core/idempotency/server";

// Server actions for the jobs screens. Each one checks who is signed in and the shape of what the
// screen sent. Every change then goes through ONE server-only database call (jobs_action) that acts
// as the person's live session and records the visitor's internet address, verified from the
// hosting platform's own headers, so the activity log keeps the real address (same design as PR 5's
// access_action). The database checks every permission and rule again (Playbook 10.2); its
// refusals come back as language keys. Reads run as the signed-in person (row level security).

type Ctx = { me: StaffAccess; db: SupabaseClient; sessionId: string; ip: string | null };

async function ctx(): Promise<Ctx | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return null;
  const sessionId = await currentSessionId();
  if (!sessionId) return null;
  return { me, db: await userClient(), sessionId, ip: visitorIp(await headers()) };
}

const refuse = <T>(...errors: Parameters<typeof errorKeysFrom>[0][]): JobsResult<T> => ({
  ok: false,
  errors: errors.length ? errors.flatMap((e) => errorKeysFrom(e)) : ["failed"],
});
const heldUp = (e: Parameters<typeof heldUpBy>[0]) => {
  const other = heldUpBy(e);
  return other ? { heldUpBy: other } : {};
};
const invalid = <T>(): JobsResult<T> => ({ ok: false, errors: ["value_invalid"] });
const notSignedIn = <T>(): JobsResult<T> => ({ ok: false, errors: ["not_signed_in"] });

/** One job change through the server-only door, as the person, with their verified address. */
async function call<T>(
  c: Ctx,
  action: string,
  args: Record<string, unknown>,
  requestKey?: unknown,
): Promise<JobsResult<T>> {
  const named = Object.fromEntries(Object.entries(args).map(([k, v]) => [k.replace(/^p_/, ""), v]));
  const { data, error } = await keyedDoor(
    "jobs_action",
    c.sessionId,
    c.ip,
    action,
    named,
    requestKey ?? (named as { request_key?: unknown }).request_key,
  );
  if (error) {
    const duplicates = duplicatesFrom(error);
    return duplicates
      ? { ok: false, errors: ["duplicate_open_job"], duplicates }
      : { ...refuse<T>(error), ...heldUp(error) };
  }
  return { ok: true, data: (data as { data: T }).data };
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
    /** Standard 12.5 parts from the shared address form. */
    address_line1: string;
    address_line2: string | null;
    address_line3: string | null;
    city: string;
    state_code: string | null;
    country_code: string;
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
  /** Given when staff continue past the duplicate warning. */
  duplicateReason?: string | null;
  /** Someone listed under the number, or a new person's name (DL-320). Neither: the holder. */
  personId?: string | null;
  personName?: string | null;
  personRelation?: string | null;
  /** How the location came, and the Google Maps link when it came as one (DL-321). */
  locationKind: LocationKind;
  locationLink?: string | null;
}

export type CreatedJobs = {
  customer_id: string;
  trip_id: string | null;
  jobs: Array<{ id: string; job_number: string; workspace_id: string; is_pending_lead: boolean }>;
};

export async function createEntry(
  input: unknown,
  requestKey: string,
): Promise<JobsResult<CreatedJobs>> {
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
  if (!LOCATION_KINDS.includes(a.locationKind as LocationKind))
    return { ok: false, errors: ["location_required"] };
  if (a.personId !== null && a.personId !== undefined && !isUuid(a.personId)) return invalid();
  const link = a.locationKind === "map_link" ? await mapLinkFrom(a.locationLink) : null;
  if (link === undefined) return { ok: false, errors: ["location_link_invalid"] };

  return call<CreatedJobs>(
    c,
    "create_first_entry",
    {
      p_entry: {
        branch_id: a.branchId,
        workspace_ids: a.workspaceIds,
        mobile: optStr(a.mobile, 20) ?? null,
        is_number_pending: a.isNumberPending === true,
        customer_name: optStr(a.customerName, 120) ?? null,
        address_id: a.addressId ?? null,
        // The new address keeps the link given for this entry (DL-321).
        new_address: addr ? addressColumns(addr, link ?? null) : null,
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
        duplicate_reason: optStr(a.duplicateReason, 300) ?? null,
        person_id: a.personId ?? null,
        person_name: optStr(a.personName, 120) ?? null,
        person_relation: optStr(a.personRelation, 40) ?? null,
        location_kind: a.locationKind,
        location_link: link,
      },
    },
    requestKey,
  );
}

/** A new address as the database takes it. */
const addressColumns = (addr: Record<string, unknown>, mapLink: string | null) => ({
  label: str(addr.label, 20),
  label_text: optStr(addr.label_text, 40) ?? null,
  address_line1: str(addr.address_line1, 500),
  address_line2: optStr(addr.address_line2, 120) ?? null,
  address_line3: optStr(addr.address_line3, 120) ?? null,
  city: str(addr.city, 80),
  state_code: optStr(addr.state_code, 80) ?? null,
  country_code: str(addr.country_code, 2),
  map_link: mapLink,
  landmark: optStr(addr.landmark, 120) ?? null,
  pin_code: str(addr.pin_code, 10),
});

/**
 * A Google Maps link as typed, with a short maps.app.goo.gl link turned into the full link that
 * carries the coordinates (DL-060; the database reads them from it). Empty gives null (the saved
 * address's link is then used); anything that is not a Google Maps link gives undefined.
 */
async function mapLinkFrom(v: unknown): Promise<string | null | undefined> {
  if (v === null || v === undefined || v === "") return null;
  if (typeof v !== "string" || v.length > 2000) return undefined;
  const typed = v.trim();
  if (!isMapLink(typed)) return undefined;
  return (await expandShortMapLink(typed)) ?? typed;
}

/** The people listed under a customer's number (row level security: as the person sees them). */
export async function listPeople(customerId: unknown): Promise<Person[]> {
  const c = await ctx();
  if (!c || !isUuid(customerId)) return [];
  const { data } = await c.db
    .from("customer_people")
    .select("id, name, relation")
    .eq("customer_id", customerId)
    .eq("is_active", true)
    .is("erased_at", null)
    .order("created_at");
  return ((data ?? []) as Person[]).slice(0, 50);
}

/** The company's cancel reasons, in their order (the screens offer only those in use). */
export async function listCancelCategories(): Promise<CancelCategory[]> {
  const c = await ctx();
  if (!c) return [];
  const { data } = await c.db
    .from("job_cancel_categories")
    .select("id, name, is_text_required, is_active, sort_order")
    .order("sort_order")
    .order("name");
  return (data ?? []) as CancelCategory[];
}

/** A pending lead's location, during the call, before it is accepted (DL-321). */
export async function setLeadLocation(input: unknown, requestKey: string): Promise<JobsResult> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.jobId) || !LOCATION_KINDS.includes(a.kind as LocationKind)) return invalid();
  const link = a.kind === "map_link" ? await mapLinkFrom(a.link) : null;
  if (link === undefined || (a.kind === "map_link" && !link))
    return { ok: false, errors: ["location_link_invalid"] };
  const r = await call<null>(
    c,
    "set_lead_location",
    {
      p_job_id: a.jobId,
      p_kind: a.kind,
      p_link: link,
    },
    requestKey,
  );
  return r.ok ? { ok: true, data: undefined } : r;
}

/** Cancels a job or a pending lead with one of the company's reasons (DL-322). */
export async function cancelWithCategory(
  input: unknown,
  requestKey: string,
): Promise<JobsResult<"requested" | "cancelled">> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.jobId)) return invalid();
  if (!isUuid(a.categoryId)) return { ok: false, errors: ["reason_required"] };
  const text = optStr(a.text, 300);
  if (text === undefined) return invalid();
  return call(
    c,
    "cancel_job_category",
    {
      p_job_id: a.jobId,
      p_category_id: a.categoryId,
      p_reason_text: text,
    },
    requestKey,
  );
}

export async function createQuickEntry(
  input: unknown,
  requestKey: string,
): Promise<JobsResult<CreatedJobs>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.buttonId) || !isUuid(a.branchId)) return invalid();
  const pending = a.isNumberPending === true;
  const mobile = pending ? null : str(a.mobile, 20);
  if (!pending && !mobile) return { ok: false, errors: ["mobile_invalid"] };
  return call<CreatedJobs>(
    c,
    "create_quick_entry",
    {
      p_button_id: a.buttonId,
      p_branch_id: a.branchId,
      p_mobile: mobile,
      p_is_number_pending: pending,
      p_customer_name: optStr(a.customerName, 120) ?? null,
      p_duplicate_reason: optStr(a.duplicateReason, 300) ?? null,
    },
    requestKey,
  );
}

// ---------------------------------------------------------------- stage actions

export async function confirmLead(jobId: unknown, requestKey: string): Promise<JobsResult> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!isUuid(jobId)) return invalid();
  const r = await call<null>(c, "confirm_pending_lead", { p_job_id: jobId }, requestKey);
  return r.ok ? { ok: true, data: undefined } : r;
}

export async function moveStage(input: unknown, requestKey: string): Promise<JobsResult> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.jobId) || !isUuid(a.stageId)) return invalid();
  const reason = optStr(a.reason, 300);
  if (reason === undefined) return invalid();
  const r = await call<null>(
    c,
    "move_job_stage",
    {
      p_job_id: a.jobId,
      p_stage_id: a.stageId,
      p_reason_text: reason,
    },
    requestKey,
  );
  return r.ok ? { ok: true, data: undefined } : r;
}

export async function cancelJob(
  input: unknown,
  requestKey: string,
): Promise<JobsResult<"requested" | "cancelled">> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.jobId)) return invalid();
  if (!CANCEL_REASONS.includes(a.reason as (typeof CANCEL_REASONS)[number]))
    return { ok: false, errors: ["reason_required"] };
  const text = optStr(a.text, 300);
  if (text === undefined) return invalid();
  return call(
    c,
    "cancel_job",
    { p_job_id: a.jobId, p_reason: a.reason, p_reason_text: text },
    requestKey,
  );
}

export async function decideCancellation(input: unknown, requestKey: string): Promise<JobsResult> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.jobId) || typeof a.approve !== "boolean") return invalid();
  const note = optStr(a.note, 300);
  if (note === undefined) return invalid();
  const r = await call<null>(
    c,
    "decide_cancellation",
    {
      p_job_id: a.jobId,
      p_approve: a.approve,
      p_note: note,
    },
    requestKey,
  );
  return r.ok ? { ok: true, data: undefined } : r;
}

export async function decideVerification(input: unknown, requestKey: string): Promise<JobsResult> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.jobId) || typeof a.approve !== "boolean") return invalid();
  const note = optStr(a.note, 500);
  if (note === undefined) return invalid();
  const outcome = a.approve ? null : a.outcome;
  if (!a.approve && outcome !== "cancel" && outcome !== "back_to_new")
    return { ok: false, errors: ["outcome_invalid"] };
  const r = await call<null>(
    c,
    "decide_verification",
    {
      p_job_id: a.jobId,
      p_approve: a.approve,
      p_note: note,
      p_reject_outcome: outcome ?? "cancel",
    },
    requestKey,
  );
  return r.ok ? { ok: true, data: undefined } : r;
}

// ---------------------------------------------------------------- job details

export async function setJobMobile(input: unknown, requestKey: string): Promise<JobsResult> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.jobId)) return invalid();
  const mobile = str(a.mobile, 20);
  if (!mobile) return { ok: false, errors: ["mobile_invalid"] };
  const r = await call<string>(
    c,
    "set_job_mobile",
    { p_job_id: a.jobId, p_mobile: mobile },
    requestKey,
  );
  return r.ok ? { ok: true, data: undefined } : r;
}

/** Fills in or corrects what an order asks for (DL-5419): only the parts that were sent change. */
export async function updateJobRequest(input: unknown, requestKey: string): Promise<JobsResult> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.jobId)) return invalid();
  const patch: Record<string, unknown> = {};
  if (a.needsText !== undefined) {
    const needs = str(a.needsText, 2000);
    if (needs === null) return invalid();
    patch.needs_text = needs;
  }
  if (a.requestedOn !== undefined) {
    if (!isDate(a.requestedOn)) return { ok: false, errors: ["date_invalid"] };
    patch.requested_on = a.requestedOn;
  }
  if (a.window !== undefined) {
    const window = optStr(a.window, 80);
    if (window === undefined) return invalid();
    patch.requested_window = window;
  }
  if (a.newAddress !== undefined) {
    const addr = asRecord(a.newAddress);
    if (!addr) return invalid();
    const link = await mapLinkFrom(addr.map_link);
    if (link === undefined) return { ok: false, errors: ["location_link_invalid"] };
    patch.new_address = addressColumns(addr, link);
  } else if (a.addressId !== undefined) {
    if (!isUuid(a.addressId)) return invalid();
    patch.address_id = a.addressId;
  }
  if (!Object.keys(patch).length) return invalid();
  // What the window showed: the database refuses a part that somebody else changed since.
  const seen = asRecord(a.seen);
  if (
    !seen ||
    typeof seen.needs !== "string" ||
    !isDate(seen.on) ||
    !(seen.window === null || typeof seen.window === "string") ||
    !(seen.addressId === null || isUuid(seen.addressId)) ||
    !(seen.landmark === null || typeof seen.landmark === "string")
  )
    return invalid();
  patch.seen = {
    needs_text: seen.needs,
    requested_on: seen.on,
    requested_window: seen.window,
    address_id: seen.addressId,
    landmark: seen.landmark,
  };
  return call(c, "update_job_request", { p_job_id: a.jobId, p_patch: patch }, requestKey);
}

export async function setCustomValue(input: unknown, requestKey: string): Promise<JobsResult> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.jobId) || !isUuid(a.fieldId)) return invalid();
  const v = a.value;
  if (!(v === null || ["string", "number", "boolean"].includes(typeof v))) return invalid();
  if (typeof v === "string" && v.length > 2000) return invalid();
  const reason = optStr(a.reason, 300);
  if (reason === undefined) return invalid();
  const r = await call<null>(
    c,
    "set_job_custom_value",
    {
      p_job_id: a.jobId,
      p_field_id: a.fieldId,
      p_value: v,
      p_reason: reason,
    },
    requestKey,
  );
  return r.ok ? { ok: true, data: undefined } : r;
}

const FILE_PURPOSES = ["job_photo", "verification_photo", "proof_of_delivery"] as const;
const MAX_FILE_BYTES = 5 * 1024 * 1024;
const EXTENSIONS: Record<string, string> = {
  "image/jpeg": "jpg",
  "image/png": "png",
  "image/webp": "webp",
  "image/heic": "heic",
  "image/heif": "heif",
};

/**
 * Adds a photo to a job, the same way customer photos work (DL-065): the database records the file
 * first (checking the purpose, the person and the 5-photo limit). The server then asks storage, as
 * the signed-in person, for a one-time upload ticket for that record's own random path, and the
 * browser sends the file straight to storage (review of PR 36, B1: a file sent through the server
 * was capped at 1 MB). If the upload fails, the browser calls abandonJobFile.
 */
export async function prepareJobFile(
  input: unknown,
  requestKey: string,
): Promise<JobsResult<UploadTicket>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (
    !a ||
    !isUuid(a.jobId) ||
    !FILE_PURPOSES.includes(a.purpose as (typeof FILE_PURPOSES)[number])
  )
    return invalid();
  const size = a.size;
  if (typeof size !== "number" || !Number.isInteger(size) || size <= 0 || size > MAX_FILE_BYTES)
    return invalid();
  const ext = typeof a.mimeType === "string" ? EXTENSIONS[a.mimeType] : undefined;
  if (!ext) return invalid();
  const name = typeof a.fileName === "string" ? a.fileName.trim().slice(0, 200) : "";
  if (!isRequestKey(requestKey)) return invalid();

  const { data: job } = await c.db
    .from("jobs")
    .select("customer_id")
    .eq("id", a.jobId)
    .maybeSingle();
  if (!job) return { ok: false, errors: ["not_found"] };
  // A random name only (made from the screen's random one-time key, so a repeated tap gets the
  // same path as its first answer): the original file name never reaches the stored path.
  const path = `${c.me.tenantId}/customers/${job.customer_id}/jobs/${a.jobId}/${partKey(requestKey, "file")}.${ext}`;
  const recorded = await call<string>(
    c,
    "add_job_attachment",
    {
      p_job_id: a.jobId,
      p_purpose: a.purpose,
      p_storage_path: path,
      p_file_name: name || "file",
      p_mime_type: a.mimeType,
      p_size_bytes: size,
    },
    requestKey,
  );
  if (!recorded.ok) return recorded;
  // Signed as the person: storage grants the ticket only if its rules let them add this file.
  const signed = await c.db.storage.from("attachments").createSignedUploadUrl(path);
  // The same key again after an answer that got lost: the picture is there, nothing is sent twice.
  if (signed.error && isAlreadyStored(signed.error))
    return { ok: true, data: { attachmentId: recorded.data, path, token: "", isStored: true } };
  if (signed.error || !signed.data) {
    await abandonJobFile(recorded.data, partKey(requestKey, "undo"));
    return { ok: false, errors: ["failed"] };
  }
  return { ok: true, data: { attachmentId: recorded.data, path, token: signed.data.token } };
}

/**
 * Clears away the record of a job file whose upload did not finish, or that a photo detail then
 * refused (the uploader's own, 24 h).
 */
export async function abandonJobFile(
  attachmentId: unknown,
  requestKey: string,
): Promise<JobsResult> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!isUuid(attachmentId)) return invalid();
  await keyedWrite(
    c.db,
    "attachments",
    "update",
    attachmentId,
    { deleted_at: new Date().toISOString(), delete_reason: "Upload not finished or not accepted" },
    requestKey,
  );
  return { ok: true, data: undefined };
}

/** A 10-minute link to view one of the job's files. */
export async function fileLink(storagePath: unknown): Promise<string | null> {
  const c = await ctx();
  if (!c || typeof storagePath !== "string" || storagePath.includes("..")) return null;
  if (!storagePath.startsWith(`${c.me.tenantId}/customers/`)) return null;
  const { data } = await c.db.storage.from("attachments").createSignedUrl(storagePath, 600);
  return data?.signedUrl ?? null;
}

export async function restoreBinItem(id: unknown, requestKey: string): Promise<JobsResult> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!isUuid(id)) return invalid();
  const r = await call<null>(c, "restore_recycle_bin_item", { p_item_id: id }, requestKey);
  return r.ok ? { ok: true, data: undefined } : r;
}

// ---------------------------------------------------------------- company settings (Owner)

/** Adds or changes one cancel reason (Owner only; the database checks it again). */
export async function saveCancelCategory(
  input: unknown,
  requestKey: string,
): Promise<JobsResult<string>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!c.me.isOwner) return { ok: false, errors: ["not_allowed"] };
  const a = asRecord(input);
  if (!a || (a.id !== null && a.id !== undefined && !isUuid(a.id))) return invalid();
  const name = str(a.name, 60);
  if (!name || !name.trim()) return { ok: false, errors: ["category_name_invalid"] };
  if (typeof a.isTextRequired !== "boolean" || typeof a.isActive !== "boolean") return invalid();
  return call<string>(
    c,
    "save_cancel_category",
    {
      category: {
        id: a.id ?? null,
        name,
        is_text_required: a.isTextRequired,
        is_active: a.isActive,
      },
    },
    requestKey,
  );
}

/**
 * The daily auto-cancel time (typed in any common format) and who may complete jobs. Only the
 * Owner may change company settings; the database's row rules check that again.
 */
export async function saveJobSettings(
  input: unknown,
  requestKey: string,
): Promise<JobsResult<{ autoCancelAt: string }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!c.me.isOwner) return { ok: false, errors: ["not_allowed"] };
  const a = asRecord(input);
  if (!a || typeof a.autoCancelAt !== "string" || typeof a.isCompletionAssignedOnly !== "boolean")
    return invalid();
  const time = parseTimeOfDay(a.autoCancelAt);
  if (!time) return { ok: false, errors: ["value_invalid"] };
  const r = await call<null>(
    c,
    "save_job_settings",
    {
      auto_cancel_at: time,
      is_completion_assigned_only: a.isCompletionAssignedOnly,
    },
    requestKey,
  );
  return r.ok ? { ok: true, data: { autoCancelAt: time } } : r;
}

/**
 * Auto-close orders (DL-2520): on or off, and the time of day (typed in any common format). Only
 * the Owner may change it; the database checks that again, as the person, through its own
 * server-only door, and the activity log records the change.
 */
export async function saveAutoClose(
  input: unknown,
  requestKey: string,
): Promise<JobsResult<{ at: string }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!c.me.isOwner) return { ok: false, errors: ["not_allowed"] };
  const a = asRecord(input);
  if (!a || typeof a.isOn !== "boolean" || typeof a.at !== "string") return invalid();
  const time = parseTimeOfDay(a.at);
  if (!time) return { ok: false, errors: ["value_invalid"] };
  // Evening only (6:00 PM to 11:59 PM), so the close always ends the same day (DL-2535).
  if (time < "18:00") return { ok: false, errors: ["auto_close_time_invalid"] };
  const { error } = await keyedDoor(
    "auto_close_action",
    c.sessionId,
    c.ip,
    "save",
    { is_on: a.isOn, at: time },
    requestKey,
  );
  if (error) return refuse(error);
  return { ok: true, data: { at: time } };
}

/**
 * The Owner switches the Delivered column on or off for one workspace. Off only hides the column on
 * the board: the delivered orders are kept and stay in lists, search and reports. The database
 * checks the Owner again, as the person, and writes the activity log.
 */
export async function setDeliveredColumn(
  input: unknown,
  requestKey: string,
): Promise<JobsResult<undefined>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!c.me.isOwner) return { ok: false, errors: ["not_allowed"] };
  const a = asRecord(input);
  if (!a || !isUuid(a.workspaceId) || typeof a.on !== "boolean") return invalid();
  const { error } = await keyedRpc(
    c.db,
    "set_workspace_delivered_column",
    { p_workspace_id: a.workspaceId, p_on: a.on },
    requestKey,
  );
  if (error) return refuse<undefined>(error);
  return { ok: true, data: undefined };
}
