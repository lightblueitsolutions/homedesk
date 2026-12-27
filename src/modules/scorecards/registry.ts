import type { ModuleRegistry } from "@/core/nav/types";

// Scorecards (Phase 2 section 9). Everyone has a card of their own, so the menu row has no
// permission; the page and the database decide whose cards a person sees. The weights and the
// leaderboard switch are the Owner's.
const registry: ModuleRegistry = {
  module: "scorecards",
  nav: [
    {
      id: "reports",
      labelKey: "shell.nav.groups.reports",
      items: [{ id: "scorecards", labelKey: "scorecards.nav", href: "/scorecards", icon: "spark" }],
    },
    {
      id: "settings",
      labelKey: "settings.nav.group",
      items: [
        {
          id: "settings-scorecards",
          labelKey: "scorecards.settings.nav",
          href: "/settings/scorecards",
          icon: "spark",
          section: "company",
          descriptionKey: "scorecards.settings.navDesc",
          ownerOnly: true,
        },
      ],
    },
  ],
};

export default registry;
