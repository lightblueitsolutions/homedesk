import Link from "next/link";
import { t } from "@/core/i18n";
import type { Formats } from "@/core/regional/bound";
import { PageHeader } from "@/core/ui";
import {
  reportAbout,
  reportTitle,
  type CustomerReport,
  type ReportOptions,
  type Words,
} from "../model";
import { CustomerPicker } from "./CustomerPicker";
import { DownloadButton } from "./DownloadButton";
import { BackToReports, NoRows, Rows } from "./ReportScreen";
import "@/modules/campaign-reports/components/campaign-reports.css";
import "./reports.css";

/** Everything about one customer. Every row is on the page and in the file; empty parts are left out. */
export function CustomerReportScreen({
  options,
  report,
  customerId,
  words,
  formats,
}: {
  options: ReportOptions;
  report: CustomerReport | null;
  customerId: string | undefined;
  words: Words;
  formats: Formats;
}) {
  return (
    <div className="app-stack cr rp">
      <PageHeader
        title={report?.customer_name ?? reportTitle("customer_360", words)}
        breadcrumbs={[t("reports.title")]}
        actions={
          report && customerId ? (
            <>
              <Link className="hd-btn hd-btn--secondary" href="/reports/customer_360">
                {t("reports.customer.another", { ...words })}
              </Link>
              {options.can_export ? (
                <DownloadButton reportKey="customer_360" filters={{ customer_id: customerId }} />
              ) : null}
            </>
          ) : undefined
        }
      />
      <BackToReports />
      <p className="cr-muted">{reportAbout("customer_360", words)}</p>
      {!customerId || !report ? <CustomerPicker words={words} /> : null}
      {customerId && !report ? <NoRows asked={{}} /> : null}
      {report ? (
        <p className="cr-muted">{t("reports.asOf", { time: formats.zoned(report.as_of) })}</p>
      ) : null}
      {report?.sections
        .filter((s) => s.count > 0)
        .map((s) => (
          <Rows
            key={s.key}
            title={`${t(`reports.sections.${s.key}`)} · ${formats.count(s.count)}`}
            columns={s.columns}
            rows={s.rows}
            totals={s.totals}
            count={s.count}
            words={words}
            formats={formats}
          />
        ))}
    </div>
  );
}
