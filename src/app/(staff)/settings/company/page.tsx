import type { Metadata } from "next";
import { requireSetting } from "@/modules/settings/server/frame";
import { notFound } from "next/navigation";
import { PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { loadCompanySettings, loadSuperAdmins } from "@/modules/access/server/admin-data";
import { saveCompanySettings } from "@/modules/access/server/admin-actions";
import { CompanySettingsForm } from "@/modules/access/ui/admin/CompanySettingsForm";
import { SuperAdminsPanel } from "@/modules/access/ui/admin/SuperAdminsPanel";
import { markSetupStep } from "@/modules/setup/server/actions";
import { loadSetup } from "@/modules/setup/server/data";
import { SetupSwitch } from "@/modules/setup/ui/SetupSwitch";
import { getRegionCatalogue } from "@/core/regional/server";
import { can } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { DisplaySettingsPanel } from "@/core/display/DisplaySettingsPanel";
import { setCompanyDisplay } from "@/core/display/actions";

export const metadata: Metadata = {
  title: `${t("access.admin.company.title")} · ${t("shell.product.name")}`,
};

/** Company settings. Everyone with "Manage settings" sees them; only the Owner changes them. */
export default async function CompanySettingsPage() {
  const me = await requireSetting("access.manage_settings", "/settings/company");
  const db = await userClient();
  const [s, region, admins, setup, display] = await Promise.all([
    loadCompanySettings(me.tenantId),
    getRegionCatalogue(),
    me.isOwner || (can(me, "access.manage_staff") && can(me, "access.all_branches"))
      ? loadSuperAdmins(me.tenantId)
      : Promise.resolve([]),
    me.isOwner ? loadSetup(db, me.tenantId) : Promise.resolve(null),
    // Screen display switches (standard 9.4): read as the person, row security applies.
    me.isOwner
      ? db
          .from("tenant_settings")
          .select("clock_show_date, mask_phones, is_setup_shown")
          .eq("tenant_id", me.tenantId)
          .maybeSingle()
      : Promise.resolve(null),
  ]);
  if (!s) notFound();
  // Never the standard switches in place of the company's own.
  if (display?.error) throw display.error;
  return (
    <div className="app-stack">
      <PageHeader title={t("access.admin.company.title")} breadcrumbs={[t("settings.nav.group")]} />
      <SuperAdminsPanel people={admins} />
      <CompanySettingsForm
        initial={s}
        canEdit={me.isOwner}
        save={saveCompanySettings}
        countries={region.countries}
        states={region.states}
      />
      {me.isOwner && display?.data ? (
        <DisplaySettingsPanel
          initial={{
            clockShowDate: (display.data as { clock_show_date?: boolean }).clock_show_date === true,
            maskPhones: (display.data as { mask_phones?: boolean }).mask_phones === true,
          }}
          save={setCompanyDisplay}
        />
      ) : null}
      {setup && display?.data ? (
        <SetupSwitch
          shown={
            !setup.finished ||
            (display.data as { is_setup_shown?: boolean }).is_setup_shown === true
          }
          mark={markSetupStep}
        />
      ) : null}
    </div>
  );
}
