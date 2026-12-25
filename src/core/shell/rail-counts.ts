import type { SupabaseClient } from "@supabase/supabase-js";
import type { MenuWorkspace, RailCounts } from "./AppShell";

const PENDING_READ_LIMIT = 1000;

/**
 * The small numbers on the left menu: pending leads waiting on the workspace home (red), my open
 * leads, and open complaints. Read as the signed-in person, so row rules decide what they count.
 * A count that cannot be read is simply left off; the menu never fails because of one.
 */
export async function loadRailCounts(db: SupabaseClient, staffId: string): Promise<RailCounts> {
  const head = { count: "exact" as const, head: true };
  const [pending, leads, complaints] = await Promise.allSettled([
    db
      .from("jobs")
      .select("id", head)
      .eq("is_pending_lead", true)
      .is("completed_at", null)
      .is("cancelled_at", null),
    db
      .from("leads")
      .select("id", head)
      .eq("owner_staff_id", staffId)
      .in("status", ["new", "follow_up"]),
    db.from("complaints").select("id", head).in("status", ["open", "in_progress", "reopened"]),
  ]);
  const n = (r: PromiseSettledResult<{ count: number | null; error: unknown }>) =>
    r.status === "fulfilled" && !r.value.error ? (r.value.count ?? 0) : 0;
  const out: RailCounts = {};
  const p = n(pending);
  if (p > 0) out["jobs-home"] = { count: p, alert: true };
  const l = n(leads);
  if (l > 0) out["leads-mine"] = { count: l };
  const c = n(complaints);
  if (c > 0) out["complaints-list"] = { count: c, alert: true };
  return out;
}

type Row = Record<string, unknown>;
const rowsOf = (r: PromiseSettledResult<{ data: unknown; error: unknown }>): Row[] =>
  r.status === "fulfilled" && !r.value.error && Array.isArray(r.value.data)
    ? (r.value.data as Row[])
    : [];

/**
 * The workspaces shown as their own rows under Workspace home (Ibrahim, 3 Dec 2026): the active
 * ones switched on in at least one of the person's branches, in the company's order (the same
 * rule as the workspace home), each with its waiting pending leads. Read as the signed-in person;
 * on any failure the menu simply shows no workspace rows.
 */
export async function loadMenuWorkspaces(
  db: SupabaseClient,
  branchIds: readonly string[],
): Promise<MenuWorkspace[]> {
  const [w, bw, pending] = await Promise.allSettled([
    db
      .from("workspaces")
      .select("id, display_name, sort_order")
      .eq("is_active", true)
      .order("sort_order"),
    db.from("branch_workspaces").select("branch_id, workspace_id").eq("is_enabled", true),
    db
      .from("jobs")
      .select("workspace_id")
      .eq("is_pending_lead", true)
      .is("completed_at", null)
      .is("cancelled_at", null)
      .limit(PENDING_READ_LIMIT),
  ]);
  const mine = new Set(branchIds);
  const open = new Set(
    rowsOf(bw)
      .filter((l) => mine.has(l.branch_id as string))
      .map((l) => l.workspace_id as string),
  );
  const waiting = new Map<string, number>();
  const pendingRows = rowsOf(pending);
  for (const j of pendingRows) {
    const id = j.workspace_id as string;
    waiting.set(id, (waiting.get(id) ?? 0) + 1);
  }
  // The list read stops at 1,000; only then count each workspace exactly, so the badge never
  // stops quietly at a limit (audit PERF-01, DL-5350). Daily auto-cancel keeps this rare.
  if (pendingRows.length >= PENDING_READ_LIMIT) {
    const ids = rowsOf(w)
      .map((r) => r.id as string)
      .filter((id) => open.has(id));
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
  return rowsOf(w)
    .filter((r) => open.has(r.id as string))
    .map((r) => ({
      id: r.id as string,
      name: r.display_name as string,
      pending: waiting.get(r.id as string) ?? 0,
    }));
}
