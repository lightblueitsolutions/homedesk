import "server-only";
import { loadUrgentIds } from "@/modules/delivery-offers/server/data";
import type { SupabaseClient } from "@supabase/supabase-js";
import { loadAppointmentPlaces } from "@/modules/booking/server/data";
import {
  addressChoice,
  type Board,
  type BranchOption,
  type QuickButton,
  type Sheet,
  type SheetField,
  type WorkspaceOption,
} from "../model";
import type { JobExtras } from "../extras";
import type { TripSheet } from "../trip";
import { flattenTopQuick, pickTopQuickButtons, type TopQuickButton } from "../top-quick";

// Reads for the jobs screens. Every one runs as the signed-in person (the caller passes the
// user's database connection), so row level security decides what comes back.

export interface JobsSettings {
  timeZone: string;
  countryCode: string;
  labelSingular: string;
  labelPlural: string;
  autoCancelAt: string; // "HH:MM:SS"
  isCompletionAssignedOnly: boolean;
  /** Auto-close orders (DL-2520): off by default; time "HH:MM:SS" in the company time zone. */
  isAutoCloseOn: boolean;
  autoCloseAt: string;
}

export interface JobsContext {
  settings: JobsSettings;
  branches: BranchOption[];
  workspaces: WorkspaceOption[];
  buttons: QuickButton[];
}

type Row = Record<string, unknown>;
const rows = (r: { data: unknown }): Row[] => (Array.isArray(r.data) ? (r.data as Row[]) : []);

const askSettings = (db: SupabaseClient, tenantId: string) =>
  db
    .from("tenant_settings")
    .select(
      "time_zone, phone_country_code, customer_label_singular, customer_label_plural, pending_auto_cancel_at, is_completion_assigned_only, is_auto_close_on, auto_close_at",
    )
    .eq("tenant_id", tenantId)
    .maybeSingle();

const asSettings = (data: unknown): JobsSettings => {
  const s = (data ?? {}) as Row;
  return {
    timeZone: (s.time_zone as string) ?? "Asia/Kolkata",
    countryCode: (s.phone_country_code as string) ?? "+91",
    labelSingular: (s.customer_label_singular as string) ?? "Customer",
    labelPlural: (s.customer_label_plural as string) ?? "Customers",
    autoCancelAt: (s.pending_auto_cancel_at as string) ?? "03:00:00",
    isCompletionAssignedOnly: Boolean(s.is_completion_assigned_only),
    isAutoCloseOn: Boolean(s.is_auto_close_on),
    autoCloseAt: (s.auto_close_at as string) ?? "23:59:00",
  };
};

export const loadSettings = async (db: SupabaseClient, tenantId: string): Promise<JobsSettings> =>
  asSettings((await askSettings(db, tenantId)).data);

/** For a page that changes them: a failed read throws, so standard values are never saved over the company's own. */
export async function loadSettingsToChange(
  db: SupabaseClient,
  tenantId: string,
): Promise<JobsSettings> {
  const { data, error } = await askSettings(db, tenantId);
  if (error) throw error;
  return asSettings(data);
}

/** Branches, workspaces and Quick Entry buttons the person can use, plus the company settings. */
export async function loadContext(
  db: SupabaseClient,
  tenantId: string,
  branchIds: string[],
): Promise<JobsContext> {
  const [settings, b, w, bw, qb, qbb] = await Promise.all([
    loadSettings(db, tenantId),
    db.from("branches").select("id, name, is_active").eq("is_active", true).order("name"),
    db
      .from("workspaces")
      .select(
        "id, display_name, workspace_type, is_pending_leads_on, is_advance_payment_default, is_active, sort_order",
      )
      .eq("is_active", true)
      .order("sort_order"),
    db
      .from("branch_workspaces")
      .select("branch_id, workspace_id, is_enabled")
      .eq("is_enabled", true),
    db
      .from("quick_entry_buttons")
      .select("id, workspace_id, label, colour, icon, is_active, sort_order")
      .eq("is_active", true)
      .order("sort_order"),
    db
      .from("quick_entry_button_branches")
      .select("button_id, branch_id, is_enabled")
      .eq("is_enabled", true),
  ]);
  const mine = new Set(branchIds);
  const branches = rows(b)
    .filter((r) => mine.has(r.id as string))
    .map((r) => ({ id: r.id as string, name: r.name as string }));
  const links = rows(bw);
  const workspaces = rows(w)
    .map((r) => ({
      id: r.id as string,
      name: r.display_name as string,
      type: r.workspace_type as WorkspaceOption["type"],
      isPendingLeadsOn: Boolean(r.is_pending_leads_on),
      isAdvanceDefault: Boolean(r.is_advance_payment_default),
      branchIds: links
        .filter((l) => l.workspace_id === r.id && mine.has(l.branch_id as string))
        .map((l) => l.branch_id as string),
    }))
    .filter((ws) => ws.branchIds.length > 0);
  const bl = rows(qbb);
  const buttons = rows(qb)
    .map((r) => ({
      id: r.id as string,
      workspaceId: r.workspace_id as string,
      label: r.label as string,
      colour: r.colour as string,
      icon: r.icon as string,
      branchIds: bl
        .filter((l) => l.button_id === r.id && mine.has(l.branch_id as string))
        .map((l) => l.branch_id as string),
    }))
    .filter((x) => x.branchIds.length > 0);
  return { settings, branches, workspaces, buttons };
}

/**
 * What a new entry can fill besides the request (DL-5918): each workspace's own details in their
 * order, and the locations where it works by time slot. `seesAll` is the office's view; others get
 * only the details meant for field staff, the same rule the database keeps on saving.
 */
export async function withEntryOptions(
  db: SupabaseClient,
  workspaces: WorkspaceOption[],
  seesAll: boolean,
): Promise<WorkspaceOption[]> {
  if (!workspaces.length) return workspaces;
  const [f, places] = await Promise.all([
    db
      .from("workspace_custom_fields")
      .select("id, workspace_id, label, field_type, options, is_visible_to_field")
      .in(
        "workspace_id",
        workspaces.map((w) => w.id),
      )
      .eq("is_active", true)
      .order("sort_order")
      .order("label"),
    loadAppointmentPlaces(db),
  ]);
  const fields = rows(f).filter((r) => seesAll || r.is_visible_to_field);
  return workspaces.map((w) => ({
    ...w,
    fields: fields
      .filter((r) => r.workspace_id === w.id)
      .map((r) => ({
        id: r.id as string,
        label: r.label as string,
        type: r.field_type as SheetField["type"],
        options: (r.options as string[] | null) ?? null,
      })),
    slotBranchIds: places.filter((p) => p.workspace_id === w.id).map((p) => p.branch_id),
  }));
}

export async function loadBoard(
  db: SupabaseClient,
  workspaceId: string,
  branchId: string | null,
): Promise<Board | null> {
  const { data, error } = await db.rpc("workspace_board", {
    p_workspace_id: workspaceId,
    p_branch_id: branchId,
  });
  if (error || !data) return null;
  const board = data as Board;
  // Urgent jobs (Phase 3 section 8.2) come first and in red: the flag is read from the jobs
  // themselves, as the signed-in person, so the board read stays unchanged.
  const urgent = await loadUrgentIds(
    db,
    board.jobs.map((j) => j.id),
  );
  return { ...board, jobs: board.jobs.map((j) => ({ ...j, is_urgent: urgent.has(j.id) })) };
}

export async function loadSheet(db: SupabaseClient, jobId: string): Promise<Sheet | null> {
  const { data, error } = await db.rpc("job_sheet", { p_job_id: jobId });
  if (error || !data) return null;
  return data as Sheet;
}

/** One trip with its orders and its total, or null when the person may see none of its orders. */
export async function loadTrip(db: SupabaseClient, tripId: string): Promise<TripSheet | null> {
  const { data, error } = await db.rpc("trip_sheet", { p_trip_id: tripId });
  if (error) throw new Error(`trip_sheet: ${error.code}`);
  return (data as TripSheet | null) ?? null;
}

/** The saved addresses an order can be moved to: its customer's own, with the order's always there. */
export async function loadSavedAddresses(
  db: SupabaseClient,
  sheet: Pick<Sheet, "job" | "address">,
): Promise<Array<{ id: string; text: string }>> {
  const r = await db
    .from("customer_addresses")
    .select("id, address_text, pin_code, landmark, label, label_text")
    .eq("customer_id", sheet.job.customer_id)
    .is("deleted_at", null)
    .is("erased_at", null)
    .order("is_default", { ascending: false })
    .order("created_at")
    .limit(50);
  const list = rows(r).map((a) => ({ id: a.id as string, text: addressChoice(a) }));
  const own = sheet.address;
  return own && !list.some((a) => a.id === own.id)
    ? [{ id: own.id, text: addressChoice(own) }, ...list]
    : list;
}

export interface BinItem {
  id: string;
  recordTable: string;
  customerId: string | null;
  jobId: string | null;
  deletedAt: string;
  reason: string | null;
}

/** What is in the recycle bin and can still come back (90 days). */
export async function loadRecycleBin(db: SupabaseClient): Promise<BinItem[]> {
  const since = new Date(Date.now() - 90 * 86400_000).toISOString();
  const r = await db
    .from("recycle_bin")
    .select("id, record_table, customer_id, job_id, deleted_at, delete_reason, restored_at")
    .is("restored_at", null)
    .gte("deleted_at", since)
    .order("deleted_at", { ascending: false })
    .limit(200);
  return rows(r).map((x) => ({
    id: x.id as string,
    recordTable: x.record_table as string,
    customerId: (x.customer_id as string) ?? null,
    jobId: (x.job_id as string) ?? null,
    deletedAt: x.deleted_at as string,
    reason: (x.delete_reason as string) ?? null,
  }));
}

/**
 * The Quick Entry buttons for the top bar (DL-5100). One read (with the button's workspace, its
 * branch links, each branch and the workspaces that branch offers), so every page pays a single
 * extra trip. Read as the signed-in person, so row rules keep it to their company; only call it
 * for people allowed to make first entries.
 */
export async function loadTopQuickButtons(
  db: SupabaseClient,
  branchIds: string[],
): Promise<TopQuickButton[]> {
  if (!branchIds.length) return [];
  const r = await db
    .from("quick_entry_buttons")
    .select(
      "id, workspace_id, label, colour, icon, is_active, sort_order, workspaces(id, display_name, is_active, sort_order), quick_entry_button_branches(button_id, branch_id, is_enabled, branches(id, name, is_active, branch_workspaces(branch_id, workspace_id, is_enabled)))",
    )
    .eq("is_active", true);
  return pickTopQuickButtons({ myBranchIds: branchIds, ...flattenTopQuick(rows(r)) });
}

/**
 * Flags, staff notes, which files this person may take away and the whole history of one order
 * (DL-5901..5907). Null when they may not see the order, or for Support looking in. The phone page
 * leaves the history out.
 */
export async function loadExtras(
  db: SupabaseClient,
  jobId: string,
  withHistory = true,
): Promise<JobExtras | null> {
  const { data, error } = await db.rpc("job_extras", { p_job_id: jobId, p_history: withHistory });
  if (error) throw new Error(`job_extras: ${error.code}`);
  return (data as JobExtras | null) ?? null;
}
