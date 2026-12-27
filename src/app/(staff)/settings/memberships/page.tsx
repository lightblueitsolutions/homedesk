import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { PageHeader } from "@/core/ui";
import { MayChange } from "@/core/ui/may-change";
import { maySetting } from "@/core/permissions/settings-access";
import { requireScreen } from "@/modules/settings/server/frame";
import { userClient } from "@/core/auth/supabase";
import { loadMoneySettings } from "@/modules/money/server/data";
import { loadPackages } from "@/modules/memberships/server/data";
import { savePackage } from "@/modules/memberships/server/actions";
import { PackagesScreen } from "@/modules/memberships/ui/PackagesScreen";
import "@/modules/memberships/ui/memberships.css";

export const metadata: Metadata = {
  title: `${t("memberships.packages.title")} · ${t("shell.product.name")}`,
};

/** Settings, Membership packages (Phase 3 section 6.1). The database checks the right again. */
export default async function MembershipPackagesPage() {
  const me = await requireScreen("memberships", "/settings/memberships");
  const db = await userClient();
  const data = maySetting(me, "memberships", "view") ? await loadPackages(db) : null;
  if (!data)
    return (
      <>
        <PageHeader title={t("memberships.packages.title")} />
        <p>{t("memberships.packages.managersOnly")}</p>
      </>
    );
  const money = await loadMoneySettings(db, me.tenantId);
  return (
    <>
      <PageHeader title={t("memberships.packages.title")} />
      <p>{t("memberships.packages.intro")}</p>
      <MayChange ok={maySetting(me, "memberships", "manage")}>
        <PackagesScreen data={data} currency={money.currency} save={savePackage} />
      </MayChange>
    </>
  );
}
