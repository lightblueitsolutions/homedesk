// The settings door on the server. Checks who is signed in and which permission the table needs,
// keeps to a short list of tables and columns, then runs the call as the signed-in person so row
// level security and the database rules check it all again (Playbook 10.2). Framework-free so it
// can be tested without a browser.
import type { ReadOnlyTable, SettingsTable } from "../data/repository";
import { OWNER_ONLY_WORKSPACE_COLUMNS } from "../types";
import { maySetting } from "@/core/permissions/settings-access";

export const settingsTables = [
  "workspaces",
  "workspace_stages",
  "workspace_custom_fields",
  "quick_entry_buttons",
  "quick_entry_button_branches",
  "transport_options",
  "vehicles",
  "vehicle_branches",
  "external_drivers",
  "external_driver_branches",
  "message_templates",
  "workspace_upload_rules",
  "branches",
  "branch_workspaces",
] as const satisfies readonly SettingsTable[];

/**
 * The Settings screen that changes each table (standard 6.1 §8.5, DL-3242). Writing needs that
 * screen's Create/Edit (or the key that already gave it, see maySetting); the database's row rules
 * ask app.may_setting for the same screen.
 */
export const tableScreen: Record<Exclude<SettingsTable, ReadOnlyTable>, string> = {
  workspaces: "workspaces",
  workspace_stages: "stages",
  workspace_custom_fields: "custom_fields",
  quick_entry_buttons: "quick_entry",
  quick_entry_button_branches: "quick_entry",
  transport_options: "transport",
  message_templates: "templates",
  workspace_upload_rules: "order_uploads",
  vehicles: "vehicles",
  vehicle_branches: "vehicles",
  external_drivers: "external_drivers",
  external_driver_branches: "external_drivers",
};

/** Screens that list a table they do not change (workspace pickers, location switches). */
const alsoRead: Partial<Record<SettingsTable, readonly string[]>> = {
  workspaces: [
    "stages",
    "custom_fields",
    "quick_entry",
    "templates",
    "order_uploads",
    "lead_sound",
  ],
  branches: ["workspaces", "quick_entry", "vehicles", "external_drivers"],
  branch_workspaces: ["quick_entry"],
};

const isReadOnly = (table: SettingsTable): table is ReadOnlyTable =>
  table === "branches" || table === "branch_workspaces";

/** Who may list a table: View on its own screen or on a screen that lists it. */
function mayRead(who: Who, table: SettingsTable): boolean {
  const screens = [...(isReadOnly(table) ? [] : [tableScreen[table]]), ...(alsoRead[table] ?? [])];
  return screens.some((sc) => maySetting(who, sc, "view"));
}

/** Columns a person may send. tenant_id, created_by and the like are never accepted. */
export const writableColumns: Record<Exclude<SettingsTable, ReadOnlyTable>, readonly string[]> = {
  workspaces: [
    "display_name",
    "workspace_type",
    "job_number_prefix",
    "is_verification_required",
    "is_pending_leads_on",
    "is_pending_reminder_on",
    "pending_reminder_minutes",
    "is_pending_sound_on",
    "is_advance_payment_default",
    "pending_sound",
    "pending_sound_volume",
    "is_active",
    "sort_order",
    // Owner only here (DL-1905); the database also allows the Super admin, who never uses this door.
    "payment_collect_stage_id",
    "completion_rule",
    "is_field_payment_allowed",
    "is_advance_hold_dispatch",
    "pending_auto_cancel_at",
    "proof_of_delivery",
    "is_team_allowed",
    "is_lead_worker_used",
    "lead_worker_share_percent",
    "team_split",
  ],
  workspace_stages: ["workspace_id", "name", "tag", "colour", "sort_order", "is_hidden"],
  workspace_custom_fields: [
    "workspace_id",
    "label",
    "field_type",
    "options",
    "required_before_stage_id",
    "is_visible_to_field",
    "is_active",
    "sort_order",
  ],
  quick_entry_buttons: [
    "workspace_id",
    "label",
    "colour",
    "icon",
    "pre_filled_note",
    "is_active",
    "sort_order",
  ],
  quick_entry_button_branches: ["button_id", "branch_id", "is_enabled"],
  transport_options: ["name", "needs_driver", "is_external", "is_active", "sort_order"],
  vehicles: ["name", "vehicle_number", "is_active"],
  vehicle_branches: ["vehicle_id", "branch_id", "is_enabled"],
  external_drivers: ["name", "phone", "vehicle_number", "vehicle_type", "notes", "is_active"],
  external_driver_branches: ["driver_id", "branch_id", "is_enabled"],
  message_templates: ["workspace_id", "name", "when_used", "message_text", "is_active"],
  // The database makes the two rows of each workspace; the screen only switches them (DL-400).
  workspace_upload_rules: [
    "is_on",
    "is_mandatory",
    "file_kind",
    "required_before_stage_id",
    "instruction",
    "max_files",
    "max_file_mb",
  ],
};

/** What a list shows: the columns a person may send, and what the database alone fills in. */
const listColumns = (table: SettingsTable): string =>
  table === "branches"
    ? "id, name, is_active"
    : table === "branch_workspaces"
      ? "id, branch_id, workspace_id, is_enabled"
      : [
          "id",
          ...(table === "workspace_upload_rules" ? ["workspace_id", "order_kind"] : []),
          ...writableColumns[table],
        ].join(", ");

const filterColumns = ["workspace_id", "button_id", "vehicle_id", "driver_id"];
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export interface Who {
  tenantId: string;
  isOwner: boolean;
  permissions: Record<string, string>;
  /** The person's own locations; the row rules may also name others, for orders only (DL-5923). */
  branchIds?: readonly string[];
}

/** The part of the database client this handler uses (the real Supabase client fits). */
export interface Db {
  from(table: string): {
    select(columns: string): Q;
    insert(row: Record<string, unknown>): {
      select(): { single(): PromiseLike<R<Record<string, unknown>>> };
    };
    update(patch: Record<string, unknown>): {
      eq(
        col: string,
        value: string,
      ): {
        select(): { single(): PromiseLike<R<Record<string, unknown>>> };
        neq(col: string, value: unknown): PromiseLike<{ error: DbError | null }>;
      };
    };
  };
  rpc(
    name: string,
    args: Record<string, unknown>,
  ): PromiseLike<{ data?: unknown; error: DbError | null }>;
}

const KEY = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
/** Every change carries the screen's one-time key (standard 1.3); a list does not. */
export const KEYED_OPS = ["reorder", "payment_default_all", "insert", "update"];
interface DbError {
  code?: string;
  message: string;
}
interface R<T> {
  data: T | null;
  error: DbError | null;
}
interface Q extends PromiseLike<R<Record<string, unknown>[]>> {
  eq(col: string, value: string): Q;
  order(col: string): Q;
}

export type Outcome = { status: number; body: Record<string, unknown> };
const out = (status: number, body: Record<string, unknown>): Outcome => ({ status, body });

/** A person-readable reason. Raw database wording for constraints is replaced by a plain message. */
function failure(e: DbError): Outcome {
  if (e.code === "42501") return out(403, { error: "forbidden" });
  if (e.code === "23505") return out(409, { error: "duplicate" });
  const own = e.code === "23514" || e.code === "22023" || e.code === "23503";
  const technical = /violates|constraint|duplicate key|syntax/i.test(e.message);
  return out(
    400,
    own && !technical ? { error: "refused", message: e.message } : { error: "invalid" },
  );
}

const isTable = (v: unknown): v is SettingsTable =>
  typeof v === "string" && (settingsTables as readonly string[]).includes(v);

/** The payment and job rules of a workspace are the Owner's (DL-1905); the database checks it too. */
function touchesOwnerOnly(table: SettingsTable, row: Record<string, unknown>): boolean {
  return (
    table === "workspaces" &&
    OWNER_ONLY_WORKSPACE_COLUMNS.some((c) => Object.prototype.hasOwnProperty.call(row, c))
  );
}

/**
 * Marks each workspace that already has a job, so the screen can show type and prefix as fixed
 * (DL-430). A workspace's job counter row exists from its first job; jobs are never deleted.
 * The database refuses the change anyway; this only lets the screen say so before saving.
 */
async function withJobFlag(
  db: Db,
  rows: Record<string, unknown>[],
): Promise<Record<string, unknown>[]> {
  const { data } = await db.from("job_number_counters").select("workspace_id, last_number");
  const used = new Set(
    (data ?? []).filter((c) => Number(c.last_number) > 0).map((c) => String(c.workspace_id)),
  );
  return rows.map((r) => ({ ...r, has_jobs: used.has(String(r.id)) }));
}

function pick(table: SettingsTable, row: unknown): Record<string, unknown> | null {
  if (isReadOnly(table) || !row || typeof row !== "object" || Array.isArray(row)) return null;
  const cols = writableColumns[table];
  const input = row as Record<string, unknown>;
  const clean: Record<string, unknown> = {};
  for (const [k, v] of Object.entries(input)) {
    if (!cols.includes(k)) return null; // unknown column: refuse the whole request
    clean[k] = v;
  }
  // Workspace names are saved without spaces at either end ("Deliveries " is "Deliveries").
  if (table === "workspaces" && typeof clean.display_name === "string")
    clean.display_name = clean.display_name.trim();
  return clean;
}

export async function handleSettings(
  who: Who,
  db: Db,
  body: Record<string, unknown>,
): Promise<Outcome> {
  const op = body.op;
  // Every change carries the screen's one-time key, checked after the person's rights (a change
  // without one is refused; the database refuses one too). The same key again returns the first
  // answer and saves nothing (keyed_write, keyed_rpc).
  const requestKey = body.requestKey;
  const noKey =
    KEYED_OPS.includes(op as string) && !(typeof requestKey === "string" && KEY.test(requestKey));
  const refresh = () => out(400, { error: "refused", message: "Refresh the page and try again." });

  if (op === "reorder") {
    if (!maySetting(who, "stages", "manage")) return out(403, { error: "forbidden" });
    const ids = body.stageIds;
    if (
      typeof body.workspaceId !== "string" ||
      !uuid.test(body.workspaceId) ||
      !Array.isArray(ids) ||
      ids.length > 200 ||
      !ids.every((i) => typeof i === "string" && uuid.test(i))
    )
      return out(400, { error: "bad_request" });
    if (noKey) return refresh();
    const { error } = await db.rpc("keyed_rpc", {
      p_fn: "reorder_workspace_stages",
      p_args: { p_workspace_id: body.workspaceId, p_stage_ids: ids },
      p_request_key: requestKey,
    });
    return error ? failure(error) : out(200, { ok: true });
  }

  // "Set payment for all workspaces" (DL-851, review S4): one UPDATE statement, so every
  // workspace of the company changes or none does. Row security still applies.
  if (op === "payment_default_all") {
    if (!maySetting(who, "workspaces", "manage")) return out(403, { error: "forbidden" });
    if (typeof body.isAdvance !== "boolean") return out(400, { error: "bad_request" });
    if (noKey) return refresh();
    // Only the company's workspaces whose value differs change (row security keeps it to the company).
    const { error } = await db.rpc("keyed_write", {
      p_table: "workspaces",
      p_op: "update_all",
      p_id: null,
      p_row: { is_advance_payment_default: body.isAdvance },
      p_request_key: requestKey,
    });
    return error ? failure(error) : out(200, { ok: true });
  }

  const table = body.table;
  if (!isTable(table)) return out(400, { error: "bad_request" });
  if (!mayRead(who, table)) return out(403, { error: "forbidden" });

  if (op === "list") {
    const filter =
      body.filter && typeof body.filter === "object" && !Array.isArray(body.filter)
        ? (body.filter as Record<string, unknown>)
        : {};
    let q = db.from(table).select(listColumns(table));
    for (const [k, v] of Object.entries(filter)) {
      if (!filterColumns.includes(k) || typeof v !== "string" || !(uuid.test(v) || v === "none"))
        return out(400, { error: "bad_request" });
      // "none" asks for nothing (no workspace chosen yet).
      if (v === "none") return out(200, { rows: [] });
      q = q.eq(k, v);
    }
    const { data, error } = await q.order(table === "branches" ? "name" : "created_at");
    if (error) return failure(error);
    if (table === "workspaces") return out(200, { rows: await withJobFlag(db, data ?? []) });
    if (isReadOnly(table) && who.branchIds) {
      const id = table === "branches" ? "id" : "branch_id";
      return out(200, { rows: (data ?? []).filter((r) => who.branchIds!.includes(String(r[id]))) });
    }
    return out(200, { rows: data ?? [] });
  }

  if (isReadOnly(table)) return out(403, { error: "forbidden" });
  if (!maySetting(who, tableScreen[table], "manage")) return out(403, { error: "forbidden" });

  if (op === "insert") {
    const row = pick(table, body.row);
    if (!row) return out(400, { error: "bad_request" });
    if (touchesOwnerOnly(table, row) && !who.isOwner) return out(403, { error: "forbidden" });
    if (noKey) return refresh();
    const { data, error } = await db.rpc("keyed_write", {
      p_table: table,
      p_op: "insert",
      p_id: null,
      p_row: { ...row, tenant_id: who.tenantId },
      p_request_key: requestKey,
    });
    return error || !data ? failure(error ?? { message: "none" }) : out(200, { row: data });
  }

  if (op === "update") {
    const patch = pick(table, body.patch);
    if (!patch || typeof body.id !== "string" || !uuid.test(body.id))
      return out(400, { error: "bad_request" });
    if (touchesOwnerOnly(table, patch) && !who.isOwner) return out(403, { error: "forbidden" });
    if (noKey) return refresh();
    const { data, error } = await db.rpc("keyed_write", {
      p_table: table,
      p_op: "update",
      p_id: body.id,
      p_row: patch,
      p_request_key: requestKey,
    });
    return error || !data ? failure(error ?? { message: "none" }) : out(200, { row: data });
  }

  return out(400, { error: "bad_request" });
}
