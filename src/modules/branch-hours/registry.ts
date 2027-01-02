import type { ModuleRegistry } from "@/core/nav/types";

// Opening hours are on the page of each location; only the holidays of the whole company have a
// page of their own, under Settings (standard 8.11, DL-5868).
const registry: ModuleRegistry = {
  module: "branch-hours",
  nav: [
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "settings-holidays",
          labelKey: "branchHours.company.nav",
          href: "/settings/holidays",
          icon: "calendar",
          section: "company",
          descriptionKey: "branchHours.company.navDesc",
          permission: "access.manage_settings",
        },
      ],
    },
  ],
};

export default registry;
