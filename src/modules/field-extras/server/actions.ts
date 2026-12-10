"use server";

import { getAccess } from "@/core/auth/access";
import { isUuid } from "@/core/auth/route";
import { userClient } from "@/core/auth/supabase";
import type { UploadTicket } from "@/modules/jobs/direct-upload";
import {
  CHECKLIST_EXTENSIONS,
  CHECKLIST_MAX_BYTES,
  isPin,
  normPin,
  PINCODE_LIMIT,
  STAFF_PHOTO_MAX_BYTES,
  type FieldExtrasResult,
  type PinState,
} from "../model";
import { door } from "./door";
import { isRequestKey, partKey } from "@/core/idempotency/server";

// Server actions of the field extras (Phase 3 section 12). Each checks who is signed in and the
// shape of what the screen sent, then the change goes through the one server-only door. The
// database checks the person and every rule again.

const invalid = <T>(): FieldExtrasResult<T> => ({ ok: false, errors: ["value_invalid"] });
const rec = (v: unknown): Record<string, unknown> | null =>
  v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : null;

// ---------------------------------------------------------------- pin codes

/** Replaces the branch's list of served pin codes (an empty list means no area check). */
export async function savePincodes(
  input: unknown,
  requestKey: string,
): Promise<FieldExtrasResult<{ added: number; removed: number; total: number }>> {
  const a = rec(input);
  if (!a || !isUuid(a.branchId) || !Array.isArray(a.pins) || a.pins.length > PINCODE_LIMIT)
    return invalid();
  const pins = a.pins.map((p) => normPin(p));
  if (pins.some((p) => p === null || !isPin(p))) return { ok: false, errors: ["pincodes_invalid"] };
  return door("save_pincodes", { branch_id: a.branchId, codes: pins }, requestKey);
}

/**
 * First entry: is this address inside the branch's served area? Runs as the person (row level
 * security). "outside" asks for a reason; everything else lets the entry go on.
 */
export async function checkEntryArea(
  input: unknown,
): Promise<{ state: PinState; pin: string | null }> {
  const me = await getAccess();
  const a = rec(input);
  if (!me || me.kind !== "staff" || !a || !isUuid(a.branchId))
    return { state: "no_pin", pin: null };
  const db = await userClient();
  let pin = normPin(a.pinCode);
  if (!pin && isUuid(a.addressId)) {
    const { data } = await db
      .from("customer_addresses")
      .select("pin_code")
      .eq("id", a.addressId)
      .maybeSingle();
    pin = normPin((data as { pin_code?: string } | null)?.pin_code);
  }
  const { data } = await db.rpc("pincode_check", { p_branch_id: a.branchId, p_pin: pin });
  const state = data === "served" || data === "outside" || data === "no_list" ? data : "no_pin";
  return { state, pin };
}

/** Keeps the reason an order was taken outside the served area in that order's history. */
export async function logOutsideArea(
  input: unknown,
  requestKey: string,
): Promise<FieldExtrasResult<{ logged: number }>> {
  const a = rec(input);
  if (!a || !Array.isArray(a.jobIds) || !a.jobIds.every(isUuid) || a.jobIds.length > 10)
    return invalid();
  const pin = normPin(a.pinCode);
  const reason = typeof a.reason === "string" ? a.reason.trim() : "";
  if (!pin) return invalid();
  if (!reason || reason.length > 300) return { ok: false, errors: ["reason_required"] };
  return door("log_outside_area", { job_ids: a.jobIds, pin_code: pin, reason }, requestKey);
}

// ---------------------------------------------------------------- photo checklist

/** Adds or changes one checklist item (never deleted: switch it off). */
export async function saveChecklistItem(
  input: unknown,
  requestKey: string,
): Promise<FieldExtrasResult<{ id: string }>> {
  const a = rec(input);
  if (!a || !isUuid(a.workspaceId) || !isUuid(a.stageId)) return invalid();
  if (a.id !== undefined && a.id !== null && !isUuid(a.id)) return invalid();
  const label = typeof a.label === "string" ? a.label.trim() : "";
  if (!label || label.length > 60) return { ok: false, errors: ["label_invalid"] };
  const sort = Number.isInteger(a.sortOrder) ? (a.sortOrder as number) : 0;
  if (sort < 0 || sort > 100) return invalid();
  return door(
    "checklist_save",
    {
      id: a.id ?? null,
      workspace_id: a.workspaceId,
      label,
      stage_id: a.stageId,
      sort_order: sort,
      is_active: a.isActive !== false,
    },
    requestKey,
  );
}

/**
 * Records a checklist photo and returns a one-time upload ticket for its own path, asked of storage
 * as the signed-in person; the browser then sends the file straight to storage (same design as
 * order uploads: a file sent through a server action is capped at 1 MB).
 */
export async function prepareChecklistPhoto(
  input: unknown,
  requestKey: string,
): Promise<FieldExtrasResult<UploadTicket>> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, errors: ["not_signed_in"] };
  const a = rec(input);
  const size = a?.size;
  if (
    !a ||
    !isUuid(a.jobId) ||
    !isUuid(a.itemId) ||
    typeof size !== "number" ||
    !Number.isInteger(size) ||
    size <= 0
  )
    return invalid();
  if (size > CHECKLIST_MAX_BYTES) return { ok: false, errors: ["file_too_big"] };
  const mime = typeof a.mimeType === "string" ? a.mimeType : "";
  const ext = CHECKLIST_EXTENSIONS[mime];
  if (!ext) return { ok: false, errors: ["file_type_invalid"] };
  if (!isRequestKey(requestKey)) return invalid();
  const db = await userClient();
  const { data: job } = await db.from("jobs").select("customer_id").eq("id", a.jobId).maybeSingle();
  if (!job) return { ok: false, errors: ["not_found"] };
  // A random name only: the original file name never reaches the stored path.
  const path = `${me.tenantId}/customers/${(job as { customer_id: string }).customer_id}/jobs/${a.jobId}/${partKey(requestKey, "file")}.${ext}`;
  const name = typeof a.fileName === "string" ? a.fileName.trim().slice(0, 200) : "";
  const recorded = await door<string>(
    "checklist_photo_add",
    {
      job_id: a.jobId,
      item_id: a.itemId,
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
    await door(
      "checklist_photo_remove",
      {
        attachment_id: recorded.data,
        reason: "Upload did not finish",
      },
      partKey(requestKey, "undo"),
    );
    return { ok: false, errors: ["failed"] };
  }
  return { ok: true, data: { attachmentId: recorded.data, path, token: signed.data.token } };
}

/** Clears away a checklist photo whose file never reached storage (the person who started it). */
export async function abandonChecklistPhoto(
  attachmentId: unknown,
  requestKey: string,
): Promise<FieldExtrasResult> {
  if (!isUuid(attachmentId)) return invalid();
  return door(
    "checklist_photo_remove",
    {
      attachment_id: attachmentId,
      reason: "Upload did not finish",
    },
    requestKey,
  );
}

/** Removes a checklist photo with a reason (to the recycle bin). */
export async function removeChecklistPhoto(
  input: unknown,
  requestKey: string,
): Promise<FieldExtrasResult> {
  const a = rec(input);
  if (!a || !isUuid(a.attachmentId)) return invalid();
  const reason = typeof a.reason === "string" ? a.reason.trim() : "";
  if (!reason || reason.length > 300) return { ok: false, errors: ["reason_required"] };
  return door("checklist_photo_remove", { attachment_id: a.attachmentId, reason }, requestKey);
}

// ---------------------------------------------------------------- staff picture

/** Sets a staff picture: a small JPEG or WebP the phone already cut to a square (base64). */
export async function setStaffPhoto(
  input: unknown,
  requestKey: string,
): Promise<FieldExtrasResult<{ staff_id: string }>> {
  const a = rec(input);
  if (!a || (a.staffId !== undefined && a.staffId !== null && !isUuid(a.staffId))) return invalid();
  const mime = a.mimeType;
  const data = a.data;
  if (
    (mime !== "image/jpeg" && mime !== "image/webp") ||
    typeof data !== "string" ||
    !/^[A-Za-z0-9+/]+={0,2}$/.test(data) ||
    data.length > Math.ceil((STAFF_PHOTO_MAX_BYTES * 4) / 3) + 8
  )
    return { ok: false, errors: ["photo_invalid"] };
  return door(
    "staff_photo_set",
    { staff_id: a.staffId ?? null, mime_type: mime, data },
    requestKey,
  );
}

export async function removeStaffPhoto(
  input: unknown,
  requestKey: string,
): Promise<FieldExtrasResult<{ staff_id: string }>> {
  const a = rec(input);
  if (a && a.staffId !== undefined && a.staffId !== null && !isUuid(a.staffId)) return invalid();
  return door("staff_photo_remove", { staff_id: a?.staffId ?? null }, requestKey);
}
