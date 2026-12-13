"use server";

import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { isUuid } from "@/core/auth/route";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient } from "@/core/auth/supabase";
import { adminErrorKeys, type AdminResult } from "../admin-model";

/**
 * Signed-in devices (standard 6.1 §5.5, DL-3110..3119). Each action goes through ONE server-only
 * database door, public.sign_in_action, acting as the person's own live session with the visitor
 * address from the hosting platform's headers; the database checks who may end which device.
 * Ending a session twice does nothing more, so these saves carry no one-time key (DL-3115).
 */
async function door<T>(action: string, args: Record<string, unknown>): Promise<AdminResult<T>> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, errors: ["not_signed_in"] };
  const sessionId = await currentSessionId();
  if (!sessionId) return { ok: false, errors: ["not_signed_in"] };
  const { data, error } = await serverKeyClient().rpc("sign_in_action", {
    p_session_id: sessionId,
    p_ip: visitorIp(await headers()),
    p_action: action,
    p_args: args,
  });
  if (error) return { ok: false, errors: adminErrorKeys(error) };
  return { ok: true, data: data as T };
}

/** Signs out one device: one of your own others, or (Super Admin) anyone's in the company. */
export async function endSession(sessionId: unknown): Promise<AdminResult<{ ended: number }>> {
  if (!isUuid(sessionId)) return { ok: false, errors: ["value_invalid"] };
  return door("end_session", { session_id: sessionId });
}

/** Signs out every other device of the signed-in person. */
export async function endMyOtherSessions(): Promise<AdminResult<{ ended: number }>> {
  return door("end_my_others", {});
}

export interface SignInRulesInput {
  idleSignOutMinutes: number;
  /** "HH:MM" in the company's time zone, or "" for none. */
  dailySignOutTime: string;
}

/** The Super Admin's sign-out rules (standard 5.5). */
export async function saveSignInRules(input: unknown): Promise<AdminResult<unknown>> {
  const v = input as Partial<SignInRulesInput> | null;
  const minutes = v?.idleSignOutMinutes;
  const time = v?.dailySignOutTime ?? "";
  if (!Number.isInteger(minutes) || typeof time !== "string" || !/^((\d{2}):(\d{2}))?$/.test(time))
    return { ok: false, errors: ["value_invalid"] };
  return door("save_rules", { idle_sign_out_minutes: minutes, daily_sign_out_time: time || null });
}
