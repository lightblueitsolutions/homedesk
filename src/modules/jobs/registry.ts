import type { ModuleRegistry } from "@/core/nav/types";

const registry: ModuleRegistry = {
  module: "jobs",
  nav: [
    {
      id: "jobs",
      labelKey: "jobs.nav.group",
      items: [
        {
          id: "jobs-home",
          labelKey: "jobs.nav.home",
          href: "/jobs",
          icon: "orders",
          permission: "jobs.view_queue",
        },
        {
          id: "jobs-new",
          labelKey: "jobs.nav.new",
          href: "/jobs/new",
          icon: "plus",
          permission: "jobs.create_first_entry",
        },
        {
          id: "jobs-recycle-bin",
          labelKey: "jobs.nav.recycleBin",
          href: "/jobs/recycle-bin",
          icon: "receipt",
          permission: "jobs.restore_recycle_bin",
        },
      ],
    },
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "jobs-settings",
          labelKey: "jobs.nav.settings",
          section: "orders",
          descriptionKey: "settings.home.items.jobsDesc",
          href: "/settings/jobs",
          icon: "settings",
          permission: "access.manage_settings",
        },
      ],
    },
  ],
  permissions: [
    "jobs.create_first_entry",
    "jobs.view_queue",
    "jobs.move_stage",
    "jobs.approve_verification",
    "jobs.dispatch",
    "jobs.cancel",
    "jobs.approve_cancellation",
    "jobs.edit_completed",
    "jobs.restore_recycle_bin",
  ],
};

export default registry;
