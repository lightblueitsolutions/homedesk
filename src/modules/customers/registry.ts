import type { ModuleRegistry } from "@/core/nav/types";

const registry: ModuleRegistry = {
  module: "customers",
  nav: [
    {
      id: "customers",
      labelKey: "customers.nav.group",
      items: [
        {
          id: "customers-directory",
          labelKey: "customers.nav.directory",
          href: "/customers",
          icon: "users",
          permission: "customers.view",
        },
        {
          id: "customers-import",
          labelKey: "customers.nav.import",
          href: "/customers/import",
          icon: "arrowUp",
          permission: "customers.import",
        },
      ],
    },
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "customers-flags",
          labelKey: "customers.nav.flags",
          section: "customers",
          descriptionKey: "settings.home.items.flagsDesc",
          href: "/customers/flags",
          icon: "alert",
          permission: "access.manage_settings",
        },
      ],
    },
  ],
  permissions: [
    "customers.view",
    "customers.edit",
    "customers.remove_flag",
    "customers.change_mobile",
    "customers.merge",
    "customers.anonymise",
    "customers.import",
  ],
};

export default registry;
