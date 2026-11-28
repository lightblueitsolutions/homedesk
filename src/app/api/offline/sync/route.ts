import { getAccess } from "@/core/auth/access";
import { readRequest, reply } from "@/core/auth/route";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient } from "@/core/auth/supabase";
import { syncPayload } from "@/modules/offline/model";

// One change a phone made offline (Phase 3 section 15). The same server-only door pattern as every
// other action: the database acts as the caller's live session, records the verified visitor
// address, and checks the company, the job's team, the permission and every rule again. The
// phone's own idea of who it is or what it may do is never trusted.
export async function POST(request: Request) {
  const r = await readRequest(request);
  if (!r.ok) return r.response;
  const access = await getAccess();
  if (!access || access.kind !== "staff") return reply({ error: "not_signed_in" }, 401);
  const payload = syncPayload(r.body);
  if (!payload) return reply({ error: "value_invalid" }, 400);
  const sessionId = await currentSessionId();
  if (!sessionId) return reply({ error: "not_signed_in" }, 401);

  const { data, error } = await serverKeyClient().rpc("offline_action", {
    p_session_id: sessionId,
    p_ip: r.visitor.ip,
    p_action: "sync",
    p_args: payload,
  });
  if (error) {
    const key =
      typeof error.hint === "string" && /^[a-z0-9_]{1,60}$/.test(error.hint)
        ? error.hint
        : "failed";
    if (key === "failed") return reply({ error: "failed" }, 503);
    return reply({ error: key }, error.code === "42501" ? 403 : error.code === "P0002" ? 404 : 400);
  }
  const out = ((data as { data?: Record<string, unknown> } | null)?.data ?? {}) as Record<
    string,
    unknown
  >;
  return reply({
    outcome: out.outcome,
    key: out.key ?? null,
    conflict: out.conflict === true,
    repeated: out.repeated === true,
  });
}
