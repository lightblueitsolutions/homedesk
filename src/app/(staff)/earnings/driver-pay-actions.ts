"use server";

import type { SupabaseClient } from "@supabase/supabase-js";
import { headers } from "next/headers";
import { getAccess, type StaffAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { userClient } from "@/core/auth/supabase";
import {
  errorKeysFrom,
  isDay,
  isUuid,
  PAYOUT_STATUSES,
  type DriverPayResult,
  type JobDriverPay,
  type PayoutsPage,
  type Preview,
  type ProfilesData,
} from "@/modules/driver-pay/model";
import { parseAmount } from "@/modules/money/model";
import { keyedDoor } from "@/core/idempotency/server";

// Server actions for the driver pay screens. Same design as the money and earnings actions (PR 5's
// one-call pattern): each checks who is signed in and the shape of what the screen sent, then every
// change goes through ONE server-only database call (driver_pay_action) that acts as the person's
// live session and records the visitor address verified from the hosting platform's own headers.
// The database checks every permission and money rule again; its refusals come back as language
// keys. Reads run as the signed-in person and the database decides what they may see.

type Ctx = { me: StaffAccess; db: SupabaseClient; sessionId: string; ip: string | null };

async function ctx(): Promise<Ctx | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return null;
  const sessionId = await currentSessionId();
  if (!sessionId) return null;
  return { me, db: await userClient(), sessionId, ip: visitorIp(await headers()) };
}

const invalid = <T>(): DriverPayResult<T> => ({ ok: false, errors: ["value_invalid"] });
const badAmount = <T>(): DriverPayResult<T> => ({ ok: false, errors: ["amount_invalid"] });
const notSignedIn = <T>(): DriverPayResult<T> => ({ ok: false, errors: ["not_signed_in"] });

/** One driver pay change through the server-only door, as the person, with their verified address. */
async function call<T>(
  action: string,
  args: Record<string, unknown>,
  requestKey?: unknown,
): Promise<DriverPayResult<T>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const { data, error } = await keyedDoor(
    "driver_pay_action",
    c.sessionId,
    c.ip,
    action,
    args,
    requestKey ?? (args as { request_key?: unknown }).request_key,
  );
  if (error) return { ok: false, errors: errorKeysFrom(error) };
  return { ok: true, data: (data as { data: T }).data };
}

/** A read as the signed-in person: null when they may not see it. */
async function read<T>(fn: string, args: Record<string, unknown>): Promise<T | null> {
  const c = await ctx();
  if (!c) return null;
  const { data, error } = await c.db.rpc(fn, args);
  return error ? null : ((data as T | null) ?? null);
}

const asRecord = (v: unknown): Record<string, unknown> | null =>
  v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : null;
const shortText = (v: unknown, max: number): string | null =>
  typeof v === "string" && v.trim().length > 0 && v.length <= max ? v.trim() : null;
/** A number box as typed (or empty): at most 20 characters of digits, a dot and commas. */
const numberText = (v: unknown): string | null | undefined => {
  if (v === undefined || v === null || v === "") return null;
  if (typeof v !== "string" || v.length > 20 || !/^[0-9.,\s]*$/.test(v)) return undefined;
  return v.trim().replace(/,/g, "") || null;
};

/** The rules list from the editor: plain objects of short number texts. The database checks them. */
function rulesOf(v: unknown): Array<Record<string, string>> | null {
  if (!Array.isArray(v) || v.length > 30) return null;
  const out: Array<Record<string, string>> = [];
  for (const r of v) {
    const a = asRecord(r);
    if (!a || typeof a.rule_type !== "string" || a.rule_type.length > 40) return null;
    const one: Record<string, string> = { rule_type: a.rule_type };
    for (const [k, val] of Object.entries(a)) {
      if (k === "rule_type") continue;
      if (!/^[a-z_]{2,20}$/.test(k)) return null;
      const n = numberText(val);
      if (n === undefined) return null;
      if (n !== null) one[k] = n;
    }
    out.push(one);
  }
  return out;
}

// ---------------------------------------------------------------- reads

export async function loadProfiles(): Promise<ProfilesData | null> {
  return read<ProfilesData>("driver_pay_profiles", {});
}

export async function loadPayouts(input: unknown): Promise<PayoutsPage | null> {
  const a = asRecord(input) ?? {};
  const status = a.status ?? null;
  if (status !== null && !PAYOUT_STATUSES.includes(status as never)) return null;
  const branch = a.branchId ?? null;
  if (branch !== null && !isUuid(branch)) return null;
  const from = a.from ?? null;
  const to = a.to ?? null;
  if ((from !== null && !isDay(from)) || (to !== null && !isDay(to))) return null;
  return read<PayoutsPage>("driver_pay_payouts", {
    p_status: status,
    p_branch_id: branch,
    p_from: from,
    p_to: to,
  });
}

export async function loadJobDriverPay(jobId: unknown): Promise<JobDriverPay | null> {
  return isUuid(jobId) ? read<JobDriverPay>("driver_pay_job", { p_job_id: jobId }) : null;
}

/** The profile editor's live preview: the same checks and calculation as a save and a real line. */
export async function previewProfile(input: unknown): Promise<DriverPayResult<Preview>> {
  const a = asRecord(input);
  const rules = a ? rulesOf(a.rules) : null;
  if (!a || !rules || typeof a.tipsPassThrough !== "boolean") return invalid();
  const nums = ["distance", "orderValue", "deliveryFee", "tip"].map((k) => numberText(a[k]));
  if (nums.some((n) => n === undefined)) return invalid();
  const c = await ctx();
  if (!c) return notSignedIn();
  const { data, error } = await c.db.rpc("driver_pay_preview", {
    p_rules: rules,
    p_tips_pass_through: a.tipsPassThrough,
    p_distance: nums[0],
    p_order_value: nums[1],
    p_delivery_fee: nums[2],
    p_tip: nums[3],
  });
  if (error) return { ok: false, errors: errorKeysFrom(error) };
  if (!data) return { ok: false, errors: ["not_allowed"] };
  return { ok: true, data: data as Preview };
}

// ---------------------------------------------------------------- profiles

export async function saveProfile(
  input: unknown,
  requestKey: string,
): Promise<DriverPayResult<{ profile_id: string }>> {
  const a = asRecord(input);
  if (!a) return invalid();
  const id = a.profile_id ?? null;
  const rules = rulesOf(a.rules);
  if (
    (id !== null && !isUuid(id)) ||
    typeof a.name !== "string" ||
    a.name.length > 80 ||
    typeof a.is_tips_pass_through !== "boolean" ||
    typeof a.is_full_time !== "boolean" ||
    !rules
  )
    return invalid();
  return call(
    "save_profile",
    {
      profile_id: id,
      name: a.name,
      is_tips_pass_through: a.is_tips_pass_through,
      is_full_time: a.is_full_time,
      rules,
    },
    requestKey,
  );
}

export async function setProfileActive(
  input: unknown,
  requestKey: string,
): Promise<DriverPayResult<{ profile_id: string }>> {
  const a = asRecord(input);
  if (!a || !isUuid(a.profileId) || typeof a.isActive !== "boolean") return invalid();
  return call("set_profile_active", { profile_id: a.profileId, is_active: a.isActive }, requestKey);
}

export async function assignDriver(
  input: unknown,
  requestKey: string,
): Promise<DriverPayResult<{ profile_id: string }>> {
  const a = asRecord(input);
  if (!a || !isUuid(a.profileId) || !isUuid(a.driverId) || typeof a.on !== "boolean")
    return invalid();
  if (a.kind !== "staff" && a.kind !== "external") return invalid();
  return call(
    "assign_driver",
    {
      profile_id: a.profileId,
      staff_id: a.kind === "staff" ? a.driverId : null,
      external_driver_id: a.kind === "external" ? a.driverId : null,
      on: a.on,
    },
    requestKey,
  );
}

// ---------------------------------------------------------------- payout lines

export async function overridePayout(
  input: unknown,
  requestKey: string,
): Promise<DriverPayResult<{ id: string }>> {
  const a = asRecord(input);
  const reason = a ? shortText(a.reason, 300) : null;
  if (!a || !isUuid(a.payoutId) || !reason || typeof a.amount !== "string") return invalid();
  const amount = a.amount.trim().replace(/,/g, "");
  if (!/^[0-9]{1,9}(\.[0-9]{1,2})?$/.test(amount)) return badAmount();
  return call("override", { payout_id: a.payoutId, amount, reason }, requestKey);
}

/** The pay of an outside driver without a pay profile, with the reason (DL-5927). */
export async function enterPayout(input: unknown): Promise<DriverPayResult<{ id: string }>> {
  const a = asRecord(input);
  const reason = a ? shortText(a.reason, 300) : null;
  if (!a || !isUuid(a.jobId) || !reason || !isUuid(a.requestKey)) return invalid();
  const amount = typeof a.amount === "string" ? parseAmount(a.amount) : null;
  if (!amount) return badAmount();
  return call("enter", { job_id: a.jobId, amount, reason, request_key: a.requestKey });
}

export async function approvePayouts(
  ids: unknown,
  requestKey: string,
): Promise<DriverPayResult<{ count: number }>> {
  if (!Array.isArray(ids) || !ids.length || ids.length > 200 || !ids.every(isUuid))
    return invalid();
  return call("approve", { payout_ids: ids }, requestKey);
}

export async function settlePayouts(
  ids: unknown,
  requestKey: string,
): Promise<DriverPayResult<{ count: number }>> {
  if (!Array.isArray(ids) || !ids.length || ids.length > 200 || !ids.every(isUuid))
    return invalid();
  return call("settle", { payout_ids: ids }, requestKey);
}

export async function correctPayout(input: unknown): Promise<DriverPayResult<{ id: string }>> {
  const a = asRecord(input);
  const reason = a ? shortText(a.reason, 300) : null;
  if (!a || !isUuid(a.payoutId) || !reason || !isUuid(a.requestKey)) return invalid();
  if (a.direction !== "plus" && a.direction !== "minus") return invalid();
  const amount = typeof a.amount === "string" ? parseAmount(a.amount) : null;
  if (!amount) return badAmount();
  return call("correct", {
    payout_id: a.payoutId,
    direction: a.direction,
    amount,
    reason,
    request_key: a.requestKey,
  });
}

// ---------------------------------------------------------------- tips

export async function recordTip(input: unknown): Promise<DriverPayResult<{ id: string }>> {
  const a = asRecord(input);
  if (!a || !isUuid(a.jobId) || !isUuid(a.modeId) || !isUuid(a.requestKey)) return invalid();
  const amount = typeof a.amount === "string" ? parseAmount(a.amount) : null;
  if (!amount) return badAmount();
  const reference =
    a.reference === undefined || a.reference === "" ? null : shortText(a.reference, 80);
  if (a.reference && !reference) return { ok: false, errors: ["reference_invalid"] };
  const staff = a.collectedByStaffId ?? null;
  const driver = a.collectedByDriverId ?? null;
  if ((staff !== null && !isUuid(staff)) || (driver !== null && !isUuid(driver))) return invalid();
  return call("record_tip", {
    job_id: a.jobId,
    payment_mode_id: a.modeId,
    amount,
    reference,
    collected_by_staff_id: staff,
    collected_by_external_driver_id: driver,
    request_key: a.requestKey,
  });
}
