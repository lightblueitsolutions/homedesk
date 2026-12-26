"use server";

import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { userClient } from "@/core/auth/supabase";
import { isRequestKey, keyedDoor, partKey } from "@/core/idempotency/server";
import type { FileMeta, UploadTicket } from "@/modules/jobs/direct-upload";
import {
  CALL_OUTCOMES,
  DECLINED_REASONS,
  FILE_EXTENSIONS,
  FILE_MAX_BYTES,
  LIST_VIEWS,
  isDay,
  isUuid,
  recurringErrorKeys,
  type CallInput,
  type CallList,
  type ListFilters,
  type MessageEvent,
  type PlanInput,
  type PlanList,
  type PlanStatus,
  type ReadyMessage,
  type RecurringResult,
} from "../model";
import { loadCalls, loadPlans } from "./data";

// Server actions for the recurring order screens (Phase 2 section 5). Each one checks who is signed
// in and the shape of what the screen sent. Every change then goes through ONE server-only database
// call (recurring_action) that acts as the person's live session and checks every right and rule
// again. Reads run as the signed-in person (row level security).

type Ctx = { sessionId: string; ip: string | null };

async function ctx(): Promise<Ctx | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return null;
  const sessionId = await currentSessionId();
  return sessionId ? { sessionId, ip: visitorIp(await headers()) } : null;
}

const invalid = <T>(): RecurringResult<T> => ({ ok: false, errors: ["value_invalid"] });
const notSignedIn = <T>(): RecurringResult<T> => ({ ok: false, errors: ["not_signed_in"] });

async function door<T>(
  c: Ctx,
  action: string,
  args: Record<string, unknown>,
  requestKey: unknown,
): Promise<RecurringResult<T>> {
  const { data, error } = await keyedDoor(
    "recurring_action",
    c.sessionId,
    c.ip,
    action,
    args,
    requestKey,
  );
  if (error) return { ok: false, errors: recurringErrorKeys(error) };
  return { ok: true, data: (data as { data: T }).data };
}

const str = (v: unknown, max: number): string | null =>
  typeof v === "string" && v.length <= max ? v.trim() : null;

// ---------------------------------------------------------------- reads

export async function refreshPlans(f: ListFilters): Promise<PlanList | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff" || !f || typeof f !== "object") return null;
  return loadPlans(await userClient(), {
    view: (LIST_VIEWS as readonly string[]).includes(f.view) ? f.view : "all",
    planType: f.planType === "standing_order" || f.planType === "reminder" ? f.planType : "",
    workspaceId: isUuid(f.workspaceId) ? f.workspaceId : "",
    branchId: isUuid(f.branchId) ? f.branchId : "",
    search: str(f.search, 80) ?? "",
    page: Number.isInteger(f.page) && f.page > 0 ? f.page : 1,
  });
}

export async function refreshCalls(f: {
  mine: boolean;
  branchId: string;
}): Promise<CallList | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff" || !f || typeof f !== "object") return null;
  return loadCalls(await userClient(), {
    mine: f.mine === true,
    branchId: isUuid(f.branchId) ? f.branchId : "",
  });
}

// ---------------------------------------------------------------- the recurring order

/** What the form typed, as the database reads it; null when the screen sent something else. */
function planArgs(i: PlanInput): Record<string, unknown> | null {
  if (!i || typeof i !== "object") return null;
  const out: Record<string, unknown> = {};
  const take = (k: keyof PlanInput, max: number) => {
    const v = str(i[k], max);
    if (v === null) return false;
    out[k] = v || null;
    return true;
  };
  const keys: Array<[keyof PlanInput, number]> = [
    ["plan_type", 20],
    ["branch_id", 36],
    ["workspace_id", 36],
    ["person_id", 36],
    ["address_id", 36],
    ["repeat_every", 4],
    ["repeat_unit", 5],
    ["day_of_month", 2],
    ["first_on", 10],
    ["ends_on", 10],
    ["days_ahead", 2],
    ["needs_text", 2000],
    ["expected_amount", 15],
    ["signed_by_staff_id", 36],
    ["approval_note", 300],
  ];
  return keys.every(([k, max]) => take(k, max)) ? out : null;
}

export async function createPlan(
  customerId: string,
  input: PlanInput,
  requestKey: string,
): Promise<RecurringResult<{ plan_id: string }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const args = planArgs(input);
  if (!isUuid(customerId) || !args) return invalid();
  return door(c, "create", { ...args, customer_id: customerId }, requestKey);
}

export async function editPlan(
  planId: string,
  edits: number,
  reason: string,
  input: PlanInput,
  requestKey: string,
): Promise<RecurringResult<{ plan_id: string }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const args = planArgs(input);
  const why = str(reason, 300);
  if (!isUuid(planId) || !args || !Number.isInteger(edits) || why === null) return invalid();
  return door(c, "edit", { ...args, plan_id: planId, edits, reason: why }, requestKey);
}

/** Skip one date, or move it when a new day is given. */
export async function changeDate(
  planId: string,
  originalOn: string,
  newOn: string | null,
  reason: string,
  requestKey: string,
): Promise<RecurringResult<{ plan_id: string }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const why = str(reason, 300);
  if (!isUuid(planId) || !isDay(originalOn) || why === null) return invalid();
  if (newOn !== null && !isDay(newOn)) return { ok: false, errors: ["date_past"] };
  return door(
    c,
    newOn === null ? "skip_date" : "change_date",
    { plan_id: planId, original_on: originalOn, new_on: newOn, reason: why },
    requestKey,
  );
}

export async function setPlanState(
  planId: string,
  to: "pause" | "resume" | "cancel",
  reason: string,
  requestKey: string,
): Promise<RecurringResult<{ plan_id: string; open_orders?: number }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const why = str(reason, 300);
  if (!isUuid(planId) || !["pause", "resume", "cancel"].includes(to) || why === null)
    return invalid();
  return door(c, to, { plan_id: planId, reason: why }, requestKey);
}

// ---------------------------------------------------------------- calls and tasks

export async function recordCall(
  i: CallInput,
  requestKey: string,
): Promise<RecurringResult<{ plan_id: string; status: PlanStatus; next_on: string | null }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!i || typeof i !== "object" || !(isUuid(i.itemId) || isUuid(i.planId))) return invalid();
  if (!(CALL_OUTCOMES as readonly string[]).includes(i.outcome))
    return { ok: false, errors: ["outcome_invalid"] };
  const reason = str(i.reason, 300);
  if (reason === null) return invalid();
  const declined = i.outcome === "declined";
  if (declined && !(DECLINED_REASONS as readonly unknown[]).includes(i.declinedReason))
    return { ok: false, errors: ["reason_required"] };
  if (declined && i.callBackOn && !isDay(i.callBackOn))
    return { ok: false, errors: ["call_back_invalid"] };
  return door(
    c,
    "call",
    {
      ...(isUuid(i.itemId) ? { item_id: i.itemId } : { plan_id: i.planId }),
      outcome: i.outcome,
      declined_reason: declined ? i.declinedReason : null,
      reason: declined ? reason : null,
      next_call_at: typeof i.nextCallAt === "string" ? i.nextCallAt : null,
      call_back_on: declined && i.callBackOn ? i.callBackOn : null,
    },
    requestKey,
  );
}

export async function finishItem(
  itemId: string,
  requestKey: string,
): Promise<RecurringResult<{ plan_id: string }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!isUuid(itemId)) return invalid();
  return door(c, "item_done", { item_id: itemId, outcome: "done" }, requestKey);
}

/** The ready text with this customer's details. Opening it counts as sent. */
export async function openMessage(
  about: { itemId?: string; planId?: string },
  event: MessageEvent,
  requestKey: string,
): Promise<RecurringResult<ReadyMessage>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (event !== "plan_confirmed" && event !== "plan_ended") return invalid();
  if (isUuid(about?.itemId))
    return door(c, "message", { item_id: about.itemId, event }, requestKey);
  if (isUuid(about?.planId))
    return door(c, "message", { plan_id: about.planId, event }, requestKey);
  return invalid();
}

// ---------------------------------------------------------------- the approval photo or document
// As every other file (DL-065): the database records it first, only then does storage accept the
// upload, at that record's own random path, sent straight from the browser with a one-time ticket.

export async function prepareApproval(
  meta: FileMeta,
  requestKey: string,
): Promise<RecurringResult<UploadTicket>> {
  const me = await getAccess();
  const c = await ctx();
  if (!me || me.kind !== "staff" || !c) return notSignedIn();
  // The shared upload helper names the record's owner "jobId"; here it is the recurring order.
  if (!meta || !isUuid(meta.jobId) || !Number.isInteger(meta.size) || !isRequestKey(requestKey))
    return invalid();
  if (meta.size > FILE_MAX_BYTES) return { ok: false, errors: ["file_too_big"] };
  const ext = FILE_EXTENSIONS[meta.mimeType];
  if (!ext) return { ok: false, errors: ["file_type_invalid"] };
  const db = await userClient();
  const { data: plan } = await db
    .from("recurring_plans")
    .select("customer_id")
    .eq("id", meta.jobId)
    .maybeSingle();
  if (!plan) return { ok: false, errors: ["plan_not_found"] };
  const path = `${me.tenantId}/customers/${plan.customer_id}/plans/${meta.jobId}/${partKey(requestKey, "file")}.${ext}`;
  const recorded = await door<{ id: string }>(
    c,
    "file_add",
    {
      plan_id: meta.jobId,
      storage_path: path,
      file_name: str(meta.fileName, 200) ?? "",
      mime_type: meta.mimeType,
      size_bytes: meta.size,
    },
    requestKey,
  );
  if (!recorded.ok) return recorded;
  const signed = await db.storage.from("attachments").createSignedUploadUrl(path);
  if (signed.error || !signed.data) return { ok: false, errors: ["failed"] };
  return { ok: true, data: { attachmentId: recorded.data.id, path, token: signed.data.token } };
}

/** The file has arrived: the recurring order shows it from now on. */
export async function finishApproval(
  planId: string,
  attachmentId: string,
  requestKey: string,
): Promise<RecurringResult<{ plan_id: string }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!isUuid(planId) || !isUuid(attachmentId)) return invalid();
  return door(c, "file_done", { plan_id: planId, attachment_id: attachmentId }, requestKey);
}

export async function removeApproval(
  planId: string,
  attachmentId: string,
  reason: string,
  requestKey: string,
): Promise<RecurringResult<{ plan_id: string }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const why = str(reason, 300);
  if (!isUuid(planId) || !isUuid(attachmentId) || why === null) return invalid();
  return door(
    c,
    "file_remove",
    { plan_id: planId, attachment_id: attachmentId, reason: why },
    requestKey,
  );
}

/** A 10-minute link to look at the approval. Storage's own rules decide who gets one. */
export async function approvalLink(storagePath: string): Promise<string | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff" || typeof storagePath !== "string") return null;
  if (storagePath.includes("..") || !storagePath.startsWith(`${me.tenantId}/customers/`))
    return null;
  const { data } = await (
    await userClient()
  ).storage
    .from("attachments")
    .createSignedUrl(storagePath, 600);
  return data?.signedUrl ?? null;
}

// ---------------------------------------------------------------- the company's longest time

/** Only the Owner; the database checks that again. */
export async function saveMaxMonths(
  months: number,
  requestKey: string,
): Promise<RecurringResult<{ months: number }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!Number.isInteger(months)) return { ok: false, errors: ["months_invalid"] };
  return door(c, "set_max_months", { months }, requestKey);
}
