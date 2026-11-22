/**
 * Coordinates carried inside a map link, the same rules as the database (app.coords_from_map_link):
 * Google Maps and WhatsApp location links (?q=lat,lng, query=, ll=, @lat,lng, !3dlat!4dlng).
 */
export interface Coords {
  latitude: number;
  longitude: number;
}

const round6 = (n: number) => Math.round(n * 1e6) / 1e6;

export function coordsFromMapLink(link: string | null | undefined): Coords | null {
  if (!link) return null;
  const s = link.replace(/%2C/gi, ",");
  const patterns = [
    /!3d(-?\d{1,2}(?:\.\d+)?)!4d(-?\d{1,3}(?:\.\d+)?)/,
    /[?&](?:q|query|ll|destination|center|daddr|loc)=(?:loc:)?(-?\d{1,2}(?:\.\d+)?),\s*(-?\d{1,3}(?:\.\d+)?)/,
    /@(-?\d{1,2}(?:\.\d+)?),(-?\d{1,3}(?:\.\d+)?)/,
  ];
  for (const re of patterns) {
    const m = s.match(re);
    if (m) {
      const latitude = round6(Number(m[1]));
      const longitude = round6(Number(m[2]));
      if (Math.abs(latitude) <= 90 && Math.abs(longitude) <= 180) return { latitude, longitude };
      return null;
    }
  }
  return null;
}

/** Hosts whose short links the server may open to find the coordinates. Nothing else is fetched. */
export const SHORT_LINK_HOSTS = ["maps.app.goo.gl", "goo.gl"] as const;
/** Hosts a short link may redirect to. */
export const MAP_HOSTS = [
  "maps.google.com",
  "www.google.com",
  "google.com",
  "maps.google.co.in",
  "www.google.co.in",
] as const;

export function isShortMapLink(link: string): boolean {
  try {
    const u = new URL(link);
    return u.protocol === "https:" && (SHORT_LINK_HOSTS as readonly string[]).includes(u.hostname);
  } catch {
    return false;
  }
}

export function isMapLink(link: string): boolean {
  try {
    const u = new URL(link);
    return (
      (u.protocol === "https:" || u.protocol === "http:") &&
      ([...SHORT_LINK_HOSTS, ...MAP_HOSTS] as readonly string[]).includes(u.hostname)
    );
  } catch {
    return false;
  }
}

/**
 * Server only: follows a short map link (at most 5 redirects, allow-listed hosts only, no body
 * read) and returns the coordinates of the final address, if any.
 */
export async function expandShortMapLink(
  link: string,
  fetchImpl: typeof fetch = fetch,
): Promise<Coords | null> {
  if (!isShortMapLink(link)) return coordsFromMapLink(link);
  let current = link;
  for (let i = 0; i < 5; i += 1) {
    const res = await fetchImpl(current, { method: "HEAD", redirect: "manual" });
    const next = res.headers.get("location");
    if (!next) return coordsFromMapLink(current);
    const resolved = new URL(next, current);
    if (!isMapLink(resolved.toString()) || resolved.protocol !== "https:") return null;
    const coords = coordsFromMapLink(resolved.toString());
    if (coords) return coords;
    current = resolved.toString();
  }
  return null;
}
