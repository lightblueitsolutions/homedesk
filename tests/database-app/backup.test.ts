import { spawnSync } from "node:child_process";
import {
  createReadStream,
  createWriteStream,
  existsSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  rmSync,
  statSync,
  writeFileSync,
} from "node:fs";
import { mkdir } from "node:fs/promises";
import { tmpdir } from "node:os";
import { dirname, join, relative } from "node:path";
import { Readable } from "node:stream";
import { pipeline } from "node:stream/promises";
import { gunzipSync, gzipSync } from "node:zlib";
import type { SupabaseClient } from "@supabase/supabase-js";
import pg from "pg";
import { afterAll, beforeAll, describe, expect, it } from "vitest";
import type { Contents } from "@/core/backup/dump";
import { LIMITS, testNewestBackup } from "@/core/backup/load-test";
import { databaseClient, lastNight, runBackup } from "@/core/backup/run";
import { Keyring, makeSealer, openStream, practiceKeys } from "@/core/backup/seal";
import type { BackupStore } from "@/core/backup/store";
import { throwawayDatabase } from "./guard";

// Audit DATA-01 (DL-5230..5234): backs up a full database, empties it, puts the backup back with the
// real restore tool and compares every row of every table.
const url = throwawayDatabase();
const place = mkdtempSync(join(tmpdir(), "hd-backup-"));
const keys = practiceKeys();
const openers = { passphrase: "a long practice passphrase 1234", publicKeys: [keys.publicKey] };
const db = new pg.Client({ connectionString: url });
const meta = new pg.Pool({ connectionString: url, max: 1 });
const removed: string[] = [];

const store: BackupStore = {
  async save(to, data) {
    await mkdir(dirname(join(place, to)), { recursive: true });
    await pipeline(data, createWriteStream(join(place, to)));
  },
  open: async (from) => createReadStream(join(place, from)),
  list: async (folder) =>
    existsSync(join(place, folder))
      ? readdirSync(join(place, folder), { recursive: true, withFileTypes: true })
          .filter((e) => e.isFile())
          .map((e) => relative(place, join(e.parentPath, e.name)))
      : [],
  async remove(places) {
    removed.push(...places);
  },
};
const photo = Buffer.from("not really a photo \u0000\u0001 but bytes");
/** A file the database already listed: any bytes of the size it says. */
const other = async (name: string) =>
  Buffer.alloc(
    (
      await meta.query(
        "select (metadata->>'size')::int as n from storage.objects where name = $1",
        [name],
      )
    ).rows[0].n,
  );
const downloads: string[] = [];
let unreadable = "";
const files = {
  storage: {
    from: (bucket: string) => ({
      download: async (name: string) => {
        downloads.push(`${bucket}/${name}`);
        return name === unreadable
          ? { data: null, error: new Error("gone") }
          : {
              data: new Blob([name.startsWith("backup-test/") ? photo : await other(name)]),
              error: null,
            };
      },
    }),
  },
} as unknown as SupabaseClient;
const back = async (over: Partial<Parameters<typeof runBackup>[0]> = {}) =>
  (await runBackup({
    databaseUrl: url,
    plainConnection: true,
    project: "live.example.com",
    files,
    store,
    openers,
    until: Date.now() + 60_000,
    ...over,
  }))!;

const restore = (args: string[] = [], env: Record<string, string> = {}, from = place) => {
  const r = spawnSync(process.execPath, ["scripts/restore-backup.mjs", from, ...args], {
    encoding: "utf8",
    env: {
      ...process.env,
      DATABASE_URL: url,
      BACKUP_PRACTICE_PRIVATE_KEY: keys.privateKey,
      ...env,
    },
  });
  return { code: r.status, text: r.stdout + r.stderr };
};

async function open(name: string) {
  const parts: Buffer[] = [];
  await pipeline(
    createReadStream(join(place, name)),
    openStream(new Keyring({ passphrases: [openers.passphrase] }), name),
    async (s: AsyncIterable<Buffer>) => {
      for await (const c of s) parts.push(c);
    },
  );
  return Buffer.concat(parts);
}

let tables: string[] = [];
/** Every row of every table as text, in one fingerprint a table. */
async function fingerprints() {
  const out: Record<string, string> = {};
  for (const t of tables)
    out[t] = (
      await db.query(
        `select count(*) || ' ' || coalesce(md5(string_agg(x.r, e'\\n' order by x.r collate "C")), '') as f from (select t::text as r from ${t} t) x`,
      )
    ).rows[0].f;
  return out;
}

beforeAll(async () => {
  await db.connect();
  await db.query("set datestyle = 'ISO'; set timezone = 'UTC'");
  tables = (
    await db.query(
      `select format('%I.%I', schemaname, tablename) as t from pg_tables
       -- A table without a journal is a working copy, empty after a restore: the backup leaves it out too.
       where not exists (select 1 from pg_class c where c.oid = format('%I.%I', schemaname, tablename)::regclass and c.relpersistence = 'u')
         and (tableowner = 'postgres' or schemaname = 'auth') and schemaname not in ('supabase_migrations', 'pg_catalog', 'information_schema') and tablename not in ('schema_migrations', 'backup_runs', 'backup_files') order by 1`,
    )
  ).rows.map((r) => r.t);
  await db.query("delete from app.backup_runs");
  await db.query("delete from app.backup_files");
  await db.query("delete from storage.objects where name like 'backup-test/%'").catch(() => null);
  await db.query("set session_replication_role = replica");
  // Awkward text: a line break, a tab, a backslash, the end mark of a data block, other scripts.
  await db.query(
    "update public.jobs set needs_text = $1 where id = (select min(id::text)::uuid from public.jobs)",
    ["line one\nline two\t\\. \\N\n\\.\nമലയാളം 'quoted' \"double\""],
  );
  await db.query(
    `insert into storage.objects (bucket_id, name, metadata) select 'attachments', 'backup-test/' || n, jsonb_build_object('size', $1::int, 'mimetype', 'image/jpeg', 'eTag', 'a') from generate_series(1, 6) n`,
    [photo.length],
  );
  await db.query("reset session_replication_role");
});
afterAll(async () => {
  await db.query("select cron.alter_job(jobid, active := true) from cron.job").catch(() => null);
  await db.query("set session_replication_role = replica").catch(() => null);
  await db.query("delete from storage.objects where name like 'backup-test/%'").catch(() => null);
  await db.end();
  await meta.end();
  rmSync(place, { recursive: true, force: true });
});

describe("the nightly backup", () => {
  let night = "";
  let before: Record<string, string> = {};

  it("saves the database and each stored file, locked", async () => {
    before = await fingerprints();
    const done = await back();
    night = done.place;
    expect(done).toMatchObject({ ok: true, filesWaiting: 0 });
    expect(done.filesCopied).toBeGreaterThanOrEqual(6);
    // Every table the app and the sign-in service own is in it.
    expect(done.tables).toBe(tables.length + 2);
    expect(done.rows).toBeGreaterThan(1000);
    const run = (await db.query("select * from app.backup_runs")).rows;
    expect(run).toHaveLength(1);
    expect(run[0]).toMatchObject({ ok: true, error_code: "", place: night });
    expect(Number(run[0].size_bytes)).toBe(done.bytes);
    const saved = readFileSync(join(place, night, "data.sql.gz.hdb"));
    expect(saved.subarray(0, 10).toString()).toBe("HDBACKUP1\n");
    const copy = readdirSync(join(place, "files", "attachments"))[0]!;
    expect(readFileSync(join(place, "files", "attachments", copy)).includes(photo)).toBe(false);
    expect(await open(`files/attachments/${copy}`)).toEqual(photo);
  });

  it("opens with the passphrase and with the practice key, and with nothing else", () => {
    expect(restore(["--check"]).text).toContain("tables match");
    expect(
      restore(["--check"], {
        BACKUP_PRACTICE_PRIVATE_KEY: "",
        BACKUP_PASSPHRASE: openers.passphrase,
      }).code,
    ).toBe(0);
    const wrong = restore(["--check"], { BACKUP_PRACTICE_PRIVATE_KEY: practiceKeys().privateKey });
    expect(wrong.code).not.toBe(0);
    expect(wrong.text).toContain("wrong_passphrase_or_key");
  });

  it("refuses a database that is in use", async () => {
    const r = restore();
    expect(r.code).toBe(1);
    expect(r.text).toContain("in use");
    expect(await fingerprints()).toEqual(before);
  });

  it("puts every row back into an empty database", async () => {
    await db.query("set session_replication_role = replica");
    await db.query(`truncate ${[...tables, "app.backup_runs", "app.backup_files"].join(", ")}`);
    await db.query("reset session_replication_role");
    const r = restore();
    expect(r.text).toContain("tables match");
    expect(r.text).toContain("in the database");
    expect(r.code).toBe(0);
    const after = await fingerprints();
    // Set for the new project: its scheduler counts its own runs.
    expect({ ...after, "app.job_health_state": "" }).toEqual({
      ...before,
      "app.job_health_state": "",
    });
    // The scheduled jobs stay off until someone switches them on.
    expect((await db.query("select 1 from cron.job where active")).rows).toEqual([]);
  });

  it("copies a stored file only once, and keeps the copy 30 days after the original is gone", async () => {
    // The restored record is from the middle of the first run: the copies were made after it.
    await back();
    downloads.length = 0;
    await db.query("set session_replication_role = replica");
    await db.query("delete from storage.objects where name = 'backup-test/1'");
    await db.query("reset session_replication_role");
    const again = await back();
    expect(again).toMatchObject({ ok: true, filesCopied: 0 });
    expect(downloads).toEqual([]);
    const gone = await db.query("select place from app.backup_files where gone_since is not null");
    expect(gone.rows).toHaveLength(1);
    expect(removed).toEqual([]);
    await db.query(
      "update app.backup_files set gone_since = now() - interval '31 days' where gone_since is not null",
    );
    await back();
    expect(removed).toEqual([gone.rows[0].place]);
    expect(
      (await db.query("select 1 from app.backup_files where gone_since is not null")).rows,
    ).toEqual([]);
  });

  it("is not a good night while a stored file could not be copied", async () => {
    await db.query("set session_replication_role = replica");
    await db.query("update storage.objects set updated_at = now() where name = 'backup-test/2'");
    await db.query("reset session_replication_role");
    unreadable = "backup-test/2";
    expect(await back()).toMatchObject({ ok: false, filesCopied: 0, filesWaiting: 1 });
    unreadable = "";
    // Out of time counts the same, and the next night takes what is left.
    expect(await back({ until: 0 })).toMatchObject({ ok: false, filesWaiting: 1 });
    expect(await back()).toMatchObject({ ok: true, filesCopied: 1 });
  });

  it("says so when it fails, and is late after 26 hours without a good night", async () => {
    await db.query("delete from app.backup_runs");
    await db.query("update app.job_health_state set backup_expected_from = now()");
    const late = async (hours: number) =>
      (
        await db.query(
          "select job from app.jobs_late(now() + make_interval(hours => $1)) where job = 'homedesk-nightly-backup'",
          [hours],
        )
      ).rows.length;
    // Also when it never ran at all.
    expect([await late(25), await late(27)]).toEqual([0, 1]);
    const full: BackupStore = {
      ...store,
      save: async (_to, data) => {
        await data[Symbol.asyncIterator]().next();
        throw new Error("store_full");
      },
    };
    await expect(back({ store: full })).rejects.toThrow("store_full");
    const run = (await db.query("select ok, error_code, finished_at from app.backup_runs")).rows[0];
    expect(run).toMatchObject({ ok: false, error_code: "store_full" });
    expect(run.finished_at).not.toBeNull();
    expect([await late(25), await late(27)]).toEqual([0, 1]);
    await db.query(
      "update app.job_health_state set backup_expected_from = now() - interval '9 days'",
    );
    expect(await late(0)).toBe(1);
    await back();
    expect([await late(0), await late(25), await late(27)]).toEqual([0, 0, 1]);
  });

  it("ends cleanly when the connection to the store drops while reading back", async () => {
    for (const part of ["data.sql.gz.hdb", "contents.json.hdb"]) {
      const dropped: BackupStore = {
        ...store,
        open: async (from) =>
          from.endsWith(part)
            ? new Readable({
                read() {
                  setTimeout(() => this.destroy(new Error("socket_lost")), 50);
                },
              })
            : store.open(from),
      };
      await expect(back({ store: dropped })).rejects.toThrow("socket_lost");
      const run = await db.query(
        "select ok, error_code from app.backup_runs order by started_at desc limit 1",
      );
      expect(run.rows[0]).toEqual({ ok: false, error_code: "socket_lost" });
    }
    const left = await db.query(
      "select 1 from pg_locks where locktype = 'advisory' and classid = 5230",
    );
    expect(left.rows).toEqual([]);
  });

  it("copies the other files when one always fails, and says which one", async () => {
    await db.query("delete from app.backup_files where place like 'files/attachments/%'");
    let bad = "";
    const oneBad: BackupStore = {
      ...store,
      save: async (to, data) => {
        if (to.startsWith("files/") && (!bad || bad === to)) {
          bad = to;
          throw new Error("no");
        }
        await store.save(to, data);
      },
    };
    const all = (await db.query("select 1 from storage.objects where bucket_id = 'attachments'"))
      .rows.length;
    expect(await back({ store: oneBad })).toMatchObject({ filesCopied: all - 1, filesWaiting: 1 });
    expect(
      (await db.query("select first_waiting from app.backup_runs order by started_at desc limit 1"))
        .rows[0].first_waiting,
    ).toBe(bad);
    await back();
  });

  it("saves the night again when a file it lists is gone before it was copied", async () => {
    await db.query("delete from app.backup_runs");
    await db.query("set session_replication_role = replica");
    await db.query("update storage.objects set updated_at = now() where name = 'backup-test/4'");
    const since = new Date(Date.now() - 1000);
    unreadable = "backup-test/4";
    const half = await back({ tonight: since });
    expect(half).toMatchObject({ ok: false, filesWaiting: 1 });
    unreadable = "";
    await db.query("delete from storage.objects where name = 'backup-test/4'");
    await db.query("reset session_replication_role");
    await new Promise((ok) => setTimeout(ok, 1100));
    const again = await back({ tonight: since });
    expect(again).toMatchObject({ ok: true, filesWaiting: 0, tables: half.tables });
    expect(again.place).not.toBe(half.place);
  });

  it("survives a store that refuses a small file after taking all of it", async () => {
    const refused: BackupStore = {
      ...store,
      save: async (to, data) => {
        if (!to.endsWith("contents.json.hdb")) return store.save(to, data);
        await new Promise((ok) => setTimeout(ok, 300));
        throw new Error("store_said_no");
      },
    };
    const crashed: unknown[] = [];
    const note = (e: unknown) => crashed.push(e);
    process.on("uncaughtException", note);
    await expect(back({ store: refused })).rejects.toThrow("store_said_no");
    await new Promise((ok) => setTimeout(ok, 100));
    process.off("uncaughtException", note);
    expect(crashed).toEqual([]);
  });

  it("ends a run that was stopped half-way, and only that", async () => {
    const stopped = new pg.Client({ connectionString: url });
    stopped.on("error", () => undefined);
    await stopped.connect();
    await stopped.query("select pg_advisory_lock(5230, 1), pg_advisory_lock_shared(5230, 2)");
    await expect(back()).rejects.toThrow("backup_already_running");
    expect(await back({ staleMinutes: 0 })).toMatchObject({ ok: true });
    await expect(stopped.query("select 1")).rejects.toThrow();
  });

  it("copies files again when their copy is not in the store or has an old lock", async () => {
    const known = await db.query(
      "select place from app.backup_files where gone_since is null order by place",
    );
    expect(known.rows.length).toBeGreaterThan(2);
    rmSync(join(place, known.rows[0].place));
    expect(await back()).toMatchObject({ ok: true, filesCopied: 1 });
    // A new passphrase: every file is copied again, and older nights ask for the old one too.
    const changed = { passphrase: "a second practice passphrase" };
    expect(await back({ openers: changed })).toMatchObject({ filesCopied: known.rows.length });
    const old = { BACKUP_PRACTICE_PRIVATE_KEY: "", BACKUP_PASSPHRASE: changed.passphrase };
    expect(restore(["--at", night, "--check"], old).text).toContain("wrong_passphrase_or_key");
    expect(
      restore(["--at", night, "--check"], { ...old, BACKUP_OLD_PASSPHRASE: openers.passphrase })
        .code,
    ).toBe(0);
    // Pasted with a line break at the end, it is still the same passphrase.
    expect(
      restore(["--check"], { ...old, BACKUP_PASSPHRASE: `${changed.passphrase}\n` }).code,
    ).toBe(0);
    await back();
  });

  it("never puts files over the project they came from", () => {
    const r = restore(["--files"], {
      NEXT_PUBLIC_SUPABASE_URL: "https://live.example.com",
      SUPABASE_SECRET_KEY: "x",
    });
    expect(r.code).toBe(1);
    expect(r.text).toContain("Files only go into a new project");
  });

  it("is done once a night, and tried again until it is good", async () => {
    await db.query("delete from app.backup_runs");
    const since = new Date(Date.now() - 60_000);
    unreadable = "backup-test/3";
    await db.query("delete from app.backup_files where place like 'files/attachments/%'");
    const half = await back({ tonight: since });
    expect(half).toMatchObject({ ok: false, filesWaiting: 1 });
    expect(
      (await db.query("select first_waiting from app.backup_runs")).rows[0].first_waiting,
    ).toMatch(/^files\/attachments\/[0-9a-f-]{36}\.[0-9a-f]{32}\.hdb$/);
    unreadable = "";
    // The database of that night is not saved a second time.
    expect(await back({ tonight: since })).toMatchObject({
      ok: true,
      place: half.place,
      tables: 0,
      filesCopied: 1,
    });
    expect(await back({ tonight: since })).toBeNull();
    expect(await back({ tonight: new Date(Date.now() + 1000) })).toMatchObject({ ok: true });
    expect(lastNight(new Date("2027-01-02T20:30:00Z")).toISOString()).toBe(
      "2027-01-02T20:30:00.000Z",
    );
    expect(lastNight(new Date("2027-01-01T20:29:59Z")).toISOString()).toBe(
      "2026-12-31T20:30:00.000Z",
    );
  });

  it("is not good when the saved copy cannot be opened or holds something else", async () => {
    const spoiled = (change: (b: Buffer) => Buffer): BackupStore => ({
      ...store,
      open: async (from) => Readable.from([change(readFileSync(join(place, from)))]),
    });
    await expect(back({ store: spoiled((b) => b.subarray(0, -1)) })).rejects.toThrow(
      "backup_cut_short",
    );
    await expect(back({ store: spoiled(() => Buffer.from("something else")) })).rejects.toThrow(
      "not_a_homedesk_backup",
    );
  });

  it("does not run twice at once", async () => {
    const both = await Promise.allSettled([back(), back()]);
    const refused = both.filter((b) => b.status === "rejected");
    expect(refused).toHaveLength(1);
    expect(String(refused[0]!.reason)).toContain("backup_already_running");
  });

  it("cannot be read by a signed-in person", async () => {
    const r = await db.query(
      `select count(*)::int as n from (values ('anon'), ('authenticated'), ('service_role')) r(n) cross join (values ('app.backup_runs'), ('app.backup_files')) t(n)
       where has_table_privilege(r.n, t.n, 'select, insert, update, delete')`,
    );
    expect(r.rows[0].n).toBe(0);
  });

  it("notices a changed or shortened file and keeps nothing of it", () => {
    const f = join(place, night, "data.sql.gz.hdb");
    const good = readFileSync(f);
    const bad = Buffer.from(good);
    bad[bad.length - 200]! ^= 1;
    writeFileSync(f, bad);
    expect(restore(["--at", night, "--check"]).text).toContain("backup_damaged");
    writeFileSync(f, good.subarray(0, statSync(f).size - 5));
    expect(restore(["--at", night, "--check"]).text).toContain("backup_cut_short");
    writeFileSync(f, good);
    expect(restore(["--at", night, "--check"]).code).toBe(0);
  });

  it("insists on the database company's certificate", () => {
    const c = databaseClient(
      "postgresql://u:p@db.example.com/x?sslmode=no-verify&ssl=0",
    ) as unknown as {
      connectionParameters: { ssl: { ca: string[]; rejectUnauthorized: boolean } };
    };
    expect(c.connectionParameters.ssl.rejectUnauthorized).toBe(true);
    expect(c.connectionParameters.ssl.ca).toHaveLength(2);
    expect(existsSync(place)).toBe(true);
  });
});

describe("the practice load of each night's copy (DL-5269)", () => {
  let night = "";
  const practice = (over: Partial<Parameters<typeof testNewestBackup>[0]> = {}) =>
    testNewestBackup({
      databaseUrl: url,
      plainConnection: true,
      store,
      passphrase: openers.passphrase,
      ...over,
    });
  // Not with db: one test keeps a transaction open there.
  const again = () => meta.query("delete from app.backup_runs where place like 'restore-test/%'");
  const failure = (over: Parameters<typeof practice>[0]) =>
    practice(over).then(
      () => "it passed",
      (e: Error) => e.message,
    );
  const results = async () =>
    (
      await db.query(
        "select ok, error_code, finished_at is not null as ended from app.backup_runs where place like 'restore-test/%' order by started_at",
      )
    ).rows;
  /** The same night with other data in it, locked as the real one. */
  async function changed(change: (data: string, list: Contents) => string): Promise<BackupStore> {
    const list = JSON.parse((await open(`${night}/contents.json.hdb`)).toString()) as Contents;
    const text = gunzipSync(await open(`${night}/data.sql.gz.hdb`)).toString("latin1");
    const data = change(text, list);
    expect(data).not.toBe(text);
    const sealer = await makeSealer(openers);
    const files: Record<string, Buffer> = {
      [`${night}/contents.json.hdb`]: Buffer.from(JSON.stringify(list)),
      [`${night}/data.sql.gz.hdb`]: gzipSync(Buffer.from(data, "latin1")),
    };
    return {
      ...store,
      open: async (from) => Readable.from([files[from]!]).pipe(sealer.seal(from)),
    };
  }
  /** The lines of one table in the data file, for a test that spoils them. */
  const edit = (data: string, table: string, rows: (lines: string[]) => string[]) => {
    const start = data.indexOf("\n", data.indexOf(`\nCOPY ${table} (`) + 1) + 1;
    const end = data.indexOf("\\.\n", start);
    const lines = rows(data.slice(start, end).split("\n").slice(0, -1));
    return data.slice(0, start) + lines.map((l) => `${l}\n`).join("") + data.slice(end);
  };

  beforeAll(async () => {
    await db.query("delete from app.backup_runs");
    night = (await back()).place;
  });

  it("loads every table, follows every link, and touches no real row", async () => {
    const before = await fingerprints();
    const list = JSON.parse((await open(`${night}/contents.json.hdb`)).toString()) as Contents;
    const done = (await practice())!;
    expect(done.place).toBe(night);
    expect(done.tables).toBe(Object.keys(list.tables).length);
    expect(done.rows).toBe(Object.values(list.tables).reduce((a, b) => a + b, 0));
    expect(done.links).toBeGreaterThan(500);
    expect(await fingerprints()).toEqual(before);
    const run = await db.query(
      "select ok, error_code, table_count, row_count::int from app.backup_runs where place = $1",
      [`restore-test/${night.slice("database/".length)}`],
    );
    expect(run.rows).toEqual([
      { ok: true, error_code: "", table_count: done.tables, row_count: done.rows },
    ]);
    const left = await db.query(
      `select relname from pg_class where relname like 'backup\\_load\\_%'
       union all select classid::text from pg_locks where locktype = 'advisory' and classid = 5230`,
    );
    expect(left.rows).toEqual([]);
    // Once for each night, and the backup itself does not take it for a good night.
    expect(await practice()).toBeNull();
    const later = new Date(Date.now() - 1);
    await db.query(
      "update app.backup_runs set started_at = started_at - interval '1 day' where place = $1",
      [night],
    );
    expect(await back({ tonight: new Date(later.getTime() - 3_600_000) })).not.toBeNull();
    night = (
      await db.query(
        "select place from app.backup_runs where place like 'database/%' order by started_at desc limit 1",
      )
    ).rows[0].place;
  });

  it("is never good when a row is missing, broken or points to nothing", async () => {
    const jobs = (list: Contents, by: number) => (list.tables["public.jobs"]! += by);
    const cases: [string, BackupStore][] = [
      ["backup_load_other_rows", await changed((d) => edit(d, "public.jobs", (l) => l.slice(1)))],
      // Twice the same order.
      [
        "23505",
        await changed((d, list) => {
          jobs(list, 1);
          return edit(d, "public.jobs", (l) => [...l, l[0]!]);
        }),
      ],
      // A row that lost its last columns.
      [
        "22P04",
        await changed((d) =>
          edit(d, "public.jobs", ([first, ...l]) => [
            first!.split("\t").slice(0, 3).join("\t"),
            ...l,
          ]),
        ),
      ],
      // The company's own row is gone and the list agrees: only its links tell.
      [
        "backup_load_broken_links",
        await changed((d, list) => {
          list.tables["public.tenants"]! -= 1;
          return edit(d, "public.tenants", (l) => l.slice(1));
        }),
      ],
      ["backup_cut_short", await changed((d) => d.slice(0, -"COMMIT;\n".length))],
      // A value that the table's own rule forbids.
      [
        "23514",
        await changed((d) => {
          const columns = /\nCOPY public\.jobs \((.*)\) FROM/.exec(d)![1]!.split(", ");
          const at = columns.indexOf('"is_pending_lead"');
          return edit(d, "public.jobs", ([first, ...l]) => {
            const row = first!.split("\t");
            row[at] = row[at] === "t" ? "f" : "t";
            return [row.join("\t"), ...l];
          });
        }),
      ],
      // A real restore would stop at it.
      ["backup_load_unknown_line", await changed((d) => d.replace("\nTRUNCATE ", "\nTRUNKATE "))],
      // A table that was never saved.
      [
        "backup_load_other_tables",
        await changed((d, list) => {
          delete list.tables["app.backup_files"];
          return `-- \n${d}`;
        }),
      ],
    ];
    for (const [code, spoiled] of cases) {
      await again();
      // The whole message: nothing of the row may be in it.
      expect(await failure({ store: spoiled })).toBe(
        `Practice load of the backup is not proven: ${code}`,
      );
      expect(await results()).toEqual([{ ok: false, error_code: code, ended: true }]);
      // Reported once, not every hour.
      expect(await practice()).toBeNull();
    }
    const left = await db.query(
      "select relname from pg_class where relname like 'backup\\_load\\_%'",
    );
    expect(left.rows).toEqual([]);
  });

  it("stops at a limit of time, size or waiting, and then says not proven", async () => {
    const at = async (code: string, limits: Partial<typeof LIMITS>) => {
      await again();
      await expect(practice({ limits: { ...LIMITS, ...limits } })).rejects.toThrow(
        `is not proven: ${code}`,
      );
      expect(await results()).toEqual([{ ok: false, error_code: code, ended: true }]);
    };
    await at("not_proven_time_limit", { seconds: -1 });
    await at("not_proven_time_limit", { statement: "1ms" });
    await at("not_proven_size_limit", { bytes: 1000 });
    await db.query("begin; lock table public.jobs in access exclusive mode");
    try {
      // The results are read with the same connection that holds the lock.
      await at("not_proven_lock_limit", { lock: "200ms" });
    } finally {
      await db.query("rollback");
    }
  });

  const unproven = [{ ok: false, error_code: "not_proven_interrupted", ended: true }];

  it("tries again after a fault that says nothing about the copy, three times at most", async () => {
    const half = (end: (s: Readable) => void): BackupStore => ({
      ...store,
      open: async (from) => {
        if (!from.endsWith("data.sql.gz.hdb")) return store.open(from);
        const start = readFileSync(join(place, from)).subarray(0, 50_000);
        let sent = false;
        return new Readable({
          read() {
            if (!sent) this.push(start);
            else end(this);
            sent = true;
          },
        });
      },
    });
    const lost = half((r) => setTimeout(() => r.destroy(new Error("socket_lost")), 50));
    await again();
    expect(await failure({ store: lost })).toBe(
      "Practice load of the backup is not proven: not_proven_interrupted (socket_lost)",
    );
    expect(await results()).toEqual(unproven);
    expect(await practice()).toMatchObject({ place: night });

    // The database ends the connection in the middle.
    await again();
    const ended = half(() =>
      meta
        .query(
          "select pg_terminate_backend(pid) from pg_locks where locktype = 'advisory' and classid = 5230 and objid = 4",
        )
        .catch(() => undefined),
    );
    expect(await failure({ store: ended, limits: { ...LIMITS, seconds: 5 } })).toMatch(
      /not_proven_(interrupted|time_limit)/,
    );
    expect(await practice()).toMatchObject({ place: night });

    await again();
    for (let i = 0; i < 3; i++) expect(await failure({ store: lost })).toContain("socket_lost");
    expect(await practice()).toBeNull();
  });

  it("does not wait for ever for a store that stopped answering", async () => {
    const silent: BackupStore = { ...store, open: async () => new Readable({ read() {} }) };
    const noAnswer: BackupStore = { ...store, open: () => new Promise(() => undefined) };
    const inData: BackupStore = {
      ...store,
      open: (from) => (from.includes("contents") ? store.open(from) : silent.open(from)),
    };
    await again();
    for (const s of [silent, noAnswer, inData]) {
      const from = Date.now();
      expect(await failure({ store: s, limits: { ...LIMITS, seconds: 1 } })).toBe(
        "Practice load of the backup is not proven: not_proven_time_limit",
      );
      expect(Date.now() - from).toBeLessThan(5_000);
    }
    const left = await db.query(
      "select 1 from pg_locks where locktype = 'advisory' and classid = 5230",
    );
    expect(left.rows).toEqual([]);
  });

  it("is not disturbed by a second call", async () => {
    await again();
    let second = "";
    const calls: BackupStore = {
      ...store,
      open: async (from) => {
        // While the first one loads.
        if (from.endsWith("data.sql.gz.hdb")) second ||= await failure({});
        return store.open(from);
      },
    };
    expect(await practice({ store: calls })).toMatchObject({ place: night });
    expect(second).toContain("backup_already_running");
    expect(await results()).toEqual([{ ok: true, error_code: "", ended: true }]);
  });

  it("is final when the copy cannot be opened", async () => {
    const list = readFileSync(join(place, night, "contents.json.hdb"));
    list[list.length - 20]! ^= 1;
    const damaged: BackupStore = {
      ...store,
      open: async (from) => (from.includes("contents") ? Readable.from([list]) : store.open(from)),
    };
    for (const [code, over] of [
      ["backup_damaged", { store: damaged }],
      ["wrong_passphrase_or_key", { passphrase: "another long passphrase 1234" }],
    ] as const) {
      await again();
      expect(await failure(over)).toBe(`Practice load of the backup is not proven: ${code}`);
      expect(await results()).toEqual([{ ok: false, error_code: code, ended: true }]);
      expect(await practice()).toBeNull();
    }
  });

  it("is not kept away by what a stopped run left behind", async () => {
    await again();
    const old = [3, 4].map(() => new pg.Client({ connectionString: url }));
    for (const [i, c] of old.entries()) {
      c.on("error", () => undefined);
      await c.connect();
      await c.query("select pg_advisory_lock(5230, $1)", [i + 3]);
    }
    // Not silently: someone else is at work, or seems to be.
    expect(await failure({})).toContain("backup_already_running");
    expect(await practice({ staleMinutes: 0 })).toMatchObject({ place: night });
    for (const c of old) await expect(c.query("select 1")).rejects.toThrow();

    // Stopped three times: that is said once, and then no more that night.
    await again();
    const stopped = () =>
      meta.query("insert into app.backup_runs (place) values ($1)", [
        `restore-test/${night.slice("database/".length)}`,
      ]);
    await stopped();
    // The nightly backup leaves the line of a practice load alone.
    const same = await back();
    await meta.query("delete from app.backup_runs where place = $1", [same.place]);
    expect(await results()).toEqual([{ ok: false, error_code: "", ended: false }]);
    expect(await practice()).toMatchObject({ place: night });
    await again();
    for (let i = 0; i < 3; i++) await stopped();
    expect(await failure({})).toContain("not_proven_gave_up");
    expect(await practice()).toBeNull();
  });

  it("waits for the next night when the structure changed, and says so after 3 days", async () => {
    await again();
    await db.query(
      "insert into supabase_migrations.schema_migrations (version) values ('29990101000000')",
    );
    try {
      const other = [{ ok: false, error_code: "not_proven_other_structure", ended: true }];
      expect(await practice()).toBeNull();
      expect(await results()).toEqual(other);
      expect(await practice()).toBeNull();
      await db.query(
        "update app.backup_runs set place = 'restore-test/before', started_at = now() - interval '4 days' where place like 'restore-test/%'",
      );
      expect(await failure({})).toContain("none for 3 days");
      expect(await practice()).toBeNull();
    } finally {
      await db.query(
        "delete from supabase_migrations.schema_migrations where version = '29990101000000'",
      );
    }
  });
});
