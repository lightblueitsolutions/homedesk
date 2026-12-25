import "server-only";
// The nightly backup (audit DATA-01, DL-5230..5234): the whole database as one locked file, and every
// stored file that has no copy yet. Everything is locked before it leaves this server.
import { PassThrough, Readable } from "node:stream";
import { pipeline } from "node:stream/promises";
import { createGzip } from "node:zlib";
import { Client } from "pg";
import type { SupabaseClient } from "@supabase/supabase-js";
import { DATABASE_ROOTS } from "./ca";
import { countRows, differences } from "./count";
import { dumpDatabase, type Contents, type StoredFile } from "./dump";
import { sealStream, type Openers } from "./seal";
import type { BackupStore } from "./store";

export const KEEP_DAYS = 30;

export interface BackupResult {
  ok: boolean;
  place: string;
  tables: number;
  rows: number;
  bytes: number;
  filesCopied: number;
  filesWaiting: number;
}
interface Parts {
  databaseUrl: string;
  /** Only for a test database on this machine, which has no certificate. */
  plainConnection?: boolean;
  files: SupabaseClient;
  store: BackupStore;
  openers: Openers;
  /** Stops copying files at this moment (ms); the rest is taken the next night. */
  until: number;
  /** Does nothing when a good backup was already started since then. */
  notIfSince?: Date;
}

/** The scheduler calls every hour; the night's backup is due from 02:00 India time (20:30 UTC). */
export function lastNight(now: Date): Date {
  const d = new Date(now);
  d.setUTCHours(20, 30, 0, 0);
  if (d > now) d.setUTCDate(d.getUTCDate() - 1);
  return d;
}

/** The secure settings are given in code, so any sslmode in the address must not replace them. */
export function databaseClient(url: string, plain = false): Client {
  const u = new URL(url);
  for (const k of [...u.searchParams.keys()]) if (k.startsWith("ssl")) u.searchParams.delete(k);
  return new Client({
    connectionString: u.toString(),
    ssl: plain ? false : { ca: DATABASE_ROOTS, rejectUnauthorized: true },
    application_name: "homedesk-backup",
    connectionTimeoutMillis: 20_000,
  });
}

/** Locks `source` and saves it; returns the size saved. */
async function saveLocked(
  p: Pick<Parts, "store" | "openers">,
  place: string,
  write: (into: NodeJS.WritableStream) => Promise<void>,
  days?: number,
): Promise<number> {
  const seal = await sealStream(p.openers);
  const out = new PassThrough();
  let bytes = 0;
  seal.on("data", (c: Buffer) => (bytes += c.length));
  const saving = p.store.save(place, out, days);
  const writing = write(seal);
  // Either side failing must stop the other, or it would wait for ever.
  const moving = pipeline(seal, out);
  await Promise.all([
    writing.catch((e: Error) => {
      seal.destroy(e);
      throw e;
    }),
    moving,
    saving.catch((e: Error) => {
      out.destroy(e);
      throw e;
    }),
  ]);
  return bytes;
}

export const fileCopyPlace = (f: Pick<StoredFile, "bucket" | "id" | "version">) =>
  `files/${f.bucket}/${f.id}.${f.version}.hdb`;

export async function runBackup(p: Parts): Promise<BackupResult | null> {
  const folder = `database/${new Date().toISOString().slice(0, 19).replaceAll(":", "-")}Z`;
  // Two connections: the picture of the database is one long read; the record is written beside it.
  const db = databaseClient(p.databaseUrl, p.plainConnection);
  const log = databaseClient(p.databaseUrl, p.plainConnection);
  // A dropped connection is reported through the query that was waiting on it.
  db.on("error", () => undefined);
  log.on("error", () => undefined);
  let run: string | null = null;
  try {
    await log.connect();
    const lock = await log.query<{ mine: boolean }>(
      "select pg_try_advisory_lock(hashtextextended('homedesk-nightly-backup', 0)) as mine",
    );
    if (!lock.rows[0]?.mine) throw new Error("backup_already_running");
    if (p.notIfSince) {
      const good = await log.query("select 1 from app.backup_runs where ok and started_at >= $1", [
        p.notIfSince,
      ]);
      if (good.rows.length > 0) return null;
    }
    run = (
      await log.query<{ id: string }>(
        "insert into app.backup_runs (place) values ($1) returning id",
        [folder],
      )
    ).rows[0]!.id;
    await db.connect();

    let contents!: Contents;
    const dataBytes = await saveLocked(
      p,
      `${folder}/data.sql.gz.hdb`,
      async (seal) => {
        const zip = createGzip();
        const moving = pipeline(zip, seal);
        moving.catch(() => undefined);
        try {
          contents = await dumpDatabase(db, zip);
          zip.end();
        } catch (e) {
          zip.destroy(e as Error);
          throw e;
        }
        await moving;
      },
      KEEP_DAYS,
    );
    // Saved last: a folder with a contents file is a finished backup.
    const listBytes = await saveLocked(
      p,
      `${folder}/contents.json.hdb`,
      (seal) => pipeline(Readable.from([Buffer.from(JSON.stringify(contents))]), seal),
      KEEP_DAYS,
    );
    await db.end();
    // Read back from the store and opened: a copy that cannot be opened is not a backup.
    const saved = await countRows(await p.store.open(`${folder}/data.sql.gz.hdb`), p.openers);
    if (differences(saved, contents.tables).length > 0) throw new Error("backup_does_not_match");

    const files = await copyFiles(p, log, contents.files);
    const rows = Object.values(contents.tables).reduce((a, b) => a + b, 0);
    const result: BackupResult = {
      ok: files.waiting === 0,
      place: folder,
      tables: Object.keys(contents.tables).length,
      rows,
      bytes: dataBytes + listBytes,
      filesCopied: files.copied,
      filesWaiting: files.waiting,
    };
    await log.query(
      `update app.backup_runs set finished_at = clock_timestamp(), ok = $2, size_bytes = $3, table_count = $4, row_count = $5,
              files_copied = $6, files_waiting = $7, error_code = $8 where id = $1`,
      [
        run,
        result.ok,
        result.bytes,
        result.tables,
        rows,
        files.copied,
        files.waiting,
        result.ok ? "" : "files_waiting",
      ],
    );
    await log.query("delete from app.backup_runs where started_at < now() - interval '90 days'");
    return result;
  } catch (e) {
    if (run) {
      const code = (e as { code?: string }).code ?? (e as Error).message;
      await log
        .query(
          "update app.backup_runs set finished_at = clock_timestamp(), error_code = $2 where id = $1",
          [run, /^[\w.-]{1,60}$/.test(code) ? code : "failed"],
        )
        .catch(() => undefined);
    }
    throw e;
  } finally {
    await Promise.allSettled([db.end(), log.end()]);
  }
}

async function copyFiles(p: Parts, log: Client, files: StoredFile[]) {
  const wanted = new Map(files.map((f) => [fileCopyPlace(f), f]));
  const places = [...wanted.keys()];
  // Files that are gone start their last 30 days; one that came back stops them.
  await log.query(
    `update app.backup_files set gone_since = case when place = any ($1) then null else coalesce(gone_since, now()) end
     where (gone_since is null) <> (place = any ($1))`,
    [places],
  );
  const known = await log.query<{ place: string }>(
    "select place from app.backup_files where place = any ($1)",
    [places],
  );
  const have = new Set(known.rows.map((r) => r.place));
  const missing = places.filter((x) => !have.has(x));
  let copied = 0;
  let next = 0;
  const worker = async () => {
    while (next < missing.length && Date.now() < p.until) {
      const place = missing[next++]!;
      const f = wanted.get(place)!;
      const got = await p.files.storage.from(f.bucket).download(f.name);
      // Removed since the list was made, or not readable now: it stays on the list for next time.
      if (got.error || !got.data) continue;
      const data = Buffer.from(await got.data.arrayBuffer());
      await saveLocked(p, place, (seal) => pipeline(Readable.from([data]), seal));
      await log.query(
        "insert into app.backup_files (place) values ($1) on conflict (place) do nothing",
        [place],
      );
      copied += 1;
    }
  };
  await Promise.all([worker(), worker(), worker(), worker()]);

  const old = await log.query<{ place: string }>(
    `select place from app.backup_files where gone_since < now() - make_interval(days => $1) order by gone_since limit 1000`,
    [KEEP_DAYS],
  );
  const gone = old.rows.map((r) => r.place);
  for (let i = 0; i < gone.length; i += 100) {
    const part = gone.slice(i, i + 100);
    await p.store.remove(part);
    await log.query("delete from app.backup_files where place = any ($1)", [part]);
  }
  return { copied, waiting: missing.length - copied };
}
