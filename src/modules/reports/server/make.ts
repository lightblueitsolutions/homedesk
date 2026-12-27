import "server-only";
import { randomUUID } from "node:crypto";
import { openAsBlob } from "node:fs";
import { open, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { bindFormats } from "@/core/regional/bound";
import { resolveRegional, type CompanyRegionalRow } from "@/core/regional/formats";
import type { CompanyStart } from "@/modules/export/server/zips";
import { writeCsv } from "../files/csv";
import type { FileDocument, Sink } from "../files/document";
import type { FileFormat, Raw } from "../model";
import { buildDocument, type FileStart } from "./document";
import { call, FileRefused, REPORT_FILES, type Db } from "./files-db";

// Makes one report file in the background (docs/reports.md section 3). It uses the server's key,
// but every row comes from a database step that acts as the person who asked, with their sign-in and
// their rights at that moment. The file goes from the disk of this run to the private store; it never
// passes through a page.

export { REPORT_FILES };
export const FILE_TYPES: Record<FileFormat, string> = {
  pdf: "application/pdf",
  csv: "text/csv",
  xlsx: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
};

export type MadeFile = "ready" | "failed" | "busy";

/** `stopAt`: a full company download starts no new zip after this moment; the next run goes on. */
export async function makeReportFile(
  db: Db,
  id: string,
  stopAt: number = Date.now() + 200_000,
): Promise<MadeFile> {
  const place = path.join(tmpdir(), `report-${randomUUID()}`);
  let at: string | null = null;
  try {
    const start = await call<FileStart & { error?: string; kind?: string }>(
      db,
      "report_file_start",
      { p_id: id },
    );
    if (start.error) return start.error === "busy" ? "busy" : "failed";
    if (start.kind === "owner_full_download") {
      const { makeCompanyZips } = await import("@/modules/export/server/zips");
      return await makeCompanyZips(db, start as unknown as CompanyStart, stopAt);
    }

    const formats = bindFormats(
      resolveRegional(start.settings as unknown as CompanyRegionalRow, null),
    );
    const doc = buildDocument(
      start,
      (section, chunk) =>
        call<Raw[][] | null>(db, "report_file_chunk", {
          p_id: id,
          p_section: section,
          p_chunk: chunk,
        }),
      formats,
    );
    const file = await open(place, "w");
    let rows: number;
    try {
      const sink: Sink = async (bytes) => {
        // Every byte: a plain write may take only a part of them.
        await file.appendFile(bytes);
      };
      rows = await writeFile(start.format, doc, formats, sink);
    } finally {
      await file.close();
    }

    at = `${start.tenant_id}/${id}.${start.format}`;
    const { error } = await db.storage
      .from(REPORT_FILES)
      .upload(at, await openAsBlob(place, { type: FILE_TYPES[start.format] }), {
        contentType: FILE_TYPES[start.format],
        upsert: true,
      });
    if (error) throw new FileRefused("not_stored");
    const done = await call<{ error?: string }>(db, "report_file_done", {
      p_id: id,
      p_rows: rows,
      p_path: at,
    });
    if (done?.error) throw new FileRefused(done.error);
    return "ready";
  } catch (e) {
    const known = e instanceof FileRefused || (e instanceof Error && e.message === "rows_missing");
    // The words of an unknown failure go to the server's log, never to the person.
    if (!known) console.error("report file failed", id, e);
    const { data, error } = await db.rpc("report_file_fail", {
      p_id: id,
      p_error: known ? (e as Error).message : "failed",
    });
    const status = error ? null : (data as { status?: string } | null)?.status;
    // The file was finished and only the answer got lost: it stays.
    if (status === "ready") return "ready";
    // Not stored may also mean that only the answer of the store got lost. Without an answer from the
    // database the file is left alone: the scheduled run takes out what belongs to no ready file.
    if (at && status) await db.storage.from(REPORT_FILES).remove([at]);
    return "failed";
  } finally {
    await rm(place, { force: true });
  }
}

// The PDF and Excel writers are loaded only when a file of that kind is asked for.
export async function writeFile(
  format: FileFormat,
  doc: FileDocument,
  formats: ReturnType<typeof bindFormats>,
  sink: Sink,
): Promise<number> {
  if (format === "pdf") return (await import("../files/pdf/write")).writePdf(doc, formats, sink);
  if (format === "xlsx") return (await import("../files/xlsx")).writeXlsx(doc, formats, sink);
  return writeCsv(doc, formats, sink);
}

/**
 * The every-minute run: files nobody is making (the server stopped, or the person's own request
 * ended first), and files whose 24 hours are over. No new file is started after `until`.
 */
export async function runReportFiles(
  db: Db,
  until: number = Date.now() + 120_000,
): Promise<{ made: number; removed: number }> {
  const due = await call<{
    make: string[];
    remove: { id: string; paths: string[] }[];
    sweep?: string[];
  }>(db, "report_files_due", { p_limit: 3 });
  let removed = 0;
  // Stored files that belong to no ready file: a run that stopped between storing and finishing.
  if (due.sweep?.length) {
    const { error } = await db.storage.from(REPORT_FILES).remove(due.sweep);
    if (!error) removed += due.sweep.length;
  }
  for (const old of due.remove) {
    const { error } = await db.storage.from(REPORT_FILES).remove(old.paths);
    if (error) continue;
    const gone = await db.rpc("report_file_removed", { p_id: old.id });
    if (!gone.error) removed += 1;
  }
  let made = 0;
  for (const id of due.make) {
    if (Date.now() > until) break;
    if ((await makeReportFile(db, id, until + 80_000)) === "ready") made += 1;
  }
  return { made, removed };
}
