import { mergeNavGroups } from "./merge";
import {
  SETTINGS_GROUP_ID,
  SETTINGS_SECTIONS,
  type NavGroup,
  type NavItem,
  type SettingsSectionId,
} from "./types";

/**
 * What the signed-in person may open. `all` is the company owner. The server checks every page
 * again; this only decides what the menu and the Settings page show (a destination a person
 * cannot open is hidden, never greyed).
 */
export type MenuAccess = "all" | readonly string[];

export function mayOpen(item: NavItem, access: MenuAccess): boolean {
  if (access === "all") return true;
  if (item.ownerOnly) return false;
  if (!item.permission) return true;
  return access.includes(item.permission);
}

/**
 * The order of the left menu's groups: today's work first, then the people and the money it
 * produces, the company's own records last. A group not listed (a new module) goes just before
 * the company group.
 */
const RAIL_ORDER = ["workspace", "jobs", "leads", "customers", "field", "money", "earnings"];
const RAIL_LAST = "company";

function railRank(id: string): number {
  if (id === RAIL_LAST) return RAIL_ORDER.length + 1;
  const i = RAIL_ORDER.indexOf(id);
  return i === -1 ? RAIL_ORDER.length : i;
}

/**
 * Screens registered in another menu group that belong on the Settings page, with the area and
 * description they show there (DL-800). Kept here, not in those modules' registries, so the move
 * changes no module's own files. A settings item with no area of its own gets one from here too.
 */
const SETTINGS_PLACEMENT: Record<string, { section: SettingsSectionId; descriptionKey: string }> = {
  "settings-company": { section: "company", descriptionKey: "settings.home.items.companyDesc" },
  "company-branches": { section: "company", descriptionKey: "settings.home.items.branchesDesc" },
  "company-staff": { section: "company", descriptionKey: "settings.home.items.staffDesc" },
  "earnings-rules": { section: "money", descriptionKey: "settings.home.items.earningsRulesDesc" },
  "settings-delay-alerts": {
    section: "orders",
    descriptionKey: "settings.home.items.delayAlertsDesc",
  },
};

/** All menu groups with the settings screens gathered into the one Settings group. */
export function withSettingsPlaced(groups: NavGroup[]): NavGroup[] {
  const moved: NavItem[] = [];
  const out = mergeNavGroups(groups).map((g) => {
    if (g.id === SETTINGS_GROUP_ID) return g;
    const keep = g.items.filter((i) => {
      if (!SETTINGS_PLACEMENT[i.id]) return true;
      moved.push(i);
      return false;
    });
    return { ...g, items: keep };
  });
  const place = (i: NavItem): NavItem =>
    i.section ? i : { ...i, ...(SETTINGS_PLACEMENT[i.id] ?? {}) };
  const settings = out.find((g) => g.id === SETTINGS_GROUP_ID);
  if (settings) settings.items = [...settings.items, ...moved].map(place);
  else if (moved.length)
    out.push({ id: SETTINGS_GROUP_ID, labelKey: "settings.nav.group", items: moved.map(place) });
  return out.filter((g) => g.items.length > 0);
}

/** The left menu: every group except Settings, filtered to what the person may open. */
export function railGroups(groups: NavGroup[], access: MenuAccess): NavGroup[] {
  return withSettingsPlaced(groups)
    .filter((g) => g.id !== SETTINGS_GROUP_ID)
    .map((g) => ({
      ...g,
      // Home is always the first row of its group.
      items: g.items
        .filter((i) => mayOpen(i, access))
        .sort((a, b) => Number(b.id === "home") - Number(a.id === "home")),
    }))
    .filter((g) => g.items.length > 0)
    .sort((a, b) => railRank(a.id) - railRank(b.id));
}

/** Every settings destination the person may open. */
export function settingsItems(groups: NavGroup[], access: MenuAccess): NavItem[] {
  const g = withSettingsPlaced(groups).find((x) => x.id === SETTINGS_GROUP_ID);
  return g ? g.items.filter((i) => mayOpen(i, access)) : [];
}

export interface SettingsSection {
  id: SettingsSectionId | "more";
  items: NavItem[];
}

/** Settings items grouped into the Settings page's sections, in a fixed order; empty ones dropped. */
export function settingsSections(items: NavItem[]): SettingsSection[] {
  const known = new Set<string>(SETTINGS_SECTIONS);
  const out: SettingsSection[] = SETTINGS_SECTIONS.map((id) => ({
    id,
    items: items.filter((i) => i.section === id),
  }));
  out.push({ id: "more", items: items.filter((i) => !i.section || !known.has(i.section)) });
  return out.filter((s) => s.items.length > 0);
}

/** True when the path is a settings destination (so the menu's Settings button shows as active). */
export function isSettingsPath(pathname: string, items: NavItem[]): boolean {
  if (pathname === "/settings" || pathname.startsWith("/settings/")) return true;
  return items.some((i) => {
    const href = i.href.split("?")[0]!;
    return pathname === href || pathname.startsWith(`${href}/`);
  });
}
