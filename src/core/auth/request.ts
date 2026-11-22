// Facts about the incoming request that the server can trust.

type HeaderBag = { get(name: string): string | null };

/**
 * The visitor's internet address. The edge network's own client address (cf-connecting-ip) when
 * present; otherwise the last x-forwarded-for entry, which the hosting platform's proxy adds (the
 * first entries can be typed by the visitor). Same rule as the database's app.request_ip().
 */
export function visitorIp(headers: HeaderBag): string | null {
  const cf = headers.get("cf-connecting-ip")?.trim();
  if (cf && isIp(cf)) return cf;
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
