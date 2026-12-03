// Retention clean-up (Phase 3 section 16): the Owner's two limits as the screen sees them, and the
// same ranges the database checks (photos 3 to 120 months; location history 7 to 30 days, never
// longer than the 30 days staff agreed to, DL-1703).

export interface RetentionSettings {
  photoMonths: number;
  locationHistoryDays: number;
  lastRunAt: string | null;
}

export type RetentionPatch = Pick<RetentionSettings, "photoMonths" | "locationHistoryDays">;

/** What the next nightly run would remove with a given pair of limits. */
export interface RetentionCounts {
  photos: number;
  locationRows: number;
}

export const PHOTO_MONTHS_RANGE = [3, 120] as const;
export const LOCATION_DAYS_RANGE = [7, 30] as const;
export const DEFAULT_SETTINGS: RetentionSettings = {
  photoMonths: 12,
  locationHistoryDays: 30,
  lastRunAt: null,
};

export const RETENTION_ERRORS = [
  "not_signed_in",
  "not_allowed",
  "photo_months_invalid",
  "location_days_invalid",
  "value_invalid",
  "failed",
] as const;
export type RetentionErrorKey = (typeof RETENTION_ERRORS)[number];
export type RetentionResult =
  { ok: true; counts: RetentionCounts } | { ok: false; errors: RetentionErrorKey[] };

const KNOWN = new Set<string>(RETENTION_ERRORS);

/** The language keys for a database refusal (its HINT carries the rule key). */
export function retentionErrorKeys(
  e: { hint?: string | null; code?: string | null } | null,
): RetentionErrorKey[] {
  if (!e) return ["failed"];
  const parts = (e.hint ?? "")
    .split(",")
    .map((p) => p.trim())
    .filter((p) => KNOWN.has(p)) as RetentionErrorKey[];
  if (parts.length) return parts;
  if (e.code === "42501") return ["not_allowed"];
  if (e.code === "22023") return ["value_invalid"];
  return ["failed"];
}

const inRange = (n: unknown, [lo, hi]: readonly [number, number]) =>
  typeof n === "number" && Number.isInteger(n) && n >= lo && n <= hi;

/** Problems with the limits as typed (empty when fine). */
export function retentionProblems(p: RetentionPatch): RetentionErrorKey[] {
  const out: RetentionErrorKey[] = [];
  if (!inRange(p.photoMonths, PHOTO_MONTHS_RANGE)) out.push("photo_months_invalid");
  if (!inRange(p.locationHistoryDays, LOCATION_DAYS_RANGE)) out.push("location_days_invalid");
  return out;
}

/** A typed whole number, or NaN when the box is empty or not a whole number. */
export const wholeNumber = (v: string) => (/^\d+$/.test(v.trim()) ? Number(v.trim()) : Number.NaN);

/** The database row as the screen sees it (defaults when the company has no row yet). */
export function fromRow(r: Record<string, unknown> | null | undefined): RetentionSettings {
  if (!r) return { ...DEFAULT_SETTINGS };
  return {
    photoMonths: Number(r.photo_months),
    locationHistoryDays: Math.min(Number(r.location_history_days), LOCATION_DAYS_RANGE[1]),
    lastRunAt: typeof r.last_run_at === "string" ? r.last_run_at : null,
  };
}

/** The counts the door returns. */
export function countsFrom(d: unknown): RetentionCounts {
  const o = (d && typeof d === "object" ? d : {}) as Record<string, unknown>;
  const n = (v: unknown) => (Number.isFinite(Number(v)) ? Number(v) : 0);
  return { photos: n(o.photos), locationRows: n(o.location_rows) };
}
