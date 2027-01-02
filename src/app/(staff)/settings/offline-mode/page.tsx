import type { Metadata } from "next";
import { requireSetting } from "@/modules/settings/server/frame";
import Link from "next/link";
import { t } from "@/core/i18n";
import { Card, PageHeader } from "@/core/ui";

import { userClient } from "@/core/auth/supabase";
import { OfflineSwitch } from "@/modules/offline/components/OfflineSwitch";
import { saveOfflineSwitch } from "./actions";

export const metadata: Metadata = {
  title: `${t("offline.settings.title")} · ${t("shell.product.name")}`,
};

/** The company's offline mode switch (Phase 3 section 15). Settings managers see it; the Owner changes it. */
export default async function OfflineModeSettingsPage() {
  const me = await requireSetting("access.manage_settings", "/settings/offline-mode");
  const { data, error } = await (
    await userClient()
  )
    .from("tenant_settings")
    .select("is_offline_mode_on")
    .eq("tenant_id", me.tenantId)
    .maybeSingle();
  // Never the standard value in place of the company's own.
  if (error) throw error;
  const on = (data as { is_offline_mode_on?: boolean } | null)?.is_offline_mode_on ?? false;
  return (
    <div className="app-stack">
      <PageHeader title={t("offline.settings.title")} breadcrumbs={[t("settings.nav.group")]} />
      <Card subtitle={me.isOwner ? undefined : t("offline.settings.ownerOnly")}>
        <OfflineSwitch initial={on} disabled={!me.isOwner} save={saveOfflineSwitch} />
        <p>{t("offline.settings.rules")}</p>
        <p>{t("offline.settings.offWarning")}</p>
        <p>
          <Link href="/offline-changes">{t("offline.settings.conflictsLink")}</Link>
        </p>
      </Card>
    </div>
  );
}
