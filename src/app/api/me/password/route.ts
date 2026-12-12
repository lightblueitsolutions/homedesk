import { getAccess } from "@/core/auth/access";
import { passwordProblem } from "@/core/auth/password-policy";
import { reply, readRequest, str } from "@/core/auth/route";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient } from "@/core/auth/supabase";
import { passwordChecks } from "@/core/auth/throttle";

// Change own password: only when the tenant's "Staff may change own password" is on, and only
// with the current password (re-review R3), except within 15 minutes of signing in with an email
// code (forgot password, standard 5.2, DL-2881), which the database decides. Checked here
// and again in the database, which stores the new hash, ends every other session of the person and
// logs the change with the visitor's address, all in one server-only step (review of PR 5, S2, S3).
export async function POST(request: Request) {
  const r = await readRequest(request, { signInAttempt: true });
  if (!r.ok) return r.response;
  const access = await getAccess();
  if (!access || access.kind !== "staff") return reply({ error: "signed_out" }, 401);
  if (!access.mayChangeOwnPassword) return reply({ error: "forbidden" }, 403);
  // Empty only after an email-code sign-in; the database refuses it otherwise.
  const current = str(r.body.currentPassword ?? "", 200);
  if (current === null) return reply({ error: "wrong_current" }, 400);
  const password = str(r.body.password, 200);
  const problem = password ? passwordProblem(password) : "too_short";
  if (problem || !password) return reply({ error: problem }, 400);
  const sessionId = await currentSessionId();
  if (!sessionId) return reply({ error: "signed_out" }, 401);
  const checked = await passwordChecks.run(async () =>
    serverKeyClient().rpc("auth_change_own_password", {
      p_session_id: sessionId,
      p_current_password: current,
      p_password: password,
      p_ip: r.visitor.ip,
    }),
  );
  if (!checked) return reply({ error: "unavailable" }, 503);
  const { data, error } = checked;
  if (error) return reply({ error: error.code === "42501" ? "signed_out" : "unavailable" }, 503);
  if (data === "ok") return reply({ ok: true });
  if (data === "forbidden") return reply({ error: "forbidden" }, 403);
  return reply({ error: data }, 400);
}
