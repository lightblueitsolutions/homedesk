import { t } from "@/core/i18n";
// Shapes and pure helpers for the company admin screens (staff, roles, branches, company
// settings, activity log). Framework-free so they can be tested without a browser.

import { scopesOf, type Scope } from "@/core/permissions/catalogue";
import { permissionLabel } from "./permission-label";
export type { Scope };
export type StaffStatus = "active" | "locked" | "suspended" | "disabled";

export const ADMIN_ERRORS = [
  "not_signed_in",
  "not_allowed",
  "value_invalid",
  "name_invalid",
  "username_invalid",
  "username_taken",
  "mobile_invalid",
  "mobile_taken",
  "mobile_not_usable",
  "email_invalid",
  "email_required",
  "role_invalid",
  "role_not_assignable",
  "own_role",
  "own_profile",
  "branch_invalid",
  "branches_required",
  "approver_invalid",
  "staff_invalid",
  "exclusion_invalid",
  "last_owner",
  "email_not_ready",
  "role_built_in",
  "name_taken",
  "permission_invalid",
  "role_in_use",
  "address_invalid",
  "pin_invalid",
  "phone_invalid",
  "link_invalid",
  "trade_name_invalid",
  "type_invalid",
  "parent_invalid",
  "workspaces_required",
  "managers_invalid",
  "in_charge_invalid",
  "in_charge_not_here",
  "branch_has_children",
  "last_branch",
  // Phase 4 section 6.4: the plan's number of branches (app.tg_p4_branch_limit).
  "branch_limit",
  "display_name_invalid",
  "label_invalid",
  "desk_label_invalid",
  "idle_invalid",
  "overdue_invalid",
  "limit_invalid",
  "support_name_invalid",
  "support_email_invalid",
  "support_phone_invalid",
  "country_invalid",
  "state_invalid",
  "format_invalid",
  // Standard 12.5 (step 6): the shared address rule (app.address_problem).
  "address_line1_invalid",
  "address_line_invalid",
  "address_city_invalid",
  "address_country_invalid",
  "address_state_invalid",
  "address_postal_invalid",
  // Standard step 7: branch ID, contact email, head, company words, branch formats.
  "contact_email_invalid",
  "code_invalid",
  "code_taken",
  "code_format",
  "head_invalid",
  "short_name_invalid",
  "short_name_taken",
  "branch_label_invalid",
  "branch_label_brand",
  "head_label_invalid",
  "phone_code_invalid",
  "time_zone_invalid",
  // Standard steps 8 and 9 (sign-in): email, employee ID, the Owner role by handover, re-enable.
  "email_taken",
  "email_owner_only",
  "email_not_allowed",
  "employee_id_invalid",
  "employee_id_taken",
  "owner_by_handover",
  // Standard 6.3: the Owner role is never duplicated; role description length.
  "role_owner_copy",
  "description_invalid",
  // Standard 6.1 §5.5 (signed-in devices).
  "session_gone",
  // Standard 6.1 §5.7 (two-factor).
  "needs_app",
  // Standard 8.1 §5.7 (DL-5943): the Super Admin's own two-factor first, and always covered.
  "two_factor_first",
  "identity_first",
  // Standard 8.1 §5.7 (DL-5872): a second step once more before it is made weaker.
  "fresh_step_needed",
  "code_expired",
  "code_not_sent",
  "too_many",
  "too_many_codes",
  "address_blocked",
  "app_in_use",
  "password_missing",
  "super_admin_covered",
  "code_wrong",
  "unavailable",
  "failed",
] as const;
/** "branch_limit:3" carries the number the refusal names; adminErrorText() prints it (DL-5416). */
export type AdminErrorKey = (typeof ADMIN_ERRORS)[number] | `branch_limit:${number}`;
const KNOWN = new Set<string>(ADMIN_ERRORS);

export type AdminResult<T> = { ok: true; data: T } | { ok: false; errors: AdminErrorKey[] };

/** The database's refusal (its hint carries the rule key) as language keys. */
export function adminErrorKeys(
  e: { hint?: string | null; code?: string | null; message?: string | null } | null,
): AdminErrorKey[] {
  if (!e) return ["failed"];
  if (e.hint === "branch_limit") {
    const allowed = /\d+/.exec(e.message ?? "")?.[0];
    return [allowed ? `branch_limit:${Number(allowed)}` : "branch_limit"];
  }
  const parts = (e.hint ?? "")
    .split(",")
    .map((p) => p.trim())
    .filter((p) => KNOWN.has(p)) as AdminErrorKey[];
  if (parts.length) return parts;
  if (e.code === "42501") return ["not_allowed"];
  if (e.code === "22023") return ["value_invalid"];
  return ["failed"];
}

/** A refusal in plain words, with its number when it has one. */
export function adminErrorText(key: AdminErrorKey): string {
  const [name, count] = key.split(":");
  return count
    ? t(`access.admin.errors.${name}Count`, { count: Number(count) })
    : t(`access.admin.errors.${name}`);
}

/** Scopes a role may give a permission (the catalogue's list, also app.permission_scopes). */
export function permissionScopes(key: string): Scope[] {
  return [...scopesOf(key)];
}

/** Permission keys grouped by module, in catalogue order. */
export function groupPermissions(
  keys: Array<{ key: string; module: string; sort_order: number }>,
): Array<{ module: string; keys: string[] }> {
  const groups = new Map<string, string[]>();
  for (const k of [...keys].sort((a, b) => a.sort_order - b.sort_order)) {
    groups.set(k.module, [...(groups.get(k.module) ?? []), k.key]);
  }
  return [...groups].map(([module, ks]) => ({ module, keys: ks }));
}

/** A username suggestion from a full name: lowercase letters and numbers joined by dots, 3-30. */
export function suggestUsername(fullName: string): string {
  const parts = fullName
    .normalize("NFKD")
    .toLowerCase()
    .replace(/[^a-z0-9\s._-]/g, "")
    .split(/[\s._-]+/)
    .filter(Boolean);
  let u = parts
    .join(".")
    .slice(0, 30)
    .replace(/[._-]+$/, "");
  while (u.length > 0 && u.length < 3) u += "1";
  return u;
}

/** Standard 5.1 (DL-2860), the same rule as the database's app.username_is_valid. */
export { USERNAME_PATTERN as USERNAME_RE } from "@/core/auth/password-policy";

/** The state of one person's two-step sign-in, worked out by the database (standard 8.1 §7.2, DL-5873). */
export const TWO_FACTOR_STATUSES = ["not_required", "set_up", "not_set_up", "overdue"] as const;
export type TwoFactorStatus = (typeof TWO_FACTOR_STATUSES)[number];
export const twoFactorTone = {
  not_required: "neutral",
  set_up: "brand",
  not_set_up: "warn",
  overdue: "danger",
} as const satisfies Record<TwoFactorStatus, string>;

export interface StaffRow {
  id: string;
  fullName: string;
  /** Empty once a deactivated person's username has been freed (DL-2862). */
  username: string;
  mobile: string;
  /** The company's own staff number (standard 5.3), optional. */
  employeeId?: string | null;
  roleId: string;
  roleName: string;
  status: StaffStatus;
  hasSignIn: boolean;
  branchIds: string[];
  liveSessions: number;
  lastSignedInAt: string | null;
  /** Read for the staff list only; null when it could not be read. */
  twoFactor?: TwoFactorStatus | null;
}

export interface StaffFilter {
  q: string;
  branchId: string;
  roleId: string;
  status: "" | StaffStatus | "no_sign_in";
  /** "missing": it is asked of the person and not set up, late or not. */
  twoFactor?: "" | TwoFactorStatus | "missing";
}

/** The staff list's search and filters (all on the page; a company has hundreds of staff at most). */
export function filterStaff(rows: StaffRow[], f: StaffFilter): StaffRow[] {
  const q = f.q.trim().toLowerCase();
  const digits = q.replace(/\D/g, "");
  return rows.filter(
    (r) =>
      (!q ||
        r.fullName.toLowerCase().includes(q) ||
        r.username.includes(q) ||
        (r.employeeId ?? "").toLowerCase().includes(q) ||
        (digits.length >= 3 && r.mobile.includes(digits))) &&
      (!f.branchId || r.branchIds.includes(f.branchId)) &&
      (!f.roleId || r.roleId === f.roleId) &&
      (!f.twoFactor ||
        (f.twoFactor === "missing"
          ? r.twoFactor === "not_set_up" || r.twoFactor === "overdue"
          : r.twoFactor === f.twoFactor)) &&
      (!f.status ||
        (f.status === "no_sign_in"
          ? !r.hasSignIn && r.status !== "disabled"
          : r.status === f.status)),
  );
}

/** Locked people first (they are waiting for someone), then by name. */
export function sortStaff(rows: StaffRow[]): StaffRow[] {
  const rank = (s: StaffStatus) =>
    s === "locked" ? 0 : s === "active" ? 1 : s === "suspended" ? 2 : 3;
  return [...rows].sort(
    (a, b) => rank(a.status) - rank(b.status) || a.fullName.localeCompare(b.fullName),
  );
}

/** "access.staff.updated" -> parts for the activity log's labels. */
export function splitAction(action: string): { module: string; record: string; verb: string } {
  const [module = "", record = "", verb = ""] = action.split(".");
  return { module, record, verb };
}

/** One changed field of a log row, as text. Long values are cut. */
export function describeValue(v: unknown): string {
  if (v === null || v === undefined) return "-";
  const s = typeof v === "string" ? v : JSON.stringify(v);
  return s.length > 120 ? `${s.slice(0, 117)}...` : s;
}

/** The fields a log row changed, with old and new value. */
export function changedFields(
  oldValues: Record<string, unknown> | null,
  newValues: Record<string, unknown> | null,
): Array<{ field: string; from: string | null; to: string }> {
  const keys = [...new Set([...Object.keys(oldValues ?? {}), ...Object.keys(newValues ?? {})])];
  return keys
    .filter((k) => !["tenant_id", "id", "created_by"].includes(k))
    .map((k) => {
      // A permission reads by its name on the role page, not by its key.
      const words = (v: unknown) =>
        k === "permission_key" && typeof v === "string" ? permissionLabel(v) : describeValue(v);
      return {
        field: k,
        from: oldValues ? words(oldValues[k]) : null,
        to: words(newValues?.[k]),
      };
    });
}

export const ACTION_PREFIX_RE = /^[a-z_]{2,30}(\.[a-z_]{1,40}){0,2}$/;
export const DATE_RE = /^\d{4}-\d{2}-\d{2}$/;

/** Badge colour per staff status, shared by the staff list and the staff page. */
export const statusTone: Record<string, "brand" | "warn" | "neutral" | "info"> = {
  active: "brand",
  locked: "warn",
  suspended: "warn",
  disabled: "neutral",
  noSignIn: "info",
};

/**
 * "Invited" (language key noSignIn) for an active person who has no sign-in yet; otherwise their
 * status. Disabled shows as "Deactivated" (standard 7.1, DL-2882).
 */
export function statusKey(r: Pick<StaffRow, "status" | "hasSignIn">): string {
  return r.status === "active" && !r.hasSignIn ? "noSignIn" : r.status;
}

/**
 * The same check as the database's app.branch_code_fits, for the form's hint before saving.
 * Standard 6.1 §3.6 (DL-3350): 1 to 15 of A-Z, 0-9, hyphen and dot, starting with a letter or digit. An
 * ID left empty fills itself.
 */
export const BRANCH_CODE_MAX = 15;
export function branchCodeFits(code: string): boolean {
  const c = code.trim().toUpperCase();
  return /^[A-Z0-9][A-Z0-9.-]{0,14}$/.test(c);
}

/**
 * True for the Owner role and any role copied from it (the database's app.auth_is_owner_role).
 * Such a role is given only through the Owner handover (standard 5.4, DL-2884), so the staff form
 * never offers it.
 */
export function isOwnerLikeRole(
  roleId: string,
  roles: ReadonlyArray<{ id: string; baseKey?: string | null; copiedFromRoleId?: string | null }>,
): boolean {
  const byId = new Map(roles.map((r) => [r.id, r]));
  let cur = byId.get(roleId);
  for (let depth = 0; cur && depth < 20; depth++) {
    if (cur.baseKey === "owner") return true;
    cur = cur.copiedFromRoleId ? byId.get(cur.copiedFromRoleId) : undefined;
  }
  return false;
}

/** One of this company's people whose number cannot be a sign-in name: used elsewhere, or by two people here. */
export interface MobileSignInClash {
  id: string;
  name: string;
  mobile: string;
  why: "used" | "twice";
}
/** The mobile sign-in switch's answer: it stays off while `must_change` has people (DL-5256). */
export interface MobileSignInAnswer {
  is_mobile_sign_in_on: boolean;
  must_change?: MobileSignInClash[];
}
/** Who can approve a person's incentives, and who does now (public.earnings_approver_choices). */
export interface ApproverChoices {
  can_change: boolean;
  current: string | null;
  people: Array<{ id: string; name: string; can_approve: boolean }>;
}
