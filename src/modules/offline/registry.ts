import type { ModuleRegistry } from "@/core/nav/types";

// Offline mode (Phase 3 section 15; DL-1570 to DL-1589). The company switch sits on the Settings
// page with the field settings; the conflict log is a desk screen under Reports and history. The
// field screens' offline bar lives in the field layout, not in the menu.
const registry: ModuleRegistry = {
  module: "offline",
  nav: [
    {
      id: "offline",
      labelKey: "offline.conflicts.nav",
      items: [
        {
          id: "offline-changes",
          labelKey: "offline.conflicts.nav",
          href: "/offline-changes",
          icon: "history",
          permission: "jobs.view_queue",
        },
      ],
    },
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "settings-offline-mode",
          labelKey: "offline.settings.nav",
          href: "/settings/offline-mode",
          icon: "settings",
          permission: "access.manage_settings",
          section: "field",
          descriptionKey: "offline.settings.description",
        },
      ],
    },
  ],
  permissions: [],
};

export default registry;
