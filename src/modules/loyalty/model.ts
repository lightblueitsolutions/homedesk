// Loyalty points (Phase 3 section 4). Shared by the screens, the server actions and the tests. The
// database checks every rule again; these checks only save a round trip and give the same keys.

export const POINTS_ERRORS = [
  "not_signed_in",
  "not_allowed",
  "value_invalid",
  "failed",
  "not_found",
  "loyalty_off",
  "loyalty_switch",
  "job_ended",
  "pending_lead",
  "assigned_only",
  "nothing_due",
  "more_than_due",
  "more_than_paid",
  "reason_required",
  "amount_invalid",
  "request_key_invalid",
  "request_key_used",
  "earn_percent_invalid",
  "expiry_months_invalid",
  "points_number_pending",
  "points_not_enough",
  "points_below_minimum",
  "points_sms_unavailable",
  "points_sms_not_sent",
  "points_code_missing",
  "points_code_invalid",
  "points_code_wrong",
  "points_code_expired",
  "points_code_used",
  "points_code_too_many_tries",
  "points_code_not_found",
  "points_need_manager",
  "points_use_redeem",
  "points_final_only",
  "points_entry_missing",
  "points_advance_cancelled_only",
  "points_refund_first",
  "sms_no_credits",
  "sms_mobile_invalid",
  "otp_too_many",
  "otp_wait",
  "mode_inactive",
  "voucher_points_together",
  "office_refunds",
  "pay_later_refund_first",
] as const;
export type PointsErrorKey = (typeof POINTS_ERRORS)[number];
const KNOWN = new Set<string>(POINTS_ERRORS);

export type PointsResult<T> = { ok: true; data: T } | { ok: false; errors: PointsErrorKey[] };

/** The shared code step's refusals (app.sms_otp_consume) as points keys. */
const OTP_HINTS: Record<string, string> = {
  otp_not_found: "points_code_missing",
  otp_not_verified: "points_code_missing",
  otp_used: "points_code_used",
  otp_expired: "points_code_expired",
};

/** The database's refusal as language keys (its HINT), else a general key from the error code. */
export function pointsErrorKeys(
  e: { hint?: string | null; code?: string | null } | null,
): PointsErrorKey[] {
  if (!e) return ["failed"];
  const parts = (e.hint ?? "")
    .split(",")
    .map((p) => OTP_HINTS[p.trim()] ?? p.trim())
    .filter((p) => KNOWN.has(p)) as PointsErrorKey[];
  if (parts.length) return parts;
  if (e.code === "42501") return ["not_allowed"];
  if (e.code === "22023") return ["value_invalid"];
  if (e.code === "P0002") return ["not_found"];
  return ["failed"];
}

/** The code check's answer (other than ok) as a language key. */
export function codeAnswerKey(answer: string): PointsErrorKey {
  const k = `points_code_${answer}`;
  return KNOWN.has(k) ? (k as PointsErrorKey) : "failed";
}

/** Points as typed: like money, up to 9 digits and 2 decimals, above zero ("1 point = 1 unit"). */
export function parsePoints(v: unknown): string | null {
  const s = typeof v === "number" ? String(v) : typeof v === "string" ? v.trim() : "";
  if (!/^[0-9]{1,9}(\.[0-9]{1,2})?$/.test(s)) return null;
  return Number(s) > 0 ? s : null;
}

/** A percentage from 0 to 100 with at most two decimals. */
export function parsePercent(v: unknown): string | null {
  const s = typeof v === "string" ? v.trim() : typeof v === "number" ? String(v) : "";
  if (!/^[0-9]{1,3}(\.[0-9]{1,2})?$/.test(s)) return null;
  return Number(s) <= 100 ? s : null;
}

/** Months from 1 to 120. */
export function parseMonths(v: unknown): number | null {
  const s = typeof v === "string" ? v.trim() : typeof v === "number" ? String(v) : "";
  if (!/^[0-9]{1,3}$/.test(s)) return null;
  const n = Number(s);
  return n >= 1 && n <= 120 ? n : null;
}

/** A minimum that may be zero. */
export function parseMinimum(v: unknown): string | null {
  const s = typeof v === "string" ? v.trim() : typeof v === "number" ? String(v) : "";
  if (/^0+(\.0{1,2})?$/.test(s)) return "0";
  return parsePoints(s);
}

export interface LoyaltySettings {
  is_loyalty_on: boolean;
  earn_percent: number;
  no_earn_workspace_ids: string[];
  is_earn_on_pay_later: boolean;
  expiry_months: number | null;
  is_voucher_with_points: boolean;
  min_redeem_points: number;
}

export type EntryKind =
  | "earn"
  | "advance"
  | "referral"
  | "compensation"
  | "correction_plus"
  | "refund"
  | "redeem"
  | "expire"
  | "reverse"
  | "correction_minus";

/** Points that end within 7 days, and what is needed to remind the customer (DL-6418). */
export interface PointsExpiring {
  points: number;
  on: string;
  /** WhatsApp number, digits with the country code; null when there is none or it may not be seen. */
  number: string | null;
  /** The company's own words, filled in; null: the product's own words. */
  text: string | null;
  /** The customer has a flag that means "do not contact": no reminder (DL-6428). */
  no_contact: boolean;
  reminded_at: string | null;
  reminded_by: string | null;
}

export interface PointsEndingList {
  total: number;
  customers: ({ id: string; name: string } & PointsExpiring)[];
}

export interface PointsCustomer {
  balance: number;
  available: number;
  batches: {
    id: string;
    kind: EntryKind;
    points: number;
    left: number;
    expires_on: string | null;
    created_at: string;
  }[];
  expiring: PointsExpiring | null;
  entries: {
    id: string;
    kind: EntryKind;
    points: number;
    expires_on: string | null;
    reason: string | null;
    created_at: string;
    job_id: string | null;
    job_number: string | null;
  }[];
}

export type PointsForJob =
  | { is_on: false }
  | { is_on: true; may_use: false }
  | {
      is_on: true;
      may_use: true;
      available: number;
      min_redeem: number;
      can_send_code: boolean;
      is_manager: boolean;
      is_number_pending: boolean;
      mobile_masked: string | null;
      lines: { id: string; amount: number; left: number; created_at: string }[];
    };
