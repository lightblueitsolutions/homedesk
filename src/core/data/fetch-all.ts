// Audit PERF-01 (DL-5350): reads that must see every row page through the results instead of
// stopping quietly at a limit (the data API also returns at most 1,000 rows per request).

export interface PageResult<T> {
  data: T[] | null;
  error: unknown;
}

/**
 * Reads page after page (from, to inclusive, like `.range()`) until a short page comes back.
 * `page` must build a fresh, ordered query each time, so the pages do not overlap or skip.
 * Stops with an error, never with a silent cut: past `max` rows it reports `tooMany` (and an
 * error) instead. On any error no rows are returned, so a caller never shows half a list.
 */
export async function fetchAllRows<T>(
  page: (from: number, to: number) => PromiseLike<PageResult<T>>,
  { pageSize = 1000, max = 100_000 }: { pageSize?: number; max?: number } = {},
): Promise<{ rows: T[]; error: unknown; tooMany: boolean }> {
  const rows: T[] = [];
  for (let from = 0; ; from += pageSize) {
    if (from >= max) return { rows: [], error: new Error("too_many_rows"), tooMany: true };
    const { data, error } = await page(from, from + pageSize - 1);
    if (error) return { rows: [], error, tooMany: false };
    const got = data ?? [];
    rows.push(...got);
    if (got.length < pageSize) return { rows, error: null, tooMany: false };
  }
}
