import "server-only";

// Deletes the stored files of removed companies (Phase 4 section 7, DL-1534). The removal door
// queues every file under the company's folder; this scheduled step deletes them in batches and
// marks each batch done or failed (failed ones are retried, up to 20 times).

interface StorageLike {
  rpc(fn: string, args: Record<string, unknown>): PromiseLike<{ data: unknown; error: unknown }>;
  storage: {
    from(bucket: string): {
      remove(paths: string[]): PromiseLike<{ error: { message?: string } | null }>;
    };
  };
}

export async function processCompanyFileRemovals(
  db: StorageLike,
): Promise<{ removed: number; failed: number }> {
  const due = await db.rpc("platform_storage_removals_due", { p_limit: 200 });
  if (due.error || !Array.isArray(due.data)) return { removed: 0, failed: 0 };
  const byBucket = new Map<string, { id: string; path: string }[]>();
  for (const r of due.data as { id: string; bucket: string; path: string }[]) {
    byBucket.set(r.bucket, [...(byBucket.get(r.bucket) ?? []), { id: r.id, path: r.path }]);
  }
  let removed = 0;
  let failed = 0;
  for (const [bucket, items] of byBucket) {
    const res = await db.storage.from(bucket).remove(items.map((i) => i.path));
    const error = res.error ? (res.error.message ?? "remove failed").slice(0, 300) : null;
    await db.rpc("platform_storage_removal_done", {
      p_ids: items.map((i) => i.id),
      p_error: error,
    });
    if (error) failed += items.length;
    else removed += items.length;
  }
  return { removed, failed };
}
