import type { ModuleRegistry } from "@/core/nav/types";

// Bill matching (Phase 2 section 11.4): in the money menu for people with "Upload bills for
// matching". The database checks the right and the locations again on every read and save.
const registry: ModuleRegistry = {
  module: "matching",
  nav: [
    {
      id: "money",
      labelKey: "money.nav.group",
      items: [
        {
          id: "money-matching",
          labelKey: "matching.nav",
          href: "/money/matching",
          icon: "receipt",
          permission: "insights.reconciliation_upload",
        },
      ],
    },
  ],
  permissions: ["insights.reconciliation_upload"],
};

export default registry;
