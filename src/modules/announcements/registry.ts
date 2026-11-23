import type { ModuleRegistry } from "@/core/nav/types";

// Announcements (Phase 3 section 11). One menu row for everyone: staff read what is addressed to
// them there, and anyone who may send announcements also gets the form and the read lists (the
// database decides again what each person gets).
const registry: ModuleRegistry = {
  module: "announcements",
  nav: [
    {
      id: "jobs",
      labelKey: "jobs.nav.group",
      items: [
        {
          id: "announcements",
          labelKey: "announcements.nav.title",
          href: "/announcements",
          icon: "bell",
        },
      ],
    },
  ],
};

export default registry;
