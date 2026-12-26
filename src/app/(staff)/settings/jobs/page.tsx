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
import { DayCloseAlertPanel } from "@/modules/jobs/components/DayCloseAlertPanel";
import { loadDayCloseAlertAt } from "@/modules/money/server/data";
import { saveDayCloseAlert } from "../../money/actions";
import "@/modules/jobs/components/jobs.css";
import "@/modules/money/components/money.css";

export const metadata: Metadata = {
  title: `${t("jobs.settings.title")} · ${t("shell.product.name")}`,
};

/** Company job rules. Everyone with "Manage settings" sees them; only the Owner changes them. */
export default async function JobSettingsPage() {
  const me = await requireSetting("access.manage_settings", "/settings/jobs");
  const [s, categories, alertAt] = await Promise.all([
    loadSettings(await userClient(), me.tenantId),
    listCancelCategories(),
    loadDayCloseAlertAt(await userClient(), me.tenantId),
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
      <DayCloseAlertPanel at={alertAt} canEdit={me.isOwner} save={saveDayCloseAlert} />
      <CancelReasonsPanel categories={categories} canEdit={me.isOwner} save={saveCancelCategory} />
    </div>
  );
}
