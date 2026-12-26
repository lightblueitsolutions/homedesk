import type { ReactNode } from "react";
import { PageHeader, StatTile } from "@/core/ui";
import { t } from "@/core/i18n";
import {
  kindLabel,
  pageOf,
  reportHref,
  type CampaignsReport,
  type LeadCampaignRow,
  type OfferResultRow,
  type ReportFilters,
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
 * Report 28: campaign results (DL-1490, DL-1494): offers, lead campaigns and referrals, each on its
 * own, each with its own empty state when the step that fills it has not run yet.
 */
export function CampaignsScreen({
  report,
  filters,
  formats,
}: {
  report: CampaignsReport;
  filters: ReportFilters;
  formats: Formats;
}) {
  const k = "campaignReports.campaigns";
  const fmt = (v: number) => formats.money(v, report.currency);
  const ref = report.referrals;
  const offers = pageOf(report.offers.rows, filters.page);
  const leads = pageOf(report.lead_campaigns.rows, filters.leadPage);

  const offerCols: ReportColumn<OfferResultRow>[] = [
    { key: "name", header: t(`${k}.offers.name`), cell: (r) => r.name },
    { key: "kind", header: t(`${k}.offers.kind`), cell: (r) => kindLabel(r.kind) },
    {
      key: "net",
      header: t(`${k}.offers.netUses`),
      numeric: true,
      cell: (r) => formats.count(r.net_uses),
    },
    {
      key: "customers",
      header: t(`${k}.offers.customers`),
      numeric: true,
      cell: (r) => formats.count(r.customers),
    },
    { key: "sales", header: t(`${k}.offers.sales`), numeric: true, cell: (r) => fmt(r.sales) },
    {
      key: "discount",
      header: t(`${k}.offers.discount`),
      numeric: true,
      cell: (r) => fmt(r.discount),
    },
    {
      key: "share",
      header: t(`${k}.offers.discountPercent`),
      numeric: true,
      cell: (r) =>
        r.discount_percent === null
          ? t(`${k}.offers.noShare`)
          : t(`${k}.offers.share`, { percent: r.discount_percent }),
    },
  ];
  const leadCols: ReportColumn<LeadCampaignRow>[] = [
    { key: "name", header: t(`${k}.leads.name`), cell: (r) => r.name },
    {
      key: "leads",
      header: t(`${k}.leads.leads`),
      numeric: true,
      cell: (r) => formats.count(r.leads),
    },
    {
      key: "converted",
      header: t(`${k}.leads.converted`),
      numeric: true,
      cell: (r) => formats.count(r.converted),
    },
    {
      key: "open",
      header: t(`${k}.leads.open`),
      numeric: true,
      cell: (r) => formats.count(r.open),
    },
    {
      key: "closed",
      header: t(`${k}.leads.closed`),
      numeric: true,
      cell: (r) => formats.count(r.closed),
    },
    {
      key: "rate",
      header: t(`${k}.leads.rate`),
      numeric: true,
      cell: (r) =>
        r.conversion_percent === null
          ? ""
          : t(`${k}.leads.percent`, { percent: r.conversion_percent }),
    },
    { key: "sales", header: t(`${k}.leads.sales`), numeric: true, cell: (r) => fmt(r.sales) },
  ];

  return (
    <div className="app-stack cr">
      <PageHeader
        title={t(`${k}.title`)}
        breadcrumbs={[t("campaignReports.common.breadcrumb")]}
        actions={<DownloadButton report={report} reportKey="campaigns" />}
        tabs={<ReportTabs current="campaigns" filters={filters} />}
      />
      <ReportFilterBar
        report={report}
        path="/reports/campaigns"
        filters={filters}
        formats={formats}
      />
      <p className="cr-muted">{t(`${k}.intro`)}</p>

      {report.offers.has_data ? (
        <ReportTable
          title={t(`${k}.offers.title`)}
          columns={offerCols}
          rows={offers.rows}
          rowKey={(r) => r.id}
          empty={t(`${k}.offers.emptyPeriod`)}
          total={
            report.offers.rows.length > 1
              ? [
                  t("campaignReports.common.totalRow"),
                  "",
                  formats.count(report.offers.totals.net_uses),
                  "",
                  fmt(report.offers.totals.sales),
                  fmt(report.offers.totals.discount),
                  "",
                ]
              : undefined
          }
        />
      ) : (
        <Section title={t(`${k}.offers.title`)}>
          <EmptyState>{t(`${k}.offers.empty`)}</EmptyState>
        </Section>
      )}

      <ListPager
        list={offers}
        href={(page) => reportHref("/reports/campaigns", { ...filters, page })}
        formats={formats}
      />

      {report.lead_campaigns.has_data ? (
        <ReportTable
          title={t(`${k}.leads.title`)}
          columns={leadCols}
          rows={leads.rows}
          rowKey={(r) => r.name}
          empty={t(`${k}.leads.emptyPeriod`)}
          total={
            report.lead_campaigns.rows.length > 1
              ? [
                  t("campaignReports.common.totalRow"),
                  formats.count(report.lead_campaigns.totals.leads),
                  formats.count(report.lead_campaigns.totals.converted),
                  "",
                  "",
                  "",
                  fmt(report.lead_campaigns.totals.sales),
                ]
              : undefined
          }
        />
      ) : (
        <Section title={t(`${k}.leads.title`)}>
          <EmptyState>{t(`${k}.leads.empty`)}</EmptyState>
        </Section>
      )}

      <ListPager
        list={leads}
        href={(leadPage) => reportHref("/reports/campaigns", { ...filters, leadPage })}
        formats={formats}
      />

      <Section title={t(`${k}.referrals.title`)}>
        {!ref.has_data ? (
          <EmptyState>{t(`${k}.referrals.empty`)}</EmptyState>
        ) : ref.total === 0 && ref.reward_points === 0 ? (
          <EmptyState>{t(`${k}.referrals.emptyPeriod`)}</EmptyState>
        ) : (
          <div className="cr-tiles">
            <StatTile label={t(`${k}.referrals.total`)} value={formats.count(ref.total)} />
            <StatTile label={t(`${k}.referrals.waiting`)} value={formats.count(ref.waiting)} />
            <StatTile label={t(`${k}.referrals.rewarded`)} value={formats.count(ref.rewarded)} />
            <StatTile label={t(`${k}.referrals.cancelled`)} value={formats.count(ref.cancelled)} />
            <StatTile
              label={t(`${k}.referrals.fromCustomers`)}
              value={formats.count(ref.from_customers)}
            />
            <StatTile
              label={t(`${k}.referrals.fromPromoters`)}
              value={formats.count(ref.from_promoters)}
            />
            <StatTile label={t(`${k}.referrals.sales`)} value={fmt(ref.sales)} />
            <StatTile
              label={t(`${k}.referrals.rewardPoints`)}
              value={formats.points(ref.reward_points)}
            />
          </div>
        )}
      </Section>
      <p className="cr-muted">{t(`${k}.note`)}</p>
    </div>
  );
}

function Section({ title, children }: { title: string; children: ReactNode }) {
  return (
    <section className="cr-panel">
      <h2 className="cr-panel__title">{title}</h2>
      {children}
    </section>
  );
}
