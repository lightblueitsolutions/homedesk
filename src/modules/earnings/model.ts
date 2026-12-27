// Earnings (Phase 1 section 10): the shapes the screens read, the refusals the database gives, and
// small pure helpers. HomeDesk works out and records staff incentives; it never pays them.

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
export const isUuid = (v: unknown): v is string => typeof v === "string" && UUID.test(v);
export const isMonth = (v: unknown): v is string =>
  typeof v === "string" && /^\d{4}-(0[1-9]|1[0-2])$/.test(v);
export const isDay = (v: unknown): v is string =>
  typeof v === "string" &&
  /^\d{4}-\d{2}-\d{2}$/.test(v) &&
  !Number.isNaN(Date.parse(`${v}T00:00:00Z`));

/** Every reason the database gives for refusing an earnings action; each has a sentence in earnings.errors. */
export const ERROR_KEYS = [
  "already_continued",
  "already_disputed",
  "amount_invalid",
  "branches_required",
  "dates_invalid",
  "dispute_decided",
  "end_before_lines",
  "end_date_invalid",
  "job_not_finished",
  "job_not_found",
  "lead_invalid",
  "line_disputed",
  "line_not_paid",
  "line_paid",
  "line_status_changed",
  "lines_required",
  "measure_invalid",
  "more_than_paid",
  "new_amount_invalid",
  "not_allowed",
  "not_found",
  "not_signed_in",
  "note_invalid",
  "note_required",
  "nothing_to_pay",
  "order_number_required",
  "own_dispute",
  "own_line",
  "paid_by_other",
  "payment_changed",
  "percent_invalid",
  "plan_amounts_invalid",
  "plan_ended",
  "reason_required",
  "roles_required",
  "rule_name_invalid",
  "rule_name_taken",
  "rule_scope_invalid",
  "rule_used",
  "shares_invalid",
  "shares_not_used",
  "shares_total",
  "signer_here",
  "staff_invalid",
  "staff_required",
  "team_not_allowed",
  "team_reason_required",
  "team_unchanged",
  "tiers_invalid",
  "value_invalid",
  "workspaces_required",
  "failed",
] as const;
export type EarningsErrorKey = (typeof ERROR_KEYS)[number];
export type EarningsResult<T = undefined> =
  { ok: true; data: T } | { ok: false; errors: EarningsErrorKey[] };

const KNOWN = new Set<string>(ERROR_KEYS);

/** A database refusal as error keys; unknown reasons become "failed", never raw text. */
export function errorKeysFrom(
  e: { hint?: string | null; code?: string | null } | null,
): EarningsErrorKey[] {
  if (!e) return ["failed"];
  const parts = (e.hint ?? "")
    .split(",")
    .map((p) => p.trim())
    .filter((p) => KNOWN.has(p)) as EarningsErrorKey[];
  if (parts.length) return parts;
  if (e.code === "42501") return ["not_allowed"];
  return ["failed"];
}

/** "plan_orders" is the recurring order rule: one amount for the first order of a plan, another for later ones. */
export type Basis = "percent_of_sales" | "flat_per_job" | "tiered" | "plan_orders";
export type WhoEarns = "job_team" | "first_entry" | "plan_signer";
/** How long a recurring order rule pays: the first 12 months of the plan, or the whole plan. */
export type EarningWindow = "12_months" | "plan";
export type TierMeasure = "jobs_this_month" | "sales_this_month";
export type LineStatus = "pending_approval" | "approved" | "rejected" | "settled";
export const LINE_STATUSES: LineStatus[] = ["pending_approval", "approved", "settled", "rejected"];
/** What the list can be narrowed to: a status, or the lines with an open dispute. */
export type LineFilter = LineStatus | "disputed";
export const LINE_FILTERS: LineFilter[] = [...LINE_STATUSES, "disputed"];
export type DisputeDecision = "keep" | "change" | "reject";
export const DISPUTE_DECISIONS: DisputeDecision[] = ["keep", "change", "reject"];

export interface Dispute {
  id: string;
  /** "closed" = the order changed and the line was worked out again: nobody decided. */
  status: "open" | "kept" | "changed" | "rejected" | "closed";
  reason: string;
  old_amount: number;
  new_amount: number | null;
  decision_note: string | null;
  decided_by: string | null;
  decided_at: string | null;
  created_at: string;
}

export interface Tier {
  from_value: string;
  to_value: string;
  tier_amount: string;
  tier_percent: string;
  /** Whether this tier pays a flat amount or a % of the job's recorded sales. */
  kind: "amount" | "percent";
}

/** The rule as the editor holds it (strings, as typed). */
export interface RuleDraft {
  rule_id: string | null;
  rule_name: string;
  is_all_branches: boolean;
  branch_ids: string[];
  workspace_ids: string[];
  who_earns: WhoEarns;
  is_all_roles: boolean;
  role_ids: string[];
  basis: Basis;
  percent: string;
  flat_amount: string;
  tier_measure: TierMeasure;
  tiers: Tier[];
  first_amount: string;
  later_amount: string;
  earning_window: EarningWindow;
  active_from: string;
  active_to: string;
  is_active: boolean;
  is_used: boolean;
}

/** A rule as the database returns it. */
export interface RuleData {
  id: string;
  rule_name: string;
  is_all_branches: boolean;
  branch_ids: string[];
  workspace_ids: string[];
  who_earns: WhoEarns;
  is_all_roles: boolean;
  role_ids: string[];
  basis: Basis;
  percent: number | null;
  flat_amount: number | null;
  tier_measure: TierMeasure | null;
  first_amount?: number | null;
  later_amount?: number | null;
  earning_window?: EarningWindow | null;
  active_from: string;
  active_to: string | null;
  is_active: boolean;
  is_used?: boolean;
  tiers: Array<{
    from_value: number;
    to_value: number | null;
    tier_amount: number | null;
    tier_percent: number | null;
  }>;
}

export interface RuleRow {
  id: string;
  rule_name: string;
  basis: Basis;
  who_earns: WhoEarns;
  percent: number | null;
  flat_amount: number | null;
  tier_measure: TierMeasure | null;
  first_amount?: number | null;
  later_amount?: number | null;
  earning_window?: EarningWindow | null;
  active_from: string;
  active_to: string | null;
  is_active: boolean;
  is_used: boolean;
  is_current: boolean;
  workspace_names: string[];
  is_all_branches: boolean;
  branch_count: number;
  line_count: number;
}

/** A running recurring order whose signer left, and what the Owner decided about it. */
export interface Leaver {
  plan_id: string;
  customer_name: string | null;
  branch_name: string;
  workspace_name: string;
  signer_id: string;
  signer_name: string;
  left_on: string;
  plan_ends_on: string;
  continued: null | {
    name: string;
    ends_on: string;
    reason: string;
    is_signer: boolean;
    has_left: boolean;
  };
  people: Array<{ id: string; name: string }>;
}

export interface Options {
  today: string;
  workspaces: Array<{
    id: string;
    name: string;
    is_active: boolean;
    team_split: "equal" | "set_percentages";
    is_lead_worker_used: boolean;
    lead_worker_share_percent: number;
  }>;
  branches: Array<{ id: string; name: string; is_active: boolean }>;
  roles: Array<{ id: string; name: string }>;
}

export interface PreviewLine {
  staff_id?: string;
  label: string;
  is_lead: boolean;
  measure?: number;
  tier?: number;
  /** Recurring order rule: the first finished order of the plan, or a later one. */
  place?: "first" | "later" | null;
  rule_amount: number;
  share_percent: number;
  amount: number;
  split: string;
  note?: string;
}

export interface Preview {
  mode: "job" | "amount";
  applies: boolean;
  reason?: string;
  job_number?: string;
  sales?: number;
  split?: string;
  lines: PreviewLine[];
}

export interface Line {
  id: string;
  job_id: string;
  job_number: string;
  staff_id: string;
  staff_name: string | null;
  rule_id: string;
  rule_name: string;
  branch_name: string | null;
  line_kind: "earning" | "correction";
  /** The amount to pay: what a dispute decided, or else what the rule gave. */
  amount: number;
  /** What the rule gave, when a dispute changed it. */
  first_amount?: number | null;
  origin?: "calculated" | "by_hand" | "carried";
  correct_reason?: string | null;
  made_reason?: string | null;
  dispute?: Dispute | null;
  status: LineStatus;
  earned_on: string;
  reject_reason: string | null;
  is_system_rejection: boolean;
  decided_at: string | null;
  settled_at: string | null;
  settle_note: string | null;
  share_percent: number | null;
  sales: number | null;
  basis: Basis | null;
  is_lead: boolean | null;
  tier: number | null;
  place?: "first" | "later" | null;
  note: string | null;
  created_at: string;
  can_decide?: boolean;
  can_settle?: boolean;
  can_dispute?: boolean;
  can_decide_dispute?: boolean;
  can_correct?: boolean;
  /** Its dispute is open, so a payment of this person leaves it out. */
  held_by_dispute?: boolean;
  /** The reader raised this amount by hand, so somebody else marks it paid. */
  settle_by_other?: boolean;
  /** Only the person themselves could decide the open dispute: another Owner is needed. */
  nobody_can_decide?: boolean;
}

/** What marking the chosen lines settled comes to, line by line and per person. */
export interface SettlePreview {
  total: number;
  people: Array<{
    staff_id: string;
    name: string;
    added: number;
    taken_off: number;
    pays: number;
    waits: number;
    lines: Array<{
      line_id: string;
      job_number: string;
      amount: number;
      used: number;
      what: "pay" | "take" | "split" | "waits" | "disputed" | "by_you" | "not_approved";
      earned_on: string;
      reason: string | null;
    }>;
  }>;
}

export interface Totals {
  pending_approval: number;
  approved: number;
  settled: number;
  rejected: number;
  count?: number;
  disputed_count?: number;
}

export interface LinesPage {
  lines: Line[];
  totals: Totals;
  people: Array<{ id: string; name: string }>;
  branches: Array<{ id: string; name: string }>;
  can_approve: boolean;
  can_settle: boolean;
  /** The Owner: may raise an amount and mark it paid too. */
  may_pay_raised: boolean;
  is_truncated: boolean;
}

export interface Mine {
  month: string;
  lines: Line[];
  /** What will be taken off the next payment, of every month. */
  to_take_back?: Line[];
  totals: Totals;
  unpaid_total: number;
}

export interface JobEarnings {
  lines: Line[];
  shares: null | {
    can_edit: boolean;
    team: Array<{ staff_id: string; name: string; share_percent: number | null }>;
  };
  /** For somebody who may correct who did this finished order. */
  team_fix?: null | {
    is_team_allowed: boolean;
    is_lead_worker_used: boolean;
    may_be_nobody: boolean;
    assigned: string | null;
    accompanying: string[];
    lead: string | null;
    people: Array<{ id: string; name: string; has_left: boolean }>;
  };
}

export interface LineFilters {
  status: LineFilter | null;
  staffId: string | null;
  month: string | null;
  branchId: string | null;
}

/** A number as the database accepts it: up to 9 digits and 2 decimals, not negative. */
export function parseNumber(input: string): string | null {
  const s = input.trim().replace(/,/g, "");
  return /^[0-9]{1,9}(\.[0-9]{1,2})?$/.test(s) ? s : null;
}

/** An empty draft for a new rule (Phase 1 section 10.2 defaults). */
export function emptyDraft(today: string): RuleDraft {
  return {
    rule_id: null,
    rule_name: "",
    is_all_branches: true,
    branch_ids: [],
    workspace_ids: [],
    who_earns: "job_team",
    is_all_roles: true,
    role_ids: [],
    basis: "flat_per_job",
    percent: "",
    flat_amount: "",
    tier_measure: "jobs_this_month",
    tiers: [emptyTier("1")],
    first_amount: "",
    later_amount: "",
    earning_window: "12_months",
    active_from: today,
    active_to: "",
    is_active: true,
    is_used: false,
  };
}

export function emptyTier(from: string): Tier {
  return { from_value: from, to_value: "", tier_amount: "", tier_percent: "", kind: "amount" };
}

const str = (n: number | null | undefined) => (n === null || n === undefined ? "" : String(n));

/** A saved rule, ready to edit. */
export function draftFromRule(r: RuleData): RuleDraft {
  return {
    rule_id: r.id,
    rule_name: r.rule_name,
    is_all_branches: r.is_all_branches,
    branch_ids: r.branch_ids ?? [],
    workspace_ids: r.workspace_ids ?? [],
    who_earns: r.who_earns,
    is_all_roles: r.is_all_roles,
    role_ids: r.role_ids ?? [],
    basis: r.basis,
    percent: str(r.percent),
    flat_amount: str(r.flat_amount),
    tier_measure: r.tier_measure ?? "jobs_this_month",
    tiers: r.tiers?.length
      ? r.tiers.map((t) => ({
          from_value: str(t.from_value),
          to_value: str(t.to_value),
          tier_amount: str(t.tier_amount),
          tier_percent: str(t.tier_percent),
          kind: t.tier_percent !== null && t.tier_percent !== undefined ? "percent" : "amount",
        }))
      : [emptyTier("1")],
    first_amount: str(r.first_amount),
    later_amount: str(r.later_amount),
    earning_window: r.earning_window ?? "12_months",
    active_from: r.active_from,
    active_to: r.active_to ?? "",
    is_active: r.is_active,
    is_used: Boolean(r.is_used),
  };
}

/** What the screen sends to the database for a save or a preview. Only the basis's own fields go. */
export function ruleArgs(d: RuleDraft): Record<string, unknown> {
  const args: Record<string, unknown> = {
    rule_name: d.rule_name.trim(),
    is_all_branches: d.is_all_branches,
    branch_ids: d.is_all_branches ? [] : d.branch_ids,
    workspace_ids: d.workspace_ids,
    who_earns: d.who_earns,
    is_all_roles: d.is_all_roles,
    role_ids: d.is_all_roles ? [] : d.role_ids,
    basis: d.basis,
    active_from: d.active_from,
    active_to: d.active_to || null,
    is_active: d.is_active,
  };
  if (d.rule_id) args.rule_id = d.rule_id;
  if (d.basis === "percent_of_sales") args.percent = d.percent.trim();
  if (d.basis === "flat_per_job") args.flat_amount = d.flat_amount.trim();
  if (d.basis === "plan_orders") {
    args.first_amount = d.first_amount.trim();
    args.later_amount = d.later_amount.trim();
    args.earning_window = d.earning_window;
  }
  if (d.basis === "tiered") {
    args.tier_measure = d.tier_measure;
    args.tiers = d.tiers.map((t) => ({
      from_value: t.from_value.trim(),
      to_value: t.to_value.trim() || null,
      tier_amount: t.kind === "amount" ? t.tier_amount.trim() : null,
      tier_percent: t.kind === "percent" ? t.tier_percent.trim() : null,
    }));
  }
  return args;
}

/** Checks the screen can make before asking the database (which checks everything again). */
export function draftProblems(d: RuleDraft): EarningsErrorKey[] {
  const out: EarningsErrorKey[] = [];
  const name = d.rule_name.trim();
  if (name.length < 2 || name.length > 80) out.push("rule_name_invalid");
  if (!d.workspace_ids.length) out.push("workspaces_required");
  if (!d.is_all_branches && !d.branch_ids.length) out.push("branches_required");
  if (!d.is_all_roles && !d.role_ids.length) out.push("roles_required");
  if (d.basis === "percent_of_sales") {
    const p = parseNumber(d.percent);
    if (!p || Number(p) <= 0 || Number(p) > 100) out.push("percent_invalid");
  }
  if (d.basis === "flat_per_job") {
    const a = parseNumber(d.flat_amount);
    if (!a || Number(a) <= 0) out.push("amount_invalid");
  }
  if (d.basis === "plan_orders") {
    const first = parseNumber(d.first_amount);
    const later = parseNumber(d.later_amount);
    if (first === null || later === null || Number(first) + Number(later) <= 0)
      out.push("plan_amounts_invalid");
  }
  if (d.basis === "tiered" && !tiersValid(d.tiers)) out.push("tiers_invalid");
  if (
    !isDay(d.active_from) ||
    (d.active_to && (!isDay(d.active_to) || d.active_to < d.active_from))
  )
    out.push("dates_invalid");
  return out;
}

/** Tiers: 1 to 20, each "to" at or above its "from", every next "from" above the last "to", only the last open. */
export function tiersValid(tiers: Tier[]): boolean {
  if (tiers.length < 1 || tiers.length > 20) return false;
  let prevTo: number | null = null;
  for (const [i, t] of tiers.entries()) {
    const from = parseNumber(t.from_value);
    const to = t.to_value.trim() ? parseNumber(t.to_value) : null;
    const value = t.kind === "amount" ? parseNumber(t.tier_amount) : parseNumber(t.tier_percent);
    if (from === null || value === null) return false;
    if (t.to_value.trim() && to === null) return false;
    if (t.kind === "percent" && Number(value) > 100) return false;
    if (to !== null && Number(to) < Number(from)) return false;
    if (prevTo !== null && Number(from) <= prevTo) return false;
    if (to === null && i < tiers.length - 1) return false;
    prevTo = to === null ? Number(from) : Number(to);
  }
  return true;
}

/** The next tier starts just above the last one. */
export function nextTier(tiers: Tier[], measure: TierMeasure): Tier {
  const last = tiers[tiers.length - 1];
  const lastTo = last ? parseNumber(last.to_value) : null;
  if (lastTo === null) return emptyTier(last ? "" : "1");
  const step = measure === "jobs_this_month" ? 1 : 0.01;
  return emptyTier(String(Math.round((Number(lastTo) + step) * 100) / 100));
}

/** Badge tone for a line status. */
export function statusTone(s: LineStatus): "warn" | "info" | "brand" | "danger" {
  return s === "pending_approval"
    ? "warn"
    : s === "approved"
      ? "info"
      : s === "settled"
        ? "brand"
        : "danger";
}

/** "2026-11" for a day "2026-11-23". */
export const monthOf = (day: string): string => day.slice(0, 7);

/** The month before / after "2026-11". */
export function shiftMonth(month: string, by: number): string {
  const [y = 1970, m = 1] = month.split("-").map(Number);
  const d = new Date(Date.UTC(y, m - 1 + by, 1));
  return `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, "0")}`;
}

/** A payment also names the chosen lines it leaves out because their dispute is open. */
export const payable = (lines: Line[], selected: Set<string>): Line[] =>
  lines.filter((l) => selected.has(l.id) && (l.can_settle || l.held_by_dispute));

/** Lines the person may act on together: the selected ones that allow the action. */
export function actionable(lines: Line[], selected: Set<string>, action: "decide" | "settle") {
  return lines.filter(
    (l) => selected.has(l.id) && (action === "decide" ? l.can_decide : l.can_settle),
  );
}

/** Shares typed on a job: each 0 to 100 with two decimals, adding up to exactly 100. */
export function sharesValid(values: string[]): boolean {
  if (values.length < 2) return false;
  let cents = 0;
  for (const v of values) {
    const n = parseNumber(v);
    if (n === null || Number(n) > 100) return false;
    cents += Math.round(Number(n) * 100);
  }
  return cents === 10000;
}
