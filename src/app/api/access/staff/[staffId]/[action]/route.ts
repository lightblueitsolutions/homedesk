import { can, getAccess, isSuperAdmin, type Access } from "@/core/auth/access";
import { isUuid, reply, readRequest, str } from "@/core/auth/route";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient } from "@/core/auth/supabase";
import { siteOrigin } from "@/core/auth/request";
import { keyedDoor } from "@/core/idempotency/server";

// Account actions on one staff member. Each is checked here first (permission of the signed-in
// person), then again inside the database (permission, branch, tenant, Owner/Branch Manager rule).
// The database call is one server-only step that acts as the caller's live session and logs the
// visitor's verified address (review of PR 5, S2).
const ACTIONS = {
  unblock: {
    rpc: "unblock",
    allowed: (a: Access) => isOwnerOrSuper(a) || can(a, "access.unblock_accounts"),
  },
  disable: {
    rpc: "disable",
    allowed: (a: Access) => isOwnerOrSuper(a) || can(a, "access.manage_staff"),
  },
  reenable: { rpc: "reenable", allowed: (a: Access) => isOwnerOrSuper(a) },
  "sign-out-everywhere": {
    rpc: "sign_out_everywhere",
    allowed: (a: Access) => isOwnerOrSuper(a),
  },
  link: {
    rpc: "link",
    allowed: (a: Access) => isOwnerOrSuper(a) || can(a, "access.issue_reset_links"),
  },
  // Standard step 9 (DL-2880, DL-2882): suspend for a while, and ask for a new password.
  suspend: {
    rpc: "suspend",
    allowed: (a: Access) => isOwnerOrSuper(a) || can(a, "access.manage_staff"),
  },
  unsuspend: {
    rpc: "unsuspend",
    allowed: (a: Access) => isOwnerOrSuper(a) || can(a, "access.manage_staff"),
  },
  "force-password": {
    rpc: "force_password",
    allowed: (a: Access) => isOwnerOrSuper(a) || can(a, "access.issue_reset_links"),
  },
  "cancel-force-password": {
    rpc: "cancel_force_password",
    allowed: (a: Access) => isOwnerOrSuper(a) || can(a, "access.issue_reset_links"),
  },
} as const;

/** Actions that must carry a written reason (logged with the change). */
const NEEDS_REASON = new Set(["disable", "reenable", "suspend", "unsuspend"]);

function isOwnerOrSuper(a: Access): boolean {
  // Platform side: the Super admin only (Support is view only); the database checks again.
  return isSuperAdmin(a) || (a.kind === "staff" && a.isOwner);
}

export async function POST(
  request: Request,
  ctx: { params: Promise<{ staffId: string; action: string }> },
) {
  const { staffId, action } = await ctx.params;
  const r = await readRequest(request);
  if (!r.ok) return r.response;
  const def = ACTIONS[action as keyof typeof ACTIONS];
  if (!def || !isUuid(staffId)) return reply({ error: "not_found" }, 404);

  const access = await getAccess();
  if (!access) return reply({ error: "signed_out" }, 401);
  if (!def.allowed(access)) return reply({ error: "forbidden" }, 403);

  let reason: string | null = null;
  if (NEEDS_REASON.has(action)) {
    reason = str(r.body.reason, 500)?.trim() ?? null;
    if (!reason || reason.length < 3) return reply({ error: "reason_needed" }, 400);
  }
  const sessionId = await currentSessionId();
  if (!sessionId) return reply({ error: "signed_out" }, 401);

  // A company's staff action carries the screen's one-time key (standard 1.3). The platform's
  // super admin acts on no company of their own and calls the door directly (DL-2405).
  const { data, error } =
    access.kind === "staff"
      ? await keyedDoor(
          "access_action",
          sessionId,
          r.visitor.ip,
          def.rpc,
          { staff_id: staffId, reason },
          (r.body as { requestKey?: unknown }).requestKey,
        )
      : await serverKeyClient().rpc("access_action", {
          p_session_id: sessionId,
          p_ip: r.visitor.ip,
          p_action: def.rpc,
          p_staff_id: staffId,
          p_reason: reason,
        });
  if (error) {
    if (error.hint === "last_owner") return reply({ error: "last_owner" }, 400);
    if (error.hint === "needs_username") return reply({ error: "needs_username" }, 400);
    if (error.hint === "mobile_not_usable") return reply({ error: "mobile_not_usable" }, 400);
    if (error.code === "42501") return reply({ error: "forbidden" }, 403);
    if (error.code === "22023") return reply({ error: "not_possible" }, 400);
    return reply({ error: "unavailable" }, 503);
  }
  if (action === "link") {
    const d = data as {
      token: string;
      purpose: string;
      expires_at: string;
      full_name: string;
      mobile: string;
    };
    const origin = siteOrigin(request);
    return reply({
      url: `${origin}/link/${d.token}`,
      purpose: d.purpose,
      expiresAt: d.expires_at,
      mobile: d.mobile,
    });
  }
  return reply({ ok: true });
}
