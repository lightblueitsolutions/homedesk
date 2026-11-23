// Phase 4 console: shapes and small rules shared by the platform screens and their server code.
// No secrets and no database access here, so the browser may import it.

export const TENANT_STATUSES = [
  "active",
  "read_only",
  "suspended",
  "scheduled_for_removal",
  "removed",
] as const;
export type TenantStatus = (typeof TENANT_STATUSES)[number];

export const MODULE_KEYS = [
  "tenants",
  "access",
  "customers",
  "jobs",
  "recurring_orders",
  "field",
  "money",
  "loyalty",
  "earnings",
  "messaging",
  "leads",
  "insights",
] as const;
export type ModuleKey = (typeof MODULE_KEYS)[number];

export const PLATFORM_ROLES = ["super_admin", "support"] as const;
export type PlatformRoleKey = (typeof PLATFORM_ROLES)[number];

export interface TenantListRow {
  tenantId: string;
  displayName: string;
  legalName: string;
  organisationId: string;
  planKey: string | null;
  planName: string | null;
  status: TenantStatus | null;
  billingCycle: "monthly" | "yearly" | null;
  branchesUsed: number;
  allowedBranches: number | null;
  paidUntil: string | null;
  smsCredits: number | null;
  mapLoadsThisMonth: number;
  staffCount: number;
  createdAt: string;
}

export interface TenantListFilter {
  status: TenantStatus | "all";
  plan: string;
}

/** Reads the list filters from the address bar; anything unknown means "all". */
export function parseTenantFilter(params: { status?: string; plan?: string }): TenantListFilter {
  const status = (TENANT_STATUSES as readonly string[]).includes(params.status ?? "")
    ? (params.status as TenantStatus)
    : "all";
  const plan = /^[a-z][a-z0-9_]{1,29}$/.test(params.plan ?? "") ? (params.plan as string) : "all";
  return { status, plan };
}

export function filterTenants(rows: TenantListRow[], f: TenantListFilter): TenantListRow[] {
  return rows.filter(
    (r) =>
      (f.status === "all" || r.status === f.status) && (f.plan === "all" || r.planKey === f.plan),
  );
}

/** Branches used beyond the allowed number (shown in warning colour on the list). */
export function overBranchLimit(r: Pick<TenantListRow, "branchesUsed" | "allowedBranches">) {
  return r.allowedBranches !== null && r.branchesUsed > r.allowedBranches;
}

export interface ModuleState {
  moduleKey: ModuleKey;
  fromPlan: boolean;
  overrideState: "from_plan" | "on" | "off";
  isOn: boolean;
  isRequired: boolean;
}

export interface PlanRow {
  id: string;
  planKey: string;
  name: string;
  branchesIncluded: number | null;
  monthlyPrice: number | null;
  yearlyPrice: number | null;
  extraBranchMonthlyPrice: number | null;
  extraBranchYearlyPrice: number | null;
  currencyCode: string;
  isActive: boolean;
  modules: Record<string, boolean>;
}

export interface PlatformUserRow {
  userId: string;
  fullName: string;
  username: string;
  email: string;
  role: PlatformRoleKey;
  isActive: boolean;
  isLocked: boolean;
  hasPassword: boolean;
  lastSignedInAt: string | null;
  linkExpiresAt: string | null;
}

export interface NewPlatformUser {
  fullName: string;
  username: string;
  email: string;
  role: PlatformRoleKey;
}

export type PlatformUserProblem =
  | "name"
  | "username_format"
  | "username_taken"
  | "email"
  | "role"
  | "self"
  | "last_super_admin"
  | "not_allowed"
  | "not_signed_in"
  | "unavailable"
  | "invalid";

const USERNAME = /^[a-z0-9.-]{4,30}$/;
const EMAIL = /^[^@\s]+@[^@\s]+\.[^@\s]+$/;

/** Same rules as the database door; the screen shows them before anything is sent. */
export function newUserProblems(u: NewPlatformUser): PlatformUserProblem[] {
  const out: PlatformUserProblem[] = [];
  const name = u.fullName.trim();
  if (name.length < 2 || name.length > 120) out.push("name");
  if (!USERNAME.test(u.username.trim().toLowerCase())) out.push("username_format");
  const email = u.email.trim();
  if (email.length > 254 || !EMAIL.test(email)) out.push("email");
  if (!(PLATFORM_ROLES as readonly string[]).includes(u.role)) out.push("role");
  return out;
}

/** A money value to show, or null when Ibrahim has not set it yet. */
export function priceOrNull(v: unknown): number | null {
  if (v === null || v === undefined || v === "") return null;
  const n = Number(v);
  return Number.isFinite(n) ? n : null;
}
