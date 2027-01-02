// Membership packages and the prepaid balance (Phase 3 section 6). Shared by the screens, the server
// actions and the tests. The database checks every rule again; these checks only save a round trip
// and give the same keys.

export const MEMBERSHIP_ERRORS = [
  "not_signed_in",
  "not_allowed",
  "value_invalid",
  "failed",
  "not_found",
  "name_required",
  "reason_required",
  "amount_invalid",
  "request_key_used",
  "branch_invalid",
  "customer_not_active",
  "mode_invalid",
  "mode_inactive",
  "membership_visits_invalid",
  "membership_workspaces_required",
  "membership_prepaid_invalid",
  "membership_days_invalid",
  "membership_package_off",
  "membership_lines_total",
  "membership_mode_invalid",
  "membership_expired",
  "visit_not_covered",
  "visit_job_not_completed",
  "visit_already_used",
  "visit_none_left",
  "visit_not_used",
  "extend_date_invalid",
  "membership_used",
  "membership_cancelled",
  "membership_mode_off",
] as const;
export type MembershipErrorKey = (typeof MEMBERSHIP_ERRORS)[number];
const KNOWN = new Set<string>(MEMBERSHIP_ERRORS);

export type MembershipResult<T> =
  { ok: true; data: T } | { ok: false; errors: MembershipErrorKey[] };

/** The database's refusal as language keys (its HINT), else a general key from the error code. */
export function membershipErrorKeys(
  e: { hint?: string | null; code?: string | null } | null,
): MembershipErrorKey[] {
  if (!e) return ["failed"];
  const parts = (e.hint ?? "")
    .split(",")
    .map((p) => p.trim())
    .filter((p) => KNOWN.has(p)) as MembershipErrorKey[];
  if (parts.length) return parts;
  if (e.code === "42501") return ["not_allowed"];
  if (e.code === "22023") return ["value_invalid"];
  if (e.code === "P0002") return ["not_found"];
  return ["failed"];
}

export const PACKAGE_KINDS = ["visit_bundle", "prepaid_balance", "both"] as const;
export type PackageKind = (typeof PACKAGE_KINDS)[number];
export const hasVisits = (k: PackageKind) => k !== "prepaid_balance";
export const hasPrepaid = (k: PackageKind) => k !== "visit_bundle";

/** Money as typed: up to 9 digits and 2 decimals. Zero allowed only when asked (a free package). */
export function parseMoney(v: unknown, allowZero = false): string | null {
  const s = (typeof v === "number" ? String(v) : typeof v === "string" ? v : "")
    .trim()
    .replace(/,/g, "");
  if (!/^[0-9]{1,9}(\.[0-9]{1,2})?$/.test(s)) return null;
  if (Number(s) === 0) return allowZero ? "0" : null;
  return s;
}

/** A whole number within the bounds, else null. */
export function parseWhole(v: unknown, min: number, max: number): number | null {
  const s = typeof v === "number" ? String(v) : typeof v === "string" ? v.trim() : "";
  if (!/^[0-9]{1,5}$/.test(s)) return null;
  const n = Number(s);
  return n >= min && n <= max ? n : null;
}

/** A calendar day as typed in a date box (YYYY-MM-DD). */
export const isDay = (v: unknown): v is string =>
  typeof v === "string" && /^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(v) && !Number.isNaN(Date.parse(v));

/** A wallet link's code: as the database makes it (letters, digits, - and _). */
export const isWalletCode = (v: unknown): v is string =>
  typeof v === "string" && /^[A-Za-z0-9_-]{40,64}$/.test(v);

export interface PackageRow {
  id: string;
  name: string;
  kind: PackageKind;
  visit_workspace_ids: string[];
  visits: number | null;
  prepaid_amount: number | null;
  price: number;
  valid_days: number;
  is_active: boolean;
  sold: number;
}

export interface PackagesList {
  may_manage: boolean;
  packages: PackageRow[];
  workspaces: { id: string; name: string }[];
}

export interface SoldMembership {
  id: string;
  name: string;
  starts_on: string;
  ends_on: string;
  is_live: boolean;
  is_expired: boolean;
  visits: number | null;
  visits_left: number | null;
  prepaid_amount: number | null;
  prepaid_left: number | null;
  price: number;
  /** The sale was cancelled (DL-6040): when, and the reason that was given. */
  cancelled_at: string | null;
  cancel_reason: string | null;
  /** Every visit and the whole balance are still there. */
  is_unused: boolean;
  /** For the Owner: how the sale was paid, and at which location. */
  paid?: Array<{ mode: string; amount: number }>;
  branch?: string | null;
  workspaces: string[];
}

export interface CustomerMemberships {
  prepaid_balance: number;
  memberships: SoldMembership[];
  may_sell: boolean;
  may_extend: boolean;
  may_cancel: boolean;
  may_share: boolean;
  packages: {
    id: string;
    name: string;
    kind: PackageKind;
    visits: number | null;
    prepaid_amount: number | null;
    price: number;
    valid_days: number;
  }[];
  modes: { id: string; name: string }[];
  branches: { id: string; name: string }[];
}

export interface MembershipsForJob {
  is_completed: boolean;
  may_change: boolean;
  on_job: SoldMembership | null;
  covering: SoldMembership[];
}

export type WalletPage =
  | { state: "not_found" | "expired" }
  | {
      state: "ok";
      company: string;
      currency: string | null;
      name: string;
      expires_at: string;
      points: {
        available: number;
        batches: { points: number; expires_on: string | null }[];
      } | null;
      prepaid_balance: number;
      pay_later: { owed: number; limit: number | null } | null;
      memberships: {
        name: string;
        ends_on: string;
        visits_left: number | null;
        prepaid_left: number | null;
        workspaces: string[];
      }[];
      /** For which work, and until when; null has no end (DL-6416). */
      free_delivery: { workspaces: string[]; ends_at: string | null }[];
    };

/** Sale lines as typed: each a mode and an amount; they must add up to the price. */
export function linesTotal(lines: { amount: string }[]): number {
  return Math.round(lines.reduce((s, l) => s + (Number(parseMoney(l.amount)) || 0), 0) * 100) / 100;
}
