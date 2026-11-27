import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import type {
  ModuleKey,
  ModuleState,
  PlanRow,
  PlatformRoleKey,
  PlatformUserRow,
  TenantListRow,
  TenantStatus,
} from "../model";
import { priceOrNull } from "../model";

// Reads for the platform console. Each runs as the signed-in platform user (the caller passes the
// user's own database connection), so the database decides what comes back: rows for a Super
// admin or Support user, nothing for anyone else.

type Row = Record<string, unknown>;
const rows = (r: { data: unknown }): Row[] => (Array.isArray(r.data) ? (r.data as Row[]) : []);
const num = (v: unknown): number | null => (v === null || v === undefined ? null : Number(v));
const str = (v: unknown): string | null => (v === null || v === undefined ? null : String(v));

export async function loadTenantList(db: SupabaseClient): Promise<TenantListRow[] | null> {
  const r = await db.rpc("platform_tenant_list");
  if (r.error) return null;
  return rows(r).map((x) => ({
    tenantId: String(x.tenant_id),
    displayName: String(x.display_name),
    legalName: String(x.legal_name),
    organisationId: String(x.organisation_id),
    planKey: str(x.plan_key),
    planName: str(x.plan_name),
    status: str(x.status) as TenantStatus | null,
    billingCycle: str(x.billing_cycle) as TenantListRow["billingCycle"],
    branchesUsed: Number(x.branches_used ?? 0),
    allowedBranches: num(x.allowed_branches),
    paidUntil: str(x.paid_until),
    smsCredits: num(x.sms_credits),
    mapLoadsThisMonth: Number(x.map_loads_this_month ?? 0),
    staffCount: Number(x.staff_count ?? 0),
    createdAt: String(x.created_at),
  }));
}

export async function loadTenantModules(
  db: SupabaseClient,
  tenantId: string,
): Promise<ModuleState[]> {
  const r = await db.rpc("platform_tenant_modules", { p_tenant_id: tenantId });
  return rows(r).map((x) => ({
    moduleKey: String(x.module_key) as ModuleKey,
    fromPlan: Boolean(x.from_plan),
    overrideState: String(x.override_state) as ModuleState["overrideState"],
    isOn: Boolean(x.is_on),
    isRequired: Boolean(x.is_required),
  }));
}

export interface Subscription {
  planKey: string | null;
  planName: string | null;
  billingCycle: "monthly" | "yearly";
  allowedBranches: number;
  paidUntil: string | null;
  status: TenantStatus;
  statusChangedAt: string;
  hasAppointmentsAddon: boolean;
  pendingPlanName: string | null;
  pendingPlanFrom: string | null;
  removalScheduledAt: string | null;
}

export async function loadSubscription(
  db: SupabaseClient,
  tenantId: string,
): Promise<Subscription | null> {
  const [s, plans] = await Promise.all([
    db
      .from("tenant_subscriptions")
      .select(
        "plan_id, billing_cycle, allowed_branches, paid_until, status, status_changed_at, has_appointments_addon, pending_plan_id, pending_plan_from, removal_scheduled_at",
      )
      .eq("tenant_id", tenantId)
      .maybeSingle(),
    db.from("plans").select("id, name, plan_key"),
  ]);
  const x = s.data as Row | null;
  if (!x) return null;
  const planName = new Map(rows(plans).map((p) => [String(p.id), String(p.name)]));
  const planKey = new Map(rows(plans).map((p) => [String(p.id), String(p.plan_key)]));
  return {
    planKey: planKey.get(String(x.plan_id)) ?? null,
    planName: planName.get(String(x.plan_id)) ?? null,
    billingCycle: x.billing_cycle as Subscription["billingCycle"],
    allowedBranches: Number(x.allowed_branches),
    paidUntil: str(x.paid_until),
    status: x.status as TenantStatus,
    statusChangedAt: String(x.status_changed_at),
    hasAppointmentsAddon: Boolean(x.has_appointments_addon),
    pendingPlanName: x.pending_plan_id ? (planName.get(String(x.pending_plan_id)) ?? null) : null,
    pendingPlanFrom: str(x.pending_plan_from),
    removalScheduledAt: str(x.removal_scheduled_at),
  };
}

export interface PaymentRow {
  id: string;
  reversesPaymentId: string | null;
  kind: "payment" | "reversal";
  paidOn: string;
  signedAmount: number;
  method: string;
  reference: string | null;
  periodFrom: string;
  periodTo: string;
  note: string | null;
}

export async function loadPayments(db: SupabaseClient, tenantId: string): Promise<PaymentRow[]> {
  const r = await db
    .from("subscription_payments")
    .select(
      "id, entry_kind, reverses_payment_id, paid_on, signed_amount, method, reference, period_from, period_to, note, created_at",
    )
    .eq("tenant_id", tenantId)
    .order("created_at", { ascending: false })
    .limit(50);
  return rows(r).map((x) => ({
    id: String(x.id),
    reversesPaymentId: str(x.reverses_payment_id),
    kind: x.entry_kind as PaymentRow["kind"],
    paidOn: String(x.paid_on),
    signedAmount: Number(x.signed_amount),
    method: String(x.method),
    reference: str(x.reference),
    periodFrom: String(x.period_from),
    periodTo: String(x.period_to),
    note: str(x.note),
  }));
}

export interface StatusChange {
  fromStatus: TenantStatus | null;
  toStatus: TenantStatus;
  reason: string;
  byKind: "super_admin" | "system";
  at: string;
}

export async function loadStatusHistory(
  db: SupabaseClient,
  tenantId: string,
): Promise<StatusChange[]> {
  const r = await db
    .from("tenant_status_history")
    .select("from_status, to_status, reason, changed_by_kind, created_at")
    .eq("tenant_id", tenantId)
    .order("created_at", { ascending: false })
    .limit(20);
  return rows(r).map((x) => ({
    fromStatus: str(x.from_status) as TenantStatus | null,
    toStatus: x.to_status as TenantStatus,
    reason: String(x.reason),
    byKind: x.changed_by_kind as StatusChange["byKind"],
    at: String(x.created_at),
  }));
}

export interface SmsPrice {
  tenantPrice: number | null;
  defaultPrice: number | null;
}

export async function loadSmsPrice(db: SupabaseClient, tenantId: string): Promise<SmsPrice> {
  const [own, def] = await Promise.all([
    db
      .from("sms_price")
      .select("price_per_credit")
      .eq("tenant_id", tenantId)
      .order("created_at", { ascending: false })
      .limit(1),
    db
      .from("sms_price_defaults")
      .select("price_per_credit")
      .order("created_at", { ascending: false })
      .limit(1),
  ]);
  return {
    tenantPrice: priceOrNull(rows(own)[0]?.price_per_credit),
    defaultPrice: priceOrNull(rows(def)[0]?.price_per_credit),
  };
}

/** The tenant's own data, read only (section 3.2 "open tenant as view"): branches and recent jobs. */
export interface TenantData {
  branches: { id: string; name: string; tradeName: string; isActive: boolean }[];
  customers: number;
  recentJobs: { id: string; jobNumber: string; requestedOn: string; isClosed: boolean }[];
}

export async function loadTenantData(db: SupabaseClient, tenantId: string): Promise<TenantData> {
  const [b, c, j] = await Promise.all([
    db
      .from("branches")
      .select("id, name, trade_name, is_active")
      .eq("tenant_id", tenantId)
      .order("name"),
    db.from("customers").select("id", { count: "exact", head: true }).eq("tenant_id", tenantId),
    db
      .from("jobs")
      .select("id, job_number, requested_on, completed_at, cancelled_at")
      .eq("tenant_id", tenantId)
      .order("created_at", { ascending: false })
      .limit(20),
  ]);
  return {
    branches: rows(b).map((x) => ({
      id: String(x.id),
      name: String(x.name),
      tradeName: String(x.trade_name),
      isActive: Boolean(x.is_active),
    })),
    customers: c.count ?? 0,
    recentJobs: rows(j).map((x) => ({
      id: String(x.id),
      jobNumber: String(x.job_number),
      requestedOn: String(x.requested_on),
      isClosed: Boolean(x.completed_at) || Boolean(x.cancelled_at),
    })),
  };
}

export async function loadPlans(db: SupabaseClient): Promise<PlanRow[]> {
  const [p, m] = await Promise.all([
    db
      .from("plans")
      .select(
        "id, plan_key, name, branches_included, monthly_price, yearly_price, extra_branch_monthly_price, extra_branch_yearly_price, currency_code, is_active, sort_order",
      )
      .order("sort_order"),
    db.from("plan_modules").select("plan_id, module_key, is_on"),
  ]);
  const mods = new Map<string, Record<string, boolean>>();
  for (const x of rows(m)) {
    const k = String(x.plan_id);
    mods.set(k, { ...(mods.get(k) ?? {}), [String(x.module_key)]: Boolean(x.is_on) });
  }
  return rows(p).map((x) => ({
    id: String(x.id),
    planKey: String(x.plan_key),
    name: String(x.name),
    branchesIncluded: num(x.branches_included),
    monthlyPrice: priceOrNull(x.monthly_price),
    yearlyPrice: priceOrNull(x.yearly_price),
    extraBranchMonthlyPrice: priceOrNull(x.extra_branch_monthly_price),
    extraBranchYearlyPrice: priceOrNull(x.extra_branch_yearly_price),
    currencyCode: String(x.currency_code),
    isActive: Boolean(x.is_active),
    modules: mods.get(String(x.id)) ?? {},
  }));
}

export async function loadPlatformUsers(db: SupabaseClient): Promise<PlatformUserRow[] | null> {
  const r = await db.rpc("platform_users_list");
  if (r.error) return null;
  return rows(r).map((x) => ({
    userId: String(x.user_id),
    fullName: String(x.full_name),
    username: String(x.username),
    email: String(x.email),
    role: x.platform_role as PlatformRoleKey,
    isActive: Boolean(x.is_active),
    isLocked: Boolean(x.is_locked),
    hasPassword: Boolean(x.has_password),
    lastSignedInAt: str(x.last_signed_in_at),
    linkExpiresAt: str(x.link_expires_at),
  }));
}
