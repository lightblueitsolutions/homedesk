import type { ModuleRegistry } from "@/core/nav/types";

// The one Reports page (M5), for everyone with "View reports", "View money reports" or the
// View key of one report. The database decides which reports each person finds there.
const registry: ModuleRegistry = {
  module: "reports",
  nav: [
    {
      id: "reports",
      labelKey: "shell.nav.groups.reports",
      items: [
        {
          id: "reports",
          labelKey: "reports.nav",
          href: "/reports",
          icon: "chart",
          permission: "insights.view_reports",
          alsoPermissions: [
            "insights.view_money_reports",
            "reports.points.view",
            "reports.vouchers.view",
            "reports.campaigns.view",
          ],
        },
      ],
    },
  ],
  permissions: [
    "insights.view_reports",
    "insights.view_money_reports",
    "insights.export_data",
    "insights.compare_branches",
  ],
};

export default registry;
