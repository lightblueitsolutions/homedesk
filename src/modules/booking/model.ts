// Booking link and Appointments add-on (Phase 3 section 9; DL-1440 to DL-1469). Pure helpers shared
// by the public page, the server routes and the staff screens. No secrets, no database calls here.

import { dayIn } from "@/core/regional/days";

/** A branch link code: 16 to 64 URL-safe characters (new codes are 43: 32 random bytes). */
export const isBookingCode = (v: unknown): v is string =>
  typeof v === "string" && /^[A-Za-z0-9_-]{16,64}$/.test(v);

/** A session token: exactly 43 URL-safe characters (32 random bytes). */
export const isSessionToken = (v: unknown): v is string =>
  typeof v === "string" && /^[A-Za-z0-9_-]{43}$/.test(v);

export const isUuid = (v: unknown): v is string =>
  typeof v === "string" &&
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v);

export const isIsoDay = (v: unknown): v is string =>
  typeof v === "string" &&
  /^\d{4}-\d{2}-\d{2}$/.test(v) &&
  !Number.isNaN(Date.parse(`${v}T00:00:00Z`)) &&
  new Date(`${v}T00:00:00Z`).toISOString().slice(0, 10) === v;

/**
 * The bucket an internet address is counted in (review B2 of PR 71): an IPv4 address as it is, an
 * IPv6 address by its /64 block, since one connection usually holds a whole /64. Matches the
 * database's app.booking_ip_key.
 */
export function ipBucket(ip: string | null): string {
  if (!ip) return "unknown";
  if (!ip.includes(":")) return ip;
  const s = (ip.split("%")[0] ?? "").toLowerCase();
  const mapped = /^::ffff:(\d{1,3}(?:\.\d{1,3}){3})$/.exec(s);
  if (mapped?.[1]) return mapped[1];
  const [head, tail] = s.split("::");
  const h = head ? head.split(":") : [];
  const t = tail ? tail.split(":") : [];
  const groups =
    tail === undefined ? h : [...h, ...Array(Math.max(8 - h.length - t.length, 0)).fill("0"), ...t];
  const first = groups.slice(0, 4).map((g) => (parseInt(g, 16) || 0).toString(16));
  return `${first.join(":")}::/64`;
}

/** The six digits of a one-time code, typed with or without spaces. */
export function cleanCode(v: unknown): string | null {
  if (typeof v !== "string") return null;
  const d = v.replace(/\s/g, "");
  return /^[0-9]{6}$/.test(d) ? d : null;
}

/** A mobile number as typed: digits, spaces, +, - and brackets, 6 to 20 characters. */
export function cleanMobile(v: unknown): string | null {
  if (typeof v !== "string") return null;
  const s = v.trim();
  if (!/^[0-9+\-() ]{6,20}$/.test(s)) return null;
  const digits = s.replace(/[^0-9]/g, "");
  if (digits.length < 6 || digits.length > 15) return null;
  // A +country number keeps its + so the database stores it as typed (DL-2641).
  return s.startsWith("+") ? `+${digits}` : digits;
}

/** Photos with a request (DL-6420); the database holds the same limits. */
export const MAX_PHOTOS = 3;
export const MAX_PHOTO_BYTES = 4 * 1024 * 1024;

export type PhotoState =
  "ok" | "expired" | "off" | "too_big" | "not_a_photo" | "busy" | "invalid" | "limit" | "failed";

/** States the public page can be in before the code. */
export type PageState = "open" | "off" | "not_found";

/** Answers of the code step. */
export type SendState =
  | "sent"
  | "call_branch"
  | "limit_reached"
  | "wait"
  | "busy"
  | "mobile_invalid"
  | "not_found"
  | "off"
  | "invalid"
  | "failed";

export type VerifyState =
  | "ok"
  | "wrong"
  | "expired"
  | "too_many_tries"
  | "used"
  | "not_found"
  | "off"
  | "busy"
  | "invalid"
  | "failed";

export type SubmitState =
  | "thanks"
  | "expired"
  | "limit_reached"
  | "workspace_invalid"
  | "date_invalid"
  | "slot_required"
  | "slot_invalid"
  | "slot_full"
  | "name_required"
  | "address_required"
  | "address_invalid"
  | "pin_required"
  | "pin_invalid"
  | "area_not_served"
  | "location_invalid"
  | "call_branch"
  | "invalid"
  | "busy"
  | "failed";

export interface PublicWorkspace {
  id: string;
  name: string;
  type: string;
  slots: boolean;
  ahead_days: number;
}

export interface PublicView {
  trade_name: string | null;
  branch_phone: string | null;
  /** The company's phone country code, for the number box (standard 12.4). */
  phone_code?: string | null;
  booking_ahead_days: number;
  workspaces: PublicWorkspace[];
  needs_pin: boolean;
  /** Customers may add photos to a request (DL-6420). */
  photos?: boolean;
  sms_ready: boolean;
  time_zone: string;
}

export interface SavedAddress {
  id: string;
  label: string | null;
  label_text: string | null;
  address_text: string;
  landmark: string | null;
  pin_code: string | null;
}

export interface RecentJob {
  workspace_id: string;
  workspace_name: string;
  needs_text: string;
  address_id: string | null;
  requested_on: string;
}

export interface SessionInfo extends PublicView {
  state: "open" | "expired" | "call_branch";
  mobile_end?: string;
  requests_left?: number;
  name?: string | null;
  addresses?: SavedAddress[];
  recent?: RecentJob[];
}

export interface FreeSlot {
  starts_at: string;
  label: string;
}

/** What the form sends to the submit route. The server checks every field again. */
export interface BookingRequest {
  request_key: string;
  workspace_id: string;
  requested_on: string;
  slot_starts_at?: string | null;
  name?: string | null;
  notes?: string | null;
  address_id?: string | null;
  new_address?: {
    address_text: string;
    landmark?: string | null;
    pin_code?: string | null;
    latitude?: number | null;
    longitude?: number | null;
  } | null;
}

const str = (v: unknown, min: number, max: number): string | null => {
  if (typeof v !== "string") return null;
  const s = v.trim();
  return s.length >= min && s.length <= max ? s : null;
};
const optStr = (v: unknown, max: number): string | null | undefined => {
  if (v === undefined || v === null || v === "") return null;
  if (typeof v !== "string") return undefined;
  const s = v.trim();
  if (!s) return null;
  return s.length <= max ? s : undefined;
};
const num = (v: unknown, lo: number, hi: number): number | null | undefined => {
  if (v === undefined || v === null || v === "") return null;
  return typeof v === "number" && Number.isFinite(v) && v >= lo && v <= hi ? v : undefined;
};

/**
 * Checks the shape of a request from the browser and returns a clean copy, or null. Only known
 * fields pass; lengths and ranges match the database's own checks.
 */
export function cleanRequest(body: unknown): BookingRequest | null {
  if (!body || typeof body !== "object" || Array.isArray(body)) return null;
  const b = body as Record<string, unknown>;
  if (!isUuid(b.request_key) || !isUuid(b.workspace_id) || !isIsoDay(b.requested_on)) return null;
  const slot = b.slot_starts_at;
  if (
    slot !== undefined &&
    slot !== null &&
    (typeof slot !== "string" || Number.isNaN(Date.parse(slot)))
  )
    return null;
  const name = optStr(b.name, 100);
  const notes = optStr(b.notes, 1000);
  if (name === undefined || notes === undefined) return null;
  const out: BookingRequest = {
    request_key: b.request_key,
    workspace_id: b.workspace_id,
    requested_on: b.requested_on,
    slot_starts_at: typeof slot === "string" ? slot : null,
    name,
    notes,
  };
  if (b.address_id !== undefined && b.address_id !== null) {
    if (!isUuid(b.address_id)) return null;
    out.address_id = b.address_id;
    return out;
  }
  const a = b.new_address;
  if (!a || typeof a !== "object" || Array.isArray(a)) return null;
  const n = a as Record<string, unknown>;
  const text = str(n.address_text, 5, 300);
  const landmark = optStr(n.landmark, 120);
  const pin = optStr(n.pin_code, 10);
  const lat = num(n.latitude, -90, 90);
  const lng = num(n.longitude, -180, 180);
  if (
    !text ||
    landmark === undefined ||
    pin === undefined ||
    lat === undefined ||
    lng === undefined
  )
    return null;
  if ((lat === null) !== (lng === null)) return null;
  out.new_address = { address_text: text, landmark, pin_code: pin, latitude: lat, longitude: lng };
  return out;
}

/** The staff door's refusal keys (language keys under booking.errors). */
export type BookingErrorKey =
  | "not_allowed"
  | "branch_invalid"
  | "workspace_invalid"
  | "value_invalid"
  | "job_not_found"
  | "job_closed"
  | "slots_off"
  | "slot_invalid"
  | "slot_full"
  | "not_signed_in"
  | "request_key_used"
  | "failed";

const KNOWN = new Set<BookingErrorKey>([
  "not_allowed",
  "branch_invalid",
  "workspace_invalid",
  "value_invalid",
  "job_not_found",
  "job_closed",
  "slots_off",
  "slot_invalid",
  "slot_full",
  "not_signed_in",
  "request_key_used",
]);

export function bookingErrorKey(
  e: { hint?: string | null; code?: string | null } | null,
): BookingErrorKey {
  if (!e) return "failed";
  const h = (e.hint ?? "").trim() as BookingErrorKey;
  if (KNOWN.has(h)) return h;
  if (e.code === "42501") return "not_allowed";
  if (e.code === "22023") return "value_invalid";
  return "failed";
}

export type BookingResult<T> = { ok: true; data: T } | { ok: false; error: BookingErrorKey };

/** Settings as the staff page reads them (public.booking_settings). */
export interface BranchBookingSettings {
  id: string;
  name: string;
  trade_name: string | null;
  link: {
    is_on: boolean;
    /** When the current code was made; the code itself is never read back (DL-2501). */
    code_made_at: string | null;
    workspace_ids: string[];
    booking_ahead_days: number;
    daily_limit_per_mobile: number;
    photos_on?: boolean;
  } | null;
  workspaces: Array<{
    id: string;
    name: string;
    is_slots_on: boolean | null;
    slot_minutes: number | null;
    jobs_per_slot: number | null;
    booking_ahead_days: number | null;
  }>;
}

export interface BookingSettings {
  booking_link_on: boolean;
  appointments_on: boolean;
  is_owner: boolean;
  branches: BranchBookingSettings[];
}

export interface CalendarSlot {
  starts_at: string;
  label: string;
  capacity: number;
  booked: number;
  /** Booked, but the branch is not open then (any more): a holiday, or shorter hours (DL-5951). */
  is_outside?: boolean;
  jobs: Array<{ id: string; job_number: string }>;
}

export interface CalendarDay {
  day: string;
  slots: CalendarSlot[];
}

export interface JobAppointment {
  slots_on: boolean;
  branch_id: string;
  workspace_id: string;
  is_open: boolean;
  slot: { starts_at: string; label: string; day: string } | null;
}

/** Adds days to an ISO day (YYYY-MM-DD), in UTC so no time zone shifts it. */
export function addDays(day: string, n: number): string {
  const d = new Date(`${day}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}

/** Today in a time zone, as YYYY-MM-DD. */
export const todayIn = (timeZone: string, now: Date = new Date()): string => dayIn(timeZone, now);
