import type { ModuleRegistry } from "@/core/nav/types";

// The field module adds no new permission keys: dispatch uses jobs.dispatch, field actions use the
// job's own team (Phase 1 section 8). Its one menu item is the company location-history switch.
const registry: ModuleRegistry = {
  module: "field",
  nav: [
    {
      id: "field-settings",
      labelKey: "field.history.navGroup",
      items: [
        {
          id: "field-location-settings",
          labelKey: "field.history.settingsNav",
          href: "/settings/location",
          icon: "settings",
          permission: "access.manage_settings",
        },
      ],
    },
  ],
  permissions: [],
};

export default registry;
