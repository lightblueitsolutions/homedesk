"use server";

import { userClient } from "@/core/auth/supabase";

/**
 * Counts one staff map load for the company (Phase 1 section 8.4). The database takes the company
 * and the person from the session, and counts one person at most once a minute.
 */
export async function countMapLoad(): Promise<void> {
  const db = await userClient();
  await db.rpc("field_count_job_map");
}
