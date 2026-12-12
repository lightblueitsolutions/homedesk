import type { ModuleRegistry } from "@/core/nav/types";

// Points, offer and campaign reports (Phase 3 step 8, reports 17, 18 and 28). Three rows in the
// "Reports and history" group, for everyone with "View reports" (all reports) or the report's own
// View key (standard 6.1, DL-3204); the database decides again what each person gets.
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
          alsoPermissions: ["reports.points.view"],
        },
        {
          id: "reports-vouchers",
          labelKey: "campaignReports.nav.vouchers",
          href: "/reports/vouchers",
          icon: "chart",
          permission: "insights.view_reports",
          alsoPermissions: ["reports.vouchers.view"],
        },
        {
          id: "reports-campaigns",
          labelKey: "campaignReports.nav.campaigns",
          href: "/reports/campaigns",
          icon: "chart",
          permission: "insights.view_reports",
          alsoPermissions: ["reports.campaigns.view"],
        },
      ],
    },
  ],
  permissions: [
    "insights.view_reports",
    "insights.export_data",
    "reports.points.view",
    "reports.points.export",
    "reports.vouchers.view",
    "reports.vouchers.export",
    "reports.campaigns.view",
    "reports.campaigns.export",
  ],
};

export default registry;
