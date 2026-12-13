import { getAccess } from "@/core/auth/access";
import { readRequest, reply, str } from "@/core/auth/route";
import { userClient } from "@/core/auth/supabase";
import { pushPublicKey } from "@/modules/messaging/server/push";

// Push on this device (My profile toggle, Phase 1 section 11.4).
// GET: the site's public push key, or null when push is not set up yet, and whether the company
// switched browser push off (standard 11: per-company channel switch).
export async function GET() {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return reply({ error: "signed_out" }, 401);
  const db = await userClient();
  const { data } = await db
    .from("tenant_settings")
    .select("is_push_notifications_on")
    .eq("tenant_id", me.tenantId)
    .maybeSingle();
  const companyOff =
    (data as { is_push_notifications_on?: boolean } | null)?.is_push_notifications_on === false;
  return reply({ publicKey: pushPublicKey(), companyOff });
}

// POST: switch this device on or off for the signed-in person. The database moves a browser to
// whoever switched it on last, so a shared browser never shows another person's alerts.
export async function POST(request: Request) {
  const r = await readRequest(request);
  if (!r.ok) return r.response;
  const me = await getAccess();
  if (!me || me.kind !== "staff") return reply({ error: "signed_out" }, 401);
  const endpoint = str(r.body.endpoint, 1000);
  const p256dh = str(r.body.p256dh, 200);
  const auth = str(r.body.auth, 100);
  const enabled = r.body.enabled;
  if (!endpoint || !p256dh || !auth || typeof enabled !== "boolean")
    return reply({ error: "bad_request" }, 400);
  if (enabled && !pushPublicKey()) return reply({ error: "not_set_up" }, 409);
  const db = await userClient();
  const { error } = await db.rpc("push_register", {
    p_endpoint: endpoint,
    p_p256dh: p256dh,
    p_auth: auth,
    p_label: r.visitor.device,
    p_enabled: enabled,
  });
  if (error)
    return reply({ error: error.hint === "value_invalid" ? "bad_request" : "unavailable" }, 400);
  return reply({ ok: true });
}
