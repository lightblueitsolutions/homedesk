"use server";

import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient } from "@/core/auth/supabase";

// The AI connector screen's two changes, through one server-only database door that acts as the
// person's live session and records their verified address (same design as access_action). The
// database checks again who may do what (DL-1010).

export type AiResult = { ok: true } | { ok: false; error: string };

const KNOWN = ["not_allowed", "not_found", "value_invalid"];
const isUuid = (v: unknown): v is string =>
  typeof v === "string" &&
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v);

async function act(action: string, args: Record<string, unknown>): Promise<AiResult> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, error: "not_allowed" };
  const sessionId = await currentSessionId();
  if (!sessionId) return { ok: false, error: "not_allowed" };
  const { error } = await serverKeyClient().rpc("ai_connector_action", {
    p_session_id: sessionId,
    p_ip: visitorIp(await headers()),
    p_action: action,
    p_args: args,
  });
  if (error) {
    const key = (error as { hint?: string }).hint ?? "";
    return { ok: false, error: KNOWN.includes(key) ? key : "failed" };
  }
  return { ok: true };
}

export async function setConnectorOn(on: unknown): Promise<AiResult> {
  if (typeof on !== "boolean") return { ok: false, error: "value_invalid" };
  return act("set_on", { on });
}

export async function disconnectAssistant(grantId: unknown): Promise<AiResult> {
  if (!isUuid(grantId)) return { ok: false, error: "value_invalid" };
  return act("disconnect", { grant_id: grantId });
}
