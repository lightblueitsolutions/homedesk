import { getAccess } from "@/core/auth/access";
import { isUuid, reply, readRequest, str } from "@/core/auth/route";
import { userClient } from "@/core/auth/supabase";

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
 * Super admin: saves a tenant's super-admin settings. Checked here, then by the database's row
 * rules (only a super admin may change these columns) and its own value checks.
 */
export async function POST(request: Request, ctx: { params: Promise<{ tenantId: string }> }) {
  const { tenantId } = await ctx.params;
  const r = await readRequest(request);
  if (!r.ok) return r.response;
  if (!isUuid(tenantId)) return reply({ error: "not_found" }, 404);
  const access = await getAccess();
  if (!access) return reply({ error: "signed_out" }, 401);
  if (access.kind !== "platform") return reply({ error: "forbidden" }, 403);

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
    idle > 480 ||
    typeof ownPassword !== "boolean"
  ) {
    return reply({ error: "invalid" }, 400);
  }

  const supabase = await userClient();
  const tenant = await supabase
    .from("tenants")
    .update({ display_name: displayName, legal_name: legalName })
    .eq("id", tenantId)
    .select("id");
  if (tenant.error)
    return reply({ error: tenant.error.code === "42501" ? "forbidden" : "invalid" }, 400);
  if (!tenant.data?.length) return reply({ error: "not_found" }, 404);
  const settings = await supabase
    .from("tenant_settings")
    .update({
      currency_code: currency,
      time_zone: timeZone,
      phone_country_code: phoneCode,
      sign_in_method: method,
      idle_sign_out_minutes: idle,
      is_own_password_change_allowed: ownPassword,
    })
    .eq("tenant_id", tenantId)
    .select("tenant_id");
  if (settings.error)
    return reply({ error: settings.error.code === "42501" ? "forbidden" : "invalid" }, 400);
  if (!settings.data?.length) return reply({ error: "not_found" }, 404);
  return reply({ ok: true });
}
