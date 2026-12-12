/**
 * The permission catalogue (SaaS standard v4.1 section 6.1, step 12, DL-2950..2952).
 *
 * This file is the list of every right in HomeDesk and where it sits in the role grid. The database
 * keeps a copy (`permission_keys`) only so assignments have a foreign key; a unit test fails when the
 * two lists differ (catalogue.test.ts reads the database fixture of 20_permissions).
 *
 * The keys keep their Phase 1-3 names (`jobs.create_first_entry`), because every database check and
 * screen already uses them (audit section C: keep names). The grid maps them onto the standard verbs:
 *   - a module row has up to six standard columns (View, Create, Edit, Delete, Approve, Export) and at
 *     most two extra columns for its group, then "More" with its sub-permissions;
 *   - access sub-permissions add something; behaviour limits narrow one right to "own jobs" or "the
 *     checking stage" (they are stored as the right's scope, never as a key of their own);
 *   - switches are rights that belong to no module row; reports have their own section.
 * View is mapped only where every default role that holds an action in the row also holds View.
 * Where the spec gives an action without View (Field Staff creates first entries without seeing the
 * queue), the row has no View column and "See the queue" is an extra column instead (DL-2956).
 */

export const STANDARD_COLUMNS = ["view", "create", "edit", "delete", "approve", "export"] as const;
export type StandardColumn = (typeof STANDARD_COLUMNS)[number];

export type LimitScope = "own" | "verification_only";

export interface AccessSub {
  kind: "access";
  key: string;
}
export interface LimitSub {
  kind: "limit";
  /** The right the limit narrows. */
  key: string;
  scope: LimitScope;
}
export type SubPermission = AccessSub | LimitSub;

export interface ModuleRow {
  id: string;
  /** Column id (standard or the group's extra column id) to permission key. */
  cells: Partial<Record<string, string>>;
  subs: SubPermission[];
}

export interface ExtraColumn {
  id: string;
}

export interface ModuleGroup {
  id: string;
  /** At most two per group (6.1 "keep extra columns to 2 per group"). */
  extraColumns: ExtraColumn[];
  rows: ModuleRow[];
}

export interface SwitchCard {
  id: string;
  keys: string[];
}

export interface ReportRow {
  id: string;
  view: string;
  export?: string;
  /**
   * False when the master rights do not open this report in the database (Money reports has its
   * own right from Phase 2). The master switch still turns it on, as 6.3 asks.
   */
  coveredByMaster?: boolean;
}
export interface ReportGroup {
  id: string;
  rows: ReportRow[];
}

/** "Full access to all reports": both keys on. They also cover any report added later (6.3). */
export const REPORT_MASTER = {
  view: "insights.view_reports",
  export: "insights.export_data",
} as const;

export const MODULE_GROUPS: ModuleGroup[] = [
  {
    id: "work",
    extraColumns: [{ id: "queue" }, { id: "dispatch" }],
    rows: [
      {
        id: "jobs",
        cells: {
          create: "jobs.create_first_entry",
          edit: "jobs.move_stage",
          delete: "jobs.cancel",
          approve: "jobs.approve_verification",
          queue: "jobs.view_queue",
          dispatch: "jobs.dispatch",
        },
        subs: [
          { kind: "access", key: "jobs.approve_cancellation" },
          { kind: "access", key: "jobs.edit_completed" },
          { kind: "access", key: "jobs.restore_recycle_bin" },
          { kind: "access", key: "jobs.manage_recurring" },
          { kind: "access", key: "jobs.manage_complaints" },
          { kind: "limit", key: "jobs.move_stage", scope: "own" },
          { kind: "limit", key: "jobs.move_stage", scope: "verification_only" },
          { kind: "limit", key: "jobs.cancel", scope: "own" },
        ],
      },
      {
        id: "leads",
        cells: { edit: "leads.work_own" },
        subs: [{ kind: "access", key: "leads.import_assign" }],
      },
    ],
  },
  {
    id: "customers",
    extraColumns: [],
    rows: [
      {
        id: "customers",
        cells: { view: "customers.view", edit: "customers.edit" },
        subs: [
          { kind: "access", key: "customers.change_mobile" },
          { kind: "access", key: "customers.remove_flag" },
          { kind: "access", key: "customers.merge" },
          { kind: "access", key: "customers.import" },
          { kind: "access", key: "customers.anonymise" },
          { kind: "access", key: "customers.set_vip" },
          { kind: "access", key: "customers.manage_free_delivery" },
          { kind: "limit", key: "customers.view", scope: "own" },
        ],
      },
      {
        id: "loyalty",
        cells: { approve: "loyalty.approve_compensation" },
        subs: [
          { kind: "access", key: "loyalty.redeem_points" },
          { kind: "access", key: "loyalty.sell_membership" },
          { kind: "access", key: "loyalty.manage_vouchers" },
          { kind: "access", key: "loyalty.manage_settings" },
          { kind: "limit", key: "loyalty.redeem_points", scope: "own" },
        ],
      },
      {
        id: "messaging",
        cells: {},
        subs: [
          { kind: "access", key: "messaging.view_ratings" },
          { kind: "access", key: "messaging.send_announcements" },
        ],
      },
    ],
  },
  {
    id: "money",
    extraColumns: [{ id: "handover" }, { id: "closeDay" }],
    rows: [
      {
        id: "money",
        cells: {
          create: "money.record_payment",
          edit: "money.make_correction",
          handover: "money.receive_handover",
          closeDay: "money.close_day",
        },
        subs: [
          { kind: "access", key: "money.view_all_cash" },
          { kind: "access", key: "money.set_pay_later_limits" },
          { kind: "limit", key: "money.record_payment", scope: "own" },
        ],
      },
      {
        id: "earnings",
        cells: { view: "earnings.view_own", approve: "earnings.approve" },
        subs: [
          { kind: "access", key: "earnings.mark_settled" },
          { kind: "access", key: "earnings.manage_rules" },
          { kind: "access", key: "earnings.manage_payment_profiles" },
          { kind: "access", key: "earnings.settle_driver_payouts" },
        ],
      },
    ],
  },
  {
    id: "company",
    extraColumns: [],
    rows: [
      {
        id: "dashboard",
        cells: { view: "insights.view_dashboard" },
        subs: [{ kind: "access", key: "insights.compare_branches" }],
      },
      {
        id: "activity",
        cells: { view: "access.view_activity_log", export: "access.export_activity_log" },
        subs: [],
      },
    ],
  },
];

export const SWITCH_CARDS: SwitchCard[] = [
  {
    id: "staff",
    keys: [
      "access.manage_staff",
      "access.unblock_accounts",
      "access.issue_reset_links",
      "access.view_staff_documents",
    ],
  },
  {
    id: "company",
    keys: [
      "access.manage_settings",
      "access.all_branches",
      "access.branch_formats",
      "access.use_ai_connector",
      "field.manage_vehicles",
      "insights.reconciliation_upload",
    ],
  },
];

export const REPORT_GROUPS: ReportGroup[] = [
  {
    id: "campaigns",
    rows: [
      { id: "points", view: "insights.report_points", export: "insights.report_points_export" },
      {
        id: "vouchers",
        view: "insights.report_vouchers",
        export: "insights.report_vouchers_export",
      },
      {
        id: "campaigns",
        view: "insights.report_campaigns",
        export: "insights.report_campaigns_export",
      },
    ],
  },
  {
    id: "money",
    rows: [{ id: "moneyReports", view: "insights.view_money_reports", coveredByMaster: false }],
  },
];

/** Report columns (6.3): Schedule and Share do not apply to any HomeDesk report yet. */
export const REPORT_COLUMNS = ["view", "export", "schedule", "share"] as const;

/** Every key the catalogue places, once each. */
export function catalogueKeys(): string[] {
  const out: string[] = [];
  for (const g of MODULE_GROUPS)
    for (const r of g.rows) {
      for (const k of Object.values(r.cells)) if (k) out.push(k);
      for (const s of r.subs) if (s.kind === "access") out.push(s.key);
    }
  for (const c of SWITCH_CARDS) out.push(...c.keys);
  out.push(REPORT_MASTER.view, REPORT_MASTER.export);
  for (const g of REPORT_GROUPS)
    for (const r of g.rows) {
      out.push(r.view);
      if (r.export) out.push(r.export);
    }
  return out;
}

/** Scopes a right may be given with (mirrors app.permission_scopes in the database). */
export function scopesFor(key: string): Array<"full" | LimitScope> {
  const limits = new Set<LimitScope>();
  for (const g of MODULE_GROUPS)
    for (const r of g.rows)
      for (const s of r.subs) if (s.kind === "limit" && s.key === key) limits.add(s.scope);
  return ["full", ...limits];
}
