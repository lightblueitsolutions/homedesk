import { mergeNavGroups } from "./merge";
import {
  FALLBACK_GROUP,
  SETTINGS_GROUPS,
  SETTINGS_HEADS,
  SETTINGS_SCREENS,
  screenByNavId,
  screenKey,
  type SettingsHead,
  type SettingsIcon,
} from "./settings-screens";
import { RAIL_LAST_GROUP, RAIL_LAYOUT } from "./rail";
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

/** What a person's menu is built from: their permission keys, those held in full marked as well. */
export const menuAccessOf = (isOwner: boolean, permissions: Record<string, string>): MenuAccess =>
  isOwner
    ? "all"
    : Object.entries(permissions).flatMap(([key, scope]) =>
        scope === "full" ? [key, `${key}:full`] : [key],
      );

export function mayOpen(item: NavItem, access: MenuAccess): boolean {
  if (access === "all") return true;
  if (item.ownerOnly) return false;
  const keys = [
    ...(item.permission ? [item.permission] : []),
    ...(item.fullPermission ? [`${item.fullPermission}:full`] : []),
    ...(item.alsoPermissions ?? []),
  ];
  return !keys.length || keys.some((p) => access.includes(p));
}

/**
 * Screens registered in another menu group that belong on the Settings page, with the area and
 * description they show there (DL-800). Kept here, not in those modules' registries, so the move
 * changes no module's own files. A settings item with no area of its own gets one from here too.
 */
const SETTINGS_PLACEMENT: Record<string, { section: SettingsSectionId; descriptionKey: string }> = {
  "settings-company": { section: "company", descriptionKey: "settings.home.items.companyDesc" },
  // Standard 6.1 §8.1/§8.8: the audit trail is the third Settings heading, not a menu page.
  "company-activity": { section: "company", descriptionKey: "settings.home.items.activityDesc" },
  "company-branches": { section: "company", descriptionKey: "settings.home.items.branchesDesc" },
  "company-staff": { section: "company", descriptionKey: "settings.home.items.staffDesc" },
  "earnings-rules": { section: "money", descriptionKey: "settings.home.items.earningsRulesDesc" },
  "complaints-settings": {
    section: "orders",
    descriptionKey: "settings.home.items.complaintsDesc",
  },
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

/**
 * The left menu: every screen except the settings ones, in the plain groups of RAIL_LAYOUT,
 * filtered to what the person may open. A screen the layout does not name keeps its module's
 * group, placed before Reports, so a new module never disappears from the menu.
 */
export function railGroups(groups: NavGroup[], access: MenuAccess): NavGroup[] {
  const placed = withSettingsPlaced(groups).filter((g) => g.id !== SETTINGS_GROUP_ID);
  const byId = new Map<string, NavItem>();
  for (const g of placed) for (const i of g.items) if (!byId.has(i.id)) byId.set(i.id, i);
  const laidOut = new Set(RAIL_LAYOUT.flatMap((l) => l.items));
  const laid: NavGroup[] = RAIL_LAYOUT.map((l) => ({
    id: l.id,
    labelKey: l.labelKey,
    items: l.items.flatMap((id) => byId.get(id) ?? []),
  }));
  const extra: NavGroup[] = [];
  for (const g of placed) {
    const rest = g.items.filter((i) => !laidOut.has(i.id));
    if (rest.length === 0) continue;
    const target = laid.find((x) => x.id === g.id) ?? extra.find((x) => x.id === g.id);
    if (target) target.items = [...target.items, ...rest];
    else extra.push({ ...g, items: rest });
  }
  const last = laid.findIndex((g) => g.id === RAIL_LAST_GROUP);
  const ordered =
    last === -1 ? [...laid, ...extra] : [...laid.slice(0, last), ...extra, ...laid.slice(last)];
  return ordered
    .map((g) => ({ ...g, items: g.items.filter((i) => mayOpen(i, access)) }))
    .filter((g) => g.items.length > 0);
}

/**
 * True when the person may see a Settings screen: its current permission (each screen still
 * checks that itself), or the screen's own `<thing>.view` key from standard 6.1 §8.5.
 */
export function mayOpenSetting(item: NavItem, access: MenuAccess): boolean {
  if (mayOpen(item, access)) return true;
  if (access === "all") return true;
  const screen = screenByNavId(item.id);
  // A screen's Create/Edit or Delete also gives its View (standard 6.1 §8.6).
  return screen ? screen.actions.some((a) => access.includes(screenKey(screen, a))) : false;
}

/** Every settings destination the person may open, in Settings menu order (§8.3). */
export function settingsItems(groups: NavGroup[], access: MenuAccess): NavItem[] {
  const g = withSettingsPlaced(groups).find((x) => x.id === SETTINGS_GROUP_ID);
  if (!g) return [];
  const rank = (id: string) => {
    const i = SETTINGS_SCREENS.findIndex((s) => s.navId === id);
    return i === -1 ? SETTINGS_SCREENS.length : i;
  };
  return g.items.filter((i) => mayOpenSetting(i, access)).sort((a, b) => rank(a.id) - rank(b.id));
}

export interface SettingsTreeItem {
  id: string;
  href: string;
  labelKey: string;
}
export interface SettingsTreeGroup {
  id: string;
  icon: SettingsIcon;
  items: SettingsTreeItem[];
}
export interface SettingsTreeHead {
  id: SettingsHead;
  groups: SettingsTreeGroup[];
}

/**
 * The Settings menu (standard 6.1 §8): Master Settings, Rule Settings, Audit Trail, each holding
 * its groups and their screens. Empty groups and headings are dropped. Names come from
 * settings.json `screens6.names.<menu id>` (fixed English, §8.2). A settings item missing from
 * the screen list still shows, under Rule Settings > General, so nothing is ever lost.
 */
export function settingsTree(items: readonly NavItem[]): SettingsTreeHead[] {
  const byGroup = new Map<string, SettingsTreeItem[]>();
  for (const i of items) {
    const group = screenByNavId(i.id)?.group ?? FALLBACK_GROUP;
    const list = byGroup.get(group) ?? [];
    list.push({ id: i.id, href: i.href, labelKey: settingsNameKey(i) });
    byGroup.set(group, list);
  }
  return SETTINGS_HEADS.map((head) => ({
    id: head,
    groups: SETTINGS_GROUPS.filter((g) => g.head === head).flatMap((g) => {
      const list = byGroup.get(g.id);
      return list?.length ? [{ id: g.id, icon: g.icon, items: list }] : [];
    }),
  })).filter((h) => h.groups.length > 0);
}

/** The fixed Settings name of a screen; a screen not in the list keeps its menu label. */
export function settingsNameKey(item: NavItem): string {
  return screenByNavId(item.id) ? `settings.screens6.names.${item.id}` : item.labelKey;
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
