"use server";

import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient } from "@/core/auth/supabase";
import {
  countsFrom,
  retentionErrorKeys,
  retentionProblems,
  type RetentionPatch,
  type RetentionResult,
} from "../model";
import { keyedDoor } from "@/core/idempotency/server";

// The Owner's clean-up limits. Same design as every settings screen: checks who is signed in and
// the shape of what the screen sent, then ONE server-only database call (retention_action) acts as
// the person's live session with the visitor address verified from the hosting platform's headers.
// The database checks "Owner only" and every range again, and the activity log records a change.
// Users have no write right on the table itself.
async function call(
  action: "preview" | "save_settings",
  patch: RetentionPatch,
  requestKey?: unknown,
): Promise<RetentionResult> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, errors: ["not_signed_in"] };
  if (!me.isOwner) return { ok: false, errors: ["not_allowed"] };
  if (!patch || typeof patch !== "object") return { ok: false, errors: ["value_invalid"] };
  const problems = retentionProblems(patch);
  if (problems.length) return { ok: false, errors: problems };
  const sessionId = await currentSessionId();
  if (!sessionId) return { ok: false, errors: ["not_signed_in"] };
  const args = {
    photo_months: patch.photoMonths,
    location_history_days: patch.locationHistoryDays,
  };
  const ip = visitorIp(await headers());
  // A preview changes nothing, so it needs no one-time key; a save does (standard 1.3).
  const { data, error } =
    action === "preview"
      ? await serverKeyClient().rpc("retention_action", {
          p_session_id: sessionId,
          p_ip: ip,
          p_action: action,
          p_args: args,
        })
      : await keyedDoor("retention_action", sessionId, ip, action, args, requestKey);
  if (error) return { ok: false, errors: retentionErrorKeys(error) };
  return { ok: true, counts: countsFrom((data as { data?: unknown } | null)?.data) };
}

/** What the next nightly run would remove with these limits. Changes nothing. */
export async function previewRetention(patch: RetentionPatch): Promise<RetentionResult> {
  return call("preview", patch);
}

/** Saves the limits; returns what the next run will remove with them. */
export async function saveRetention(
  patch: RetentionPatch,
  requestKey: string,
): Promise<RetentionResult> {
  return call("save_settings", patch, requestKey);
}
