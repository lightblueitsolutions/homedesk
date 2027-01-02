import "server-only";
// Each night the copy that was just saved is really loaded (DL-5269): into temporary tables, which only this
// one connection can see and which end with it. They are made after the real tables, with the same
// columns, required fields, checks and unique values, so data that could not be put back is found
// now and not on the day it is needed. No real table is written to.
import { createGunzip } from "node:zlib";
import type { Client } from "pg";
import { from as copyFrom, type CopyStreamQuery } from "pg-copy-streams";
import { differences } from "./count";
import { databaseClient } from "./run";
import { Keyring, openStream } from "./seal";
import type { BackupStore } from "./store";
import { readContents } from "./contents";

/** So that the live database never feels it. Whoever meets a limit says "not proven", never "good". */
export const LIMITS = { seconds: 180, statement: "30s", lock: "2s", bytes: 512 * 1024 * 1024 };
const LOCK: [number, number] = [5230, 3];
export const TEST_FOLDER = "restore-test/";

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
}

/** Called for each piece of work: stops it at a limit of time or size. */
type Check = (bytes?: number) => void;
function limited({ seconds, bytes }: typeof LIMITS): Check {
  const end = Date.now() + seconds * 1000;
  let seen = 0;
  return (more = 0) => {
    seen += more;
    if (seen > bytes) throw new Error("not_proven_size_limit");
    if (Date.now() > end) throw new Error("not_proven_time_limit");
  };
}
/** What the database says when it met the limit for one statement or for waiting on a lock. */
const AT_A_LIMIT: Record<string, string> = {
  "57014": "not_proven_time_limit",
  "55P03": "not_proven_lock_limit",
};
const codeOf = (e: unknown) => {
  const code = (e as { code?: string }).code ?? (e as Error).message;
  return AT_A_LIMIT[code] ?? (/^[\w.-]{1,60}$/.test(code) ? code : "failed");
};

const temporary = (i: number) => `pg_temp.backup_load_${i}`;

/** Reads the data file and fills one temporary table for each table in it. */
async function load(db: Client, file: AsyncIterable<Buffer>, made: string[], check: Check) {
  let rest = "";
  let last = "";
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
      check(chunk.length);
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
          }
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
async function followLinks(db: Client, made: string[], check: Check) {
  const links = await db.query<{
    child: string;
    parent: string;
    pairs: [string, string][];
  }>(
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
    check();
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
export async function loadBackup(
  db: Client,
  store: BackupStore,
  keys: Keyring,
  night: string,
  limits = LIMITS,
): Promise<LoadTest> {
  const check = limited(limits);
  const contents = await readContents(store, keys, night);
  const place = `${night}/data.sql.gz.hdb`;
  const made: string[] = [];
  await dropLoaded(db);
  try {
    await db.query(
      `set statement_timeout = '${limits.statement}'; set lock_timeout = '${limits.lock}'; set DateStyle = 'ISO, YMD'; set IntervalStyle = 'postgres'; set TimeZone = 'UTC'`,
    );
    const opened = openStream(keys, place);
    const data = createGunzip();
    const file = await store.open(place);
    // Whoever fails first ends the others; the reader below then hears of it.
    file.on("error", (e) => opened.destroy(e));
    opened.on("error", (e) => data.destroy(e));
    try {
      await load(db, file.pipe(opened).pipe(data), made, check);
    } finally {
      file.destroy();
      opened.destroy();
    }
    const counted: Record<string, number> = {};
    for (const [i, t] of made.entries()) {
      check();
      counted[t] = Number(
        (await db.query<{ n: string }>(`select count(*) as n from ${temporary(i)}`)).rows[0]!.n,
      );
    }
    if (differences(counted, contents.tables).length > 0) throw new Error("backup_load_other_rows");
    const { links, broken } = await followLinks(db, made, check);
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

/**
 * Once for each good night. null when that was done, or when the structure changed since the copy
 * (the next night fits again). A test that was stopped half-way is tried once more.
 */
export async function testNewestBackup(p: Parts): Promise<LoadTest | null> {
  const log = databaseClient(p.databaseUrl, p.plainConnection);
  const work = databaseClient(p.databaseUrl, p.plainConnection);
  let run: string | null = null;
  try {
    await log.connect();
    const mine = await log.query<{ mine: boolean }>(
      "select pg_try_advisory_lock($1, $2) as mine",
      LOCK,
    );
    if (!mine.rows[0]!.mine) return null;
    const newest = await log.query<{ place: string }>(
      "select place from app.backup_runs where ok and place like 'database/%' order by started_at desc limit 1",
    );
    const night = newest.rows[0]?.place;
    if (!night) return null;
    const place = TEST_FOLDER + night.slice("database/".length);
    // Only the holder of the lock writes these, so one without an end was stopped.
    await log.query(
      "update app.backup_runs set finished_at = clock_timestamp(), error_code = 'stopped_half_way' where place = $1 and finished_at is null",
      [place],
    );
    const before = await log.query<{ ok: boolean; error_code: string }>(
      "select ok, error_code from app.backup_runs where place = $1",
      [place],
    );
    if (before.rows.some((r) => r.error_code !== "stopped_half_way")) return null;
    const stoppedTwice = before.rows.length > 1;
    const keys = new Keyring({ passphrases: [p.passphrase] });
    const { migrations } = await readContents(p.store, keys, night);
    const now = await log.query<{ version: string }>(
      "select version from supabase_migrations.schema_migrations order by version",
    );
    if (now.rows.map((m) => m.version).join() !== [...migrations].sort().join()) return null;
    run = (
      await log.query<{ id: string }>(
        "insert into app.backup_runs (place) values ($1) returning id",
        [place],
      )
    ).rows[0]!.id;
    if (stoppedTwice) throw new Error("not_proven_stopped_twice");
    await work.connect();
    const done = await loadBackup(work, p.store, keys, night, p.limits);
    await log.query(
      "update app.backup_runs set finished_at = clock_timestamp(), ok = true, table_count = $2, row_count = $3 where id = $1",
      [run, done.tables, done.rows],
    );
    return done;
  } catch (e) {
    const code = codeOf(e);
    if (run)
      await log
        .query(
          "update app.backup_runs set finished_at = clock_timestamp(), error_code = $2 where id = $1",
          [run, code],
        )
        .catch(() => undefined);
    // Only the code: a refusal by the database can quote a row.
    throw new Error(`Practice load of the backup is not proven: ${code}`);
  } finally {
    await log
      .query(
        "select pg_advisory_unlock($1, $2) from pg_locks where pid = pg_backend_pid() and locktype = 'advisory' and classid = $1 and objid = $2",
        LOCK,
      )
      .catch(() => undefined);
    await work.end().catch(() => undefined);
    await log.end().catch(() => undefined);
  }
}
