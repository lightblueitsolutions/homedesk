"use server";

import { headers } from "next/headers";
import { whatsAppDigits } from "@/core/phone";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { isUuid } from "@/core/auth/route";
import { currentSessionId } from "@/core/auth/sign-in";
import {
  PACKAGE_KINDS,
  hasPrepaid,
  hasVisits,
  isDay,
  linesTotal,
  membershipErrorKeys,
  parseMoney,
  parseWhole,
  type MembershipResult,
  type PackageKind,
} from "../model";
import { keyedDoor } from "@/core/idempotency/server";

// Server actions for membership packages and the prepaid balance (Phase 3 section 6). Same design as
// the money and points actions: each checks who is signed in and the shape of what the screen sent,
// then ONE server-only database call (memberships_action) acts as the person's live session with the
// visitor address verified from the hosting platform's headers. The database checks every rule again.

const invalid = <T>(): MembershipResult<T> => ({ ok: false, errors: ["value_invalid"] });

async function call<T>(
  action: string,
  args: Record<string, unknown>,
  requestKey?: unknown,
): Promise<MembershipResult<T>> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, errors: ["not_signed_in"] };
  const sessionId = await currentSessionId();
  if (!sessionId) return { ok: false, errors: ["not_signed_in"] };
  const { data, error } = await keyedDoor(
    "memberships_action",
    sessionId,
    visitorIp(await headers()),
    action,
    args,
    requestKey ?? (args as { request_key?: unknown }).request_key,
  );
  if (error) return { ok: false, errors: membershipErrorKeys(error) };
  return { ok: true, data: (data as { data: T }).data };
}

const rec = (v: unknown): Record<string, unknown> | null =>
  v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : null;
const text = (v: unknown, max: number): string | null =>
  typeof v === "string" && v.trim().length >= 1 && v.trim().length <= max ? v.trim() : null;

/** Makes or changes a package ("Manage loyalty settings"). */
export async function savePackage(
  input: unknown,
  requestKey: string,
): Promise<MembershipResult<{ id: string }>> {
  const a = rec(input);
  if (!a) return invalid();
  if (a.id !== null && !isUuid(a.id)) return invalid();
  if (typeof a.isActive !== "boolean") return invalid();
  if (!(PACKAGE_KINDS as readonly unknown[]).includes(a.kind)) return invalid();
  const kind = a.kind as PackageKind;
  const name = text(a.name, 120);
  if (!name) return { ok: false, errors: ["name_required"] };
  const args: Record<string, unknown> = { id: a.id, name, kind, is_active: a.isActive };
  if (hasVisits(kind)) {
    const visits = parseWhole(a.visits, 1, 1000);
    if (visits === null) return { ok: false, errors: ["membership_visits_invalid"] };
    if (!Array.isArray(a.workspaceIds) || !a.workspaceIds.every(isUuid)) return invalid();
    if (a.workspaceIds.length === 0)
      return { ok: false, errors: ["membership_workspaces_required"] };
    args.visits = String(visits);
    args.visit_workspace_ids = a.workspaceIds;
  }
  if (hasPrepaid(kind)) {
    const pre = parseMoney(a.prepaidAmount);
    if (!pre) return { ok: false, errors: ["membership_prepaid_invalid"] };
    args.prepaid_amount = pre;
  }
  const price = parseMoney(a.price, true);
  if (price === null) return { ok: false, errors: ["amount_invalid"] };
  args.price = price;
  const days = parseWhole(a.validDays, 1, 3650);
  if (days === null) return { ok: false, errors: ["membership_days_invalid"] };
  args.valid_days = String(days);
  return call("save_package", args, requestKey);
}

/** Sells a package to a customer, paid now in one or more modes ("Sell membership"). */
export async function sellMembership(
  input: unknown,
): Promise<MembershipResult<{ id: string; ends_on: string }>> {
  const a = rec(input);
  if (!a || !isUuid(a.customerId) || !isUuid(a.packageId) || !isUuid(a.branchId)) return invalid();
  if (!isUuid(a.requestKey)) return invalid();
  if (!Array.isArray(a.lines) || a.lines.length > 4) return invalid();
  const lines: { payment_mode_id: string; amount: string; reference?: string }[] = [];
  for (const raw of a.lines) {
    const l = rec(raw);
    if (!l || !isUuid(l.modeId)) return { ok: false, errors: ["mode_invalid"] };
    const amount = parseMoney(l.amount);
    if (!amount) return { ok: false, errors: ["amount_invalid"] };
    const ref = typeof l.reference === "string" ? l.reference.trim().slice(0, 80) : "";
    lines.push({ payment_mode_id: l.modeId, amount, ...(ref ? { reference: ref } : {}) });
  }
  if (typeof a.price === "number" && linesTotal(lines) !== a.price)
    return { ok: false, errors: ["membership_lines_total"] };
  return call("sell", {
    customer_id: a.customerId,
    package_id: a.packageId,
    branch_id: a.branchId,
    lines,
    request_key: a.requestKey,
  });
}

/** Uses one visit of the customer's package on a Completed job, or gives it back. */
export async function membershipVisit(input: unknown): Promise<MembershipResult<unknown>> {
  const a = rec(input);
  if (!a || !isUuid(a.jobId) || !isUuid(a.requestKey)) return invalid();
  if (a.give === true) {
    const reason = text(a.reason, 300);
    if (!reason) return { ok: false, errors: ["reason_required"] };
    return call("return_visit", { job_id: a.jobId, reason, request_key: a.requestKey });
  }
  if (a.membershipId !== undefined && a.membershipId !== null && !isUuid(a.membershipId))
    return invalid();
  return call("use_visit", {
    job_id: a.jobId,
    ...(a.membershipId ? { membership_id: a.membershipId } : {}),
    request_key: a.requestKey,
  });
}

/** The Owner cancels a package sold by mistake, while nothing of it is used (DL-6040). */
export async function cancelMembershipSale(
  input: unknown,
): Promise<MembershipResult<{ given_back: number }>> {
  const a = rec(input);
  if (!a || !isUuid(a.membershipId) || !isUuid(a.requestKey)) return invalid();
  const reason = text(a.reason, 300);
  if (!reason) return { ok: false, errors: ["reason_required"] };
  return call("cancel_sale", {
    membership_id: a.membershipId,
    reason,
    request_key: a.requestKey,
  });
}

/** Moves a live package's end date later, with a reason (the Owner). */
export async function extendMembership(
  input: unknown,
): Promise<MembershipResult<{ ends_on: string }>> {
  const a = rec(input);
  if (!a || !isUuid(a.membershipId) || !isUuid(a.requestKey)) return invalid();
  if (!isDay(a.newEndsOn)) return { ok: false, errors: ["extend_date_invalid"] };
  const reason = text(a.reason, 300);
  if (!reason) return { ok: false, errors: ["reason_required"] };
  return call("extend", {
    membership_id: a.membershipId,
    new_ends_on: a.newEndsOn,
    reason,
    request_key: a.requestKey,
  });
}

/**
 * Makes a 7-day link to the customer's read-only wallet page. Only the link goes back to the screen;
 * the person sends it themselves (WhatsApp), so nothing leaves the company without them.
 */
export async function shareWallet(
  input: unknown,
): Promise<MembershipResult<{ url: string; whatsApp: string | null }>> {
  const a = rec(input);
  if (!a || !isUuid(a.customerId) || !isUuid(a.requestKey)) return invalid();
  const r = await call<{
    token: string;
    mobile: string | null;
    phone_code: string | null;
    company: string;
  }>("share_wallet", { customer_id: a.customerId, request_key: a.requestKey });
  if (!r.ok) return r;
  const h = await headers();
  const host = h.get("x-forwarded-host") ?? h.get("host") ?? "";
  const proto = h.get("x-forwarded-proto") ?? "https";
  const url = `${proto}://${host}/w/${r.data.token}`;
  const digits = whatsAppDigits(r.data.mobile, r.data.phone_code ?? "");
  return {
    ok: true,
    data: { url, whatsApp: r.data.mobile && digits ? `https://wa.me/${digits}` : null },
  };
}
