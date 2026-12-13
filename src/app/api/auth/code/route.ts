import { isCode } from "@/core/auth/password-policy";
import { reply, readRequest, str } from "@/core/auth/route";
import { currentSessionId, landingAfterCode, verifySessionCode } from "@/core/auth/sign-in";
import { serverKeyClient } from "@/core/auth/supabase";
import { newTrustToken, setTrustCookie } from "@/core/auth/two-factor";

export async function POST(request: Request) {
  const r = await readRequest(request, { signInAttempt: true });
  if (!r.ok) return r.response;
  const code = str(r.body.code, 10);
  if (!code || !isCode(code)) return reply({ error: "wrong" }, 400);
  const outcome = await verifySessionCode(code, r.visitor);
  if (outcome !== "ok") return reply({ error: outcome }, 400);
  // The email code as a two-factor step (standard 6.1 §5.7): logged, and this computer remembered
  // when the person asked and the role allows it. Nothing happens for other sessions.
  const sessionId = await currentSessionId();
  if (sessionId) {
    const trust = r.body.remember === true ? newTrustToken() : null;
    const { data } = await serverKeyClient().rpc("auth_two_factor_after_email", {
      p_session_id: sessionId,
      p_trust_hash: trust?.hash ?? null,
    });
    if (trust && data === true) await setTrustCookie(trust.token);
  }
  return reply({ next: await landingAfterCode() });
}
