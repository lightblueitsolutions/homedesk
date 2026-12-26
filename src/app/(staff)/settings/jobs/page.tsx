import type { Metadata } from "next";
import { requireSetting } from "@/modules/settings/server/frame";
import { t } from "@/core/i18n";

import { userClient } from "@/core/auth/supabase";
import { loadSettings } from "@/modules/jobs/server/data";
import { JobSettingsScreen } from "@/modules/jobs/components/JobSettingsScreen";
import { CancelReasonsPanel } from "@/modules/jobs/components/CancelReasonsPanel";
import { AutoClosePanel } from "@/modules/jobs/components/AutoClosePanel";
import {
  listCancelCategories,
  saveAutoClose,
  saveCancelCategory,
  saveJobSettings,
} from "../../jobs/actions";
import "@/modules/jobs/components/jobs.css";

export const metadata: Metadata = {
  title: `${t("jobs.settings.title")} · ${t("shell.product.name")}`,
};

/** Company job rules. Everyone with "Manage settings" sees them; only the Owner changes them. */
export default async function JobSettingsPage() {
  const me = await requireSetting("access.manage_settings", "/settings/jobs");
  const [s, categories] = await Promise.all([
    loadSettings(await userClient(), me.tenantId),
    listCancelCategories(),
  ]);
  return (
    <div className="app-stack">
      <JobSettingsScreen
        autoCancelAt={s.autoCancelAt}
        isCompletionAssignedOnly={s.isCompletionAssignedOnly}
        canEdit={me.isOwner}
        save={saveJobSettings}
      />
      <AutoClosePanel
        isOn={s.isAutoCloseOn}
        at={s.autoCloseAt}
        canEdit={me.isOwner}
        save={saveAutoClose}
      />
      <CancelReasonsPanel categories={categories} canEdit={me.isOwner} save={saveCancelCategory} />
    </div>
  );
}
