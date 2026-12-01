// Free delivery, the urgent surcharge and late-delivery compensation (Phase 3 section 8): the
// shapes the screens get from the database reads, the refusal keys, and the same input rules the
// database checks again (DL-1420 to DL-1439).

export type CompensationKind = "none" | "points" | "voucher";
export type CompensationStatus = "suggested" | "approved" | "given" | "declined";

export interface WorkspaceOffers {
  workspace_id: string;
  name: string;
  promised_minutes: number;
  compensation_kind: CompensationKind;
  compensation_points: number | null;
  compensation_voucher_id: string | null;
  needs_approval: boolean;
  urgent_surcharge_amount: number;
}

export interface OffersSettings {
  can_edit: boolean;
  is_loyalty_on: boolean;
  vouchers: Array<{ id: string; name: string }>;
  workspaces: WorkspaceOffers[];
}

export interface JobCompensation {
  id: string;
  kind: "points" | "voucher";
  points: number | null;
  voucher_name: string | null;
  late_minutes: number;
  status: CompensationStatus;
  decided_at: string | null;
  decided_by_name: string | null;
  can_decide: boolean;
}

export interface JobOffers {
  job_id: string;
  is_urgent: boolean;
  surcharge: number;
  bill_surcharge: number;
  workspace_surcharge: number;
  is_open: boolean;
  can_set_urgent: boolean;
  free_delivery: boolean;
  promised_minutes: number | null;
  compensation: JobCompensation | null;
}

export interface Entitlement {
  id: string;
  workspace_ids: string[];
  workspace_names: string[];
  ends_at: string | null;
  reason: string;
  created_at: string;
  created_by_name: string | null;
  removed_at: string | null;
  removed_reason: string | null;
  removed_by_name: string | null;
  is_active: boolean;
}

export interface CustomerOffers {
  can_manage: boolean;
  workspaces: Array<{ id: string; name: string }>;
  entitlements: Entitlement[];
}

export const OFFERS_ERRORS = [
  "not_signed_in",
  "not_allowed",
  "not_found",
  "value_invalid",
  "request_key_invalid",
  "request_key_used",
  "job_ended",
  "reason_required",
  "amount_invalid",
  "minutes_invalid",
  "points_invalid",
  "voucher_invalid",
  "workspace_required",
  "workspace_invalid",
  "ends_invalid",
  "already_decided",
  "loyalty_off",
  "failed",
] as const;
export type OffersErrorKey = (typeof OFFERS_ERRORS)[number];
export type OffersResult = { ok: true } | { ok: false; errors: OffersErrorKey[] };

const KNOWN = new Set<string>(OFFERS_ERRORS);

/** A database refusal as language keys; unknown reasons become "failed", never raw text. */
export function offersErrorKeys(
  e: { hint?: string | null; code?: string | null } | null,
): OffersErrorKey[] {
  if (!e) return ["failed"];
  const parts = (e.hint ?? "")
    .split(",")
    .map((p) => p.trim())
    .filter((p) => KNOWN.has(p)) as OffersErrorKey[];
  if (parts.length) return parts;
  if (e.code === "42501") return ["not_allowed"];
  if (e.code === "P0002") return ["not_found"];
  if (e.code === "22023") return ["value_invalid"];
  return ["failed"];
}

export const PROMISE_RANGE = [5, 10080] as const;

/** The database's amount rule for the surcharge: zero or more, up to 9 digits and 2 decimals. */
export function parseSurcharge(input: string): string | null {
  const s = input.trim().replace(/,/g, "");
  return /^[0-9]{1,9}(\.[0-9]{1,2})?$/.test(s) ? s : null;
}

/** Points: above zero, at most 100,000, up to 2 decimals. */
export function parsePoints(input: string): string | null {
  const s = input.trim().replace(/,/g, "");
  if (!/^[0-9]{1,6}(\.[0-9]{1,2})?$/.test(s)) return null;
  const n = Number(s);
  return n > 0 && n <= 100000 ? s : null;
}

export interface SettingsPatch {
  workspaceId: string;
  promisedMinutes: string;
  compensationKind: CompensationKind;
  compensationPoints: string;
  compensationVoucherId: string;
  needsApproval: boolean;
  urgentSurchargeAmount: string;
}

/** Problems with the settings as typed (empty when fine). */
export function settingsProblems(p: SettingsPatch): OffersErrorKey[] {
  const out: OffersErrorKey[] = [];
  const m = /^\d+$/.test(p.promisedMinutes.trim()) ? Number(p.promisedMinutes.trim()) : NaN;
  if (!(m >= PROMISE_RANGE[0] && m <= PROMISE_RANGE[1])) out.push("minutes_invalid");
  if (p.compensationKind === "points" && parsePoints(p.compensationPoints) === null)
    out.push("points_invalid");
  if (p.compensationKind === "voucher" && !isUuid(p.compensationVoucherId))
    out.push("voucher_invalid");
  if (parseSurcharge(p.urgentSurchargeAmount) === null) out.push("amount_invalid");
  return out;
}

export function isUuid(v: unknown): v is string {
  return (
    typeof v === "string" &&
    /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v)
  );
}

/** Whole minutes as "35 min" or "2 h 5 min". */
export function lateText(minutes: number): { h: number; m: number } {
  const n = Math.max(0, Math.round(minutes));
  return { h: Math.floor(n / 60), m: n % 60 };
}
