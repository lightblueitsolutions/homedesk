import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";

// What everything that makes a stored file uses: the report files and the full company download.

export const REPORT_FILES = "report-files";
export type Db = Pick<SupabaseClient, "rpc" | "storage">;

/** A refusal with a word the person's page can explain. */
export class FileRefused extends Error {}

export async function call<T>(db: Db, name: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await db.rpc(name, args);
  if (error) throw new FileRefused(error.hint || "failed");
  return data as T;
}
