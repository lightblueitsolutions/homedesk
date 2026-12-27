import { SETTINGS_SCREENS, screenKey, type ScreenAction } from "../nav/settings-screens.ts";

// The permission catalogue (standard 6.1). This file is the only source: the database's
// permission_keys table is generated from it (scripts/generate-permission-catalogue.ts writes
// supabase/catalogue/permission_keys.sql), and a unit test fails when that file is out of date.
// The database stores which role holds which key; it never holds the only copy of this list.
//
// Plain TypeScript with no imports, so the generator script can run it with Node directly.
//
// Keys keep their historic names (DL-3200): they are referenced by more than a hundred database
// functions, and renaming them would move access around. Each key is instead placed on the role
// grid (standard 6.3) as a standard verb column, a module's own extra column, a sub-permission
// under "More permissions", an "Other switch", or a report.

/** The standard verbs (standard 6.1), in grid column order. */
export const VERBS = ["view", "create", "edit", "delete", "approve", "export", "manage"] as const;
export type Verb = (typeof VERBS)[number];

/** The report verbs (standard 6.1, 6.3). HomeDesk has no scheduled or shared reports yet. */
export const REPORT_VERBS = ["view", "export", "schedule", "share"] as const;
export type ReportVerb = (typeof REPORT_VERBS)[number];

/** Who may hold the key at a narrower reach than "everything they can see". */
export type Scope = "full" | "own" | "verification_only";

/** Database module names (the part of the key before the first dot). */
export const DB_MODULES = [
  "platform",
  "access",
  "customers",
  "jobs",
  "field",
  "money",
  "loyalty",
  "earnings",
  "messaging",
  "leads",
  "insights",
  "reports",
  "settings",
  "ai_assistant",
] as const;
export type DbModule = (typeof DB_MODULES)[number];

/** Where a key sits on the role grid. */
export type Placement =
  /** A standard verb column of a module row. */
  | { kind: "verb"; row: string; verb: Verb }
  /** One of a module group's own columns (at most two per group, standard 6.1). */
  | { kind: "extra"; row: string; column: string }
  /** Under the row's "More permissions": something extra (access) or a limit (limit). */
  | { kind: "access" | "limit"; row: string }
  /** A non-module switch, in a card after the modules. */
  | { kind: "switch"; card: string }
  /** One cell of a report row. */
  | { kind: "report"; report: string; verb: ReportVerb }
  /** A key covering every report, today's and later ones (the "Full access to all reports" switch). */
  | { kind: "reportsMaster"; verb: "view" | "export" }
  /** One cell of a Settings screen row (standard 6.1 §8.5/§8.6): settings.<screen>.<action>. */
  | { kind: "setting"; screen: string; action: ScreenAction };

export interface PermissionDef {
  key: string;
  place: Placement;
  /** Reach the key may be given at; first is the default. Same list as app.permission_scopes. */
  scopes?: readonly Scope[];
  /**
   * The day the key joined the catalogue (YYYY-MM-DD). A role last saved before this day shows the
   * key as off with a "New" badge (standard 6.3, "New items").
   */
  addedOn: string;
}

/** A module row of the grid. */
export interface RowDef {
  id: string;
  group: string;
  /**
   * The company's module this row belongs to, for "switch a module off at one location"
   * (standard 6.4). Rows with the same area switch together.
   */
  area: string;
}

/** Grid groups (each one card), in order. */
export const GROUPS = [
  "daily",
  "customers",
  "money",
  "loyalty",
  "staffPay",
  "people",
  "insights",
] as const;

/** Each group's own extra columns, in order (standard 6.1: at most two per group). */
export const GROUP_EXTRAS: Record<string, readonly string[]> = {
  daily: ["dispatch"],
  money: ["handover", "closeDay"],
  loyalty: ["redeem", "sell"],
  staffPay: ["settle"],
  insights: ["compare"],
};

export const ROWS: readonly RowDef[] = [
  { id: "jobs", group: "daily", area: "jobs" },
  { id: "recurring", group: "daily", area: "jobs" },
  { id: "complaints", group: "daily", area: "jobs" },
  { id: "leads", group: "daily", area: "leads" },
  { id: "vehicles", group: "daily", area: "field" },
  { id: "customers", group: "customers", area: "customers" },
  { id: "money", group: "money", area: "money" },
  { id: "payLater", group: "money", area: "money" },
  { id: "loyalty", group: "loyalty", area: "loyalty" },
  { id: "vouchers", group: "loyalty", area: "loyalty" },
  { id: "incentives", group: "staffPay", area: "earnings" },
  { id: "driverPay", group: "staffPay", area: "earnings" },
  { id: "staff", group: "people", area: "staff" },
  { id: "staffDocuments", group: "people", area: "staff" },
  { id: "ratings", group: "people", area: "messages" },
  { id: "announcements", group: "people", area: "messages" },
  { id: "settings", group: "people", area: "settings" },
  { id: "dashboard", group: "insights", area: "insights" },
  { id: "reconciliation", group: "insights", area: "insights" },
];

/** Cards of "Other switches", in order. */
export const SWITCH_CARDS = ["reach", "security"] as const;

/** Report groups and their reports, in order. */
export const REPORT_GROUPS: ReadonlyArray<{ id: string; reports: readonly string[] }> = [
  { id: "offers", reports: ["points", "vouchers", "campaigns"] },
  { id: "money", reports: ["money"] },
];

const P1 = "2026-11-22";
const P2 = "2026-11-24";
const P3 = "2026-11-28";

export const PERMISSIONS: readonly PermissionDef[] = [
  // Daily work
  { key: "jobs.view_queue", place: { kind: "verb", row: "jobs", verb: "view" }, addedOn: P1 },
  {
    key: "jobs.create_first_entry",
    place: { kind: "verb", row: "jobs", verb: "create" },
    addedOn: P1,
  },
  {
    key: "jobs.move_stage",
    place: { kind: "verb", row: "jobs", verb: "edit" },
    scopes: ["full", "own", "verification_only"],
    addedOn: P1,
  },
  {
    key: "jobs.cancel",
    place: { kind: "verb", row: "jobs", verb: "delete" },
    scopes: ["full", "own"],
    addedOn: P1,
  },
  {
    key: "jobs.approve_verification",
    place: { kind: "verb", row: "jobs", verb: "approve" },
    addedOn: P1,
  },
  { key: "jobs.dispatch", place: { kind: "extra", row: "jobs", column: "dispatch" }, addedOn: P1 },
  { key: "jobs.approve_cancellation", place: { kind: "access", row: "jobs" }, addedOn: P1 },
  { key: "jobs.edit_completed", place: { kind: "access", row: "jobs" }, addedOn: P1 },
  { key: "jobs.restore_recycle_bin", place: { kind: "access", row: "jobs" }, addedOn: P1 },
  {
    key: "jobs.manage_recurring",
    place: { kind: "verb", row: "recurring", verb: "manage" },
    addedOn: P2,
  },
  {
    key: "jobs.manage_complaints",
    place: { kind: "verb", row: "complaints", verb: "manage" },
    addedOn: P3,
  },
  { key: "leads.work_own", place: { kind: "verb", row: "leads", verb: "edit" }, addedOn: P2 },
  {
    key: "leads.import_assign",
    place: { kind: "verb", row: "leads", verb: "manage" },
    addedOn: P2,
  },
  {
    key: "field.manage_vehicles",
    place: { kind: "verb", row: "vehicles", verb: "manage" },
    addedOn: P1,
  },
  // Customers
  {
    key: "customers.view",
    place: { kind: "verb", row: "customers", verb: "view" },
    scopes: ["full", "own"],
    addedOn: P1,
  },
  { key: "customers.edit", place: { kind: "verb", row: "customers", verb: "edit" }, addedOn: P1 },
  {
    key: "customers.anonymise",
    place: { kind: "verb", row: "customers", verb: "delete" },
    addedOn: P1,
  },
  {
    key: "customers.import",
    place: { kind: "verb", row: "customers", verb: "create" },
    addedOn: P1,
  },
  { key: "customers.remove_flag", place: { kind: "access", row: "customers" }, addedOn: P1 },
  { key: "customers.change_mobile", place: { kind: "access", row: "customers" }, addedOn: P1 },
  { key: "customers.merge", place: { kind: "access", row: "customers" }, addedOn: P1 },
  { key: "customers.set_vip", place: { kind: "access", row: "customers" }, addedOn: P3 },
  {
    key: "customers.manage_free_delivery",
    place: { kind: "access", row: "customers" },
    addedOn: P3,
  },
  // Money
  { key: "money.view_all_cash", place: { kind: "verb", row: "money", verb: "view" }, addedOn: P1 },
  {
    key: "money.record_payment",
    place: { kind: "verb", row: "money", verb: "create" },
    scopes: ["full", "own"],
    addedOn: P1,
  },
  {
    key: "money.make_correction",
    place: { kind: "verb", row: "money", verb: "edit" },
    addedOn: P1,
  },
  {
    key: "money.receive_handover",
    place: { kind: "extra", row: "money", column: "handover" },
    addedOn: P1,
  },
  {
    key: "money.close_day",
    place: { kind: "extra", row: "money", column: "closeDay" },
    addedOn: P1,
  },
  {
    key: "money.set_pay_later_limits",
    place: { kind: "verb", row: "payLater", verb: "manage" },
    addedOn: P2,
  },
  // Loyalty and offers
  {
    key: "loyalty.manage_settings",
    place: { kind: "verb", row: "loyalty", verb: "manage" },
    addedOn: P3,
  },
  {
    key: "loyalty.approve_compensation",
    place: { kind: "verb", row: "loyalty", verb: "approve" },
    addedOn: P3,
  },
  {
    key: "loyalty.redeem_points",
    place: { kind: "extra", row: "loyalty", column: "redeem" },
    scopes: ["full", "own"],
    addedOn: P3,
  },
  {
    key: "loyalty.sell_membership",
    place: { kind: "extra", row: "loyalty", column: "sell" },
    addedOn: P3,
  },
  {
    key: "loyalty.manage_vouchers",
    place: { kind: "verb", row: "vouchers", verb: "manage" },
    addedOn: P3,
  },
  // Staff pay
  {
    key: "earnings.view_own",
    place: { kind: "verb", row: "incentives", verb: "view" },
    addedOn: P1,
  },
  {
    key: "earnings.approve",
    place: { kind: "verb", row: "incentives", verb: "approve" },
    addedOn: P1,
  },
  {
    key: "earnings.manage_rules",
    place: { kind: "verb", row: "incentives", verb: "manage" },
    addedOn: P1,
  },
  {
    key: "earnings.mark_settled",
    place: { kind: "extra", row: "incentives", column: "settle" },
    addedOn: P1,
  },
  {
    key: "earnings.manage_payment_profiles",
    place: { kind: "verb", row: "driverPay", verb: "manage" },
    addedOn: P2,
  },
  {
    key: "earnings.settle_driver_payouts",
    place: { kind: "extra", row: "driverPay", column: "settle" },
    addedOn: P2,
  },
  // People, messages and settings
  {
    key: "access.manage_staff",
    place: { kind: "verb", row: "staff", verb: "manage" },
    addedOn: P1,
  },
  { key: "access.unblock_accounts", place: { kind: "access", row: "staff" }, addedOn: P1 },
  { key: "access.issue_reset_links", place: { kind: "access", row: "staff" }, addedOn: P1 },
  {
    key: "access.reset_two_factor",
    place: { kind: "access", row: "staff" },
    addedOn: "2026-12-27",
  },
  {
    key: "access.view_staff_documents",
    place: { kind: "verb", row: "staffDocuments", verb: "view" },
    addedOn: P3,
  },
  {
    key: "messaging.view_ratings",
    place: { kind: "verb", row: "ratings", verb: "view" },
    addedOn: P1,
  },
  {
    key: "messaging.send_announcements",
    place: { kind: "verb", row: "announcements", verb: "create" },
    addedOn: P3,
  },
  {
    key: "access.manage_settings",
    place: { kind: "verb", row: "settings", verb: "manage" },
    addedOn: P1,
  },
  // Insights
  {
    key: "insights.view_dashboard",
    place: { kind: "verb", row: "dashboard", verb: "view" },
    addedOn: P2,
  },
  {
    key: "insights.compare_branches",
    place: { kind: "extra", row: "dashboard", column: "compare" },
    addedOn: P2,
  },
  {
    key: "insights.reconciliation_upload",
    place: { kind: "verb", row: "reconciliation", verb: "create" },
    addedOn: P2,
  },
  // Other switches
  { key: "access.all_branches", place: { kind: "switch", card: "reach" }, addedOn: P1 },
  { key: "access.branch_formats", place: { kind: "switch", card: "reach" }, addedOn: "2026-12-11" },
  { key: "access.view_activity_log", place: { kind: "switch", card: "security" }, addedOn: P1 },
  {
    key: "access.export_activity_log",
    place: { kind: "switch", card: "security" },
    addedOn: "2026-12-11",
  },
  // AI Assistant (standard 6.1 §22.4). The November access.use_ai_connector key was replaced by the
  // role's own AI assistant switch (main's 20261213100000_s22_ai_assistant migration).
  { key: "ai_assistant.view", place: { kind: "switch", card: "security" }, addedOn: "2026-12-13" },
  {
    key: "ai_assistant.manage",
    place: { kind: "switch", card: "security" },
    addedOn: "2026-12-13",
  },
  // Reports (standard 6.1: catalogued one by one, reports.<report>.<verb>)
  { key: "insights.view_reports", place: { kind: "reportsMaster", verb: "view" }, addedOn: P2 },
  { key: "insights.export_data", place: { kind: "reportsMaster", verb: "export" }, addedOn: P2 },
  {
    key: "reports.points.view",
    place: { kind: "report", report: "points", verb: "view" },
    addedOn: "2026-12-12",
  },
  {
    key: "reports.points.export",
    place: { kind: "report", report: "points", verb: "export" },
    addedOn: "2026-12-12",
  },
  {
    key: "reports.vouchers.view",
    place: { kind: "report", report: "vouchers", verb: "view" },
    addedOn: "2026-12-12",
  },
  {
    key: "reports.vouchers.export",
    place: { kind: "report", report: "vouchers", verb: "export" },
    addedOn: "2026-12-12",
  },
  {
    key: "reports.campaigns.view",
    place: { kind: "report", report: "campaigns", verb: "view" },
    addedOn: "2026-12-12",
  },
  {
    key: "reports.campaigns.export",
    place: { kind: "report", report: "campaigns", verb: "export" },
    addedOn: "2026-12-12",
  },
  {
    key: "insights.view_money_reports",
    place: { kind: "report", report: "money", verb: "view" },
    addedOn: P2,
  },
];

/**
 * Standard 6.1 §8.5: what already opens and changes each Settings screen today. A per-screen key
 * (settings.<screen>.<view|manage|delete>) is added to it, never instead of it, so nobody loses
 * access: the database's app.may_setting accepts the Owner, the screen's own key, or this key.
 * null: the screen is the Owner's alone today.
 */
export const SETTINGS_LEGACY: Readonly<Record<string, string | null>> = {
  organisation: null,
  subscription: null,
  locations: "access.manage_staff",
  users: "access.manage_staff",
  roles: null,
  terminology: null,
  templates: "access.manage_settings",
  holidays: null,
  payment_modes: "access.manage_settings",
  staff_document_types: "access.manage_settings",
  workspaces: "access.manage_settings",
  custom_fields: "access.manage_settings",
  stages: "access.manage_settings",
  external_drivers: "field.manage_vehicles",
  photo_checklist: "access.manage_settings",
  vehicles: "field.manage_vehicles",
  customer_flags: "access.manage_settings",
  memberships: "loyalty.manage_settings",
  vouchers: "loyalty.manage_vouchers",
  ai_assistant: "ai_assistant.view",
  dashboard_access: null,
  retention: null,
  scorecards: null,
  next_steps: null,
  win_back: null,
  sign_in_rules: null,
  notifications: null,
  booking_rules: "access.manage_settings",
  complaint_rules: "access.manage_settings",
  delay_alerts: "access.manage_settings",
  order_rules: null,
  lead_sound: "access.manage_settings",
  order_uploads: "access.manage_settings",
  quick_entry: "access.manage_settings",
  location_tracking: null,
  offline_mode: null,
  transport: "access.manage_settings",
  delivery_offers: "loyalty.manage_settings",
  incentive_rules: "earnings.manage_rules",
  incentive_calculator: null,
  pay_later: null,
  location_link: null,
  loyalty: "loyalty.manage_settings",
  messages: null,
  referrals: "loyalty.manage_settings",
  sms: null,
  audit: "access.view_activity_log",
};

/**
 * Settings screens whose database checks already honour their own keys (DL-3240). Only these
 * screens have settings.<screen>.* keys a role can be given; the other rows of the grid show what
 * gives them today (their key above, or "Owner only") until their saves are moved over too.
 */
export const SETTINGS_WIRED: readonly string[] = [
  "templates",
  "payment_modes",
  "staff_document_types",
  "workspaces",
  "custom_fields",
  "stages",
  "external_drivers",
  "photo_checklist",
  "vehicles",
  "customer_flags",
  "memberships",
  "vouchers",
  "booking_rules",
  "complaint_rules",
  "delay_alerts",
  "order_uploads",
  "quick_entry",
  "transport",
  "delivery_offers",
  "incentive_rules",
  "loyalty",
  "referrals",
];

/**
 * Wired screens where something really is deleted and the database asks for the Delete key. The
 * other lists only switch an entry off (Create/Edit), so they get no Delete switch: a switch that
 * does nothing would mislead whoever sets up a role (DL-5241).
 */
export const SETTINGS_DELETE_WIRED: readonly string[] = ["payment_modes"];

/** The actions a role can be given on one screen: what its database checks really ask for. */
export const settingActions = (sc: { prefix: string; actions: readonly ScreenAction[] }) =>
  sc.actions.filter(
    (a) =>
      a !== "delete" ||
      !SETTINGS_WIRED.includes(sc.prefix) ||
      SETTINGS_DELETE_WIRED.includes(sc.prefix),
  );

const S1 = "2026-12-12";
/** The per-screen keys, in Settings menu order (wired screens only). */
export const SETTINGS_PERMISSIONS: readonly PermissionDef[] = SETTINGS_SCREENS.filter((sc) =>
  SETTINGS_WIRED.includes(sc.prefix),
).flatMap((sc) =>
  settingActions(sc).map((action) => ({
    key: screenKey(sc, action),
    place: { kind: "setting" as const, screen: sc.prefix, action },
    addedOn: S1,
  })),
);

/** The database module of a key (its first part). */
export function moduleOf(key: string): string {
  return key.split(".")[0] ?? "";
}

/** Every key, in catalogue order: the module keys, then the Settings screens' keys. */
export const ALL_PERMISSIONS: readonly PermissionDef[] = [...PERMISSIONS, ...SETTINGS_PERMISSIONS];
export const PERMISSION_KEYS: readonly string[] = ALL_PERMISSIONS.map((p) => p.key);

/** The scopes a key may be given at (same answer as app.permission_scopes in the database). */
export function scopesOf(key: string): readonly Scope[] {
  return ALL_PERMISSIONS.find((p) => p.key === key)?.scopes ?? ["full"];
}

/**
 * Areas a company can switch off for one person at one location (standard 6.4): the parts of
 * HomeDesk whose records belong to a location. Customers, staff and settings are company-wide, so
 * they follow the role only.
 */
export const EXCLUDABLE_AREAS = [
  "jobs",
  "leads",
  "field",
  "money",
  "loyalty",
  "earnings",
  "messages",
  "insights",
] as const;
export type ExcludableArea = (typeof EXCLUDABLE_AREAS)[number];

/**
 * The area a key belongs to for standard 6.4 (its grid row's area; reports belong to insights), or
 * null for company-wide keys (customers, staff, settings, switches), which no location can remove.
 */
export function areaOf(key: string): ExcludableArea | null {
  const def = PERMISSIONS.find((p) => p.key === key);
  if (!def) return null;
  const pl = def.place;
  let area: string | null = null;
  if ("row" in pl) area = ROWS.find((r) => r.id === pl.row)?.area ?? null;
  else if (pl.kind === "report" || pl.kind === "reportsMaster") area = "insights";
  return (EXCLUDABLE_AREAS as readonly string[]).includes(area ?? "")
    ? (area as ExcludableArea)
    : null;
}
