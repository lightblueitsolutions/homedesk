import "server-only";
import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import { supabasePublishableKey, supabaseUrl } from "@/core/auth/config";
import { sessionIdOf } from "@/core/auth/jwt";
import { startAuthSession } from "@/core/auth/sign-in";
import { bareAuthClient, serverKeyClient } from "@/core/auth/supabase";
import { isToken, newToken, seal, tokenExpiry, unseal } from "../lib/seal";
import type { DoorResult, ToolContext } from "./tools";
import { keyedDoor } from "@/core/idempotency/server";
import { newRequestKey } from "@/core/idempotency/key";
import { PRODUCT_NAME } from "@/core/config/product";

// The server half of the AI connector's sign-in (DL-1003, DL-1007). The database decides every
// rule (codes, PKCE, switch, permission, expiry, revocation, rate limit); this file only makes the
// assistant's own Supabase sign-in, seals it with the assistant's token, and opens it again.

const ACCESS = "access";
const REFRESH = "refresh";
/** An access token lives at most an hour, and ends a minute before the sign-in behind it. */
const ACCESS_SECONDS = 3600;

interface SupabaseTokens {
  access_token: string;
  refresh_token: string;
}

export interface IssuedTokens {
  access_token: string;
  refresh_token: string;
  expires_in: number;
}

export type TokenError = "invalid_grant" | "access_denied" | "temporarily_unavailable";

function accessExpiry(jwt: string): Date {
  const exp = tokenExpiry(jwt);
  const latest = Date.now() + ACCESS_SECONDS * 1000;
  const fromJwt = exp ? exp * 1000 - 60_000 : latest;
  return new Date(Math.min(latest, fromJwt));
}

function newPair(session: SupabaseTokens) {
  const access = newToken();
  const refresh = newToken();
  const expiresAt = accessExpiry(session.access_token);
  return {
    access,
    refresh,
    expiresAt,
    accessSealed: seal(access, ACCESS, { t: session.access_token }),
    refreshSealed: seal(refresh, REFRESH, { t: session.refresh_token }),
  };
}

function issued(p: ReturnType<typeof newPair>): IssuedTokens {
  return {
    access_token: p.access,
    refresh_token: p.refresh,
    expires_in: Math.max(60, Math.floor((p.expiresAt.getTime() - Date.now()) / 1000)),
  };
}

async function endSupabaseSession(jwt: string) {
  await serverKeyClient()
    .auth.admin.signOut(jwt, "local")
    .catch(() => undefined);
}

/** authorization_code: the code, its assistant, its return address and the PKCE proof. */
export async function exchangeCode(
  input: { code: string; clientId: string; redirectUri: string; verifier: string },
  ip: string | null,
): Promise<{ ok: true; tokens: IssuedTokens } | { ok: false; error: TokenError }> {
  const admin = serverKeyClient();
  const { data, error } = await admin.rpc("ai_redeem_code", {
    p_code: input.code,
    p_client_id: input.clientId,
    p_redirect_uri: input.redirectUri,
    p_code_verifier: input.verifier,
  });
  if (error || !data) return { ok: false, error: "temporarily_unavailable" };
  const r = data as { outcome: string; grant_id?: string; user_id?: string; login_email?: string };
  if (r.outcome === "access_denied") return { ok: false, error: "access_denied" };
  if (r.outcome !== "ok" || !r.grant_id || !r.user_id || !r.login_email)
    return { ok: false, error: "invalid_grant" };

  const session = await startAuthSession(r.user_id, r.login_email);
  const sessionId = session ? sessionIdOf(session.access_token) : null;
  if (!session || !sessionId) return { ok: false, error: "temporarily_unavailable" };
  const pair = newPair(session);
  const { data: act, error: actError } = await admin.rpc("ai_activate_grant", {
    p_grant_id: r.grant_id,
    p_session_id: sessionId,
    p_ip: ip,
    p_access_token: pair.access,
    p_access_sealed: pair.accessSealed,
    p_access_expires_at: pair.expiresAt.toISOString(),
    p_refresh_token: pair.refresh,
    p_refresh_sealed: pair.refreshSealed,
  });
  if (actError || (act as { outcome?: string } | null)?.outcome !== "ok") {
    await endSupabaseSession(session.access_token);
    return { ok: false, error: "invalid_grant" };
  }
  return { ok: true, tokens: issued(pair) };
}

/** refresh_token: single use; a reused one ends the connection (the database decides). */
export async function refreshTokens(input: {
  refreshToken: string;
  clientId: string;
}): Promise<{ ok: true; tokens: IssuedTokens } | { ok: false; error: TokenError }> {
  if (!isToken(input.refreshToken)) return { ok: false, error: "invalid_grant" };
  const admin = serverKeyClient();
  const { data, error } = await admin.rpc("ai_begin_refresh", {
    p_refresh_token: input.refreshToken,
    p_client_id: input.clientId,
  });
  if (error || !data) return { ok: false, error: "temporarily_unavailable" };
  const r = data as { outcome: string; grant_id?: string; sealed?: string; session_id?: string };
  if (r.outcome !== "ok" || !r.grant_id || !r.sealed) return { ok: false, error: "invalid_grant" };
  const inner = unseal<{ t: string }>(input.refreshToken, REFRESH, r.sealed);
  if (!inner) return { ok: false, error: "invalid_grant" };

  const { data: renewed, error: renewError } = await bareAuthClient().auth.refreshSession({
    refresh_token: inner.t,
  });
  const session = renewed?.session;
  if (renewError || !session || sessionIdOf(session.access_token) !== r.session_id) {
    await admin.rpc("ai_undo_refresh", { p_refresh_token: input.refreshToken });
    return { ok: false, error: "temporarily_unavailable" };
  }
  const pair = newPair(session);
  const { data: done } = await admin.rpc("ai_finish_refresh", {
    p_grant_id: r.grant_id,
    p_access_token: pair.access,
    p_access_sealed: pair.accessSealed,
    p_access_expires_at: pair.expiresAt.toISOString(),
    p_refresh_token: pair.refresh,
    p_refresh_sealed: pair.refreshSealed,
  });
  if ((done as { outcome?: string } | null)?.outcome !== "ok")
    return { ok: false, error: "invalid_grant" };
  return { ok: true, tokens: issued(pair) };
}

/** Token revocation (RFC 7009): ends the connection the token belongs to. Always "fine". */
export async function revokeToken(token: string): Promise<void> {
  if (!isToken(token)) return;
  await serverKeyClient().rpc("ai_revoke_token", { p_token: token });
}

export type UseResult =
  | { ok: true; ctx: ToolContext }
  | { ok: false; error: "invalid_token" | "rate_limited" | "unavailable" };

/**
 * Every MCP request: checks the access token in the database (switch, permission, expiry,
 * revocation, 60 calls and 10 changes a minute), then acts as the assistant's own session.
 */
export async function checkAccessToken(
  token: string,
  ip: string | null,
  use: { calls: number; changes: number } = { calls: 1, changes: 0 },
): Promise<UseResult> {
  if (!isToken(token)) return { ok: false, error: "invalid_token" };
  const admin = serverKeyClient();
  const { data, error } = await admin.rpc("ai_use_token", {
    p_access_token: token,
    p_ip: ip,
    p_calls: use.calls,
    p_changes: use.changes,
  });
  if (error || !data) return { ok: false, error: "unavailable" };
  const r = data as { outcome: string; session_id?: string; sealed?: string };
  if (r.outcome === "rate_limited") return { ok: false, error: "rate_limited" };
  if (r.outcome !== "ok" || !r.session_id || !r.sealed)
    return { ok: false, error: "invalid_token" };
  const inner = unseal<{ t: string }>(token, ACCESS, r.sealed);
  if (!inner) return { ok: false, error: "invalid_token" };

  const sessionId = r.session_id;
  const db: SupabaseClient = createClient(supabaseUrl(), supabasePublishableKey(), {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
    global: { headers: { Authorization: `Bearer ${inner.t}` } },
  });
  const door = async (
    fn: "jobs_action",
    action: string,
    args: Record<string, unknown>,
  ): Promise<DoorResult> => {
    // Every change carries a one-time key (standard 1.3). An assistant's tool call is one action;
    // the tool protocol has no key of its own, so each call gets a new one (DL-2407).
    const { data: out, error: doorError } = await keyedDoor(
      fn,
      sessionId,
      ip,
      action,
      args,
      newRequestKey(),
    );
    if (doorError)
      return {
        ok: false,
        message: doorError.message || `${PRODUCT_NAME} refused this change.`,
      };
    return { ok: true, data: (out as { data?: unknown } | null)?.data ?? null };
  };
  return { ok: true, ctx: { db, door } };
}
