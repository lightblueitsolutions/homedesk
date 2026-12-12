import type { Metadata } from "next";
import { requireSetting } from "@/modules/settings/server/frame";
import { t } from "@/core/i18n";

import { userClient } from "@/core/auth/supabase";
import { loadLeadSoundSettings } from "@/modules/messaging/server/data";
import { LeadSoundScreen } from "@/modules/messaging/components/LeadSoundScreen";

export const metadata: Metadata = {
  title: `${t("messaging.sound.title")} · ${t("shell.product.name")}`,
};

/** Each workspace's pending lead sound, volume and repeat, and this device's sound switch (DL-175). */
export default async function LeadSoundPage() {
  await requireSetting("access.manage_settings", "/settings/lead-sound");
  const workspaces = await loadLeadSoundSettings(await userClient());
  return <LeadSoundScreen workspaces={workspaces} canEdit />;
}
