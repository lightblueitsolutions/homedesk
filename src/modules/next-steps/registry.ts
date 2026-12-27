import type { ModuleRegistry } from "@/core/nav/types";

// The next-step helper (Phase 2 section 6). It shows on orders and recurring orders; only its
// rules have a page of their own, under Settings, for the Owner.
const registry: ModuleRegistry = {
  module: "next-steps",
  nav: [
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "settings-next-steps",
          labelKey: "nextSteps.settings.nav",
          href: "/settings/next-steps",
          icon: "spark",
          section: "orders",
          descriptionKey: "nextSteps.settings.navDesc",
          ownerOnly: true,
        },
      ],
    },
  ],
};

export default registry;
