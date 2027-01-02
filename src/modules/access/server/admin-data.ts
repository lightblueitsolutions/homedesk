import "server-only";
import { fromColumns, type AddressParts } from "@/core/address/model";
import { isEmailConfigured } from "@/core/auth/email";
import { getAccess } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { areaOf, EXCLUDABLE_AREAS, type ExcludableArea } from "@/core/permissions/catalogue";
import {
  type ApproverChoices,
  type StaffRow,
  type StaffStatus,
  type TwoFactorStatus,
} from "../admin-model";
import { isBuiltPermission } from "@/core/modules/built";
import { fetchAllRows } from "@/core/data/fetch-all";
import { shortNameOf } from "@/core/branch/names";

// Reads for the company admin screens. All run as the signed-in person: row level security
// decides which staff, branches and log rows they see (a branch manager: their branches only;
// another company: nothing).

type Db = Awaited<ReturnType<typeof userClient>>;

export interface RoleInfo {
  id: string;
  name: string;
  isBuiltIn: boolean;
  baseKey: string | null;
  isDriver: boolean;
  isActive: boolean;
  copiedFromRoleId: string | null;
  isAssignable: boolean;
  isBranchManager: boolean;
  staffCount: number;
  description: string;
  /** When the role's access was last saved (standard 6.3 "New" badges). */
  accessSavedAt: string | null;
  /** The Owner role or a copy of it: given only by handover, never duplicated. */
  isOwnerLike: boolean;
}

export interface BranchInfo {
  id: string;
  name: string;
  parentBranchId: string | null;
  typeLabel: string;
  isActive: boolean;
  /** Standard 3.6. */
  branchCode: string;
}

export async function loadRoles(db?: Db): Promise<RoleInfo[]> {
  const client = db ?? (await userClient());
  const { data } = await client.rpc("admin_roles_overview");
  return ((data ?? []) as Array<Record<string, unknown>>).map((r) => ({
    id: r.id as string,
    name: r.name as string,
    isBuiltIn: Boolean(r.is_built_in),
    baseKey: (r.base_key as string | null) ?? null,
    isDriver: Boolean(r.is_driver),
    isActive: Boolean(r.is_active),
    copiedFromRoleId: (r.copied_from_role_id as string | null) ?? null,
    isAssignable: Boolean(r.is_assignable),
    isBranchManager: Boolean(r.is_branch_manager),
    staffCount: Number(r.staff_count ?? 0),
    description: (r.description as string | null) ?? "",
    accessSavedAt: (r.access_saved_at as string | null) ?? null,
    isOwnerLike: Boolean(r.is_owner_like),
  }));
}

/**
 * The person's own locations. With one front desk for every location (DL-5923) the row rules also
 * give the names of the others, which are for orders only, so they are left out here.
 */
export async function loadBranches(db?: Db): Promise<BranchInfo[]> {
  const client = db ?? (await userClient());
  const me = await getAccess();
  const mine = me?.kind === "staff" ? new Set(me.branchIds) : null;
  const { data } = await client
    .from("branches")
    .select("id, name, parent_branch_id, type_label, is_active, branch_code")
    .order("name");
  const rows = ((data ?? []) as Array<Record<string, unknown>>).filter(
    (b) => !mine || mine.has(b.id as string),
  );
  return rows.map((b) => ({
    id: b.id as string,
    name: b.name as string,
    parentBranchId: (b.parent_branch_id as string | null) ?? null,
    typeLabel: b.type_label as string,
    isActive: Boolean(b.is_active),
    branchCode: (b.branch_code as string | null) ?? "",
  }));
}

interface Overview {
  staff_id: string;
  has_sign_in: boolean;
  live_sessions: number;
  last_signed_in_at: string | null;
  link_expires_at: string | null;
}

/** Everyone the person may manage, with role, branches and sign-in facts (no secrets). */
export async function loadStaffList(tenantId: string): Promise<StaffRow[]> {
  const db = await userClient();
  const [staff, links, roles, overview] = await Promise.all([
    // Every row, page by page: no quiet cut at 1,000 or 2,000 people (audit PERF-01, DL-5350).
    fetchAllRows((from, to) =>
      db
        .from("staff_profiles")
        .select("id, full_name, username, mobile, role_id, status, employee_id")
        .eq("tenant_id", tenantId)
        .order("full_name")
        .order("id")
        .range(from, to),
    ).then((r) => ({ data: r.rows, error: r.error })),
    fetchAllRows((from, to) =>
      db
        .from("staff_branches")
        .select("staff_id, branch_id")
        .eq("is_active", true)
        .order("staff_id")
        .order("branch_id")
        .range(from, to),
    ).then((r) => ({ data: r.rows, error: r.error })),
    loadRoles(db),
    db.rpc("access_sign_in_overview"),
  ]);
  // A failed read is an error on the page, never an empty or half list that looks true.
  if (staff.error || links.error) throw new Error("staff_list_unavailable");
  const roleName = new Map(roles.map((r) => [r.id, r.name]));
  const facts = new Map(((overview.data ?? []) as Overview[]).map((o) => [o.staff_id, o]));
  const branchesOf = new Map<string, string[]>();
  for (const l of (links.data ?? []) as Array<{ staff_id: string; branch_id: string }>) {
    branchesOf.set(l.staff_id, [...(branchesOf.get(l.staff_id) ?? []), l.branch_id]);
  }
  return ((staff.data ?? []) as Array<Record<string, unknown>>).map((s) => {
    const f = facts.get(s.id as string);
    return {
      id: s.id as string,
      fullName: s.full_name as string,
      // A deactivated person's username is freed 12 months on (DL-2862): shown as empty.
      username: (s.username as string | null) ?? "",
      mobile: s.mobile as string,
      employeeId: (s.employee_id as string | null) ?? null,
      roleId: s.role_id as string,
      roleName: roleName.get(s.role_id as string) ?? "-",
      status: s.status as StaffStatus,
      hasSignIn: Boolean(f?.has_sign_in),
      branchIds: branchesOf.get(s.id as string) ?? [],
      liveSessions: f?.live_sessions ?? 0,
      lastSignedInAt: f?.last_signed_in_at ?? null,
    };
  });
}

/** Each person's two-step sign-in state, for the staff list; empty when it cannot be read. */
export async function loadTwoFactorStates(): Promise<Map<string, TwoFactorStatus>> {
  const db = await userClient();
  const { data } = await db.rpc("staff_two_factor_states", { p_email_ready: isEmailConfigured() });
  return new Map(Object.entries((data ?? {}) as Record<string, TwoFactorStatus>));
}

export interface StaffDetail extends StaffRow {
  email: string | null;
  joinedOn: string | null;
  isIncentiveApprovalNeeded: boolean;
  incentiveApproverStaffId: string | null;
  disabledReason: string | null;
  linkExpiresAt: string | null;
  /** Standard step 9 (DL-2880..2885). */
  /** The User ID (standard 8.1 §7.3): support asks for it. */
  userNumber: string | null;
  suspendedReason: string | null;
  forcePasswordReset: boolean;
  releasedUsername: string | null;
}

export async function loadStaffDetail(staffId: string): Promise<StaffDetail | null> {
  const db = await userClient();
  const [s, links, roles, overview] = await Promise.all([
    db
      .from("staff_profiles")
      .select(
        "id, full_name, username, mobile, email, role_id, status, joined_on, is_incentive_approval_needed, incentive_approver_staff_id, disabled_reason, employee_id, user_number, suspended_reason, force_password_reset, released_username",
      )
      .eq("id", staffId)
      .maybeSingle(),
    db.from("staff_branches").select("branch_id").eq("staff_id", staffId).eq("is_active", true),
    loadRoles(db),
    db.rpc("access_sign_in_overview"),
  ]);
  if (!s.data) return null;
  const r = s.data as Record<string, unknown>;
  const f = ((overview.data ?? []) as Overview[]).find((o) => o.staff_id === staffId);
  return {
    id: r.id as string,
    fullName: r.full_name as string,
    username: (r.username as string | null) ?? "",
    mobile: r.mobile as string,
    employeeId: (r.employee_id as string | null) ?? null,
    userNumber: (r.user_number as string | null) ?? null,
    email: (r.email as string | null) ?? null,
    roleId: r.role_id as string,
    roleName: roles.find((x) => x.id === r.role_id)?.name ?? "-",
    status: r.status as StaffStatus,
    hasSignIn: Boolean(f?.has_sign_in),
    branchIds: ((links.data ?? []) as Array<{ branch_id: string }>).map((l) => l.branch_id),
    liveSessions: f?.live_sessions ?? 0,
    lastSignedInAt: f?.last_signed_in_at ?? null,
    joinedOn: (r.joined_on as string | null) ?? null,
    isIncentiveApprovalNeeded: Boolean(r.is_incentive_approval_needed),
    incentiveApproverStaffId: (r.incentive_approver_staff_id as string | null) ?? null,
    disabledReason: (r.disabled_reason as string | null) ?? null,
    linkExpiresAt: f?.link_expires_at ?? null,
    suspendedReason: (r.suspended_reason as string | null) ?? null,
    forcePasswordReset: Boolean(r.force_password_reset),
    releasedUsername: (r.released_username as string | null) ?? null,
  };
}

/** Who can be the incentive approver of this person (or of a new one), and who it is now. */
export async function loadApproverChoices(staffId: string | null): Promise<ApproverChoices | null> {
  const { data, error } = await (
    await userClient()
  ).rpc("earnings_approver_choices", { p_staff_id: staffId });
  return error ? null : ((data as ApproverChoices | null) ?? null);
}

/** Names of the company's staff (no phone, email or status) for pickers and the log. */
export async function loadStaffNames(db?: Db): Promise<Array<{ id: string; name: string }>> {
  const client = db ?? (await userClient());
  const { data } = await client.rpc("staff_directory");
  return ((data ?? []) as Array<{ id: string; full_name: string }>).map((s) => ({
    id: s.id,
    name: s.full_name,
  }));
}

export interface CompanySettings {
  legalName: string;
  displayName: string;
  organisationId: string | null;
  currencyCode: string;
  timeZone: string;
  phoneCountryCode: string;
  signInMethod: "password" | "password_email_otp" | "email_otp";
  isOwnPasswordChangeAllowed: boolean;
  idleSignOutMinutes: number;
  isFrontDeskHubTenantWide: boolean;
  isContactSharingOn: boolean;
  cashOverdueAfterHours: number;
  externalDriverCashLimitAmount: string;
  cancellationControl: "any_staff_with_reason" | "needs_approval" | "needs_customer_code";
  /** Standard §2.3: empty until the Owner gives them (then required on every save). */
  supportName: string;
  supportEmail: string;
  /** International form (+91...), or empty. */
  supportPhone: string;
  /** Standard §2.4. */
  countryCode: string;
  stateCode: string;
  timeFormat: string;
  dateFormat: string;
  numberFormat: string;
  /** Standard §2.3: 1 to 12, or null while the company follows the usual month of its country. */
  financialYearStartMonth: number | null;
  /** Standard §2.3 / §12.5 registered address; all empty until the Owner first gives it. */
  registeredAddress: AddressParts;
}

export async function loadCompanySettings(tenantId: string): Promise<CompanySettings | null> {
  const db = await userClient();
  const [tenant, settings, orgIds] = await Promise.all([
    db.from("tenants").select("legal_name, display_name").eq("id", tenantId).maybeSingle(),
    db
      .from("tenant_settings")
      .select(
        "currency_code, time_zone, phone_country_code, sign_in_method, is_own_password_change_allowed, idle_sign_out_minutes, is_front_desk_hub_tenant_wide, is_contact_sharing_on, cash_overdue_after_hours, external_driver_cash_limit_amount, cancellation_control, support_name, support_email, support_phone, country_code, state_code, time_format, date_format, number_format, financial_year_start_month, address_line1, address_line2, address_line3, address_city, address_state_code, address_country_code, address_postal_code",
      )
      .eq("tenant_id", tenantId)
      .maybeSingle(),
    db.rpc("organisation_ids"),
  ]);
  if (!tenant.data || !settings.data) return null;
  const s = settings.data as Record<string, unknown>;
  return {
    legalName: tenant.data.legal_name as string,
    displayName: tenant.data.display_name as string,
    organisationId:
      ((orgIds.data ?? []) as Array<{ tenant_id: string; organisation_id: string }>).find(
        (o) => o.tenant_id === tenantId,
      )?.organisation_id ?? null,
    currencyCode: s.currency_code as string,
    timeZone: s.time_zone as string,
    phoneCountryCode: s.phone_country_code as string,
    signInMethod: s.sign_in_method as CompanySettings["signInMethod"],
    isOwnPasswordChangeAllowed: Boolean(s.is_own_password_change_allowed),
    idleSignOutMinutes: Number(s.idle_sign_out_minutes),
    isFrontDeskHubTenantWide: Boolean(s.is_front_desk_hub_tenant_wide),
    isContactSharingOn: Boolean(s.is_contact_sharing_on),
    cashOverdueAfterHours: Number(s.cash_overdue_after_hours),
    externalDriverCashLimitAmount: String(s.external_driver_cash_limit_amount),
    cancellationControl: s.cancellation_control as CompanySettings["cancellationControl"],
    supportName: (s.support_name as string | null) ?? "",
    supportEmail: (s.support_email as string | null) ?? "",
    supportPhone: (s.support_phone as string | null) ?? "",
    countryCode: s.country_code as string,
    stateCode: (s.state_code as string | null) ?? "",
    timeFormat: s.time_format as string,
    dateFormat: s.date_format as string,
    numberFormat: s.number_format as string,
    financialYearStartMonth: (s.financial_year_start_month as number | null) ?? null,
    registeredAddress: {
      line1: (s.address_line1 as string | null) ?? "",
      line2: (s.address_line2 as string | null) ?? "",
      line3: (s.address_line3 as string | null) ?? "",
      city: (s.address_city as string | null) ?? "",
      stateCode: (s.address_state_code as string | null) ?? "",
      countryCode: (s.address_country_code as string | null) ?? "",
      postalCode: (s.address_postal_code as string | null) ?? "",
    },
  };
}

export interface SuperAdmin {
  id: string;
  name: string;
  email: string | null;
  phone: string;
}

/**
 * The company's Super Admins who can work now (standard 2.3, DL-5866). Read as the signed-in person,
 * so only for somebody who sees all staff: another would take a part of the list for the whole.
 * The key is named, because two keys join these tables and the read is refused without it.
 */
export async function loadSuperAdmins(tenantId: string): Promise<SuperAdmin[]> {
  const { data, error } = await (
    await userClient()
  )
    .from("staff_profiles")
    .select(
      "id, full_name, email, mobile, roles!staff_profiles_tenant_id_role_id_fkey!inner(base_key, is_built_in)",
    )
    .eq("tenant_id", tenantId)
    .eq("roles.base_key", "owner")
    .eq("roles.is_built_in", true)
    .is("disabled_at", null)
    .is("suspended_at", null)
    .order("full_name");
  if (error) throw new Error(`Super Admins: ${error.code}`);
  return (data as unknown as Array<Record<string, string | null>>).map((s) => ({
    id: s.id ?? "",
    name: s.full_name ?? "",
    email: s.email ?? null,
    phone: s.mobile ?? "",
  }));
}

export async function loadTenantBasics(tenantId: string): Promise<{
  timeZone: string;
  phoneCountryCode: string;
  signInMethod: string;
  displayName: string;
  /** One front desk handles the orders of every location (DL-5923). */
  isFrontDeskHub: boolean;
}> {
  const db = await userClient();
  const [s, tnt] = await Promise.all([
    db
      .from("tenant_settings")
      .select("time_zone, phone_country_code, sign_in_method, is_front_desk_hub_tenant_wide")
      .eq("tenant_id", tenantId)
      .maybeSingle(),
    db.from("tenants").select("display_name").eq("id", tenantId).maybeSingle(),
  ]);
  return {
    timeZone: (s.data?.time_zone as string) ?? "Asia/Kolkata",
    phoneCountryCode: (s.data?.phone_country_code as string) ?? "+91",
    signInMethod: (s.data?.sign_in_method as string) ?? "password",
    displayName: (tnt.data?.display_name as string) ?? "",
    isFrontDeskHub: s.data?.is_front_desk_hub_tenant_wide === true,
  };
}

export interface PermissionKey {
  key: string;
  module: string;
  sort_order: number;
}

export async function loadPermissionKeys(): Promise<PermissionKey[]> {
  const db = await userClient();
  const { data } = await db
    .from("permission_keys")
    .select("key, module, sort_order")
    .order("sort_order");
  // Keys with no feature behind them are never offered on the role screen (audit SCOPE-02, DL-5320).
  return ((data ?? []) as PermissionKey[]).filter((k) => isBuiltPermission(k.key));
}

export async function loadRoleGrants(roleId: string): Promise<Record<string, string>> {
  const db = await userClient();
  const { data } = await db
    .from("role_permissions")
    .select("permission_key, scope")
    .eq("role_id", roleId)
    .eq("is_granted", true);
  return Object.fromEntries(
    ((data ?? []) as Array<{ permission_key: string; scope: string }>).map((p) => [
      p.permission_key,
      p.scope,
    ]),
  );
}

export interface BranchDetail {
  id: string;
  name: string;
  shortName: string;
  tradeName: string;
  typeLabel: string;
  parentBranchId: string | null;
  /** One-line address the database writes from the parts. */
  address: string;
  /** Standard 12.5 parts; older branches have the whole old address in line 1 and no city. */
  addressParts: AddressParts;
  mapLink: string | null;
  latitude: number | null;
  /** The exact place of the map link, or only the centre of the PIN code (DL-5925). */
  locationSource: "map_link" | "pincode_centre" | null;
  longitude: number | null;
  pinCode: string;
  phone: string;
  googleReviewLink: string | null;
  isActive: boolean;
  inChargeStaffId: string | null;
  inChargeCan: string[];
  workspaceIds: string[];
  managers: Array<{ staffId: string; maySeeComparisons: boolean }>;
  /** Standard 3.3 / 3.6. */
  branchCode: string;
  contactEmail: string | null;
  headStaffId: string | null;
  /** Standard 3.4: the branch's own formats; null = the company's. */
  format: {
    usesOwnFormat: boolean;
    countryCode: string | null;
    stateCode: string | null;
    phoneCountryCode: string | null;
    timeZone: string | null;
    timeFormat: string | null;
    dateFormat: string | null;
    numberFormat: string | null;
  };
}

export async function loadBranchDetail(branchId: string): Promise<BranchDetail | null> {
  const me = await getAccess();
  if (me?.kind === "staff" && !me.branchIds.includes(branchId)) return null;
  const db = await userClient();
  const [b, ws, mgrs] = await Promise.all([
    db
      .from("branches")
      .select(
        "id, name, short_name, trade_name, type_label, parent_branch_id, address, address_line1, address_line2, address_line3, city, state_code, country_code, map_link, latitude, longitude, location_source, pin_code, phone, google_review_link, is_active, in_charge_staff_id, is_in_charge_cancel_approver, is_in_charge_completed_editor, is_in_charge_cash_receiver, is_in_charge_day_closer, branch_code, contact_email, head_staff_id, uses_own_format, override_country_code, override_state_code, override_phone_country_code, override_time_zone, override_time_format, override_date_format, override_number_format",
      )
      .eq("id", branchId)
      .maybeSingle(),
    db
      .from("branch_workspaces")
      .select("workspace_id")
      .eq("branch_id", branchId)
      .eq("is_enabled", true),
    db
      .from("branch_managers")
      .select("staff_id, may_see_comparisons")
      .eq("branch_id", branchId)
      .eq("is_active", true),
  ]);
  if (!b.data) return null;
  const r = b.data as Record<string, unknown>;
  return {
    id: r.id as string,
    name: r.name as string,
    shortName: shortNameOf(r as { name: string; short_name?: string | null }),
    tradeName: r.trade_name as string,
    typeLabel: r.type_label as string,
    parentBranchId: (r.parent_branch_id as string | null) ?? null,
    address: r.address as string,
    addressParts: fromColumns(r as Parameters<typeof fromColumns>[0]),
    mapLink: (r.map_link as string | null) ?? null,
    latitude: r.latitude === null ? null : Number(r.latitude),
    locationSource: (r.location_source as BranchDetail["locationSource"]) ?? null,
    longitude: r.longitude === null ? null : Number(r.longitude),
    pinCode: (r.pin_code as string | null) ?? "",
    phone: r.phone as string,
    googleReviewLink: (r.google_review_link as string | null) ?? null,
    isActive: Boolean(r.is_active),
    inChargeStaffId: (r.in_charge_staff_id as string | null) ?? null,
    inChargeCan: [
      r.is_in_charge_cancel_approver ? "cancel_approver" : null,
      r.is_in_charge_completed_editor ? "completed_editor" : null,
      r.is_in_charge_cash_receiver ? "cash_receiver" : null,
      r.is_in_charge_day_closer ? "day_closer" : null,
    ].filter((x): x is string => x !== null),
    workspaceIds: ((ws.data ?? []) as Array<{ workspace_id: string }>).map((w) => w.workspace_id),
    managers: ((mgrs.data ?? []) as Array<{ staff_id: string; may_see_comparisons: boolean }>).map(
      (m) => ({ staffId: m.staff_id, maySeeComparisons: m.may_see_comparisons }),
    ),
    branchCode: r.branch_code as string,
    contactEmail: (r.contact_email as string | null) ?? null,
    headStaffId: (r.head_staff_id as string | null) ?? null,
    format: {
      usesOwnFormat: Boolean(r.uses_own_format),
      countryCode: (r.override_country_code as string | null) ?? null,
      stateCode: (r.override_state_code as string | null) ?? null,
      phoneCountryCode: (r.override_phone_country_code as string | null) ?? null,
      timeZone: (r.override_time_zone as string | null) ?? null,
      timeFormat: (r.override_time_format as string | null) ?? null,
      dateFormat: (r.override_date_format as string | null) ?? null,
      numberFormat: (r.override_number_format as string | null) ?? null,
    },
  };
}

export async function loadWorkspaces(): Promise<
  Array<{ id: string; name: string; isActive: boolean }>
> {
  const db = await userClient();
  const { data } = await db
    .from("workspaces")
    .select("id, display_name, is_active")
    .order("sort_order");
  return ((data ?? []) as Array<{ id: string; display_name: string; is_active: boolean }>).map(
    (w) => ({
      id: w.id,
      name: w.display_name,
      isActive: w.is_active,
    }),
  );
}

/** Does the signed-in person manage this branch (or its parent)? Read through the database rule. */
export async function managesBranch(branchId: string, staffId: string): Promise<boolean> {
  const db = await userClient();
  const { data } = await db
    .from("branch_managers")
    .select("branch_id")
    .eq("staff_id", staffId)
    .eq("is_active", true)
    .limit(500);
  const mine = new Set(((data ?? []) as Array<{ branch_id: string }>).map((m) => m.branch_id));
  if (mine.has(branchId)) return true;
  const { data: b } = await db
    .from("branches")
    .select("parent_branch_id")
    .eq("id", branchId)
    .maybeSingle();
  return Boolean(b?.parent_branch_id && mine.has(b.parent_branch_id as string));
}

export interface LogRow {
  id: string;
  created_at: string;
  created_by: string | null;
  actor_kind: "staff" | "super_admin" | "system";
  action: string;
  record_type: string;
  record_id: string | null;
  branch_id: string | null;
  old_values: Record<string, unknown> | null;
  new_values: Record<string, unknown> | null;
  ip_address: string | null;
  /** The person's name when the row was written (standard 10.2); null on rows from before. */
  actor_display_name: string | null;
  /** The session's short device label, e.g. "Chrome on Windows"; null on rows from before. */
  user_agent: string | null;
  /** "ai_connector" when written through an AI app (standard 6.1 §22.7). */
  via?: string | null;
  /** That AI app's registered name, e.g. "Claude". */
  ai_app?: string | null;
}

export interface LogQuery {
  staffId: string | null;
  /** The per-person trail: what they did and what was done to their account (standard 10.3). */
  aboutStaffId?: string | null;
  branchId?: string | null;
  module?: string | null;
  recordType: string | null;
  recordId: string | null;
  action: string | null;
  from: string | null;
  to: string | null;
  before: string | null;
  beforeId: string | null;
}

export async function loadActivityPage(q: LogQuery, limit = 50): Promise<LogRow[]> {
  const db = await userClient();
  const { data } = await db.rpc("activity_log_page", {
    p_staff_id: q.staffId,
    p_record_type: q.recordType,
    p_record_id: q.recordId,
    p_action: q.action,
    p_from: q.from,
    p_to: q.to,
    p_before: q.before,
    p_before_id: q.beforeId,
    p_limit: limit,
    p_branch_id: q.branchId ?? null,
    p_module: q.module ?? null,
    p_about_staff_id: q.aboutStaffId ?? null,
  });
  return (data ?? []) as LogRow[];
}

/**
 * Standard 6.4: the areas each role holds that a location can switch off (role id -> areas, in the
 * catalogue's order). Company-wide keys (customers, staff, settings) have no area and never appear.
 */
export async function loadRoleAreas(db?: Db): Promise<Record<string, ExcludableArea[]>> {
  const client = db ?? (await userClient());
  const { data } = await client
    .from("role_permissions")
    .select("role_id, permission_key")
    .eq("is_granted", true);
  const byRole = new Map<string, Set<ExcludableArea>>();
  for (const row of (data ?? []) as Array<{ role_id: string; permission_key: string }>) {
    const area = areaOf(row.permission_key);
    if (!area) continue;
    const set = byRole.get(row.role_id) ?? new Set<ExcludableArea>();
    set.add(area);
    byRole.set(row.role_id, set);
  }
  return Object.fromEntries(
    [...byRole].map(([roleId, set]) => [roleId, EXCLUDABLE_AREAS.filter((a) => set.has(a))]),
  );
}

/** Standard 6.4: the areas switched off for one person, per location (switched-on rows only). */
export async function loadStaffExclusions(
  staffId: string,
): Promise<Array<{ branchId: string; area: ExcludableArea }>> {
  const db = await userClient();
  const { data } = await db
    .from("staff_module_exclusions")
    .select("branch_id, area")
    .eq("staff_id", staffId)
    .eq("is_active", true);
  return ((data ?? []) as Array<{ branch_id: string; area: string }>)
    .filter((r) => (EXCLUDABLE_AREAS as readonly string[]).includes(r.area))
    .map((r) => ({ branchId: r.branch_id, area: r.area as ExcludableArea }));
}

export interface SignIn {
  startedAt: string;
  lastSeenAt: string;
  endedAt: string | null;
  endedReason: string | null;
  ip: string | null;
  device: string | null;
  isCurrent: boolean;
  isAiConnector: boolean;
}

/** My profile: the signed-in person's own sign-ins, newest first (standard 10.3). */
export async function loadMySignIns(limit = 30): Promise<SignIn[]> {
  const db = await userClient();
  const { data } = await db.rpc("my_sign_ins", { p_limit: limit });
  return ((data ?? []) as Array<Record<string, unknown>>).map((r) => ({
    startedAt: String(r.started_at),
    lastSeenAt: String(r.last_seen_at),
    endedAt: (r.ended_at as string | null) ?? null,
    endedReason: (r.ended_reason as string | null) ?? null,
    ip: (r.ip_address as string | null) ?? null,
    device: (r.device_label as string | null) ?? null,
    isCurrent: Boolean(r.is_current),
    isAiConnector: Boolean(r.is_ai_connector),
  }));
}

/** The last nightly tamper check of the Audit Trail (standard 6.1 §10.2); null when none ran yet. */
export async function loadActivityChainStatus(): Promise<{
  checkedAt: string;
  isOk: boolean;
  checkedLinks: number;
} | null> {
  const db = await userClient();
  const { data } = await db.rpc("activity_chain_status");
  const row = (Array.isArray(data) ? data[0] : data) as
    { checked_at: string; is_ok: boolean; checked_links: number | string } | undefined;
  if (!row) return null;
  return { checkedAt: row.checked_at, isOk: row.is_ok, checkedLinks: Number(row.checked_links) };
}
