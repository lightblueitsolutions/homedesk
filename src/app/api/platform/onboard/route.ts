import { getAccess, isSuperAdmin } from "@/core/auth/access";
import { siteOrigin } from "@/core/auth/request";
import { reply, readRequest } from "@/core/auth/route";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient } from "@/core/auth/supabase";

/**
 * Super admin: onboard a company (Phase 4 section 4, hidden page). Checked here (Super admin only),
 * then the database acts as the caller's live session with the verified visitor address, checks
 * the Super admin again and every field, creates the company and its Owner and returns the Owner's
 * one-time set-up link (24 hours, works once). The link is shown once and never stored in clear.
 */
export async function POST(request: Request) {
  const r = await readRequest(request);
  if (!r.ok) return r.response;
  const access = await getAccess();
  if (!access) return reply({ error: "not_signed_in" }, 401);
  if (!isSuperAdmin(access)) return reply({ error: "not_allowed" }, 403);
  const sessionId = await currentSessionId();
  if (!sessionId) return reply({ error: "not_signed_in" }, 401);
  const values = r.body.values;
  if (!values || typeof values !== "object" || Array.isArray(values))
    return reply({ error: "invalid" }, 400);

  // A new company's country comes from its phone code (DL-2342): a code with no country on
  // HomeDesk's list is refused here with the form's own message, not as a database error.
  const phone = (values as Record<string, unknown>).phone_country_code;
  const { data: country } = await serverKeyClient()
    .from("region_countries")
    .select("code")
    .eq("phone_code", typeof phone === "string" ? phone.trim() : "")
    .limit(1)
    .maybeSingle();
  if (!country) return reply({ error: "region" }, 400);

  const { data, error } = await serverKeyClient().rpc("platform_onboard_tenant", {
    p_session_id: sessionId,
    p_ip: r.visitor.ip,
    p_values: values,
  });
  if (error) return reply({ error: error.code === "42501" ? "not_allowed" : "unavailable" }, 400);
  const out = (data ?? {}) as Record<string, unknown>;
  if (out.outcome !== "ok") {
    // The first location's address names the part that is wrong (standard 6.1 §2.5, DL-3342).
    const problem = typeof out.problem === "string" ? out.problem : undefined;
    return reply({ error: String(out.outcome ?? "invalid"), ...(problem ? { problem } : {}) }, 400);
  }
  return reply({
    ok: true,
    tenant_id: out.tenant_id,
    repeat: out.repeat === true,
    link: typeof out.token === "string" ? `${siteOrigin(request)}/link/${out.token}` : null,
    owner_name: out.owner_name ?? null,
    owner_mobile: out.owner_mobile ?? null,
    owner_email: out.owner_email ?? null,
    phone_country_code: out.phone_country_code ?? null,
    company: out.company ?? null,
  });
}
