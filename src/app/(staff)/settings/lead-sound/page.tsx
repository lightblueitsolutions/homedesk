import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { loadLeadSoundSettings } from "@/modules/messaging/server/data";
import { LeadSoundScreen } from "@/modules/messaging/components/LeadSoundScreen";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("messaging.sound.title")} · ${t("shell.product.name")}`,
};

/** Each workspace's pending lead sound, volume and repeat, and this device's sound switch (DL-170). */
export default async function LeadSoundPage() {
  await requireStaff("access.manage_settings");
  const workspaces = await loadLeadSoundSettings(await userClient());
  return <LeadSoundScreen workspaces={workspaces} canEdit />;
}
