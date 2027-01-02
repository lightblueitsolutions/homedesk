import { t } from "@/core/i18n";
import { withoutOffModules } from "@/core/nav/modules";
import { RAIL_ICON } from "@/core/nav/rail";
import { railGroups, settingsItems, type MenuAccess } from "@/core/nav/visible";
import { moduleRegistries } from "@/modules/registry.generated";

/** The menu row that the big "New first entry" button replaces. */
const NEW_ENTRY_ID = "jobs-new";

export interface StaffMenuItem {
  id: string;
  label: string;
  href: string;
  /** A name for railIcon (rail-icons.tsx). */
  icon: string;
}

/** One person's left menu, ready to draw. */
export interface StaffMenu {
  groups: { id: string; label: string; items: StaffMenuItem[] }[];
  /** Where the big "New first entry" button goes; null for a person who may not make one. */
  create: string | null;
  /** The Settings screens the person may open that have an address outside /settings. */
  settingsElsewhere: string[];
}

/**
 * Builds the left menu of one person on the server (DL-6240). The lists of all screens, groups and
 * rights stay there: the browser gets only this person's own rows, with their names.
 */
export function staffMenu({
  access = "all",
  modulesOff = [],
  labelVars,
}: {
  /** What the person may open: the menu hides the rest (the server still checks every page). */
  access?: MenuAccess;
  /** Modules that are off in the company's plan: their rows are hidden (Phase 4 section 6.4). */
  modulesOff?: readonly string[];
  /** Fills tenant words in menu labels, e.g. {plural} = "Clients". */
  labelVars?: Record<string, string>;
} = {}): StaffMenu {
  const all = withoutOffModules(
    moduleRegistries.flatMap((r) => r.nav),
    modulesOff,
  );
  const built = railGroups(all, access);
  const settings = settingsItems(all, access).map((i) => i.href.split("?")[0]!);
  return {
    groups: built
      .map((g) => ({
        id: g.id,
        label: t(g.labelKey, labelVars),
        items: g.items
          .filter((i) => i.id !== NEW_ENTRY_ID)
          .map((i) => ({
            id: i.id,
            label: t(i.labelKey, labelVars),
            href: i.href,
            icon: RAIL_ICON[i.id] ?? i.icon,
          })),
      }))
      .filter((g) => g.items.length > 0),
    create: built.flatMap((g) => g.items).find((i) => i.id === NEW_ENTRY_ID)?.href ?? null,
    settingsElsewhere: [
      ...new Set(settings.filter((h) => h !== "/settings" && !h.startsWith("/settings/"))),
    ],
  };
}
