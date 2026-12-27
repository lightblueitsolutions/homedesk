"use server";

import { headers } from "next/headers";
import { getAccess, type StaffAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { userClient } from "@/core/auth/supabase";
import {
  CALL_OUTCOMES,
  DUE_FILTERS,
  LEAD_SOURCES,
  MAX_ASSIGN,
  MAX_IMPORT_ROWS,
  STATUS_FILTERS,
  errorKeysFrom,
  isLapseDays,
  isUuid,
  type FollowUpList,
  type ImportOutcome,
  type LeadList,
  type LeadsResult,
  type Option,
} from "@/modules/leads/model";
import { loadFollowUps, loadLeads, loadOwnerOptions } from "@/modules/leads/server/data";
import { createEntry, type CreatedJobs } from "../jobs/actions";
import type { JobsResult } from "@/modules/jobs/model";
import { isRequestKey, keyedDoor, partKey } from "@/core/idempotency/server";

// Server actions for the leads and Follow-up screens (Phase 2 section 4). Each one checks who is
// signed in and the shape of what the screen sent. Every change then goes through ONE server-only
// database call (leads_action) that acts as the person's live session, checks every permission and
// rule again, and records the visitor address verified from the hosting platform's own headers
// (PR 5's one-call pattern). Reads run as the signed-in person (row level security).

type Ctx = { me: StaffAccess; sessionId: string; ip: string | null };

async function ctx(): Promise<Ctx | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return null;
  const sessionId = await currentSessionId();
  if (!sessionId) return null;
  return { me, sessionId, ip: visitorIp(await headers()) };
}

const invalid = <T>(): LeadsResult<T> => ({ ok: false, errors: ["value_invalid"] });
const notSignedIn = <T>(): LeadsResult<T> => ({ ok: false, errors: ["not_signed_in"] });

async function door<T>(
  c: Ctx,
  action: string,
  args: Record<string, unknown>,
  requestKey?: unknown,
): Promise<LeadsResult<T>> {
  const { data, error } = await keyedDoor(
    "leads_action",
    c.sessionId,
    c.ip,
    action,
    args,
    requestKey ?? (args as { request_key?: unknown }).request_key,
  );
  if (error) return { ok: false, errors: errorKeysFrom(error) };
  return { ok: true, data: (data as { data: T }).data };
}

const asRecord = (v: unknown): Record<string, unknown> | null =>
  v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : null;
/** Optional text: undefined when absent, null when empty, false when not text or too long. */
const text = (v: unknown, max: number): string | null | undefined | false => {
  if (v === undefined) return undefined;
  if (v === null || v === "") return null;
  if (typeof v !== "string" || v.length > max) return false;
  return v.trim() || null;
};
const isIso = (v: unknown): v is string =>
  typeof v === "string" && v.length <= 40 && !Number.isNaN(Date.parse(v));

// ---------------------------------------------------------------- reads

/** My leads or All leads again, after a filter change or a refresh. */
export async function refreshLeads(input: unknown): Promise<LeadList | null> {
  const me = await getAccess();
  const a = asRecord(input);
  if (!me || me.kind !== "staff" || !a) return null;
  const args: Record<string, unknown> = { view: a.view === "all" ? "all" : "mine" };
  if (a.status !== undefined) {
    if (!(STATUS_FILTERS as readonly unknown[]).includes(a.status)) return null;
    args.status = a.status;
  }
  if (a.due !== undefined) {
    if (!(DUE_FILTERS as readonly unknown[]).includes(a.due)) return null;
    args.due = a.due;
  }
  for (const k of ["branchId", "ownerId"] as const) {
    if (a[k] !== undefined && a[k] !== null && a[k] !== "") {
      if (!isUuid(a[k])) return null;
      args[k === "branchId" ? "branch_id" : "owner_id"] = a[k];
    }
  }
  if (a.source !== undefined && a.source !== null && a.source !== "") {
    if (!(LEAD_SOURCES as readonly unknown[]).includes(a.source)) return null;
    args.source = a.source;
  }
  if (a.q !== undefined && a.q !== null && a.q !== "") {
    if (typeof a.q !== "string" || a.q.length > 60) return null;
    args.q = a.q;
  }
  if (a.offset !== undefined) {
    if (typeof a.offset !== "number" || !Number.isInteger(a.offset) || a.offset < 0) return null;
    args.offset = a.offset;
  }
  return loadLeads(await userClient(), args);
}

export async function refreshFollowUps(mine: unknown): Promise<FollowUpList | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return null;
  return loadFollowUps(await userClient(), mine === true);
}

/** Staff who may own leads in a branch (people who manage leads there only). */
export async function ownerOptions(branchId: unknown): Promise<Option[]> {
  const me = await getAccess();
  if (!me || me.kind !== "staff" || !isUuid(branchId)) return [];
  return loadOwnerOptions(await userClient(), branchId);
}

// ---------------------------------------------------------------- changes

export async function addLead(
  input: unknown,
  requestKey: string,
): Promise<LeadsResult<{ lead_id: string }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.branchId) || typeof a.mobile !== "string" || a.mobile.length > 20)
    return invalid();
  if (a.ownerId !== undefined && a.ownerId !== null && !isUuid(a.ownerId)) return invalid();
  if (a.workspaceId !== undefined && a.workspaceId !== null && !isUuid(a.workspaceId))
    return invalid();
  if (!(LEAD_SOURCES as readonly unknown[]).includes(a.source)) return invalid();
  if (a.nextCallAt !== undefined && a.nextCallAt !== null && !isIso(a.nextCallAt)) return invalid();
  const fields = {
    name: text(a.name, 120),
    area_text: text(a.areaText, 120),
    pin_code: text(a.pinCode, 10),
    campaign_name: text(a.campaignName, 120),
    notes: text(a.notes, 2000),
  };
  if (Object.values(fields).some((v) => v === false))
    return { ok: false, errors: ["text_too_long"] };
  return door(
    c,
    "add_lead",
    {
      branch_id: a.branchId,
      owner_staff_id: a.ownerId ?? null,
      mobile: a.mobile,
      workspace_id: a.workspaceId ?? null,
      source: a.source,
      next_call_at: a.nextCallAt ?? null,
      ...fields,
    },
    requestKey,
  );
}

export async function importLeads(
  input: unknown,
  requestKey: string,
): Promise<LeadsResult<ImportOutcome>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.branchId) || !Array.isArray(a.ownerIds) || !Array.isArray(a.rows))
    return invalid();
  if (!a.ownerIds.length || a.ownerIds.length > 50 || !a.ownerIds.every(isUuid))
    return { ok: false, errors: ["owner_invalid"] };
  if (!a.rows.length) return { ok: false, errors: ["rows_required"] };
  if (a.rows.length > MAX_IMPORT_ROWS) return { ok: false, errors: ["too_many_rows"] };
  if (a.workspaceId !== undefined && a.workspaceId !== null && !isUuid(a.workspaceId))
    return invalid();
  if (!(LEAD_SOURCES as readonly unknown[]).includes(a.source)) return invalid();
  // A later part of a large file (DL-611): the first part's batch and the leads made so far.
  if (a.batchId !== undefined && a.batchId !== null && !isUuid(a.batchId)) return invalid();
  const rrOffset = a.rrOffset ?? 0;
  if (
    typeof rrOffset !== "number" ||
    !Number.isInteger(rrOffset) ||
    rrOffset < 0 ||
    rrOffset > MAX_IMPORT_ROWS
  )
    return invalid();
  const campaign = text(a.campaignName, 120);
  const fileName = text(a.fileName, 255);
  if (campaign === false || fileName === false) return { ok: false, errors: ["text_too_long"] };
  const rows: Array<Record<string, unknown>> = [];
  for (const r of a.rows) {
    const x = asRecord(r);
    if (!x || typeof x.row !== "number" || !Number.isInteger(x.row) || typeof x.mobile !== "string")
      return invalid();
    const row: Record<string, unknown> = { row: x.row, mobile: x.mobile.slice(0, 40) };
    for (const k of ["name", "area_text", "pin_code", "notes"] as const) {
      if (x[k] === undefined || x[k] === null) continue;
      // Too long values reach the database as they are, so the row is listed with its problem.
      if (typeof x[k] !== "string" || (x[k] as string).length > 4000) return invalid();
      row[k] = x[k];
    }
    rows.push(row);
  }
  return door(
    c,
    "import_leads",
    {
      branch_id: a.branchId,
      owner_staff_ids: a.ownerIds,
      source: a.source,
      campaign_name: campaign ?? null,
      file_name: fileName ?? null,
      workspace_id: a.workspaceId ?? null,
      batch_id: a.batchId ?? null,
      rr_offset: rrOffset,
      rows,
    },
    requestKey,
  );
}

export async function updateLead(
  input: unknown,
  requestKey: string,
): Promise<LeadsResult<{ lead_id: string }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.leadId)) return invalid();
  const args: Record<string, unknown> = { lead_id: a.leadId };
  const map: Array<[string, string, number]> = [
    ["name", "name", 120],
    ["areaText", "area_text", 120],
    ["pinCode", "pin_code", 10],
    ["campaignName", "campaign_name", 120],
    ["notes", "notes", 2000],
  ];
  for (const [from, to, max] of map) {
    const v = text(a[from], max);
    if (v === false) return { ok: false, errors: ["text_too_long"] };
    if (v !== undefined) args[to] = v;
  }
  if (a.mobile !== undefined) {
    if (typeof a.mobile !== "string" || a.mobile.length > 20) return invalid();
    args.mobile = a.mobile;
  }
  for (const [from, to] of [
    ["workspaceId", "workspace_id"],
    ["ownerId", "owner_staff_id"],
    ["branchId", "branch_id"],
  ] as const) {
    if (a[from] === undefined) continue;
    if (a[from] !== null && !isUuid(a[from])) return invalid();
    args[to] = a[from];
  }
  if (a.source !== undefined) {
    if (!(LEAD_SOURCES as readonly unknown[]).includes(a.source)) return invalid();
    args.source = a.source;
  }
  if (a.nextCallAt !== undefined) {
    if (a.nextCallAt !== null && !isIso(a.nextCallAt)) return invalid();
    args.next_call_at = a.nextCallAt;
  }
  return door(c, "update_lead", args, requestKey);
}

export async function assignLeads(
  input: unknown,
  requestKey: string,
): Promise<LeadsResult<{ changed: number }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.ownerId) || !Array.isArray(a.leadIds)) return invalid();
  if (!a.leadIds.length || a.leadIds.length > MAX_ASSIGN || !a.leadIds.every(isUuid))
    return invalid();
  return door(c, "assign_leads", { lead_ids: a.leadIds, owner_staff_id: a.ownerId }, requestKey);
}

export type CallSaved = {
  call_id: string;
  status?: string;
  next_call_at?: string | null;
  repeat?: boolean;
};

function callArgs(a: Record<string, unknown>): Record<string, unknown> | null {
  if (!(CALL_OUTCOMES as readonly unknown[]).includes(a.outcome) || !isUuid(a.requestKey))
    return null;
  if (a.nextCallAt !== undefined && a.nextCallAt !== null && !isIso(a.nextCallAt)) return null;
  const reason = text(a.reason, 300);
  const note = text(a.note, 1000);
  if (reason === false || note === false) return null;
  return {
    outcome: a.outcome,
    next_call_at: a.nextCallAt ?? null,
    reason: reason ?? null,
    note: note ?? null,
    request_key: a.requestKey,
  };
}

/** A call on a lead with its outcome (section 4.3). */
export async function recordCall(
  input: unknown,
  requestKey: string,
): Promise<LeadsResult<CallSaved>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  const args = a && isUuid(a.leadId) ? callArgs(a) : null;
  if (!a || !args) return invalid();
  return door(c, "record_call", { lead_id: a.leadId, ...args }, requestKey);
}

/** A call on a follow-up item with the lead outcomes (win-back, call-backs). */
export async function itemCall(
  input: unknown,
  requestKey: string,
): Promise<LeadsResult<CallSaved>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  const args = a && isUuid(a.itemId) ? callArgs(a) : null;
  if (!a || !args) return invalid();
  return door(c, "item_call", { item_id: a.itemId, ...args }, requestKey);
}

/** Who should call a customer on the win-back list; nobody named means anyone who works the list. */
export async function assignWinBack(
  input: unknown,
  requestKey: string,
): Promise<LeadsResult<{ staff_id: string | null }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const a = asRecord(input);
  if (!a || !isUuid(a.itemId) || (a.staffId !== null && !isUuid(a.staffId))) return invalid();
  return door(c, "assign_item", { item_id: a.itemId, staff_id: a.staffId }, requestKey);
}

/** The Owner's rule of the win-back list: after how many days, and one list or one per workspace. */
export async function saveWinBack(input: unknown, requestKey: string): Promise<LeadsResult> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!c.me.isOwner) return { ok: false, errors: ["not_allowed"] };
  const a = asRecord(input);
  if (!a || typeof a.perWorkspace !== "boolean") return invalid();
  if (!isLapseDays(a.lapseDays)) return { ok: false, errors: ["lapse_days_invalid"] };
  return door(
    c,
    "save_win_back",
    { lapse_days: a.lapseDays, per_workspace: a.perWorkspace },
    requestKey,
  );
}

/**
 * "Interested — convert now": the First entry is saved by the jobs module exactly as any other
 * (all its checks), then the lead is linked to the first job it made. When the link is refused
 * the job stays (it is a real request) and the lead stays open on My leads (DL-603).
 */
async function convert(
  kind: "lead" | "item",
  id: string,
  entry: unknown,
  requestKey: string,
): Promise<JobsResult<CreatedJobs & { next?: string }>> {
  const c = await ctx();
  if (!c) return { ok: false, errors: ["not_signed_in"] };
  if (!isUuid(id) || !isRequestKey(requestKey)) return { ok: false, errors: ["value_invalid"] };
  // One tap: the entry and the link each keep a key made from the tap's key, so a repeat gives
  // the same job and the same link.
  const made = await createEntry(entry, partKey(requestKey, "entry"));
  if (!made.ok) return made;
  const first = made.data.jobs[0];
  if (!first) return made;
  const linked = await door(c, kind === "lead" ? "convert_lead" : "convert_item", {
    [kind === "lead" ? "lead_id" : "item_id"]: id,
    job_id: first.id,
    request_key: partKey(requestKey, "link"),
  });
  if (linked.ok) return made;
  // The order is saved either way (DL-603). Instead of the job, open the lead (or call) again with
  // a notice that says the order was saved but not linked, and why.
  const why = linked.errors[0] ?? "failed";
  const back = kind === "lead" ? `/leads/${id}` : `/follow-ups/${id}`;
  return {
    ok: true,
    data: {
      ...made.data,
      next: `${back}?unlinked=${encodeURIComponent(why)}&job=${encodeURIComponent(first.id)}`,
    },
  };
}

export async function convertLead(
  leadId: string,
  entry: unknown,
  requestKey: string,
): Promise<JobsResult<CreatedJobs>> {
  return convert("lead", leadId, entry, requestKey);
}

export async function convertItem(
  itemId: string,
  entry: unknown,
  requestKey: string,
): Promise<JobsResult<CreatedJobs>> {
  return convert("item", itemId, entry, requestKey);
}
