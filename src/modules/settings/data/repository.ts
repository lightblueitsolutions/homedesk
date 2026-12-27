import type { Branch, BranchLink, Workspace } from "../types";

/** Tables the settings screens read and write. */
export type SettingsTable =
  | "workspaces"
  | "workspace_stages"
  | "workspace_custom_fields"
  | "quick_entry_buttons"
  | "quick_entry_button_branches"
  | "transport_options"
  | "vehicles"
  | "vehicle_branches"
  | "external_drivers"
  | "external_driver_branches"
  | "message_templates"
  | "workspace_upload_rules"
  | "branches"
  | "branch_workspaces";

/** Read by these screens, changed on others (Branches, and a branch's own page). */
export type ReadOnlyTable = "branches" | "branch_workspaces";

export type Row = { id: string } & Record<string, unknown>;
export type HasId = { id: string };

/**
 * The one door between the screens and the data. Every call runs as the signed-in user, so row
 * level security and the database rules apply (Playbook 10.1). Nothing is ever deleted: a row is
 * switched off or hidden with an update.
 */
export interface SettingsRepository {
  list<R extends HasId>(table: SettingsTable, filter?: Record<string, string>): Promise<R[]>;
  insert<R extends HasId>(table: SettingsTable, row: Record<string, unknown>): Promise<R>;
  update<R extends HasId>(
    table: SettingsTable,
    id: string,
    patch: Record<string, unknown>,
  ): Promise<R>;
  /** Puts the own stages of a workspace in the given order. */
  reorderStages(workspaceId: string, stageIds: string[]): Promise<void>;
  /** Advance payment or Pay on delivery as the default of every workspace, in one save. */
  setPaymentDefaultAll(isAdvance: boolean): Promise<void>;
}

/** Link tables: the column that points at the owner row. */
export const linkTables = {
  quick_entry_button_branches: "button_id",
  vehicle_branches: "vehicle_id",
  external_driver_branches: "driver_id",
} as const;
export type LinkTable = keyof typeof linkTables;

/** Reads a toggle list's links as owner → branch → on/off. */
export async function listLinks(repo: SettingsRepository, table: LinkTable): Promise<BranchLink[]> {
  const col = linkTables[table];
  const rows = await repo.list<Row>(table);
  return rows.map((r) => ({
    id: r.id,
    owner_id: String(r[col]),
    branch_id: String(r.branch_id),
    is_enabled: Boolean(r.is_enabled),
  }));
}

/** Saves a toggle list: switches existing links on or off and adds links that do not exist yet. */
export async function saveLinks(
  repo: SettingsRepository,
  table: LinkTable,
  ownerId: string,
  wanted: Record<string, boolean>,
): Promise<void> {
  const col = linkTables[table];
  const existing = await repo.list<Row>(table, { [col]: ownerId });
  for (const [branchId, on] of Object.entries(wanted)) {
    const row = existing.find((r) => r.branch_id === branchId);
    if (row) {
      if (Boolean(row.is_enabled) !== on) await repo.update(table, row.id, { is_enabled: on });
    } else if (on) {
      await repo.insert(table, { [col]: ownerId, branch_id: branchId, is_enabled: true });
    }
  }
}

/** The branches where a workspace is switched on; the database shows a button in no other branch. */
export async function listOfferingBranches(
  repo: SettingsRepository,
  workspaceId: string,
): Promise<Set<string>> {
  const rows = await repo.list<Row>("branch_workspaces", { workspace_id: workspaceId });
  return new Set(rows.filter((r) => r.is_enabled).map((r) => String(r.branch_id)));
}

export type { Branch, Workspace };
