import type { ModuleRegistry } from "@/core/nav/types";

// SMS credits (Phase 3 section 3). The Owner's read-only credits page sits with the settings
// screens, on the Settings page under Customers and messages, for the Owner only (the database
// decides again what it shows).
const registry: ModuleRegistry = {
  module: "sms",
  nav: [
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "settings-sms",
          labelKey: "sms.nav.settings",
          href: "/settings/sms",
          icon: "receipt",
          ownerOnly: true,
          section: "customers",
          descriptionKey: "sms.nav.settingsDesc",
        },
      ],
    },
  ],
};

export default registry;
