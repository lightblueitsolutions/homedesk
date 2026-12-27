/**
 * The Settings screens (standard 6.1 §8, Ibrahim's answer 9 of 12 Dec 2026: "same structure and
 * UI as QuDesk, HomeDesk keeps all its own modules and settings, only moved"). One list drives
 * the Settings menu, the Settings landing, each screen's permission keys and (for the roles grid,
 * §8.6) the Settings rows.
 *
 * Three headings, in this order (§8.1): Master Settings (screens that are lists of records),
 * Rule Settings (forms of switches, limits and policies) and Audit Trail. Inside each heading the
 * screens sit in groups; inside Master Settings the order is §8.3: Organisation Profile,
 * Subscription, Location Master, User Master, Role Master, Terminology, Template Master, other
 * shared lists A to Z, then module lists. Rule Settings uses the same module groups, General first.
 * Names are fixed English (§8.2, held in settings.json): a company's Terminology changes words
 * inside pages, never these menu names.
 *
 * Each entry points at an existing menu item by `navId`, so the screen keeps its own address,
 * its module switch and its current permission (DL-3300: rename and move only, §8.9). A screen
 * whose menu item does not exist yet (a later thread adds it) is simply not shown.
 *
 * Keys (§8.5): every screen has `<prefix>.view`; list screens add `.manage` and `.delete`;
 * Organisation Profile, Terminology and every Rule Settings screen add `.manage`; Subscription
 * and Audit Trail are view only. Until the roles grid (§6.3, thread B) stores these keys, the
 * existing permission on the menu item still decides who sees and opens a screen; holding the
 * new `.view` key also shows it.
 */

export type SettingsHead = "master" | "rule" | "audit";
export type ScreenAction = "view" | "manage" | "delete";

export interface SettingsGroup {
  id: string;
  head: SettingsHead;
  /** Lucide icon name drawn by the Settings menu. */
  icon: SettingsIcon;
}

export type SettingsIcon =
  | "building"
  | "users"
  | "languages"
  | "list"
  | "columns"
  | "truck"
  | "wallet"
  | "user-round"
  | "sliders"
  | "shield";

export interface SettingsScreen {
  /** The menu item this screen is (its id in a module registry). */
  navId: string;
  group: string;
  /** Permission key prefix: `<prefix>.view`, `<prefix>.manage`, `<prefix>.delete`. */
  prefix: string;
  actions: readonly ScreenAction[];
  /** Further keys that belong to this screen (shown as extra rows in the roles grid). */
  extras?: readonly string[];
}

export const SETTINGS_HEADS: readonly SettingsHead[] = ["master", "rule", "audit"];

export const SETTINGS_GROUPS: readonly SettingsGroup[] = [
  { id: "organisation", head: "master", icon: "building" },
  { id: "people", head: "master", icon: "users" },
  { id: "words", head: "master", icon: "languages" },
  { id: "lists", head: "master", icon: "list" },
  { id: "orders", head: "master", icon: "columns" },
  { id: "field", head: "master", icon: "truck" },
  { id: "customers", head: "master", icon: "user-round" },
  { id: "generalRules", head: "rule", icon: "sliders" },
  { id: "ordersRules", head: "rule", icon: "columns" },
  { id: "fieldRules", head: "rule", icon: "truck" },
  { id: "moneyRules", head: "rule", icon: "wallet" },
  { id: "customersRules", head: "rule", icon: "user-round" },
  { id: "compliance", head: "audit", icon: "shield" },
];

const V = ["view"] as const;
const VE = ["view", "manage"] as const;
const VED = ["view", "manage", "delete"] as const;

/** Every Settings screen, in menu order. */
export const SETTINGS_SCREENS: readonly SettingsScreen[] = [
  // Master Settings (§8.3 order).
  { navId: "settings-company", group: "organisation", prefix: "organisation", actions: VE },
  { navId: "settings-subscription", group: "organisation", prefix: "subscription", actions: V },
  {
    navId: "company-branches",
    group: "organisation",
    prefix: "locations",
    actions: VED,
    extras: ["settings.location_regional.manage"],
  },
  { navId: "company-staff", group: "people", prefix: "users", actions: VED },
  { navId: "company-roles", group: "people", prefix: "roles", actions: VED },
  { navId: "settings-terminology", group: "words", prefix: "terminology", actions: VE },
  { navId: "settings-templates", group: "words", prefix: "templates", actions: VED },
  // Other shared lists, A to Z.
  { navId: "settings-holidays", group: "lists", prefix: "holidays", actions: VED },
  { navId: "settings-payment-modes", group: "lists", prefix: "payment_modes", actions: VED },
  {
    navId: "settings-staff-document-types",
    group: "lists",
    prefix: "staff_document_types",
    actions: VED,
  },
  { navId: "settings-workspaces", group: "lists", prefix: "workspaces", actions: VED },
  // Module lists.
  { navId: "settings-custom-fields", group: "orders", prefix: "custom_fields", actions: VED },
  { navId: "settings-stages", group: "orders", prefix: "stages", actions: VED },
  { navId: "settings-drivers", group: "field", prefix: "external_drivers", actions: VED },
  { navId: "settings-photo-checklist", group: "field", prefix: "photo_checklist", actions: VED },
  { navId: "settings-vehicles", group: "field", prefix: "vehicles", actions: VED },
  { navId: "customers-flags", group: "customers", prefix: "customer_flags", actions: VED },
  { navId: "settings-memberships", group: "customers", prefix: "memberships", actions: VED },
  { navId: "settings-vouchers", group: "customers", prefix: "vouchers", actions: VED },

  // Rule Settings: General first, then the same module groups.
  { navId: "settings-ai-assistant", group: "generalRules", prefix: "ai_assistant", actions: VE },
  { navId: "settings-dashboard", group: "generalRules", prefix: "dashboard_access", actions: VE },
  { navId: "settings-retention", group: "generalRules", prefix: "retention", actions: VE },
  { navId: "settings-scorecards", group: "generalRules", prefix: "scorecards", actions: VE },
  { navId: "settings-sign-in", group: "generalRules", prefix: "sign_in_rules", actions: VE },
  { navId: "messaging-channels", group: "generalRules", prefix: "notifications", actions: VE },
  { navId: "booking-settings", group: "ordersRules", prefix: "booking_rules", actions: VE },
  { navId: "complaints-settings", group: "ordersRules", prefix: "complaint_rules", actions: VE },
  { navId: "settings-delay-alerts", group: "ordersRules", prefix: "delay_alerts", actions: VE },
  { navId: "jobs-settings", group: "ordersRules", prefix: "order_rules", actions: VE },
  { navId: "settings-next-steps", group: "ordersRules", prefix: "next_steps", actions: VE },
  { navId: "messaging-lead-sound", group: "ordersRules", prefix: "lead_sound", actions: VE },
  { navId: "settings-uploads", group: "ordersRules", prefix: "order_uploads", actions: VE },
  { navId: "settings-quick-entry", group: "ordersRules", prefix: "quick_entry", actions: VE },
  {
    navId: "field-location-settings",
    group: "fieldRules",
    prefix: "location_tracking",
    actions: VE,
  },
  { navId: "settings-offline-mode", group: "fieldRules", prefix: "offline_mode", actions: VE },
  { navId: "settings-transport", group: "fieldRules", prefix: "transport", actions: VE },
  {
    navId: "settings-delivery-offers",
    group: "moneyRules",
    prefix: "delivery_offers",
    actions: VE,
  },
  { navId: "earnings-rules", group: "moneyRules", prefix: "incentive_rules", actions: VE },
  {
    navId: "settings-incentive-calculator",
    group: "moneyRules",
    prefix: "incentive_calculator",
    actions: VE,
  },
  { navId: "settings-pay-later", group: "moneyRules", prefix: "pay_later", actions: VE },
  { navId: "locate-settings", group: "customersRules", prefix: "location_link", actions: VE },
  { navId: "settings-loyalty", group: "customersRules", prefix: "loyalty", actions: VE },
  { navId: "messaging-settings", group: "customersRules", prefix: "messages", actions: VE },
  { navId: "settings-referrals", group: "customersRules", prefix: "referrals", actions: VE },
  { navId: "settings-sms", group: "customersRules", prefix: "sms", actions: VE },
  { navId: "settings-win-back", group: "customersRules", prefix: "win_back", actions: VE },

  // Audit Trail (§8.1, §8.8: the company export is a tab on it, not a menu item).
  {
    navId: "company-activity",
    group: "compliance",
    prefix: "audit",
    actions: V,
    extras: ["audit.export"],
  },
];

/** A screen's own permission key (standard 6.1 §8.5, DL-3240): settings.<screen>.<action>. */
export const screenKey = (s: SettingsScreen, a: ScreenAction) => `settings.${s.prefix}.${a}`;
/** Every key that belongs to a screen, for the roles grid (§8.6). */
export const screenKeys = (s: SettingsScreen): string[] => [
  ...s.actions.map((a) => screenKey(s, a)),
  ...(s.extras ?? []),
];
export const screenByNavId = (navId: string) => SETTINGS_SCREENS.find((s) => s.navId === navId);
export const groupOf = (s: SettingsScreen) => SETTINGS_GROUPS.find((g) => g.id === s.group)!;
/** Where a settings item that no one has placed yet goes, so nothing ever disappears. */
export const FALLBACK_GROUP = "generalRules";
