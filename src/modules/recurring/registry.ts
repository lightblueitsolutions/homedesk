import type { ModuleRegistry } from "@/core/nav/types";

// Recurring orders (Phase 2 section 5): the list with the calls to make. The longest time is set on
// the orders settings screen. The module switch "recurring_orders" takes the menu row and the pages
// away (core/nav/modules.ts); permission keys are checked again on every page and in the database.
const registry: ModuleRegistry = {
  module: "recurring",
  nav: [
    {
      id: "jobs",
      labelKey: "jobs.nav.group",
      items: [
        {
          id: "recurring-list",
          labelKey: "recurring.nav.list",
          href: "/recurring",
          icon: "clock",
          permission: "jobs.manage_recurring",
          alsoPermissions: ["jobs.view_queue"],
        },
      ],
    },
  ],
  permissions: ["jobs.manage_recurring"],
};

export default registry;
