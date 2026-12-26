import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import type {
  CategoryRow,
  ComplaintDetail,
  ComplaintList,
  ComplaintOptions,
  ComplaintPhotos,
  EscalationSettings,
  JobComplaintsPanelData,
  ListView,
  Option,
  OrderPick,
} from "../model";

// Reads for the complaint screens. All run as the signed-in person (the caller passes the user's
// database connection): the tables' row level security decides which complaints, customers and
// jobs they see.

export async function loadComplaints(
  db: SupabaseClient,
  args: { view: ListView; mine?: boolean; q?: string; branchId?: string },
): Promise<ComplaintList | null> {
  const { data, error } = await db.rpc("complaints_list", {
    p_args: {
      view: args.view,
      mine: Boolean(args.mine),
      q: args.q ?? "",
      branch_id: args.branchId ?? "",
    },
  });
  if (error || !data) return null;
  return data as ComplaintList;
}

export async function loadComplaint(
  db: SupabaseClient,
  id: string,
): Promise<ComplaintDetail | null> {
  const { data, error } = await db.rpc("complaint_detail", { p_id: id });
  if (error || !data) return null;
  return data as ComplaintDetail;
}

export async function loadOptions(
  db: SupabaseClient,
  branchId: string,
): Promise<ComplaintOptions | null> {
  const { data, error } = await db.rpc("complaint_options", { p_branch_id: branchId });
  if (error || !data) return null;
  return data as ComplaintOptions;
}

export async function loadJobPanel(
  db: SupabaseClient,
  jobId: string,
): Promise<JobComplaintsPanelData | null> {
  const { data, error } = await db.rpc("complaints_job_panel", { p_job_id: jobId });
  if (error || !data) return null;
  return data as JobComplaintsPanelData;
}

/** The company's complaint categories, switched-off ones too (the settings screen). */
export async function loadCategories(db: SupabaseClient): Promise<CategoryRow[]> {
  const { data } = await db
    .from("choice_lists")
    .select("id, label, is_active, sort_order")
    .eq("list_key", "complaint_category")
    .order("sort_order")
    .order("label");
  return (data ?? []) as CategoryRow[];
}

export async function loadEscalationSettings(db: SupabaseClient): Promise<EscalationSettings> {
  const { data } = await db
    .from("escalation_settings")
    .select(
      "to_bm_hours, to_ow_hours, is_redo_incentive, is_redo_invoice_needed, is_redo_driver_pay",
    )
    .maybeSingle();
  const r = (data ?? {}) as Record<string, unknown>;
  return {
    toBmHours: Number(r.to_bm_hours ?? 24),
    toOwHours: Number(r.to_ow_hours ?? 48),
    isRedoIncentive: Boolean(r.is_redo_incentive),
    isRedoInvoiceNeeded: Boolean(r.is_redo_invoice_needed),
    isRedoDriverPay: r.is_redo_driver_pay !== false,
  };
}

/** Branches the person works in or manages, for the form when no job names one. */
export async function loadBranchOptions(
  db: SupabaseClient,
  branchIds: string[],
): Promise<Option[]> {
  const { data } = await db.from("branches").select("id, name").eq("is_active", true).order("name");
  const mine = new Set(branchIds);
  return ((data ?? []) as Array<{ id: string; name: string }>)
    .filter((b) => mine.size === 0 || mine.has(b.id))
    .map((b) => ({ id: b.id, name: b.name }));
}

/** A customer the screen opened with (from a job, a rating or a customer page). */
export async function loadCustomer(
  db: SupabaseClient,
  id: string,
): Promise<{ id: string; name: string | null; mobile: string | null } | null> {
  const { data } = await db.from("customers").select("id, name, mobile").eq("id", id).maybeSingle();
  return (data as { id: string; name: string | null; mobile: string | null } | null) ?? null;
}

/**
 * The customer's newest orders at the branches where the person works, to say which one a complaint
 * is about (P3-117). Read as the person: an order they may not see is not in the list.
 */
export async function loadCustomerOrders(
  db: SupabaseClient,
  customerId: string,
  branchIds: string[],
): Promise<OrderPick[]> {
  let q = db
    .from("jobs")
    .select("id, job_number, branch_id, created_at, workspaces(display_name)")
    .eq("customer_id", customerId)
    .order("created_at", { ascending: false })
    .limit(50);
  if (branchIds.length) q = q.in("branch_id", branchIds);
  const { data } = await q;
  return (
    (data ?? []) as unknown as Array<
      Omit<OrderPick, "workspace_name"> & { workspaces: { display_name: string } | null }
    >
  ).map(({ workspaces, ...o }) => ({ ...o, workspace_name: workspaces?.display_name ?? "" }));
}

/** A job (number, customer, branch) and the rating it came from, for the form's starting point. */
export async function loadJobContext(
  db: SupabaseClient,
  jobId: string,
): Promise<{ id: string; job_number: string; customer_id: string; branch_id: string } | null> {
  const { data } = await db
    .from("jobs")
    .select("id, job_number, customer_id, branch_id")
    .eq("id", jobId)
    .maybeSingle();
  return (
    (data as { id: string; job_number: string; customer_id: string; branch_id: string } | null) ??
    null
  );
}

export async function loadRatingJob(
  db: SupabaseClient,
  ratingId: string,
): Promise<{ id: string; job_id: string } | null> {
  const { data } = await db.from("ratings").select("id, job_id").eq("id", ratingId).maybeSingle();
  return (data as { id: string; job_id: string } | null) ?? null;
}

export async function loadPhotos(db: SupabaseClient, id: string): Promise<ComplaintPhotos | null> {
  const { data, error } = await db.rpc("complaint_photos", { p_complaint_id: id });
  if (error || !data) return null;
  return data as ComplaintPhotos;
}
