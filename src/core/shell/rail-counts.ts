import type { SupabaseClient } from "@supabase/supabase-js";
import type { MenuWorkspace, RailCounts } from "./AppShell";

const PENDING_READ_LIMIT = 1000;

/** The menu's own numbers and rows, as read for one person. */
export interface MenuNumbers {
  railCounts: RailCounts;
  workspaces: MenuWorkspace[];
}

/** The pending leads still waiting, as the signed-in person may see them. */
const pendingLeads = (db: SupabaseClient, columns: string, options: { head: boolean }) =>
  db
    .from("jobs")
    .select(columns, { count: "exact", ...options })
    .eq("is_pending_lead", true)
    .is("completed_at", null)
    .is("cancelled_at", null);

/**
 * What the left menu shows beside its names.
 *
 * The small numbers: pending leads waiting on the workspace home (red), my open leads, and open
 * complaints. A count that cannot be read is simply left off; the menu never fails because of one.
 *
 * The workspaces as their own rows under Workspace home (Ibrahim, 3 Dec 2026), only for people who
 * may open it (`branchIds` is null for the others): the active ones switched on in at least one of
 * the person's branches, in the company's order (the same rule as the workspace home), each with
 * its waiting pending leads. On any failure the menu simply shows no workspace rows.
 *
 * All of it is read as the signed-in person, so row rules decide what is counted. The list of
 * pending leads carries its own full count, and each workspace carries the branches it is on in,
 * so neither is asked for a second time (DL-5744).
 */
export async function loadMenuNumbers(
  db: SupabaseClient,
  staffId: string,
  branchIds: readonly string[] | null,
): Promise<MenuNumbers> {
  const head = { count: "exact" as const, head: true };
  const [pending, leads, complaints, spaces] = await Promise.allSettled([
    branchIds
      ? pendingLeads(db, "workspace_id", { head: false }).limit(PENDING_READ_LIMIT)
      : pendingLeads(db, "id", { head: true }),
    db
      .from("leads")
      .select("id", head)
      .eq("owner_staff_id", staffId)
      .in("status", ["new", "follow_up"]),
    db.from("complaints").select("id", head).in("status", ["open", "in_progress", "reopened"]),
    branchIds
      ? db
          .from("workspaces")
          .select("id, display_name, sort_order, branch_workspaces(branch_id)")
          .eq("is_active", true)
          .eq("branch_workspaces.is_enabled", true)
          .order("sort_order")
      : Promise.resolve({ data: [], error: null }),
  ]);
  const n = (r: PromiseSettledResult<{ count: number | null; error: unknown }>) =>
    r.status === "fulfilled" && !r.value.error ? (r.value.count ?? 0) : 0;
  const railCounts: RailCounts = {};
  const p = n(pending);
  if (p > 0) railCounts["jobs-home"] = { count: p, alert: true };
  const l = n(leads);
  if (l > 0) railCounts["leads-mine"] = { count: l };
  const c = n(complaints);
  if (c > 0) railCounts["complaints-list"] = { count: c, alert: true };
  const workspaces = branchIds
    ? await menuWorkspaces(db, new Set(branchIds), rowsOf(spaces), rowsOf(pending))
    : [];
  return { railCounts, workspaces };
}

type Row = Record<string, unknown>;
const rowsOf = (r: PromiseSettledResult<{ data: unknown; error: unknown }>): Row[] =>
  r.status === "fulfilled" && !r.value.error && Array.isArray(r.value.data)
    ? (r.value.data as Row[])
    : [];

async function menuWorkspaces(
  db: SupabaseClient,
  mine: ReadonlySet<string>,
  spaces: Row[],
  pendingRows: Row[],
): Promise<MenuWorkspace[]> {
  const open = spaces.filter((w) =>
    ((w.branch_workspaces as Row[] | null) ?? []).some((l) => mine.has(l.branch_id as string)),
  );
  const waiting = new Map<string, number>();
  for (const j of pendingRows) {
    const id = j.workspace_id as string;
    waiting.set(id, (waiting.get(id) ?? 0) + 1);
  }
  // The list read stops at 1,000; only then count each workspace exactly, so the badge never
  // stops quietly at a limit (audit PERF-01, DL-5350). Daily auto-cancel keeps this rare.
  if (pendingRows.length >= PENDING_READ_LIMIT) {
    const ids = open.map((r) => r.id as string);
    const counts = await Promise.allSettled(
      ids.map((id) =>
        db
          .from("jobs")
          .select("id", { count: "exact", head: true })
          .eq("workspace_id", id)
          .eq("is_pending_lead", true)
          .is("completed_at", null)
          .is("cancelled_at", null),
      ),
    );
    ids.forEach((id, i) => {
      const c = counts[i];
      const n = c?.status === "fulfilled" ? c.value.count : null;
      if (typeof n === "number") waiting.set(id, n);
    });
  }
  return open.map((r) => ({
    id: r.id as string,
    name: r.display_name as string,
    pending: waiting.get(r.id as string) ?? 0,
  }));
}
