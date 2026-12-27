import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { StaffAccess } from "@/core/auth/access";
import {
  winBackArgs,
  type FollowUpItem,
  type FollowUpList,
  type LeadDetail,
  type LeadList,
  type Option,
  type WinBackFilters,
  type WinBackList,
  type WinBackSettings,
} from "../model";

// Reads for the leads screens. All run as the signed-in person (the caller passes the user's
// database connection): the tables' row level security decides which leads, calls and follow-up
// items they see.

export interface LeadsViewer {
  staffId: string;
  /** "Work leads (own)": My leads, add a lead, the call screen. */
  works: boolean;
  /** "Import and assign leads": All leads, import, assign, add for anyone. */
  manages: boolean;
  /** "View queue": the desk sees deferred first entries on the Follow-up list. */
  desk: boolean;
  timeZone: string;
  countryCode: string;
}

export interface LeadsContext {
  branches: Option[];
  workspaces: Option[];
}

export async function leadsViewer(db: SupabaseClient, me: StaffAccess): Promise<LeadsViewer> {
  const has = (k: string) => me.isOwner || k in me.permissions;
  const { data } = await db
    .from("tenant_settings")
    .select("time_zone, phone_country_code")
    .eq("tenant_id", me.tenantId)
    .maybeSingle();
  const s = (data ?? {}) as { time_zone?: string; phone_country_code?: string };
  return {
    staffId: me.staffId,
    works: has("leads.work_own"),
    manages: has("leads.import_assign"),
    desk: has("jobs.view_queue"),
    timeZone: s.time_zone ?? "Asia/Kolkata",
    countryCode: s.phone_country_code ?? "+91",
  };
}

/** Branches the person works in and the company's active workspaces (for forms and filters). */
export async function loadLeadsContext(
  db: SupabaseClient,
  branchIds: string[],
): Promise<LeadsContext> {
  const [b, w] = await Promise.all([
    db.from("branches").select("id, name").eq("is_active", true).order("name"),
    db
      .from("workspaces")
      .select("id, display_name, sort_order")
      .eq("is_active", true)
      .order("sort_order"),
  ]);
  const mine = new Set(branchIds);
  return {
    branches: ((b.data ?? []) as Array<{ id: string; name: string }>)
      .filter((r) => mine.has(r.id))
      .map((r) => ({ id: r.id, name: r.name })),
    workspaces: ((w.data ?? []) as Array<{ id: string; display_name: string }>).map((r) => ({
      id: r.id,
      name: r.display_name,
    })),
  };
}

export async function loadLeads(
  db: SupabaseClient,
  args: Record<string, unknown>,
): Promise<LeadList> {
  const { data, error } = await db.rpc("leads_list", { p: args });
  if (error || !data) return { rows: [], total: 0 };
  return data as LeadList;
}

export async function loadLead(db: SupabaseClient, id: string): Promise<LeadDetail | null> {
  const { data, error } = await db.rpc("lead_detail", { p_lead_id: id });
  if (error || !data) return null;
  return data as LeadDetail;
}

export async function loadFollowUps(db: SupabaseClient, mine: boolean): Promise<FollowUpList> {
  const { data, error } = await db.rpc("follow_up_list", { p: { mine } });
  if (error || !data) return { rows: [] };
  return data as FollowUpList;
}

export async function loadFollowUpItem(
  db: SupabaseClient,
  id: string,
): Promise<FollowUpItem | null> {
  const { data, error } = await db.rpc("follow_up_item_detail", { p_item_id: id });
  if (error || !data) return null;
  return data as FollowUpItem;
}

export async function loadOwnerOptions(db: SupabaseClient, branchId: string): Promise<Option[]> {
  const { data, error } = await db.rpc("lead_owner_options", { p_branch_id: branchId });
  if (error || !data) return [];
  return (data as Array<{ id: string; full_name: string }>).map((r) => ({
    id: r.id,
    name: r.full_name,
  }));
}

/** Customers without a finished order for the company's number of days, one page of them. */
export async function loadWinBack(db: SupabaseClient, f: WinBackFilters): Promise<WinBackList> {
  const { data, error } = await db.rpc("win_back_list", { p: winBackArgs(f) });
  if (error || !data) return { rows: [], total: 0, failed: true };
  return data as WinBackList;
}

export async function loadWinBackSettings(
  db: SupabaseClient,
  tenantId: string,
): Promise<WinBackSettings | null> {
  const { data, error } = await db
    .from("tenant_settings")
    .select("win_back_lapse_days, is_win_back_per_workspace")
    .eq("tenant_id", tenantId)
    .maybeSingle();
  if (error || !data) return null;
  return {
    lapseDays: Number(data.win_back_lapse_days),
    perWorkspace: data.is_win_back_per_workspace === true,
  };
}
