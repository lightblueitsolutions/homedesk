import { reply, readRequest, str } from "@/core/auth/route";
import { landingAfterCode } from "@/core/auth/sign-in";
import { passBackupCode } from "@/core/auth/two-factor-steps";

/** A Super Admin's backup code instead of the second step (standard 6.1 §5.7). */
export async function POST(request: Request) {
  const r = await readRequest(request, { signInAttempt: true });
  if (!r.ok) return r.response;
  const code = str(r.body.code, 20);
  if (!code || !/^[a-z0-9 -]{10,20}$/i.test(code)) return reply({ error: "wrong" }, 400);
  const outcome = await passBackupCode(code, r.body.remember === true, r.visitor.ip);
  if (outcome !== "ok") return reply({ error: outcome }, 400);
  return reply({ next: await landingAfterCode() });
}
