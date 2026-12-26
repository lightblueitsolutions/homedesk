import { getAccess } from "@/core/auth/access";
import { readRequest, reply } from "@/core/auth/route";
import { siteOrigin } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient } from "@/core/auth/supabase";
import { keyedDoor } from "@/core/idempotency/server";
import { driverOf, fieldErrorKey, trackingUrl } from "@/modules/field/model";
import { heldUpBy } from "@/modules/jobs/trip";
import { FIELD_ACTIONS, fieldPayload, type FieldActionName } from "@/modules/field/server/validate";

// Every change from the field screens and the dispatch panel (Phase 1 section 8). One server-only
// database call acts as the caller's live session, records the verified visitor address and runs
// the action; the database checks the permission, the team, the stage rules and the company's
// completion rule itself (PR 5 pattern, review rule V1).
export async function POST(request: Request, ctx: { params: Promise<{ action: string }> }) {
  const { action } = await ctx.params;
  if (!(FIELD_ACTIONS as readonly string[]).includes(action))
    return reply({ error: "not_found" }, 404);
  const r = await readRequest(request);
  if (!r.ok) return r.response;

  const access = await getAccess();
  if (!access || access.kind !== "staff") return reply({ error: "not_signed_in" }, 401);
  const payload = fieldPayload(action as FieldActionName, r.body);
  if (!payload) return reply({ error: "value_invalid" }, 400);
  const sessionId = await currentSessionId();
  if (!sessionId) return reply({ error: "not_signed_in" }, 401);

  // Every change carries the screen's one-time key (standard 1.3); a location reading is its own
  // point in time and goes straight to the door (DL-2406).
  const { data, error } =
    action === "location"
      ? await serverKeyClient().rpc("field_action", {
          p_session_id: sessionId,
          p_ip: r.visitor.ip,
          p_action: action,
          p_payload: payload,
        })
      : await keyedDoor(
          "field_action",
          sessionId,
          r.visitor.ip,
          action,
          payload,
          (r.body as { requestKey?: unknown } | null)?.requestKey,
        );
  if (error) {
    const key = fieldErrorKey(error.hint);
    if (key === "failed") return reply({ error: "failed" }, 503);
    // Another order of the trip may not go yet (DL-5910): the screen names it.
    const other = heldUpBy(error);
    const driver = key === "driver_exists" ? driverOf(error) : null;
    return reply(
      { error: key, ...(other ? { heldUpBy: other } : {}), ...(driver ? { driver } : {}) },
      error.code === "42501" ? 403 : error.code === "P0002" ? 404 : 400,
    );
  }
  const result = (data ?? {}) as Record<string, unknown>;
  if (action === "tracking_link") {
    // The code is shown once, here, and never stored by HomeDesk.
    return reply({
      url: trackingUrl(siteOrigin(request), String(result.token)),
      whatsappNumber: result.whatsapp_number ?? null,
      message: result.message ?? null,
    });
  }
  return reply({ ok: true, ...result });
}
