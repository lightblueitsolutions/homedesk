import "server-only";
import { after } from "next/server";
import { t } from "@/core/i18n";
import { isEmailConfigured, sendEmail, type SupportFooter } from "./email";
import { authUserFor } from "./links";
import { sessionIdOf } from "./jwt";
import { passwordChecks } from "./throttle";
import { trustHash } from "./two-factor";
import { getAccess } from "./access";
import { bareAuthClient, serverKeyClient, userClient } from "./supabase";

export type Portal = "staff" | "platform";

export type SignInError =
  | "invalid" // wrong username or password, locked, disabled, no sign-in yet: all look the same
  | "address_blocked" // 20 failures from this internet address in 15 minutes
  | "code_not_sent" // the email code could not be sent
  | "too_many_codes" // 3 codes in 5 minutes for this person (standard 1.4)
  | "unavailable"; // something on our side failed

export type SignInResult = { ok: true; next: string } | { ok: false; error: SignInError };

interface Visitor {
  ip: string | null;
  device: string;
  /** Approximate place for the signed-in devices list (standard 5.5); null when unknown. */
  place?: string | null;
}

function landingPath(portal: Portal, landing: string | undefined): string {
  if (portal === "platform") return "/platform";
  return landing === "field" ? "/field" : "/";
}

/**
 * The person's own landing page (DL-1930) when they chose one the database still allows, else the
 * usual one. Read as the person, with the session just set; any failure keeps the usual page.
 */
export async function chosenLandingPath(
  portal: Portal,
  usual: string,
  db: Awaited<ReturnType<typeof userClient>>,
): Promise<string> {
  if (portal === "platform") return usual;
  const { data } = await db.rpc("my_landing_path");
  return typeof data === "string" && !data.startsWith("//") && /^\/[a-z0-9/-]*$/.test(data)
    ? data
    : usual;
}

function codePath(portal: Portal): string {
  return portal === "platform" ? "/platform/sign-in/code" : "/sign-in/code";
}

/** The screen a person whose manager asked for a new password sees first (standard 5.2). */
export const NEW_PASSWORD_PATH = "/sign-in/new-password";

/** Emails a 6-digit code (sign-in, or an Owner handover step). True when it went out. */
export async function emailCode(
  to: string,
  code: string,
  who: { userId?: string; username?: string } = {},
): Promise<boolean> {
  const result = await sendEmail(
    {
      to,
      subject: t("access.email.codeSubject", { product: t("shell.product.name"), code }),
      text: t("access.email.codeBody", { code }),
      support: who.userId || who.username ? await supportFor(who) : null,
    },
    { kind: "sign_in_code" },
  );
  return result.sent;
}

/**
 * The person's company support contact for the email footer (standard 2.3, DL-2346), read with the
 * service key because the person has no session yet. Any failure sends the code without a footer.
 */
async function supportFor(who: {
  userId?: string;
  username?: string;
}): Promise<SupportFooter | null> {
  try {
    const { data, error } = who.userId
      ? await serverKeyClient().rpc("support_contact_for_user", { p_user_id: who.userId })
      : await serverKeyClient().rpc("support_contact_for_username", {
          p_username: who.username ?? "",
        });
    if (error || !data) return null;
    const r = data as Partial<SupportFooter>;
    return r.name && r.email && r.phone ? { name: r.name, email: r.email, phone: r.phone } : null;
  } catch {
    // Never let the footer stop the code (card TC-P4M54-03).
    return null;
  }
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
    p_place: visitor.place ?? null,
    // Two-factor (standard 6.1 §5.7): a remembered computer skips the second step, and the email
    // code is offered only once email sending is set up (DL-3125).
    p_trust_hash: portal === "staff" ? await trustHash() : null,
    p_email_ready: isEmailConfigured(),
  });
  if (error || !data) {
    await admin.auth.admin.signOut(tokens.access_token, "local").catch(() => undefined);
    return { ok: false, error: "unavailable" };
  }
  const started = data as {
    needs_code: boolean;
    /** The second step: "email" (a code was made), "app" or "app_setup" (authenticator). */
    second_step?: "email" | "app" | "app_setup";
    code?: string;
    email?: string;
    landing?: string;
    too_many_codes?: boolean;
    needs_password?: boolean;
  };

  if (started.needs_code && started.too_many_codes) {
    await admin.auth.admin.signOut(tokens.access_token, "local").catch(() => undefined);
    return { ok: false, error: "too_many_codes" };
  }
  if (started.needs_code && (started.second_step ?? "email") === "email") {
    const sent =
      started.email && started.code
        ? await emailCode(started.email, started.code, { userId })
        : false;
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
    next: started.needs_code
      ? codePath(portal)
      : started.needs_password
        ? NEW_PASSWORD_PATH
        : await chosenLandingPath(portal, landingPath(portal, started.landing), supabase),
  };
}

/**
 * Starts a Supabase Auth session for a person HomeDesk has already checked, without any password:
 * Supabase Auth makes a one-time token for the hidden address (nothing is emailed) and the server
 * exchanges it at once. Supabase Auth's own password for every person is random and never used, so
 * guessing passwords against Supabase Auth directly gets nowhere (review of PR 5, B2).
 * If the hidden address was changed outside HomeDesk, it is put back once.
 * Also used by the AI connector (DL-1003): each connected assistant gets its own such session.
 */
export async function startAuthSession(
  userId: string,
  loginEmail: string,
): Promise<{ access_token: string; refresh_token: string } | null> {
  const admin = serverKeyClient();
  for (let attempt = 0; attempt < 2; attempt++) {
    const { data: link, error } = await admin.auth.admin.generateLink({
      type: "magiclink",
      email: loginEmail,
    });
    const tokenHash = link?.properties?.hashed_token;
    if (!error && tokenHash && link.user?.id === userId) {
      const { data: verified, error: verifyError } = await bareAuthClient().auth.verifyOtp({
        type: "magiclink",
        token_hash: tokenHash,
      });
      if (verifyError || !verified.session || verified.user?.id !== userId) return null;
      return verified.session;
    }
    if (attempt > 0) break;
    const { error: repairError } = await admin.auth.admin.updateUserById(userId, {
      email: loginEmail,
      email_confirm: true,
    });
    if (repairError) return null;
  }
  return null;
}

/**
 * Username, email or mobile number, and password (then, when needed, an email code on the next
 * screen). The database finds the account and checks the password itself, in the same locked step
 * that counts wrong tries.
 */
export async function signInWithPassword(
  portal: Portal,
  username: string,
  password: string,
  visitor: Visitor,
): Promise<SignInResult> {
  const checked = await passwordChecks.run(async () =>
    serverKeyClient().rpc("auth_password_sign_in", {
      p_portal: portal,
      p_username: username,
      p_password: password,
      p_ip: visitor.ip,
    }),
  );
  if (!checked) return { ok: false, error: "unavailable" };
  const { data, error } = checked;
  if (error || !data) return { ok: false, error: "unavailable" };
  const step = data as { outcome: string; user_id?: string; login_email?: string };
  if (step.outcome === "address_blocked") return { ok: false, error: "address_blocked" };
  if (step.outcome !== "ok" || !step.user_id || !step.login_email)
    return { ok: false, error: "invalid" };

  const session = await startAuthSession(step.user_id, step.login_email);
  if (!session) return { ok: false, error: "unavailable" };
  return adoptSession(portal, step.user_id, session, visitor, false);
}

/** The session id inside the signed-in person's own, verified sign-in token. */
export async function currentSessionId(): Promise<string | null> {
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

export type ResendOutcome =
  "sent" | "wait" | "too_many" | "too_many_codes" | "not_waiting" | "code_not_sent";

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
  let userId: string | undefined;
  try {
    const { data: claims } = await (await userClient()).auth.getClaims();
    userId = typeof claims?.claims?.sub === "string" ? claims.claims.sub : undefined;
  } catch {
    userId = undefined; // the code still goes out, without the footer
  }
  return r.email && r.code && (await emailCode(r.email, r.code, { userId }))
    ? "sent"
    : "code_not_sent";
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
  // Sent after the reply, so the answer time is the same whether or not the username is real
  // (review of PR 5, S1).
  const { code: digits, email } = r;
  // The footer lookup runs here too, after the reply, so it cannot change the answer time.
  if (digits && email) after(() => emailCode(email, digits, { username }).then(() => undefined));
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
  const r = data as {
    outcome: CodeOutcome | "needs_account";
    user_id?: string;
    login_email?: string;
  };
  let userId = r.user_id;
  let loginEmail = r.login_email;
  if (r.outcome === "needs_account" && r.login_email) {
    // Invited, not yet set up (standard 7.1): the right code is their first sign-in. The Supabase
    // Auth user for the address reserved with the code is made now and linked in one locked step.
    const created = await authUserFor(r.login_email);
    if (!created) return { ok: false, error: "unavailable" };
    const { data: attached, error: attachError } = await admin.rpc("auth_attach_code_user", {
      p_challenge_id: challengeId,
      p_user_id: created,
      p_ip: visitor.ip,
    });
    const a = attached as { outcome?: string; user_id?: string; login_email?: string } | null;
    if (attachError || a?.outcome !== "ok") return { ok: false, error: "expired" };
    userId = a.user_id;
    loginEmail = a.login_email;
  } else if (r.outcome !== "ok") {
    return { ok: false, error: r.outcome as CodeOutcome };
  }
  if (!userId || !loginEmail) return { ok: false, error: "unavailable" };

  const session = await startAuthSession(userId, loginEmail);
  if (!session) return { ok: false, error: "unavailable" };
  return adoptSession("staff", userId, session, visitor, true);
}

/** Ends the signed-in person's own session: Sign out, or the idle timer. */
export async function signOut(reason: "signed_out" | "idle"): Promise<void> {
  const supabase = await userClient();
  await supabase.rpc("my_session_end", { p_reason: reason });
  await supabase.auth.signOut({ scope: "local" });
}

export type NewPasswordOutcome =
  | "ok"
  | "not_needed"
  | "same_as_before"
  | "too_short"
  | "too_long"
  | "needs_letter"
  | "needs_number"
  | "unavailable";

/**
 * The new password a manager asked for (standard 5.2). The database checks the session is the
 * person's own and waiting for one, stores the hash, and ends every other session.
 */
export async function setRequiredPassword(
  password: string,
  visitor: Visitor,
): Promise<NewPasswordOutcome> {
  const sessionId = await currentSessionId();
  if (!sessionId) return "not_needed";
  const checked = await passwordChecks.run(async () =>
    serverKeyClient().rpc("auth_set_new_password", {
      p_session_id: sessionId,
      p_password: password,
      p_ip: visitor.ip,
    }),
  );
  if (!checked || checked.error || typeof checked.data !== "string") return "unavailable";
  return checked.data as NewPasswordOutcome;
}

/** Where a person goes once the second step is passed: their own landing page or the usual one. */
export async function landingAfterCode(): Promise<string> {
  const access = await getAccess();
  const usual =
    access?.kind === "platform" ? "/platform" : access?.landing === "field" ? "/field" : "/";
  return chosenLandingPath(
    access?.kind === "platform" ? "platform" : "staff",
    usual,
    await userClient(),
  );
}
