import "server-only";
// The nightly backup (audit DATA-01, DL-5230..5234): the whole database as one locked file, and every
// stored file that has no copy yet. Everything is locked before it leaves this server.
import { buffer } from "node:stream/consumers";
import { PassThrough, Readable } from "node:stream";
import { pipeline } from "node:stream/promises";
import { isDeepStrictEqual } from "node:util";
import { createGzip } from "node:zlib";
import type { SupabaseClient } from "@supabase/supabase-js";
import { Client } from "pg";
import { DATABASE_ROOTS } from "./ca";
import { countRows, differences } from "./count";
import { dumpDatabase, listFiles, type Contents, type StoredFile } from "./dump";
import { Keyring, makeSealer, openStream, type Openers, type Sealer } from "./seal";
import type { BackupStore } from "./store";

export const KEEP_DAYS = 30;
/** Longer than a run can last (maxDuration of the route), so whoever is older was stopped half-way. */
const STALE_MINUTES = 15;
// Two locks in the database: one for the whole run, one for the long read.
const RUNNER: [number, number] = [5230, 1];
const READER: [number, number] = [5230, 2];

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
  /** The address of the project, written in the backup so a restore can refuse to go back over it. */
  project: string;
  files: SupabaseClient;
  store: BackupStore;
  openers: Openers;
  /** Stops copying files at this moment (ms); the rest is taken by the next run. */
  until: number;
  /**
   * The start of tonight. When the database was already saved since then only missing files are
   * copied, and when the night is already good nothing is done. Without it everything is done.
   */
  tonight?: Date;
  /** For the test of a run that was stopped half-way. */
  staleMinutes?: number;
}
interface Box {
  store: BackupStore;
  sealer: Sealer;
  keys: Keyring;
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
  const client = new Client({
    connectionString: u.toString(),
    ssl: plain ? false : { ca: DATABASE_ROOTS, rejectUnauthorized: true },
    application_name: "homedesk-backup",
    connectionTimeoutMillis: 20_000,
    keepAlive: true,
    keepAliveInitialDelayMillis: 30_000,
  });
  // A dropped connection is reported by the query that was waiting on it.
  client.on("error", () => undefined);
  return client;
}

/** Locks what `write` hands over and saves it; returns the size saved. */
async function saveLocked(
  box: Box,
  place: string,
  write: (into: NodeJS.WritableStream) => Promise<void>,
  days?: number,
): Promise<number> {
  const seal = box.sealer.seal(place);
  const out = new PassThrough();
  // Every failure is reported by the promises below. The store can refuse a small file after the
  // last byte was handed over, when no one listens to these streams any more.
  seal.on("error", () => undefined);
  out.on("error", () => undefined);
  let bytes = 0;
  seal.on("data", (c: Buffer) => (bytes += c.length));
  // Either side failing must stop the other, or it would wait for ever.
  await Promise.all([
    pipeline(seal, out),
    box.store.save(place, out, days).catch((e: Error) => {
      out.destroy(e);
      throw e;
    }),
    write(seal).catch((e: Error) => {
      seal.destroy(e);
      throw e;
    }),
  ]);
  return bytes;
}

const saveBytes = (box: Box, place: string, data: Buffer, days?: number) =>
  saveLocked(box, place, (seal) => pipeline(Readable.from([data]), seal), days);

export const fileCopyPlace = (f: Pick<StoredFile, "bucket" | "id" | "version">) =>
  `files/${f.bucket}/${f.id}.${f.version}.hdb`;

/** Takes the run's lock. A run that was stopped half-way must not keep it, or its long read. */
async function takeLock(log: Client, staleMinutes: number): Promise<void> {
  const end = (lock: [number, number], minutes: number) =>
    log.query(
      `select pg_terminate_backend(l.pid) from pg_locks l join pg_stat_activity a on a.pid = l.pid
       where l.locktype = 'advisory' and l.classid = $1 and l.objid = $2 and l.pid <> pg_backend_pid()
         and l.database = (select oid from pg_database where datname = current_database())
         and a.state_change <= now() - make_interval(mins => $3)`,
      [...lock, minutes],
    );
  const take = async () =>
    (await log.query<{ mine: boolean }>("select pg_try_advisory_lock($1, $2) as mine", RUNNER))
      .rows[0]!.mine;
  let mine = await take();
  if (!mine) {
    const ended = await end(RUNNER, staleMinutes);
    for (let i = 0; i < 20 && !mine && ended.rows.length > 0; i++) {
      await new Promise((ok) => setTimeout(ok, 250));
      mine = await take();
    }
    if (!mine) throw new Error("backup_already_running");
  }
  // Only the holder of the first lock reads, so any reader left now belongs to a stopped run.
  await end(READER, 0);
}

const contentsPlace = (folder: string) => `${folder}/contents.json.hdb`;

async function readContents(box: Box, folder: string): Promise<Contents> {
  const place = contentsPlace(folder);
  const text = await pipeline(await box.store.open(place), openStream(box.keys, place), (s) =>
    buffer(s),
  );
  return JSON.parse(text.toString()) as Contents;
}

/** The database, saved, then read back and opened: a copy that cannot be opened is not a backup. */
async function saveDatabase(p: Parts, box: Box, folder: string) {
  const db = databaseClient(p.databaseUrl, p.plainConnection);
  try {
    await db.connect();
    const dataPlace = `${folder}/data.sql.gz.hdb`;
    let contents!: Contents;
    const dataBytes = await saveLocked(
      box,
      dataPlace,
      async (seal) => {
        const zip = createGzip();
        const moving = pipeline(zip, seal);
        moving.catch(() => undefined);
        try {
          contents = await dumpDatabase(db, zip, { project: p.project, lock: READER });
          zip.end();
        } catch (e) {
          zip.destroy(e as Error);
          throw e;
        }
        await moving;
      },
      KEEP_DAYS,
    );
    const saved = await countRows(await box.store.open(dataPlace), box.keys, dataPlace);
    if (differences(saved, contents.tables).length > 0) throw new Error("backup_does_not_match");
    // Saved last: a folder with a contents file holds a backup that was opened and counted.
    const listPlace = contentsPlace(folder);
    const listBytes = await saveBytes(
      box,
      listPlace,
      Buffer.from(JSON.stringify(contents)),
      KEEP_DAYS,
    );
    if (!isDeepStrictEqual(await readContents(box, folder), contents))
      throw new Error("backup_does_not_match");
    return { contents, bytes: dataBytes + listBytes };
  } finally {
    await db.end().catch(() => undefined);
  }
}

export async function runBackup(p: Parts): Promise<BackupResult | null> {
  // Not the connection that reads the database: this one keeps the record while that one is busy.
  const log = databaseClient(p.databaseUrl, p.plainConnection);
  let run: string | null = null;
  try {
    await log.connect();
    await takeLock(log, p.staleMinutes ?? STALE_MINUTES);
    // A run the hosting service stopped could not write its own end.
    await log.query(
      "update app.backup_runs set finished_at = clock_timestamp(), error_code = 'stopped_half_way' where finished_at is null",
    );
    const before = p.tonight
      ? (
          await log.query<{ ok: boolean; place: string }>(
            "select ok, place from app.backup_runs where (ok or database_saved) and started_at >= $1 order by ok desc, started_at desc limit 1",
            [p.tonight],
          )
        ).rows[0]
      : undefined;
    if (before?.ok) return null;
    let folder = `database/${new Date().toISOString().slice(0, 19).replaceAll(":", "-")}Z`;
    run = (
      await log.query<{ id: string }>(
        "insert into app.backup_runs (place) values ($1) returning id",
        [folder],
      )
    ).rows[0]!.id;

    const box: Box = {
      store: p.store,
      sealer: await makeSealer(p.openers),
      keys: new Keyring({ passphrases: [p.openers.passphrase] }),
    };
    const result: BackupResult = {
      ok: false,
      place: folder,
      tables: 0,
      rows: 0,
      bytes: 0,
      filesCopied: 0,
      filesWaiting: 0,
    };
    let list = before ? await filesOfTonight(box, log, before.place) : null;
    if (before && list) {
      folder = result.place = before.place;
      await log.query("update app.backup_runs set place = $2 where id = $1", [run, folder]);
    }
    if (!list) {
      const { contents, bytes } = await saveDatabase(p, box, folder);
      list = contents.files;
      result.tables = Object.keys(contents.tables).length;
      result.rows = Object.values(contents.tables).reduce((a, b) => a + b, 0);
      result.bytes = bytes;
      await log.query(
        `update app.backup_runs set database_saved = true, size_bytes = $2, table_count = $3, row_count = $4 where id = $1`,
        [run, bytes, result.tables, result.rows],
      );
    }
    const files = await copyFiles(p, box, log, list);
    result.filesCopied = files.copied;
    result.filesWaiting = files.waiting.length;
    result.ok = files.waiting.length === 0;
    await log.query(
      `update app.backup_runs set finished_at = clock_timestamp(), ok = $2, files_copied = $3, files_waiting = $4,
              error_code = $5, first_waiting = $6 where id = $1`,
      [
        run,
        result.ok,
        files.copied,
        files.waiting.length,
        result.ok ? "" : "files_waiting",
        files.waiting[0] ?? "",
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
    // Said out loud: a connection pool may keep the connection, and with it the lock.
    await log
      .query(
        "select pg_advisory_unlock($1, $2) from pg_locks where pid = pg_backend_pid() and locktype = 'advisory' and classid = $1 and objid = $2",
        RUNNER,
      )
      .catch(() => undefined);
    await log.end().catch(() => undefined);
  }
}

/** Those of the places that have a copy: really in the store, locked with today's passphrase. */
async function withCopy(box: Box, log: Client, places: string[]): Promise<Set<string>> {
  if (places.length === 0) return new Set();
  const known = await log.query<{ place: string }>(
    "select place from app.backup_files where place = any ($1) and lock_id = $2",
    [places, box.sealer.lockId],
  );
  const stored = new Set(await box.store.list("files/"));
  return new Set(known.rows.map((r) => r.place).filter((x) => stored.has(x)));
}

/**
 * The files to copy for a night whose database is already saved. null when that night can no longer
 * be completed, because a file it lists was removed or changed before it was copied: then the
 * database is saved again, so that a good night never lists a file without a copy.
 */
async function filesOfTonight(box: Box, log: Client, folder: string): Promise<StoredFile[] | null> {
  const listed = (await readContents(box, folder)).files.map(fileCopyPlace);
  const now = await listFiles(log);
  const there = new Set(now.map(fileCopyPlace));
  const removed = listed.filter((x) => !there.has(x));
  const copied = await withCopy(box, log, removed);
  return removed.every((x) => copied.has(x)) ? now : null;
}

async function copyFiles(p: Parts, box: Box, log: Client, files: StoredFile[]) {
  const wanted = new Map(files.map((f) => [fileCopyPlace(f), f]));
  const places = [...wanted.keys()];
  // Files that are gone start their last 30 days; one that came back stops them.
  await log.query(
    `update app.backup_files set gone_since = case when place = any ($1) then null else coalesce(gone_since, now()) end
     where (gone_since is null) <> (place = any ($1))`,
    [places],
  );
  const have = await withCopy(box, log, places);
  const missing = places.filter((x) => !have.has(x));
  const done = new Set<string>();
  let next = 0;
  // One connection answers one question at a time.
  let recording: Promise<unknown> = Promise.resolve();
  const record = (place: string) =>
    (recording = recording.then(() =>
      log.query(
        `insert into app.backup_files (place, lock_id) values ($1, $2)
         on conflict (place) do update set lock_id = excluded.lock_id, copied_at = clock_timestamp()`,
        [place, box.sealer.lockId],
      ),
    ));
  const copy = async (place: string) => {
    const f = wanted.get(place)!;
    const got = await p.files.storage.from(f.bucket).download(f.name);
    if (got.error || !got.data) throw new Error("not_readable");
    const data = Buffer.from(await got.data.arrayBuffer());
    if (f.size > 0 && data.length !== f.size) throw new Error("other_size");
    await saveBytes(box, place, data);
    await record(place);
    done.add(place);
  };
  // One bad file must not keep the others from being copied; many in a row mean the store is down.
  let failedInARow = 0;
  const worker = async () => {
    while (next < missing.length && Date.now() < p.until && failedInARow < 20) {
      try {
        await copy(missing[next++]!);
        failedInARow = 0;
      } catch {
        // It stays on the list of waiting files, which is reported.
        failedInARow += 1;
      }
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
  return { copied: done.size, waiting: missing.filter((x) => !done.has(x)) };
}
