"use server";

import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { keyedDoor } from "@/core/idempotency/server";
import { SETUP_STEPS, type Mark } from "../model";

// The Owner marks a wizard step done or skipped, or finishes. One server-only database call that
// acts as the Owner's live session; the database checks the Owner and the step rules again.
export async function markSetupStep(
  step: string | null,
  action: Parameters<Mark>[1],
  requestKey: string,
): Promise<{ ok: boolean; error?: string }> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, error: "not_signed_in" };
  if (step !== null && !SETUP_STEPS.some((s) => s.key === step))
    return { ok: false, error: "invalid" };
  if (!["open", "done", "skip", "finish", "show"].includes(action))
    return { ok: false, error: "invalid" };
  const sessionId = await currentSessionId();
  if (!sessionId) return { ok: false, error: "not_signed_in" };
  const { data, error } = await keyedDoor(
    "setup_wizard_mark",
    sessionId,
    visitorIp(await headers()),
    action,
    { step },
    requestKey,
  );
  if (error) return { ok: false, error: error.code === "42501" ? "not_allowed" : "unavailable" };
  const outcome = (data as { outcome?: string } | null)?.outcome ?? "invalid";
  return outcome === "ok" ? { ok: true } : { ok: false, error: outcome };
}
