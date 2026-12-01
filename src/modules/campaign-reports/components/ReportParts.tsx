import Link from "next/link";
import type { ReactNode } from "react";
import { Download } from "lucide-react";
import { Button, Card, Input, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import {
  downloadHref,
  formatDayLabel,
  quickRanges,
  reportHref,
  type ReportBase,
  type ReportFilters,
  type ReportKey,
} from "../model";

/** The three reports side by side, so a person can move between them without the menu. */
export function ReportTabs({ current, filters }: { current: ReportKey; filters: ReportFilters }) {
  const tabs: { key: ReportKey; label: string }[] = [
    { key: "points", label: t("campaignReports.nav.points") },
    { key: "vouchers", label: t("campaignReports.nav.vouchers") },
    { key: "campaigns", label: t("campaignReports.nav.campaigns") },
  ];
  return (
    <nav className="cr-tabs" aria-label={t("campaignReports.common.tabsLabel")}>
      {tabs.map((tab) => (
        <Link
          key={tab.key}
          className="cr-tabs__item"
          href={reportHref(`/reports/${tab.key}`, filters)}
          aria-current={tab.key === current ? "page" : undefined}
        >
          {tab.label}
        </Link>
      ))}
    </nav>
  );
}

/**
 * Period and location, as a plain form that reloads the page with the choices in the address (no
 * script needed), with quick ranges below it. The location list shows only the locations the
 * database says this person may see.
 */
export function ReportFilterBar({
  report,
  path,
  filters,
}: {
  report: ReportBase;
  path: string;
  filters: ReportFilters;
}) {
  const ranges = quickRanges(report.today);
  return (
    <section className="cr-filters" aria-label={t("campaignReports.common.quickRanges")}>
      <form method="get" action={path} className="cr-filters__form">
        <Field label={t("campaignReports.common.from")}>
          <Input type="date" name="from" defaultValue={report.from} max={report.today} />
        </Field>
        <Field label={t("campaignReports.common.to")}>
          <Input type="date" name="to" defaultValue={report.to} max={report.today} />
        </Field>
        {report.branches.length > 1 ? (
          <Field label={t("campaignReports.common.branch")}>
            <Select
              name="b"
              defaultValue={report.branch_id ?? ""}
              options={[
                { value: "", label: t("campaignReports.common.allBranches") },
                ...report.branches.map((b) => ({ value: b.id, label: b.name })),
              ]}
            />
          </Field>
        ) : null}
        <div className="cr-filters__go">
          <Button type="submit" variant="primary">
            {t("campaignReports.common.show")}
          </Button>
        </div>
      </form>
      <ul className="cr-ranges">
        {ranges.map((r) => (
          <li key={r.key}>
            <Link
              className="cr-link"
              href={reportHref(path, { from: r.from, to: r.to, branchId: filters.branchId })}
              aria-current={report.from === r.from && report.to === r.to ? "true" : undefined}
            >
              {t(r.labelKey)}
            </Link>
          </li>
        ))}
      </ul>
      <p className="cr-muted">
        {t("campaignReports.common.showing", {
          from: formatDayLabel(report.from),
          to: formatDayLabel(report.to),
          branch:
            report.branches.find((b) => b.id === report.branch_id)?.name ??
            t("campaignReports.common.allBranches"),
        })}
      </p>
    </section>
  );
}

/** The download button, only for people who may download (the database says so). */
export function DownloadButton({
  report,
  filters,
  reportKey,
}: {
  report: ReportBase;
  filters: ReportFilters;
  reportKey: ReportKey;
}) {
  if (!report.can_export) return null;
  return (
    <a
      className="cr-download"
      href={downloadHref(reportKey, { ...filters, from: report.from, to: report.to })}
      title={t("campaignReports.common.downloadHelp")}
    >
      <Download size={16} aria-hidden="true" />
      <span>{t("campaignReports.common.download")}</span>
    </a>
  );
}

export function EmptyState({ children }: { children: ReactNode }) {
  return (
    <p className="cr-empty" role="status">
      {children}
    </p>
  );
}

export interface ReportColumn<R> {
  key: string;
  header: string;
  numeric?: boolean;
  cell: (row: R) => ReactNode;
}

/**
 * A table on a wide screen; on a phone every row becomes a small card (each cell names itself), so
 * nothing ever scrolls sideways.
 */
export function ReportTable<R>({
  title,
  subtitle,
  columns,
  rows,
  rowKey,
  total,
  empty,
  wide,
}: {
  title: string;
  subtitle?: string;
  columns: ReportColumn<R>[];
  rows: R[];
  rowKey: (row: R) => string;
  total?: ReactNode[];
  empty?: ReactNode;
  /** Many columns: turn into cards at a wider screen. */
  wide?: boolean;
}) {
  return (
    <Card title={title} subtitle={subtitle} flush>
      {rows.length === 0 ? (
        <div className="cr-card-pad">
          <EmptyState>{empty}</EmptyState>
        </div>
      ) : (
        <table className={wide ? "cr-table cr-table--wide" : "cr-table"}>
          <thead>
            <tr>
              {columns.map((c) => (
                <th key={c.key} scope="col" className={c.numeric ? "cr-num" : undefined}>
                  {c.header}
                </th>
              ))}
            </tr>
          </thead>
          <tbody>
            {rows.map((row) => (
              <tr key={rowKey(row)}>
                {columns.map((c, i) => (
                  <td
                    key={c.key}
                    data-label={c.header}
                    className={
                      [c.numeric ? "cr-num" : "", i === 0 ? "cr-table__first" : ""]
                        .join(" ")
                        .trim() || undefined
                    }
                  >
                    {c.cell(row)}
                  </td>
                ))}
              </tr>
            ))}
          </tbody>
          {total ? (
            <tfoot>
              <tr>
                {total.map((cell, i) => (
                  <td
                    key={columns[i]?.key ?? i}
                    data-label={columns[i]?.header}
                    className={
                      [columns[i]?.numeric ? "cr-num" : "", i === 0 ? "cr-table__first" : ""]
                        .join(" ")
                        .trim() || undefined
                    }
                  >
                    {cell}
                  </td>
                ))}
              </tr>
            </tfoot>
          ) : null}
        </table>
      )}
    </Card>
  );
}
