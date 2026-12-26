import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { leaveSetting } from "@/modules/settings/server/frame";
import { WinBackSettingsScreen } from "@/modules/leads/components/WinBackSettingsScreen";
import { loadWinBackSettings } from "@/modules/leads/server/data";
import "@/modules/leads/components/leads.css";
import { saveWinBack } from "../../leads/actions";

export const metadata: Metadata = {
  title: `${t("leads.winBack.settings.title")} · ${t("shell.product.name")}`,
};

/** After how many days without an order a customer is listed for a call: the Owner only. */
export default async function WinBackSettingsPage() {
  const me = await requireStaff();
  if (!me.isOwner) await leaveSetting(me, "/settings/win-back");
  const settings = await loadWinBackSettings(await userClient(), me.tenantId);
  if (!settings) notFound();
  return <WinBackSettingsScreen initial={settings} save={saveWinBack} />;
}
