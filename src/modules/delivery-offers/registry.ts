import type { ModuleRegistry } from "@/core/nav/types";

// Free delivery, urgent surcharge and late-delivery compensation (Phase 3 section 8). One settings
// screen on the Settings page under Orders; the rest lives on the job sheet, first entry, the queue
// and Customer 360.
const registry: ModuleRegistry = {
  module: "delivery-offers",
  nav: [
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "settings-delivery-offers",
          labelKey: "deliveryOffers.nav.settings",
          href: "/settings/delivery-offers",
          icon: "clock",
          permission: "loyalty.manage_settings",
          section: "orders",
          descriptionKey: "deliveryOffers.nav.settingsDesc",
        },
      ],
    },
  ],
};

export default registry;
