import { getAccess } from "@/core/auth/access";
import { passwordProblem } from "@/core/auth/password-policy";
import { reply, readRequest, str } from "@/core/auth/route";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient } from "@/core/auth/supabase";

// Change own password: only when the tenant's "Staff may change own password" is on. Checked here
// and again in the database, which stores the new hash, ends every other session of the person and
// logs the change with the visitor's address, all in one server-only step (review of PR 5, S2, S3).
export async function POST(request: Request) {
  const r = await readRequest(request);
  if (!r.ok) return r.response;
  const access = await getAccess();
  if (!access || access.kind !== "staff") return reply({ error: "signed_out" }, 401);
  if (!access.mayChangeOwnPassword) return reply({ error: "forbidden" }, 403);
  const password = str(r.body.password, 200);
  const problem = password ? passwordProblem(password) : "too_short";
  if (problem || !password) return reply({ error: problem }, 400);
  const sessionId = await currentSessionId();
  if (!sessionId) return reply({ error: "signed_out" }, 401);
  const { data, error } = await serverKeyClient().rpc("auth_change_own_password", {
    p_session_id: sessionId,
    p_password: password,
    p_ip: r.visitor.ip,
  });
  if (error) return reply({ error: error.code === "42501" ? "signed_out" : "unavailable" }, 503);
  if (data === "ok") return reply({ ok: true });
  if (data === "forbidden") return reply({ error: "forbidden" }, 403);
  return reply({ error: data }, 400);
}
