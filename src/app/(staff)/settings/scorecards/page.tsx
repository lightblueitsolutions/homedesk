import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { leaveSetting } from "@/modules/settings/server/frame";
import { ScorecardSettingsScreen } from "@/modules/scorecards/components/ScorecardSettingsScreen";
import { saveScorecards } from "@/modules/scorecards/server/actions";
import { loadScorecardSettings } from "@/modules/scorecards/server/data";

export const metadata: Metadata = {
  title: `${t("scorecards.settings.title")} · ${t("shell.product.name")}`,
};

/** How the driver score is made, and the leaderboard switch: the Owner only. */
export default async function ScorecardSettingsPage() {
  const me = await requireStaff();
  if (!me.isOwner) await leaveSetting(me, "/settings/scorecards");
  const settings = await loadScorecardSettings(await userClient(), me.tenantId);
  if (!settings) notFound();
  return <ScorecardSettingsScreen initial={settings} save={saveScorecards} />;
}
