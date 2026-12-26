import { PageHeader, StatTile } from "@/core/ui";
import { t } from "@/core/i18n";
import {
  groupByType,
  type PointsBranchRow,
  type PointsMonthRow,
  type PointsReport,
  type ReportFilters,
} from "../model";
import {
  DownloadButton,
  EmptyState,
  ReportFilterBar,
  ReportTable,
  ReportTabs,
  type ReportColumn,
} from "./ReportParts";
import type { Formats } from "@/core/regional/bound";

/**
 * Report 17: points issued, redeemed and expiring (DL-1490 to DL-1492). Figures only: no customer
 * is named here. A company with no points yet sees an empty state, never made-up numbers.
 */
export function PointsScreen({
  report,
  filters,
  formats,
}: {
  report: PointsReport;
  filters: ReportFilters;
  formats: Formats;
}) {
  const k = "campaignReports.points";
  const tot = report.totals;
  const moved =
    report.rows.length > 0 &&
    (tot.issued > 0 ||
      tot.redeemed > 0 ||
      tot.expired > 0 ||
      tot.reversed > 0 ||
      tot.taken_back > 0);

  const branchCols: ReportColumn<PointsBranchRow>[] = [
    { key: "name", header: t(`${k}.byBranch.name`), cell: (r) => r.name },
    {
      key: "issued",
      header: t(`${k}.byBranch.issued`),
      numeric: true,
      cell: (r) => formats.points(r.issued),
    },
    {
      key: "redeemed",
      header: t(`${k}.byBranch.redeemed`),
      numeric: true,
      cell: (r) => formats.points(r.redeemed),
    },
    {
      key: "expired",
      header: t(`${k}.byBranch.expired`),
      numeric: true,
      cell: (r) => formats.points(r.expired),
    },
    {
      key: "reversed",
      header: t(`${k}.byBranch.reversed`),
      numeric: true,
      cell: (r) => formats.points(r.reversed),
    },
    {
      key: "balance",
      header: t(`${k}.byBranch.balance`),
      numeric: true,
      cell: (r) => formats.points(r.balance),
    },
  ];
  const monthCols: ReportColumn<PointsMonthRow>[] = [
    { key: "month", header: t(`${k}.byMonth.month`), cell: (r) => formats.month(r.month) },
    {
      key: "issued",
      header: t(`${k}.byMonth.issued`),
      numeric: true,
      cell: (r) => formats.points(r.issued),
    },
    {
      key: "redeemed",
      header: t(`${k}.byMonth.redeemed`),
      numeric: true,
      cell: (r) => formats.points(r.redeemed),
    },
    {
      key: "expired",
      header: t(`${k}.byMonth.expired`),
      numeric: true,
      cell: (r) => formats.points(r.expired),
    },
    {
      key: "reversed",
      header: t(`${k}.byMonth.reversed`),
      numeric: true,
      cell: (r) => formats.points(r.reversed),
    },
  ];

  return (
    <div className="app-stack cr">
      <PageHeader
        title={t(`${k}.title`)}
        breadcrumbs={[t("campaignReports.common.breadcrumb")]}
        actions={<DownloadButton report={report} filters={filters} reportKey="points" />}
        tabs={<ReportTabs current="points" filters={filters} />}
      />
      <ReportFilterBar report={report} path="/reports/points" filters={filters} formats={formats} />

      {!report.has_data ? (
        <EmptyState>{t(`${k}.empty`)}</EmptyState>
      ) : (
        <>
          <div className="cr-tiles">
            <StatTile
              label={t(`${k}.tiles.issued`)}
              value={formats.points(tot.issued)}
              caption={t(`${k}.tileCaptions.issued`)}
            />
            <StatTile
              label={t(`${k}.tiles.redeemed`)}
              value={formats.points(tot.redeemed)}
              caption={t(`${k}.tileCaptions.redeemed`)}
            />
            <StatTile
              label={t(`${k}.tiles.expired`)}
              value={formats.points(tot.expired)}
              caption={t(`${k}.tileCaptions.expired`)}
            />
            <StatTile
              label={t(`${k}.tiles.balance`)}
              value={formats.points(tot.balance)}
              caption={t(`${k}.tileCaptions.balance`)}
            />
          </div>

          <section className="cr-panel" aria-labelledby="cr-expiring">
            <h2 id="cr-expiring" className="cr-panel__title">
              {t(`${k}.expiring.title`)}
            </h2>
            <p className="cr-muted">{t(`${k}.expiring.subtitle`)}</p>
            <div className="cr-tiles">
              {(["d30", "d60", "d90"] as const).map((w) => (
                <StatTile
                  key={w}
                  label={t(`${k}.expiring.${w}`)}
                  value={t(`${k}.expiring.points`, {
                    points: formats.points(report.expiring[w].points),
                  })}
                  caption={t(`${k}.expiring.customers`, { count: report.expiring[w].customers })}
                />
              ))}
            </div>
          </section>

          {moved ? (
            <div className="cr-split">
              <section className="cr-panel" aria-labelledby="cr-kinds">
                <h2 id="cr-kinds" className="cr-panel__title">
                  {t(`${k}.kinds.title`)}
                </h2>
                <dl className="cr-facts">
                  <Fact label={t(`${k}.kinds.earned`)} value={formats.points(tot.earned)} />
                  <Fact label={t(`${k}.kinds.advance`)} value={formats.points(tot.advance)} />
                  <Fact label={t(`${k}.kinds.referral`)} value={formats.points(tot.referral)} />
                  <Fact
                    label={t(`${k}.kinds.compensation`)}
                    value={formats.points(tot.compensation)}
                  />
                  <Fact
                    label={t(`${k}.kinds.addedByCorrection`)}
                    value={formats.points(tot.added_by_correction)}
                  />
                </dl>
              </section>
              <section className="cr-panel" aria-labelledby="cr-taken">
                <h2 id="cr-taken" className="cr-panel__title">
                  {t(`${k}.taken.title`)}
                </h2>
                <dl className="cr-facts">
                  <Fact label={t(`${k}.tiles.redeemed`)} value={formats.points(tot.redeemed)} />
                  <Fact label={t(`${k}.tiles.expired`)} value={formats.points(tot.expired)} />
                  <Fact label={t(`${k}.taken.reversed`)} value={formats.points(tot.reversed)} />
                  <Fact label={t(`${k}.taken.takenBack`)} value={formats.points(tot.taken_back)} />
                </dl>
              </section>
            </div>
          ) : (
            <EmptyState>{t(`${k}.emptyPeriod`)}</EmptyState>
          )}

          {report.can_compare
            ? groupByType(report.rows).map((g, _i, all) => (
                <ReportTable
                  key={g.label}
                  title={
                    all.length > 1
                      ? `${t(`${k}.byBranch.title`)} · ${g.label}`
                      : t(`${k}.byBranch.title`)
                  }
                  columns={branchCols}
                  rows={g.rows}
                  rowKey={(r) => r.id}
                />
              ))
            : null}
          {report.months.length > 0 ? (
            <ReportTable
              title={t(`${k}.byMonth.title`)}
              columns={monthCols}
              rows={report.months}
              rowKey={(r) => r.month}
            />
          ) : null}
          <p className="cr-muted">{t(`${k}.note`)}</p>
        </>
      )}
    </div>
  );
}

function Fact({ label, value }: { label: string; value: string }) {
  return (
    <div className="cr-fact">
      <dt>{label}</dt>
      <dd>{value}</dd>
    </div>
  );
}
