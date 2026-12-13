import { getAccess, isSuperAdmin } from "@/core/auth/access";
import { isUuid, reply, readRequest, str } from "@/core/auth/route";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient } from "@/core/auth/supabase";

// The Product Admin resets a company person's two-step sign-in on a verified support request, for
// example a Super Admin who lost their phone and their backup codes (standard 6.1 §5.7). The reason
// records the request; the database checks the caller again, logs it and tells the person.
export async function POST(request: Request, ctx: { params: Promise<{ staffId: string }> }) {
  const { staffId } = await ctx.params;
  const r = await readRequest(request);
  if (!r.ok) return r.response;
  if (!isUuid(staffId)) return reply({ error: "not_found" }, 404);
  const access = await getAccess();
  if (!access) return reply({ error: "signed_out" }, 401);
  if (!isSuperAdmin(access)) return reply({ error: "forbidden" }, 403);
  const reason = str(r.body.reason, 500)?.trim() ?? "";
  if (reason.length < 5) return reply({ error: "reason_needed" }, 400);
  const sessionId = await currentSessionId();
  if (!sessionId) return reply({ error: "signed_out" }, 401);
  const { error } = await serverKeyClient().rpc("platform_two_factor_reset", {
    p_session_id: sessionId,
    p_ip: r.visitor.ip,
    p_staff_id: staffId,
    p_reason: reason,
  });
  if (error) {
    if (error.code === "42501") return reply({ error: "forbidden" }, 403);
    if (error.code === "22023") return reply({ error: "reason_needed" }, 400);
    return reply({ error: "unavailable" }, 503);
  }
  return reply({ ok: true });
}
