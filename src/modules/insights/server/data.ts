import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { Dashboard, DashboardAccess } from "../model";

// Reads for the dashboard and the Owner's access screen. Both run as the signed-in person (the
// caller passes the user's database connection): the database decides which branches and roles
// they may see, and hands out figures only.

export async function loadDashboard(
  db: SupabaseClient,
  day: string | null,
  branchId: string | null,
): Promise<Dashboard | null> {
  const { data, error } = await db.rpc("dashboard_day", { p_day: day, p_branch_id: branchId });
  if (error || !data) return null;
  return data as Dashboard;
}

export async function loadDashboardAccess(db: SupabaseClient): Promise<DashboardAccess | null> {
  const { data, error } = await db.rpc("dashboard_access");
  if (error || !data) return null;
  return data as DashboardAccess;
}
