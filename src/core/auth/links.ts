import "server-only";
import { randomBytes } from "node:crypto";
import {
  passwordProblem,
  isValidUsername,
  normaliseUsername,
  type PasswordProblem,
} from "./password-policy";
import { t } from "@/core/i18n";
import { serverKeyClient } from "./supabase";
import { passwordChecks } from "./throttle";

export interface LinkInfo {
  valid: boolean;
  purpose?: "staff_setup" | "password_reset" | "owner_setup" | "platform_setup";
  fullName?: string;
  username?: string;
  company?: string;
  expiresAt?: string;
}

/** A platform user's set-up link (Phase 4 step 2): same page, its own one-time link table. */
async function checkPlatformLink(token: string): Promise<LinkInfo> {
  const { data, error } = await serverKeyClient().rpc("auth_check_platform_link", {
    p_token: token,
  });
  const d = (data ?? {}) as {
    valid?: boolean;
    full_name?: string;
    username?: string;
    expires_at?: string;
  };
  if (error || !d.valid) return { valid: false };
  return {
    valid: true,
    purpose: "platform_setup",
    fullName: d.full_name,
    username: d.username,
    company: t("shell.product.name"),
    expiresAt: d.expires_at,
  };
}

/** Looks at a set-up or reset link without using it. Never reveals anything for a bad link. */
export async function checkLink(token: string): Promise<LinkInfo> {
  if (!/^[A-Za-z0-9_-]{40,60}$/.test(token)) return { valid: false };
  const { data, error } = await serverKeyClient().rpc("auth_check_link", {
    p_token: token,
    p_username: null,
  });
  if (error || !data) return { valid: false };
  if (!(data as { valid: boolean }).valid) return checkPlatformLink(token);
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
 * Uses a link. The database checks the link, marks it used and stores the new password hash in one
 * locked step (review of PR 5, S5); the issuer of the link never sees the password. A person with
 * no sign-in yet first gets a Supabase Auth user for the hidden address the link reserved, with a
 * random password nobody knows (HomeDesk never uses Supabase Auth's password).
 */
export async function redeemLink(
  token: string,
  password: string,
  visitorIp: string | null,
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
    login_email?: string | null;
    username_ok?: boolean;
  };
  if (!d.valid) return redeemPlatformLink(token, password, visitorIp);
  if (!d.login_email) return { ok: false, error: "invalid" };
  if (d.purpose === "owner_setup") {
    if (!username || !isValidUsername(username)) return { ok: false, error: "username_format" };
    if (!d.username_ok) return { ok: false, error: "username_taken" };
  }

  const userId = d.user_id ?? (await authUserFor(d.login_email));
  if (!userId) return { ok: false, error: "unavailable" };

  const redeemed = await passwordChecks.run(async () =>
    admin.rpc("auth_redeem_link", {
      p_token: token,
      p_user_id: userId,
      p_password: password,
      p_username: username,
      p_ip: visitorIp,
    }),
  );
  if (!redeemed) return { ok: false, error: "unavailable" };
  const { data: done, error: doneError } = redeemed;
  if (doneError || !done) return { ok: false, error: "unavailable" };
  const r = done as { outcome: string; username?: string };
  if (r.outcome === "ok") return { ok: true, username: r.username ?? "" };
  if (
    r.outcome === "username_taken" ||
    r.outcome === "username_format" ||
    r.outcome === "too_short" ||
    r.outcome === "too_long" ||
    r.outcome === "needs_letter" ||
    r.outcome === "needs_number"
  )
    return { ok: false, error: r.outcome };
  return { ok: false, error: "invalid" };
}

/** Uses a platform user's set-up link: the database checks it, marks it used and stores the hash. */
async function redeemPlatformLink(
  token: string,
  password: string,
  visitorIp: string | null,
): Promise<RedeemLinkResult> {
  const redeemed = await passwordChecks.run(async () =>
    serverKeyClient().rpc("auth_redeem_platform_link", {
      p_token: token,
      p_password: password,
      p_ip: visitorIp,
    }),
  );
  if (!redeemed || redeemed.error || !redeemed.data) return { ok: false, error: "unavailable" };
  const r = redeemed.data as { outcome: string; username?: string };
  if (r.outcome === "ok") return { ok: true, username: r.username ?? "" };
  if (
    r.outcome === "too_short" ||
    r.outcome === "too_long" ||
    r.outcome === "needs_letter" ||
    r.outcome === "needs_number"
  )
    return { ok: false, error: r.outcome };
  return { ok: false, error: "invalid" };
}

/** The Supabase Auth user of a hidden address, created (random password) when there is none yet. */
export async function authUserFor(loginEmail: string): Promise<string | null> {
  const admin = serverKeyClient();
  const { data: created } = await admin.auth.admin.createUser({
    email: loginEmail,
    password: randomBytes(32).toString("base64url"),
    email_confirm: true,
  });
  if (created?.user) return created.user.id;
  // Already made by an earlier or simultaneous attempt with the same link: look it up.
  const { data: link } = await admin.auth.admin.generateLink({
    type: "magiclink",
    email: loginEmail,
  });
  return link?.user?.email === loginEmail ? link.user.id : null;
}
