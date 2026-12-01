"use server";

import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient } from "@/core/auth/supabase";
import { SETUP_STEPS } from "../model";

// The Owner marks a wizard step done or skipped, or finishes. One server-only database call that
// acts as the Owner's live session; the database checks the Owner and the step rules again.
export async function markSetupStep(
  step: string | null,
  action: "done" | "skip" | "finish",
): Promise<{ ok: boolean; error?: string }> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, error: "not_signed_in" };
  if (step !== null && !SETUP_STEPS.some((s) => s.key === step))
    return { ok: false, error: "invalid" };
  if (!["done", "skip", "finish"].includes(action)) return { ok: false, error: "invalid" };
  const sessionId = await currentSessionId();
  if (!sessionId) return { ok: false, error: "not_signed_in" };
  const { data, error } = await serverKeyClient().rpc("setup_wizard_mark", {
    p_session_id: sessionId,
    p_ip: visitorIp(await headers()),
    p_step: step,
    p_action: action,
  });
  if (error) return { ok: false, error: error.code === "42501" ? "not_allowed" : "unavailable" };
  const outcome = (data as { outcome?: string } | null)?.outcome ?? "invalid";
  return outcome === "ok" ? { ok: true } : { ok: false, error: outcome };
}
