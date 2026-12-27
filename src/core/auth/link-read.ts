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
