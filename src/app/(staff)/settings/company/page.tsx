import type { Metadata } from "next";
import { requireSetting } from "@/modules/settings/server/frame";
import { notFound } from "next/navigation";
import { PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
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
import { LogoPanel } from "@/modules/access/logos/LogoPanel";
import { removeLogo, uploadLogo } from "@/modules/access/logos/actions";
import { logoSrc } from "@/modules/access/logos/model";
import { userClient } from "@/core/auth/supabase";
import { MobileSignInToggle } from "@/modules/access/ui/SignInExtras";
import { setMobileSignIn } from "@/modules/access/server/two-factor-actions";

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
  const me = await requireSetting("access.manage_settings", "/settings/company");
  const [s, region, codeFormat, branches] = await Promise.all([
    loadCompanySettings(me.tenantId),
    getRegionCatalogue(),
    me.isOwner ? loadBranchCodeFormat(me.tenantId) : Promise.resolve(null),
    me.isOwner ? loadBranches() : Promise.resolve([]),
  ]);
  if (!s) notFound();
  return (
    <div className="app-stack">
      <PageHeader title={t("access.admin.company.title")} breadcrumbs={[t("settings.nav.group")]} />
      <CompanySettingsForm
        initial={s}
        canEdit={me.isOwner}
        save={saveCompanySettings}
        countries={region.countries}
        states={region.states}
      />
      {/* Standard 6.1 §2.3: the company's square logo. */}
      <LogoPanel
        target="company"
        src={logoSrc(s.logoPath)}
        canEdit={me.isOwner}
        upload={uploadLogo}
        remove={removeLogo}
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
      {/* Standard 6.1 §5.3: sign-in with a mobile number is the Super Admin's choice (DL-3131).
          Moves to the Sign-in rules screen with the new Settings structure. */}
      {me.isOwner ? <MobileSignInPanel /> : null}
    </div>
  );
}

async function MobileSignInPanel() {
  const { data } = await (await userClient()).rpc("sign_in_rules");
  const rules = data as { is_mobile_sign_in_on?: boolean } | null;
  if (!rules) return null;
  return (
    <section className="adm-panel">
      <h2 className="adm-panel__title">{t("access.signInRules.mobileTitle")}</h2>
      <MobileSignInToggle initial={Boolean(rules.is_mobile_sign_in_on)} save={setMobileSignIn} />
    </section>
  );
}
