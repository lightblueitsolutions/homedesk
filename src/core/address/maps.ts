/** The words of an address as one line for a map search. A "|" would split a route into two stops. */
export const addressWords = (parts: Array<string | null | undefined>): string =>
  parts
    .map((p) => (p ?? "").replace(/[|\s]+/g, " ").trim())
    .filter(Boolean)
    .join(", ");

/** Searches the maps for the words of an address: only its pin code area is known (DL-6215). */
export function wordsMapsUrl(parts: Array<string | null | undefined>): string {
  return `https://www.google.com/maps/search/?api=1&query=${encodeURIComponent(addressWords(parts))}`;
}
