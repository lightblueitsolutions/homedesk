// Android driver app: shared rules for the phone's uploads (DL-4200..4219). Pure, so the server
// route and the tests use the same code. The database checks every rule again.

/** The word the app adds to its browser identity, so the web app knows it runs inside the app. */
export const DRIVER_APP_MARK = "HomeDeskDriverApp";

/** Most points in one upload (the database refuses more). */
export const MAX_POINTS = 120;

/** Largest upload body the server reads, in bytes (120 points fit in about 20 KB). */
export const MAX_BODY_BYTES = 64 * 1024;

export type UploadPoint = {
  id: string;
  latitude: number;
  longitude: number;
  accuracy_m: number | null;
  recorded_at: string;
};

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const PASS = /^[A-Za-z0-9_-]{20,360}\.[A-Za-z0-9_-]{43}$/;

/** True when the browser identity says this is the Android driver app. */
export function isDriverAppAgent(userAgent: string | null | undefined): boolean {
  return Boolean(userAgent && userAgent.includes(DRIVER_APP_MARK));
}

/** The pass from an "Authorization: Bearer <pass>" header, or null. */
export function passFromHeader(header: string | null): string | null {
  if (!header) return null;
  const m = /^Bearer ([A-Za-z0-9_.-]{1,400})$/.exec(header.trim());
  const pass = m?.[1];
  return pass && PASS.test(pass) ? pass : null;
}

/**
 * The points of an upload body ({"points": [...]}), cleaned, or null when the shape is wrong.
 * Single bad points are not refused here: the database skips and counts them.
 */
export function uploadPoints(body: unknown): UploadPoint[] | null {
  if (!body || typeof body !== "object" || Array.isArray(body)) return null;
  const list = (body as { points?: unknown }).points;
  if (!Array.isArray(list) || list.length > MAX_POINTS) return null;
  const out: UploadPoint[] = [];
  for (const raw of list) {
    if (!raw || typeof raw !== "object") return null;
    const p = raw as Record<string, unknown>;
    const lat = Number(p.latitude);
    const lng = Number(p.longitude);
    const acc = p.accuracy_m === undefined || p.accuracy_m === null ? null : Number(p.accuracy_m);
    if (typeof p.id !== "string" || !UUID.test(p.id)) return null;
    if (!Number.isFinite(lat) || !Number.isFinite(lng)) return null;
    if (acc !== null && !Number.isFinite(acc)) return null;
    if (typeof p.recorded_at !== "string" || Number.isNaN(Date.parse(p.recorded_at))) return null;
    out.push({
      id: p.id.toLowerCase(),
      latitude: Math.round(lat * 1e6) / 1e6,
      longitude: Math.round(lng * 1e6) / 1e6,
      accuracy_m: acc === null ? null : Math.max(0, Math.min(Math.round(acc), 100000)),
      recorded_at: new Date(p.recorded_at).toISOString(),
    });
  }
  return out;
}

/** Pages the app may open. Everything else sends the driver back to their jobs. */
const APP_PATHS = [
  /^\/field(\/|$)/,
  // The job sheet: the field job page sends drivers there to record a payment or a tip.
  /^\/jobs\/[0-9a-f-]{36}$/,
  /^\/me$/,
  /^\/sign-in(\/|$)/,
  /^\/link\//,
  /^\/privacy$/,
  /^\/offline$/,
  /^\/api\//,
];

/** True when a page may be shown inside the driver app (the app shows only the driver screens). */
export function isDriverAppPath(path: string): boolean {
  return APP_PATHS.some((r) => r.test(path));
}

/** Location permission as the phone reports it. */
export type PermissionState = "always" | "while_using" | "denied" | "unknown";

/** Which step of the permission screen to show. */
export function permissionStep(
  state: PermissionState,
): "explain" | "background" | "done" | "settings" {
  if (state === "always") return "done";
  if (state === "while_using") return "background";
  if (state === "denied") return "settings";
  return "explain";
}
