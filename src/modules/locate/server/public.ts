import "server-only";
import { linkAnswer } from "@/core/auth/link-read";
import { serverKeyClient } from "@/core/auth/supabase";
import { expandShortMapLink, isMapLink } from "@/modules/customers/lib/mapLink";
import { cleanPoint, isLocateCode, type CaptureState, type PageState } from "../model";

/**
 * The customer's location page (DL-1201). Nobody is signed in: the random code is the only key. The
 * server asks one server-only database function, which checks the code's fingerprint, expiry, uses,
 * the company switch and the visitor's wrong-code count, and answers a state and the branch's trade
 * name only. The page never queries a table itself.
 */
export async function loadLocatePage(
  code: string,
  ip: string | null,
): Promise<{ state: PageState; branch: string | null }> {
  if (!isLocateCode(code)) return { state: "not_found", branch: null };
  const answer = await serverKeyClient().rpc("locate_page", { p_code: code, p_ip: ip });
  const d = linkAnswer<{ state: PageState; branch?: string | null }>("locate_page", answer);
  return { state: d.state, branch: d.branch ?? null };
}

/**
 * Saves the point the customer's phone gave, or the Google Maps link they pasted when location was
 * not allowed (a short link is expanded here first, only between Google Maps addresses).
 */
export async function captureLocation(
  code: string,
  ip: string | null,
  body: Record<string, unknown>,
): Promise<CaptureState> {
  if (!isLocateCode(code)) return "not_found";
  let point: Record<string, unknown>;
  if (typeof body.link === "string") {
    const typed = body.link.trim();
    if (!typed || typed.length > 2000 || !isMapLink(typed)) return "invalid";
    const full = await expandShortMapLink(typed);
    if (!full) return "no_point";
    point = { link: full };
  } else {
    const p = cleanPoint(body.latitude, body.longitude);
    if (!p) return "invalid";
    const acc =
      typeof body.accuracy === "number" && Number.isFinite(body.accuracy) && body.accuracy >= 0
        ? Math.min(Math.round(body.accuracy), 100000)
        : null;
    point = {
      latitude: p.latitude,
      longitude: p.longitude,
      ...(acc === null ? {} : { accuracy: acc }),
    };
  }
  const { data, error } = await serverKeyClient().rpc("locate_capture", {
    p_code: code,
    p_ip: ip,
    p_point: point,
  });
  if (error || !data) return "failed";
  return (data as { state: CaptureState }).state;
}
