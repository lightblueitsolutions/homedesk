import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { CustomerOffers, JobOffers, OffersSettings } from "../model";

// Reads run as the signed-in person; the database decides what they may see (null = nothing).

export async function loadOffersSettings(db: SupabaseClient): Promise<OffersSettings | null> {
  const { data, error } = await db.rpc("offers_settings");
  return error || !data ? null : (data as OffersSettings);
}

export async function loadJobOffers(db: SupabaseClient, jobId: string): Promise<JobOffers | null> {
  const { data, error } = await db.rpc("offers_job_panel", { p_job_id: jobId });
  return error || !data ? null : (data as JobOffers);
}

export async function loadCustomerOffers(
  db: SupabaseClient,
  customerId: string,
): Promise<CustomerOffers | null> {
  const { data, error } = await db.rpc("offers_customer", { p_customer_id: customerId });
  return error || !data ? null : (data as CustomerOffers);
}

/** The ids of the given jobs that are Urgent (row level security on jobs applies). */
export async function loadUrgentIds(db: SupabaseClient, jobIds: string[]): Promise<Set<string>> {
  if (!jobIds.length) return new Set();
  const { data } = await db.from("jobs").select("id").eq("is_urgent", true).in("id", jobIds);
  return new Set(((data ?? []) as Array<{ id: string }>).map((r) => r.id));
}
