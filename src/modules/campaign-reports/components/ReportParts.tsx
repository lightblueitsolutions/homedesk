import Link from "next/link";
import type { ReactNode } from "react";
import { Card, Input, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { SoftFilterForm } from "./SoftFilterForm";
import { DownloadButton as FileDownload } from "@/modules/reports/components/DownloadButton";
import { Field } from "@/modules/customers/components/Field";
import { placeChoices } from "@/modules/reports/model";
import {
  pageOf,
  quickRanges,
  reportHref,
  type ReportBase,
  type ReportFilters,
  type ReportKey,
} from "../model";
import type { Formats } from "@/core/regional/bound";
import "@/modules/reports/components/reports.css";

/** The three reports side by side, so a person can move between them without the menu. */
export function ReportTabs({ current, filters }: { current: ReportKey; filters: ReportFilters }) {
  const tabs: { key: ReportKey; label: string }[] = [
    { key: "points", label: t("campaignReports.nav.points") },
    { key: "vouchers", label: t("campaignReports.nav.vouchers") },
    { key: "campaigns", label: t("campaignReports.nav.campaigns") },
  ];
  return (
    <nav className="cr-tabs" aria-label={t("campaignReports.common.tabsLabel")}>
      <Link className="cr-tabs__item" href="/reports">
        {t("reports.allReports")}
      </Link>
      {tabs.map((tab) => (
        <Link
          key={tab.key}
          className="cr-tabs__item"
          href={reportHref(`/reports/${tab.key}`, {
            ...filters,
            page: undefined,
            leadPage: undefined,
          })}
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
  formats,
}: {
  report: ReportBase;
  path: string;
  filters: ReportFilters;
  formats: Formats;
}) {
  const ranges = quickRanges(report.today);
  const places = placeChoices(report);
  const place = report.branch_id ?? `type:${report.type_label ?? ""}`;
  return (
    <section className="cr-filters" aria-label={t("campaignReports.common.quickRanges")}>
      <SoftFilterForm path={path} className="cr-filters__form">
        <Field label={t("campaignReports.common.from")}>
          <Input type="date" name="from" defaultValue={report.from} max={report.today} />
        </Field>
        <Field label={t("campaignReports.common.to")}>
          <Input type="date" name="to" defaultValue={report.to} max={report.today} />
        </Field>
        {report.branches.length > 1 ? (
          <Field label={t("campaignReports.common.branch")}>
            <Select name="b" defaultValue={place} options={places} />
          </Field>
        ) : null}
      </SoftFilterForm>
      <ul className="cr-ranges">
        {ranges.map((r) => (
          <li key={r.key}>
            <Link
              className="cr-link"
              href={reportHref(path, {
                ...filters,
                from: r.from,
                to: r.to,
                page: undefined,
                leadPage: undefined,
              })}
              scroll={false}
              aria-current={report.from === r.from && report.to === r.to ? "true" : undefined}
            >
              {t(r.labelKey)}
            </Link>
          </li>
        ))}
      </ul>
      <p className="cr-muted">
        {t("campaignReports.common.showing", {
          from: formats.day(report.from),
          to: formats.day(report.to),
          // The days are the company's, also for a location that writes its times in a zone of its own.
          zone: report.time_zone,
          branch:
            (report.branches.find((b) => b.id === report.branch_id)?.name ||
              places.find((x) => x.value === place)?.label) ??
            t("campaignReports.common.allBranches"),
        })}
      </p>
    </section>
  );
}

/** The download, only for people who may download (the database says so, and checks it again). */
export function DownloadButton({
  report,
  reportKey,
}: {
  report: ReportBase;
  reportKey: ReportKey;
}) {
  if (!report.can_export) return null;
  return (
    <FileDownload
      reportKey={reportKey}
      filters={{
        from: report.from,
        to: report.to,
        branch_id: report.branch_id ?? undefined,
        type_label: report.branch_id ? undefined : (report.type_label ?? undefined),
      }}
    />
  );
}

/** The way through a long list: which rows are shown, of how many, and the pages before and after. */
export function ListPager({
  list,
  href,
  formats,
}: {
  list: ReturnType<typeof pageOf>;
  href: (page: number) => string;
  formats: Formats;
}) {
  if (list.last === 1) return null;
  const link = (page: number, label: string) => (
    <Link className="hd-btn hd-btn--secondary" href={href(page)} scroll={false}>
      {label}
    </Link>
  );
  return (
    <div className="rp-pager">
      <p className="cr-muted" role="status">
        {t("reports.showing", {
          from: formats.count(list.start + 1),
          to: formats.count(list.start + list.rows.length),
          count: formats.count(list.count),
        })}
      </p>
      <nav className="rp-pager__links" aria-label={t("reports.pages")}>
        {list.page > 1 ? link(list.page - 1, t("reports.previous")) : null}
        {list.page < list.last ? link(list.page + 1, t("reports.next")) : null}
      </nav>
    </div>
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
  /** Dates, phone numbers and the like: never broken in the middle. */
  whole?: boolean;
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
  className,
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
  className?: string;
}) {
  return (
    <Card title={title} subtitle={subtitle} flush>
      {rows.length === 0 ? (
        <div className="cr-card-pad">
          <EmptyState>{empty}</EmptyState>
        </div>
      ) : (
        <table
          className={["cr-table", wide ? "cr-table--wide" : "", className ?? ""]
            .filter(Boolean)
            .join(" ")}
        >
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
                      [
                        c.numeric ? "cr-num" : "",
                        c.whole ? "cr-whole" : "",
                        i === 0 ? "cr-table__first" : "",
                      ]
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
