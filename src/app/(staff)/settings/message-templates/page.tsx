import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { NotificationRules } from "@/modules/messaging/components/NotificationRules";
import { TemplateMasterTabs } from "@/modules/messaging/components/TemplateMasterTabs";
import { loadNotificationSettings } from "@/modules/messaging/server/notification-settings";
import { saveEventChannel, saveNotificationText } from "@/modules/messaging/server/actions";
import { notificationScreenLinks } from "@/modules/messaging/server/screen-links";

/** Template Master (standard 6.1 §8.8, §11.5): customer messages and staff alert texts, one screen. */
export default async function Page({
  searchParams,
}: {
  searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  const me = await requireStaff("access.manage_settings");
  const type = (await searchParams).type === "alerts" ? "alerts" : "customers";
  const view = await loadNotificationSettings(await userClient(), me.tenantId);
  return (
    <TemplateMasterTabs
      initial={type}
      alerts={
        <NotificationRules
          mode="texts"
          view={view}
          mayManage
          isOwner={me.isOwner}
          screens={notificationScreenLinks()}
          saveSwitch={saveEventChannel}
          saveText={saveNotificationText}
        />
      }
    />
  );
}
