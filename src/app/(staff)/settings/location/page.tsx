import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { Card, PageHeader } from "@/core/ui";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { loadHistorySwitches } from "@/modules/field/server/data";
import { HistorySwitch } from "@/modules/field/components/HistorySwitch";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("field.history.settingsTitle")} · ${t("shell.product.name")}`,
};

/** Company location-history switch. Everyone with "Manage settings" sees it; only the Owner changes it. */
export default async function LocationSettingsPage() {
  const me = await requireStaff("access.manage_settings");
  const s = await loadHistorySwitches(await userClient(), me.tenantId, me.staffId);
  return (
    <div className="app-stack">
      <PageHeader
        title={t("field.history.settingsTitle")}
        breadcrumbs={[t("settings.nav.group")]}
      />
      <Card subtitle={me.isOwner ? undefined : t("field.history.ownerOnly")}>
        <HistorySwitch
          kind="history_setting"
          initial={s.companyKeeps}
          disabled={!me.isOwner}
          label={t("field.history.keepLabel")}
          hint={t("field.history.keepHint")}
        />
      </Card>
    </div>
  );
}
