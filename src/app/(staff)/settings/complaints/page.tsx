import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { ComplaintSettingsScreen } from "@/modules/complaints/ui/ComplaintSettingsScreen";
import { loadCategories, loadEscalationSettings } from "@/modules/complaints/server/data";
import { saveComplaintCategory, saveEscalationSettings } from "@/modules/complaints/server/actions";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("complaints.settings.title")} · ${t("shell.product.name")}`,
};

/** Complaint settings: escalation hours, the redo visit switches and the category list (DL-946 to DL-955). */
export default async function ComplaintSettingsPage() {
  const me = await requireStaff("access.manage_settings");
  const db = await userClient();
  const [settings, categories] = await Promise.all([
    loadEscalationSettings(db),
    loadCategories(db),
  ]);
  return (
    <ComplaintSettingsScreen
      settings={settings}
      categories={categories}
      isOwner={me.isOwner}
      actions={{ saveSettings: saveEscalationSettings, saveCategory: saveComplaintCategory }}
    />
  );
}
