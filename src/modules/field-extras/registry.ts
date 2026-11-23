import type { ModuleRegistry } from "@/core/nav/types";

// Field extras (Phase 3 section 12). The pin code list sits on the branch page, the photo checklist
// is one settings screen, route batches is one screen in the day's work for people who dispatch,
// and the staff picture is on the person's own page. No new permission keys.
const registry: ModuleRegistry = {
  module: "field-extras",
  nav: [
    {
      id: "jobs",
      labelKey: "jobs.nav.group",
      items: [
        {
          id: "field-batches",
          labelKey: "fieldExtras.batches.nav",
          href: "/jobs/batches",
          icon: "truck",
          permission: "jobs.dispatch",
        },
      ],
    },
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "settings-photo-checklist",
          labelKey: "fieldExtras.checklist.navSettings",
          section: "field",
          descriptionKey: "fieldExtras.checklist.navDesc",
          href: "/settings/photo-checklist",
          icon: "settings",
          permission: "access.manage_settings",
        },
      ],
    },
  ],
};

export default registry;
