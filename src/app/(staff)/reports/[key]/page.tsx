import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { getFormats } from "@/core/regional/server";
import { CustomerReportScreen } from "@/modules/reports/components/CustomerReportScreen";
import { ReportScreen } from "@/modules/reports/components/ReportScreen";
import { filtersFromQuery, pageFromQuery } from "@/modules/reports/model";
import { loadReport, loadReportOptions, loadWords } from "@/modules/reports/server/data";

/** The file a person asks for here is made after the answer; a long one needs the time (DL-5823). */
export const maxDuration = 300;

export const metadata: Metadata = { title: `${t("reports.nav")} · ${t("shell.product.name")}` };

/** One report. The filters are in the address, and the database decides what they give. */
export default async function Page({
  params,
  searchParams,
}: {
  params: Promise<{ key: string }>;
  searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  const me = await requireStaff();
  const [{ key }, query] = await Promise.all([params, searchParams]);
  if (!/^[a-z0-9_]{1,60}$/.test(key) || key.startsWith("base_")) notFound();
  const db = await userClient();
  const asked = filtersFromQuery(query);
  const [options, words] = await Promise.all([
    loadReportOptions(db, key),
    loadWords(db, me.tenantId),
  ]);
  // A report that is not there and one the person may not open look the same.
  if (!options || options.kind === "payload")
    return <p className="app-empty">{t("reports.noAccess")}</p>;
  if (options.kind === "sections") {
    const [report, formats] = await Promise.all([
      asked.customer_id ? loadReport(db, key, asked, 1) : null,
      getFormats(me.tenantId),
    ]);
    return (
      <CustomerReportScreen
        options={options}
        report={report?.kind === "sections" ? report : null}
        customerId={asked.customer_id}
        words={words}
        formats={formats}
      />
    );
  }
  const report = await loadReport(db, key, asked, pageFromQuery(query));
  const page = report?.kind === "table" ? report : null;
  const formats = await getFormats(me.tenantId, page?.branch_id);
  return (
    <ReportScreen
      reportKey={key}
      options={options}
      page={page}
      asked={asked}
      words={words}
      formats={formats}
    />
  );
}
