import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { loadDelaySettings } from "@/modules/delay-alerts/server/data";
import { saveDelaySettings } from "@/modules/delay-alerts/server/actions";
import { DelayAlertsScreen } from "@/modules/delay-alerts/ui/DelayAlertsScreen";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("delayAlerts.title")} · ${t("shell.product.name")}`,
};

/** Each workspace's delay alert limits and who is alerted (Phase 2 section 10, DL-510 to DL-519). */
export default async function DelayAlertsPage() {
  await requireStaff("access.manage_settings");
  const workspaces = await loadDelaySettings(await userClient());
  return <DelayAlertsScreen workspaces={workspaces} save={saveDelaySettings} />;
}
