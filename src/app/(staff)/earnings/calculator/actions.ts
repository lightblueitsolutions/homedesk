"use server";

import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { userClient } from "@/core/auth/supabase";
import {
  calcErrorKeys,
  cleanAmount,
  isUuid,
  type CalcResult,
  type Month,
} from "@/modules/incentive-calculator/model";
import { keyedDoor } from "@/core/idempotency/server";

// Incentive calculator (DL-1100 to DL-1110). The month is read as the signed-in person: the
// database checks the plan is theirs (or that they manage the rules), works out every amount from
// the plan's own rules, and changes nothing. The company switch goes through the server-only door,
// as the person's live session, with the visitor address verified from the hosting platform.

/** The month for one plan at an average sale ("" = the person's own recent average). */
export async function loadMonth(input: unknown): Promise<CalcResult<Month>> {
  const a = (input && typeof input === "object" ? input : {}) as Record<string, unknown>;
  const avg = typeof a.avgSale === "string" ? cleanAmount(a.avgSale) : "";
  if (!isUuid(a.ruleId) || !isUuid(a.workspaceId) || avg === null) {
    return { ok: false, errors: ["value_invalid"] };
  }
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, errors: ["not_signed_in"] };
  const db = await userClient();
  const { data, error } = await db.rpc("incentive_calculator", {
    p_rule_id: a.ruleId,
    p_workspace_id: a.workspaceId,
    p_avg_sale: avg === "" ? null : avg,
  });
  if (error || !data) return { ok: false, errors: calcErrorKeys(error) };
  return { ok: true, data: data as Month };
}

/** The Owner switches the calculator on or off for staff. */
export async function saveCalculatorSwitch(
  isOn: unknown,
  requestKey: string,
): Promise<CalcResult<{ is_on: boolean }>> {
  if (typeof isOn !== "boolean") return { ok: false, errors: ["value_invalid"] };
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, errors: ["not_signed_in"] };
  const sessionId = await currentSessionId();
  if (!sessionId) return { ok: false, errors: ["not_signed_in"] };
  const { data, error } = await keyedDoor(
    "incentive_calculator_action",
    sessionId,
    visitorIp(await headers()),
    "save_settings",
    { is_on: isOn },
    requestKey,
  );
  if (error) return { ok: false, errors: calcErrorKeys(error) };
  return { ok: true, data: (data as { data: { is_on: boolean } }).data };
}
