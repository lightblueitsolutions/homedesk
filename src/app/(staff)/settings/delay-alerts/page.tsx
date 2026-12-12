import type { Metadata } from "next";
import { requireSetting } from "@/modules/settings/server/frame";
import { t } from "@/core/i18n";

import { userClient } from "@/core/auth/supabase";
import { loadDelaySettings } from "@/modules/delay-alerts/server/data";
import { saveDelaySettings } from "@/modules/delay-alerts/server/actions";
import { DelayAlertsScreen } from "@/modules/delay-alerts/ui/DelayAlertsScreen";

export const metadata: Metadata = {
  title: `${t("delayAlerts.title")} · ${t("shell.product.name")}`,
};

/** Each workspace's delay alert limits and who is alerted (Phase 2 section 10, DL-510 to DL-519). */
export default async function DelayAlertsPage() {
  await requireSetting("access.manage_settings", "/settings/delay-alerts");
  const workspaces = await loadDelaySettings(await userClient());
  return <DelayAlertsScreen workspaces={workspaces} save={saveDelaySettings} />;
}
