import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import {
  parseCampaigns,
  parsePoints,
  parseVouchers,
  type CampaignsReport,
  type PointsReport,
  type ReportFilters,
  type VouchersReport,
} from "../model";

// Reads for the three reports. Each one is a database function that runs as the signed-in person:
// the database decides whether they may view reports and which branches they see, and hands out
// totals only. A refusal or a failed read gives null, never another person's figures.

const args = (f: ReportFilters) => ({
  p_from: f.from,
  p_to: f.to,
  p_branch_id: f.branchId,
  p_type_label: f.branchId ? null : (f.typeLabel ?? null),
});

export async function loadPointsReport(
  db: SupabaseClient,
  f: ReportFilters,
): Promise<PointsReport | null> {
  const { data, error } = await db.rpc("report_points", args(f));
  return error ? null : parsePoints(data);
}

export async function loadVouchersReport(
  db: SupabaseClient,
  f: ReportFilters,
): Promise<VouchersReport | null> {
  const { data, error } = await db.rpc("report_vouchers", args(f));
  return error ? null : parseVouchers(data);
}

export async function loadCampaignsReport(
  db: SupabaseClient,
  f: ReportFilters,
): Promise<CampaignsReport | null> {
  const { data, error } = await db.rpc("report_campaigns", args(f));
  return error ? null : parseCampaigns(data);
}

/**
 * Loads a report, and when the chosen location is one the person may not see, falls back to what
 * they see without a choice (the same way the dashboard does).
 */
export async function loadWithFallback<T>(
  load: (db: SupabaseClient, f: ReportFilters) => Promise<T | null>,
  db: SupabaseClient,
  f: ReportFilters,
): Promise<T | null> {
  return (
    (await load(db, f)) ??
    (f.branchId || f.typeLabel
      ? await load(db, { ...f, branchId: null, typeLabel: undefined })
      : null)
  );
}
