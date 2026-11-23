import type { ModuleRegistry } from "@/core/nav/types";

// Incentive calculator (DL-1100 to DL-1110). The screen sits with the earnings screens; the
// company switch sits on the Settings page with the other money settings. The database decides
// which plans each person sees; the menu only hides what their role cannot open.
const registry: ModuleRegistry = {
  module: "incentiveCalculator",
  nav: [
    {
      id: "earnings",
      labelKey: "earnings.nav.group",
      items: [
        {
          id: "earnings-calculator",
          labelKey: "incentiveCalculator.nav.calculator",
          href: "/earnings/calculator",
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
          id: "settings-incentive-calculator",
          labelKey: "incentiveCalculator.nav.settings",
          href: "/settings/incentive-calculator",
          icon: "settings",
          permission: "earnings.manage_rules",
          section: "money",
          descriptionKey: "incentiveCalculator.settings.description",
        },
      ],
    },
  ],
  permissions: [],
};

export default registry;
