// Referrals and promoter pay (Phase 3 section 7; DL-1400 to DL-1412): the shapes the screens read,
// the refusals the database gives, and small pure helpers. HomeDesk records what a promoter is
// owed; it never pays anyone.

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
import { errorCodesFrom } from "@/core/errors/codes";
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
  "nothing_to_pay",
  "note_invalid",
  "payment_changed",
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
  // One shared parser for every module (standard 6.1 §1.9, DL-3643); same answers as before.
  return errorCodesFrom<ReferralErrorKey>(e, KNOWN, { "42501": "not_allowed", P0002: "not_found" });
}

/** A whole number or an amount with up to two decimals, as typed (commas and spaces ignored); "" stays "". */
export function cleanNumber(input: string): string | null {
  const s = input.replace(/[,\s]/g, "");
  if (s === "") return "";
  return /^[0-9]{1,9}(\.[0-9]{1,2})?$/.test(s) ? s : null;
}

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
  /** Earned; a paid line taken back; a half of a take-back that did not fit; or given back again. */
  kind: "pay" | "take_back" | "carried" | "put_back";
  promoter_id: string;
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

/** What still comes off a promoter's next payment (DL-6041), whatever month is shown. */
export interface PromoterTakeBack {
  promoter_id: string;
  promoter: string;
  amount: string;
}

export interface PromoterPayPage {
  month: string;
  take_backs?: PromoterTakeBack[];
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
  // What waits to be taken back has its own list, and what was dropped was never paid: only "Settled",
  // the money that really went out, counts amounts below zero.
  for (const l of lines)
    if (l.status === "settled" || Number(l.amount) > 0)
      out[l.status] += Math.round(Number(l.amount) * 100);
  for (const s of LINE_STATUSES) out[s] = out[s] / 100;
  return out;
}

/** What is paid for the chosen lines: each promoter's pay less what comes off it, never below zero. */
export function promoterPayout(
  picked: PromoterPayLine[],
  takeBacks: PromoterTakeBack[],
): { total: number; taken: number } {
  const paise = (v: string) => Math.round(Number(v) * 100);
  const pay = new Map<string, number>();
  for (const l of picked) pay.set(l.promoter_id, (pay.get(l.promoter_id) ?? 0) + paise(l.amount));
  let total = 0;
  let taken = 0;
  for (const [id, amount] of pay) {
    const back = takeBacks.find((b) => b.promoter_id === id);
    const off = Math.min(amount, back ? paise(back.amount) : 0);
    taken += off;
    total += amount - off;
  }
  return { total: total / 100, taken: taken / 100 };
}

/** The words beside a line that is not simply pay; null for pay. */
export function lineNote(l: Pick<PromoterPayLine, "kind" | "amount">): string | null {
  if (l.kind === "pay") return null;
  if (l.kind !== "carried") return l.kind;
  return Number(l.amount) < 0 ? "carried_left" : "carried_now";
}

/** "YYYY-MM" moved by a number of months. */
export function shiftMonth(month: string, by: number): string {
  const [y, m] = month.split("-").map(Number);
  const d = new Date(Date.UTC(y ?? 2000, (m ?? 1) - 1 + by, 1));
  return `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, "0")}`;
}

export const isMonth = (v: unknown): v is string =>
  typeof v === "string" && /^\d{4}-(0[1-9]|1[0-2])$/.test(v);
