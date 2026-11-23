import { PageHeader, StatTile } from "@/core/ui";
import { t } from "@/core/i18n";
import {
  formatMonth,
  formatPoints,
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

/**
 * Report 17: points issued, redeemed and expiring (DL-1490 to DL-1492). Figures only: no customer
 * is named here. A company with no points yet sees an empty state, never made-up numbers.
 */
export function PointsScreen({
  report,
  filters,
}: {
  report: PointsReport;
  filters: ReportFilters;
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
      cell: (r) => formatPoints(r.issued),
    },
    {
      key: "redeemed",
      header: t(`${k}.byBranch.redeemed`),
      numeric: true,
      cell: (r) => formatPoints(r.redeemed),
    },
    {
      key: "expired",
      header: t(`${k}.byBranch.expired`),
      numeric: true,
      cell: (r) => formatPoints(r.expired),
    },
    {
      key: "reversed",
      header: t(`${k}.byBranch.reversed`),
      numeric: true,
      cell: (r) => formatPoints(r.reversed),
    },
    {
      key: "balance",
      header: t(`${k}.byBranch.balance`),
      numeric: true,
      cell: (r) => formatPoints(r.balance),
    },
  ];
  const monthCols: ReportColumn<PointsMonthRow>[] = [
    { key: "month", header: t(`${k}.byMonth.month`), cell: (r) => formatMonth(r.month) },
    {
      key: "issued",
      header: t(`${k}.byMonth.issued`),
      numeric: true,
      cell: (r) => formatPoints(r.issued),
    },
    {
      key: "redeemed",
      header: t(`${k}.byMonth.redeemed`),
      numeric: true,
      cell: (r) => formatPoints(r.redeemed),
    },
    {
      key: "expired",
      header: t(`${k}.byMonth.expired`),
      numeric: true,
      cell: (r) => formatPoints(r.expired),
    },
    {
      key: "reversed",
      header: t(`${k}.byMonth.reversed`),
      numeric: true,
      cell: (r) => formatPoints(r.reversed),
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
      <ReportFilterBar report={report} path="/reports/points" filters={filters} />

      {!report.has_data ? (
        <EmptyState>{t(`${k}.empty`)}</EmptyState>
      ) : (
        <>
          <div className="cr-tiles">
            <StatTile
              label={t(`${k}.tiles.issued`)}
              value={formatPoints(tot.issued)}
              caption={t(`${k}.tileCaptions.issued`)}
            />
            <StatTile
              label={t(`${k}.tiles.redeemed`)}
              value={formatPoints(tot.redeemed)}
              caption={t(`${k}.tileCaptions.redeemed`)}
            />
            <StatTile
              label={t(`${k}.tiles.expired`)}
              value={formatPoints(tot.expired)}
              caption={t(`${k}.tileCaptions.expired`)}
            />
            <StatTile
              label={t(`${k}.tiles.balance`)}
              value={formatPoints(tot.balance)}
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
                    points: formatPoints(report.expiring[w].points),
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
                  <Fact label={t(`${k}.kinds.earned`)} value={formatPoints(tot.earned)} />
                  <Fact label={t(`${k}.kinds.advance`)} value={formatPoints(tot.advance)} />
                  <Fact label={t(`${k}.kinds.referral`)} value={formatPoints(tot.referral)} />
                  <Fact
                    label={t(`${k}.kinds.compensation`)}
                    value={formatPoints(tot.compensation)}
                  />
                  <Fact
                    label={t(`${k}.kinds.addedByCorrection`)}
                    value={formatPoints(tot.added_by_correction)}
                  />
                </dl>
              </section>
              <section className="cr-panel" aria-labelledby="cr-taken">
                <h2 id="cr-taken" className="cr-panel__title">
                  {t(`${k}.taken.title`)}
                </h2>
                <dl className="cr-facts">
                  <Fact label={t(`${k}.tiles.redeemed`)} value={formatPoints(tot.redeemed)} />
                  <Fact label={t(`${k}.tiles.expired`)} value={formatPoints(tot.expired)} />
                  <Fact label={t(`${k}.taken.reversed`)} value={formatPoints(tot.reversed)} />
                  <Fact label={t(`${k}.taken.takenBack`)} value={formatPoints(tot.taken_back)} />
                </dl>
              </section>
            </div>
          ) : (
            <EmptyState>{t(`${k}.emptyPeriod`)}</EmptyState>
          )}

          <ReportTable
            title={t(`${k}.byBranch.title`)}
            columns={branchCols}
            rows={report.rows}
            rowKey={(r) => r.id}
            total={
              report.rows.length > 1
                ? [
                    t("campaignReports.common.totalRow"),
                    formatPoints(tot.issued),
                    formatPoints(tot.redeemed),
                    formatPoints(tot.expired),
                    formatPoints(tot.reversed),
                    formatPoints(tot.balance),
                  ]
                : undefined
            }
          />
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
