import type { ModuleRegistry } from "@/core/nav/types";

const registry: ModuleRegistry = {
  module: "settings",
  nav: [
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "settings-workspaces",
          labelKey: "settings.nav.workspaces",
          href: "/settings/workspaces",
          icon: "grid",
          permission: "access.manage_settings",
        },
        {
          id: "settings-stages",
          labelKey: "settings.nav.stages",
          href: "/settings/stages",
          icon: "orders",
          permission: "access.manage_settings",
        },
        {
          id: "settings-custom-fields",
          labelKey: "settings.nav.customFields",
          href: "/settings/custom-fields",
          icon: "settings",
          permission: "access.manage_settings",
        },
        {
          id: "settings-uploads",
          labelKey: "settings.nav.uploads",
          href: "/settings/uploads",
          icon: "package",
          permission: "access.manage_settings",
        },
        {
          id: "settings-quick-entry",
          labelKey: "settings.nav.quickEntry",
          href: "/settings/quick-entry",
          icon: "bolt",
          permission: "access.manage_settings",
        },
        {
          id: "settings-transport",
          labelKey: "settings.nav.transport",
          href: "/settings/transport",
          icon: "truck",
          permission: "access.manage_settings",
        },
        {
          id: "settings-vehicles",
          labelKey: "settings.nav.vehicles",
          href: "/settings/vehicles",
          icon: "truck",
          permission: "field.manage_vehicles",
        },
        {
          id: "settings-drivers",
          labelKey: "settings.nav.drivers",
          href: "/settings/external-drivers",
          icon: "users",
          permission: "field.manage_vehicles",
        },
        {
          id: "settings-templates",
          labelKey: "settings.nav.templates",
          href: "/settings/message-templates",
          icon: "receipt",
          permission: "access.manage_settings",
        },
      ],
    },
  ],
  permissions: ["access.manage_settings", "field.manage_vehicles"],
};

export default registry;
