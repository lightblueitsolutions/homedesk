import type { ModuleRegistry } from "@/core/nav/types";

// Membership packages and the prepaid balance (Phase 3 section 6). The packages screen sits on the
// Settings page under Customers and messages; the card on Customer 360 and the visit on the job
// sheet are added by those pages.
const registry: ModuleRegistry = {
  module: "memberships",
  nav: [
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "settings-memberships",
          labelKey: "memberships.nav.settings",
          href: "/settings/memberships",
          icon: "receipt",
          permission: "loyalty.manage_settings",
          section: "customers",
          descriptionKey: "memberships.nav.settingsDesc",
        },
      ],
    },
  ],
};

export default registry;
