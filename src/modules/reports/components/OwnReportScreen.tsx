import Link from "next/link";
import { t } from "@/core/i18n";
import type { Formats } from "@/core/regional/bound";
import { PageHeader } from "@/core/ui";
import type { ReportFilters, ReportOptions, ReportPage, Words } from "../model";
import { DownloadButton } from "./DownloadButton";
import { ReportFilterForm } from "./ReportFilterForm";
import { BackToReports, filtersForFile, filtersOf, NoRows, ReportRows } from "./ReportScreen";
import "@/modules/campaign-reports/components/campaign-reports.css";
import "./reports.css";

/**
 * A report the person made, or that a colleague shared with their role. The rows and columns are the
 * reader's own; what they choose here wins over what is kept, for this visit only.
 */
export function OwnReportScreen({
  id,
  options,
  page,
  asked,
  words,
  formats,
}: {
  id: string;
  options: ReportOptions;
  page: ReportPage;
  /** What the address says, over the days the maker kept (known to the maker only). */
  asked: ReportFilters;
  words: Words;
  formats: Formats;
}) {
  const path = `/reports/own/${id}`;
  // Every choice is said in words: a kept one would win over a missing one.
  const shown: ReportFilters = {
    ...filtersOf(page, asked.period ? asked : { ...asked, from: page.from, to: page.to }, "range"),
    ...(options.workspaces ? { workspace_ids: page.workspace_ids ?? [] } : {}),
    ...(options.stages ? { stage_ids: page.stage_ids ?? [] } : {}),
    ...(options.modes ? { mode_ids: page.mode_ids ?? [] } : {}),
    ...(options.staff ? { staff_id: page.staff_id ?? "" } : {}),
  };
  const name = page.name ?? t("reports.own.title");
  return (
    <div className="app-stack cr rp">
      <PageHeader
        title={name}
        breadcrumbs={[t("reports.title")]}
        actions={
          <>
            {page.is_mine ? (
              <Link className="hd-btn hd-btn--secondary" href={`${path}/edit`}>
                {t("reports.own.edit")}
              </Link>
            ) : null}
            {options.can_export ? (
              <DownloadButton
                reportKey="own_report"
                savedId={id}
                name={name}
                filters={filtersForFile(page, shown)}
              />
            ) : null}
          </>
        }
      />
      <BackToReports />
      <p className="cr-muted">{t(`reports.own.basesAbout.${page.base}`, { ...words })}</p>
      <ReportFilterForm
        key={JSON.stringify(shown)}
        path={path}
        options={options}
        filters={shown}
        sayAll
      />
      {page.columns.length === 0 ? (
        <NoRows asked={{}} />
      ) : (
        <ReportRows
          title={name}
          path={path}
          page={page}
          shown={shown}
          words={words}
          formats={formats}
        />
      )}
    </div>
  );
}
