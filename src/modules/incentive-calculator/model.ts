// Incentive calculator (DL-1100 to DL-1112). Shapes the two database reads return and the small
// pure helpers the screen uses. Every amount comes from the database: the screen only looks up
// the running total the server worked out for the chosen number of jobs, and adds the base pay
// the person typed (in whole paise, so no rounding drift).

export type Basis = "percent_of_sales" | "flat_per_job" | "tiered";

export interface PlanTier {
  from_value: number;
  to_value: number | null;
  tier_amount: number | null;
  tier_percent: number | null;
}

export interface Plan {
  rule_id: string;
  name: string;
  basis: Basis;
  who_earns: "job_team" | "first_entry";
  percent: number | null;
  flat_amount: number | null;
  tier_measure: "jobs_this_month" | "sales_this_month" | null;
  tiers: PlanTier[];
  needs_sale: boolean;
  is_mine: boolean;
  jobs_this_month: number | null;
  recent_jobs: number | null;
  avg_sale: number | null;
}

export interface Department {
  id: string;
  name: string;
  plans: Plan[];
}

export interface CalcOptions {
  is_on: boolean;
  is_manager: boolean;
  departments: Department[];
}

export interface Level {
  from_job: number;
  tier: number | null;
  per_job: number;
}

export interface Month {
  rule_id: string;
  workspace_id: string;
  max: number;
  /** Running total of the month's incentive for 0, 1, 2, ... max jobs. */
  curve: number[];
  /** What the 1st, 2nd, ... job pays. */
  per_job: number[];
  levels: Level[];
  avg_sale: number;
  needs_sale: boolean;
  is_mine: boolean;
  jobs_this_month: number | null;
}

export type CalcErrorKey =
  | "not_allowed"
  | "calculator_off"
  | "plan_not_found"
  | "amount_invalid"
  | "value_invalid"
  | "not_signed_in"
  | "failed";

const KNOWN: ReadonlySet<string> = new Set([
  "not_allowed",
  "calculator_off",
  "plan_not_found",
  "amount_invalid",
  "value_invalid",
]);

export type CalcResult<T> = { ok: true; data: T } | { ok: false; errors: CalcErrorKey[] };

/** The database's refusal as language keys. */
export function calcErrorKeys(
  e: { hint?: string | null; code?: string | null } | null,
): CalcErrorKey[] {
  if (!e) return ["failed"];
  const parts = (e.hint ?? "")
    .split(",")
    .map((p) => p.trim())
    .filter((p) => KNOWN.has(p)) as CalcErrorKey[];
  if (parts.length) return parts;
  if (e.code === "42501") return ["not_allowed"];
  return ["failed"];
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const isUuid = (v: unknown): v is string => typeof v === "string" && UUID.test(v);

/** An amount as typed: digits with at most two decimals (commas and spaces ignored), or "". */
export function cleanAmount(input: string): string | null {
  const s = input.replace(/[,\s]/g, "");
  if (s === "") return "";
  return /^[0-9]{1,9}(\.[0-9]{1,2})?$/.test(s) ? s : null;
}

/** An amount in whole paise (cents). */
export const toPaise = (v: number | string | null | undefined): number => {
  const n = typeof v === "string" ? Number(v) : (v ?? 0);
  return Number.isFinite(n) ? Math.round(n * 100) : 0;
};

/** Incentive at n jobs plus the typed base pay, both as given, added in whole paise. */
export function totalPay(curve: number[], jobs: number, basePay: string): number {
  const i = Math.max(0, Math.min(jobs, curve.length - 1));
  return (toPaise(curve[i]) + toPaise(basePay === "" ? 0 : basePay)) / 100;
}

/** The level a number of jobs is in (null at 0 jobs). */
export function levelAt(levels: Level[], jobs: number): Level | null {
  let cur: Level | null = null;
  for (const l of levels) if (l.from_job <= jobs) cur = l;
  return cur;
}

export interface NextLevel {
  /** Jobs still to do to reach it. */
  jobsAway: number;
  /** The job that starts it. */
  atJob: number;
  /** What each job pays from there. */
  perJob: number;
  /** What the month would gain by reaching it, compared with stopping at today's slider. */
  gain: number;
  level: Level;
}

/** The next level that pays more per job than the current one, within the slider's reach. */
export function nextLevel(month: Pick<Month, "levels" | "curve">, jobs: number): NextLevel | null {
  const cur = levelAt(month.levels, jobs);
  const curPer = cur?.per_job ?? 0;
  const next = month.levels.find((l) => l.from_job > jobs && l.per_job > curPer);
  if (!next || next.from_job >= month.curve.length) return null;
  return {
    jobsAway: next.from_job - jobs,
    atJob: next.from_job,
    perJob: next.per_job,
    gain: (toPaise(month.curve[next.from_job]) - toPaise(month.curve[jobs] ?? 0)) / 100,
    level: next,
  };
}

/** A whole amount in the company's currency: no decimals unless it has paise. */
export function formatAmount(amount: number, currency: string, locale = "en-IN"): string {
  const whole = Math.round(amount * 100) % 100 === 0;
  try {
    return new Intl.NumberFormat(locale, {
      style: "currency",
      currency,
      minimumFractionDigits: whole ? 0 : 2,
      maximumFractionDigits: whole ? 0 : 2,
    }).format(amount);
  } catch {
    return amount.toFixed(whole ? 0 : 2);
  }
}

/** Where the slider starts: the person's pace this month projected to month end, or a level start. */
export function startingJobs(
  plan: Plan,
  max: number,
  levels: Level[],
  dayOfMonth: number,
  daysInMonth: number,
): number {
  const sofar = plan.jobs_this_month ?? 0;
  let guess = 0;
  if (sofar > 0 && dayOfMonth > 0) guess = Math.round((sofar / dayOfMonth) * daysInMonth);
  else if (plan.recent_jobs) guess = Math.round(plan.recent_jobs / 3);
  if (guess <= 0) guess = levels[1]?.from_job ?? Math.min(20, max);
  return Math.max(1, Math.min(max, guess));
}
