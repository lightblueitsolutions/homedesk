import "server-only";
import { t } from "@/core/i18n";
import { sendEmail } from "./email";
import { sessionIdOf } from "./jwt";
import { bareAuthClient, serverKeyClient, userClient } from "./supabase";

export type Portal = "staff" | "platform";

export type SignInError =
  | "invalid" // wrong username or password, locked, disabled, no sign-in yet: all look the same
  | "address_blocked" // 20 failures from this internet address in 15 minutes
  | "code_not_sent" // the email code could not be sent
  | "unavailable"; // something on our side failed

export type SignInResult = { ok: true; next: string } | { ok: false; error: SignInError };

interface Visitor {
  ip: string | null;
  device: string;
}

function landingPath(portal: Portal, landing: string | undefined): string {
  if (portal === "platform") return "/platform";
  return landing === "field" ? "/field" : "/";
}

function codePath(portal: Portal): string {
  return portal === "platform" ? "/platform/sign-in/code" : "/sign-in/code";
}

async function emailCode(to: string, code: string): Promise<boolean> {
  const result = await sendEmail({
    to,
    subject: t("access.email.codeSubject"),
    text: t("access.email.codeBody", { code }),
  });
  return result.sent;
}

/**
 * Registers a Supabase Auth session with HomeDesk, sends the email code when one is needed, and
 * only then hands the session to the browser's cookies. On any failure the session is ended.
 */
async function adoptSession(
  portal: Portal,
  userId: string,
  tokens: { access_token: string; refresh_token: string },
  visitor: Visitor,
  codeVerified: boolean,
): Promise<SignInResult> {
  const admin = serverKeyClient();
  const sessionId = sessionIdOf(tokens.access_token);
  if (!sessionId) return { ok: false, error: "unavailable" };

  const { data, error } = await admin.rpc("auth_start_session", {
    p_portal: portal,
    p_user_id: userId,
    p_session_id: sessionId,
    p_ip: visitor.ip,
    p_device_label: visitor.device,
    p_code_verified: codeVerified,
  });
  if (error || !data) {
    await admin.auth.admin.signOut(tokens.access_token, "local").catch(() => undefined);
    return { ok: false, error: "unavailable" };
  }
  const started = data as { needs_code: boolean; code?: string; email?: string; landing?: string };

  if (started.needs_code) {
    const sent =
      started.email && started.code ? await emailCode(started.email, started.code) : false;
    if (!sent) {
      await admin.auth.admin.signOut(tokens.access_token, "local").catch(() => undefined);
      return { ok: false, error: "code_not_sent" };
    }
  }

  const supabase = await userClient();
  const { error: setError } = await supabase.auth.setSession(tokens);
  if (setError) return { ok: false, error: "unavailable" };
  return {
    ok: true,
    next: started.needs_code ? codePath(portal) : landingPath(portal, started.landing),
  };
}

/** Username and password (then, when needed, an email code on the next screen). */
export async function signInWithPassword(
  portal: Portal,
  username: string,
  password: string,
  visitor: Visitor,
): Promise<SignInResult> {
  const admin = serverKeyClient();
  const { data: begin, error } = await admin.rpc("auth_begin_password_sign_in", {
    p_portal: portal,
    p_username: username,
    p_ip: visitor.ip,
  });
  if (error || !begin) return { ok: false, error: "unavailable" };
  const step = begin as { outcome: string; user_id?: string; login_email?: string };
  if (step.outcome === "address_blocked") return { ok: false, error: "address_blocked" };
  if (step.outcome !== "proceed" || !step.user_id || !step.login_email)
    return { ok: false, error: "invalid" };

  const auth = bareAuthClient();
  const { data: signedIn, error: authError } = await auth.auth.signInWithPassword({
    email: step.login_email,
    password,
  });
  const succeeded = !authError && Boolean(signedIn.session);
  await admin.rpc("auth_finish_password_sign_in", {
    p_user_id: step.user_id,
    p_succeeded: succeeded,
    p_ip: visitor.ip,
  });
  if (!succeeded || !signedIn.session) return { ok: false, error: "invalid" };

  return adoptSession(portal, step.user_id, signedIn.session, visitor, false);
}

/** The session id inside the signed-in person's own, verified sign-in token. */
async function currentSessionId(): Promise<string | null> {
  const supabase = await userClient();
  const { data } = await supabase.auth.getClaims();
  const sid = (data?.claims as { session_id?: unknown } | undefined)?.session_id;
  return typeof sid === "string" ? sid : null;
}

export type CodeOutcome =
  "ok" | "wrong" | "expired" | "too_many" | "address_blocked" | "unavailable";

/** The email code for the session that is waiting for one. */
export async function verifySessionCode(code: string, visitor: Visitor): Promise<CodeOutcome> {
  const sessionId = await currentSessionId();
  if (!sessionId) return "expired";
  const { data, error } = await serverKeyClient().rpc("auth_verify_session_code", {
    p_session_id: sessionId,
    p_code: code,
    p_ip: visitor.ip,
  });
  if (error) return "unavailable";
  return data as CodeOutcome;
}

export type ResendOutcome = "sent" | "wait" | "too_many" | "not_waiting" | "code_not_sent";

export async function resendSessionCode(visitor: Visitor): Promise<ResendOutcome> {
  const sessionId = await currentSessionId();
  if (!sessionId) return "not_waiting";
  const { data, error } = await serverKeyClient().rpc("auth_resend_session_code", {
    p_session_id: sessionId,
    p_ip: visitor.ip,
  });
  if (error || !data) return "not_waiting";
  const r = data as { outcome: ResendOutcome; code?: string; email?: string };
  if (r.outcome !== "sent") return r.outcome;
  return r.email && r.code && (await emailCode(r.email, r.code)) ? "sent" : "code_not_sent";
}

/** Code-only sign-in, step 1. Always answers the same way; the challenge id goes in a cookie. */
export async function beginCodeSignIn(
  username: string,
  visitor: Visitor,
): Promise<{ ok: true; challengeId: string } | { ok: false; error: SignInError }> {
  const { data, error } = await serverKeyClient().rpc("auth_begin_code_sign_in", {
    p_username: username,
    p_ip: visitor.ip,
  });
  if (error || !data) return { ok: false, error: "unavailable" };
  const r = data as { outcome: string; challenge_id?: string; code?: string; email?: string };
  if (r.outcome === "address_blocked") return { ok: false, error: "address_blocked" };
  if (!r.challenge_id) return { ok: false, error: "unavailable" };
  if (r.code && r.email) await emailCode(r.email, r.code);
  return { ok: true, challengeId: r.challenge_id };
}

/** Code-only sign-in, step 2: on the right code, starts the session without a password. */
export async function finishCodeSignIn(
  challengeId: string,
  code: string,
  visitor: Visitor,
): Promise<SignInResult | { ok: false; error: CodeOutcome }> {
  const admin = serverKeyClient();
  const { data, error } = await admin.rpc("auth_verify_code_sign_in", {
    p_challenge_id: challengeId,
    p_code: code,
    p_ip: visitor.ip,
  });
  if (error || !data) return { ok: false, error: "unavailable" };
  const r = data as { outcome: CodeOutcome; user_id?: string; login_email?: string };
  if (r.outcome !== "ok" || !r.user_id || !r.login_email) return { ok: false, error: r.outcome };

  // Supabase Auth makes a one-time sign-in token for the hidden address; nothing is emailed.
  const { data: link, error: linkError } = await admin.auth.admin.generateLink({
    type: "magiclink",
    email: r.login_email,
  });
  const tokenHash = link?.properties?.hashed_token;
  if (linkError || !tokenHash) return { ok: false, error: "unavailable" };
  const { data: verified, error: verifyError } = await bareAuthClient().auth.verifyOtp({
    type: "magiclink",
    token_hash: tokenHash,
  });
  if (verifyError || !verified.session) return { ok: false, error: "unavailable" };
  await admin.rpc("auth_finish_password_sign_in", {
    p_user_id: r.user_id,
    p_succeeded: true,
    p_ip: visitor.ip,
  });
  return adoptSession("staff", r.user_id, verified.session, visitor, true);
}

/** Ends the signed-in person's own session: Sign out, or the idle timer. */
export async function signOut(reason: "signed_out" | "idle"): Promise<void> {
  const supabase = await userClient();
  await supabase.rpc("my_session_end", { p_reason: reason });
  await supabase.auth.signOut({ scope: "local" });
}
