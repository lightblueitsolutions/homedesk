/**
 * Customer location by link (DL-1200 to DL-1214). Shared by the staff screens, the customer's page
 * and the server routes. No server-only code here.
 */

export interface Point {
  latitude: number;
  longitude: number;
}

/** The customer's page states, as the database returns them. */
export type PageState = "ready" | "used" | "expired" | "off" | "not_found";
/** What a save from the customer's page can answer. */
export type CaptureState =
  "saved" | "used" | "expired" | "off" | "not_found" | "invalid" | "no_point" | "busy" | "failed";

export const LOCATE_ACTIONS = [
  "new_link",
  "attach",
  "set_point",
  "revoke",
  "save_settings",
] as const;
export type LocateAction = (typeof LOCATE_ACTIONS)[number];

/** Refusal keys the staff screens can show (language file locate.errors.*). */
export const LOCATE_ERRORS = [
  "locate_off",
  "locate_no_address",
  "locate_attached",
  "locate_expired",
  "locate_too_many",
  "locate_link_no_point",
  "location_link_invalid",
  "not_allowed",
  "company_read_only",
  "not_found",
  "not_signed_in",
  "value_invalid",
  "email_invalid",
  "email_not_configured",
  "email_failed",
  "request_key_used",
  "offline",
  "failed",
] as const;
export type LocateErrorKey = (typeof LOCATE_ERRORS)[number];

export function locateErrorKey(hint: string | null | undefined): LocateErrorKey {
  return (LOCATE_ERRORS as readonly string[]).includes(hint ?? "")
    ? (hint as LocateErrorKey)
    : "failed";
}

/** A link code: 43 URL-safe characters made by the database (40 to 64 accepted). */
export function isLocateCode(v: unknown): v is string {
  return typeof v === "string" && /^[A-Za-z0-9_-]{40,64}$/.test(v);
}

/** The customer's page for a code. */
export function locateUrl(origin: string, code: string): string {
  return `${origin.replace(/\/+$/, "")}/l/${code}`;
}

/** A number in range with at most 6 decimals, else null. 0,0 is never a real customer. */
export function cleanPoint(lat: unknown, lng: unknown): Point | null {
  if (typeof lat !== "number" || typeof lng !== "number") return null;
  if (!Number.isFinite(lat) || !Number.isFinite(lng)) return null;
  if (Math.abs(lat) > 90 || Math.abs(lng) > 180 || (lat === 0 && lng === 0)) return null;
  return { latitude: Math.round(lat * 1e6) / 1e6, longitude: Math.round(lng * 1e6) / 1e6 };
}

/** A point as plain text, for staff to read out or type: "9.981234, 76.282345". */
export function coordsText(p: Point): string {
  return `${p.latitude.toFixed(6)}, ${p.longitude.toFixed(6)}`;
}

/** Opens the point in the phone's maps (Google Maps on the web, the app where installed). */
export function pointMapsUrl(p: Point): string {
  return `https://www.google.com/maps/search/?api=1&query=${p.latitude.toFixed(6)},${p.longitude.toFixed(6)}`;
}

/** WhatsApp with the message ready for the given number (country code and digits). */
export function whatsappTo(number: string | null, text: string): string | null {
  const digits = (number ?? "").replace(/\D/g, "");
  if (digits.length < 8 || digits.length > 15) return null;
  return `https://wa.me/${digits}?text=${encodeURIComponent(text)}`;
}

/**
 * The full WhatsApp number from what staff typed: a number typed with + or 00 keeps its own country
 * code; a local number gets the company's.
 */
export function fullNumber(countryCode: string, typed: string): string | null {
  const raw = typed.trim();
  const digits = raw.replace(/\D/g, "");
  if (!digits) return null;
  if (raw.startsWith("+")) return digits;
  if (digits.startsWith("00")) return digits.slice(2);
  const cc = countryCode.replace(/\D/g, "");
  const local = digits.replace(/^0+/, "");
  if (local.length < 6) return null;
  return `${cc}${local}`;
}

/** A plain email address check (the server checks again). */
export function isEmail(v: string): boolean {
  return v.length <= 254 && /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(v);
}

/** The point an order's address has, when it has one. */
export function addressPoint(lat: unknown, lng: unknown): Point | null {
  const a = typeof lat === "string" ? Number(lat) : lat;
  const b = typeof lng === "string" ? Number(lng) : lng;
  return cleanPoint(a, b);
}

/**
 * Where the delivery slip sends the driver (DL-5407): the address's exact point, which carries any
 * later correction, else the link given at first entry. The centre of a pin code area is no point.
 */
export function slipMapLink(
  location: Pick<JobLocation, "point" | "source"> | null,
  entryLink: string | null,
): string | null {
  if (location?.point && location.source !== "pincode_centre") return pointMapsUrl(location.point);
  return entryLink;
}

/** A link made by the staff screen: what the server hands back once. */
export interface NewLink {
  requestId: string;
  url: string;
  expiresAt: string;
  tradeName: string;
  countryCode: string;
  mobile: string | null;
}

/** One line of an address's location history. */
export interface LocationChange {
  id: string;
  source: "customer_link" | "map_link" | "pin" | "pincode_centre";
  point: Point | null;
  at: string;
  by: string | null;
}

/** What an order's location panel shows. */
export interface JobLocation {
  jobId: string;
  hasAddress: boolean;
  point: Point | null;
  source: string | null;
  canChange: boolean;
  isFeatureOn: boolean;
  countryCode: string;
  mobile: string | null;
  /** "Location link" was chosen at first entry but no link reached this order. */
  linkMissing: boolean;
  openLink: { requestId: string; expiresAt: string; useCount: number; maxUses: number } | null;
  history: LocationChange[];
}

/** Company settings. */
export interface LocateSettings {
  on: boolean;
  hours: number;
  uses: number;
}

export type LocateResult<T> = { ok: true; data: T } | { ok: false; error: LocateErrorKey };
