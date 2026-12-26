import type { ReactNode } from "react";

/** One destination in the left menu. `labelKey` is a language key, never literal text. */
export interface NavItem {
  id: string;
  labelKey: string;
  href: string;
  icon: string; // an Icon name from the design system
  /** Permission key checked before the item shows (wired up in the access module). */
  permission?: string;
  /** A permission that opens the item only when it is held in full, not for one's own orders. */
  fullPermission?: string;
  /** Other permission keys, any one of which also shows the item. */
  alsoPermissions?: readonly string[];
  /** Only the company owner sees it (pages with no permission key, such as Roles). */
  ownerOnly?: boolean;
  /**
   * Settings items only (group id "settings"): which part of the Settings page the item sits in,
   * and a one-line language key saying what it changes. Items with no section are listed under
   * "More settings", so a new module's setting always shows up somewhere.
   */
  section?: SettingsSectionId;
  descriptionKey?: string;
}

/** The parts of the Settings page, in the order they show. */
export const SETTINGS_SECTIONS = ["company", "orders", "field", "money", "customers"] as const;
export type SettingsSectionId = (typeof SETTINGS_SECTIONS)[number];

/** The menu group whose items live on the Settings page instead of the left menu. */
export const SETTINGS_GROUP_ID = "settings";

export interface NavGroup {
  id: string;
  labelKey: string;
  items: NavItem[];
}

export interface ModuleRegistry {
  module: string;
  nav: NavGroup[];
  /** Reserved for the access module: permission keys, notification events, log actions. */
  permissions?: string[];
  extra?: ReactNode;
}
