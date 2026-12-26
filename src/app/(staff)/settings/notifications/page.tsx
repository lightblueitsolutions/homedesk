import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { PageHeader } from "@/core/ui";
import { requireSetting } from "@/modules/settings/server/frame";
import { userClient } from "@/core/auth/supabase";
import { NotificationRules } from "@/modules/messaging/components/NotificationRules";
import { loadNotificationSettings } from "@/modules/messaging/server/notification-settings";
import {
  saveEmailChannel,
  saveEventChannel,
  saveNotificationChannels,
  saveNotificationText,
} from "@/modules/messaging/server/actions";
import { notificationScreenLinks } from "@/modules/messaging/server/screen-links";
import { BriefingSettings } from "@/modules/briefing/components/BriefingSettings";
import { saveBriefing } from "@/modules/briefing/server/actions";
import { loadBriefingSettings } from "@/modules/briefing/server/data";

export const metadata: Metadata = {
  title: `${t("settings.screens6.names.messaging-channels")} · ${t("shell.product.name")}`,
};

/**
 * Settings > Rule Settings > General > Notifications (standard 6.1 §11.5): By event (default) and
 * By channel over the same data. Settings managers see it; the Owner or the manage-settings right
 * changes event switches and texts; only the Owner switches a whole channel.
 */
export default async function NotificationsPage() {
  const me = await requireSetting("access.manage_settings", "/settings/notifications");
  const db = await userClient();
  const [view, briefing] = await Promise.all([
    loadNotificationSettings(db, me.tenantId),
    loadBriefingSettings(db, me.tenantId),
  ]);
  return (
    <div className="app-stack">
      <PageHeader
        title={t("settings.screens6.names.messaging-channels")}
        breadcrumbs={[t("settings.nav.group")]}
      />
      <p className="nr-muted">
        {t("messaging.rules.intro")} {t("messaging.channels.expiry")}
      </p>
      <NotificationRules
        view={view}
        mayManage
        isOwner={me.isOwner}
        screens={notificationScreenLinks()}
        saveSwitch={saveEventChannel}
        saveText={saveNotificationText}
        savePush={saveNotificationChannels}
        saveEmail={saveEmailChannel}
      />
      <BriefingSettings
        isOn={briefing.isOn}
        at={briefing.at}
        canEdit={me.isOwner}
        save={saveBriefing}
      />
    </div>
  );
}
