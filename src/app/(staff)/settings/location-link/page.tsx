import type { Metadata } from "next";
import { requireSetting } from "@/modules/settings/server/frame";
import { t } from "@/core/i18n";
import { Card, PageHeader } from "@/core/ui";

import { userClient } from "@/core/auth/supabase";
import { isEmailConfigured } from "@/core/auth/email";
import { loadLocateSettings } from "@/modules/locate/server/data";
import { LocateSettingsForm } from "@/modules/locate/components/LocateSettingsForm";

export const metadata: Metadata = {
  title: `${t("locate.settings.title")} · ${t("shell.product.name")}`,
};

/** Customer location by link (DL-1206). Everyone with "Manage settings" sees it; the Owner changes it. */
export default async function LocationLinkSettingsPage() {
  const me = await requireSetting("access.manage_settings", "/settings/location-link");
  const s = (await loadLocateSettings(await userClient(), me.tenantId)) ?? {
    on: false,
    hours: 24,
    uses: 1,
  };
  return (
    <div className="app-stack">
      <PageHeader title={t("locate.settings.title")} breadcrumbs={[t("settings.nav.group")]} />
      <Card subtitle={me.isOwner ? t("locate.settings.intro") : t("locate.settings.ownerOnly")}>
        <LocateSettingsForm initial={s} canEdit={me.isOwner} />
      </Card>
      <Card title={t("locate.settings.waysTitle")}>
        <ul className="locate-list">
          <li>{t("locate.settings.wayWhatsApp")}</li>
          <li>
            {isEmailConfigured() ? t("locate.settings.wayEmail") : t("locate.settings.wayEmailOff")}
          </li>
          <li>{t("locate.settings.waySms")}</li>
        </ul>
      </Card>
    </div>
  );
}
