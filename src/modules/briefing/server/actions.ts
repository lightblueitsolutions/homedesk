"use server";

import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { keyedDoor } from "@/core/idempotency/server";
import { parseTimeOfDay } from "@/modules/jobs/model";
import { BRIEFING_ERRORS, isMorning, type BriefingError, type SaveAnswer } from "../model";

const no = (error: BriefingError): SaveAnswer => ({ ok: false, error });

/** The Owner's switch and time for the morning briefing. The database checks the Owner again. */
export async function saveBriefing(
  input: { isOn: boolean; at: string },
  requestKey: string,
): Promise<SaveAnswer> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return no("not_signed_in");
  if (!me.isOwner) return no("not_allowed");
  const sessionId = await currentSessionId();
  if (!sessionId) return no("not_signed_in");
  const at = typeof input?.at === "string" ? parseTimeOfDay(input.at) : null;
  if (typeof input?.isOn !== "boolean" || !at) return no("value_invalid");
  if (!isMorning(at)) return no("briefing_time_invalid");
  const { error } = await keyedDoor(
    "briefing_action",
    sessionId,
    visitorIp(await headers()),
    "save",
    { is_on: input.isOn, at },
    requestKey,
  );
  if (error) {
    const known = BRIEFING_ERRORS.find((k) => k === error.hint);
    return no(known ?? (error.code === "42501" ? "not_allowed" : "failed"));
  }
  return { ok: true, data: { isOn: input.isOn, at } };
}
