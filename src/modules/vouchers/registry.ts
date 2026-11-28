import type { ModuleRegistry } from "@/core/nav/types";

// Vouchers, coupons, flash sales and VIP (Phase 3 section 5). The settings screen sits on the
// Settings page under Customers and messages; the job card and the VIP card are added by those pages.
const registry: ModuleRegistry = {
  module: "vouchers",
  nav: [
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "settings-vouchers",
          labelKey: "vouchers.nav.settings",
          href: "/settings/vouchers",
          icon: "receipt",
          permission: "loyalty.manage_vouchers",
          section: "customers",
          descriptionKey: "vouchers.nav.settingsDesc",
        },
      ],
    },
  ],
};

export default registry;
