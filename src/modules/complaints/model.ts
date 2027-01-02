// Complaints, redo visits and escalation (Phase 3 section 10). Types, choices and checks shared by
// the screens, the server actions and the tests. The database checks every rule again.

export const COMPLAINT_STATUSES = [
  "open",
  "in_progress",
  "resolved",
  "closed",
  "reopened",
] as const;
export type ComplaintStatus = (typeof COMPLAINT_STATUSES)[number];

export const PRIORITIES = ["low", "normal", "high"] as const;
export type Priority = (typeof PRIORITIES)[number];

/** The list tabs: still being worked on, resolved, closed, or everything. */
export const LIST_VIEWS = ["open", "resolved", "closed", "all"] as const;
export type ListView = (typeof LIST_VIEWS)[number];

/** Statuses a complaint can move to next, as the database allows (section 10.1). */
export function nextStatuses(status: ComplaintStatus): ComplaintStatus[] {
  switch (status) {
    case "open":
      return ["in_progress", "resolved"];
    case "in_progress":
      return ["resolved"];
    case "reopened":
      return ["in_progress", "resolved"];
    case "resolved":
      return ["closed", "reopened"];
    case "closed":
      return ["reopened"];
  }
}

/** Resolving needs the resolution note; reopening needs its reason. */
export const NOTE_REQUIRED: readonly ComplaintStatus[] = ["resolved", "reopened"];

export type StatusTone = "neutral" | "brand" | "info" | "warn" | "danger";
export const STATUS_TONE: Record<ComplaintStatus, StatusTone> = {
  open: "warn",
  in_progress: "info",
  resolved: "brand",
  closed: "neutral",
  reopened: "danger",
};

export interface ComplaintRow {
  id: string;
  complaint_number: string;
  status: ComplaintStatus;
  priority: Priority;
  category: string | null;
  customer_id: string;
  customer_name: string | null;
  job_id: string | null;
  job_number: string | null;
  branch_id: string;
  assigned_staff_id: string;
  assigned_name: string | null;
  escalated_to_bm_at: string | null;
  escalated_to_ow_at: string | null;
  created_at: string;
}

export interface ComplaintList {
  server_time: string;
  items: ComplaintRow[];
}

export interface ComplaintUpdateRow {
  id: string;
  kind: "note" | "status" | "assigned" | "escalated";
  from_status: ComplaintStatus | null;
  to_status: ComplaintStatus | null;
  note: string | null;
  created_at: string;
  by_name: string | null;
}

export interface ComplaintDetail {
  server_time: string;
  complaint: ComplaintRow & {
    category_id: string;
    rating_id: string | null;
    description: string;
    resolution_note: string | null;
    created_by_name: string | null;
    resolved_at: string | null;
    closed_at: string | null;
  };
  can_manage: boolean;
  updates: ComplaintUpdateRow[];
}

export interface Option {
  id: string;
  name: string;
}

export interface ComplaintOptions {
  categories: Array<{ id: string; label: string }>;
  staff: Option[];
  default_staff_id: string | null;
}

export interface JobComplaintsPanelData {
  job_id: string;
  branch_id: string;
  customer_id: string;
  can_manage: boolean;
  can_redo: boolean;
  redo_of: { id: string; job_number: string } | null;
  redo_reason: string | null;
  redos: Array<{ id: string; job_number: string; is_open: boolean }>;
  complaints: Array<{ id: string; complaint_number: string; status: ComplaintStatus }>;
}

export interface CategoryRow {
  id: string;
  label: string;
  is_active: boolean;
  sort_order: number;
}

export interface EscalationSettings {
  toBmHours: number;
  toOwHours: number;
  isRedoIncentive: boolean;
  isRedoInvoiceNeeded: boolean;
  isRedoDriverPay: boolean;
}

export const HOURS_RANGE = [1, 720] as const;

export const COMPLAINT_ERRORS = [
  "not_signed_in",
  "not_allowed",
  "not_found",
  "value_invalid",
  "job_invalid",
  "customer_required",
  "branch_invalid",
  "category_invalid",
  "priority_invalid",
  "description_required",
  "description_invalid",
  "assignee_invalid",
  "assignee_same",
  "rating_invalid",
  "status_invalid",
  "resolution_required",
  "reason_required",
  "reason_invalid",
  "note_required",
  "note_invalid",
  "hours_invalid",
  "hours_order",
  "owner_only",
  "label_invalid",
  "label_taken",
  "last_category",
  "redo_not_completed",
  "redo_already_open",
  "customer_removed",
  "workspace_invalid",
  "date_invalid",
  "file_type_invalid",
  "file_too_big",
  "photo_limit",
  "path_invalid",
  "complaint_closed",
  "already_removed",
  "failed",
] as const;
/** One order of the customer, to say what a new complaint is about. */
export interface OrderPick {
  id: string;
  job_number: string;
  branch_id: string;
  workspace_name: string;
  created_at: string;
}

export type ComplaintErrorKey = (typeof COMPLAINT_ERRORS)[number];

export type ComplaintsResult<T = void> =
  { ok: true; data: T } | { ok: false; errors: ComplaintErrorKey[] };

const KNOWN = new Set<string>(COMPLAINT_ERRORS);

/** The language keys for a database refusal (its HINT carries the rule key). */
export function complaintErrorKeys(
  e: { hint?: string | null; code?: string | null } | null,
): ComplaintErrorKey[] {
  if (!e) return ["failed"];
  const parts = (e.hint ?? "")
    .split(",")
    .map((p) => p.trim())
    .filter((p) => KNOWN.has(p)) as ComplaintErrorKey[];
  if (parts.length) return parts;
  if (e.code === "42501") return ["not_allowed"];
  if (e.code === "22023") return ["value_invalid"];
  return ["failed"];
}

export const isUuid = (v: unknown): v is string =>
  typeof v === "string" &&
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v);

const wholeHours = (n: unknown) =>
  typeof n === "number" && Number.isInteger(n) && n >= HOURS_RANGE[0] && n <= HOURS_RANGE[1];

/** Problems with the escalation hours as typed (empty when fine). */
export function hoursProblems(bm: number, ow: number): ComplaintErrorKey[] {
  if (!wholeHours(bm) || !wholeHours(ow)) return ["hours_invalid"];
  if (ow < bm) return ["hours_order"];
  return [];
}

/** A typed number of hours, or NaN when the box is empty or not a whole number. */
export const hoursOf = (v: string) => (/^\d+$/.test(v.trim()) ? Number(v.trim()) : Number.NaN);

/** Which escalation step a complaint has reached: none, the branch manager, or the Owner. */
export function escalationLevel(
  c: Pick<ComplaintRow, "escalated_to_bm_at" | "escalated_to_ow_at">,
) {
  if (c.escalated_to_ow_at) return "owner" as const;
  if (c.escalated_to_bm_at) return "manager" as const;
  return null;
}

/** A fresh key for one save, so pressing the button twice makes one complaint. */
export function newKey(): string {
  const c = (globalThis as { crypto?: { randomUUID?: () => string } }).crypto;
  if (c?.randomUUID) return c.randomUUID();
  const h = (n: number) =>
    Array.from({ length: n }, () => Math.floor(Math.random() * 16).toString(16)).join("");
  return `${h(8)}-${h(4)}-4${h(3)}-a${h(3)}-${h(12)}`;
}

// ---------------------------------------------------------------- photos on a complaint (DL-1320)

/** The largest photo, matching the private file store's own limit. */
export const COMPLAINT_PHOTO_MAX_MB = 5;
export const COMPLAINT_PHOTO_MAX_BYTES = COMPLAINT_PHOTO_MAX_MB * 1024 * 1024;
export const COMPLAINT_PHOTO_MAX_COUNT = 6;

/** Accepted photo types and the stored extension (photos only, no PDF). */
export const COMPLAINT_PHOTO_EXTENSIONS: Record<string, string> = {
  "image/jpeg": "jpg",
  "image/png": "png",
  "image/webp": "webp",
  "image/heic": "heic",
};
export const COMPLAINT_PHOTO_ACCEPT = Object.keys(COMPLAINT_PHOTO_EXTENSIONS).join(",");

/** The type and size check the screen does before sending (the database checks again). */
export const isAcceptedPhoto = (mime: string, size: number): boolean =>
  size > 0 && size <= COMPLAINT_PHOTO_MAX_BYTES && mime in COMPLAINT_PHOTO_EXTENSIONS;

/** Why a picked file cannot be a complaint photo; null when it can. */
export const photoRefusal = (file: { type: string; size: number }): "too_big" | "type" | null =>
  file.size > COMPLAINT_PHOTO_MAX_BYTES
    ? "too_big"
    : isAcceptedPhoto(file.type, file.size)
      ? null
      : "type";

export interface ComplaintPhoto {
  id: string;
  file_name: string | null;
  mime_type: string;
  size_bytes: number;
  storage_path: string;
  at: string;
  by: string | null;
  /** False while the record waits for its file (or storage holds another size). */
  is_stored: boolean;
  can_remove: boolean;
}

/** What public.complaint_photos returns for one complaint (no links: the server signs them). */
export interface ComplaintPhotos {
  max_photos: number;
  max_file_mb: number;
  can_add: boolean;
  photos: ComplaintPhoto[];
}
