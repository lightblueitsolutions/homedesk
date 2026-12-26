// Driver pay (Phase 2 section 8): the shapes the screens read, the refusals the database gives, and
// small pure helpers. HomeDesk works out and records what drivers are owed; it never pays them.

import { t } from "@/core/i18n";
import { errorCodesFrom } from "@/core/errors/codes";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
export const isUuid = (v: unknown): v is string => typeof v === "string" && UUID.test(v);
export const isDay = (v: unknown): v is string =>
  typeof v === "string" &&
  /^\d{4}-\d{2}-\d{2}$/.test(v) &&
  !Number.isNaN(Date.parse(`${v}T00:00:00Z`));

/** Every reason the database gives for refusing a driver pay action; each has a sentence in driverPay.errors. */
export const ERROR_KEYS = [
  "amount_invalid",
  "collector_invalid",
  "correct_original",
  "correction_too_large",
  "driver_changed_confirm",
  "job_ended",
  "mode_inactive",
  "mode_invalid",
  "name_required",
  "name_taken",
  "no_outside_driver",
  "not_a_driver",
  "not_allowed",
  "not_found",
  "not_signed_in",
  "own_payout",
  "pay_exists",
  "pay_job_cancelled",
  "payout_not_approved",
  "payout_not_calculated",
  "payouts_required",
  "profile_paused",
  "reason_required",
  "reference_invalid",
  "request_key_used",
  "rule_amount_required",
  "rule_band_order",
  "rule_band_required",
  "rule_distance_required",
  "rule_percent_required",
  "rule_value_invalid",
  "rules_required",
  "rules_too_many",
  "tip_mode_invalid",
  "use_override",
  "value_invalid",
  "failed",
] as const;
export type DriverPayErrorKey = (typeof ERROR_KEYS)[number];
export type DriverPayResult<T = undefined> =
  { ok: true; data: T } | { ok: false; errors: DriverPayErrorKey[] };

const KNOWN = new Set<string>(ERROR_KEYS);

/** A database refusal as error keys; unknown reasons become "failed", never raw text. */
export function errorKeysFrom(
  e: { hint?: string | null; code?: string | null } | null,
): DriverPayErrorKey[] {
  // One shared parser for every module (standard 6.1 §1.9, DL-3643); same answers as before.
  return errorCodesFrom<DriverPayErrorKey>(e, KNOWN, { "42501": "not_allowed" });
}

// ---------------------------------------------------------------- profiles and rules (section 8.2)

export const RULE_TYPES = [
  "flat_per_delivery",
  "distance_minimum",
  "distance_band",
  "order_value_band",
  "delivery_fee_share",
  "full_time_fixed",
] as const;
export type RuleType = (typeof RULE_TYPES)[number];

export const RULE_FIELDS = [
  "amount",
  "percent",
  "minimum_amount",
  "included_km",
  "per_km_amount",
  "from_km",
  "to_km",
  "from_value",
  "to_value",
] as const;
export type RuleField = (typeof RULE_FIELDS)[number];

/** The boxes each rule type shows, in order. Order-value bands pay an amount or a percent. */
export const FIELDS_OF: Record<RuleType, RuleField[]> = {
  flat_per_delivery: ["amount"],
  distance_minimum: ["minimum_amount", "included_km", "per_km_amount"],
  distance_band: ["from_km", "to_km", "amount"],
  order_value_band: ["from_value", "to_value", "amount", "percent"],
  delivery_fee_share: ["percent"],
  full_time_fixed: ["amount"],
};

/** A rule as the editor holds it: every box as typed. */
export interface RuleDraft {
  key: string;
  rule_type: RuleType;
  /** Order-value bands only: whether the band pays an amount or a percent of the order value. */
  pays: "amount" | "percent";
  values: Record<RuleField, string>;
}

export interface ProfileDraft {
  profile_id: string | null;
  name: string;
  is_tips_pass_through: boolean;
  is_full_time: boolean;
  rules: RuleDraft[];
}

/** A rule as the database returns it (numbers). */
export type SavedRule = { rule_type: RuleType } & Partial<
  Record<RuleField, number | string | null>
>;

export interface ProfileRow {
  id: string;
  name: string;
  is_tips_pass_through: boolean;
  is_full_time: boolean;
  is_active: boolean;
  rules: SavedRule[];
  driver_count: number;
  line_count: number;
}

export interface DriverRow {
  kind: "staff" | "external";
  id: string;
  name: string;
  detail: string | null;
  is_active: boolean;
  profile_id: string | null;
}

export interface ProfilesData {
  can_manage: boolean;
  profiles: ProfileRow[];
  drivers: DriverRow[];
}

export interface Preview {
  amount: number;
  parts: Array<{ rule_type: RuleType; amount: number }>;
  distance_km: number | null;
  is_distance_known: boolean;
  order_value: number;
  delivery_fee: number;
  tip_amount: number;
  payout_amount: number;
}

let seq = 0;
const nextKey = () => `r${Date.now().toString(36)}${(seq++).toString(36)}`;

const emptyValues = (): Record<RuleField, string> =>
  Object.fromEntries(RULE_FIELDS.map((f) => [f, ""])) as Record<RuleField, string>;

export function newRule(type: RuleType = "flat_per_delivery"): RuleDraft {
  return { key: nextKey(), rule_type: type, pays: "amount", values: emptyValues() };
}

export function emptyProfile(): ProfileDraft {
  return {
    profile_id: null,
    name: "",
    is_tips_pass_through: true,
    is_full_time: false,
    rules: [newRule()],
  };
}

const num = (v: number | string | null | undefined): string =>
  v === null || v === undefined || v === "" ? "" : String(Number(v));

export function draftFromProfile(p: ProfileRow): ProfileDraft {
  return {
    profile_id: p.id,
    name: p.name,
    is_tips_pass_through: p.is_tips_pass_through,
    is_full_time: p.is_full_time,
    rules: p.rules.map((r) => {
      const values = emptyValues();
      for (const f of RULE_FIELDS) values[f] = num(r[f]);
      return {
        key: nextKey(),
        rule_type: r.rule_type,
        pays:
          r.percent !== null && r.percent !== undefined && r.percent !== "" ? "percent" : "amount",
        values,
      };
    }),
  };
}

/** The boxes a rule shows now (an order-value band shows either its amount or its percent). */
export function visibleFields(r: RuleDraft): RuleField[] {
  return FIELDS_OF[r.rule_type].filter((f) => {
    if (r.rule_type !== "order_value_band") return true;
    if (f === "amount") return r.pays === "amount";
    if (f === "percent") return r.pays === "percent";
    return true;
  });
}

/** The rules as the database takes them: only the shown boxes, empty boxes left out. */
export function rulesArgs(rules: RuleDraft[]): Array<Record<string, string>> {
  return rules.map((r) => {
    const out: Record<string, string> = { rule_type: r.rule_type };
    for (const f of visibleFields(r)) {
      const v = r.values[f].trim().replace(/,/g, "");
      if (v !== "") out[f] = v;
    }
    return out;
  });
}

export function profileArgs(d: ProfileDraft): Record<string, unknown> {
  return {
    profile_id: d.profile_id,
    name: d.name.trim(),
    is_tips_pass_through: d.is_tips_pass_through,
    is_full_time: d.is_full_time,
    rules: rulesArgs(d.rules),
  };
}

/** A plain number as typed: at most two decimals, never negative. */
export const isPlainNumber = (v: string) =>
  /^[0-9]{1,9}(\.[0-9]{1,2})?$/.test(v.trim().replace(/,/g, ""));

/** What the screen can say before asking the database (the database checks again). */
export function draftProblems(d: ProfileDraft): DriverPayErrorKey[] {
  const out = new Set<DriverPayErrorKey>();
  if (d.name.trim().length < 2) out.add("name_required");
  if (!d.rules.length) out.add("rules_required");
  for (const r of d.rules) {
    for (const f of visibleFields(r)) {
      const v = r.values[f].trim();
      if (v !== "" && !isPlainNumber(v)) out.add("rule_value_invalid");
    }
  }
  return [...out];
}

/** One short line that says what a saved rule pays. */
export function ruleText(r: SavedRule, money: (n: number) => string): string {
  const n = (f: RuleField) => Number(r[f] ?? 0);
  const has = (f: RuleField) => r[f] !== null && r[f] !== undefined && r[f] !== "";
  switch (r.rule_type) {
    case "flat_per_delivery":
      return t("driverPay.ruleText.flat", { amount: money(n("amount")) });
    case "full_time_fixed":
      return t("driverPay.ruleText.fullTime", { amount: money(n("amount")) });
    case "distance_minimum":
      return t("driverPay.ruleText.distanceMinimum", {
        minimum: money(n("minimum_amount")),
        km: n("included_km"),
        rate: money(n("per_km_amount")),
      });
    case "distance_band":
      return has("to_km")
        ? t("driverPay.ruleText.distanceBand", {
            from: n("from_km"),
            to: n("to_km"),
            amount: money(n("amount")),
          })
        : t("driverPay.ruleText.distanceBandOpen", {
            from: n("from_km"),
            amount: money(n("amount")),
          });
    case "order_value_band": {
      const pay = has("percent")
        ? t("driverPay.ruleText.percentOfOrder", { percent: n("percent") })
        : money(n("amount"));
      return has("to_value")
        ? t("driverPay.ruleText.orderBand", {
            from: money(n("from_value")),
            to: money(n("to_value")),
            pay,
          })
        : t("driverPay.ruleText.orderBandOpen", { from: money(n("from_value")), pay });
    }
    case "delivery_fee_share":
      return t("driverPay.ruleText.feeShare", { percent: n("percent") });
  }
}

// ---------------------------------------------------------------- payout lines (section 8.3)

export type PayoutStatus = "calculated" | "approved" | "settled";
export const PAYOUT_STATUSES: PayoutStatus[] = ["calculated", "approved", "settled"];

export interface PayoutLine {
  id: string;
  line_kind: "payout" | "correction";
  status: PayoutStatus;
  branch_id: string;
  branch_name: string | null;
  staff_id: string | null;
  external_driver_id: string | null;
  driver_name: string | null;
  is_external: boolean;
  profile_name: string | null;
  job_numbers: string[];
  first_job_id: string | null;
  calculated_amount: number;
  override_amount: number | null;
  override_reason: string | null;
  tip_amount: number;
  payout_amount: number;
  distance_km: number | null;
  is_distance_known: boolean;
  order_value: number | null;
  delivery_fee: number | null;
  parts: Array<{ rule_type: RuleType; amount: number }>;
  correction_kind: "tip" | "correction" | null;
  is_full_time: boolean;
  /** Entered by a person for a driver without a profile (DL-5927); `reason` says why. */
  is_entered?: boolean;
  corrects_payout_id: string | null;
  reason: string | null;
  is_driver_changed: boolean;
  business_date: string;
  created_at: string;
  approved_at: string | null;
  approved_by_name: string | null;
  settled_at: string | null;
  settled_by_name: string | null;
  can_settle?: boolean;
  can_override?: boolean;
}

export interface PayoutsPage {
  can_settle: boolean;
  /** The Owner, people who manage profiles, and branch managers give drivers a profile. */
  can_assign: boolean;
  branches: Array<{ id: string; name: string }>;
  lines: PayoutLine[];
}

export interface PayoutFilters {
  status: PayoutStatus | null;
  branchId: string | null;
  from: string | null;
  to: string | null;
}

export interface Mine {
  profile_name: string | null;
  owed_amount: number;
  approved_amount: number;
  lines: PayoutLine[];
}

export interface JobTip {
  id: string;
  kind: string;
  amount: number;
  signed_amount: number;
  mode_name: string;
  is_cash_like: boolean;
  reference: string | null;
  collected_by_name: string | null;
  reason: string | null;
  corrects_payment_id: string | null;
  created_at: string;
}

export interface JobDriverPay {
  job_id: string;
  can_record_tip: boolean;
  /** The outside driver has no pay recorded for this order, and the person may enter it (DL-5927). */
  can_enter_pay?: boolean;
  tips_total: number;
  tips: JobTip[];
  modes: Array<{ id: string; name: string; is_cash_like: boolean }>;
  collectors: Array<{ staff_id: string; name: string; is_me: boolean }>;
  external_driver: { id: string; name: string } | null;
  lines: PayoutLine[];
}

/** Lines of the chosen ids that can take the given step. */
export function movable(lines: PayoutLine[], selected: Set<string>, to: "approved" | "settled") {
  const from: PayoutStatus = to === "approved" ? "calculated" : "approved";
  return lines.filter(
    (l) =>
      selected.has(l.id) &&
      l.can_settle &&
      l.status === from &&
      // A line whose driver changed is approved only once its amount is confirmed (DL-767).
      !(to === "approved" && needsConfirm(l)),
  );
}

/** The trip went to another driver after this line was made and nobody has set its amount yet. */
export const needsConfirm = (l: PayoutLine) =>
  l.line_kind === "payout" && l.is_driver_changed && l.override_amount === null;

/** Total owed per driver for a list of lines (the settle dialog shows it). */
export function totalsByDriver(lines: PayoutLine[]): Array<{ name: string; amount: number }> {
  const m = new Map<string, { name: string; amount: number }>();
  for (const l of lines) {
    const id = l.staff_id ?? l.external_driver_id ?? "";
    const cur = m.get(id) ?? { name: l.driver_name ?? "", amount: 0 };
    cur.amount = Math.round((cur.amount + Number(l.payout_amount)) * 100) / 100;
    m.set(id, cur);
  }
  return [...m.values()].sort((a, b) => a.name.localeCompare(b.name));
}

export function statusTone(s: PayoutStatus): "warn" | "info" | "brand" {
  return s === "calculated" ? "warn" : s === "approved" ? "info" : "brand";
}
