import type { ModuleRegistry } from "@/core/nav/types";

// Complaints, redo visits and escalation (Phase 3 section 10): the complaint list (with its new and
// detail screens) in the Customers group of the left menu, and one settings screen. A redo visit is
// made from a job sheet, so it needs no menu row. Permission keys are checked again on every page
// and in the database.
const registry: ModuleRegistry = {
  module: "complaints",
  nav: [
    {
      id: "customers",
      labelKey: "customers.nav.group",
      items: [
        {
          id: "complaints-list",
          labelKey: "complaints.nav.list",
          href: "/complaints",
          icon: "bolt",
          permission: "jobs.manage_complaints",
        },
      ],
    },
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "complaints-settings",
          labelKey: "complaints.nav.settings",
          section: "orders",
          descriptionKey: "settings.home.items.complaintsDesc",
          href: "/settings/complaints",
          icon: "check",
          permission: "access.manage_settings",
        },
      ],
    },
  ],
  permissions: ["jobs.manage_complaints"],
};

export default registry;
