// Phase 4 console: shapes and small rules shared by the platform screens and their server code.
// No secrets and no database access here, so the browser may import it.

import { isValidPhone, toE164 } from "@/core/phone/phone";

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
  "ai_assistant",
] as const;
export type ModuleKey = (typeof MODULE_KEYS)[number];

/** Modules in every plan; never switched off (matches app.p4_required_module_keys). */
export const REQUIRED_MODULE_KEYS: readonly ModuleKey[] = [
  "tenants",
  "access",
  "customers",
  "jobs",
  "field",
  "money",
  "earnings",
  "messaging",
];

/** A price box: empty means Not set (null); otherwise a number from 0 up, or undefined if invalid. */
export function priceInput(text: string): number | null | undefined {
  const v = text.trim();
  if (v === "") return null;
  if (!/^\d{1,9}(\.\d{1,4})?$/.test(v)) return undefined;
  return Number(v);
}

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

const USERNAME = /^[a-z0-9][a-z0-9._-]{1,28}[a-z0-9]$/; // standard 5.1 (DL-2860)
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

/** Actions the super admin subscription door accepts (P4-M2). */
export const SUBSCRIPTION_ACTIONS = [
  "change_plan",
  "set_override",
  "set_branches",
  "set_appointments",
  "set_paid_until",
  "set_state",
  "record_payment",
  "reverse_payment",
  "set_sms_price",
  "remove",
  "set_sms_default",
  "set_plan",
] as const;
export type SubscriptionAction = (typeof SUBSCRIPTION_ACTIONS)[number];

/** Actions that change platform-wide settings, so they take no company. */
export const PLATFORM_WIDE_ACTIONS = ["set_sms_default", "set_plan"] as const;

/** Countries offered on the onboarding form, with the currency, time zone and phone code they fill. */
export const COUNTRIES = [
  { code: "IN", currency: "INR", timeZone: "Asia/Kolkata", phone: "+91" },
  { code: "AE", currency: "AED", timeZone: "Asia/Dubai", phone: "+971" },
  { code: "SA", currency: "SAR", timeZone: "Asia/Riyadh", phone: "+966" },
  { code: "QA", currency: "QAR", timeZone: "Asia/Qatar", phone: "+974" },
  { code: "OM", currency: "OMR", timeZone: "Asia/Muscat", phone: "+968" },
  { code: "KW", currency: "KWD", timeZone: "Asia/Kuwait", phone: "+965" },
  { code: "BH", currency: "BHD", timeZone: "Asia/Bahrain", phone: "+973" },
  { code: "GB", currency: "GBP", timeZone: "Europe/London", phone: "+44" },
  { code: "US", currency: "USD", timeZone: "America/New_York", phone: "+1" },
] as const;
export type CountryCode = (typeof COUNTRIES)[number]["code"];

/** The onboarding form (Phase 4 section 4.1). */
export interface OnboardForm {
  legalName: string;
  displayName: string;
  country: CountryCode;
  currency: string;
  timeZone: string;
  planKey: string;
  billingCycle: "monthly" | "yearly";
  allowedBranches: string;
  paidUntil: string;
  ownerName: string;
  ownerMobile: string;
  ownerEmail: string;
  appointments: boolean;
  /** The first location (standard 6.1 §2.5, DL-3342). Empty name, phone and email take the
   *  company's display name and the owner's mobile and email. The address is checked against the
   *  country's rules by the shared address form. */
  locationName: string;
  locationPhone: string;
  locationEmail: string;
}

/** First problem on the onboarding form, checked again in the database. */
export function onboardProblems(f: OnboardForm): string[] {
  const out: string[] = [];
  // Standard 6.1 §2.2: the company name is 2 to 120 characters (DL-3341).
  const legal = f.legalName.trim().length;
  if (legal < 2 || legal > 120 || f.displayName.trim().length > 120) out.push("name");
  if (!/^[A-Z]{3}$/.test(f.currency) || !f.timeZone.trim()) out.push("region");
  if (!/^\d{1,4}$/.test(f.allowedBranches.trim()) || Number(f.allowedBranches) < 1)
    out.push("branches");
  if (!/^\d{4}-\d{2}-\d{2}$/.test(f.paidUntil)) out.push("paid_until");
  if (f.ownerName.trim().length < 2) out.push("owner_name");
  const phoneCode = COUNTRIES.find((c) => c.code === f.country)?.phone ?? "";
  if (!isValidPhone(toE164(f.ownerMobile, phoneCode), "mobile")) out.push("owner_mobile");
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(f.ownerEmail.trim())) out.push("owner_email");
  const locName = f.locationName.trim();
  if (locName && (locName.length < 2 || locName.length > 80)) out.push("location_name");
  if (f.locationPhone.trim() && !isValidPhone(toE164(f.locationPhone, phoneCode), "any"))
    out.push("location_phone");
  const locEmail = f.locationEmail.trim();
  if (locEmail && !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(locEmail)) out.push("location_email");
  return out;
}
