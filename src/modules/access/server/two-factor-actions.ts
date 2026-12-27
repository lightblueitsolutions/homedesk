"use server";

import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { isEmailConfigured } from "@/core/auth/email";
import { visitorIp } from "@/core/auth/request";
import { isUuid } from "@/core/auth/route";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient } from "@/core/auth/supabase";
import { sealSecret, unseal } from "@/core/auth/seal";
import { verifyTotp } from "@/core/auth/totp";
import { newAuthenticator, newBackupCodes, type AuthenticatorSetup } from "@/core/auth/two-factor";
import { adminErrorKeys, type AdminResult, type MobileSignInAnswer } from "../admin-model";

/**
 * Two-factor settings (standard 6.1 §5.7, DL-3120..3149). Each save goes through the server-only
 * sign-in door, public.sign_in_action, as the person's own live session; the database checks who
 * may change what and logs every change. Saving the same settings twice changes nothing more, so
 * these carry no one-time key (DL-3115). Whether email sending is set up is added here, from the
 * server's own settings, never from the browser.
 */
async function door<T>(action: string, args: Record<string, unknown>): Promise<AdminResult<T>> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, errors: ["not_signed_in"] };
  const sessionId = await currentSessionId();
  if (!sessionId) return { ok: false, errors: ["not_signed_in"] };
  const { data, error } = await serverKeyClient().rpc("sign_in_action", {
    p_session_id: sessionId,
    p_ip: visitorIp(await headers()),
    p_action: action,
    p_args: { ...args, email_ready: isEmailConfigured() },
  });
  if (error) return { ok: false, errors: adminErrorKeys(error) };
  return { ok: true, data: data as T };
}

export interface RoleTwoFactorInput {
  roleId: string;
  mode: "off" | "optional" | "mandatory";
  methods: ("app" | "email")[];
  rememberDays: number;
  selfOff: boolean;
  backupCodes: boolean;
  /** Only when the role becomes Mandatory: 0 is now, else 1 to 14 days (standard 8.1 §5.7). */
  graceDays?: number;
}

/** A role's two-factor (the Super Admin). */
export async function saveRoleTwoFactor(input: unknown): Promise<AdminResult<unknown>> {
  const v = input as Partial<RoleTwoFactorInput> | null;
  if (
    !v ||
    !isUuid(v.roleId) ||
    !["off", "optional", "mandatory"].includes(String(v.mode)) ||
    !Array.isArray(v.methods) ||
    !v.methods.every((m) => m === "app" || m === "email") ||
    !Number.isInteger(v.rememberDays) ||
    (v.graceDays !== undefined && !Number.isInteger(v.graceDays))
  )
    return { ok: false, errors: ["value_invalid"] };
  return door("role_two_factor", {
    role_id: v.roleId,
    mode: v.mode,
    methods: v.methods,
    remember_days: v.rememberDays,
    self_off: v.selfOff === true,
    backup_codes: v.backupCodes !== false,
    ...(v.graceDays === undefined ? {} : { grace_days: v.graceDays }),
  });
}

/** One person's two-factor switch and lock (whoever manages that person). */
export async function saveStaffTwoFactor(
  staffId: unknown,
  isOn: unknown,
  isLocked: unknown,
): Promise<AdminResult<unknown>> {
  if (!isUuid(staffId) || typeof isOn !== "boolean" || typeof isLocked !== "boolean")
    return { ok: false, errors: ["value_invalid"] };
  return door("staff_two_factor", { staff_id: staffId, is_on: isOn, is_locked: isLocked });
}

/**
 * Removes a person's authenticator, backup codes and remembered computers, and signs them out
 * everywhere, AI apps too. Whoever resets says that they recognised the person outside HomeDesk.
 */
export async function resetStaffTwoFactor(
  staffId: unknown,
  identityChecked: unknown,
): Promise<AdminResult<unknown>> {
  if (!isUuid(staffId)) return { ok: false, errors: ["value_invalid"] };
  return door("reset_two_factor", {
    staff_id: staffId,
    identity_checked: identityChecked === true,
  });
}

/** My own switch, when my role leaves it to me. */
export async function setMyTwoFactor(on: unknown): Promise<AdminResult<unknown>> {
  if (typeof on !== "boolean") return { ok: false, errors: ["value_invalid"] };
  return door("my_two_factor", { on });
}

/** A new authenticator key for me to scan; nothing is kept until I confirm it with a code. */
export async function startMyAuthenticator(): Promise<AdminResult<AuthenticatorSetup>> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, errors: ["not_signed_in"] };
  const setup = newAuthenticator(me.username);
  return setup ? { ok: true, data: setup } : { ok: false, errors: ["unavailable"] };
}

/** Keeps my new authenticator once its first code is right. */
export async function confirmMyAuthenticator(
  sealed: unknown,
  code: unknown,
): Promise<AdminResult<unknown>> {
  const key = sealSecret();
  if (typeof sealed !== "string" || sealed.length > 400 || typeof code !== "string" || !key)
    return { ok: false, errors: ["value_invalid"] };
  const plain = unseal(sealed, key);
  const step = plain ? verifyTotp(plain, code.trim(), Date.now()) : null;
  if (step === null) return { ok: false, errors: ["code_wrong"] };
  return door("my_authenticator", { secret_enc: sealed, step });
}

/** 10 new backup codes for a Super Admin, shown once; the old set stops working. */
export async function makeMyBackupCodes(): Promise<AdminResult<{ codes: string[] }>> {
  const { codes, hashes } = newBackupCodes();
  const saved = await door("my_backup_codes", { hashes });
  return saved.ok ? { ok: true, data: { codes } } : saved;
}

/** My own username, from My profile (standard 6.1 §5.1). */
export async function changeMyUsername(
  username: unknown,
): Promise<AdminResult<{ username: string }>> {
  if (typeof username !== "string" || username.length > 60)
    return { ok: false, errors: ["username_invalid"] };
  return door("my_username", { username: username.trim() });
}

/** Sign-in with a mobile number and password, a company switch (standard 6.1 §5.3). */
export async function setMobileSignIn(on: unknown): Promise<AdminResult<MobileSignInAnswer>> {
  if (typeof on !== "boolean") return { ok: false, errors: ["value_invalid"] };
  return door("mobile_sign_in", { on });
}
