import { getAccess } from "@/core/auth/access";
import { reply } from "@/core/auth/route";
import { userClient } from "@/core/auth/supabase";
import { getFormats } from "@/core/regional/server";
import { t, withWords } from "@/core/i18n";
import { bellText } from "@/modules/messaging/bell-text";
import { pushEventsFor, safeLinkPath } from "@/modules/messaging/model";
import { companyText, loadCompanyAlerts } from "@/modules/messaging/server/company-texts";

// Asked by HomeDesk's page script on the device when a push wakes it (pushes carry no content,
// DL-133): the person's newest unread notification as words, read as the person. Signed out, it
// answers 401 and the device shows a plain "new notification" line.
export async function GET() {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return reply({ error: "signed_out" }, 401);
  const db = await userClient();
  const company = await loadCompanyAlerts(db, me.tenantId);
  const { data: mine } = await db
    .from("staff_profiles")
    .select("new_order_alert_since")
    .eq("id", me.staffId)
    .maybeSingle();
  const newOrdersSince =
    (mine as { new_order_alert_since: string | null } | null)?.new_order_alert_since ?? null;
  const { data, error } = await db
    .from("notifications")
    .select("id, event_key, params, link_path")
    .is("read_at", null)
    // The events whose push is on for this company (standard 6.1 §11.3, DL-3522), so a push never
    // shows a bell-only notice (review N6).
    .in("event_key", pushEventsFor(company.pushEvents, newOrdersSince))
    .order("created_at", { ascending: false })
    .limit(1)
    .maybeSingle();
  if (error) return reply({ error: "unavailable" }, 503);
  // A route handler keeps no request store: the company's words are given for these lines.
  const words = me.words;
  if (!data)
    return reply(
      withWords(words, () => ({
        title: t("messaging.bell.pushTitle"),
        body: t("messaging.events.fallback"),
        link: "/",
      })),
    );
  const item = data as { event_key: string; params: Record<string, unknown> };
  const formats = await getFormats(me.tenantId);
  const { key, vars } = bellText(item, formats);
  const own = companyText(company.texts, item, formats, words);
  return reply(
    withWords(words, () => ({
      id: data.id,
      title: t("messaging.bell.pushTitle"),
      body: own ?? t(key, vars),
      link: safeLinkPath(data.link_path as string | null) ?? "/",
    })),
  );
}
