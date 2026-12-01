import { getAccess, isSuperAdmin } from "@/core/auth/access";
import { isUuid, reply, readRequest } from "@/core/auth/route";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient } from "@/core/auth/supabase";
import { SUBSCRIPTION_ACTIONS, PLATFORM_WIDE_ACTIONS } from "@/modules/platform/model";

/**
 * Super admin: a company's plan, overrides, branches, add-on, state, paid until, payments, SMS
 * price, removal; and the platform's plan prices and default SMS price (Phase 4 sections 3.2 and
 * 6 to 9). Checked here (Super admin only; Support is view only), then the database acts as the
 * caller's live session with the verified visitor address, checks the Super admin again and every
 * rule, and logs the change.
 */
export async function POST(request: Request, ctx: { params: Promise<{ action: string }> }) {
  const { action } = await ctx.params;
  if (!(SUBSCRIPTION_ACTIONS as readonly string[]).includes(action))
    return reply({ error: "not_found" }, 404);
  const r = await readRequest(request);
  if (!r.ok) return r.response;
  const access = await getAccess();
  if (!access) return reply({ error: "not_signed_in" }, 401);
  if (!isSuperAdmin(access)) return reply({ error: "not_allowed" }, 403);
  const sessionId = await currentSessionId();
  if (!sessionId) return reply({ error: "not_signed_in" }, 401);

  const wide = (PLATFORM_WIDE_ACTIONS as readonly string[]).includes(action);
  const tenantId = isUuid(r.body.tenant_id) ? r.body.tenant_id : null;
  if (!wide && !tenantId) return reply({ error: "invalid" }, 400);
  const values = r.body.values;
  if (!values || typeof values !== "object" || Array.isArray(values))
    return reply({ error: "invalid" }, 400);

  const { data, error } = await serverKeyClient().rpc("platform_tenant_action", {
    p_session_id: sessionId,
    p_ip: r.visitor.ip,
    p_action: action,
    p_tenant: wide ? null : tenantId,
    p_values: values,
  });
  if (error) return reply({ error: error.code === "42501" ? "not_allowed" : "unavailable" }, 400);
  const out = (data ?? {}) as { outcome?: string };
  if (out.outcome !== "ok") return reply({ error: out.outcome ?? "invalid", ...out }, 400);
  return reply({ ok: true, ...out });
}
