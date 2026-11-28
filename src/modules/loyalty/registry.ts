import type { ModuleRegistry } from "@/core/nav/types";

// Loyalty points (Phase 3 section 4). The settings screen sits on the Settings page under Customers
// and messages; the card on Customer 360 and the job sheet are added by those pages.
const registry: ModuleRegistry = {
  module: "loyalty",
  nav: [
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "settings-loyalty",
          labelKey: "loyalty.nav.settings",
          href: "/settings/loyalty",
          icon: "receipt",
          permission: "loyalty.manage_settings",
          section: "customers",
          descriptionKey: "loyalty.nav.settingsDesc",
        },
      ],
    },
  ],
};

export default registry;
