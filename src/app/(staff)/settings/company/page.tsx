import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { isEmailConfigured } from "@/core/auth/email";
import {
  loadBranchCodeFormat,
  loadBranches,
  loadCompanySettings,
} from "@/modules/access/server/admin-data";
import {
  changeBranchCodeFormat,
  saveBranchWords,
  saveCompanySettings,
} from "@/modules/access/server/admin-actions";
import { BranchWordsPanel } from "@/modules/access/ui/admin/BranchWordsPanel";
import { CompanySettingsForm } from "@/modules/access/ui/admin/CompanySettingsForm";
import { getRegionCatalogue } from "@/core/regional/server";
import { userClient } from "@/core/auth/supabase";
import { DisplaySettingsPanel } from "@/core/display/DisplaySettingsPanel";
import { setCompanyDisplay } from "@/core/display/actions";

export const metadata: Metadata = {
  title: `${t("access.admin.company.title")} · ${t("shell.product.name")}`,
};

/** Company settings. Everyone with "Manage settings" sees them; only the Owner changes them. */
export default async function CompanySettingsPage({
  searchParams,
}: {
  searchParams: Promise<{ saved?: string }>;
}) {
  const { saved } = await searchParams;
  const me = await requireStaff("access.manage_settings");
  const db = await userClient();
  const [s, region, codeFormat, branches, display] = await Promise.all([
    loadCompanySettings(me.tenantId),
    getRegionCatalogue(),
    me.isOwner ? loadBranchCodeFormat(me.tenantId) : Promise.resolve(null),
    me.isOwner ? loadBranches() : Promise.resolve([]),
    // Screen display switches (standard 9.4): read as the person, row security applies.
    me.isOwner
      ? db
          .from("tenant_settings")
          .select("clock_show_date, mask_phones")
          .eq("tenant_id", me.tenantId)
          .maybeSingle()
      : Promise.resolve(null),
  ]);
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
      {/* Standard 3.2, 3.3, 3.6: the Owner's words for a branch and its head, and the ID format. */}
      {me.isOwner && codeFormat ? (
        <BranchWordsPanel
          initial={me.words}
          codeFormat={codeFormat}
          branchCount={branches.length}
          saveWords={saveBranchWords}
          changeFormat={changeBranchCodeFormat}
          justSaved={saved === "words"}
        />
      ) : null}
      {me.isOwner && display?.data ? (
        <DisplaySettingsPanel
          initial={{
            clockShowDate: (display.data as { clock_show_date?: boolean }).clock_show_date === true,
            maskPhones: (display.data as { mask_phones?: boolean }).mask_phones === true,
          }}
          save={setCompanyDisplay}
        />
      ) : null}
    </div>
  );
}
