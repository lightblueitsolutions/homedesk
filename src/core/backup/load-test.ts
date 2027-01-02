import "server-only";
// Each night the copy that was just saved is really loaded (DL-5269): into temporary tables, which
// only this one connection can see and which end with it. They are made after the real tables, with
// the same columns, required fields, checks and unique values, so data that could not be put back is
// found now and not on the day it is needed. No real table is written to.
import { addAbortSignal } from "node:stream";
import { createGunzip } from "node:zlib";
import type { Client } from "pg";
import { from as copyFrom, type CopyStreamQuery } from "pg-copy-streams";
import { readContents } from "./contents";
import { differences } from "./count";
import { listTables } from "./dump";
import { STALE_MINUTES, databaseClient, endHolder, takeLock } from "./run";
import { Keyring, openStream } from "./seal";
import type { BackupStore } from "./store";

/** So that the live database never feels it. Whoever meets a limit says "not proven", never "good". */
export const LIMITS = { seconds: 180, statement: "30s", lock: "2s", bytes: 512 * 1024 * 1024 };
// One lock for the whole test, one held by the connection that loads.
const TESTER: [number, number] = [5230, 3];
const LOADER: [number, number] = [5230, 4];
const TEST_FOLDER = "restore-test/";
const TRIES = 3;
/** Says nothing about the copy, so the next hour tries again. Every other end is final that night. */
const PASSING = [
  "stopped_half_way",
  "not_proven_interrupted",
  "not_proven_time_limit",
  "not_proven_lock_limit",
];
/** What is known to be wrong with the copy itself. 22 and 23: data the database refuses. */
const ABOUT_THE_COPY =
  /^(22\w{3}|23\w{3}|Z_\w+|backup_\w+|not_a_homedesk_backup|wrong_passphrase_or_key|not_proven_\w+)$/;
const AT_A_LIMIT: Record<string, string> = {
  "57014": "not_proven_time_limit",
  "55P03": "not_proven_lock_limit",
};

export interface LoadTest {
  place: string;
  tables: number;
  rows: number;
  /** Links between tables that were followed, every row of them. */
  links: number;
}
interface Parts {
  databaseUrl: string;
  plainConnection?: boolean;
  store: BackupStore;
  passphrase: string;
  limits?: typeof LIMITS;
  /** For the test of a run that was stopped half-way. */
  staleMinutes?: number;
}

const temporary = (i: number) => `pg_temp.backup_load_${i}`;
/** The lines of a data file besides the rows themselves (dump.ts). */
const KNOWN_LINE =
  /^(|--.*|\\set ON_ERROR_STOP on|BEGIN;|COMMIT;|SET LOCAL \w+ = .+;|TRUNCATE \S.* CASCADE;|SELECT pg_catalog\.setval\('.+', -?\d+, '[tf]'\);)$/;

/** Reads the data file and fills one temporary table for each table in it. */
async function load(db: Client, file: AsyncIterable<Buffer>, made: string[], maxBytes: number) {
  let rest = "";
  let last = "";
  let bytes = 0;
  let held: string[] = [];
  let into: { stream: CopyStreamQuery; ended: Promise<void>; refused?: Error } | null = null;
  const send = async () => {
    if (!into || held.length === 0) return;
    if (into.refused) throw into.refused;
    const data = Buffer.from(held.join("\n") + "\n", "latin1");
    held = [];
    const { stream, ended } = into;
    // A refusal by the database ends the wait too.
    if (!stream.write(data))
      await Promise.race([new Promise((ok) => stream.once("drain", ok)), ended]);
  };
  const open = async (table: string, columns: string) => {
    const to = temporary(made.length);
    await db.query(
      `create temporary table ${to.slice("pg_temp.".length)}
         (like ${table} including all excluding identity excluding comments excluding statistics)`,
    );
    made.push(table.replaceAll('"', ""));
    const stream = db.query(copyFrom(`COPY ${to} ${columns} FROM STDIN`));
    const ended = new Promise<void>((ok, fail) => {
      stream.once("finish", ok);
      stream.on("error", (e: Error) => {
        if (into?.stream === stream) into.refused ??= e;
        fail(e);
      });
    });
    ended.catch(() => undefined);
    into = { stream, ended };
  };
  try {
    for await (const chunk of file) {
      bytes += chunk.length;
      if (bytes > maxBytes) throw new Error("not_proven_size_limit");
      // One byte is one letter here, so a line cannot be split inside a letter.
      const lines = (rest + chunk.toString("latin1")).split("\n");
      rest = lines.pop()!;
      for (const line of lines) {
        last = line;
        if (into && line !== "\\.") {
          held.push(line);
        } else if (into) {
          await send();
          const { stream, ended, refused } = into as NonNullable<typeof into>;
          if (refused) throw refused;
          stream.end();
          await ended;
          into = null;
        } else {
          const m = /^COPY (\S+) (\(.*\)) FROM stdin;$/.exec(line);
          if (m) {
            const [table, columns] = [m[1]!, m[2]!].map((x) => Buffer.from(x, "latin1").toString());
            await open(table!, columns!);
          } else if (!KNOWN_LINE.test(line)) throw new Error("backup_load_unknown_line");
        }
      }
      await send();
    }
  } catch (e) {
    const left = into as { stream: CopyStreamQuery; refused?: Error } | null;
    if (left && !left.refused) left.stream.destroy();
    throw e;
  }
  if (last !== "COMMIT;" || rest !== "") throw new Error("backup_cut_short");
}

/** Follows every link between two loaded tables. Returns how many links, and how many are broken. */
async function followLinks(db: Client, made: string[]) {
  const links = await db.query<{ child: string; parent: string; pairs: [string, string][] }>(
    `select cn.nspname || '.' || cc.relname as child, pn.nspname || '.' || pc.relname as parent,
            (select json_agg(json_build_array(quote_ident(a.attname), quote_ident(b.attname)) order by k.i)
             from unnest(c.conkey, c.confkey) with ordinality k(mine, theirs, i)
             join pg_attribute a on a.attrelid = c.conrelid and a.attnum = k.mine
             join pg_attribute b on b.attrelid = c.confrelid and b.attnum = k.theirs) as pairs
     from pg_constraint c
     join pg_class cc on cc.oid = c.conrelid join pg_namespace cn on cn.oid = cc.relnamespace
     join pg_class pc on pc.oid = c.confrelid join pg_namespace pn on pn.oid = pc.relnamespace
     where c.contype = 'f' and c.convalidated
       and cn.nspname || '.' || cc.relname = any ($1) and pn.nspname || '.' || pc.relname = any ($1)
     order by 1, c.conname`,
    [made],
  );
  let broken = 0;
  for (const l of links.rows) {
    const child = temporary(made.indexOf(l.child));
    const parent = temporary(made.indexOf(l.parent));
    const { rows } = await db.query<{ broken: boolean }>(
      `select exists (select 1 from ${child} c where ${l.pairs.map(([m]) => `c.${m} is not null`).join(" and ")}
         and not exists (select 1 from ${parent} p where ${l.pairs.map(([m, t]) => `p.${t} = c.${m}`).join(" and ")})) as broken`,
    );
    if (rows[0]!.broken) broken += 1;
  }
  return { links: links.rows.length, broken };
}

/** One by one: each dropped table gives its locks back before the next. */
async function dropLoaded(db: Client) {
  const left = await db.query<{ name: string }>(
    `select relname as name from pg_class
     where relnamespace = pg_my_temp_schema() and relkind = 'r' and relname like 'backup\\_load\\_%'`,
  );
  for (const t of left.rows) await db.query(`drop table pg_temp.${t.name}`);
}

/** Loads one night's copy into temporary tables and compares it with its own list. */
async function loadBackup(
  db: Client,
  store: BackupStore,
  keys: Keyring,
  night: string,
  expected: Record<string, number>,
  limits: typeof LIMITS,
  signal: AbortSignal,
): Promise<LoadTest> {
  const place = `${night}/data.sql.gz.hdb`;
  const made: string[] = [];
  await dropLoaded(db);
  try {
    await db.query(
      `set statement_timeout = '${limits.statement}'; set lock_timeout = '${limits.lock}'; set DateStyle = 'ISO, YMD'; set IntervalStyle = 'postgres'; set TimeZone = 'UTC'`,
    );
    const inBackups = (await listTables(db)).map((t) => t.name).sort();
    if (inBackups.join() !== Object.keys(expected).sort().join())
      throw new Error("backup_load_other_tables");
    const file = await store.open(place);
    const opened = openStream(keys, place);
    const data = addAbortSignal(signal, createGunzip());
    // Whoever fails first ends the others; the reader below then hears of it.
    file.on("error", (e) => opened.destroy(e));
    opened.on("error", (e) => data.destroy(e));
    try {
      await load(db, file.pipe(opened).pipe(data), made, limits.bytes);
    } finally {
      file.destroy();
      opened.destroy();
    }
    const counted: Record<string, number> = {};
    for (const [i, t] of made.entries())
      counted[t] = Number(
        (await db.query<{ n: string }>(`select count(*) as n from ${temporary(i)}`)).rows[0]!.n,
      );
    if (differences(counted, expected).length > 0) throw new Error("backup_load_other_rows");
    const { links, broken } = await followLinks(db, made);
    if (broken > 0) throw new Error("backup_load_broken_links");
    return {
      place: night,
      tables: made.length,
      rows: Object.values(counted).reduce((a, b) => a + b, 0),
      links,
    };
  } finally {
    await dropLoaded(db).catch(() => undefined);
    // A connection pool may keep the connection for someone else.
    await db.query("discard all").catch(() => undefined);
  }
}

/** One clock over everything, also over an answer that never comes. */
async function within<T>(seconds: number, work: (signal: AbortSignal) => Promise<T>): Promise<T> {
  const stop = new AbortController();
  const late = new Promise<never>((_ok, fail) =>
    stop.signal.addEventListener("abort", () => fail(new Error("not_proven_time_limit"))),
  );
  const clock = setTimeout(() => stop.abort(), Math.max(0, seconds * 1000));
  const job = work(stop.signal);
  job.catch(() => undefined);
  try {
    return await Promise.race([job, late]);
  } finally {
    clearTimeout(clock);
  }
}

/**
 * Loads the newest good night's copy, until that night has an answer. null when it has one.
 * Anything else that is not good is thrown, so it reaches the error reports.
 */
export async function testNewestBackup(p: Parts): Promise<LoadTest | null> {
  const limits = p.limits ?? LIMITS;
  const log = databaseClient(p.databaseUrl, p.plainConnection);
  const work = databaseClient(p.databaseUrl, p.plainConnection);
  let run: string | null = null;
  let fits = "";
  let mine = false;
  const structure = async () =>
    (
      await log.query<{ version: string }>(
        "select version from supabase_migrations.schema_migrations order by version",
      )
    ).rows
      .map((m) => m.version)
      .join();
  const end = (code: string) =>
    log.query(
      "update app.backup_runs set finished_at = clock_timestamp(), error_code = $2 where id = $1",
      [run, code],
    );
  try {
    await log.connect();
    await takeLock(log, TESTER, p.staleMinutes ?? STALE_MINUTES);
    mine = true;
    // Only the holder of the first lock loads, so a loader left now belongs to a stopped test: its
    // temporary tables and its settings end with its session.
    await endHolder(log, LOADER, 0);
    const newest = await log.query<{ place: string }>(
      "select place from app.backup_runs where ok and place like 'database/%' order by started_at desc limit 1",
    );
    const night = newest.rows[0]?.place;
    if (!night) return null;
    const place = TEST_FOLDER + night.slice("database/".length);
    await log.query(
      "update app.backup_runs set finished_at = clock_timestamp(), error_code = 'stopped_half_way' where place like $1 and finished_at is null",
      [`${TEST_FOLDER}%`],
    );
    const before = (
      await log.query<{ ok: boolean; error_code: string }>(
        "select ok, error_code from app.backup_runs where place = $1 order by started_at",
        [place],
      )
    ).rows;
    if (before.some((r) => r.ok || !PASSING.includes(r.error_code))) return null;
    // A test that was stopped could not say so itself.
    const silent = before.length >= TRIES && before.at(-1)!.error_code === "stopped_half_way";
    if (before.length >= TRIES && !silent) return null;
    run = (
      await log.query<{ id: string }>(
        "insert into app.backup_runs (place) values ($1) returning id",
        [place],
      )
    ).rows[0]!.id;
    if (silent) throw new Error("not_proven_gave_up");

    const keys = new Keyring({ passphrases: [p.passphrase] });
    const done = await within(limits.seconds, async (signal) => {
      const { migrations, tables } = await readContents(p.store, keys, night);
      fits = await structure();
      if (fits !== [...migrations].sort().join()) return null;
      await work.connect();
      await work.query("select pg_advisory_lock($1, $2)", LOADER);
      return loadBackup(work, p.store, keys, night, tables, limits, signal);
    });
    if (!done) {
      await end("not_proven_other_structure");
      // Once is normal, on a day with a change to the structure. For days it is not.
      const { rows } = await log.query<{ long: boolean }>(
        `select coalesce(max(started_at) filter (where ok), min(started_at)) < now() - interval '3 days' as long
         from app.backup_runs where place like $1`,
        [`${TEST_FOLDER}%`],
      );
      if (rows[0]!.long)
        throw new Error("Practice load of the backup is not proven: none for 3 days");
      return null;
    }
    await log.query(
      "update app.backup_runs set finished_at = clock_timestamp(), ok = true, error_code = '', table_count = $2, row_count = $3 where id = $1",
      [run, done.tables, done.rows],
    );
    return done;
  } catch (e) {
    if ((e as Error).message.startsWith("Practice load")) throw e;
    // Only codes go on: a refusal by the database can quote a row.
    const raw = (e as { code?: string }).code ?? (e as Error).message;
    const told = /^[\w.-]{1,60}$/.test(raw) ? raw : "unknown";
    let code = AT_A_LIMIT[told] ?? (ABOUT_THE_COPY.test(told) ? told : "not_proven_interrupted");
    if (run) {
      // A change to the structure during the test can look like bad data.
      if (fits && !code.startsWith("not_proven_") && (await structure().catch(() => "")) !== fits)
        code = "not_proven_interrupted";
      await end(code).catch(() => undefined);
    }
    throw new Error(
      `Practice load of the backup is not proven: ${code}${told === code ? "" : ` (${told})`}`,
    );
  } finally {
    // Also when the clock ran out while the database was still busy. Never the load of another call.
    if (mine) await endHolder(log, LOADER, 0).catch(() => undefined);
    await log
      .query(
        "select pg_advisory_unlock($1, $2) from pg_locks where pid = pg_backend_pid() and locktype = 'advisory' and classid = $1 and objid = $2",
        TESTER,
      )
      .catch(() => undefined);
    await work.end().catch(() => undefined);
    await log.end().catch(() => undefined);
  }
}
