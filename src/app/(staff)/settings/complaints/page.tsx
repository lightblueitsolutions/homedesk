import { MayChange } from "@/core/ui/may-change";
import { maySetting } from "@/core/permissions/settings-access";
import type { Metadata } from "next";
import { requireScreen } from "@/modules/settings/server/frame";
import { t } from "@/core/i18n";

import { userClient } from "@/core/auth/supabase";
import { ComplaintSettingsScreen } from "@/modules/complaints/ui/ComplaintSettingsScreen";
import { loadCategories, loadEscalationSettings } from "@/modules/complaints/server/data";
import { saveComplaintCategory, saveEscalationSettings } from "@/modules/complaints/server/actions";

export const metadata: Metadata = {
  title: `${t("complaints.settings.title")} · ${t("shell.product.name")}`,
};

/** Complaint settings: escalation hours, the redo visit switches and the category list (DL-946 to DL-955). */
export default async function ComplaintSettingsPage() {
  const me = await requireScreen("complaint_rules", "/settings/complaints");
  const db = await userClient();
  const [settings, categories] = await Promise.all([
    loadEscalationSettings(db),
    loadCategories(db),
  ]);
  return (
    <MayChange ok={maySetting(me, "complaint_rules", "manage")} still>
      <ComplaintSettingsScreen
        settings={settings}
        categories={categories}
        isOwner={me.isOwner}
        actions={{ saveSettings: saveEscalationSettings, saveCategory: saveComplaintCategory }}
      />
    </MayChange>
  );
}
