import "server-only";
import {
  passwordProblem,
  isValidUsername,
  normaliseUsername,
  type PasswordProblem,
} from "./password-policy";
import { serverKeyClient } from "./supabase";

export interface LinkInfo {
  valid: boolean;
  purpose?: "staff_setup" | "password_reset" | "owner_setup";
  fullName?: string;
  username?: string;
  company?: string;
  expiresAt?: string;
}

/** Looks at a set-up or reset link without using it. Never reveals anything for a bad link. */
export async function checkLink(token: string): Promise<LinkInfo> {
  if (!/^[A-Za-z0-9_-]{40,60}$/.test(token)) return { valid: false };
  const { data, error } = await serverKeyClient().rpc("auth_check_link", {
    p_token: token,
    p_username: null,
  });
  if (error || !data) return { valid: false };
  const d = data as {
    valid: boolean;
    purpose?: LinkInfo["purpose"];
    full_name?: string;
    username?: string;
    company?: string;
    expires_at?: string;
  };
  if (!d.valid) return { valid: false };
  return {
    valid: true,
    purpose: d.purpose,
    fullName: d.full_name,
    username: d.username,
    company: d.company,
    expiresAt: d.expires_at,
  };
}

export type RedeemLinkResult =
  | { ok: true; username: string }
  | {
      ok: false;
      error: "invalid" | "username_taken" | "username_format" | PasswordProblem | "unavailable";
    };

/**
 * Uses a link: sets the password in Supabase Auth (which stores only a hash), then marks the link
 * used and links the sign-in. The issuer of the link never sees the password.
 */
export async function redeemLink(
  token: string,
  password: string,
  wantedUsername?: string,
): Promise<RedeemLinkResult> {
  const problem = passwordProblem(password);
  if (problem) return { ok: false, error: problem };
  if (!/^[A-Za-z0-9_-]{40,60}$/.test(token)) return { ok: false, error: "invalid" };

  const admin = serverKeyClient();
  const username = wantedUsername !== undefined ? normaliseUsername(wantedUsername) : null;
  const { data: info, error } = await admin.rpc("auth_check_link", {
    p_token: token,
    p_username: username,
  });
  if (error || !info) return { ok: false, error: "unavailable" };
  const d = info as {
    valid: boolean;
    purpose?: string;
    user_id?: string | null;
    login_email?: string;
    username_ok?: boolean;
  };
  if (!d.valid || !d.login_email) return { ok: false, error: "invalid" };
  if (d.purpose === "owner_setup") {
    if (!username || !isValidUsername(username)) return { ok: false, error: "username_format" };
    if (!d.username_ok) return { ok: false, error: "username_taken" };
  }

  let userId = d.user_id ?? null;
  if (userId) {
    const { error: updError } = await admin.auth.admin.updateUserById(userId, { password });
    if (updError) return { ok: false, error: "unavailable" };
  } else {
    const { data: created, error: createError } = await admin.auth.admin.createUser({
      email: d.login_email,
      password,
      email_confirm: true,
    });
    if (createError || !created.user) return { ok: false, error: "unavailable" };
    userId = created.user.id;
  }

  const { data: done, error: doneError } = await admin.rpc("auth_complete_link", {
    p_token: token,
    p_user_id: userId,
    p_username: username,
  });
  if (doneError || !done) return { ok: false, error: "unavailable" };
  const r = done as { outcome: string; username?: string };
  if (r.outcome === "username_taken") return { ok: false, error: "username_taken" };
  if (r.outcome !== "ok") return { ok: false, error: "invalid" };
  return { ok: true, username: r.username ?? "" };
}
