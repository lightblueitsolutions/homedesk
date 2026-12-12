import type { ModuleRegistry } from "@/core/nav/types";

const registry: ModuleRegistry = {
  module: "messaging",
  nav: [
    {
      id: "jobs",
      labelKey: "jobs.nav.group",
      items: [
        {
          id: "messaging-ratings",
          labelKey: "messaging.nav.ratings",
          href: "/ratings",
          icon: "spark",
          permission: "messaging.view_ratings",
        },
      ],
    },
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "messaging-settings",
          labelKey: "messaging.nav.settings",
          section: "customers",
          descriptionKey: "settings.home.items.messagesDesc",
          href: "/settings/messages",
          icon: "settings",
          permission: "access.manage_settings",
        },
        {
          id: "settings-notifications",
          labelKey: "messaging.nav.channels",
          section: "company",
          descriptionKey: "messaging.channels.description",
          href: "/settings/notifications",
          icon: "bell",
          permission: "access.manage_settings",
        },
        {
          id: "messaging-lead-sound",
          labelKey: "messaging.nav.leadSound",
          section: "orders",
          descriptionKey: "settings.home.items.leadSoundDesc",
          href: "/settings/lead-sound",
          icon: "bell",
          permission: "access.manage_settings",
        },
      ],
    },
  ],
  permissions: ["messaging.view_ratings"],
};

export default registry;
