// Facts about the incoming request that the server can trust.

type HeaderBag = { get(name: string): string | null };

/**
 * The visitor's internet address, from headers the visitor cannot set.
 * - On Vercel (VERCEL=1): x-vercel-forwarded-for, then x-real-ip, then x-forwarded-for. Vercel
 *   sets all three itself and overwrites what the visitor sent (vercel.com/docs/headers/request-headers).
 * - Elsewhere (local and CI, behind no proxy or one proxy): the last x-forwarded-for entry, the one
 *   the nearest proxy added; the first entries can be typed by the visitor.
 * cf-connecting-ip is never read: HomeDesk is not behind Cloudflare, so anyone could send it
 * (review of PR 5, B3).
 */
export function visitorIp(
  headers: HeaderBag,
  onVercel: boolean = process.env.VERCEL === "1",
): string | null {
  if (onVercel) {
    for (const name of ["x-vercel-forwarded-for", "x-real-ip", "x-forwarded-for"]) {
      const first = headers.get(name)?.split(",")[0]?.trim();
      if (first && isIp(first)) return first;
    }
    return null;
  }
  const xff = headers.get("x-forwarded-for");
  if (xff) {
    const parts = xff
      .split(",")
      .map((p) => p.trim())
      .filter(Boolean);
    const last = parts[parts.length - 1];
    if (last && isIp(last)) return last;
  }
  const real = headers.get("x-real-ip")?.trim();
  if (real && isIp(real)) return real;
  return null;
}

function isIp(v: string): boolean {
  return /^(\d{1,3}\.){3}\d{1,3}$/.test(v) || (/^[0-9a-fA-F:]+$/.test(v) && v.includes(":"));
}

/**
 * The approximate place of the visitor for the signed-in devices list (standard 5.5): city, region
 * and country from the geolocation headers Vercel itself adds (vercel.com/docs/headers/request-headers);
 * no paid lookup. Only on Vercel, where the visitor cannot set them; elsewhere nothing.
 */
export function visitorPlace(
  headers: HeaderBag,
  onVercel: boolean = process.env.VERCEL === "1",
): string | null {
  if (!onVercel) return null;
  const part = (name: string, max: number): string | null => {
    const raw = headers.get(name);
    if (!raw) return null;
    let v = raw;
    try {
      v = decodeURIComponent(raw);
    } catch {
      v = raw;
    }
    v = v.replace(/[^\p{L}\p{N} .,'()-]/gu, "").trim();
    return v ? v.slice(0, max) : null;
  };
  const place = [
    part("x-vercel-ip-city", 60),
    part("x-vercel-ip-country-region", 10),
    part("x-vercel-ip-country", 2),
  ].filter(Boolean);
  return place.length ? place.join(", ") : null;
}

/** A short, harmless device label for "where you are signed in" (no full user agent stored). */
export function deviceLabel(headers: HeaderBag): string {
  const ua = headers.get("user-agent") ?? "";
  const browser = /Edg\//.test(ua)
    ? "Edge"
    : /Chrome\//.test(ua)
      ? "Chrome"
      : /Safari\//.test(ua)
        ? "Safari"
        : /Firefox\//.test(ua)
          ? "Firefox"
          : "Browser";
  const os = /Android/.test(ua)
    ? "Android"
    : /iPhone|iPad/.test(ua)
      ? "iOS"
      : /Windows/.test(ua)
        ? "Windows"
        : /Mac OS X/.test(ua)
          ? "Mac"
          : /Linux/.test(ua)
            ? "Linux"
            : "Other";
  return `${browser} on ${os}`;
}

/**
 * Same-site check for every state-changing route: the request must come from a page of this
 * HomeDesk site, not from another website.
 */
export function isSameOrigin(request: Request): boolean {
  const origin = request.headers.get("origin");
  if (!origin) return false;
  try {
    const host = request.headers.get("x-forwarded-host") ?? request.headers.get("host");
    return new URL(origin).host === host;
  } catch {
    return false;
  }
}

/**
 * The web address of this HomeDesk site for links sent to people: the configured address
 * (NEXT_PUBLIC_SITE_URL) when set, otherwise the address of this request (review of PR 5, N5).
 */
export function siteOrigin(request: Request): string {
  const configured = process.env.NEXT_PUBLIC_SITE_URL?.trim();
  if (configured) {
    try {
      return new URL(configured).origin;
    } catch {
      // fall through to the request's own address
    }
  }
  return new URL(request.url).origin;
}
