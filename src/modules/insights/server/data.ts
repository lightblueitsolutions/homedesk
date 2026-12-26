import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { Dashboard, DashboardAccess, DashboardMore, DashboardQuery } from "../model";

// Reads for the dashboard and the Owner's access screen. Both run as the signed-in person (the
// caller passes the user's database connection): the database decides which branches and roles
// they may see, and hands out figures only.

/** The figures of a period and the further ones, read side by side. */
export async function loadDashboard(
  db: SupabaseClient,
  q: DashboardQuery,
): Promise<Dashboard | null> {
  const args = {
    p_from: q.from,
    p_to: q.to,
    p_branch_id: q.branchId,
    p_workspace_ids: q.workspaceId ? [q.workspaceId] : null,
  };
  const [board, more] = await Promise.all([
    db.rpc("dashboard_range", args),
    db.rpc("dashboard_more", args),
  ]);
  if (board.error || !board.data) return null;
  return {
    ...(board.data as Omit<Dashboard, "more" | "workspace_id">),
    workspace_id: q.workspaceId,
    // Without the further figures the page still shows the main ones.
    more: more.error ? null : ((more.data as DashboardMore | null) ?? null),
  };
}

export async function loadDashboardAccess(db: SupabaseClient): Promise<DashboardAccess | null> {
  const { data, error } = await db.rpc("dashboard_access");
  if (error || !data) return null;
  return data as DashboardAccess;
}
