import type { ReactNode } from "react";

/** One destination in the left menu. `labelKey` is a language key, never literal text. */
export interface NavItem {
  id: string;
  labelKey: string;
  href: string;
  icon: string; // an Icon name from the design system
  /** Permission key checked before the item shows (wired up in the access module). */
  permission?: string;
}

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
