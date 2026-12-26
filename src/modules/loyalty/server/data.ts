import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import { isSmsConfigured } from "@/modules/sms/server/gateway";
import type { LoyaltySettings, PointsCustomer, PointsEndingList, PointsForJob } from "../model";

// Reads run as the signed-in person; the database decides what they may see (null = nothing).

export async function loadLoyaltySettings(
  db: SupabaseClient,
  tenantId: string,
): Promise<LoyaltySettings | null> {
  const r = await db
    .from("loyalty_settings")
    .select(
      "is_loyalty_on, earn_percent, no_earn_workspace_ids, is_earn_on_pay_later, expiry_months, is_voucher_with_points, min_redeem_points",
    )
    .eq("tenant_id", tenantId)
    .maybeSingle();
  if (r.error || !r.data) return null;
  const d = r.data as Record<string, unknown>;
  return {
    is_loyalty_on: Boolean(d.is_loyalty_on),
    earn_percent: Number(d.earn_percent),
    no_earn_workspace_ids: (d.no_earn_workspace_ids as string[] | null) ?? [],
    is_earn_on_pay_later: Boolean(d.is_earn_on_pay_later),
    expiry_months: d.expiry_months === null ? null : Number(d.expiry_months),
    is_voucher_with_points: Boolean(d.is_voucher_with_points),
    min_redeem_points: Number(d.min_redeem_points),
  };
}

export async function loadPointsCustomer(
  db: SupabaseClient,
  customerId: string,
): Promise<PointsCustomer | null> {
  const r = await db.rpc("points_customer", { p_customer_id: customerId });
  return r.error ? null : ((r.data as PointsCustomer | null) ?? null);
}

/** Who loses points within 7 days; null for people who may not see every customer's points. */
export async function loadPointsEnding(db: SupabaseClient): Promise<PointsEndingList | null> {
  const r = await db.rpc("points_expiring");
  return r.error ? null : ((r.data as PointsEndingList | null) ?? null);
}

export async function loadPointsForJob(
  db: SupabaseClient,
  jobId: string,
): Promise<PointsForJob | null> {
  const r = await db.rpc("points_for_job", { p_job_id: jobId });
  const d = r.error ? null : ((r.data as PointsForJob | null) ?? null);
  // The database knows credits and texts; only the server knows whether the gateway is set up
  // (DL-976). Until it is, the card offers the manager route instead of a code that never comes.
  if (d && "can_send_code" in d && !isSmsConfigured()) return { ...d, can_send_code: false };
  return d;
}
