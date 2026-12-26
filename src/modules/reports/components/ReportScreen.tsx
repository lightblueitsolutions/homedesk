import Link from "next/link";
import type { CSSProperties, ReactNode } from "react";
import { t } from "@/core/i18n";
import type { Formats } from "@/core/regional/bound";
import { PageHeader } from "@/core/ui";
import {
  EmptyState,
  ReportTable,
  type ReportColumn as TableColumn,
} from "@/modules/campaign-reports/components/ReportParts";
import {
  columnLabel,
  hrefWith,
  isNumberColumn,
  isWholeColumn,
  reportAbout,
  reportHref,
  reportTitle,
  showValue,
  totalCells,
  type Raw,
  type ReportColumn,
  type ReportFilters,
  type ReportOptions,
  type ReportPage,
  type Words,
} from "../model";
import { DownloadButton } from "./DownloadButton";
import { ReportFilterForm } from "./ReportFilterForm";
import "@/modules/campaign-reports/components/campaign-reports.css";
import "./reports.css";

/** What the rows on the screen were read with, as the database answered it. */
export function filtersOf(
  page: ReportPage,
  asked: ReportFilters,
  dates: ReportOptions["date_kind"],
): ReportFilters {
  return {
    ...asked,
    // A named period stays named; other days are the ones the rows were read with. A list of this
    // moment has no days of its own: the chosen ones wait for the report the person goes back to.
    ...(dates === "day"
      ? { day: page.from }
      : asked.period || (dates === "now" && (asked.from || asked.to))
        ? {}
        : asked.from || asked.to
          ? { from: page.from, to: page.to }
          : { period: "last_30" }),
    branch_id: page.branch_id ?? undefined,
    type_label: page.branch_id ? undefined : (page.type_label ?? undefined),
  };
}

/** The same question for a file: fixed days, so the file and the screen hold the same rows. */
export function filtersForFile(page: ReportPage, shown: ReportFilters): ReportFilters {
  if (shown.day) return shown;
  return { ...shown, period: undefined, from: page.from, to: page.to };
}

/**
 * One report: what it counts, its filters, the rows with a total row, and the way to the next rows.
 * The total row and the row count are for the whole report, never for this page only.
 */
export function ReportScreen({
  reportKey,
  options,
  page,
  asked,
  words,
  formats,
}: {
  reportKey: string;
  options: ReportOptions;
  /** Null when the person may see nothing with these choices. */
  page: ReportPage | null;
  asked: ReportFilters;
  words: Words;
  formats: Formats;
}) {
  const path = `/reports/${reportKey}`;
  const shown = page ? filtersOf(page, asked, options.date_kind) : asked;
  const title = reportTitle(options.views?.[0] ?? reportKey, words);
  return (
    <div className="app-stack cr rp">
      <PageHeader
        title={title}
        breadcrumbs={[t("reports.title")]}
        actions={
          options.can_export && page ? (
            <DownloadButton reportKey={reportKey} filters={filtersForFile(page, shown)} />
          ) : undefined
        }
        tabs={
          (options.views?.length ?? 0) > 1 ? (
            <nav className="cr-tabs" aria-label={t("reports.viewsLabel")}>
              {options.views!.map((v) => (
                <Link
                  key={v}
                  className="cr-tabs__item"
                  href={reportHref(v, shown)}
                  aria-current={v === reportKey ? "page" : undefined}
                >
                  {t(`reports.views.${v}`)}
                </Link>
              ))}
            </nav>
          ) : undefined
        }
      />
      <BackToReports />
      <p className="cr-muted">{reportAbout(reportKey, words)}</p>
      <ReportFilterForm key={JSON.stringify(shown)} path={path} options={options} filters={shown} />
      {page ? (
        <ReportRows
          title={
            options.views && options.views.length > 1 ? t(`reports.views.${reportKey}`) : title
          }
          path={path}
          page={page}
          shown={shown}
          words={words}
          formats={formats}
          empty={options.date_kind === "now" ? t("reports.emptyNow") : undefined}
        />
      ) : (
        <NoRows asked={asked} />
      )}
    </div>
  );
}

export function BackToReports() {
  return (
    <p className="cr-muted">
      <Link className="cr-link" href="/reports">
        {t("reports.allReports")}
      </Link>
    </p>
  );
}

/** Why there is nothing: the days make no sense, or nothing here may be seen. */
export function NoRows({ asked }: { asked: ReportFilters }) {
  return (
    <EmptyState>
      {t(asked.from || asked.to ? "reports.filters.tooLong" : "reports.noAccess")}
    </EmptyState>
  );
}

export function ReportRows({
  title,
  path,
  page,
  shown,
  words,
  formats,
  empty,
}: {
  title: string;
  path: string;
  page: ReportPage;
  shown: ReportFilters;
  words: Words;
  formats: Formats;
  /** What stands there when there is no row. */
  empty?: string;
}) {
  const last = Math.max(1, Math.ceil(page.count / page.size));
  // Weekdays by hour: a picture of the week, so a number of rows says nothing.
  const heat = page.columns.some((c) => c.type === "heat");
  return (
    <>
      {heat ? (
        <HeatTable title={title} page={page} words={words} formats={formats} />
      ) : (
        <Rows
          empty={empty}
          title={title}
          columns={page.columns}
          rows={page.rows}
          totals={page.totals}
          count={page.count}
          words={words}
          formats={formats}
        />
      )}
      <div className="rp-pager">
        <p className="cr-muted" role="status">
          {page.count > page.size
            ? t("reports.showing", {
                from: formats.count((page.page - 1) * page.size + 1),
                to: formats.count(Math.min(page.count, page.page * page.size)),
                count: formats.count(page.count),
              })
            : heat
              ? null
              : t("reports.rows", { count: formats.count(page.count) })}
          {heat ? null : " · "}
          {t("reports.asOf", { time: formats.dateTime(page.as_of) })}
        </p>
        {last > 1 ? (
          <nav className="rp-pager__links" aria-label={t("reports.pages")}>
            {page.page > 1 ? (
              <Link
                className="hd-btn hd-btn--secondary"
                href={hrefWith(path, shown, Math.min(page.page - 1, last))}
              >
                {t("reports.previous")}
              </Link>
            ) : null}
            {page.page < last ? (
              <Link
                className="hd-btn hd-btn--secondary"
                href={hrefWith(path, shown, page.page + 1)}
              >
                {t("reports.next")}
              </Link>
            ) : null}
          </nav>
        ) : null}
      </div>
    </>
  );
}

/**
 * How a table with this many columns behaves: up to 6 are a table from a tablet up, up to 10 from a
 * large screen up, and more are always blocks, one for each row, so that nothing scrolls sideways.
 */
const tableClass = (columns: number) =>
  columns <= 6
    ? "rp-table"
    : columns <= 10
      ? "rp-table rp-table--more"
      : "rp-table rp-table--blocks";

/** A table of any report, in the order of its columns, with its total row. */
export function Rows({
  title,
  columns,
  rows,
  totals,
  count,
  words,
  formats,
  empty = t("reports.empty"),
}: {
  title: string;
  columns: ReportColumn[];
  rows: Raw[][];
  totals: Record<string, Raw> | null;
  count: number;
  words: Words;
  formats: Formats;
  empty?: string;
}) {
  const cols: TableColumn<Raw[]>[] = columns.map((c, i) => ({
    key: c.key,
    header: columnLabel(c, words),
    numeric: isNumberColumn(c),
    whole: isWholeColumn(c),
    cell: (r) => showValue(r[i], c, formats, words),
  }));
  const total = count > 0 ? totalCells(columns, totals) : null;
  return (
    <ReportTable
      title={title}
      columns={cols}
      rows={rows}
      rowKey={(r) => String(rows.indexOf(r))}
      empty={empty}
      total={total?.map((v, i): ReactNode => {
        const text = v === null ? "" : showValue(v, columns[i]!, formats, words);
        return i === 0 && text === "" ? t("reports.total") : text;
      })}
      className={tableClass(columns.length)}
    />
  );
}

/** Weekdays across, hours down: seven narrow columns fit where 24 would not. */
function HeatTable({
  title,
  page,
  words,
  formats,
}: {
  title: string;
  page: ReportPage;
  words: Words;
  formats: Formats;
}) {
  const hours = page.columns.flatMap((c, i) => (c.type === "heat" ? [{ c, i }] : []));
  const day = page.columns.findIndex((c) => c.type === "choice");
  const most = Math.max(1, ...page.rows.flatMap((r) => hours.map(({ i }) => Number(r[i] ?? 0))));
  if (page.count === 0) return <EmptyState>{t("reports.empty")}</EmptyState>;
  const sum = (list: number[]) => formats.count(list.reduce((a, b) => a + b, 0));
  return (
    <section className="cr-panel">
      <h2 className="cr-panel__title">{title}</h2>
      <table className="cr-table rp-heat">
        <thead>
          <tr>
            <th scope="col">{t("reports.hourOfDay")}</th>
            {page.rows.map((r, n) => (
              <th
                key={n}
                scope="col"
                className="cr-num"
                data-short={t("reports.weekdaysShort").split(",")[Number(r[day]) - 1]}
              >
                <span>{showValue(r[day], page.columns[day]!, formats, words)}</span>
              </th>
            ))}
            <th scope="col" className="cr-num">
              {t("reports.total")}
            </th>
          </tr>
        </thead>
        <tbody>
          {hours.map(({ c, i }) => (
            <tr key={c.key}>
              <td className="cr-table__first">{columnLabel(c, words)}</td>
              {page.rows.map((r, n) => (
                <td
                  key={n}
                  className="cr-num"
                  data-label={showValue(r[day], page.columns[day]!, formats, words)}
                  style={{ "--heat": Math.round((Number(r[i] ?? 0) / most) * 45) } as CSSProperties}
                >
                  {formats.count(Number(r[i] ?? 0))}
                </td>
              ))}
              <td className="cr-num" data-label={t("reports.total")}>
                {sum(page.rows.map((r) => Number(r[i] ?? 0)))}
              </td>
            </tr>
          ))}
        </tbody>
        <tfoot>
          <tr>
            <td className="cr-table__first">{t("reports.total")}</td>
            {page.rows.map((r, n) => (
              <td
                key={n}
                className="cr-num"
                data-label={showValue(r[day], page.columns[day]!, formats, words)}
              >
                {sum(hours.map(({ i }) => Number(r[i] ?? 0)))}
              </td>
            ))}
            <td className="cr-num" data-label={t("reports.total")}>
              {sum(page.rows.flatMap((r) => hours.map(({ i }) => Number(r[i] ?? 0))))}
            </td>
          </tr>
        </tfoot>
      </table>
    </section>
  );
}
