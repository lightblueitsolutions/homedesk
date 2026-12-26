import { getAccess } from "@/core/auth/access";
import { reply } from "@/core/auth/route";
import { userClient } from "@/core/auth/supabase";
import { getFormats } from "@/core/regional/server";
import { t, withWords } from "@/core/i18n";
import { PUSH_EVENTS, bellText, safeLinkPath } from "@/modules/messaging/model";

// Asked by HomeDesk's page script on the device when a push wakes it (pushes carry no content,
// DL-133): the person's newest unread notification as words, read as the person. Signed out, it
// answers 401 and the device shows a plain "new notification" line.
export async function GET() {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return reply({ error: "signed_out" }, 401);
  const db = await userClient();
  const { data, error } = await db
    .from("notifications")
    .select("id, event_key, params, link_path")
    .is("read_at", null)
    .in("event_key", [...PUSH_EVENTS])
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
  const { key, vars } = bellText(
    data as { event_key: string; params: Record<string, unknown> },
    await getFormats(me.tenantId),
  );
  return reply(
    withWords(words, () => ({
      id: data.id,
      title: t("messaging.bell.pushTitle"),
      body: t(key, vars),
      link: safeLinkPath(data.link_path as string | null) ?? "/",
    })),
  );
}
