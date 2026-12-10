// Referrals and promoter pay (Phase 3 section 7; DL-1400 to DL-1412): the shapes the screens read,
// the refusals the database gives, and small pure helpers. HomeDesk records what a promoter is
// owed; it never pays anyone.

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const isUuid = (v: unknown): v is string => typeof v === "string" && UUID.test(v);

/** Every reason the database gives for refusing a referral action; each has a sentence in referrals.errors. */
export const ERROR_KEYS = [
  "amount_invalid",
  "line_status_changed",
  "lines_required",
  "mobile_invalid",
  "name_required",
  "new_points_invalid",
  "not_allowed",
  "not_found",
  "not_new_customer",
  "not_signed_in",
  "note_invalid",
  "points_invalid",
  "promoter_exists",
  "promoter_inactive",
  "reason_required",
  "referral_exists",
  "referral_job_closed",
  "referral_not_waiting",
  "referrals_off",
  "referrer_not_customer",
  "referrer_required",
  "self_referral",
  "value_invalid",
  "voucher_invalid",
  "failed",
] as const;
export type ReferralErrorKey = (typeof ERROR_KEYS)[number];
export type ReferralResult<T = undefined> =
  { ok: true; data: T } | { ok: false; errors: ReferralErrorKey[] };

const KNOWN = new Set<string>(ERROR_KEYS);

/** A database refusal as error keys; unknown reasons become "failed", never raw text. */
export function errorKeysFrom(
  e: { hint?: string | null; code?: string | null } | null,
): ReferralErrorKey[] {
  if (!e) return ["failed"];
  const parts = (e.hint ?? "")
    .split(",")
    .map((p) => p.trim())
    .filter((p) => KNOWN.has(p)) as ReferralErrorKey[];
  if (parts.length) return parts;
  if (e.code === "42501") return ["not_allowed"];
  if (e.code === "P0002") return ["not_found"];
  return ["failed"];
}

/** A whole number or an amount with up to two decimals, as typed (commas and spaces ignored); "" stays "". */
export function cleanNumber(input: string): string | null {
  const s = input.replace(/[,\s]/g, "");
  if (s === "") return "";
  return /^[0-9]{1,9}(\.[0-9]{1,2})?$/.test(s) ? s : null;
}

/** Digits of a typed mobile number (spaces, dashes and a leading + dropped), or null. */
/**
 * A typed mobile for the server: digits, keeping a leading + of a +country number (DL-2641); the
 * database turns it into the stored +country number.
 */
export function cleanMobile(input: string): string | null {
  const s = input.replace(/[\s\-()]/g, "");
  const plus = s.startsWith("+");
  const digits = s.replace(/^\+/, "");
  if (!/^[0-9]{6,15}$/.test(digits)) return null;
  return plus ? `+${digits}` : digits;
}

export const NEW_CUSTOMER_REWARDS = ["none", "points", "voucher"] as const;
export type NewCustomerReward = (typeof NEW_CUSTOMER_REWARDS)[number];

export interface ReferralSettings {
  is_referrals_on: boolean;
  referrer_reward_points: string;
  new_customer_reward: NewCustomerReward;
  new_customer_reward_points: string | null;
  new_customer_voucher_id: string | null;
  promoter_pay_amount: string | null;
}

/** A company voucher the new customer can be given (id and name only). */
export interface VoucherChoice {
  id: string;
  name: string;
}

export interface Promoter {
  id: string;
  is_staff: boolean;
  staff_id: string | null;
  name: string;
  mobile: string;
  is_active: boolean;
  referrals: number;
}

export interface PromotersPage {
  promoters: Promoter[];
  staff: Array<{ id: string; name: string }>;
}

export interface ReferrerMatch {
  kind: "customer" | "promoter";
  id: string;
  name: string;
}

export type ReferralStatus = "waiting" | "rewarded" | "cancelled";

export interface JobReferral {
  is_referrals_on: boolean;
  can_record: boolean;
  can_cancel: boolean;
  referral: {
    id: string;
    status: ReferralStatus;
    kind: "customer" | "promoter";
    name: string | null;
    rewarded_at: string | null;
    rewarded_job_number: string | null;
    voucher_name?: string | null;
    /** The sale the voucher was given on was cut to zero: do not apply it (DL-1414). */
    voucher_taken_back?: boolean;
    cancel_reason: string | null;
  } | null;
}

export const LINE_STATUSES = ["pending_approval", "approved", "rejected", "settled"] as const;
export type LineStatus = (typeof LINE_STATUSES)[number];

export interface PromoterPayLine {
  id: string;
  amount: string;
  status: LineStatus;
  earned_on: string;
  promoter: string;
  is_staff: boolean;
  is_mine: boolean;
  job_id: string;
  job_number: string;
  branch_id: string;
  reject_reason: string | null;
  settle_note: string | null;
  settled_at: string | null;
  can_decide: boolean;
  can_settle: boolean;
}

export interface PromoterPayPage {
  month: string;
  lines: PromoterPayLine[];
}

/** Totals per status, in whole paise added then shown as money (no floating drift). */
export function totalsByStatus(lines: PromoterPayLine[]): Record<LineStatus, number> {
  const out: Record<LineStatus, number> = {
    pending_approval: 0,
    approved: 0,
    rejected: 0,
    settled: 0,
  };
  for (const l of lines) out[l.status] += Math.round(Number(l.amount) * 100);
  for (const s of LINE_STATUSES) out[s] = out[s] / 100;
  return out;
}

/** "YYYY-MM" moved by a number of months. */
export function shiftMonth(month: string, by: number): string {
  const [y, m] = month.split("-").map(Number);
  const d = new Date(Date.UTC(y ?? 2000, (m ?? 1) - 1 + by, 1));
  return `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, "0")}`;
}

export const isMonth = (v: unknown): v is string =>
  typeof v === "string" && /^\d{4}-(0[1-9]|1[0-2])$/.test(v);
