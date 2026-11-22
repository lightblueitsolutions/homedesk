import { getAccess } from "@/core/auth/access";
import { passwordProblem } from "@/core/auth/password-policy";
import { reply, readRequest, str } from "@/core/auth/route";
import { serverKeyClient, userClient } from "@/core/auth/supabase";

// Change own password: only when the tenant's "Staff may change own password" is on. Every other
// session of the person ends; this one stays.
export async function POST(request: Request) {
  const r = await readRequest(request);
  if (!r.ok) return r.response;
  const access = await getAccess();
  if (!access || access.kind !== "staff") return reply({ error: "signed_out" }, 401);
  if (!access.mayChangeOwnPassword) return reply({ error: "forbidden" }, 403);
  const password = str(r.body.password, 200);
  const problem = password ? passwordProblem(password) : "too_short";
  if (problem || !password) return reply({ error: problem }, 400);
  const { error } = await serverKeyClient().auth.admin.updateUserById(access.userId, { password });
  if (error) return reply({ error: "unavailable" }, 503);
  const supabase = await userClient();
  const { error: logError } = await supabase.rpc("my_password_changed");
  if (logError) return reply({ error: "forbidden" }, 403);
  return reply({ ok: true });
}
