// Staff documents (Phase 3 section 13, DL-1470 to DL-1489): the shapes the screens use and the
// plain rules they repeat. The database is the real check (who, type, size, limits).

/** The private bucket's own ceiling (5 MB) and the accepted types with their stored extension. */
export const STAFF_DOC_MAX_BYTES = 5 * 1024 * 1024;
export const STAFF_DOC_TYPES: Record<string, string> = {
  "image/jpeg": "jpg",
  "image/png": "png",
  "image/webp": "webp",
  "image/heic": "heic",
  "application/pdf": "pdf",
};
export const STAFF_DOC_ACCEPT = Object.keys(STAFF_DOC_TYPES).join(",");
/** How long a read link lives: opened at once, never shared. */
export const STAFF_DOC_LINK_SECONDS = 60;

export type ExpiryState = "expired" | "expiring" | "ok" | "none";

export interface StaffDocument {
  id: string;
  staff_id: string;
  staff_name: string;
  type_id: string;
  type_label: string;
  /** Only for the Owner and "View staff documents". */
  document_number: string | null;
  expires_on: string | null;
  expiry_state: ExpiryState;
  mime_type: string | null;
  is_stored: boolean;
  added_at: string;
  added_by: string | null;
  is_mine_pending: boolean;
  views: number | null;
}

export interface StaffDocumentsOf {
  staff_id: string;
  staff_name: string;
  is_desk: boolean;
  is_owner: boolean;
  documents: StaffDocument[];
}

export interface DocumentType {
  id: string;
  label: string;
  is_active: boolean;
  sort_order: number;
}

export interface DocumentView {
  at: string;
  by: string | null;
}

export const STAFF_DOC_ERRORS = [
  "not_signed_in",
  "not_allowed",
  "not_found",
  "value_invalid",
  "type_invalid",
  "number_invalid",
  "date_invalid",
  "file_type_invalid",
  "file_too_big",
  "too_many_pending",
  "too_many_documents",
  "already_removed",
  "owner_only",
  "reason_required",
  "not_stored",
  "label_invalid",
  "label_taken",
  "list_full",
  "last_type",
  "upload_failed",
  "request_key_used",
  "failed",
] as const;
export type StaffDocErrorKey = (typeof STAFF_DOC_ERRORS)[number];
export type StaffDocResult<T = undefined> =
  { ok: true; data: T } | { ok: false; errors: StaffDocErrorKey[] };

const KNOWN = new Set<string>(STAFF_DOC_ERRORS);

/** The database's refusal (its HINT) as language keys; anything unknown is "failed". */
export function staffDocErrorKeys(
  e: { hint?: string | null; code?: string | null } | null,
): StaffDocErrorKey[] {
  if (!e) return ["failed"];
  const parts = (e.hint ?? "")
    .split(",")
    .map((p) => p.trim())
    .filter((p) => KNOWN.has(p)) as StaffDocErrorKey[];
  if (parts.length) return parts;
  if (e.code === "42501") return ["not_allowed"];
  return ["failed"];
}

/** The check the screen does before sending a file (the database and storage check again). */
export function fileProblem(mime: string, size: number): StaffDocErrorKey | null {
  if (!(mime in STAFF_DOC_TYPES)) return "file_type_invalid";
  if (size <= 0 || size > STAFF_DOC_MAX_BYTES) return "file_too_big";
  return null;
}

/** A date typed as YYYY-MM-DD (or empty). */
export function isDateText(v: unknown): v is string {
  return typeof v === "string" && (v === "" || /^\d{4}-\d{2}-\d{2}$/.test(v));
}

/** Badge tone for an expiry state. */
export function expiryTone(s: ExpiryState): "danger" | "warn" | "neutral" | "brand" {
  return s === "expired" ? "danger" : s === "expiring" ? "warn" : s === "ok" ? "brand" : "neutral";
}

/** Documents sorted: expired first, then expiring, then the rest by date. */
export function byUrgency(docs: StaffDocument[]): StaffDocument[] {
  const rank: Record<ExpiryState, number> = { expired: 0, expiring: 1, ok: 2, none: 3 };
  return [...docs].sort(
    (a, b) =>
      rank[a.expiry_state] - rank[b.expiry_state] ||
      (a.expires_on ?? "9999").localeCompare(b.expires_on ?? "9999") ||
      a.staff_name.localeCompare(b.staff_name),
  );
}
