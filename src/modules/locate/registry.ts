import type { ModuleRegistry } from "@/core/nav/types";

// Customer location by link (DL-1200 to DL-1212). No new permission keys: sending a link and
// changing the point follow the order's own rules (who may change the order), the public page needs
// none, and the company switch is the Owner's. Its one screen is a setting in the shared Settings
// page (groups merge by id); the left menu is unchanged.
const registry: ModuleRegistry = {
  module: "locate",
  nav: [
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "locate-settings",
          labelKey: "locate.settings.nav",
          section: "customers",
          descriptionKey: "locate.settings.navDesc",
          href: "/settings/location-link",
          icon: "settings",
          permission: "access.manage_settings",
        },
      ],
    },
  ],
  permissions: [],
};

export default registry;
