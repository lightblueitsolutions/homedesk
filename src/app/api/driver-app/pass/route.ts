import { getAccess } from "@/core/auth/access";
import { isUuid, readRequest, reply } from "@/core/auth/route";
import { siteOrigin } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient } from "@/core/auth/supabase";

// The Android driver app asks for an upload pass when the driver's job is in progress (DL-4204).
// Signed-in route: one server-only database call acts as the caller's live session; the database
// checks that the caller is the job's tracked person and the job is in progress (Playbook 10.2).
export async function POST(request: Request) {
  const r = await readRequest(request);
  if (!r.ok) return r.response;
  const access = await getAccess();
  if (!access || access.kind !== "staff") return reply({ error: "not_signed_in" }, 401);
  const jobId = r.body.jobId;
  if (!isUuid(jobId)) return reply({ error: "value_invalid" }, 400);
  const sessionId = await currentSessionId();
  if (!sessionId) return reply({ error: "not_signed_in" }, 401);

  const { data, error } = await serverKeyClient().rpc("driver_app_action", {
    p_session_id: sessionId,
    p_ip: r.visitor.ip,
    p_action: "issue_pass",
    p_payload: { job_id: jobId },
  });
  if (error) {
    if (error.hint === "not_tracking") return reply({ error: "not_tracking" }, 403);
    if (error.code === "42501") return reply({ error: "not_signed_in" }, 401);
    return reply(
      { error: error.code === "22023" ? "value_invalid" : "failed" },
      error.code === "22023" ? 400 : 503,
    );
  }
  const result = (data ?? {}) as { pass?: string; interval_seconds?: number };
  // The pass goes to the phone once and is never stored by HomeDesk.
  return reply({
    pass: result.pass,
    intervalSeconds: result.interval_seconds ?? 30,
    uploadUrl: `${siteOrigin(request)}/api/driver-app/points`,
  });
}
