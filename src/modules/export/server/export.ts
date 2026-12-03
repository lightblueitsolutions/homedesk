import "server-only";

// The Owner's full download (review S2-4, DL-1529). Read as the signed-in Owner: the database checks
// the Owner and gives only their own company's rows, page by page, so the server key is never used.

interface RpcLike {
  rpc(fn: string, args?: Record<string, unknown>): PromiseLike<{ data: unknown; error: unknown }>;
}

const PAGE = 1000;

/** Lines of the download (one JSON value per line), or null when the caller may not download. */
export async function companyExportLines(
  db: RpcLike,
  meta: { company: string; createdAt: string },
): Promise<AsyncGenerator<string> | null> {
  const tables = await db.rpc("company_export_tables");
  if (tables.error || !Array.isArray(tables.data)) return null;
  const started = await db.rpc("company_export_started");
  if (started.error) return null;
  const names = tables.data as string[];
  return (async function* () {
    yield (
      JSON.stringify({
        type: "export",
        company: meta.company,
        created_at: meta.createdAt,
        tables: names,
      }) + "\n"
    );
    for (const table of names) {
      for (let offset = 0; ; offset += PAGE) {
        const page = await db.rpc("company_export_page", {
          p_table: table,
          p_offset: offset,
          p_limit: PAGE,
        });
        const body = page.data as { outcome?: string; rows?: unknown[] } | null;
        if (page.error || body?.outcome !== "ok" || !Array.isArray(body.rows)) {
          yield JSON.stringify({ type: "error", table }) + "\n";
          break;
        }
        for (const row of body.rows) yield JSON.stringify({ type: "row", table, row }) + "\n";
        if (body.rows.length < PAGE) break;
      }
    }
    const files = await db.rpc("company_export_files");
    if (!files.error && Array.isArray(files.data)) {
      for (const f of files.data) yield JSON.stringify({ type: "file", ...(f as object) }) + "\n";
    }
    yield JSON.stringify({ type: "end" }) + "\n";
  })();
}
