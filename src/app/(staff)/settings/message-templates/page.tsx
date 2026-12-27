import { MayChange } from "@/core/ui/may-change";
import { maySetting } from "@/core/permissions/settings-access";
import { requireScreen } from "@/modules/settings/server/frame";
import { can } from "@/core/auth/access";
import { moduleOn } from "@/core/auth/company-plan";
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
  const me = await requireScreen("templates", "/settings/message-templates");
  const type = (await searchParams).type === "alerts" ? "alerts" : "customers";
  const [view, recurring] = await Promise.all([
    loadNotificationSettings(await userClient(), me.tenantId),
    moduleOn("recurring_orders"),
  ]);
  return (
    <MayChange ok={maySetting(me, "templates", "manage")}>
      <TemplateMasterTabs
        initial={type}
        recurring={recurring}
        alerts={
          <NotificationRules
            mode="texts"
            view={view}
            mayManage={me.isOwner || can(me, "access.manage_settings")}
            isOwner={me.isOwner}
            screens={notificationScreenLinks()}
            saveSwitch={saveEventChannel}
            saveText={saveNotificationText}
          />
        }
      />
    </MayChange>
  );
}
