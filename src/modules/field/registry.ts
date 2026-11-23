import type { ModuleRegistry } from "@/core/nav/types";

// The field module adds no new permission keys: dispatch uses jobs.dispatch, field actions use the
// job's own team (Phase 1 section 8). Its one menu item, the company location-history switch,
// joins the shared Settings group (groups merge by id).
const registry: ModuleRegistry = {
  module: "field",
  nav: [
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "field-location-settings",
          labelKey: "field.history.settingsNav",
          section: "field",
          descriptionKey: "settings.home.items.locationDesc",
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
