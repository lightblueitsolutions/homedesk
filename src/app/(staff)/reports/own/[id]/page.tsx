import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { getFormats } from "@/core/regional/server";
import { OwnReportScreen } from "@/modules/reports/components/OwnReportScreen";
import { NoRows } from "@/modules/reports/components/ReportScreen";
import { filtersFromQuery, isUuid, pageFromQuery } from "@/modules/reports/model";
import {
  loadOwnReport,
  loadOwnReports,
  loadReportOptions,
  loadWords,
} from "@/modules/reports/server/data";
import "@/modules/campaign-reports/components/campaign-reports.css";

/** The file a person asks for here is made after the answer; a long one needs the time (DL-5823). */
export const maxDuration = 300;

export const metadata: Metadata = {
  title: `${t("reports.own.title")} · ${t("shell.product.name")}`,
};

export default async function Page({
  params,
  searchParams,
}: {
  params: Promise<{ id: string }>;
  searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  const me = await requireStaff();
  const [{ id }, query] = await Promise.all([params, searchParams]);
  const db = await userClient();
  const asked = filtersFromQuery(query);
  const [page, own, words] = await Promise.all([
    isUuid(id) ? loadOwnReport(db, id, asked, pageFromQuery(query)) : null,
    loadOwnReports(db),
    loadWords(db, me.tenantId),
  ]);
  const kept = own?.find((r) => r.id === id);
  // Not there, not shared with this person, or days that make no sense.
  if (!kept) return <p className="app-empty">{t("reports.noAccess")}</p>;
  const [options, formats] = await Promise.all([
    loadReportOptions(db, `base_${kept.base}`),
    getFormats(me.tenantId, page?.branch_id),
  ]);
  if (!page || !options) return <NoRows asked={asked} />;
  const period =
    asked.period ?? (asked.from || asked.to ? undefined : (kept.filters?.period ?? undefined));
  return (
    <OwnReportScreen
      id={id}
      options={options}
      page={page}
      asked={{ ...asked, period }}
      words={words}
      formats={formats}
    />
  );
}
