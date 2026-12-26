import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { getFormats } from "@/core/regional/server";
import { parseFilters } from "@/modules/campaign-reports/model";
import { loadCampaignsReport, loadWithFallback } from "@/modules/campaign-reports/server/data";
import { CampaignsScreen } from "@/modules/campaign-reports/components/CampaignsScreen";
import "@/modules/campaign-reports/components/campaign-reports.css";

/** The file a person asks for here is made after the answer; a long one needs the time (DL-5823). */
export const maxDuration = 300;

export const metadata: Metadata = {
  title: `${t("campaignReports.nav.campaigns")} · ${t("shell.product.name")}`,
};

/** Phase 3 step 8: ?from=YYYY-MM-DD&to=YYYY-MM-DD&b=<location>. The database decides what is shown. */
export default async function Page({
  searchParams,
}: {
  searchParams: Promise<{ from?: string; to?: string; b?: string; p?: string; lp?: string }>;
}) {
  const me = await requireStaff();
  const filters = parseFilters(await searchParams);
  const db = await userClient();
  const report = await loadWithFallback(loadCampaignsReport, db, filters);
  if (!report) return <p className="app-empty">{t("campaignReports.common.noAccess")}</p>;
  const formats = await getFormats(me.tenantId, report.branch_id);
  return <CampaignsScreen report={report} filters={filters} formats={formats} />;
}
