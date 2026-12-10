"use server";

import { getAccess } from "@/core/auth/access";
import { isUuid } from "@/core/auth/route";
import { serverKeyClient, userClient } from "@/core/auth/supabase";
import { STAFF_DOC_LINK_SECONDS, fileProblem, isDateText, type StaffDocResult } from "../model";
import { door } from "./door";
import { partKey } from "@/core/idempotency/server";

// Server actions of staff documents (Phase 3 section 13). Each checks who is signed in and the
// shape of what the screen sent; the change then goes through the one server-only door, where the
// database checks the person and every rule again.

const BUCKET = "staff-documents";
const invalid = <T>(): StaffDocResult<T> => ({ ok: false, errors: ["value_invalid"] });
const rec = (v: unknown): Record<string, unknown> | null =>
  v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : null;
const text = (v: unknown, max: number): string | null | undefined => {
  if (v === undefined || v === null) return null;
  if (typeof v !== "string") return undefined;
  const s = v.trim();
  return s.length > max ? undefined : s || null;
};

export interface StaffDocTicket {
  documentId: string;
  path: string;
  token: string;
}

/**
 * Records a document and returns a one-time upload ticket for its own random path, asked of
 * storage AS THE SIGNED-IN PERSON (storage's rule allows only the file this person just recorded).
 * The browser then sends the file straight to the private bucket.
 */
export async function prepareStaffDocument(
  input: unknown,
  requestKey: string,
): Promise<StaffDocResult<StaffDocTicket>> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, errors: ["not_signed_in"] };
  const a = rec(input);
  if (!a || !isUuid(a.typeId) || (a.staffId !== undefined && !isUuid(a.staffId))) return invalid();
  const number = text(a.number, 60);
  if (number === undefined) return { ok: false, errors: ["number_invalid"] };
  if (!isDateText(a.expiresOn ?? "")) return { ok: false, errors: ["date_invalid"] };
  const mime = typeof a.mimeType === "string" ? a.mimeType : "";
  const size = typeof a.size === "number" && Number.isInteger(a.size) ? a.size : 0;
  const problem = fileProblem(mime, size);
  if (problem) return { ok: false, errors: [problem] };
  const recorded = await door<{ id: string; storage_path: string }>(
    "add",
    {
      staff_id: a.staffId ?? me.staffId,
      document_type_id: a.typeId,
      document_number: number,
      expires_on: a.expiresOn || null,
      mime_type: mime,
      size_bytes: size,
    },
    requestKey,
  );
  if (!recorded.ok) return recorded;
  const db = await userClient();
  const signed = await db.storage.from(BUCKET).createSignedUploadUrl(recorded.data.storage_path);
  if (signed.error || !signed.data) {
    await door("remove", { document_id: recorded.data.id }, partKey(requestKey, "undo"));
    return { ok: false, errors: ["upload_failed"] };
  }
  return {
    ok: true,
    data: {
      documentId: recorded.data.id,
      path: recorded.data.storage_path,
      token: signed.data.token,
    },
  };
}

/** Clears away a document whose file never reached storage (the person who started it). */
export async function abandonStaffDocument(
  documentId: unknown,
  requestKey: string,
): Promise<StaffDocResult> {
  if (!isUuid(documentId)) return invalid();
  const r = await door("remove", { document_id: documentId }, requestKey);
  return r.ok ? { ok: true, data: undefined } : r;
}

/** Corrects the type, number or expiry date (the Owner and "View staff documents"). */
export async function updateStaffDocument(
  input: unknown,
  requestKey: string,
): Promise<StaffDocResult> {
  const a = rec(input);
  if (!a || !isUuid(a.documentId) || !isUuid(a.typeId)) return invalid();
  const number = text(a.number, 60);
  if (number === undefined) return { ok: false, errors: ["number_invalid"] };
  if (!isDateText(a.expiresOn ?? "")) return { ok: false, errors: ["date_invalid"] };
  const r = await door(
    "update",
    {
      document_id: a.documentId,
      document_type_id: a.typeId,
      document_number: number,
      expires_on: a.expiresOn || null,
    },
    requestKey,
  );
  return r.ok ? { ok: true, data: undefined } : r;
}

/** The Owner removes a document with a reason (kept, never deleted). */
export async function removeStaffDocument(
  input: unknown,
  requestKey: string,
): Promise<StaffDocResult> {
  const a = rec(input);
  if (!a || !isUuid(a.documentId)) return invalid();
  const reason = text(a.reason, 300);
  if (!reason || reason.length < 2) return { ok: false, errors: ["reason_required"] };
  const r = await door("remove", { document_id: a.documentId, reason }, requestKey);
  return r.ok ? { ok: true, data: undefined } : r;
}

/**
 * Opens a document: the database logs the view first (view log and activity log) and only then
 * gives the path; the server makes a 60-second read link for it. Nobody can read the bucket
 * directly, so no link exists without its log row.
 */
export async function openStaffDocument(
  documentId: unknown,
  requestKey: string,
): Promise<StaffDocResult<{ url: string }>> {
  if (!isUuid(documentId)) return invalid();
  const opened = await door<{ storage_path: string }>(
    "open",
    { document_id: documentId },
    requestKey,
  );
  if (!opened.ok) return opened;
  const { data, error } = await serverKeyClient()
    .storage.from(BUCKET)
    .createSignedUrl(opened.data.storage_path, STAFF_DOC_LINK_SECONDS);
  if (error || !data) return { ok: false, errors: ["failed"] };
  return { ok: true, data: { url: data.signedUrl } };
}

/** Adds, renames or switches a document type (the Owner and "Manage settings"). */
export async function saveDocumentType(
  input: unknown,
  requestKey: string,
): Promise<StaffDocResult> {
  const a = rec(input);
  if (!a || (a.id !== undefined && a.id !== null && !isUuid(a.id))) return invalid();
  const label = text(a.label, 60);
  if (!label) return { ok: false, errors: ["label_invalid"] };
  if (typeof a.isActive !== "boolean") return invalid();
  const sort = typeof a.sortOrder === "number" && Number.isInteger(a.sortOrder) ? a.sortOrder : 0;
  if (sort < 0 || sort > 999) return invalid();
  const r = await door(
    "type_save",
    {
      id: a.id ?? null,
      label,
      is_active: a.isActive,
      sort_order: sort,
    },
    requestKey,
  );
  return r.ok ? { ok: true, data: undefined } : r;
}

/** Who opened a document and when (the Owner and "View staff documents"; others get nothing). */
export async function listDocumentViews(
  documentId: unknown,
): Promise<StaffDocResult<{ at: string; by: string | null }[]>> {
  if (!isUuid(documentId)) return invalid();
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, errors: ["not_signed_in"] };
  const { data, error } = await (
    await userClient()
  ).rpc("staff_document_views", {
    p_document_id: documentId,
  });
  if (error || !data) return { ok: false, errors: ["not_found"] };
  return { ok: true, data: data as { at: string; by: string | null }[] };
}
