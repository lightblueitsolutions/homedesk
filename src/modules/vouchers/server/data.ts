import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { VoucherRow, VouchersForJob } from "../model";

// Reads run as the signed-in person; the database decides what they may see (null = nothing).

export interface Named {
  id: string;
  name: string;
}

/** The managers' voucher list with what each has given; null for anyone else. */
export async function loadVoucherList(db: SupabaseClient): Promise<VoucherRow[] | null> {
  const r = await db.rpc("voucher_list");
  return r.error || !Array.isArray(r.data) ? null : (r.data as VoucherRow[]);
}

/** What the job card needs to offer a voucher; null when the person cannot see the job. */
export async function loadVouchersForJob(
  db: SupabaseClient,
  jobId: string,
): Promise<VouchersForJob | null> {
  const r = await db.rpc("vouchers_for_job", { p_job_id: jobId });
  return r.error ? null : ((r.data as VouchersForJob | null) ?? null);
}

/** The company's workspaces by the name it shows, in its own order. */
export async function loadWorkspaceNames(db: SupabaseClient, tenantId: string): Promise<Named[]> {
  const { data } = await db
    .from("workspaces")
    .select("id, display_name")
    .eq("tenant_id", tenantId)
    .order("sort_order");
  return ((data ?? []) as { id: string; display_name: string }[]).map((w) => ({
    id: w.id,
    name: w.display_name,
  }));
}

/** The voucher form's lists: workspaces, branches and roles of the company. */
export async function loadVoucherFormLists(
  db: SupabaseClient,
  tenantId: string,
): Promise<{
  workspaces: Named[];
  branches: Named[];
  roles: (Named & { base_key: string | null })[];
}> {
  const [workspaces, b, r] = await Promise.all([
    loadWorkspaceNames(db, tenantId),
    db.from("branches").select("id, name").eq("tenant_id", tenantId).order("name"),
    db.from("roles").select("id, name, base_key").eq("tenant_id", tenantId).order("name"),
  ]);
  return {
    workspaces,
    branches: (b.data ?? []) as Named[],
    roles: (r.data ?? []) as (Named & { base_key: string | null })[],
  };
}

/** Mobile numbers of the named customers of the given vouchers, by customer id. */
export async function loadNamedMobiles(
  db: SupabaseClient,
  ids: string[],
): Promise<Record<string, string>> {
  if (!ids.length) return {};
  const { data } = await db.from("customers").select("id, mobile").in("id", ids);
  return Object.fromEntries(
    ((data ?? []) as { id: string; mobile: string | null }[]).map((c) => [c.id, c.mobile ?? ""]),
  );
}

/** The automatic VIP amount (null: VIP is set by hand only). */
export async function loadVipAmount(db: SupabaseClient, tenantId: string): Promise<number | null> {
  const { data } = await db
    .from("vip_settings")
    .select("auto_vip_sales_amount")
    .eq("tenant_id", tenantId)
    .maybeSingle();
  const v = (data as { auto_vip_sales_amount?: number | string | null } | null)
    ?.auto_vip_sales_amount;
  return v === null || v === undefined ? null : Number(v);
}

/** A customer's VIP state for Customer 360. */
export async function loadCustomerVip(
  db: SupabaseClient,
  customerId: string,
): Promise<{ is_vip: boolean; vip_since: string | null } | null> {
  const { data } = await db
    .from("customers")
    .select("is_vip, vip_since")
    .eq("id", customerId)
    .maybeSingle();
  if (!data) return null;
  const d = data as { is_vip: boolean; vip_since: string | null };
  return { is_vip: Boolean(d.is_vip), vip_since: d.vip_since };
}
