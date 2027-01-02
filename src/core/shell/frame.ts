import type { SupabaseClient } from "@supabase/supabase-js";

/** What the frame around every staff page shows, as public.staff_frame gives it (DL-5752). */
export interface StaffFrame {
  settings: Record<string, unknown> | null;
  /** The formats of the location picked in the top bar, when the person may see it. */
  branch_formats: Record<string, unknown> | null;
  rail_tone: string | null;
  plan: unknown;
  landing: string | null;
  branches: Array<{ id: string; name: string; short_name: string | null; is_active: boolean }>;
  workspaces: Array<{ id: string; display_name: string; sort_order: number }>;
  branch_workspaces: Array<{ branch_id: string; workspace_id: string }>;
  buttons: Array<Record<string, unknown>>;
  button_branches: Array<Record<string, unknown>>;
  /** Pending leads the person may see, per workspace. */
  pending: Record<string, number>;
  my_leads: number;
  complaints: number;
}

/**
 * Everything the frame needs in one trip to the database, read as the signed-in person: row rules
 * decide each row, as they did when these were about thirteen questions. When it cannot be read the
 * page still opens, without numbers in the menu and with phone numbers hidden.
 */
export async function loadStaffFrame(
  db: SupabaseClient,
  branchId: string | null,
): Promise<StaffFrame | null> {
  const { data, error } = await db.rpc("staff_frame", { p_branch_id: branchId });
  return error || !data ? null : (data as StaffFrame);
}
