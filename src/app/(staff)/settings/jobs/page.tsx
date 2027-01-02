import type { Metadata } from "next";
import { requireSetting } from "@/modules/settings/server/frame";
import { t } from "@/core/i18n";

import { userClient } from "@/core/auth/supabase";
import { loadSettingsToChange } from "@/modules/jobs/server/data";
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
import { BillPhotoCheckPanel } from "@/modules/jobs/components/BillPhotoCheckPanel";
import { loadOrderMoneyRules } from "@/modules/money/server/data";
import { saveDayCloseAlert } from "../../money/actions";
import { saveBillPhotoCheck } from "../../money/bill-photos";
import { moduleOn } from "@/core/auth/company-plan";
import { MaxMonthsPanel } from "@/modules/recurring/ui/MaxMonthsPanel";
import { loadMaxMonths } from "@/modules/recurring/server/data";
import { saveMaxMonths } from "@/modules/recurring/server/actions";
import "@/modules/jobs/components/jobs.css";
import "@/modules/money/components/money.css";

export const metadata: Metadata = {
  title: `${t("jobs.settings.title")} · ${t("shell.product.name")}`,
};

/** Company job rules. Everyone with "Manage settings" sees them; only the Owner changes them. */
export default async function JobSettingsPage() {
  const me = await requireSetting("access.manage_settings", "/settings/jobs");
  const [s, categories, money, recurring, maxMonths] = await Promise.all([
    loadSettingsToChange(await userClient(), me.tenantId),
    listCancelCategories(),
    loadOrderMoneyRules(await userClient(), me.tenantId),
    moduleOn("recurring_orders"),
    loadMaxMonths(await userClient(), me.tenantId),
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
      <DayCloseAlertPanel at={money.closeAlertAt} canEdit={me.isOwner} save={saveDayCloseAlert} />
      <BillPhotoCheckPanel
        isOn={money.isPhotoCheckOn}
        canEdit={me.isOwner}
        save={saveBillPhotoCheck}
      />
      {recurring ? (
        <MaxMonthsPanel months={maxMonths} canEdit={me.isOwner} save={saveMaxMonths} />
      ) : null}
      <CancelReasonsPanel categories={categories} canEdit={me.isOwner} save={saveCancelCategory} />
    </div>
  );
}
