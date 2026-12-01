import { t } from "@/core/i18n";
import type { CompanyPlan } from "@/core/auth/company-plan";

/**
 * "Subscription overdue" (Phase 4 section 7): a read-only company can sign in and look, but the
 * database refuses every change. Shown at the top of every staff screen while that lasts.
 */
export function CompanyStatusBanner({ plan }: { plan: CompanyPlan | null }) {
  if (!plan || plan.status !== "read_only") return null;
  return (
    <div className="app-company-banner" role="status">
      <strong>{t("shell.company.readOnlyTitle")}</strong> {t("shell.company.readOnlyBody")}
    </div>
  );
}
