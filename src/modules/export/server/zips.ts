import "server-only";
import { randomUUID } from "node:crypto";
import { openAsBlob } from "node:fs";
import { open, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { t } from "@/core/i18n";
import { csvText } from "@/modules/reports/files/csv";
import { ZipWriter } from "@/modules/reports/files/zip";
import { call, FileRefused, REPORT_FILES, type Db } from "@/modules/reports/server/files-db";
import { columnName, fileNames, listName, type OwnWords } from "./names";

// The full company download (docs/reports.md section 6): numbered zips, one after the other. The
// database copied every row and the names of all photos at one moment (company_export_start); this
// turns the copy into files. A zip that is stored is never made again: a run that stops, or has no
// time left, is taken up by the next one at the start of the next zip.

export interface CompanyStart {
  tenant_id: string;
  id: string;
  company: string;
  words: OwnWords | null;
  as_of: string;
  zone: string;
  lists: {
    no: number;
    table: string;
    columns: { c: string; t: "id" | "bool" | "number" | "text" }[];
    count: number;
    chunks: number;
  }[];
  files: { count: number };
  staff_photos: { count: number };
  missing: { count: number };
  position: Position;
  part: number;
  part_bytes: number;
}
type Position = { list: number; chunk: number } | { file: number };

const FILES = -1;
const STAFF_PHOTOS = -2;
const MISSING = -3;
/** As the database cuts them (company_export_copy). */
const ROWS_A_CHUNK = 1000;
const FILES_A_CHUNK = 1000;
const PHOTOS_A_CHUNK = 20;
const AT_ONCE = 8;
/** A zip names at most 65,535 files. */
const MOST_FILES = 60_000;

const line = (cells: string[]) => `${cells.join(",")}\r\n`;

export async function makeCompanyZips(
  db: Db,
  start: CompanyStart,
  stopAt: number,
): Promise<"ready" | "busy"> {
  let position: Position | null = start.position;
  let part = start.part;
  let most = start.part_bytes;
  while (position) {
    const place = path.join(tmpdir(), `company-${randomUUID()}`);
    try {
      const made = await makeZip(db, start, position, part, most, stopAt, place);
      const at = `${start.tenant_id}/${start.id}-${part}.zip`;
      const { error } = await db.storage
        .from(REPORT_FILES)
        .upload(at, await openAsBlob(place, { type: "application/zip" }), {
          contentType: "application/zip",
          upsert: true,
        });
      if (error) {
        // The store of this project may take only smaller files: the same zip again, cut sooner.
        const tooLarge = /maximum allowed size|too large/i.test(error.message);
        if (!tooLarge || most <= 45_000_000) throw new FileRefused("not_stored");
        await call(db, "company_download_step", { p_id: start.id, p_step: "smaller", p_args: {} });
        most = 45_000_000;
        continue;
      }
      await call(db, "company_download_step", {
        p_id: start.id,
        p_step: "part",
        p_args: { part, path: at, ...made },
      });
      position = made.next;
      part += 1;
    } finally {
      await rm(place, { force: true });
    }
    if (position && Date.now() > stopAt) {
      await call(db, "company_download_step", { p_id: start.id, p_step: "pause", p_args: {} });
      return "busy";
    }
  }
  return "ready";
}

async function makeZip(
  db: Db,
  start: CompanyStart,
  from: Position,
  part: number,
  most: number,
  stopAt: number,
  place: string,
): Promise<{ bytes: number; rows: number; files: number; next: Position | null }> {
  const file = await open(place, "w");
  try {
    const zip = new ZipWriter(async (bytes) => {
      // Every byte: a plain write may take only a part of them.
      await file.appendFile(bytes);
    });
    const names = fileNames(
      start.lists.map((l) => l.table),
      start.words ?? {},
    );
    const full = () => zip.size >= most || Date.now() > stopAt;
    const chunk = async <T>(section: number, no: number): Promise<T[]> => {
      const rows = await call<T[] | null>(db, "report_file_chunk", {
        p_id: start.id,
        p_section: section,
        p_chunk: no,
      });
      if (!rows) throw new FileRefused("rows_missing");
      return rows;
    };
    if (part === 1) await writeCounts(zip, start, names, chunk);

    let rows = 0;
    let files = 0;
    let next: Position | null = "list" in from ? await lists(from) : from;
    if (next && "file" in next) next = await photos(next.file);
    await zip.end();
    return { bytes: zip.size, rows, files, next };

    /** The lists from this place on, until the zip is full. */
    async function lists(at: { list: number; chunk: number }): Promise<Position> {
      let begin = at.chunk;
      for (let i = at.list - 1; i < start.lists.length; i++) {
        const l = start.lists[i]!;
        const own = start.words ?? {};
        // A list that was cut goes on in a file with the next number.
        const nth = begin ? t("companyExport.zip.fromRow", { n: begin * ROWS_A_CHUNK + 1 }) : "";
        let no = begin;
        let count = 0;
        await zip.add(
          `${t("companyExport.zip.lists")}/${names.get(l.table)}${nth}.csv`,
          async (text) => {
            await text(
              "\uFEFF" + line(l.columns.map((c) => csvText(columnName(c.c, own, c.t === "id")))),
            );
            while (no < l.chunks) {
              let out = "";
              for (const r of await chunk<(string | null)[]>(l.no, no)) {
                out += line(r.map((v, n) => cell(v, l.columns[n]!.t)));
                count += 1;
              }
              await text(out);
              no += 1;
              if (full()) break;
            }
          },
        );
        rows += count;
        if (!begin && no === l.chunks && count !== l.count) throw new FileRefused("rows_missing");
        if (no < l.chunks) return { list: i + 1, chunk: no };
        begin = 0;
        if (full()) return i + 1 < start.lists.length ? { list: i + 2, chunk: 0 } : { file: 0 };
      }
      return { file: 0 };
    }

    /** The photos and documents, then the staff photos, counted through as one row of files. */
    async function photos(at: number): Promise<Position | null> {
      const stored = start.files.count;
      const total = stored + start.staff_photos.count;
      let i = at;
      while (i < total) {
        const own = i >= stored;
        const size = own ? PHOTOS_A_CHUNK : FILES_A_CHUNK;
        const n = own ? i - stored : i;
        const piece = (
          await chunk<unknown[]>(own ? STAFF_PHOTOS : FILES, Math.floor(n / size))
        ).slice(n % size);
        if (!piece.length) throw new FileRefused("rows_missing");
        for (let k = 0; k < piece.length; k += AT_ONCE) {
          const some = piece.slice(k, k + AT_ONCE);
          const bytes = await Promise.all(
            some.map((r) =>
              own
                ? Buffer.from(String(r[1]), "base64")
                : download(db, String(r[0]), String(r[1]), r[3] as number | null),
            ),
          );
          for (const [m, b] of bytes.entries()) {
            // A photo that no longer fits goes in the next zip; one alone always fits.
            if ((zip.parts > 0 && zip.size + b.length > most) || zip.parts >= MOST_FILES)
              return { file: i };
            await zip.addBytes(String(some[m]![own ? 0 : 2]), b);
            files += 1;
            i += 1;
          }
          if (i < total && full()) return { file: i };
        }
      }
      return null;
    }
  } finally {
    await file.close();
  }
}

function cell(v: string | null, type: "id" | "bool" | "number" | "text"): string {
  if (v === null || v === "") return "";
  if (type === "bool") return t(v === "true" ? "companyExport.yes" : "companyExport.no");
  // A number is written as it is, also below zero. Everything else could be typed by a person.
  return type === "number" ? v : csvText(v);
}

async function download(db: Db, bucket: string, at: string, size: number | null) {
  for (let turn = 0; turn < 3; turn++) {
    const { data } = await db.storage.from(bucket).download(at);
    if (data) {
      const bytes = new Uint8Array(await data.arrayBuffer());
      if (bytes.length > 0 && (size === null || bytes.length === size)) return bytes;
    }
  }
  throw new FileRefused("photo_missing");
}

/** What the company has and how much of it, from the same moment as the rows themselves. */
async function writeCounts(
  zip: ZipWriter,
  start: CompanyStart,
  names: Map<string, string>,
  chunk: <T>(section: number, no: number) => Promise<T[]>,
) {
  const own = start.words ?? {};
  const z = (k: string) => t(`companyExport.zip.${k}` as "companyExport.zip.counts");
  await zip.add(`${z("counts")}.csv`, async (text) => {
    let out =
      "\uFEFF" +
      line([z("company"), csvText(start.company)]) +
      line([z("copiedAt"), csvText(start.as_of), csvText(start.zone)]) +
      line([csvText(z("manyZips"))]) +
      line([]) +
      line([z("what"), z("file"), z("rows")]);
    for (const l of start.lists) {
      const file = `${z("lists")}/${names.get(l.table)}.csv`;
      out += line([csvText(listName(l.table, own)), csvText(file), String(l.count)]);
    }
    out += line([z("photos"), "", String(start.files.count)]);
    out += line([z("staffPhotos"), "", String(start.staff_photos.count)]);
    out += line([csvText(z("notFound")), "", String(start.missing.count)]);
    await text(out);
  });
  if (start.missing.count)
    await zip.add(`${z("missing")}.csv`, async (text) => {
      await text("\uFEFF" + line([z("file")]));
      for (let no = 0; no < Math.ceil(start.missing.count / FILES_A_CHUNK); no++)
        await text((await chunk<[string]>(MISSING, no)).map((r) => line([csvText(r[0])])).join(""));
    });
}
