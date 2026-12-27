/**
 * What a customer's link page read. "Not known" is an answer of the database; no answer at all is
 * not: it is thrown, so the page says that it stopped and offers to open again, and never tells a
 * customer that a good link is wrong (DL-6231).
 */
export function linkAnswer<T>(
  page: string,
  { data, error }: { data: unknown; error: { code?: string } | null },
): T {
  if (error || !data) throw new Error(`${page} could not be read ${error?.code ?? ""}`.trim());
  return data as T;
}

/** What the database says when a person may not see something, or it is not there for them. */
const REFUSED = new Set(["42501", "P0002"]);

/**
 * What a page or a list for the staff read: null when the database refused it or has nothing for
 * this person, and thrown when no answer came. A read that failed is never shown as "0 in hand",
 * "nobody found" or "you may not see this" (DL-6235).
 */
export function readAnswer<T>(
  what: string,
  { data, error }: { data: unknown; error: { code?: string } | null },
): T | null {
  if (error && !REFUSED.has(error.code ?? ""))
    throw new Error(`${what} could not be read ${error.code ?? ""}`.trim());
  return error ? null : ((data as T | null) ?? null);
}
