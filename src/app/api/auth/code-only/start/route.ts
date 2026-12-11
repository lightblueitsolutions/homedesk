import { cookies } from "next/headers";
import { reply, readRequest, str } from "@/core/auth/route";
import { beginCodeSignIn } from "@/core/auth/sign-in";
import { authCookieOptions } from "@/core/auth/supabase";
import { IDENTITY_MAX } from "@/core/auth/password-policy";
import { codeRequests } from "@/core/auth/throttle";

export async function POST(request: Request) {
  const r = await readRequest(request, { signInAttempt: true });
  if (!r.ok) return r.response;
  const username = str(r.body.username, IDENTITY_MAX);
  if (!username) return reply({ error: "invalid" }, 400);
  if (!codeRequests.allow(r.visitor.ip)) return reply({ error: "too_many_codes" }, 429);
  const result = await beginCodeSignIn(username, r.visitor);
  if (!result.ok) return reply({ error: result.error }, 400);
  (await cookies()).set("hd_code_challenge", result.challengeId, {
    ...authCookieOptions,
    maxAge: 600,
  });
  return reply({ ok: true });
}
