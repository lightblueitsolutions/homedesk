import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { CallList, CallPage, FormData, ListFilters, PlanList, PlanPage } from "../model";

// Reads for the recurring order screens. All run as the signed-in person (the caller passes the
// user's database connection): the tables' row level security decides what they see. A company
// that has recurring orders switched off gets null from every one of them.

export async function loadPlans(
  db: SupabaseClient,
  f: Partial<ListFilters> & { customerId?: string },
): Promise<PlanList | null> {
  const { data, error } = await db.rpc("recurring_list", {
    p: {
      view: f.view ?? "all",
      plan_type: f.planType ?? "",
      workspace_id: f.workspaceId ?? "",
      branch_id: f.branchId ?? "",
      customer_id: f.customerId ?? "",
      search: f.search ?? "",
      page: f.page ?? 1,
    },
  });
  return error || !data ? null : (data as PlanList);
}

export async function loadPlan(db: SupabaseClient, id: string): Promise<PlanPage | null> {
  const { data, error } = await db.rpc("recurring_plan_page", { p_plan_id: id });
  return error || !data ? null : (data as PlanPage);
}

export async function loadForm(
  db: SupabaseClient,
  from: { customer_id?: string; job_id?: string; plan_id?: string },
): Promise<FormData | null> {
  const { data, error } = await db.rpc("recurring_form", { p: from });
  return error || !data ? null : (data as FormData);
}

export async function loadCalls(
  db: SupabaseClient,
  f: { mine?: boolean; branchId?: string },
): Promise<CallList | null> {
  const { data, error } = await db.rpc("recurring_calls", {
    p: { mine: Boolean(f.mine), branch_id: f.branchId ?? "" },
  });
  return error || !data ? null : (data as CallList);
}

export async function loadCall(db: SupabaseClient, id: string): Promise<CallPage | null> {
  const { data, error } = await db.rpc("recurring_call_page", { p_item_id: id });
  return error || !data ? null : (data as CallPage);
}

/** How many months a recurring order of this company may run at most. */
export async function loadMaxMonths(db: SupabaseClient, tenantId: string): Promise<number> {
  const { data, error } = await db
    .from("tenant_settings")
    .select("recurring_max_months")
    .eq("tenant_id", tenantId)
    .maybeSingle();
  // Never the standard number in place of the company's own: the page would offer to save it.
  if (error) throw error;
  return (data as { recurring_max_months?: number } | null)?.recurring_max_months ?? 12;
}
