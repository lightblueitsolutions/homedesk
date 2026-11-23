import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requirePlatform } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { formatMoney } from "@/modules/money/model";
import { MODULE_KEYS } from "@/modules/platform/model";
import { loadPlans } from "@/modules/platform/server/data";
import "@/modules/platform/ui/platform-console.css";

export const metadata: Metadata = {
  title: `${t("platform.plans.title")} · ${t("shell.product.name")}`,
};

/**
 * Plans (Phase 4 sections 3.2 and 6): each plan's modules, branches included and prices. Prices and
 * branch counts are Ibrahim's to set; until then they read "Not set" (DL-1508). Editing arrives
 * with step 6; the module sets shown are the confirmed ones from section 6.1.
 */
export default async function PlansPage() {
  await requirePlatform();
  const plans = await loadPlans(await userClient());
  const price = (v: number | null, currency: string) =>
    v === null ? t("platform.plans.notSet") : formatMoney(v, currency);

  return (
    <>
      <header>
        <h1 className="platform-h1">{t("platform.plans.title")}</h1>
        <p className="pc-muted">{t("platform.plans.intro")}</p>
      </header>
      {plans.length === 0 ? (
        <p role="alert">{t("platform.plans.loadError")}</p>
      ) : (
        <div className="pc-plans">
          {plans.map((p) => (
            <section key={p.id} className="pc-card" aria-labelledby={`plan-${p.planKey}`}>
              <h2 id={`plan-${p.planKey}`} className="platform-h2">
                {p.name}
                {p.isActive ? null : (
                  <span className="pc-muted"> · {t("platform.plans.inactive")}</span>
                )}
              </h2>
              <dl className="pc-dl">
                <dt>{t("platform.plans.branchesIncluded")}</dt>
                <dd>{p.branchesIncluded ?? t("platform.plans.notSet")}</dd>
                <dt>{t("platform.plans.monthly")}</dt>
                <dd>{price(p.monthlyPrice, p.currencyCode)}</dd>
                <dt>{t("platform.plans.yearly")}</dt>
                <dd>{price(p.yearlyPrice, p.currencyCode)}</dd>
                <dt>{t("platform.plans.extraMonthly")}</dt>
                <dd>{price(p.extraBranchMonthlyPrice, p.currencyCode)}</dd>
                <dt>{t("platform.plans.extraYearly")}</dt>
                <dd>{price(p.extraBranchYearlyPrice, p.currencyCode)}</dd>
              </dl>
              <h3 className="platform-h2">{t("platform.plans.modules")}</h3>
              <ul className="pc-list">
                {MODULE_KEYS.map((k) => (
                  <li key={k} className="pc-list__item">
                    <span>{t(`platform.modules.${k}`)}</span>
                    <span className={p.modules[k] ? "pc-ok" : "pc-muted"}>
                      {p.modules[k]
                        ? t("platform.plans.included")
                        : t("platform.plans.notIncluded")}
                    </span>
                  </li>
                ))}
              </ul>
            </section>
          ))}
        </div>
      )}
      <p className="pc-muted">{t("platform.plans.appointmentsNote")}</p>
    </>
  );
}
