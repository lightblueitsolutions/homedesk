import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { parseFilters } from "@/modules/campaign-reports/model";
import { loadVouchersReport, loadWithFallback } from "@/modules/campaign-reports/server/data";
import { VouchersScreen } from "@/modules/campaign-reports/components/VouchersScreen";
import "@/modules/campaign-reports/components/campaign-reports.css";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("campaignReports.nav.vouchers")} · ${t("shell.product.name")}`,
};

/** Phase 3 step 8: ?from=YYYY-MM-DD&to=YYYY-MM-DD&b=<location>. The database decides what is shown. */
export default async function Page({
  searchParams,
}: {
  searchParams: Promise<{ from?: string; to?: string; b?: string }>;
}) {
  await requireStaff();
  const filters = parseFilters(await searchParams);
  const db = await userClient();
  const report = await loadWithFallback(loadVouchersReport, db, filters);
  if (!report) return <p className="app-empty">{t("campaignReports.common.noAccess")}</p>;
  return <VouchersScreen report={report} filters={filters} />;
}
