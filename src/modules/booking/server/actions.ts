"use server";

import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { userClient } from "@/core/auth/supabase";
import {
  bookingErrorKey,
  isIsoDay,
  isUuid,
  type BookingResult,
  type CalendarDay,
  type FreeSlot,
} from "../model";
import { keyedDoor } from "@/core/idempotency/server";

// Server actions for the booking link and appointment screens. Same design as the other modules:
// each checks who is signed in and the shape of what the screen sent, then the change goes through
// ONE server-only database call (booking_action) that acts as the person's live session and records
// the visitor address verified from the hosting platform's own headers. The database checks every
// permission again (the Owner for company switches, "Manage settings" for a branch's link and
// slots, job rights for a job's slot); its refusals come back as language keys.

async function call<T>(
  action: string,
  args: Record<string, unknown>,
  requestKey?: unknown,
): Promise<BookingResult<T>> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, error: "not_signed_in" };
  const sessionId = await currentSessionId();
  if (!sessionId) return { ok: false, error: "not_signed_in" };
  const { data, error } = await keyedDoor(
    "booking_action",
    sessionId,
    visitorIp(await headers()),
    action,
    args,
    requestKey ?? (args as { request_key?: unknown }).request_key,
  );
  if (error) return { ok: false, error: bookingErrorKey(error) };
  return { ok: true, data: (data as { data: T }).data };
}

const invalid = <T>(): BookingResult<T> => ({ ok: false, error: "value_invalid" });
const int = (v: unknown, lo: number, hi: number) =>
  typeof v === "number" && Number.isInteger(v) && v >= lo && v <= hi;

export async function saveCompanySwitches(
  input: {
    bookingLinkOn: boolean;
    appointmentsOn: boolean;
  },
  requestKey: string,
): Promise<BookingResult<unknown>> {
  if (typeof input?.bookingLinkOn !== "boolean" || typeof input?.appointmentsOn !== "boolean")
    return invalid();
  return call(
    "save_company",
    {
      booking_link_on: input.bookingLinkOn,
      appointments_on: input.appointmentsOn,
    },
    requestKey,
  );
}

export async function saveBranchLink(
  input: {
    branchId: string;
    isOn: boolean;
    workspaceIds: string[];
    aheadDays: number;
    dailyLimit: number;
    photosOn: boolean;
  },
  requestKey: string,
): Promise<BookingResult<{ link_code: string | null; code_made_at: string | null }>> {
  if (
    !isUuid(input?.branchId) ||
    typeof input.isOn !== "boolean" ||
    typeof input.photosOn !== "boolean" ||
    !Array.isArray(input.workspaceIds) ||
    !input.workspaceIds.every(isUuid) ||
    !int(input.aheadDays, 0, 90) ||
    !int(input.dailyLimit, 1, 20)
  )
    return invalid();
  return call(
    "save_link",
    {
      branch_id: input.branchId,
      is_on: input.isOn,
      workspace_ids: input.workspaceIds,
      booking_ahead_days: input.aheadDays,
      daily_limit_per_mobile: input.dailyLimit,
      photos_on: input.photosOn,
    },
    requestKey,
  );
}

export async function newLinkCode(
  branchId: string,
  requestKey: string,
): Promise<BookingResult<{ link_code: string; code_made_at: string | null }>> {
  if (!isUuid(branchId)) return invalid();
  return call("new_code", { branch_id: branchId }, requestKey);
}

export async function saveSlotSettings(
  input: {
    branchId: string;
    workspaceId: string;
    isOn: boolean;
    slotMinutes: number;
    jobsPerSlot: number;
    aheadDays: number;
  },
  requestKey: string,
): Promise<BookingResult<unknown>> {
  if (
    !isUuid(input?.branchId) ||
    !isUuid(input.workspaceId) ||
    typeof input.isOn !== "boolean" ||
    !int(input.slotMinutes, 10, 480) ||
    !int(input.jobsPerSlot, 1, 100) ||
    !int(input.aheadDays, 0, 90)
  )
    return invalid();
  return call(
    "save_appointments",
    {
      branch_id: input.branchId,
      workspace_id: input.workspaceId,
      is_slots_on: input.isOn,
      slot_minutes: input.slotMinutes,
      jobs_per_slot: input.jobsPerSlot,
      booking_ahead_days: input.aheadDays,
    },
    requestKey,
  );
}

export async function bookJobSlot(
  jobId: string,
  startsAt: string,
  requestKey: string,
): Promise<BookingResult<{ label: string; starts_at: string }>> {
  if (!isUuid(jobId) || typeof startsAt !== "string" || Number.isNaN(Date.parse(startsAt)))
    return invalid();
  return call("book_slot", { job_id: jobId, slot_starts_at: startsAt }, requestKey);
}

export async function freeJobSlot(
  jobId: string,
  requestKey: string,
): Promise<BookingResult<{ freed: boolean }>> {
  if (!isUuid(jobId)) return invalid();
  return call("free_slot", { job_id: jobId }, requestKey);
}

/** Free slots of a day for a branch and workspace the person sees (reads as the person). Null: not known. */
export async function loadFreeSlots(
  branchId: string,
  workspaceId: string,
  day: string,
): Promise<Array<FreeSlot & { free: number }> | null> {
  if (!isUuid(branchId) || !isUuid(workspaceId) || !isIsoDay(day)) return null;
  const me = await getAccess();
  if (!me || me.kind !== "staff") return null;
  const { data, error } = await (
    await userClient()
  ).rpc("appointment_free_slots", {
    p_branch_id: branchId,
    p_workspace_id: workspaceId,
    p_day: day,
  });
  return error || !Array.isArray(data) ? null : (data as Array<FreeSlot & { free: number }>);
}

/** The calendar of a branch and workspace (reads as the person; row level security applies). */
export async function loadCalendar(
  branchId: string,
  workspaceId: string,
  from: string,
  days: number,
): Promise<CalendarDay[]> {
  if (!isUuid(branchId) || !isUuid(workspaceId) || !isIsoDay(from) || !int(days, 1, 14)) return [];
  const me = await getAccess();
  if (!me || me.kind !== "staff") return [];
  const { data, error } = await (
    await userClient()
  ).rpc("appointments_calendar", {
    p_branch_id: branchId,
    p_workspace_id: workspaceId,
    p_from: from,
    p_days: days,
  });
  return error || !Array.isArray(data) ? [] : (data as CalendarDay[]);
}
