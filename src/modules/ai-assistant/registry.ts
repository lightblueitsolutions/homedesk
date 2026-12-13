import type { ModuleRegistry } from "@/core/nav/types";

// AI Assistant (standard 6.1 §22.4): one Rule Settings screen, General, "AI Assistant", for those
// whose role has ai_assistant.view (the Owner always). The page and the database check again.
// The person's own AI Assistant page sits in the user menu, not here (§22.6).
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
          permission: "ai_assistant.view",
        },
      ],
    },
  ],
  permissions: ["ai_assistant.view", "ai_assistant.manage"],
};

export default registry;
