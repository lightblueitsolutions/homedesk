import type { ModuleRegistry } from "@/core/nav/types";

// AI connector (DL-1000 to DL-1012): one Settings row, "AI connector", for the Owner and for
// people whose role has "Connect an AI assistant". The page and the database check again.
const registry: ModuleRegistry = {
  module: "ai-connector",
  nav: [
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "settings-ai-connector",
          labelKey: "aiConnector.nav.settings",
          section: "company",
          descriptionKey: "aiConnector.nav.settingsDesc",
          href: "/settings/ai-connector",
          icon: "bolt",
          permission: "access.use_ai_connector",
        },
      ],
    },
  ],
  permissions: ["access.use_ai_connector"],
};

export default registry;
