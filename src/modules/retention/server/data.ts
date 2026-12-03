import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import { fromRow, type RetentionSettings } from "../model";

/**
 * The company's clean-up limits, read as the signed-in person. Row level security shows the row
 * to the Owner only, so anyone else gets null (the page then shows nothing).
 */
export async function loadRetentionSettings(
  db: SupabaseClient,
  tenantId: string,
): Promise<RetentionSettings | null> {
  const { data, error } = await db
    .from("retention_settings")
    .select("photo_months, location_history_days, last_run_at")
    .eq("tenant_id", tenantId)
    .maybeSingle();
  if (error) return null;
  return fromRow(data as Record<string, unknown> | null);
}
