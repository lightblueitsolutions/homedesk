"use server";

import type { SupabaseClient } from "@supabase/supabase-js";
import { headers } from "next/headers";
import { getAccess, type StaffAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { userClient } from "@/core/auth/supabase";
import { readAnswer } from "@/core/auth/link-read";
import {
  errorKeysFrom,
  isDay,
  isMonth,
  DISPUTE_DECISIONS,
  isUuid,
  LINE_FILTERS,
  parseNumber,
  type EarningsResult,
  type JobEarnings,
  type LinesPage,
  type Mine,
  type Preview,
  type RuleData,
  type SettlePreview,
} from "@/modules/earnings/model";
import { keyedDoor } from "@/core/idempotency/server";

// Server actions for the earnings screens. Same design as the money and jobs actions: each checks
// who is signed in and the shape of what the screen sent, then every change goes through ONE
// server-only database call (earnings_action) that acts as the person's live session and records
// the visitor address verified from the hosting platform's own headers. The database checks every
// permission and rule again; its refusals come back as language keys. Reads run as the signed-in
// person and the database decides what they may see.

type Ctx = { me: StaffAccess; db: SupabaseClient; sessionId: string; ip: string | null };

async function ctx(): Promise<Ctx | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return null;
  const sessionId = await currentSessionId();
  if (!sessionId) return null;
  return { me, db: await userClient(), sessionId, ip: visitorIp(await headers()) };
}

const invalid = <T>(): EarningsResult<T> => ({ ok: false, errors: ["value_invalid"] });
const notSignedIn = <T>(): EarningsResult<T> => ({ ok: false, errors: ["not_signed_in"] });

/** One earnings change through the server-only door, as the person, with their verified address. */
async function call<T>(
  action: string,
  args: Record<string, unknown>,
  requestKey?: unknown,
): Promise<EarningsResult<T>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const { data, error } = await keyedDoor(
    "earnings_action",
    c.sessionId,
    c.ip,
    action,
    args,
    requestKey ?? (args as { request_key?: unknown }).request_key,
  );
  if (error) return { ok: false, errors: errorKeysFrom(error) };
  return { ok: true, data: (data as { data: T }).data };
}

/** A read as the signed-in person: null when they may not see it, thrown when no answer came. */
async function read<T>(fn: string, args: Record<string, unknown>): Promise<T | null> {
  const c = await ctx();
  if (!c) return null;
  return readAnswer<T>(fn, await c.db.rpc(fn, args));
}

const asRecord = (v: unknown): Record<string, unknown> | null =>
  v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : null;
const uuidList = (v: unknown, max: number): string[] | null =>
  Array.isArray(v) && v.length <= max && v.every(isUuid) ? (v as string[]) : null;

// ---------------------------------------------------------------- reads

export async function loadRule(ruleId: unknown): Promise<RuleData | null> {
  return isUuid(ruleId) ? read<RuleData>("earnings_rule", { p_rule_id: ruleId }) : null;
}

export async function loadLines(input: unknown): Promise<LinesPage | null> {
  const a = asRecord(input) ?? {};
  const status = a.status ?? null;
  if (status !== null && !LINE_FILTERS.includes(status as never)) return null;
  for (const k of ["staffId", "branchId"]) {
    if (a[k] !== null && a[k] !== undefined && !isUuid(a[k])) return null;
  }
  if (a.month !== null && a.month !== undefined && !isMonth(a.month)) return null;
  return read<LinesPage>("earnings_lines", {
    p_status: status,
    p_staff_id: a.staffId ?? null,
    p_month: a.month ?? null,
    p_branch_id: a.branchId ?? null,
  });
}

export async function loadMine(month: unknown): Promise<Mine | null> {
  return isMonth(month) ? read<Mine>("earnings_mine", { p_month: month }) : null;
}

export async function loadJobEarnings(jobId: unknown): Promise<JobEarnings | null> {
  return isUuid(jobId) ? read<JobEarnings>("earnings_job", { p_job_id: jobId }) : null;
}

/** What marking these lines settled comes to: also what is taken off and what is left out. */
export async function previewSettle(lineIds: unknown): Promise<SettlePreview | null> {
  const ids = uuidList(lineIds, 500);
  return ids?.length ? read<SettlePreview>("earnings_settle_preview", { p_line_ids: ids }) : null;
}

/** The preview box: the rule as typed, and a past job's number or a typed amount and team size. */
export async function previewRule(input: unknown): Promise<EarningsResult<Preview>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  const rule = asRecord(a?.rule);
  if (!a || !rule) return invalid();
  const jobNumber = typeof a.jobNumber === "string" ? a.jobNumber.trim().slice(0, 20) : "";
  const amount = typeof a.amount === "string" && a.amount.trim() ? parseNumber(a.amount) : "0";
  const team = Number(a.teamSize ?? 1);
  const so =
    typeof a.monthSoFar === "string" && a.monthSoFar.trim() ? parseNumber(a.monthSoFar) : null;
  if (amount === null || !Number.isInteger(team) || team < 1 || team > 10) {
    return { ok: false, errors: ["amount_invalid"] };
  }
  const { data, error } = await c.db.rpc("earnings_preview", {
    p_rule: rule,
    p_job_number: jobNumber || null,
    p_amount: amount,
    p_team_size: team,
    p_with_lead: a.withLead === true,
    p_month_so_far: so,
  });
  if (error) return { ok: false, errors: errorKeysFrom(error) };
  return { ok: true, data: data as Preview };
}

// ---------------------------------------------------------------- changes

export async function saveRule(
  input: unknown,
  requestKey: string,
): Promise<EarningsResult<{ rule_id: string }>> {
  const a = asRecord(input);
  if (!a) return invalid();
  if (a.rule_id !== undefined && !isUuid(a.rule_id)) return invalid();
  for (const k of ["workspace_ids", "branch_ids", "role_ids"]) {
    if (uuidList(a[k] ?? [], 200) === null) return invalid();
  }
  return call("save_rule", a, requestKey);
}

export async function setRuleActive(
  input: unknown,
  requestKey: string,
): Promise<EarningsResult<{ rule_id: string }>> {
  const a = asRecord(input);
  if (!a || !isUuid(a.ruleId) || typeof a.isActive !== "boolean") return invalid();
  return call("set_rule_active", { rule_id: a.ruleId, is_active: a.isActive }, requestKey);
}

/** The Owner's one decision about a recurring order whose signer left: who gets it, and until when. */
export async function continuePlan(
  input: unknown,
  requestKey: string,
): Promise<EarningsResult<{ continued_id: string }>> {
  const a = asRecord(input);
  if (!a || !isUuid(a.planId)) return invalid();
  if (!isUuid(a.payTo)) return { ok: false, errors: ["staff_invalid"] };
  if (!isDay(a.endsOn)) return { ok: false, errors: ["end_date_invalid"] };
  const reason = text(a.reason, 300);
  if (!reason) return { ok: false, errors: ["reason_required"] };
  return call(
    "continue_plan",
    { plan_id: a.planId, pay_to_staff_id: a.payTo, ends_on: a.endsOn, reason },
    requestKey,
  );
}

export async function approveLines(
  lineIds: unknown,
  requestKey: string,
): Promise<EarningsResult<{ count: number }>> {
  const ids = uuidList(lineIds, 500);
  if (!ids?.length) return { ok: false, errors: ["lines_required"] };
  return call("approve_lines", { line_ids: ids }, requestKey);
}

export async function rejectLines(
  input: unknown,
  requestKey: string,
): Promise<EarningsResult<{ count: number }>> {
  const a = asRecord(input);
  const ids = uuidList(a?.lineIds, 500);
  if (!ids?.length) return { ok: false, errors: ["lines_required"] };
  if (typeof a?.reason !== "string" || !a.reason.trim() || a.reason.length > 300) {
    return { ok: false, errors: ["reason_required"] };
  }
  return call("reject_lines", { line_ids: ids, reason: a.reason.trim() }, requestKey);
}

export async function settleLines(
  input: unknown,
  requestKey: string,
): Promise<EarningsResult<{ count: number }>> {
  const a = asRecord(input);
  const ids = uuidList(a?.lineIds, 500);
  if (!ids?.length) return { ok: false, errors: ["lines_required"] };
  const note = typeof a?.note === "string" ? a.note.trim() : "";
  if (note.length > 200) return { ok: false, errors: ["note_invalid"] };
  // The total the person saw: the database refuses when it has changed since.
  if (typeof a?.total !== "number" || !Number.isFinite(a.total)) return invalid();
  return call(
    "settle_lines",
    { line_ids: ids, note: note || null, total: a.total.toFixed(2) },
    requestKey,
  );
}

const text = (v: unknown, max: number): string | null =>
  typeof v === "string" && v.trim() && v.trim().length <= max ? v.trim() : null;

/** A person says that one of their own lines is not right. */
export async function disputeLine(
  input: unknown,
  requestKey: string,
): Promise<EarningsResult<{ dispute_id: string }>> {
  const a = asRecord(input);
  if (!a || !isUuid(a.lineId)) return invalid();
  const reason = text(a.reason, 300);
  if (!reason) return { ok: false, errors: ["reason_required"] };
  return call("dispute_line", { line_id: a.lineId, reason }, requestKey);
}

export async function decideDispute(
  input: unknown,
  requestKey: string,
): Promise<EarningsResult<{ dispute_id: string }>> {
  const a = asRecord(input);
  if (!a || !isUuid(a.disputeId) || !DISPUTE_DECISIONS.includes(a.decision as never))
    return invalid();
  const note = text(a.note, 300);
  if (!note) return { ok: false, errors: ["note_required"] };
  const amount = signedAmount(a.newAmount);
  if (a.decision === "change" && amount === null) return { ok: false, errors: ["amount_invalid"] };
  return call(
    "decide_dispute",
    {
      dispute_id: a.disputeId,
      decision: a.decision,
      note,
      new_amount: a.decision === "change" ? amount : null,
    },
    requestKey,
  );
}

/** "-50" or "50.5" as typed; null when it is no amount. */
function signedAmount(v: unknown): string | null {
  if (typeof v !== "string") return null;
  const minus = v.trim().startsWith("-");
  const n = parseNumber(minus ? v.trim().slice(1) : v);
  return n === null || Number(n) === 0 ? null : `${minus ? "-" : ""}${n}`;
}

/** A plus or a minus on top of a paid line, for the next payment. */
export async function correctLine(
  input: unknown,
  requestKey: string,
): Promise<EarningsResult<{ line_id: string }>> {
  const a = asRecord(input);
  if (!a || !isUuid(a.lineId)) return invalid();
  const amount = signedAmount(a.amount);
  if (amount === null) return { ok: false, errors: ["amount_invalid"] };
  const reason = text(a.reason, 300);
  if (!reason) return { ok: false, errors: ["reason_required"] };
  return call("correct_line", { line_id: a.lineId, amount, reason }, requestKey);
}

/** Who really did a finished order. */
export async function correctTeam(
  input: unknown,
  requestKey: string,
): Promise<EarningsResult<{ job_id: string }>> {
  const a = asRecord(input);
  const others = uuidList(a?.accompanying, 20);
  if (!a || !isUuid(a.jobId) || !others) return invalid();
  if (![a.assigned, a.lead].every((v) => v === null || isUuid(v))) return invalid();
  const reason = text(a.reason, 200);
  if (!reason) return { ok: false, errors: ["team_reason_required"] };
  return call(
    "correct_team",
    {
      job_id: a.jobId,
      assigned_staff_id: a.assigned,
      accompanying_staff_ids: others,
      lead_worker_id: a.lead,
      reason,
    },
    requestKey,
  );
}

export async function setJobShares(
  input: unknown,
  requestKey: string,
): Promise<EarningsResult<{ job_id: string }>> {
  const a = asRecord(input);
  if (!a || !isUuid(a.jobId) || !Array.isArray(a.shares) || a.shares.length > 20) return invalid();
  const shares = a.shares.map(asRecord);
  if (
    shares.some(
      (s) =>
        !s ||
        !isUuid(s.staffId) ||
        typeof s.percent !== "string" ||
        parseNumber(s.percent) === null,
    )
  ) {
    return { ok: false, errors: ["shares_invalid"] };
  }
  return call(
    "set_job_shares",
    {
      job_id: a.jobId,
      shares: shares.map((s) => ({
        staff_id: s!.staffId,
        share_percent: parseNumber(s!.percent as string),
      })),
    },
    requestKey,
  );
}
