import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { Card, PageHeader } from "@/core/ui";
import { requireSetting } from "@/modules/settings/server/frame";
import { userClient } from "@/core/auth/supabase";
import { ChannelSwitches } from "@/modules/messaging/components/ChannelSwitches";
import { saveNotificationChannels } from "@/modules/messaging/server/actions";

export const metadata: Metadata = {
  title: `${t("messaging.channels.title")} · ${t("shell.product.name")}`,
};

/** Notification channels (standard 11). Settings managers see them; the Owner changes them. */
export default async function NotificationChannelsPage() {
  const me = await requireSetting("access.manage_settings", "/settings/notifications");
  const { data } = await (
    await userClient()
  )
    .from("tenant_settings")
    .select("is_push_notifications_on")
    .eq("tenant_id", me.tenantId)
    .maybeSingle();
  const pushOn =
    (data as { is_push_notifications_on?: boolean } | null)?.is_push_notifications_on ?? true;
  return (
    <div className="app-stack">
      <PageHeader title={t("messaging.channels.title")} breadcrumbs={[t("settings.nav.group")]} />
      <Card subtitle={me.isOwner ? undefined : t("messaging.channels.ownerOnly")}>
        <p>{t("messaging.channels.intro")}</p>
        <ChannelSwitches
          initialPush={pushOn}
          disabled={!me.isOwner}
          save={saveNotificationChannels}
        />
        <p>{t("messaging.channels.expiry")}</p>
      </Card>
    </div>
  );
}
