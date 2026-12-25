// Vouchers, coupons, flash sales and VIP (Phase 3 section 5). Shared by the screens, the server
// actions and the tests. The database checks every rule again; these checks only save a round trip
// and give the same keys. HomeDesk checks and records a voucher; the discount itself is given in the
// company's billing software (assumption 03-5).

import { isValidPhone, toE164 } from "@/core/phone/phone";

export const VOUCHER_ERRORS = [
  "not_signed_in",
  "not_allowed",
  "value_invalid",
  "failed",
  "not_found",
  "job_ended",
  "reason_required",
  "amount_invalid",
  "request_key_invalid",
  "request_key_used",
  "name_required",
  "limit_invalid",
  "voucher_invalid",
  "voucher_value_invalid",
  "voucher_dates_invalid",
  "voucher_code_invalid",
  "voucher_code_taken",
  "voucher_hours_invalid",
  "voucher_where_required",
  "voucher_named_required",
  "voucher_named_unknown",
  "voucher_kind_fixed",
  "coupon_count_invalid",
  "voucher_code_unknown",
  "coupon_used",
  "voucher_needs_code",
  "voucher_pick_required",
  "voucher_not_allowed",
  "voucher_off",
  "voucher_not_started",
  "voucher_ended",
  "voucher_wrong_day",
  "voucher_wrong_hour",
  "voucher_not_here",
  "voucher_vip_only",
  "voucher_new_only",
  "voucher_not_for_customer",
  "voucher_below_minimum",
  "voucher_bill_below_invoice",
  "voucher_bill_closed",
  "voucher_points_together",
  "voucher_nothing_off",
  "voucher_uses_used_up",
  "voucher_customer_used_up",
  "voucher_budget_used_up",
  "voucher_one_per_job",
] as const;
export type VoucherErrorKey = (typeof VOUCHER_ERRORS)[number];
const KNOWN = new Set<string>(VOUCHER_ERRORS);

export type VoucherResult<T> = { ok: true; data: T } | { ok: false; errors: VoucherErrorKey[] };

/** The database's refusal as language keys (its HINT), else a general key from the error code. */
export function voucherErrorKeys(
  e: { hint?: string | null; code?: string | null } | null,
): VoucherErrorKey[] {
  if (!e) return ["failed"];
  const parts = (e.hint ?? "")
    .split(",")
    .map((p) => p.trim())
    .filter((p) => KNOWN.has(p)) as VoucherErrorKey[];
  if (parts.length) return parts;
  if (e.code === "42501") return ["not_allowed"];
  if (e.code === "22023") return ["value_invalid"];
  if (e.code === "P0002") return ["not_found"];
  return ["failed"];
}

export type VoucherKind = "percent_off" | "flat_off" | "free_delivery";
export type HowApplied = "staff_picks" | "automatic" | "code" | "coupon";
export type Audience = "everyone" | "vip" | "new_customers" | "named";

export const KINDS: readonly VoucherKind[] = ["percent_off", "flat_off", "free_delivery"];
export const HOWS: readonly HowApplied[] = ["staff_picks", "automatic", "code", "coupon"];
export const AUDIENCES: readonly Audience[] = ["everyone", "vip", "new_customers", "named"];

/** An amount as typed: up to 9 digits and 2 decimals, above zero. */
export function parseAmount(v: unknown): string | null {
  const s =
    typeof v === "number" ? String(v) : typeof v === "string" ? v.trim().replace(/,/g, "") : "";
  if (!/^[0-9]{1,9}(\.[0-9]{1,2})?$/.test(s)) return null;
  return Number(s) > 0 ? s : null;
}

/** An optional amount: blank is "no limit" (""), otherwise a valid amount, else null. */
export function parseOptionalAmount(v: unknown): string | null {
  if (typeof v === "string" && v.trim() === "") return "";
  return parseAmount(v);
}

/** An optional whole number of at least 1: blank is "no limit" (""), else null when not valid. */
export function parseOptionalCount(v: unknown): string | null {
  const s = typeof v === "string" ? v.trim() : typeof v === "number" ? String(v) : "";
  if (s === "") return "";
  if (!/^[0-9]{1,7}$/.test(s) || Number(s) < 1) return null;
  return String(Number(s));
}

/** A typed code: 3 to 30 capital letters, digits or dashes ("save10" becomes "SAVE10"). */
export function cleanVoucherCode(v: unknown): string | null {
  const s = typeof v === "string" ? v.trim().toUpperCase() : "";
  return /^[A-Z0-9-]{3,30}$/.test(s) ? s : null;
}

/** "HH:MM" from 00:00 to 23:59. */
export const isTime = (v: unknown): v is string =>
  typeof v === "string" && /^([01][0-9]|2[0-3]):[0-5][0-9]$/.test(v);

/**
 * Mobile numbers typed one per line or separated by commas (spaces inside are fine), as +country
 * numbers (standard 12.4, DL-2649). A number without a code takes the company's code.
 */
export function parseMobiles(v: unknown, countryCode = "+91"): string[] | null {
  if (typeof v !== "string") return null;
  const parts = v
    .split(/[\n,;]+/)
    .map((p) => p.trim())
    .filter((p) => /\d/.test(p))
    .map((p) => toE164(p, countryCode));
  if (parts.some((p) => !p || !isValidPhone(p, "mobile"))) return null;
  return [...new Set(parts as string[])];
}

/** The wall-clock parts of a moment in a time zone. */
function wallParts(ms: number, timeZone: string): number[] {
  const f = new Intl.DateTimeFormat("en-GB", {
    timeZone,
    hourCycle: "h23",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
  });
  const p = Object.fromEntries(f.formatToParts(new Date(ms)).map((x) => [x.type, x.value]));
  return [p.year, p.month, p.day, p.hour, p.minute, p.second].map((x) => Number(x ?? 0));
}

/**
 * A date and time as typed on the screen ("2026-12-05T17:00"), read in the company's time zone, as
 * an ISO moment. Null when not valid.
 */
export function localToIso(local: unknown, timeZone: string): string | null {
  if (typeof local !== "string") return null;
  const m = /^([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2})$/.exec(local.trim());
  if (!m) return null;
  const [y = 0, mo = 0, d = 0, h = 0, mi = 0] = m.slice(1).map(Number);
  const guess = Date.UTC(y, mo - 1, d, h, mi);
  if (Number.isNaN(guess)) return null;
  try {
    const w = wallParts(guess, timeZone);
    const [wy = 0, wmo = 0, wd = 0, wh = 0, wmi = 0, ws = 0] = w;
    const asUtc = Date.UTC(wy, wmo - 1, wd, wh, wmi, ws);
    const ms = guess - (asUtc - guess);
    const back = wallParts(ms, timeZone);
    if (back[0] !== y || back[1] !== mo || back[2] !== d || back[3] !== h || back[4] !== mi)
      return null;
    return new Date(ms).toISOString();
  } catch {
    return null;
  }
}

/** An ISO moment as the screen's "date and time" box shows it, in the company's time zone. */
export function isoToLocal(iso: string | null | undefined, timeZone: string): string {
  if (!iso) return "";
  const ms = Date.parse(iso);
  if (Number.isNaN(ms)) return "";
  const [y = 0, mo = 0, d = 0, h = 0, mi = 0] = wallParts(ms, timeZone);
  const p = (n: number) => String(n).padStart(2, "0");
  return `${y}-${p(mo)}-${p(d)}T${p(h)}:${p(mi)}`;
}

/** A voucher as the managers' list returns it. */
export interface VoucherRow {
  id: string;
  name: string;
  kind: VoucherKind;
  value: number | null;
  max_discount: number | null;
  min_invoice: number;
  workspace_ids: string[];
  branch_ids: string[];
  audience: Audience;
  named_customer_ids: string[];
  how_applied: "staff_picks" | "automatic" | "code";
  code: string | null;
  is_coupon: boolean;
  valid_from: string;
  valid_to: string;
  weekdays: number[] | null;
  time_from: string | null;
  time_to: string | null;
  budget: number | null;
  uses_limit: number | null;
  per_customer_limit: number | null;
  apply_role_ids: string[];
  is_active: boolean;
  is_used: boolean;
  uses: number;
  discount_given: number;
  coupons_made: number;
  coupons_used: number;
  created_at: string;
}

/** How a voucher is applied, as the form shows it (a coupon is its own choice). */
export const howOf = (v: Pick<VoucherRow, "how_applied" | "is_coupon">): HowApplied =>
  v.is_coupon ? "coupon" : v.how_applied;

/** A voucher offered on a job card. */
export interface OfferedVoucher {
  id: string;
  name: string;
  kind: VoucherKind;
  value: number | null;
  max_discount: number | null;
  min_invoice: number;
  audience: Audience;
  valid_to: string;
  is_flash: boolean;
  time_to: string | null;
  budget_left: number | null;
  is_automatic: boolean;
}

export interface VouchersForJob {
  is_open: boolean;
  is_vip: boolean;
  /** Empty where amounts are switched off for the reader at this location. */
  delivery_fee: number | null;
  points_block: boolean;
  use: {
    id: string;
    voucher_id: string;
    name: string;
    kind: VoucherKind;
    discount: number;
    created_at: string;
    by: string | null;
    is_coupon: boolean;
    may_remove: boolean;
  } | null;
  has_code_vouchers: boolean;
  vouchers: OfferedVoucher[];
}

/** What the voucher gives, in words ("10% off, up to ₹50", "₹300 off", "Free delivery"). */
export function describeVoucher(
  v: Pick<OfferedVoucher, "kind" | "value" | "max_discount">,
  money: (n: number) => string,
  t: (key: string, vars?: Record<string, string>) => string,
): string {
  if (v.kind === "free_delivery") return t("vouchers.kind.freeDeliveryShort");
  if (v.kind === "percent_off") {
    const pct = `${Number(v.value)}%`;
    return v.max_discount
      ? t("vouchers.describe.percentMax", { pct, max: money(Number(v.max_discount)) })
      : t("vouchers.describe.percent", { pct });
  }
  return t("vouchers.describe.flat", { amount: money(Number(v.value)) });
}

/** Coupon codes as a CSV file's text (one column, a header, then one code per line). */
export function couponCsv(codes: { code: string; used_at: string | null }[]): string {
  const lines = ["code,used"];
  for (const c of codes) lines.push(`${c.code},${c.used_at ? "yes" : "no"}`);
  return lines.join("\r\n") + "\r\n";
}
