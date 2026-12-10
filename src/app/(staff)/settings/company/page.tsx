import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { isEmailConfigured } from "@/core/auth/email";
import { loadCompanySettings } from "@/modules/access/server/admin-data";
import { saveCompanySettings } from "@/modules/access/server/admin-actions";
import { CompanySettingsForm } from "@/modules/access/ui/admin/CompanySettingsForm";
import { getRegionCatalogue } from "@/core/regional/server";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("access.admin.company.title")} · ${t("shell.product.name")}`,
};

/** Company settings. Everyone with "Manage settings" sees them; only the Owner changes them. */
export default async function CompanySettingsPage() {
  const me = await requireStaff("access.manage_settings");
  const [s, region] = await Promise.all([loadCompanySettings(me.tenantId), getRegionCatalogue()]);
  if (!s) notFound();
  return (
    <div className="app-stack">
      <PageHeader title={t("access.admin.company.title")} breadcrumbs={[t("settings.nav.group")]} />
      <CompanySettingsForm
        initial={s}
        canEdit={me.isOwner}
        emailReady={isEmailConfigured()}
        save={saveCompanySettings}
        countries={region.countries}
        states={region.states}
      />
    </div>
  );
}
