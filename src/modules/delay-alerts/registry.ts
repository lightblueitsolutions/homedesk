import type { ModuleRegistry } from "@/core/nav/types";

// Delay alerts (Phase 2 section 10): one settings screen. The alerts themselves are sent by the
// database every minute and arrive in the bell (and as a push).
const registry: ModuleRegistry = {
  module: "delay-alerts",
  nav: [
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "settings-delay-alerts",
          labelKey: "delayAlerts.nav",
          href: "/settings/delay-alerts",
          icon: "clock",
          permission: "access.manage_settings",
        },
      ],
    },
  ],
};

export default registry;
