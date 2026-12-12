import { passwordProblem } from "@/core/auth/password-policy";
import { reply, readRequest, str } from "@/core/auth/route";
import { setRequiredPassword } from "@/core/auth/sign-in";

/**
 * A person whose manager asked for a new password (standard step 9) chooses it here. The database
 * checks the live session, the password rules and that it differs from the old one; on success the
 * session becomes a normal one.
 */
export async function POST(request: Request) {
  const r = await readRequest(request, { signInAttempt: true });
  if (!r.ok) return r.response;
  const password = str(r.body.password, 200);
  if (!password) return reply({ error: "too_short" }, 400);
  const problem = passwordProblem(password);
  if (problem) return reply({ error: problem }, 400);
  const outcome = await setRequiredPassword(password, r.visitor);
  if (outcome !== "ok") return reply({ error: outcome }, 400);
  return reply({ next: "/" });
}
