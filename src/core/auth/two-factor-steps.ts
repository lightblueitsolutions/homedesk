import "server-only";
import { isEmailConfigured } from "./email";
import { emailCode, currentSessionId, type CodeOutcome } from "./sign-in";
import { serverKeyClient } from "./supabase";
import { unseal, sealSecret } from "./seal";
import { verifyTotp } from "./totp";
import { newTrustToken, normaliseBackupCode, setTrustCookie, sha256 } from "./two-factor";

/**
 * The second step of a sign-in (standard 6.1 §5.7, DL-3120..3149), as the server runs it for the
 * session in the person's own verified sign-in token. The database decides what the session is
 * waiting for and counts wrong tries; the server checks authenticator codes against the key it
 * keeps encrypted.
 */

export interface SecondStep {
  waiting: boolean;
  step?: "email" | "app" | "app_setup";
  username?: string;
  can_use_email?: boolean;
  can_use_app?: boolean;
  can_use_backup?: boolean;
  remember_days?: number;
  /** An open session was sent here because its role became Mandatory (standard 8.1 §5.7, DL-5943). */
  owed?: boolean;
  /** An email code went out and still works. */
  code_sent?: boolean;
  /** Not waiting, because: nothing is asked after all, or only a password sign-in can go on. */
  instead?: "released" | "use_password";
}

/** What the second-step screen shows for this browser's session. */
export async function secondStep(): Promise<SecondStep> {
  const sessionId = await currentSessionId();
  if (!sessionId) return { waiting: false };
  const db = serverKeyClient();
  // An open session whose role became Mandatory: this puts the step before the person (DL-5943).
  const owe = await db.rpc("auth_two_factor_owe", {
    p_session_id: sessionId,
    p_email_ready: isEmailConfigured(),
  });
  const outcome = (owe.data as { outcome?: string } | null)?.outcome;
  if (outcome === "released" || outcome === "use_password")
    return { waiting: false, instead: outcome };
  const { data, error } = await db.rpc("auth_two_factor_step", {
    p_session_id: sessionId,
    p_email_ready: isEmailConfigured(),
  });
  if (error || !data) return { waiting: false };
  return data as SecondStep;
}

type StepOutcome = CodeOutcome;

async function finish(
  result: { data: unknown; error: unknown },
  trust: { token: string } | null,
): Promise<StepOutcome> {
  if (result.error || !result.data) return "unavailable";
  const r = result.data as { outcome: StepOutcome; remembered?: boolean };
  if (r.outcome === "ok" && trust && r.remembered) await setTrustCookie(trust.token);
  return r.outcome;
}

/** An authenticator code. */
export async function passAppCode(
  code: string,
  remember: boolean,
  ip: string | null,
): Promise<StepOutcome> {
  const sessionId = await currentSessionId();
  const key = sealSecret();
  if (!sessionId || !key) return "expired";
  const db = serverKeyClient();
  const { data, error } = await db.rpc("auth_two_factor_app_secret", {
    p_session_id: sessionId,
    p_ip: ip,
  });
  const s = data as { outcome: string; secret_enc?: string; last_step?: number } | null;
  if (error || !s) return "unavailable";
  if (s.outcome !== "ok" || !s.secret_enc) return s.outcome as StepOutcome;
  const plain = unseal(s.secret_enc, key);
  const step = plain ? verifyTotp(plain, code, Date.now(), Number(s.last_step ?? 0)) : null;
  const trust = remember ? newTrustToken() : null;
  return finish(
    await db.rpc("auth_two_factor_app_result", {
      p_session_id: sessionId,
      p_ip: ip,
      p_step: step,
      p_trust_hash: trust?.hash ?? null,
    }),
    trust,
  );
}

/** Sets up the authenticator during sign-in: the key made for the screen, and its first code. */
export async function setUpApp(
  sealed: string,
  code: string,
  remember: boolean,
  ip: string | null,
): Promise<StepOutcome> {
  const sessionId = await currentSessionId();
  const key = sealSecret();
  if (!sessionId || !key) return "expired";
  const plain = unseal(sealed, key);
  const step = plain ? verifyTotp(plain, code, Date.now()) : null;
  const trust = remember ? newTrustToken() : null;
  return finish(
    await serverKeyClient().rpc("auth_two_factor_app_setup", {
      p_session_id: sessionId,
      p_ip: ip,
      p_secret_enc: sealed,
      p_step: step,
      p_trust_hash: trust?.hash ?? null,
    }),
    trust,
  );
}

/** A Super Admin's backup code. */
export async function passBackupCode(
  code: string,
  remember: boolean,
  ip: string | null,
): Promise<StepOutcome> {
  const sessionId = await currentSessionId();
  if (!sessionId) return "expired";
  const trust = remember ? newTrustToken() : null;
  return finish(
    await serverKeyClient().rpc("auth_two_factor_backup", {
      p_session_id: sessionId,
      p_ip: ip,
      p_code_hash: sha256(normaliseBackupCode(code)),
      p_trust_hash: trust?.hash ?? null,
    }),
    trust,
  );
}

/** Switch to an email code (after a password only) and send it. */
export async function switchToEmail(
  ip: string | null,
): Promise<"sent" | "not_waiting" | "too_many_codes" | "code_not_sent"> {
  const sessionId = await currentSessionId();
  if (!sessionId) return "not_waiting";
  const { data, error } = await serverKeyClient().rpc("auth_two_factor_use_email", {
    p_session_id: sessionId,
    p_ip: ip,
    p_email_ready: isEmailConfigured(),
  });
  const r = data as { outcome: string; code?: string; email?: string } | null;
  if (error || !r) return "not_waiting";
  if (r.outcome !== "sent") return r.outcome as "not_waiting" | "too_many_codes";
  return r.code && r.email && (await emailCode(r.email, r.code)) ? "sent" : "code_not_sent";
}

/** Back to the authenticator after choosing the email code. */
export async function switchToApp(): Promise<boolean> {
  const sessionId = await currentSessionId();
  if (!sessionId) return false;
  const { data } = await serverKeyClient().rpc("auth_two_factor_use_app", {
    p_session_id: sessionId,
  });
  return (data as { outcome?: string } | null)?.outcome === "ok";
}
