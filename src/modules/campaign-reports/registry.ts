import type { ModuleRegistry } from "@/core/nav/types";

// Points, offer and campaign reports (Phase 3 step 8, reports 17, 18 and 28). Three rows in the
// "Reports and history" group, for everyone with "View reports" (all reports) or that report's own
// right (standard 6.1, DL-2952); the database decides again what each person gets.
const registry: ModuleRegistry = {
  module: "campaign-reports",
  nav: [
    {
      id: "reports",
      labelKey: "shell.nav.groups.reports",
      items: [
        {
          id: "reports-points",
          labelKey: "campaignReports.nav.points",
          href: "/reports/points",
          icon: "chart",
          permission: "insights.view_reports",
          alsoPermissions: ["insights.report_points"],
        },
        {
          id: "reports-vouchers",
          labelKey: "campaignReports.nav.vouchers",
          href: "/reports/vouchers",
          icon: "chart",
          permission: "insights.view_reports",
          alsoPermissions: ["insights.report_vouchers"],
        },
        {
          id: "reports-campaigns",
          labelKey: "campaignReports.nav.campaigns",
          href: "/reports/campaigns",
          icon: "chart",
          permission: "insights.view_reports",
          alsoPermissions: ["insights.report_campaigns"],
        },
      ],
    },
  ],
  permissions: [
    "insights.view_reports",
    "insights.export_data",
    "insights.report_points",
    "insights.report_points_export",
    "insights.report_vouchers",
    "insights.report_vouchers_export",
    "insights.report_campaigns",
    "insights.report_campaigns_export",
  ],
};

export default registry;
