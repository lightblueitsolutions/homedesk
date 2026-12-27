import "server-only";
import { cache } from "react";
import { redirect } from "next/navigation";
import { userClient } from "./supabase";
import { NEUTRAL_WORDS, parseWords, type CompanyWords } from "@/core/i18n/words";
import { setRequestWords } from "@/core/i18n/words";

export type Scope = "full" | "own" | "verification_only";

/** A second step this session will owe, and whether the person has an app to set up (DL-5943). */
export interface TwoFactorNotice {
  startsAt: string;
  setUp: boolean;
}

export interface StaffAccess {
  kind: "staff";
  userId: string;
  staffId: string;
  tenantId: string;
  company: string;
  fullName: string;
  username: string;
  roleName: string;
  isOwner: boolean;
  landing: "field" | "staff";
  idleMinutes: number;
  mayChangeOwnPassword: boolean;
  branchIds: string[];
  /**
   * The locations whose orders the person handles: their own, or every one when the company has one
   * front desk for all of them (DL-5923). Only for orders; everything else uses `branchIds`.
   */
  jobBranchIds: string[];
  permissions: Record<string, Scope>;
  /** Whether the user menu shows AI Assistant: company switch On and the role allows it (§22.6). */
  aiMenu: boolean;
  /** The company's words for a branch and its head (standard 3.2). */
  words: CompanyWords;
  /** Set during the grace period of a role that becomes Mandatory (standard 8.1 §5.7). */
  twoFactor: TwoFactorNotice | null;
}

export type PlatformRole = "super_admin" | "support";

export interface PlatformAccess {
  kind: "platform";
  userId: string;
  fullName: string;
  /** Super admin: everything. Support: view only, no changes, no downloads (Phase 4 section 3.1). */
  platformRole: PlatformRole;
  idleMinutes: number;
}

export type Access = StaffAccess | PlatformAccess;

interface RawAccess {
  kind: "staff" | "platform";
  user_id: string;
  staff_id?: string;
  tenant_id?: string;
  company?: string;
  full_name: string;
  username?: string;
  role_name?: string;
  is_owner?: boolean;
  landing?: "field" | "staff";
  idle_minutes: number;
  platform_role?: PlatformRole;
  may_change_own_password?: boolean;
  branch_ids?: string[];
  job_branch_ids?: string[];
  permissions?: Record<string, Scope>;
  ai_menu?: boolean;
  words?: unknown;
  two_factor?: { starts_at: string; set_up: boolean } | null;
}

/**
 * Who is signed in, and what they may do, read from the database for this request only. Null when
 * nobody is signed in or the session is no longer live (ended, idle, code not yet entered).
 */
export const getAccess = cache(async (): Promise<Access | null> => {
  const supabase = await userClient();
  const { data, error } = await supabase.rpc("my_access");
  if (error || !data) return null;
  const a = data as RawAccess;
  if (a.kind === "platform") {
    return {
      kind: "platform",
      userId: a.user_id,
      fullName: a.full_name,
      platformRole: a.platform_role === "super_admin" ? "super_admin" : "support",
      idleMinutes: a.idle_minutes,
    };
  }
  const words = parseWords(a.words) ?? NEUTRAL_WORDS;
  // Every t() in this request's server components now writes the company's own words.
  setRequestWords(words);
  return {
    kind: "staff",
    userId: a.user_id,
    staffId: a.staff_id!,
    tenantId: a.tenant_id!,
    company: a.company ?? "",
    fullName: a.full_name,
    username: a.username ?? "",
    roleName: a.role_name ?? "",
    isOwner: Boolean(a.is_owner),
    landing: a.landing ?? "staff",
    idleMinutes: a.idle_minutes,
    mayChangeOwnPassword: Boolean(a.may_change_own_password),
    branchIds: a.branch_ids ?? [],
    jobBranchIds: a.job_branch_ids ?? a.branch_ids ?? [],
    permissions: a.permissions ?? {},
    aiMenu: a.ai_menu === true,
    words,
    twoFactor: a.two_factor
      ? { startsAt: a.two_factor.starts_at, setUp: a.two_factor.set_up }
      : null,
  };
});

export function can(access: Access | null, key: string): boolean {
  if (!access || access.kind !== "staff") return false;
  return access.isOwner || key in access.permissions;
}

async function owesSecondStep(): Promise<boolean> {
  const { data } = await (await userClient()).rpc("my_session");
  const s = data as { status?: string; kind?: string } | null;
  return s?.status === "needs_code" && s.kind === "staff";
}

/** For staff pages: the signed-in staff member, or a redirect to the sign-in page. */
export async function requireStaff(permission?: string): Promise<StaffAccess> {
  const access = await getAccess();
  // An open session that owes a second step is not signed out: it goes to the page that asks for it.
  if (!access) redirect((await owesSecondStep()) ? "/sign-in/code" : "/sign-in");
  if (access.kind !== "staff") redirect("/platform");
  if (permission && !can(access, permission)) redirect("/");
  return access;
}

/** True only for a signed-in Super admin (never Support, never staff). */
export function isSuperAdmin(access: Access | null): access is PlatformAccess {
  return access?.kind === "platform" && access.platformRole === "super_admin";
}

/** For platform pages that Super admins and Support may both open (Support sees them read only). */
export async function requirePlatform(): Promise<PlatformAccess> {
  const access = await getAccess();
  if (!access || access.kind !== "platform") redirect("/platform/sign-in");
  return access;
}

/** For platform pages only a Super admin may open: Support is sent back to the tenant list. */
export async function requireSuperAdmin(): Promise<PlatformAccess> {
  const access = await requirePlatform();
  if (access.platformRole !== "super_admin") redirect("/platform");
  return access;
}
