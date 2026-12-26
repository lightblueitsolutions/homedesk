import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireSuperAdmin } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { getRegionCatalogue } from "@/core/regional/server";
import { loadPlans } from "@/modules/platform/server/data";
import { OnboardScreen } from "@/modules/platform/ui/OnboardScreen";

export const metadata: Metadata = {
  title: `${t("platform.onboard.title")} · ${t("shell.product.name")}`,
  robots: { index: false, follow: false },
};

/**
 * Onboard a company (Phase 4 section 4). Hidden: in no menu, reached by its address only, and only
 * by a Super admin (Support and everyone else are sent away; the route and database refuse too).
 */
export default async function OnboardPage() {
  await requireSuperAdmin();
  const [allPlans, catalogue] = await Promise.all([
    loadPlans(await userClient()),
    getRegionCatalogue(),
  ]);
  const plans = allPlans
    .filter((p) => p.isActive)
    .map((p) => ({ planKey: p.planKey, name: p.name, branchesIncluded: p.branchesIncluded }));
  return (
    <>
      <header>
        <a className="platform-back" href="/platform">
          {t("platform.tenant.back")}
        </a>
        <h1 className="platform-h1">{t("platform.onboard.title")}</h1>
        <p className="pc-muted">{t("platform.onboard.intro")}</p>
      </header>
      <OnboardScreen plans={plans} catalogue={catalogue} />
    </>
  );
}
