import "server-only";
import { userClient } from "@/core/auth/supabase";
import type { MyAiState } from "./data";

/**
 * Reads for the AI connect page (standard 6.1 §22.2). Supabase's OAuth server sends the browser
 * here with an authorization id; the page shows who is signed in, the company, the AI app's
 * registered name, and then Allow and Cancel, or why it cannot connect.
 */
export type ConnectView =
  | { kind: "expired" }
  | { kind: "redirect"; url: string }
  | { kind: "refused"; reason: string; appName: string; state: MyAiState | null }
  | { kind: "confirm"; appName: string; state: MyAiState }
  | { kind: "allow"; appName: string; state: MyAiState };

export const appNameOf = (client: { name?: string | null } | null | undefined) =>
  (client?.name || "AI assistant").slice(0, 80);

export async function connectView(authorizationId: string): Promise<ConnectView> {
  const db = await userClient();
  const { data: details, error } = await db.auth.oauth.getAuthorizationDetails(authorizationId);
  if (error || !details) return { kind: "expired" };
  // Already approved before (and not since disconnected, which withdraws the approval).
  if (!("authorization_id" in details)) return { kind: "redirect", url: details.redirect_url };
  const appName = appNameOf(details.client);
  const { data: st } = await db.rpc("my_ai_state");
  const state = (st ?? null) as MyAiState | null;
  // Checks the switches (a refusal is written to AI Activity, §22.7); nothing is connected yet.
  const { data: check } = await db.rpc("ai_connection_open", {
    p_client: details.client.id,
    p_commit: false,
  });
  const res = (check ?? {}) as { ok?: boolean; reason?: string };
  if (res.reason === "confirm_again" && state) return { kind: "confirm", appName, state };
  if (!res.ok || !state)
    return { kind: "refused", reason: res.reason ?? "inactive", appName, state };
  return { kind: "allow", appName, state };
}
