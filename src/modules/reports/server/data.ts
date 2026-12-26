import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import type {
  CustomerReport,
  OwnOptions,
  OwnReport,
  ReportFile,
  ReportFilters,
  ReportList,
  ReportOptions,
  ReportPage,
  Words,
} from "../model";
import { customerWords } from "../model";

// Reads for the Reports page. Each is a database function that runs as the signed-in person: the
// database decides which reports, locations, rows and columns they get. A refusal or a failed read
// gives null, never another person's figures.

async function read<T>(
  db: SupabaseClient,
  name: string,
  args: Record<string, unknown> = {},
): Promise<T | null> {
  const { data, error } = await db.rpc(name, args);
  return error ? null : ((data as T | null) ?? null);
}

export const PAGE_SIZE = 50;

export const loadReportList = (db: SupabaseClient) => read<ReportList>(db, "report_list");
export const loadReportOptions = (db: SupabaseClient, key: string) =>
  read<ReportOptions>(db, "report_options", { p_key: key });
export const loadReport = (db: SupabaseClient, key: string, filters: ReportFilters, page: number) =>
  read<ReportPage | CustomerReport>(db, "report_run", {
    p_key: key,
    p_filters: filters,
    p_page: page,
    p_size: PAGE_SIZE,
  });
export const loadOwnReports = (db: SupabaseClient) => read<OwnReport[]>(db, "own_report_list");
export const loadOwnOptions = (db: SupabaseClient) => read<OwnOptions>(db, "own_report_options");
export const loadOwnReport = (
  db: SupabaseClient,
  id: string,
  filters: ReportFilters,
  page: number,
) =>
  read<ReportPage>(db, "own_report_run", {
    p_id: id,
    p_filters: filters,
    p_page: page,
    p_size: PAGE_SIZE,
  });
export const loadFiles = async (db: SupabaseClient) =>
  (await read<ReportFile[]>(db, "report_files")) ?? [];

/** The company's own word for a customer. */
export async function loadWords(db: SupabaseClient, tenantId: string): Promise<Words> {
  const { data } = await db
    .from("tenant_settings")
    .select("customer_label_singular, customer_label_plural")
    .eq("tenant_id", tenantId)
    .maybeSingle();
  return customerWords(data?.customer_label_singular, data?.customer_label_plural);
}
