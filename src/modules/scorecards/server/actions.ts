"use server";

import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { keyedDoor } from "@/core/idempotency/server";
import { isWeight, scorecardErrors, type ScorecardResult } from "../model";

/**
 * The Owner's settings of the scorecards: the weights of the driver score (they add up to 100) and
 * whether staff see the leaderboard. One server-only database call acts as the person's live
 * session, checks "Owner only" and the range again, and the activity log records the change.
 */
export async function saveScorecards(
  input: { deliveryWeight: number; leaderboard: boolean },
  requestKey: string,
): Promise<ScorecardResult> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, errors: ["not_signed_in"] };
  if (!me.isOwner) return { ok: false, errors: ["not_allowed"] };
  if (!input || typeof input !== "object" || typeof input.leaderboard !== "boolean")
    return { ok: false, errors: ["value_invalid"] };
  if (!isWeight(input.deliveryWeight)) return { ok: false, errors: ["weight_invalid"] };
  const sessionId = await currentSessionId();
  if (!sessionId) return { ok: false, errors: ["not_signed_in"] };
  const { error } = await keyedDoor(
    "scorecard_action",
    sessionId,
    visitorIp(await headers()),
    "save_settings",
    { delivery_weight: input.deliveryWeight, leaderboard: input.leaderboard },
    requestKey,
  );
  return error ? { ok: false, errors: scorecardErrors(error) } : { ok: true };
}
