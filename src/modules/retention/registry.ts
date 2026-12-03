import type { ModuleRegistry } from "@/core/nav/types";

// Retention clean-up (Phase 3 section 16): one Owner-only settings screen. The clean-up itself runs
// in the database every night.
const registry: ModuleRegistry = {
  module: "retention",
  nav: [
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "settings-retention",
          labelKey: "retention.nav",
          href: "/settings/retention",
          icon: "clock",
          section: "company",
          descriptionKey: "retention.navDesc",
          // Owner only: deleting the company's old records is the Owner's call (DL-1704).
          ownerOnly: true,
        },
      ],
    },
  ],
};

export default registry;
