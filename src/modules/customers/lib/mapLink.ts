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

/**
 * Google Maps links HomeDesk accepts, the same rule as the database (app.is_map_link): long links on
 * google.<listed domain>/maps or maps.google.<listed domain>, and short maps.app.goo.gl / goo.gl/maps
 * links. The domains are listed one by one (R3): .com, .co.in, the Gulf and nearby countries.
 */
const MAP_LINK =
  /^https?:\/\/((www\.)?google\.(com|co\.in|ae|com\.sa|com\.qa|com\.om|com\.kw|com\.bh|co\.uk|com\.au|ca|com\.sg|com\.my|lk|com\.pk|com\.bd|com\.np)\/maps([/?#]|$)|maps\.google\.(com|co\.in|ae|com\.sa|com\.qa|com\.om|com\.kw|com\.bh|co\.uk|com\.au|ca|com\.sg|com\.my|lk|com\.pk|com\.bd|com\.np)([/?#]|$)|maps\.app\.goo\.gl\/|goo\.gl\/maps\/)/i;
const SHORT_LINK = /^https:\/\/(maps\.app\.goo\.gl|goo\.gl\/maps)\//i;

export function isMapLink(link: string): boolean {
  return MAP_LINK.test(link) && !/\s/.test(link) && link.length <= 2000;
}

export function isShortMapLink(link: string): boolean {
  return SHORT_LINK.test(link) && isMapLink(link);
}

/**
 * Server only (DL-060): follows a short map link to the full Google Maps link it stands for, at
 * most 5 redirects, only between Google Maps hosts, never reading a page. Returns the full link
 * (which carries the coordinates; the database reads them from it), or null when it cannot.
 * A link that is not short comes back as it is.
 */
export async function expandShortMapLink(
  link: string,
  fetchImpl: typeof fetch = fetch,
): Promise<string | null> {
  if (!isShortMapLink(link)) return isMapLink(link) ? link : null;
  let current = link;
  for (let i = 0; i < 5; i += 1) {
    let res: Response;
    try {
      res = await fetchImpl(current, {
        method: "HEAD",
        redirect: "manual",
        signal: AbortSignal.timeout(5000),
      });
    } catch {
      return null;
    }
    const next = res.headers.get("location");
    if (!next) return coordsFromMapLink(current) ? current : null;
    const resolved = URL.canParse(next, current) ? new URL(next, current).toString() : "";
    if (!resolved.startsWith("https://") || !isMapLink(resolved)) return null;
    if (coordsFromMapLink(resolved)) return resolved;
    current = resolved;
  }
  return null;
}
