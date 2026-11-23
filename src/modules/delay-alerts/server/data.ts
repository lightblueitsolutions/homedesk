import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import { fromRow, type DelaySettings } from "../model";

/** Each workspace's delay alert settings, read as the signed-in person (row level security). */
export async function loadDelaySettings(db: SupabaseClient): Promise<DelaySettings[]> {
  const [s, w] = await Promise.all([
    db
      .from("delay_alert_settings")
      .select(
        "id, workspace_id, dispatch_within_minutes, complete_within_minutes, is_assigned_alerted, is_branch_manager_alerted, is_receptionist_alerted",
      ),
    db.from("workspaces").select("id, display_name, is_active, sort_order").order("sort_order"),
  ]);
  const settings = (Array.isArray(s.data) ? s.data : []) as Array<Record<string, unknown>>;
  const workspaces = (Array.isArray(w.data) ? w.data : []) as Array<Record<string, unknown>>;
  return workspaces.flatMap((ws) => {
    const row = settings.find((r) => r.workspace_id === ws.id);
    return row ? [fromRow(row, ws.display_name as string, Boolean(ws.is_active))] : [];
  });
}
