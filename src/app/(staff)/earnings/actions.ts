"use server";

import type { SupabaseClient } from "@supabase/supabase-js";
import { headers } from "next/headers";
import { getAccess, type StaffAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { userClient } from "@/core/auth/supabase";
import {
  errorKeysFrom,
  isMonth,
  isUuid,
  LINE_STATUSES,
  parseNumber,
  type EarningsResult,
  type JobEarnings,
  type LinesPage,
  type Mine,
  type Preview,
  type RuleData,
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

/** A read as the signed-in person: null when they may not see it. */
async function read<T>(fn: string, args: Record<string, unknown>): Promise<T | null> {
  const c = await ctx();
  if (!c) return null;
  const { data, error } = await c.db.rpc(fn, args);
  return error ? null : ((data as T | null) ?? null);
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
  if (status !== null && !LINE_STATUSES.includes(status as never)) return null;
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
  return call("settle_lines", { line_ids: ids, note: note || null }, requestKey);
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
