import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { OwnOptions, ReportOptions } from "../model";
import { loadOwnOptions, loadReportOptions } from "./data";

/** What the form for a report of one's own offers. Null when the person may make none. */
export async function loadOwnForm(
  db: SupabaseClient,
): Promise<{ own: OwnOptions; filterOptions: Record<string, ReportOptions> } | null> {
  const own = await loadOwnOptions(db);
  if (!own || own.bases.length === 0) return null;
  const options = await Promise.all(
    own.bases.map(async (b) => [b.base, await loadReportOptions(db, `base_${b.base}`)] as const),
  );
  return {
    own,
    filterOptions: Object.fromEntries(options.filter((o): o is [string, ReportOptions] => !!o[1])),
  };
}
