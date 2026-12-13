import { isCode } from "@/core/auth/password-policy";
import { reply, readRequest, str } from "@/core/auth/route";
import { landingAfterCode } from "@/core/auth/sign-in";
import { passAppCode } from "@/core/auth/two-factor-steps";

/** The authenticator code as the second step of a sign-in (standard 6.1 §5.7). */
export async function POST(request: Request) {
  const r = await readRequest(request, { signInAttempt: true });
  if (!r.ok) return r.response;
  const code = str(r.body.code, 10);
  if (!code || !isCode(code)) return reply({ error: "wrong" }, 400);
  const outcome = await passAppCode(code, r.body.remember === true, r.visitor.ip);
  if (outcome !== "ok") return reply({ error: outcome }, 400);
  return reply({ next: await landingAfterCode() });
}
