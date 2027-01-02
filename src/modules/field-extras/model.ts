// Field extras (Phase 3 section 12, step 11): shapes and pure rules shared by the screens, the
// server actions and the tests. The database applies the same rules again (public.field_extras_action
// and the triggers); these only give quick, friendly answers on the screen.

/** The most pin codes one branch can list (the database refuses more). */
export const PINCODE_LIMIT = 300;
import { errorCodesFrom } from "@/core/errors/codes";

/** Pin codes are compared without spaces or dashes, in upper case ("682 001" is "682001"). */
export function normPin(value: unknown): string | null {
  if (typeof value !== "string") return null;
  const v = value.replace(/[\s-]+/g, "").toUpperCase();
  return v || null;
}

export const isPin = (v: string): boolean => /^[0-9A-Z]{3,10}$/.test(v);

/**
 * A typed or pasted list (commas, semicolons, spaces or lines; a CSV file's cells) as clean,
 * distinct pin codes in first-seen order, and the entries that are not pin codes.
 */
export function parsePins(text: string): { pins: string[]; bad: string[] } {
  const pins: string[] = [];
  const bad: string[] = [];
  for (const raw of text.split(/[\n\r,;\t]+/)) {
    const cell = raw.trim().replace(/^"|"$/g, "");
    if (!cell) continue;
    // A cell may hold several codes separated by spaces ("682001 682002"); "682 001" (two groups of
    // three digits) is one code.
    const parts = /^\d{3}\s\d{3}$/.test(cell) ? [cell] : cell.split(/\s+/);
    for (const part of parts) {
      const p = normPin(part);
      if (!p) continue;
      if (!isPin(p)) {
        if (!bad.includes(part)) bad.push(part);
      } else if (!pins.includes(p)) {
        pins.push(p);
      }
    }
  }
  return { pins, bad };
}

export type PinState = "served" | "outside" | "no_list" | "no_pin";

/** The same answer as the database's pincode_check, for a list already on the screen. */
export function pinState(list: readonly string[], pin: string | null | undefined): PinState {
  if (!list.length) return "no_list";
  const p = normPin(pin);
  if (!p) return "no_pin";
  return list.includes(p) ? "served" : "outside";
}

export const FIELD_EXTRAS_ERRORS = [
  "not_signed_in",
  "not_allowed",
  "company_read_only",
  "not_found",
  "value_invalid",
  "pincodes_invalid",
  "reason_required",
  "label_invalid",
  "checklist_full",
  "checklist_stage_invalid",
  "checklist_needed",
  "checklist_last_needed",
  "file_type_invalid",
  "file_too_big",
  "upload_limit",
  "path_invalid",
  "job_ended",
  "edit_closed",
  "already_removed",
  "photo_invalid",
  "outside_area",
  "failed",
] as const;
export type FieldExtrasErrorKey = (typeof FIELD_EXTRAS_ERRORS)[number];
const KNOWN = new Set<string>(FIELD_EXTRAS_ERRORS);

export type FieldExtrasResult<T = undefined> =
  { ok: true; data: T } | { ok: false; errors: FieldExtrasErrorKey[] };

/** The database's refusal (its hint carries the rule key) as language keys. */
export function fieldExtrasErrorKeys(
  e: { hint?: string | null; code?: string | null } | null,
): FieldExtrasErrorKey[] {
  // One shared parser for every module (standard 6.1 §1.9, DL-3643); same answers as before.
  return errorCodesFrom<FieldExtrasErrorKey>(e, KNOWN, {
    "42501": "not_allowed",
    "22023": "value_invalid",
  });
}

// ---------------------------------------------------------------------------
// Photo checklist
// ---------------------------------------------------------------------------

export interface ChecklistPhoto {
  id: string;
  fileName: string | null;
  at: string;
  isStored: boolean;
  canRemove: boolean;
  /** A short-lived link, signed on the server. Null while the file is not stored. */
  url: string | null;
}

export interface ChecklistItem {
  id: string;
  label: string;
  stage: string;
  isDone: boolean;
  photos: ChecklistPhoto[];
}

export interface JobChecklist {
  canAdd: boolean;
  missing: number;
  items: ChecklistItem[];
}

/** A checklist item as the settings screen edits it. */
export interface ChecklistSetting {
  id: string;
  workspaceId: string;
  label: string;
  stageId: string;
  sortOrder: number;
  isActive: boolean;
}

export interface WorkspaceStagesForChecklist {
  id: string;
  name: string;
  stages: Array<{ id: string; name: string }>;
}

/** Photos a file can be: the same list as order uploads (phones give HEIC too). */
export const CHECKLIST_EXTENSIONS: Record<string, string> = {
  "image/jpeg": "jpg",
  "image/png": "png",
  "image/webp": "webp",
  "image/heic": "heic",
};
export const CHECKLIST_MAX_BYTES = 5 * 1024 * 1024;
export const CHECKLIST_PHOTOS_PER_ITEM = 3;

// ---------------------------------------------------------------------------
// Route batching
// ---------------------------------------------------------------------------

/** Ready jobs within this straight-line distance share a batch (ASSUMED, DL-960). */
export const BATCH_RADIUS_KM = 3;
/** A driver carries at most this many jobs in a suggested batch (DL-960). */
export const BATCH_MAX_JOBS = 8;

export interface BatchJob {
  id: string;
  jobNumber: string;
  workspaceName: string;
  address: string | null;
  pinCode: string | null;
  latitude: number | null;
  longitude: number | null;
  requestedWindow: string | null;
  /** The day it was asked for, when that day is still to come (DL-5950). Null: it goes now. */
  laterDay: string | null;
}

export interface Batch {
  /** Oldest job first. */
  jobs: BatchJob[];
  pinCodes: string[];
  /** The longest straight-line distance between two of its jobs, when known. */
  spreadKm: number | null;
  /** True when no job in it has a location (no distance can be drawn). */
  isUnlocated: boolean;
  /** The later day all its jobs are for. Null: they go now. */
  laterDay: string | null;
}

/** Straight-line distance between two points on the earth, in kilometres. */
export function distanceKm(
  a: { latitude: number; longitude: number },
  b: { latitude: number; longitude: number },
): number {
  const rad = (d: number) => (d * Math.PI) / 180;
  const dLat = rad(b.latitude - a.latitude);
  const dLon = rad(b.longitude - a.longitude);
  const h =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(rad(a.latitude)) * Math.cos(rad(b.latitude)) * Math.sin(dLon / 2) ** 2;
  return 2 * 6371 * Math.asin(Math.min(1, Math.sqrt(h)));
}

const located = (j: BatchJob): j is BatchJob & { latitude: number; longitude: number } =>
  j.latitude !== null && j.longitude !== null;

/**
 * "Suggest batches" (Phase 3 section 12): Ready jobs, oldest first, grouped for one driver. A job
 * joins the first batch whose every job is within the radius (so a batch never stretches wider than
 * the radius), the batch has room, and, for a job with no location, whose jobs share its pin code.
 * Jobs of different days never share a batch. Jobs with neither location nor pin code each stand alone. Only a suggestion: staff accept or
 * change it, and the driver still chooses the order.
 */
export function suggestBatches(
  jobs: readonly BatchJob[],
  radiusKm: number = BATCH_RADIUS_KM,
  maxJobs: number = BATCH_MAX_JOBS,
): Batch[] {
  const groups: BatchJob[][] = [];
  for (const job of jobs) {
    const pin = normPin(job.pinCode);
    const fits = (g: BatchJob[]) => {
      if (g.length >= maxJobs || g[0]!.laterDay !== job.laterDay) return false;
      if (located(job)) {
        // Every located member must be near; unlocated members must at least share the pin code.
        return g.every((m) =>
          located(m) ? distanceKm(job, m) <= radiusKm : pin !== null && normPin(m.pinCode) === pin,
        );
      }
      return pin !== null && g.every((m) => normPin(m.pinCode) === pin);
    };
    const home = groups.find(fits);
    if (home) home.push(job);
    else groups.push([job]);
  }
  return groups.map((g) => {
    const pts = g.filter(located);
    let spread = 0;
    for (let i = 0; i < pts.length; i++)
      for (let k = i + 1; k < pts.length; k++)
        spread = Math.max(spread, distanceKm(pts[i]!, pts[k]!));
    const pins = [
      ...new Set(g.map((j) => normPin(j.pinCode)).filter((p): p is string => p !== null)),
    ];
    return {
      jobs: g,
      pinCodes: pins,
      spreadKm: pts.length > 1 ? Math.round(spread * 10) / 10 : null,
      isUnlocated: pts.length === 0,
      laterDay: g[0]!.laterDay,
    };
  });
}

// ---------------------------------------------------------------------------
// The technician card (staff picture)
// ---------------------------------------------------------------------------

/** The picture's size limit (the database refuses more). */
export const STAFF_PHOTO_MAX_BYTES = 100 * 1024;
/** The picture is cut to a square this wide on the phone before it is sent. */
export const STAFF_PHOTO_SIDE = 320;
