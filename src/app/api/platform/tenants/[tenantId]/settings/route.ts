import { getAccess, isSuperAdmin } from "@/core/auth/access";
import { isUuid, reply, readRequest, str } from "@/core/auth/route";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient } from "@/core/auth/supabase";

const METHODS = new Set(["password", "password_email_otp", "email_otp"]);

function validTimeZone(tz: string): boolean {
  try {
    new Intl.DateTimeFormat("en", { timeZone: tz });
    return true;
  } catch {
    return false;
  }
}

/**
 * Super admin: saves a tenant's super-admin settings. Checked here, then in the database, which
 * saves both tables together or not at all, as the caller's live session and with the visitor's
 * verified address (review of PR 5, S2 and N7), and applies its own value checks.
 */
export async function POST(request: Request, ctx: { params: Promise<{ tenantId: string }> }) {
  const { tenantId } = await ctx.params;
  const r = await readRequest(request);
  if (!r.ok) return r.response;
  if (!isUuid(tenantId)) return reply({ error: "not_found" }, 404);
  const access = await getAccess();
  if (!access) return reply({ error: "signed_out" }, 401);
  // Super admin only: Support is view only (Phase 4 section 3.1), and the database checks again.
  if (!isSuperAdmin(access)) return reply({ error: "forbidden" }, 403);

  const b = r.body;
  const displayName = str(b.display_name, 160)?.trim();
  const legalName = str(b.legal_name, 160)?.trim();
  const currency = str(b.currency_code, 3);
  const timeZone = str(b.time_zone, 64);
  const phoneCode = str(b.phone_country_code, 5);
  const method = str(b.sign_in_method, 30);
  const idle = b.idle_sign_out_minutes;
  const ownPassword = b.is_own_password_change_allowed;
  if (
    !displayName ||
    displayName.length < 2 ||
    !legalName ||
    legalName.length < 2 ||
    !currency ||
    !/^[A-Z]{3}$/.test(currency) ||
    !timeZone ||
    !validTimeZone(timeZone) ||
    !phoneCode ||
    !/^\+[0-9]{1,4}$/.test(phoneCode) ||
    !method ||
    !METHODS.has(method) ||
    typeof idle !== "number" ||
    !Number.isInteger(idle) ||
    idle < 5 ||
    idle > 43200 ||
    typeof ownPassword !== "boolean"
  ) {
    return reply({ error: "invalid" }, 400);
  }

  const sessionId = await currentSessionId();
  if (!sessionId) return reply({ error: "signed_out" }, 401);
  const { data, error } = await serverKeyClient().rpc("platform_save_tenant_settings", {
    p_session_id: sessionId,
    p_ip: r.visitor.ip,
    p_tenant_id: tenantId,
    p_values: {
      display_name: displayName,
      legal_name: legalName,
      currency_code: currency,
      time_zone: timeZone,
      phone_country_code: phoneCode,
      sign_in_method: method,
      idle_sign_out_minutes: idle,
      is_own_password_change_allowed: ownPassword,
    },
  });
  if (error) return reply({ error: error.code === "42501" ? "forbidden" : "invalid" }, 400);
  if (data === "not_found") return reply({ error: "not_found" }, 404);
  return reply({ ok: true });
}
