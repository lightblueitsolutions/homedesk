import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import { linkAnswer } from "@/core/auth/link-read";
import { serverKeyClient } from "@/core/auth/supabase";
import {
  isWalletCode,
  type CustomerMemberships,
  type MembershipsForJob,
  type PackagesList,
  type WalletPage,
} from "../model";

// Reads run as the signed-in person; the database decides what they may see (null = nothing).

export async function loadPackages(db: SupabaseClient): Promise<PackagesList | null> {
  const r = await db.rpc("membership_packages_list");
  return r.error ? null : ((r.data as PackagesList | null) ?? null);
}

export async function loadCustomerMemberships(
  db: SupabaseClient,
  customerId: string,
): Promise<CustomerMemberships | null> {
  const r = await db.rpc("customer_memberships_read", { p_customer_id: customerId });
  return r.error ? null : ((r.data as CustomerMemberships | null) ?? null);
}

export async function loadMembershipsForJob(
  db: SupabaseClient,
  jobId: string,
): Promise<MembershipsForJob | null> {
  const r = await db.rpc("memberships_for_job", { p_job_id: jobId });
  return r.error ? null : ((r.data as MembershipsForJob | null) ?? null);
}

/** The shared wallet page: nobody is signed in, so the server reads it with the link's code only. */
export async function loadWalletPage(code: string): Promise<WalletPage> {
  if (!isWalletCode(code)) return { state: "not_found" };
  const answer = await serverKeyClient().rpc("wallet_shared", { p_token: code });
  return linkAnswer<WalletPage>("wallet_shared", answer);
}
