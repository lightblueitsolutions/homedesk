"use server";

import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { userClient } from "@/core/auth/supabase";
import { readAnswer } from "@/core/auth/link-read";
import {
  cleanMobile,
  cleanNumber,
  errorKeysFrom,
  isMonth,
  isUuid,
  LINE_STATUSES,
  type JobReferral,
  type LineStatus,
  type Promoter,
  type PromoterPayPage,
  type ReferralResult,
  type ReferralSettings,
  type ReferrerMatch,
} from "@/modules/referrals/model";
import { keyedDoor } from "@/core/idempotency/server";

// Referrals and promoter pay (DL-1400 to DL-1412). Every change goes through ONE server-only
// database call (referrals_action) that acts as the person's live session and records the visitor
// address verified from the hosting platform. The database checks every permission and rule again.
// Reads run as the signed-in person.

const invalid = <T>(): ReferralResult<T> => ({ ok: false, errors: ["value_invalid"] });

async function door<T>(
  action: string,
  args: Record<string, unknown>,
  requestKey?: unknown,
): Promise<ReferralResult<T>> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, errors: ["not_signed_in"] };
  const sessionId = await currentSessionId();
  if (!sessionId) return { ok: false, errors: ["not_signed_in"] };
  const { data, error } = await keyedDoor(
    "referrals_action",
    sessionId,
    visitorIp(await headers()),
    action,
    args,
    requestKey ?? (args as { request_key?: unknown }).request_key,
  );
  if (error) return { ok: false, errors: errorKeysFrom(error) };
  return { ok: true, data: (data as { data: T }).data };
}

const rec = (v: unknown): Record<string, unknown> | null =>
  v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : null;

// ---------------------------------------------------------------- settings and promoters

export async function saveReferralSettings(
  input: unknown,
  requestKey: string,
): Promise<ReferralResult<ReferralSettings>> {
  const a = rec(input);
  if (!a || typeof a.isOn !== "boolean") return invalid();
  const points = cleanNumber(String(a.referrerPoints ?? ""));
  const newPoints = cleanNumber(String(a.newCustomerPoints ?? ""));
  const pay = cleanNumber(String(a.promoterPay ?? ""));
  if (points === null || points === "") return { ok: false, errors: ["points_invalid"] };
  if (newPoints === null) return { ok: false, errors: ["new_points_invalid"] };
  if (pay === null) return { ok: false, errors: ["amount_invalid"] };
  if (
    a.newCustomerReward !== "none" &&
    a.newCustomerReward !== "points" &&
    a.newCustomerReward !== "voucher"
  ) {
    return invalid();
  }
  const voucherId = a.newCustomerReward === "voucher" ? a.newCustomerVoucherId : null;
  if (a.newCustomerReward === "voucher" && !isUuid(voucherId)) {
    return { ok: false, errors: ["voucher_invalid"] };
  }
  return door<ReferralSettings>(
    "save_settings",
    {
      is_referrals_on: a.isOn,
      referrer_reward_points: points,
      new_customer_reward: a.newCustomerReward,
      new_customer_reward_points: newPoints,
      new_customer_voucher_id: voucherId,
      promoter_pay_amount: pay,
    },
    requestKey,
  );
}

export async function savePromoter(
  input: unknown,
  requestKey: string,
): Promise<ReferralResult<Promoter>> {
  const a = rec(input);
  if (!a) return invalid();
  const id = a.id === undefined || a.id === null ? null : a.id;
  const staffId = a.staffId === undefined || a.staffId === null ? null : a.staffId;
  if ((id !== null && !isUuid(id)) || (staffId !== null && !isUuid(staffId))) return invalid();
  const isActive = a.isActive === undefined ? true : a.isActive;
  if (typeof isActive !== "boolean") return invalid();
  const name = typeof a.name === "string" ? a.name.trim().slice(0, 120) : "";
  let mobile: string | null = null;
  if (staffId === null && typeof a.mobile === "string" && a.mobile.trim() !== "") {
    mobile = cleanMobile(a.mobile);
    if (!mobile) return { ok: false, errors: ["mobile_invalid"] };
  }
  return door<Promoter>(
    "save_promoter",
    {
      id,
      staff_id: staffId,
      name,
      mobile,
      is_active: isActive,
    },
    requestKey,
  );
}

// ---------------------------------------------------------------- "Referred by"

/** People with this exact mobile who can be the referrer (name only). */
export async function findReferrer(mobile: unknown): Promise<ReferrerMatch[]> {
  if (typeof mobile !== "string") return [];
  const m = cleanMobile(mobile);
  if (!m) return [];
  const me = await getAccess();
  if (!me || me.kind !== "staff") return [];
  const found = readAnswer<{ matches?: ReferrerMatch[] }>(
    "referral_find",
    await (await userClient()).rpc("referral_find", { p_mobile: m }),
  );
  return (found?.matches ?? []).slice(0, 10);
}

export async function recordReferral(
  input: unknown,
  requestKey: string,
): Promise<ReferralResult<{ id: string; status: string }>> {
  const a = rec(input);
  if (!a || !isUuid(a.jobId)) return invalid();
  if (a.kind !== "customer" && a.kind !== "promoter") return invalid();
  if (!isUuid(a.referrerId)) return invalid();
  return door(
    "record",
    {
      job_id: a.jobId,
      referrer_customer_id: a.kind === "customer" ? a.referrerId : null,
      promoter_id: a.kind === "promoter" ? a.referrerId : null,
    },
    requestKey,
  );
}

export async function cancelReferral(
  input: unknown,
  requestKey: string,
): Promise<ReferralResult<{ id: string }>> {
  const a = rec(input);
  if (!a || !isUuid(a.referralId) || typeof a.reason !== "string") return invalid();
  const reason = a.reason.trim();
  if (!reason || reason.length > 300) return { ok: false, errors: ["reason_required"] };
  return door("cancel", { referral_id: a.referralId, reason }, requestKey);
}

export async function loadJobReferral(jobId: unknown): Promise<JobReferral | null> {
  if (!isUuid(jobId)) return null;
  const { data } = await (await userClient()).rpc("referral_for_job", { p_job_id: jobId });
  return (data as JobReferral | null) ?? null;
}

// ---------------------------------------------------------------- promoter pay

export async function loadPromoterPay(input: unknown): Promise<PromoterPayPage | null> {
  const a = rec(input) ?? {};
  const month = a.month === undefined || a.month === null ? null : a.month;
  const status = a.status === undefined || a.status === null ? null : a.status;
  if (month !== null && !isMonth(month)) return null;
  if (status !== null && !LINE_STATUSES.includes(status as LineStatus)) return null;
  const { data } = await (
    await userClient()
  ).rpc("promoter_pay_list", {
    p_month: month,
    p_status: status,
    p_mine: a.mine === true,
  });
  return (data as PromoterPayPage | null) ?? null;
}

const idList = (v: unknown): string[] | null =>
  Array.isArray(v) && v.length >= 1 && v.length <= 500 && v.every(isUuid) ? (v as string[]) : null;

export async function decidePromoterPay(
  input: unknown,
  requestKey: string,
): Promise<ReferralResult<{ count: number }>> {
  const a = rec(input);
  const ids = idList(a?.ids);
  if (!a || !ids || typeof a.approve !== "boolean") return invalid();
  if (!a.approve) {
    const reason = typeof a.reason === "string" ? a.reason.trim() : "";
    if (!reason || reason.length > 300) return { ok: false, errors: ["reason_required"] };
    return door("reject", { line_ids: ids, reason }, requestKey);
  }
  return door("approve", { line_ids: ids }, requestKey);
}

export async function settlePromoterPay(
  input: unknown,
  requestKey: string,
): Promise<ReferralResult<{ count: number }>> {
  const a = rec(input);
  const ids = idList(a?.ids);
  if (!a || !ids) return invalid();
  const note = typeof a.note === "string" ? a.note.trim() : "";
  if (note.length > 200) return { ok: false, errors: ["note_invalid"] };
  // The figure the person saw; the database pays nothing when it has changed since.
  if (typeof a.total !== "number" || !Number.isFinite(a.total)) return invalid();
  return door(
    "settle",
    { line_ids: ids, note: note || null, total: a.total.toFixed(2) },
    requestKey,
  );
}
