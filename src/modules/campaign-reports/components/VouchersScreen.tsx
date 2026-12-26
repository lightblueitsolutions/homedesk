import { Badge, PageHeader, StatTile } from "@/core/ui";
import { t } from "@/core/i18n";
import {
  groupByType,
  kindLabel,
  pageOf,
  reportHref,
  type ReportFilters,
  type VoucherBranchRow,
  type VoucherRow,
  type VouchersReport,
} from "../model";
import {
  DownloadButton,
  EmptyState,
  ListPager,
  ReportFilterBar,
  ReportTable,
  ReportTabs,
  type ReportColumn,
} from "./ReportParts";
import type { Formats } from "@/core/regional/bound";

/**
 * Report 18: voucher, coupon and flash-sale usage (DL-1490, DL-1493). The discount itself is given
 * in the company's billing software; HomeDesk shows what it recorded. No customer is named.
 */
export function VouchersScreen({
  report,
  filters,
  formats,
}: {
  report: VouchersReport;
  filters: ReportFilters;
  formats: Formats;
}) {
  const k = "campaignReports.vouchers";
  const fmt = (v: number) => formats.money(v, report.currency);
  const tot = report.totals;
  const today = report.today;
  const list = pageOf(report.rows, filters.page);

  const status = (r: VoucherRow) =>
    !r.is_active ? (
      <Badge tone="neutral">{t(`${k}.table.off`)}</Badge>
    ) : r.valid_to.slice(0, 10) < today ? (
      <Badge tone="neutral">{t(`${k}.table.ended`)}</Badge>
    ) : (
      <Badge tone="brand">{t(`${k}.table.running`)}</Badge>
    );

  const cols: ReportColumn<VoucherRow>[] = [
    { key: "name", header: t(`${k}.table.name`), cell: (r) => r.name },
    { key: "kind", header: t(`${k}.table.kind`), cell: (r) => kindLabel(r.kind) },
    { key: "status", header: t(`${k}.table.status`), cell: status },
    {
      key: "uses",
      header: t(`${k}.table.uses`),
      numeric: true,
      cell: (r) => formats.count(r.uses),
    },
    {
      key: "released",
      header: t(`${k}.table.released`),
      numeric: true,
      cell: (r) => formats.count(r.released),
    },
    {
      key: "net",
      header: t(`${k}.table.netUses`),
      numeric: true,
      cell: (r) => formats.count(r.net_uses),
    },
    {
      key: "discount",
      header: t(`${k}.table.discount`),
      numeric: true,
      cell: (r) => fmt(r.discount),
    },
    {
      key: "customers",
      header: t(`${k}.table.customers`),
      numeric: true,
      cell: (r) => formats.count(r.customers),
    },
    { key: "sales", header: t(`${k}.table.sales`), numeric: true, cell: (r) => fmt(r.sales) },
    {
      key: "budget",
      header: t(`${k}.table.budget`),
      numeric: true,
      cell: (r) => (r.budget_amount === null ? t(`${k}.noBudget`) : fmt(r.budget_amount)),
    },
    {
      key: "toDate",
      header: t(`${k}.table.toDate`),
      numeric: true,
      cell: (r) => fmt(r.discount_to_date),
    },
    {
      key: "codes",
      header: t(`${k}.table.codes`),
      numeric: true,
      cell: (r) =>
        r.codes_made === null
          ? t(`${k}.noCodes`)
          : t(`${k}.codesOf`, { used: r.codes_used ?? 0, made: r.codes_made }),
    },
  ];
  const branchCols: ReportColumn<VoucherBranchRow>[] = [
    { key: "name", header: t(`${k}.byBranch.name`), cell: (r) => r.name },
    {
      key: "net",
      header: t(`${k}.byBranch.netUses`),
      numeric: true,
      cell: (r) => formats.count(r.net_uses),
    },
    {
      key: "discount",
      header: t(`${k}.byBranch.discount`),
      numeric: true,
      cell: (r) => fmt(r.discount),
    },
    { key: "sales", header: t(`${k}.byBranch.sales`), numeric: true, cell: (r) => fmt(r.sales) },
  ];

  return (
    <div className="app-stack cr">
      <PageHeader
        title={t(`${k}.title`)}
        breadcrumbs={[t("campaignReports.common.breadcrumb")]}
        actions={<DownloadButton report={report} reportKey="vouchers" />}
        tabs={<ReportTabs current="vouchers" filters={filters} />}
      />
      <ReportFilterBar
        report={report}
        path="/reports/vouchers"
        filters={filters}
        formats={formats}
      />

      {!report.has_data ? (
        <EmptyState>{t(`${k}.empty`)}</EmptyState>
      ) : (
        <>
          <div className="cr-tiles">
            <StatTile
              label={t(`${k}.tiles.netUses`)}
              value={formats.count(tot.net_uses)}
              caption={t(`${k}.tileCaptions.netUses`)}
            />
            <StatTile
              label={t(`${k}.tiles.discount`)}
              value={fmt(tot.discount)}
              caption={t(`${k}.tileCaptions.discount`)}
            />
            <StatTile
              label={t(`${k}.tiles.customers`)}
              value={formats.count(tot.customers)}
              caption={t(`${k}.tileCaptions.customers`)}
            />
            <StatTile
              label={t(`${k}.tiles.sales`)}
              value={fmt(tot.sales)}
              caption={t(`${k}.tileCaptions.sales`)}
            />
          </div>
          <ReportTable
            title={t(`${k}.table.title`)}
            columns={cols}
            rows={list.rows}
            rowKey={(r) => r.id}
            empty={t(`${k}.emptyPeriod`)}
            wide
          />
          <ListPager
            list={list}
            href={(page) => reportHref("/reports/vouchers", { ...filters, page })}
            formats={formats}
          />
          {report.can_compare
            ? groupByType(report.by_branch).map((g, _i, all) => (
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
          <p className="cr-muted">{t(`${k}.note`)}</p>
        </>
      )}
    </div>
  );
}
