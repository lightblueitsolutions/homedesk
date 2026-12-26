import type { ModuleRegistry } from "@/core/nav/types";

// Points, offer and campaign reports (Phase 3 step 8, reports 17, 18 and 28). They are opened from the
// one Reports page (src/modules/reports), so they have no menu rows of their own (DL-5846).
const registry: ModuleRegistry = {
  module: "campaign-reports",
  nav: [],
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
