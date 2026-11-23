import type { ModuleRegistry } from "@/core/nav/types";

// The dashboard (DL-350): in the workspace menu for people with "View dashboard" (branch managers
// and the Owner reach it too; the database decides what each person sees). Dashboard access is the
// Owner's settings screen.
const registry: ModuleRegistry = {
  module: "insights",
  nav: [
    {
      id: "workspace",
      labelKey: "shell.nav.groupWorkspace",
      items: [
        {
          id: "dashboard",
          labelKey: "insights.nav.dashboard",
          href: "/dashboard",
          icon: "chart",
          permission: "insights.view_dashboard",
        },
      ],
    },
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "settings-dashboard",
          labelKey: "insights.nav.access",
          section: "company",
          descriptionKey: "settings.home.items.dashboardDesc",
          href: "/settings/dashboard",
          icon: "chart",
          ownerOnly: true,
          // Owner only: the page and the database both check it (no permission key covers it).
        },
      ],
    },
  ],
  permissions: ["insights.view_dashboard", "insights.compare_branches"],
};

export default registry;
