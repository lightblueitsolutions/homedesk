"use server";

import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { isUuid } from "@/core/auth/route";
import { currentSessionId } from "@/core/auth/sign-in";
import { delayErrorKeys, delayProblems, type DelayPatch, type DelayResult } from "../model";
import { keyedDoor } from "@/core/idempotency/server";
import { maySetting } from "@/core/permissions/settings-access";

// Saves one workspace's delay alert settings. Same design as branch hours and the admin screens:
// checks who is signed in and the shape of what the screen sent, then ONE server-only database call
// (delay_alerts_action) acts as the person's live session with the visitor address verified from
// the hosting platform's headers. The database checks "Manage settings" and every rule again, and
// the activity log records the change. Users have no write right on the table itself.
export async function saveDelaySettings(
  id: string,
  patch: DelayPatch,
  requestKey: string,
): Promise<DelayResult> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, errors: ["not_signed_in"] };
  if (!maySetting(me, "delay_alerts", "manage")) {
    return { ok: false, errors: ["not_allowed"] };
  }
  if (!isUuid(id) || !patch || typeof patch !== "object") {
    return { ok: false, errors: ["value_invalid"] };
  }
  const flags = [
    patch.isAssignedAlerted,
    patch.isBranchManagerAlerted,
    patch.isReceptionistAlerted,
  ];
  if (!flags.every((f) => typeof f === "boolean")) return { ok: false, errors: ["value_invalid"] };
  const problems = delayProblems(patch);
  if (problems.length) return { ok: false, errors: problems };
  const sessionId = await currentSessionId();
  if (!sessionId) return { ok: false, errors: ["not_signed_in"] };
  const { error } = await keyedDoor(
    "delay_alerts_action",
    sessionId,
    visitorIp(await headers()),
    "save_settings",
    {
      id,
      dispatch_within_minutes: patch.dispatchWithinMinutes,
      complete_within_minutes: patch.completeWithinMinutes,
      is_assigned_alerted: patch.isAssignedAlerted,
      is_branch_manager_alerted: patch.isBranchManagerAlerted,
      is_receptionist_alerted: patch.isReceptionistAlerted,
    },
    requestKey,
  );
  if (error) return { ok: false, errors: delayErrorKeys(error) };
  return { ok: true };
}
