"use server";

import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { userClient } from "@/core/auth/supabase";
import {
  isUuid,
  offersErrorKeys,
  parsePoints,
  parseSurcharge,
  settingsProblems,
  type OffersResult,
  type SettingsPatch,
} from "../model";
import { keyedDoor } from "@/core/idempotency/server";

// Server actions for free delivery, the urgent surcharge and late-delivery compensation. Same
// design as the money actions: check who is signed in and the shape of what the screen sent, then
// ONE server-only database call (offers_action) acting as the person's live session with the
// visitor address verified from the hosting platform's headers. The database checks every
// permission and money rule again; its refusals come back as language keys.

const invalid: OffersResult = { ok: false, errors: ["value_invalid"] };

async function call(
  action: string,
  args: Record<string, unknown>,
  requestKey?: unknown,
): Promise<OffersResult> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, errors: ["not_signed_in"] };
  const sessionId = await currentSessionId();
  if (!sessionId) return { ok: false, errors: ["not_signed_in"] };
  const { error } = await keyedDoor(
    "offers_action",
    sessionId,
    visitorIp(await headers()),
    action,
    args,
    requestKey ?? (args as { request_key?: unknown }).request_key,
  );
  return error ? { ok: false, errors: offersErrorKeys(error) } : { ok: true };
}

/** Marks one job (or every job of one first entry) Urgent or not. */
export async function setUrgent(input: {
  jobIds: string[];
  isUrgent: boolean;
  reason: string | null;
  requestKey: string;
}): Promise<OffersResult> {
  if (
    !Array.isArray(input?.jobIds) ||
    input.jobIds.length < 1 ||
    input.jobIds.length > 10 ||
    !input.jobIds.every(isUuid) ||
    typeof input.isUrgent !== "boolean" ||
    !isUuid(input.requestKey)
  ) {
    return invalid;
  }
  const reason = typeof input.reason === "string" ? input.reason.trim().slice(0, 300) : "";
  return call("set_urgent", {
    ...(input.jobIds.length === 1 ? { job_id: input.jobIds[0] } : { job_ids: input.jobIds }),
    is_urgent: input.isUrgent,
    reason: reason || null,
    request_key: input.requestKey,
  });
}

export async function addFreeDelivery(input: {
  customerId: string;
  workspaceIds: string[];
  endsAt: string | null;
  reason: string;
  requestKey: string;
}): Promise<OffersResult> {
  if (
    !isUuid(input?.customerId) ||
    !Array.isArray(input.workspaceIds) ||
    input.workspaceIds.length > 50 ||
    !input.workspaceIds.every(isUuid) ||
    !isUuid(input.requestKey)
  ) {
    return invalid;
  }
  if (!input.workspaceIds.length) return { ok: false, errors: ["workspace_required"] };
  const reason = typeof input.reason === "string" ? input.reason.trim() : "";
  if (!reason) return { ok: false, errors: ["reason_required"] };
  let endsAt: string | null = null;
  if (input.endsAt) {
    const d = new Date(input.endsAt);
    if (Number.isNaN(d.getTime())) return { ok: false, errors: ["ends_invalid"] };
    endsAt = d.toISOString();
  }
  return call("add_free_delivery", {
    customer_id: input.customerId,
    workspace_ids: input.workspaceIds,
    ends_at: endsAt,
    reason: reason.slice(0, 300),
    request_key: input.requestKey,
  });
}

export async function removeFreeDelivery(
  input: {
    entitlementId: string;
    reason: string;
  },
  requestKey: string,
): Promise<OffersResult> {
  if (!isUuid(input?.entitlementId)) return invalid;
  const reason = typeof input.reason === "string" ? input.reason.trim() : "";
  if (!reason) return { ok: false, errors: ["reason_required"] };
  return call(
    "remove_free_delivery",
    {
      entitlement_id: input.entitlementId,
      reason: reason.slice(0, 300),
    },
    requestKey,
  );
}

export async function decideCompensation(
  input: {
    compensationId: string;
    approve: boolean;
    reason: string | null;
  },
  requestKey: string,
): Promise<OffersResult> {
  if (!isUuid(input?.compensationId) || typeof input.approve !== "boolean") return invalid;
  const reason = typeof input.reason === "string" ? input.reason.trim().slice(0, 300) : "";
  if (!input.approve && !reason) return { ok: false, errors: ["reason_required"] };
  return call(
    input.approve ? "approve_compensation" : "decline_compensation",
    {
      compensation_id: input.compensationId,
      reason: reason || null,
    },
    requestKey,
  );
}

export async function saveOffersSettings(
  patch: SettingsPatch,
  requestKey: string,
): Promise<OffersResult> {
  if (
    !patch ||
    !isUuid(patch.workspaceId) ||
    !["none", "points", "voucher"].includes(patch.compensationKind) ||
    typeof patch.needsApproval !== "boolean" ||
    typeof patch.promisedMinutes !== "string" ||
    typeof patch.compensationPoints !== "string" ||
    typeof patch.compensationVoucherId !== "string" ||
    typeof patch.urgentSurchargeAmount !== "string"
  ) {
    return invalid;
  }
  const problems = settingsProblems(patch);
  if (problems.length) return { ok: false, errors: problems };
  return call(
    "save_settings",
    {
      workspace_id: patch.workspaceId,
      promised_minutes: patch.promisedMinutes.trim(),
      compensation_kind: patch.compensationKind,
      compensation_points:
        patch.compensationKind === "points" ? parsePoints(patch.compensationPoints) : null,
      compensation_voucher_id:
        patch.compensationKind === "voucher" ? patch.compensationVoucherId : null,
      needs_approval: patch.needsApproval,
      urgent_surcharge_amount: parseSurcharge(patch.urgentSurchargeAmount),
    },
    requestKey,
  );
}

/** First entry: the workspaces with free delivery in force for the customer with this mobile. */
export async function freeDeliveryFor(mobile: string): Promise<string[]> {
  const me = await getAccess();
  if (!me || me.kind !== "staff" || typeof mobile !== "string") return [];
  const digits = mobile.replace(/\D/g, "");
  if (digits.length < 8 || digits.length > 15) return [];
  const { data } = await (await userClient()).rpc("offers_free_delivery_for", { p_mobile: digits });
  return Array.isArray(data) ? (data as string[]) : [];
}
