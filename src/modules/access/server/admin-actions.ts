"use server";

import {
  coordsFromMapLink,
  expandShortMapLink,
  isShortMapLink,
} from "@/modules/customers/lib/mapLink";
import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { isUuid } from "@/core/auth/route";
import { currentSessionId } from "@/core/auth/sign-in";
import { EXCLUDABLE_AREAS, PERMISSION_KEYS } from "@/core/permissions/catalogue";
import { adminErrorKeys, BRANCH_CODE_MAX, type AdminResult } from "../admin-model";
import { permissionScopes } from "../permission-groups";
import { keyedDoor } from "@/core/idempotency/server";
import { userClient } from "@/core/auth/supabase";
import type { AddressParts } from "@/core/address/model";
import { SHORT_NAME_MAX } from "@/core/branch/names";

// Server actions for the company admin screens. Same design as the login module's account actions
// and the jobs, money and earnings doors: each checks who is signed in and the shape of what the
// screen sent, then the change goes through ONE server-only database call (admin_action) that acts
// as the person's live session and records the visitor address verified from the hosting
// platform's own headers (never cf-connecting-ip). The database checks every permission and rule
// again (who may manage whom, no role beyond what the person may give, the last Owner); its
// refusals come back as language keys.

const invalid = <T>(): AdminResult<T> => ({ ok: false, errors: ["value_invalid"] });

async function call<T>(
  action: string,
  args: Record<string, unknown>,
  requestKey?: unknown,
): Promise<AdminResult<T>> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, errors: ["not_signed_in"] };
  const sessionId = await currentSessionId();
  if (!sessionId) return { ok: false, errors: ["not_signed_in"] };
  const { data, error } = await keyedDoor(
    "admin_action",
    sessionId,
    visitorIp(await headers()),
    action,
    args,
    requestKey ?? (args as { request_key?: unknown }).request_key,
  );
  if (error) return { ok: false, errors: adminErrorKeys(error) };
  return { ok: true, data: (data as { data: T }).data };
}

const rec = (v: unknown): Record<string, unknown> | null =>
  v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : null;
const text = (v: unknown, max: number): string | null =>
  typeof v === "string" && v.length <= max ? v : v === null || v === undefined ? "" : null;
const ids = (v: unknown, max = 200): string[] | null =>
  Array.isArray(v) && v.length <= max && v.every(isUuid) ? (v as string[]) : null;
const optionalId = (v: unknown): string | null | undefined =>
  v === null || v === undefined || v === "" ? null : isUuid(v) ? v : undefined;

export interface StaffInput {
  staffId?: string | null;
  fullName: string;
  username: string;
  mobile: string;
  email: string;
  /** The company's own staff number (standard 5.3); empty for none. */
  employeeId?: string;
  roleId: string;
  branchIds: string[];
  joinedOn: string;
  isIncentiveApprovalNeeded: boolean;
  incentiveApproverStaffId: string | null;
}

export async function saveStaff(
  input: unknown,
  requestKey: string,
): Promise<AdminResult<{ staff_id: string }>> {
  const a = rec(input);
  if (!a) return invalid();
  const staffId = optionalId(a.staffId);
  const approver = optionalId(a.incentiveApproverStaffId);
  const branchIds = ids(a.branchIds);
  const fields = {
    full_name: text(a.fullName, 120),
    username: text(a.username, 30),
    mobile: text(a.mobile, 20),
    email: text(a.email, 254),
    employee_id: text(a.employeeId ?? "", 30),
    joined_on: text(a.joinedOn, 10),
  };
  if (
    staffId === undefined ||
    approver === undefined ||
    !branchIds ||
    !isUuid(a.roleId) ||
    Object.values(fields).some((v) => v === null) ||
    (fields.joined_on && !/^\d{4}-\d{2}-\d{2}$/.test(fields.joined_on))
  ) {
    return invalid();
  }
  return call(
    "save_staff",
    {
      ...(staffId ? { staff_id: staffId } : {}),
      ...fields,
      role_id: a.roleId,
      branch_ids: branchIds,
      is_incentive_approval_needed: a.isIncentiveApprovalNeeded !== false,
      incentive_approver_staff_id: approver,
    },
    requestKey,
  );
}

export async function copyRole(
  input: unknown,
  requestKey: string,
): Promise<AdminResult<{ role_id: string }>> {
  const a = rec(input);
  const name = text(a?.name, 60);
  if (!a || !isUuid(a.sourceRoleId) || !name) return invalid();
  return call("copy_role", { source_role_id: a.sourceRoleId, name }, requestKey);
}

export interface RoleInput {
  /** Null creates a role (New Role, or a duplicate saved on Proceed). */
  roleId: string | null;
  name: string;
  description: string;
  isDriver: boolean;
  isActive: boolean;
  copiedFromRoleId: string | null;
  permissions: Record<string, string>;
}

export async function saveRole(
  input: unknown,
  requestKey: string,
): Promise<AdminResult<{ role_id: string }>> {
  const a = rec(input);
  const perms = rec(a?.permissions);
  const name = text(a?.name, 60);
  const description = typeof a?.description === "string" ? a.description.trim() : "";
  const roleId = a?.roleId ?? null;
  const from = a?.copiedFromRoleId ?? null;
  if (
    !a ||
    (roleId !== null && !isUuid(roleId)) ||
    (from !== null && !isUuid(from)) ||
    !perms ||
    !name ||
    description.length > 300 ||
    Object.keys(perms).length > 300
  ) {
    return invalid();
  }
  for (const [k, v] of Object.entries(perms)) {
    if (!PERMISSION_KEYS.includes(k) || !permissionScopes(k).includes(v as never)) {
      return { ok: false, errors: ["permission_invalid"] };
    }
  }
  return call(
    "save_role",
    {
      role_id: roleId,
      name,
      description: description || null,
      is_driver: a.isDriver === true,
      is_active: a.isActive !== false,
      copied_from_role_id: roleId === null ? from : null,
      permissions: perms,
    },
    requestKey,
  );
}

export interface BranchInput {
  branchId?: string | null;
  name: string;
  tradeName: string;
  typeLabel: string;
  parentBranchId: string | null;
  /** Standard 12.5 parts, from the shared address form. */
  address: AddressParts;
  mapLink: string;
  phone: string;
  googleReviewLink: string;
  isActive: boolean;
  workspaceIds: string[];
  managerIds: string[];
  comparisonManagerIds: string[];
  inChargeStaffId: string | null;
  inChargeCan: string[];
  contactEmail: string;
  /** Empty keeps the ID filled in automatically. Owner only. */
  branchCode?: string;
  /** Empty keeps the one it goes by. Owner only. */
  shortName?: string;
  /** Owner only; null = nobody yet. */
  headStaffId?: string | null;
}

const IN_CHARGE_CAN = ["cancel_approver", "completed_editor", "cash_receiver", "day_closer"];

export async function saveBranch(
  input: unknown,
  requestKey: string,
): Promise<AdminResult<{ branch_id: string }>> {
  const a = rec(input);
  if (!a) return invalid();
  const branchId = optionalId(a.branchId);
  const parent = optionalId(a.parentBranchId);
  const inCharge = optionalId(a.inChargeStaffId);
  const ws = ids(a.workspaceIds ?? []);
  const mgrs = ids(a.managerIds ?? []);
  const cmp = ids(a.comparisonManagerIds ?? []);
  const can = Array.isArray(a.inChargeCan) ? a.inChargeCan : [];
  const fields = {
    name: text(a.name, 80),
    trade_name: text(a.tradeName, 120),
    type_label: text(a.typeLabel, 40),
    ...addressArgs(a.address, ""),
    map_link: text(a.mapLink, 500),
    phone: text(a.phone, 20),
    google_review_link: text(a.googleReviewLink, 500),
    // Standard 3.3 / 3.6: required contact email (the database checks it); branch ID (empty keeps
    // the one filled in automatically).
    contact_email: text(a.contactEmail, 254),
  };
  const code = a.branchCode === undefined ? undefined : text(a.branchCode, BRANCH_CODE_MAX);
  const short = a.shortName === undefined ? undefined : text(a.shortName, SHORT_NAME_MAX);
  if (code === null || short === null) return invalid();
  const head = optionalId(a.headStaffId);
  if (
    branchId === undefined ||
    parent === undefined ||
    inCharge === undefined ||
    head === undefined ||
    !ws ||
    !mgrs ||
    !cmp ||
    !can.every((c) => IN_CHARGE_CAN.includes(c as string)) ||
    Object.values(fields).some((v) => v === null)
  ) {
    return invalid();
  }
  return call(
    "save_branch",
    {
      ...(branchId ? { branch_id: branchId } : {}),
      ...fields,
      map_link: await fullMapLink(fields.map_link ?? ""),
      parent_branch_id: parent,
      is_active: a.isActive !== false,
      workspace_ids: ws,
      manager_ids: mgrs,
      comparison_manager_ids: cmp,
      in_charge_staff_id: inCharge,
      in_charge_can: can,
      // Only the Owner sends the head (the database refuses a change from anyone else).
      ...(a.headStaffId !== undefined ? { head_staff_id: head } : {}),
      ...(code !== undefined ? { branch_code: code } : {}),
      ...(short !== undefined ? { short_name: short } : {}),
    },
    requestKey,
  );
}

/**
 * A short map link carries no place, so it is opened here and the full link is kept (DL-5925). When it
 * cannot be opened the short link stays and the place comes from the PIN code.
 */
async function fullMapLink(link: string): Promise<string> {
  const typed = link.trim();
  if (!isShortMapLink(typed)) return link;
  const full = await expandShortMapLink(typed);
  if (!full) return link;
  if (full.length <= 500) return full;
  const point = coordsFromMapLink(full);
  return point ? `https://www.google.com/maps?q=${point.latitude},${point.longitude}` : link;
}

/**
 * The address parts of a save as the door's arguments (address_line1..3, city, state_code,
 * country_code, postal_code), each with its prefix; null values when the shape is wrong, so the save
 * is refused as invalid. The database checks the rule itself (app.address_problem).
 */
function addressArgs(v: unknown, prefix: string): Record<string, string | null> {
  const a = rec(v) ?? {};
  return {
    [`${prefix}address_line1`]: text(a.line1, 500),
    [`${prefix}address_line2`]: text(a.line2, 120),
    [`${prefix}address_line3`]: text(a.line3, 120),
    [`${prefix}city`]: text(a.city, 80),
    [`${prefix}state_code`]: text(a.stateCode, 80),
    [`${prefix}country_code`]: text(a.countryCode, 2),
    [`${prefix}postal_code`]: text(a.postalCode, 12),
  };
}

export interface CompanySettingsInput {
  displayName: string;
  signInMethod: "password" | "password_email_otp" | "email_otp";
  isOwnPasswordChangeAllowed: boolean;
  isFrontDeskHubTenantWide: boolean;
  isContactSharingOn: boolean;
  cashOverdueAfterHours: number;
  externalDriverCashLimitAmount: string;
  cancellationControl: "any_staff_with_reason" | "needs_approval" | "needs_customer_code";
  supportName: string;
  supportEmail: string;
  /** International form: + country code and digits, e.g. +919876543210. */
  supportPhone: string;
  countryCode: string;
  stateCode: string;
  timeFormat: string;
  dateFormat: string;
  numberFormat: string;
  /** Standard 2.3: 1 to 12, or null while nobody chose one (the usual month of the country). */
  financialYearStartMonth: number | null;
  /** Registered address (standard 2.3); all parts empty while the company has none yet. */
  registeredAddress: AddressParts;
}

const MONTH_NUMBERS: readonly unknown[] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12];
const WORDS = ["customer_label_singular", "customer_label_plural", "front_desk_label"] as const;

/**
 * What the company's save also carries but other screens own, as stored now (read as the signed-in
 * person): automatic sign-out (Sign-in Rules) and the words (Terminology). Null when unreadable.
 */
async function storedElsewhere(): Promise<Record<string, string | number> | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return null;
  const { data } = await (
    await userClient()
  )
    .from("tenant_settings")
    .select(
      "idle_sign_out_minutes, customer_label_singular, customer_label_plural, front_desk_label",
    )
    .eq("tenant_id", me.tenantId)
    .maybeSingle();
  const row = data as Record<string, unknown> | null;
  if (!row || !Number.isInteger(row.idle_sign_out_minutes)) return null;
  if (WORDS.some((w) => typeof row[w] !== "string")) return null;
  return {
    idle_sign_out_minutes: row.idle_sign_out_minutes as number,
    ...Object.fromEntries(WORDS.map((w) => [w, row[w] as string])),
  };
}

export async function saveCompanySettings(
  input: unknown,
  requestKey: string,
): Promise<AdminResult<{ ok: true }>> {
  const a = rec(input);
  if (!a) return invalid();
  const strings = {
    display_name: text(a.displayName, 120),
    sign_in_method: text(a.signInMethod, 30),
    cancellation_control: text(a.cancellationControl, 30),
    support_name: text(a.supportName, 120),
    support_email: text(a.supportEmail, 254),
    support_phone: text(a.supportPhone, 16),
    country_code: text(a.countryCode, 2),
    state_code: text(a.stateCode, 80),
    time_format: text(a.timeFormat, 3),
    date_format: text(a.dateFormat, 10),
    number_format: text(a.numberFormat, 20),
    // Standard 2.3 / 12.5: the registered address (all empty: none given yet).
    ...addressArgs(a.registeredAddress, "registered_"),
  };
  const limit =
    typeof a.externalDriverCashLimitAmount === "string"
      ? a.externalDriverCashLimitAmount.replace(/,/g, "").trim()
      : "";
  const month = a.financialYearStartMonth ?? null;
  if (
    Object.values(strings).some((v) => v === null) ||
    !Number.isInteger(a.cashOverdueAfterHours) ||
    (month !== null && !MONTH_NUMBERS.includes(month)) ||
    !/^\d{1,7}(\.\d{1,2})?$/.test(limit)
  ) {
    return invalid();
  }
  // Automatic sign-out moved to Sign-in Rules (DL-3141) and the words to Terminology (DL-3321): the
  // stored values pass through, and ones sent by a tab opened before the move are ignored.
  const elsewhere = await storedElsewhere();
  if (elsewhere === null) return invalid();
  // The company sign-in method is retired (standard 6.1 §5.7, DL-3120): two-factor is set per role,
  // where the email-sending check now lives (DL-3125). The stored value passes through unchanged.
  return call(
    "save_company_settings",
    {
      ...strings,
      ...elsewhere,
      is_own_password_change_allowed: a.isOwnPasswordChangeAllowed === true,
      is_front_desk_hub_tenant_wide: a.isFrontDeskHubTenantWide === true,
      is_contact_sharing_on: a.isContactSharingOn !== false,
      cash_overdue_after_hours: a.cashOverdueAfterHours,
      external_driver_cash_limit_amount: limit,
      ...(month === null ? {} : { financial_year_start_month: month as number }),
    },
    requestKey,
  );
}

// ---------------------------------------------------------------------------------------------
// Standard v4.1 step 7 (§3.2-3.6): a branch's formats.
// ---------------------------------------------------------------------------------------------

export interface BranchFormatInput {
  branchId: string;
  usesOwnFormat: boolean;
  /** Empty means "use the company's". */
  countryCode: string;
  stateCode: string;
  phoneCountryCode: string;
  timeZone: string;
  timeFormat: string;
  dateFormat: string;
  numberFormat: string;
}

/** Owner, or a role with access.branch_formats: "This branch uses a different format" (§3.4). */
export async function saveBranchFormat(
  input: unknown,
  requestKey: string,
): Promise<AdminResult<{ branch_id: string }>> {
  const a = rec(input);
  if (!a || !isUuid(a.branchId) || typeof a.usesOwnFormat !== "boolean") return invalid();
  const fields = {
    country_code: text(a.countryCode, 2),
    state_code: text(a.stateCode, 80),
    phone_country_code: text(a.phoneCountryCode, 5),
    time_zone: text(a.timeZone, 64),
    time_format: text(a.timeFormat, 3),
    date_format: text(a.dateFormat, 10),
    number_format: text(a.numberFormat, 14),
  };
  if (Object.values(fields).some((v) => v === null)) return invalid();
  return call(
    "save_branch_format",
    { branch_id: a.branchId, uses_own_format: a.usesOwnFormat, ...fields },
    requestKey,
  );
}

export interface ExclusionsInput {
  staffId: string;
  /** The areas switched OFF, per location. Everything not listed is switched back on. */
  exclusions: Array<{ branchId: string; area: string }>;
}

/**
 * Standard 6.4: switch areas of a person's role off at some of their locations. Only removes
 * access. The database checks who may change whom, the person's own locations and the caller's.
 */
export async function saveModuleExclusions(
  input: unknown,
  requestKey: string,
): Promise<AdminResult<{ staff_id: string }>> {
  const a = rec(input);
  if (!a || !isUuid(a.staffId) || !Array.isArray(a.exclusions) || a.exclusions.length > 500) {
    return invalid();
  }
  const list: Array<{ branch_id: string; area: string }> = [];
  for (const raw of a.exclusions) {
    const e = rec(raw);
    if (
      !e ||
      !isUuid(e.branchId) ||
      typeof e.area !== "string" ||
      !(EXCLUDABLE_AREAS as readonly string[]).includes(e.area)
    ) {
      return invalid();
    }
    list.push({ branch_id: e.branchId, area: e.area });
  }
  return call("save_module_exclusions", { staff_id: a.staffId, exclusions: list }, requestKey);
}

/** My profile: the signed-in person's own name and mobile number (DL-5933). */
export async function saveMyDetails(
  input: unknown,
  requestKey: string,
): Promise<AdminResult<{ staff_id: string; full_name: string; mobile: string }>> {
  const a = rec(input);
  const fullName = text(a?.fullName, 200);
  const mobile = text(a?.mobile, 20);
  if (!a || fullName === null || mobile === null) return invalid();
  return call("save_my_details", { full_name: fullName, mobile }, requestKey);
}

/** My profile: a phone alert for every new order, for the signed-in person only (DL-5932). */
export async function saveMyNewOrderAlert(
  on: unknown,
  requestKey: string,
): Promise<AdminResult<{ on: boolean }>> {
  if (typeof on !== "boolean") return invalid();
  return call("save_my_new_order_alert", { on }, requestKey);
}
