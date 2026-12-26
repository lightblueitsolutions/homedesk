import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import { getRegionalSettings } from "@/core/regional/server";
import {
  HISTORY_PAGE,
  ROWS_PAGE,
  type History,
  type Place,
  type ResultKind,
  type ResultRow,
  type Upload,
} from "../model";

/** The locations this person may match for, with the columns used last time. The database decides. */
export async function loadPlaces(db: SupabaseClient, tenantId: string): Promise<Place[]> {
  const { data, error } = await db.rpc("reconciliation_places");
  if (error) throw error;
  return Promise.all(
    ((data as Place[] | null) ?? []).map(async (p) =>
      p.own_format ? { ...p, settings: await getRegionalSettings(tenantId, p.id) } : p,
    ),
  );
}

export async function loadHistory(db: SupabaseClient, page: number): Promise<History> {
  const { data, error } = await db.rpc("reconciliation_history", {
    p_limit: HISTORY_PAGE,
    p_offset: (page - 1) * HISTORY_PAGE,
  });
  if (error) throw error;
  return data as History;
}

/** One saved result, or null when there is none this person may see. */
export async function loadUpload(db: SupabaseClient, id: string): Promise<Upload | null> {
  const { data, error } = await db.rpc("reconciliation_history", { p_id: id });
  if (error) throw error;
  return (data as History).items[0] ?? null;
}

/** Whether this person may have the result as a file. The download itself asks again. */
export async function mayDownload(db: SupabaseClient, id: string): Promise<boolean> {
  const { data, error } = await db.rpc("reconciliation_may_download", { p_id: id });
  if (error) throw error;
  return data === true;
}

export async function loadRows(
  db: SupabaseClient,
  uploadId: string,
  kind: ResultKind,
  page: number,
  size: number = ROWS_PAGE,
): Promise<ResultRow[]> {
  const from = (page - 1) * size;
  const { data, error } = await db
    .from("reconciliation_rows")
    .select(
      "id, result, invoice_number, homedesk_number, file_row_number, file_lines, billing_amount, billing_on, homedesk_amount, orders, problem, hint, hint_value",
    )
    .eq("upload_id", uploadId)
    .eq("result", kind)
    // The file's own order; what only HomeDesk has, by its number.
    .order("file_row_number", { ascending: true, nullsFirst: false })
    .order("invoice_number", { ascending: true })
    .order("id", { ascending: true })
    .range(from, from + size - 1);
  if (error) throw error;
  return data as ResultRow[];
}
