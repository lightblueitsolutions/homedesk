"use server";

import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { errorKeysFrom, isUuid, type AnnouncementResult } from "../model";
import { keyedDoor } from "@/core/idempotency/server";

// Server actions for announcements. Each one checks who is signed in and the shape of what the
// screen sent, then goes through ONE server-only database call (announcements_action) that acts as
// the person's live session and records the visitor's verified internet address (DL-074 design).
// The database checks every permission and rule again; its refusals come back as language keys.

async function call<T>(
  action: string,
  args: Record<string, unknown>,
  requestKey?: unknown,
): Promise<AnnouncementResult<T>> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, errors: ["not_signed_in"] };
  const sessionId = await currentSessionId();
  if (!sessionId) return { ok: false, errors: ["not_signed_in"] };
  const ip = visitorIp(await headers());
  const { data, error } = await keyedDoor(
    "announcements_action",
    sessionId,
    ip,
    action,
    args,
    requestKey ?? (args as { request_key?: unknown }).request_key,
  );
  if (error) return { ok: false, errors: errorKeysFrom(error) };
  return { ok: true, data: (data as { data: T }).data };
}

const invalid = <T>(): AnnouncementResult<T> => ({ ok: false, errors: ["value_invalid"] });

export interface SendInput {
  title: string;
  message: string;
  branchIds: string[];
  roleIds: string[];
  mustAcknowledge: boolean;
  /** Local date-times as the screen holds them ("2026-11-24T09:30"); blank = now / 7 days later. */
  showFrom: string;
  showUntil: string;
}

/** Sends an announcement (section 11). */
export async function sendAnnouncement(
  input: SendInput,
  requestKey: string,
): Promise<AnnouncementResult<{ id: string; repeat: boolean; notified: number }>> {
  if (
    typeof input?.title !== "string" ||
    typeof input.message !== "string" ||
    !Array.isArray(input.branchIds) ||
    !Array.isArray(input.roleIds) ||
    !input.branchIds.every(isUuid) ||
    !input.roleIds.every(isUuid) ||
    typeof input.mustAcknowledge !== "boolean" ||
    typeof input.showFrom !== "string" ||
    typeof input.showUntil !== "string"
  ) {
    return invalid();
  }
  return call(
    "send",
    {
      title: input.title,
      message: input.message,
      branch_ids: input.branchIds,
      role_ids: input.roleIds,
      must_acknowledge: input.mustAcknowledge,
      show_from: input.showFrom || null,
      show_until: input.showUntil || null,
    },
    requestKey,
  );
}

/** Takes an announcement down (its sender, or the Owner). */
export async function withdrawAnnouncement(
  id: string,
  requestKey: string,
): Promise<AnnouncementResult<null>> {
  if (!isUuid(id)) return invalid();
  const r = await call<unknown>("withdraw", { announcement_id: id }, requestKey);
  return r.ok ? { ok: true, data: null } : r;
}

/** "Dismiss": the person has seen an ordinary announcement. */
export async function markAnnouncementRead(
  id: string,
  requestKey: string,
): Promise<AnnouncementResult<null>> {
  if (!isUuid(id)) return invalid();
  const r = await call<unknown>("read", { announcement_id: id }, requestKey);
  return r.ok ? { ok: true, data: null } : r;
}

/** "I have read this": the person acknowledges an announcement that asks for it. */
export async function acknowledgeAnnouncement(
  id: string,
  requestKey: string,
): Promise<AnnouncementResult<null>> {
  if (!isUuid(id)) return invalid();
  const r = await call<unknown>("acknowledge", { announcement_id: id }, requestKey);
  return r.ok ? { ok: true, data: null } : r;
}
