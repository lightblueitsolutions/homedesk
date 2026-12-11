"use server";

import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { isUuid } from "@/core/auth/route";
import { currentSessionId } from "@/core/auth/sign-in";
import { userClient } from "@/core/auth/supabase";
import {
  AUDIENCES,
  HOWS,
  KINDS,
  cleanVoucherCode,
  couponCsv,
  isTime,
  localToIso,
  parseAmount,
  parseMobiles,
  parseOptionalAmount,
  parseOptionalCount,
  voucherErrorKeys,
  type Audience,
  type HowApplied,
  type VoucherErrorKey,
  type VoucherKind,
  type VoucherResult,
} from "../model";
import { keyedDoor } from "@/core/idempotency/server";

// Server actions for vouchers, coupons and VIP (Phase 3 section 5). Same design as the money and
// points actions: each checks who is signed in and the shape of what the screen sent, then ONE
// server-only database call (vouchers_action) acts as the person's live session with the visitor
// address verified from the hosting platform's headers. The database checks every rule again.

const invalid = <T>(): VoucherResult<T> => ({ ok: false, errors: ["value_invalid"] });
const fail = <T>(...errors: VoucherErrorKey[]): VoucherResult<T> => ({ ok: false, errors });

async function call<T>(
  action: string,
  args: Record<string, unknown>,
  requestKey?: unknown,
): Promise<VoucherResult<T>> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return fail("not_signed_in");
  const sessionId = await currentSessionId();
  if (!sessionId) return fail("not_signed_in");
  const { data, error } = await keyedDoor(
    "vouchers_action",
    sessionId,
    visitorIp(await headers()),
    action,
    args,
    requestKey ?? (args as { request_key?: unknown }).request_key,
  );
  if (error) return { ok: false, errors: voucherErrorKeys(error) };
  return { ok: true, data: (data as { data: T }).data };
}

const rec = (v: unknown): Record<string, unknown> | null =>
  v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : null;
const uuids = (v: unknown): string[] | null =>
  Array.isArray(v) && v.every(isUuid) ? [...new Set(v as string[])] : null;
const text = (v: unknown, max: number): string | null =>
  typeof v === "string" && v.trim().length >= 1 && v.trim().length <= max ? v.trim() : null;

/** The company's time zone (dates on the voucher form are typed in it). */
async function companyTimeZone(): Promise<string> {
  const db = await userClient();
  const { data } = await db.from("tenant_settings").select("time_zone").maybeSingle();
  return (data as { time_zone?: string } | null)?.time_zone ?? "Asia/Kolkata";
}

async function companyPhoneCode(): Promise<string> {
  const db = await userClient();
  const { data } = await db.from("tenant_settings").select("phone_country_code").maybeSingle();
  return (data as { phone_country_code?: string } | null)?.phone_country_code ?? "+91";
}

/**
 * Makes or changes a voucher (Settings, Vouchers). Dates are typed in the company's time zone;
 * named customers are typed as their mobile numbers and found among the company's customers.
 */
export async function saveVoucher(
  input: unknown,
  requestKey: string,
): Promise<VoucherResult<{ id: string }>> {
  const a = rec(input);
  if (!a) return invalid();
  if (a.id !== null && a.id !== undefined && !isUuid(a.id)) return invalid();
  const kind = a.kind as VoucherKind;
  const how = a.howApplied as HowApplied;
  const audience = a.audience as Audience;
  if (!KINDS.includes(kind) || !HOWS.includes(how) || !AUDIENCES.includes(audience))
    return invalid();
  if (typeof a.isActive !== "boolean" || typeof a.isFlash !== "boolean") return invalid();
  const workspaceIds = uuids(a.workspaceIds);
  const branchIds = uuids(a.branchIds);
  const roleIds = uuids(a.applyRoleIds);
  if (!workspaceIds || !branchIds || !roleIds) return invalid();

  const errors: VoucherErrorKey[] = [];
  const name = text(a.name, 120);
  if (!name) errors.push("name_required");
  let value: string | null = "";
  if (kind === "percent_off") {
    value = parseAmount(a.value);
    if (!value || Number(value) > 100) errors.push("voucher_value_invalid");
  } else if (kind === "flat_off") {
    value = parseAmount(a.value);
    if (!value) errors.push("voucher_value_invalid");
  }
  const max = kind === "percent_off" ? parseOptionalAmount(a.maxDiscount) : "";
  const min = parseOptionalAmount(a.minInvoice);
  const budget = parseOptionalAmount(a.budget);
  if (max === null || min === null || budget === null) errors.push("amount_invalid");
  const usesLimit = parseOptionalCount(a.usesLimit);
  const perCustomer = parseOptionalCount(a.perCustomerLimit);
  if (usesLimit === null || perCustomer === null) errors.push("limit_invalid");
  const code = how === "code" ? cleanVoucherCode(a.code) : null;
  if (how === "code" && !code) errors.push("voucher_code_invalid");
  if (!workspaceIds.length || !branchIds.length) errors.push("voucher_where_required");

  let weekdays: number[] = [];
  let timeFrom = "";
  let timeTo = "";
  if (a.isFlash) {
    if (
      !Array.isArray(a.weekdays) ||
      !a.weekdays.every((d) => Number.isInteger(d) && d >= 1 && d <= 7)
    )
      return invalid();
    weekdays = [...new Set(a.weekdays as number[])].sort();
    if (!weekdays.length) errors.push("voucher_hours_invalid");
    if (!isTime(a.timeFrom) || !isTime(a.timeTo) || a.timeFrom >= a.timeTo)
      errors.push("voucher_hours_invalid");
    else {
      timeFrom = a.timeFrom;
      timeTo = a.timeTo;
    }
  }

  let mobiles: string[] = [];
  if (audience === "named") {
    const m = parseMobiles(a.namedMobiles, await companyPhoneCode());
    if (m === null) errors.push("voucher_named_unknown");
    else if (!m.length) errors.push("voucher_named_required");
    else mobiles = m;
  }

  const tz = await companyTimeZone();
  const from = localToIso(a.validFrom, tz);
  const to = localToIso(a.validTo, tz);
  if (!from || !to || to <= from) errors.push("voucher_dates_invalid");
  if (errors.length) return { ok: false, errors: [...new Set(errors)] };

  let namedIds: string[] = [];
  if (mobiles.length) {
    const db = await userClient();
    const { data } = await db
      .from("customers")
      .select("id, mobile")
      .in("mobile", mobiles)
      .eq("status", "active");
    const rows = (data ?? []) as { id: string; mobile: string }[];
    if (new Set(rows.map((r) => r.mobile)).size !== mobiles.length)
      return fail("voucher_named_unknown");
    namedIds = rows.map((r) => r.id);
  }

  return call(
    "save",
    {
      id: a.id ?? null,
      name,
      kind,
      value: kind === "free_delivery" ? "" : value,
      max_discount: max,
      min_invoice: min,
      workspace_ids: workspaceIds,
      branch_ids: branchIds,
      audience,
      named_customer_ids: namedIds,
      how_applied: how === "coupon" ? "code" : how,
      is_coupon: how === "coupon",
      code: code ?? "",
      valid_from: from,
      valid_to: to,
      weekdays,
      time_from: timeFrom,
      time_to: timeTo,
      budget,
      uses_limit: usesLimit,
      per_customer_limit: perCustomer,
      apply_role_ids: roleIds,
      is_active: a.isActive,
    },
    requestKey,
  );
}

/** Switches a voucher on or off. */
export async function switchVoucher(
  input: unknown,
  requestKey: string,
): Promise<VoucherResult<unknown>> {
  const a = rec(input);
  if (!a || !isUuid(a.id) || typeof a.isActive !== "boolean") return invalid();
  return call("switch", { id: a.id, is_active: a.isActive }, requestKey);
}

/** Makes single-use codes for a coupon voucher (1 to 1,000 at a time). */
export async function makeCoupons(
  input: unknown,
  requestKey: string,
): Promise<VoucherResult<{ made: number }>> {
  const a = rec(input);
  if (!a || !isUuid(a.voucherId)) return invalid();
  const n = parseOptionalCount(a.count);
  if (!n || Number(n) > 1000) return fail("coupon_count_invalid");
  return call("make_coupons", { voucher_id: a.voucherId, count: n }, requestKey);
}

/** A coupon voucher's codes as a CSV file's text, for the download (voucher managers only). */
export async function couponCodesCsv(input: unknown): Promise<VoucherResult<{ csv: string }>> {
  const a = rec(input);
  if (!a || !isUuid(a.voucherId)) return invalid();
  const me = await getAccess();
  if (!me || me.kind !== "staff") return fail("not_signed_in");
  const db = await userClient();
  const { data, error } = await db.rpc("voucher_coupon_codes", { p_voucher_id: a.voucherId });
  if (error) return { ok: false, errors: voucherErrorKeys(error) };
  if (!Array.isArray(data)) return fail("not_allowed");
  return { ok: true, data: { csv: couponCsv(data as { code: string; used_at: string | null }[]) } };
}

/**
 * Applies a voucher to a job: a voucher staff picked (or the pre-selected automatic one), or a code
 * the customer gave. Returns the discount to give in the billing software.
 */
export async function applyVoucher(
  input: unknown,
): Promise<VoucherResult<{ discount: number; name?: string }>> {
  const a = rec(input);
  if (!a || !isUuid(a.jobId) || !isUuid(a.requestKey)) return invalid();
  const bill = parseAmount(a.billAmount);
  if (!bill) return fail("amount_invalid");
  const code = typeof a.code === "string" && a.code.trim() ? a.code.trim().toUpperCase() : null;
  if (code !== null && !/^[A-Z0-9-]{3,30}$/.test(code)) return fail("voucher_code_unknown");
  if (code === null && !isUuid(a.voucherId)) return fail("voucher_pick_required");
  return call("apply", {
    job_id: a.jobId,
    ...(code ? { code } : { voucher_id: a.voucherId }),
    bill_amount: bill,
    request_key: a.requestKey,
  });
}

/** Takes the voucher off an open job, with the reason (its use and budget come back). */
export async function removeVoucher(input: unknown): Promise<VoucherResult<unknown>> {
  const a = rec(input);
  if (!a || !isUuid(a.jobId) || !isUuid(a.requestKey)) return invalid();
  const reason = text(a.reason, 300);
  if (!reason) return fail("reason_required");
  return call("remove", { job_id: a.jobId, reason, request_key: a.requestKey });
}

/** Switches a customer's VIP on or off ("Set VIP"). */
export async function setVip(
  input: unknown,
  requestKey: string,
): Promise<VoucherResult<{ is_vip: boolean }>> {
  const a = rec(input);
  if (!a || !isUuid(a.customerId) || typeof a.isVip !== "boolean") return invalid();
  return call("set_vip", { customer_id: a.customerId, is_vip: a.isVip }, requestKey);
}

/** The automatic VIP amount (blank: VIP is set by hand only). */
export async function saveVipSettings(
  input: unknown,
  requestKey: string,
): Promise<VoucherResult<unknown>> {
  const a = rec(input);
  if (!a) return invalid();
  const amount = parseOptionalAmount(a.autoVipSalesAmount);
  if (amount === null) return fail("amount_invalid");
  return call("vip_settings", { auto_vip_sales_amount: amount }, requestKey);
}
