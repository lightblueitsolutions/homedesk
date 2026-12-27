import { getAccess } from "@/core/auth/access";
import { isUuid, reply, readRequest, str } from "@/core/auth/route";
import { currentSessionId, emailCode } from "@/core/auth/sign-in";
import { codeRequests } from "@/core/auth/throttle";
import { keyedDoor } from "@/core/idempotency/server";

/**
 * The Owner handover (standard 5.6, DL-2884): an Owner makes another person an Owner, or hands
 * over and steps down. Both people confirm with a 6-digit code sent to their own email. Every step
 * is one server-only database call as the caller's live session, with the visitor's address; the
 * database checks who may do what. A code is emailed from here and never sent to the browser.
 */
const ACTIONS = new Set([
  "start",
  "resend_from",
  "confirm_from",
  "send_to",
  "confirm_to",
  "cancel",
]);
const SENDS_CODE = new Set(["start", "resend_from", "send_to"]);
const ERRORS = new Set([
  "no_email",
  "target_invalid",
  "role_invalid",
  "handover_open",
  "handover_gone",
  "not_allowed",
  "value_invalid",
  "request_key_used",
]);

export async function POST(request: Request) {
  const r = await readRequest(request, { signInAttempt: true });
  if (!r.ok) return r.response;
  const action = str(r.body.action, 20);
  if (!action || !ACTIONS.has(action)) return reply({ error: "not_found" }, 404);
  const access = await getAccess();
  if (!access || access.kind !== "staff") return reply({ error: "signed_out" }, 401);
  const sessionId = await currentSessionId();
  if (!sessionId) return reply({ error: "signed_out" }, 401);
  if (SENDS_CODE.has(action) && !codeRequests.allow(r.visitor.ip))
    return reply({ error: "too_many_codes" }, 429);

  const handoverId = r.body.handoverId;
  const toStaffId = r.body.toStaffId;
  const roleId = r.body.fromNewRoleId;
  const code = str(r.body.code, 10);
  const args: Record<string, unknown> = {};
  if (action === "start") {
    if (!isUuid(toStaffId)) return reply({ error: "target_invalid" }, 400);
    const kind = r.body.kind === "transfer" ? "transfer" : r.body.kind === "grant" ? "grant" : null;
    if (!kind) return reply({ error: "value_invalid" }, 400);
    args.to_staff_id = toStaffId;
    args.kind = kind;
    if (kind === "transfer") {
      if (!isUuid(roleId)) return reply({ error: "role_invalid" }, 400);
      args.from_new_role_id = roleId;
    }
  } else {
    if (!isUuid(handoverId)) return reply({ error: "handover_gone" }, 400);
    args.handover_id = handoverId;
    if (action === "confirm_from" || action === "confirm_to") {
      if (!code || !/^\d{6}$/.test(code)) return reply({ error: "wrong" }, 400);
      args.code = code;
    }
  }

  const { data, error } = await keyedDoor(
    "owner_handover_action",
    sessionId,
    r.visitor.ip,
    action,
    args,
    (r.body as { requestKey?: unknown }).requestKey,
  );
  if (error) {
    const hint = error.hint ?? "";
    if (ERRORS.has(hint)) return reply({ error: hint }, error.code === "42501" ? 403 : 400);
    if (error.code === "42501") return reply({ error: "not_allowed" }, 403);
    return reply({ error: "unavailable" }, 503);
  }
  const d = (data ?? {}) as {
    outcome?: string;
    code?: string;
    email?: string;
    handover_id?: string;
  };
  const outcome = typeof d.outcome === "string" ? d.outcome : "unavailable";
  if (SENDS_CODE.has(action)) {
    if (outcome === "sent" && d.code && d.email) {
      const sent = await emailCode(d.email, d.code, { username: access.username });
      return reply({
        outcome: sent ? "sent" : "code_not_sent",
        handoverId: d.handover_id ?? null,
        email: d.email,
      });
    }
    // No code was made (too many, wait): the handover may still exist, so its id goes back.
    return reply({ outcome, handoverId: d.handover_id ?? null });
  }
  return reply({ outcome });
}
