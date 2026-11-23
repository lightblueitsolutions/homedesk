import type { ModuleRegistry } from "@/core/nav/types";

// The earnings menu (Phase 1 section 10.1). People chosen as someone's incentive approver reach the
// lines screen by its address too; the database decides what each person may see and do.
const registry: ModuleRegistry = {
  module: "earnings",
  nav: [
    {
      id: "earnings",
      labelKey: "earnings.nav.group",
      items: [
        {
          id: "earnings-lines",
          labelKey: "earnings.nav.lines",
          href: "/earnings/lines",
          icon: "check",
          permission: "earnings.approve",
        },
        {
          id: "earnings-settle",
          labelKey: "earnings.nav.settle",
          href: "/earnings/lines?settle",
          icon: "money",
          permission: "earnings.mark_settled",
        },
        {
          id: "earnings-mine",
          labelKey: "earnings.nav.mine",
          href: "/earnings/mine",
          icon: "spark",
          permission: "earnings.view_own",
        },
      ],
    },
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "earnings-rules",
          labelKey: "earnings.nav.rules",
          section: "money",
          descriptionKey: "settings.home.items.earningsRulesDesc",
          href: "/earnings/rules",
          icon: "spark",
          permission: "earnings.manage_rules",
        },
      ],
    },
  ],
  permissions: [
    "earnings.manage_rules",
    "earnings.approve",
    "earnings.mark_settled",
    "earnings.view_own",
  ],
};

export default registry;
