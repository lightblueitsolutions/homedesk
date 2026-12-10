"use server";

import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { isUuid } from "@/modules/offline/model";
import { keyedDoor } from "@/core/idempotency/server";

// Offline mode (Phase 3 section 15): the Owner's company switch and the branch manager's review of
// the conflict log. Both go through the server-only door as the person's live session; the
// database checks who may do it.

export type OfflineActionResult<T> = { ok: true; data: T } | { ok: false; error: string };

async function door<T>(
  action: string,
  args: Record<string, unknown>,
  requestKey?: unknown,
): Promise<OfflineActionResult<T>> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, error: "not_signed_in" };
  const sessionId = await currentSessionId();
  if (!sessionId) return { ok: false, error: "not_signed_in" };
  const { data, error } = await keyedDoor(
    "offline_action",
    sessionId,
    visitorIp(await headers()),
    action,
    args,
    requestKey ?? (args as { request_key?: unknown }).request_key,
  );
  if (error) {
    const key =
      typeof error.hint === "string" && /^[a-z0-9_]{1,60}$/.test(error.hint)
        ? error.hint
        : "failed";
    return { ok: false, error: key };
  }
  return { ok: true, data: (data as { data: T }).data };
}

/** The Owner switches offline mode on or off for the company. */
export async function saveOfflineSwitch(
  isOn: unknown,
  requestKey: string,
): Promise<OfflineActionResult<{ is_on: boolean }>> {
  if (typeof isOn !== "boolean") return { ok: false, error: "value_invalid" };
  return door("save_settings", { is_on: isOn }, requestKey);
}

/** The Owner or the branch manager marks one offline conflict as reviewed. */
export async function reviewOfflineConflict(
  conflictId: unknown,
  requestKey: string,
): Promise<OfflineActionResult<{ id: string }>> {
  if (!isUuid(conflictId)) return { ok: false, error: "value_invalid" };
  return door("review_conflict", { conflict_id: conflictId }, requestKey);
}
