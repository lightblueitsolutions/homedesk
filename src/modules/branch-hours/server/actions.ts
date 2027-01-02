"use server";

import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { isUuid } from "@/core/auth/route";
import { currentSessionId } from "@/core/auth/sign-in";
import {
  branchHoursErrorKeys,
  isIsoDate,
  isTime,
  WEEKDAYS,
  type BranchHoursResult,
  type DayHours,
} from "../model";
import type { HolidayDraft } from "../holidays";
import { keyedDoor } from "@/core/idempotency/server";

// Server actions for branch hours and holidays. Same design as the admin screens: each checks who
// is signed in and the shape of what the screen sent, then the change goes through ONE server-only
// database call (branch_hours_action) that acts as the person's live session and records the
// visitor address verified from the hosting platform's own headers. The database checks again who
// may change the branch (the Owner or its manager) and every rule; its refusals come back as
// language keys.

const invalid = <T>(): BranchHoursResult<T> => ({ ok: false, errors: ["value_invalid"] });

async function call<T>(
  action: string,
  args: Record<string, unknown>,
  requestKey?: unknown,
): Promise<BranchHoursResult<T>> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, errors: ["not_signed_in"] };
  const sessionId = await currentSessionId();
  if (!sessionId) return { ok: false, errors: ["not_signed_in"] };
  const { data, error } = await keyedDoor(
    "branch_hours_action",
    sessionId,
    visitorIp(await headers()),
    action,
    args,
    requestKey ?? (args as { request_key?: unknown }).request_key,
  );
  if (error) return { ok: false, errors: branchHoursErrorKeys(error) };
  return { ok: true, data: (data as { data: T }).data };
}

const rec = (v: unknown): Record<string, unknown> | null =>
  v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : null;

export async function saveWeek(
  input: {
    branchId: string;
    days: DayHours[];
  },
  requestKey: string,
): Promise<BranchHoursResult<{ changed_days: number }>> {
  const a = rec(input);
  if (!a || !isUuid(a.branchId) || !Array.isArray(a.days) || a.days.length !== 7) return invalid();
  const days: Array<Record<string, unknown>> = [];
  for (const raw of a.days) {
    const d = rec(raw);
    if (!d || !WEEKDAYS.includes(d.weekday as never) || typeof d.isOpen !== "boolean") {
      return invalid();
    }
    if (d.isOpen && (!isTime(d.opensAt) || !isTime(d.closesAt))) {
      return { ok: false, errors: ["time_invalid"] };
    }
    days.push(
      d.isOpen
        ? { weekday: d.weekday, is_open: true, opens_at: d.opensAt, closes_at: d.closesAt }
        : { weekday: d.weekday, is_open: false },
    );
  }
  return call("save_week", { branch_id: a.branchId, days }, requestKey);
}

export async function addHoliday(
  input: {
    branchId: string;
    on: string;
    name: string;
  },
  requestKey: string,
): Promise<BranchHoursResult<{ holiday_id: string }>> {
  const a = rec(input);
  if (!a || !isUuid(a.branchId)) return invalid();
  if (!isIsoDate(a.on)) return { ok: false, errors: ["date_invalid"] };
  if (typeof a.name !== "string" || !a.name.trim() || a.name.trim().length > 80) {
    return { ok: false, errors: ["holiday_name_invalid"] };
  }
  return call(
    "add_holiday",
    { branch_id: a.branchId, holiday_on: a.on, name: a.name.trim() },
    requestKey,
  );
}

export async function removeHoliday(
  input: {
    branchId: string;
    holidayId: string;
  },
  requestKey: string,
): Promise<BranchHoursResult<{ holiday_id: string }>> {
  const a = rec(input);
  if (!a || !isUuid(a.branchId) || !isUuid(a.holidayId)) return invalid();
  return call("remove_holiday", { branch_id: a.branchId, holiday_id: a.holidayId }, requestKey);
}

/** Adds holidays of the whole company, all or none (standard 8.11, DL-5868). Owner only. */
export async function addCompanyHolidays(
  input: HolidayDraft[],
  requestKey: string,
): Promise<BranchHoursResult<{ added: number; booked: number }>> {
  if (!Array.isArray(input) || !input.length || input.length > 100) return invalid();
  const holidays: Array<Record<string, unknown>> = [];
  for (const raw of input as unknown[]) {
    const h = rec(raw);
    if (!h || typeof h.isYearly !== "boolean") return invalid();
    if (!isIsoDate(h.on)) return { ok: false, errors: ["date_invalid"] };
    if (typeof h.name !== "string" || !h.name.trim() || h.name.trim().length > 80) {
      return { ok: false, errors: ["holiday_name_invalid"] };
    }
    holidays.push({ holiday_on: h.on, name: h.name.trim(), is_yearly: h.isYearly });
  }
  return call("add_company_holidays", { holidays }, requestKey);
}

export async function removeCompanyHoliday(
  input: { holidayId: string },
  requestKey: string,
): Promise<BranchHoursResult<{ holiday_id: string }>> {
  const a = rec(input);
  if (!a || !isUuid(a.holidayId)) return invalid();
  return call("remove_company_holiday", { holiday_id: a.holidayId }, requestKey);
}
