import type { NavGroup } from "./types";

/**
 * The module switch layer on the screens (Phase 4 section 6.4, DL-1519). A module that is off in
 * the company's plan loses its menu rows, its Settings rows and its pages; the database also
 * refuses changes to its records. Kept in core, like the menu layout, so no module's own files
 * change. Modules that are always on (Jobs, Field, Money, Messaging and the rest) are not listed.
 */
export type SwitchableModule =
  "leads" | "recurring_orders" | "loyalty" | "insights" | "appointments";

/** Menu and Settings rows that belong to a switchable module. */
export const NAV_ITEM_MODULES: Readonly<Record<string, SwitchableModule>> = {
  "leads-mine": "leads",
  "leads-all": "leads",
  dashboard: "insights",
  "settings-dashboard": "insights",
  "settings-loyalty": "loyalty",
  "settings-vouchers": "loyalty",
  "settings-delivery-offers": "loyalty",
  // Membership packages and the prepaid balance are Loyalty & Offers too (Phase 3 module 2).
  "settings-memberships": "loyalty",
  // Referrals and what promoters are paid for them, too (Phase 3 section 7).
  "settings-referrals": "loyalty",
  "earnings-promoter-pay": "loyalty",
  appointments: "appointments",
  // Campaign results and the points and voucher reports are Loyalty & Offers (Phase 3 module 7).
  "reports-points": "loyalty",
  "reports-vouchers": "loyalty",
  "reports-campaigns": "loyalty",
};

/** Pages and routes that belong to a switchable module (their server actions post to the same address). */
export const ROUTE_MODULES: ReadonlyArray<readonly [string, SwitchableModule]> = [
  ["/leads", "leads"],
  ["/dashboard", "insights"],
  ["/settings/dashboard", "insights"],
  ["/settings/loyalty", "loyalty"],
  ["/settings/vouchers", "loyalty"],
  ["/settings/delivery-offers", "loyalty"],
  ["/settings/memberships", "loyalty"],
  ["/settings/referrals", "loyalty"],
  ["/earnings/promoter-pay", "loyalty"],
  ["/appointments", "appointments"],
  ["/reports/points", "loyalty"],
  ["/reports/vouchers", "loyalty"],
  ["/reports/campaigns", "loyalty"],
  // The CSV download serves only those three reports.
  ["/reports/download", "loyalty"],
];

/** The switchable module a path belongs to, or null. */
export function routeModule(path: string): SwitchableModule | null {
  for (const [prefix, mod] of ROUTE_MODULES) {
    if (path === prefix || path.startsWith(`${prefix}/`)) return mod;
  }
  return null;
}

/** The menu groups without the rows of modules that are off. */
export function withoutOffModules(groups: NavGroup[], off: readonly string[]): NavGroup[] {
  if (off.length === 0) return groups;
  return groups.map((g) => ({
    ...g,
    items: g.items.filter((i) => {
      const mod = NAV_ITEM_MODULES[i.id];
      return !mod || !off.includes(mod);
    }),
  }));
}
