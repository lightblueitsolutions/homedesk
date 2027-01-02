import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import {
  suggestBatches,
  type Batch,
  type BatchJob,
  type ChecklistSetting,
  type JobChecklist,
  type WorkspaceStagesForChecklist,
} from "../model";
import { fetchAllRows } from "@/core/data/fetch-all";

// Reads for the field extras. Every one runs as the signed-in person (the caller passes the user's
// database connection), so row level security decides what comes back.

type Row = Record<string, unknown>;
const rows = (r: { data: unknown }): Row[] => (Array.isArray(r.data) ? (r.data as Row[]) : []);

/** The pin codes a branch serves, in order (empty: no area check). */
export async function loadPincodes(db: SupabaseClient, branchId: string): Promise<string[]> {
  const r = await db
    .from("branch_pincodes")
    .select("pin_code")
    .eq("branch_id", branchId)
    .order("pin_code")
    .limit(400);
  return rows(r).map((x) => x.pin_code as string);
}

/** Every workspace with its working stages, and the checklist items, for the settings screen. */
export async function loadChecklistSettings(
  db: SupabaseClient,
): Promise<{ workspaces: WorkspaceStagesForChecklist[]; items: ChecklistSetting[] }> {
  const [w, s, i] = await Promise.all([
    db.from("workspaces").select("id, display_name, sort_order").order("sort_order").limit(100),
    // Every row, page by page: no quiet cut at 1,000 (audit PERF-01, DL-5350).
    fetchAllRows((from, to) =>
      db
        .from("workspace_stages")
        .select("id, workspace_id, name, tag, sort_order, is_hidden")
        .eq("is_hidden", false)
        .in("tag", ["ready", "dispatched", "in_progress", "completed"])
        .order("sort_order")
        .order("id")
        .range(from, to),
    ).then((r) => ({ data: r.rows, error: r.error })),
    fetchAllRows((from, to) =>
      db
        .from("photo_checklist_items")
        .select("id, workspace_id, label, stage_id, sort_order, is_active")
        .order("sort_order")
        .order("created_at")
        .order("id")
        .range(from, to),
    ).then((r) => ({ data: r.rows, error: r.error })),
  ]);
  const stages = rows(s);
  return {
    workspaces: rows(w).map((x) => ({
      id: x.id as string,
      name: x.display_name as string,
      stages: stages
        .filter((st) => st.workspace_id === x.id)
        .map((st) => ({ id: st.id as string, name: st.name as string })),
    })),
    items: rows(i).map((x) => ({
      id: x.id as string,
      workspaceId: x.workspace_id as string,
      label: x.label as string,
      stageId: x.stage_id as string,
      sortOrder: x.sort_order as number,
      isActive: x.is_active as boolean,
    })),
  };
}

/**
 * An order's photo checklist with short-lived links for the photos that are stored. Null when the
 * person cannot see the order; an order whose workspace asks for no photos has no items.
 */
export async function loadJobChecklist(
  db: SupabaseClient,
  tenantId: string,
  jobId: string,
): Promise<JobChecklist | null> {
  const { data } = await db.rpc("job_checklist", { p_job_id: jobId });
  const d = data as {
    can_add: boolean;
    missing: number;
    items: Array<{
      id: string;
      label: string;
      stage: string;
      is_done: boolean;
      photos: Array<{
        id: string;
        storage_path: string;
        file_name: string | null;
        at: string;
        is_stored: boolean;
        can_remove: boolean;
      }>;
    }>;
  } | null;
  if (!d) return null;
  const paths = d.items.flatMap((i) =>
    i.photos
      .filter((p) => p.is_stored && p.storage_path.startsWith(`${tenantId}/customers/`))
      .map((p) => p.storage_path),
  );
  const urls: Record<string, string> = {};
  if (paths.length) {
    const signed = await db.storage.from("attachments").createSignedUrls(paths, 600);
    for (const row of signed.data ?? [])
      if (row.path && row.signedUrl) urls[row.path] = row.signedUrl;
  }
  return {
    canAdd: d.can_add,
    missing: d.missing,
    items: d.items.map((i) => ({
      id: i.id,
      label: i.label,
      stage: i.stage,
      isDone: i.is_done,
      photos: i.photos.map((p) => ({
        id: p.id,
        fileName: p.file_name,
        at: p.at,
        isStored: p.is_stored,
        canRemove: p.can_remove,
        url: urls[p.storage_path] ?? null,
      })),
    })),
  };
}

/** The branch's Ready jobs, grouped into suggested batches (Phase 3 section 12). Null: not allowed. */
export async function loadBatches(db: SupabaseClient, branchId: string): Promise<Batch[] | null> {
  const { data } = await db.rpc("route_batch_candidates", { p_branch_id: branchId });
  if (!Array.isArray(data)) return null;
  const num = (v: unknown) => (v === null || v === undefined ? null : Number(v));
  const jobs: BatchJob[] = (data as Row[]).map((x) => ({
    id: x.id as string,
    jobNumber: x.job_number as string,
    workspaceName: x.workspace_name as string,
    address: (x.address as string | null) ?? null,
    pinCode: (x.pin_code as string | null) ?? null,
    latitude: num(x.latitude),
    longitude: num(x.longitude),
    requestedWindow: (x.requested_window as string | null) ?? null,
    laterDay: (x.later_day as string | null) ?? null,
  }));
  return suggestBatches(jobs);
}
