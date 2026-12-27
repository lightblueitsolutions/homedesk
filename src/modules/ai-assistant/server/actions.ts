"use server";

import { cookies } from "next/headers";
import { redirect } from "next/navigation";
import { getAccess } from "@/core/auth/access";
import { signOut } from "@/core/auth/sign-in";
import { userClient } from "@/core/auth/supabase";
import { keyedRpc } from "@/core/idempotency/server";
import { CONNECT_COOKIE, validAuthorizationId } from "../lib/connect";
import { refusalText } from "../lib/view";
import { appNameOf } from "./connect";

/**
 * The AI Assistant changes (standard 6.1 §22): the company switch, a role's AI setting, My AI
 * access, Disconnect, and the connect page's Allow and Cancel. Every change runs as the signed-in
 * person, with a one-time key, and the database checks again who may do what. No server key.
 */

export type AiResult = { ok: true } | { ok: false; error: string };

const KNOWN = [
  "not_allowed",
  "not_found",
  "tenant_off",
  "not_through_ai",
  "value_invalid",
  "request_key_used",
];
const isUuid = (v: unknown): v is string =>
  typeof v === "string" &&
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v);

async function run(
  fn: string,
  args: Record<string, unknown>,
  requestKey: unknown,
): Promise<AiResult> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, error: "not_allowed" };
  const { error } = await keyedRpc(await userClient(), fn, args, requestKey);
  if (error) {
    const key = (error as { hint?: string }).hint ?? "";
    return { ok: false, error: KNOWN.includes(key) ? key : "failed" };
  }
  return { ok: true };
}

/** Rule Settings, AI Assistant: the company switch (§22.4). */
export async function setAiAssistantAccess(on: unknown, requestKey: string): Promise<AiResult> {
  if (typeof on !== "boolean") return { ok: false, error: "value_invalid" };
  return run("set_ai_assistant_access", { p_on: on }, requestKey);
}

/** Role Master, AI assistant: may users of this role connect (§22.5). */
export async function setRoleAiAssistant(
  roleId: unknown,
  on: unknown,
  requestKey: string,
): Promise<AiResult> {
  if (!isUuid(roleId) || typeof on !== "boolean") return { ok: false, error: "value_invalid" };
  return run("set_role_ai_assistant", { p_role_id: roleId, p_on: on }, requestKey);
}

/** My profile, AI Assistant: My AI access (§22.6). */
export async function setMyAiAccess(on: unknown, requestKey: string): Promise<AiResult> {
  if (typeof on !== "boolean") return { ok: false, error: "value_invalid" };
  return run("set_my_ai_access", { p_on: on }, requestKey);
}

/** Disconnect one connection, all of one's own ("mine"), or every one ("all"). */
export async function disconnectAi(
  target: { id?: unknown; scope?: unknown },
  requestKey: string,
): Promise<AiResult> {
  if (target.id !== undefined) {
    if (!isUuid(target.id)) return { ok: false, error: "value_invalid" };
    return run("ai_disconnect", { p_id: target.id }, requestKey);
  }
  if (target.scope !== "mine" && target.scope !== "all")
    return { ok: false, error: "value_invalid" };
  return run("ai_disconnect", { p_scope: target.scope }, requestKey);
}

// ---------------------------------------------------------------- the connect page (§22.2)

export type ConnectResult =
  { ok: true; url: string; appName: string } | { ok: false; error: string; cancelledUrl?: string };

async function expired(): Promise<ConnectResult> {
  return { ok: false, error: "expired" };
}

/**
 * Allow: records the connection as the signed-in person (the database checks every switch again
 * and refuses an AI token), and only then approves the request at Supabase, which hands control
 * back to the AI app with its code.
 */
export async function allowConnect(authorizationId: unknown): Promise<ConnectResult> {
  if (!validAuthorizationId(authorizationId)) return expired();
  const db = await userClient();
  const { data: details } = await db.auth.oauth.getAuthorizationDetails(authorizationId);
  if (!details) return expired();
  if (!("authorization_id" in details))
    return { ok: true, url: details.redirect_url, appName: appNameOf(null) };
  const appName = appNameOf(details.client);
  const { data: opened } = await db.rpc("ai_connection_open", {
    p_client: details.client.id,
    p_commit: true,
  });
  const res = (opened ?? {}) as { ok?: boolean; reason?: string; id?: string };
  if (!res.ok) return { ok: false, error: refusalText(res.reason ?? "inactive") ?? "expired" };
  const { data: approved, error } = await db.auth.oauth.approveAuthorization(authorizationId, {
    skipBrowserRedirect: true,
  });
  if (error || !approved?.redirect_url) {
    // Supabase did not approve: end the connection just recorded, so nothing is left half-made.
    if (res.id) await keyedRpc(db, "ai_disconnect", { p_id: res.id }, crypto.randomUUID());
    return expired();
  }
  (await cookies()).delete(CONNECT_COOKIE);
  return { ok: true, url: approved.redirect_url, appName };
}

export async function cancelConnect(authorizationId: unknown): Promise<ConnectResult> {
  if (!validAuthorizationId(authorizationId)) return expired();
  const { data } = await (
    await userClient()
  ).auth.oauth.denyAuthorization(authorizationId, {
    skipBrowserRedirect: true,
  });
  (await cookies()).delete(CONNECT_COOKIE);
  return { ok: false, error: "cancelled", cancelledUrl: data?.redirect_url ?? "" };
}

/**
 * "Confirm it is you": a sign-in that uses an email code, entered more than 10 minutes ago, signs
 * in again (with a new code) before connecting. The request waits in its cookie meanwhile.
 */
export async function confirmAgain(authorizationId: unknown): Promise<void> {
  if (validAuthorizationId(authorizationId)) {
    (await cookies()).set(CONNECT_COOKIE, authorizationId, {
      httpOnly: true,
      sameSite: "lax",
      secure: process.env.NODE_ENV === "production",
      path: "/",
      maxAge: 15 * 60,
    });
  }
  await signOut("signed_out");
  redirect("/sign-in?next=/connect-ai/allow");
}
