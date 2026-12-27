// Field module (Phase 1 section 8): shapes the screens use and small pure helpers (route links,
// map links, WhatsApp and call links, how often a phone sends its location). No server code here.
import { addressWords } from "@/core/address/maps";
import { telHref } from "@/core/phone";

export interface FieldCard {
  id: string;
  job_number: string;
  workspace: string;
  workspace_type: "service" | "product_delivery";
  stage_name: string;
  stage_tag: string;
  stage_colour: string;
  requested_on: string;
  requested_window: string | null;
  needs_text: string;
  customer_name: string;
  address_text: string | null;
  landmark: string | null;
  pin_code?: string | null;
  latitude: number | null;
  longitude: number | null;
  /** "pincode_centre" is the middle of the area, not an exact place. */
  location_source?: string | null;
  trip_id: string | null;
  is_dispatched: boolean;
  entered_at: string;
  stage_changed_at: string;
}

export interface FieldHomeData {
  server_time: string;
  upcoming: FieldCard[];
  completed_today: Array<{
    id: string;
    job_number: string;
    workspace: string;
    customer_name: string;
    completed_at: string;
  }>;
}

export interface FieldAddress {
  address_text: string;
  landmark: string | null;
  pin_code: string | null;
  map_link: string | null;
  latitude: number | null;
  longitude: number | null;
  /** "pincode_centre" is the middle of the area, not an exact place. */
  location_source?: string | null;
}

export interface FieldJobData {
  id: string;
  job_number: string;
  workspace: {
    name: string;
    type: "service" | "product_delivery";
    proof_of_delivery: "none" | "photo" | "note" | "photo_or_note" | string;
  };
  branch: { trade_name: string; phone: string };
  stage: { name: string; tag: string; colour: string } | null;
  is_open: boolean;
  completed_at: string | null;
  cancelled_at: string | null;
  cancel_requested: boolean;
  requested_on: string;
  requested_window: string | null;
  needs_text: string;
  proof_note: string | null;
  entered_at: string;
  stage_changed_at: string;
  started_at: string | null;
  customer: { name: string; mobile: string | null } | null;
  contact_sharing: boolean;
  /** The Google Maps link given at first entry; set even when the job has no address. */
  location_link?: string | null;
  address: FieldAddress | null;
  is_at_customer_home: boolean;
  external_driver: boolean;
  files: Array<{
    id: string;
    purpose: "job_photo" | "proof_of_delivery";
    storage_path: string;
    mime_type: string;
    /** A photo whose sending broke off: ten minutes later its picture had not arrived. */
    is_lost?: boolean;
    /** False while the picture itself is not there: such a photo is no proof yet (DL-6217). */
    has_arrived?: boolean;
  }>;
  team: Array<{ name: string; role: "assigned" | "accompanying"; is_lead_worker: boolean }>;
  can: {
    start: boolean;
    complete: boolean;
    add_proof: boolean;
    send_link: boolean;
    record_location: boolean;
  };
  completion_blockers: string[];
  trip_count: number;
}

export interface DispatchOptions {
  job: {
    id: string;
    job_number: string;
    trip_id: string | null;
    stage_tag: string | null;
    is_open: boolean;
    transport_option_id: string | null;
    vehicle_id: string | null;
    driver_staff_id: string | null;
    external_driver_id: string | null;
    dispatched_at: string | null;
  };
  workspace: {
    name: string;
    type: string;
    is_team_allowed: boolean;
    is_lead_worker_used: boolean;
    has_dispatched_stage: boolean;
  };
  team: Array<{ staff_id: string; role: "assigned" | "accompanying"; is_lead_worker: boolean }>;
  staff: Array<{ id: string; name: string; is_driver: boolean }>;
  drivers: Array<{ id: string; name: string }>;
  transport: Array<{ id: string; name: string; needs_driver: boolean; is_external: boolean }>;
  vehicles: Array<{ id: string; name: string; vehicle_number: string; out_on_job: string | null }>;
  external_drivers: Array<{ id: string; name: string; vehicle_number: string }>;
  distance_km: number | null;
  link: { allowed: boolean; live: boolean };
  location: { latitude: number; longitude: number; recorded_at: string } | null;
  destination: Destination | null;
}

/** Where an order goes. `is_area`: only the pin code is known, this is the middle of its area. */
export interface Destination {
  latitude: number;
  longitude: number;
  is_area?: boolean;
}

export interface TrackingData {
  state: "not_found" | "completed" | "cancelled" | "unavailable" | "live" | "waiting";
  branch?: string;
  job_number?: string;
  address?: string | null;
  destination?: Destination | null;
  point?: {
    latitude: number;
    longitude: number;
    recorded_at: string;
    /** True when the latest point is more than 10 minutes old: shown as "last seen". */
    is_stale?: boolean;
  } | null;
  others?: number;
  /** The branch's own time zone and clock, else the company's (DL-5415). */
  time_zone?: string;
  time_format?: string;
  driver?: {
    name: string;
    phone: string | null;
    vehicle_number: string | null;
    /** Technician card (Phase 3 section 12): the person's role and whether a picture exists. */
    role?: string | null;
    has_photo?: boolean;
  } | null;
}

export type FieldResult<T = undefined> = { ok: true; data: T } | { ok: false; error: string };

/** Rule keys the database gives (HINT) that the field screens explain in words. */
export const FIELD_ERROR_KEYS = [
  "assigned_only",
  "cancel_pending",
  "company_read_only",
  "dispatch_incomplete",
  "driver_exists",
  "driver_name_invalid",
  "driver_cash_limit",
  "driver_required",
  "external_driver",
  "external_driver_required",
  "fields_missing",
  "job_ended",
  "lead_invalid",
  "link_not_ready",
  "location_invalid",
  "mobile_pending",
  "no_start_stage",
  "not_allowed",
  "not_found",
  "not_signed_in",
  "note_too_long",
  "pending_lead",
  "proof_needed",
  "reason_too_long",
  "stage_invalid",
  "staff_invalid",
  "staff_required",
  "team_not_allowed",
  "transport_required",
  "trip_other_order",
  "upload_needed",
  "checklist_needed",
  "value_invalid",
  "phone_invalid",
  "vehicle_number_invalid",
  // Workspace payment stage and desk-only payment (DL-1901, DL-1903).
  "payment_due",
  "field_payment_off",
  // Hold dispatch until the advance is paid (DL-5340).
  "advance_unpaid",
  "bill_missing",
  "vehicle_clash",
  "verified_waits",
  "verification_not_approved",
  "verification_required",
  "request_key_used",
] as const;
export type FieldErrorKey =
  (typeof FIELD_ERROR_KEYS)[number] | "failed" | "offline" | "photo_waiting";

/** A hint such as "proof_needed,mobile_pending" becomes the first key the screens know. */
export function fieldErrorKey(hint: unknown): FieldErrorKey {
  if (typeof hint !== "string") return "failed";
  for (const part of hint.split(",")) {
    const k = part.trim();
    if ((FIELD_ERROR_KEYS as readonly string[]).includes(k)) return k as FieldErrorKey;
  }
  return "failed";
}

/** The driver a refused "add a driver" is about, when the database names one (DL-5926). */
export function driverOf(
  e: { details?: string | null } | null | undefined,
): DispatchOptions["external_drivers"][number] | null {
  if (!e?.details?.startsWith('{"driver"')) return null;
  try {
    const d = (JSON.parse(e.details) as { driver?: Record<string, unknown> }).driver;
    return isUuid(d?.id) && typeof d?.name === "string" && typeof d?.vehicle_number === "string"
      ? { id: d.id, name: d.name, vehicle_number: d.vehicle_number }
      : null;
  } catch {
    return null;
  }
}

export function isUuid(v: unknown): v is string {
  return (
    typeof v === "string" &&
    /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v)
  );
}

export function isTrackingCode(v: unknown): v is string {
  return typeof v === "string" && /^[A-Za-z0-9_-]{22,64}$/.test(v);
}

const hasCoords = (lat: unknown, lng: unknown) =>
  typeof lat === "number" &&
  typeof lng === "number" &&
  Number.isFinite(lat) &&
  Number.isFinite(lng);
const num = (v: unknown): number | null =>
  v === null || v === undefined || v === "" ? null : Number.isFinite(Number(v)) ? Number(v) : null;

// Google's own limits for map links (developers.google.com/maps/documentation/urls/get-started, read
// on 26 Dec 2026): 2,048 characters, and on a phone's browser three places on the way and the last one.
const MAPS_URL_MAX = 2048;
const MAPS_STOPS_MAX = 4;

interface Stop {
  latitude: unknown;
  longitude: unknown;
  address_text: string | null;
  pin_code?: string | null;
  location_source?: string | null;
}

/** The exact place of a stop. The middle of a pin code area is none: it would lead to a wrong door. */
function exactPoint(s: Stop): string | null {
  const lat = num(s.latitude);
  const lng = num(s.longitude);
  if (s.location_source === "pincode_centre" || lat === null || lng === null) return null;
  return hasCoords(lat, lng) ? `${lat},${lng}` : null;
}

/** Where a stop is, for map links: its exact place when known, else its address words. */
function stopText(s: Stop): string | null {
  const exact = exactPoint(s);
  if (exact) return exact;
  return addressWords([s.address_text, s.address_text ? s.pin_code : null]) || null;
}

/** "Open in maps" for one address: Google Maps opens the phone's maps app. */
export function mapsUrl(a: FieldAddress | null): string | null {
  if (!a) return null;
  const q = exactPoint(a) ?? (a.map_link ? null : stopText(a));
  if (q) return `https://www.google.com/maps/search/?api=1&query=${encodeURIComponent(q)}`;
  return a.map_link;
}

/**
 * "Open in maps" for one job: the exact pin of a saved address first, then the Google Maps link
 * given at first entry, then the address text. A job with a link but no address still gets it.
 */
export function jobMapsUrl(a: FieldAddress | null, link: string | null | undefined): string | null {
  if (a && exactPoint(a)) return mapsUrl(a);
  return link || mapsUrl(a);
}

export interface RoutePart {
  /** The first and the last stop of this part, counted from 1. */
  from: number;
  to: number;
  url: string;
}

/**
 * The route on the phone (Ibrahim): directions from where the phone is now through every open job
 * in the order shown, in Google Maps. A phone takes only a few stops in one link and drops the rest
 * without a word, so a longer route comes in parts (DL-6219). A job without an address is no stop:
 * it has no number in `stopNumber`, and the page says so.
 */
export function routeOf(cards: FieldCard[]): {
  parts: RoutePart[];
  stopNumber: Record<string, number>;
} {
  const parts: RoutePart[] = [];
  const stopNumber: Record<string, number> = {};
  let stops: string[] = [];
  let count = 0;
  for (const c of cards) {
    const text = stopText(c);
    if (!text) continue;
    count += 1;
    stopNumber[c.id] = count;
    const stop = fitted(text);
    const longer = [...stops, stop];
    const url = directionsUrl(longer);
    if (stops.length > 0 && (longer.length > MAPS_STOPS_MAX || url.length > MAPS_URL_MAX)) {
      stops = [stop];
      parts.push({ from: count, to: count, url: directionsUrl(stops) });
    } else {
      stops = longer;
      parts[Math.max(parts.length - 1, 0)] = { from: count - stops.length + 1, to: count, url };
    }
  }
  return { parts, stopNumber };
}

/** An address too long for one link loses words from its start: its end names the place. */
function fitted(stop: string): string {
  const words = stop.split(" ");
  while (words.length > 1 && directionsUrl([words.join(" ")]).length > MAPS_URL_MAX) words.shift();
  return words.join(" ");
}

function directionsUrl(stops: string[]): string {
  const destination = stops[stops.length - 1]!;
  const waypoints = stops.slice(0, -1);
  const params = new URLSearchParams({ api: "1", destination, travelmode: "driving" });
  if (waypoints.length) params.set("waypoints", waypoints.join("|"));
  return `https://www.google.com/maps/dir/?${params.toString()}`;
}

/** wa.me link (Phase 1 uses wa.me links, not the WhatsApp API). Number with country code, digits only. */
export function whatsappUrl(number: string | null, text: string | null): string | null {
  const digits = (number ?? "").replace(/\D/g, "");
  if (digits.length < 8) return null;
  return `https://wa.me/${digits}${text ? `?text=${encodeURIComponent(text)}` : ""}`;
}

/** A tap-to-call link for a stored +country number (an older national value takes the code). */
export function telUrl(countryCode: string, mobile: string | null): string | null {
  if (!mobile || !mobile.replace(/\D/g, "")) return null;
  return telHref(mobile, countryCode);
}

/** The customer's tracking link. */
export function trackingUrl(origin: string, code: string): string {
  return `${origin.replace(/\/$/, "")}/t/${code}`;
}

/** The "Dispatched with tracking link" message with the link filled in, or a plain fallback. */
export function trackingMessage(template: string | null, link: string, fallback: string): string {
  if (!template) return fallback.replace("{tracking link}", link);
  return template.includes("{tracking link}")
    ? template.replace("{tracking link}", link)
    : `${template} ${link}`;
}

/** Straight-line distance in metres between two points. */
export function distanceM(
  a: { latitude: number; longitude: number },
  b: { latitude: number; longitude: number },
): number {
  const r = (d: number) => (d * Math.PI) / 180;
  const dLat = r(b.latitude - a.latitude);
  const dLng = r(b.longitude - a.longitude);
  const h =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(r(a.latitude)) * Math.cos(r(b.latitude)) * Math.sin(dLng / 2) ** 2;
  return 2 * 6371008.8 * Math.asin(Math.sqrt(h));
}

/** Assumption 01-12: every 20 seconds while moving, every 60 seconds when still. */
export const SEND_MOVING_MS = 20_000;
export const SEND_STILL_MS = 60_000;
/** Moved less than this since the last sent point counts as still. */
export const STILL_WITHIN_M = 25;

export function shouldSendPoint(
  last: { latitude: number; longitude: number; at: number } | null,
  next: { latitude: number; longitude: number; at: number },
): boolean {
  if (!last) return true;
  const elapsed = next.at - last.at;
  const moved = distanceM(last, next) >= STILL_WITHIN_M;
  return elapsed >= (moved ? SEND_MOVING_MS : SEND_STILL_MS);
}

/** "22 Nov 2026" in the tenant's time zone. */
export function formatDay(isoDate: string, timeZone: string): string {
  const d = /^\d{4}-\d{2}-\d{2}$/.test(isoDate)
    ? new Date(`${isoDate}T12:00:00Z`)
    : new Date(isoDate);
  return new Intl.DateTimeFormat("en-GB", {
    day: "numeric",
    month: "short",
    year: "numeric",
    timeZone,
  }).format(d);
}

/** The one main action of the field job view (Playbook 12.4: one main action per screen). */
export type MainAction = "start" | "complete" | null;
export function mainAction(job: FieldJobData): MainAction {
  if (!job.is_open) return null;
  if (job.can.start) return "start";
  if (job.can.complete) return "complete";
  return null;
}
