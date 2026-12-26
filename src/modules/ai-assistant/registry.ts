import type { ModuleRegistry } from "@/core/nav/types";

// AI Assistant (standard 6.1 §22): one Rule Settings screen, General, "AI Assistant", for the
// Super Admin only: every connection, Disconnect all and everyone's AI Activity. Which roles may
// use an AI assistant is the one "AI assistant (MCP)" setting on each role in Role Master; there is
// no company switch and no AI permission key. The page and the database check again. The
// person's own AI Assistant page sits in the user menu, not here (§22.6).
const registry: ModuleRegistry = {
  module: "ai-assistant",
  nav: [
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "settings-ai-assistant",
          labelKey: "aiAssistant.nav.settings",
          section: "company",
          descriptionKey: "aiAssistant.nav.settingsDesc",
          href: "/settings/ai-assistant",
          icon: "bolt",
          ownerOnly: true,
        },
      ],
    },
  ],
  permissions: [],
};

export default registry;
