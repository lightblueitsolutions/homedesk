import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import { parseSetup, type SetupState } from "../model";

/** The company's wizard progress, read as the signed-in person (their own company only). */
export async function loadSetup(db: SupabaseClient, tenantId: string): Promise<SetupState> {
  const r = await db
    .from("tenant_setup")
    .select("done_steps, skipped_steps, finished_at")
    .eq("tenant_id", tenantId)
    .maybeSingle();
  return parseSetup(r.error ? null : r.data);
}
