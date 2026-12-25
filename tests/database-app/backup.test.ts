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
import { dirname, join } from "node:path";
import { Readable } from "node:stream";
import { pipeline } from "node:stream/promises";
import type { SupabaseClient } from "@supabase/supabase-js";
import pg from "pg";
import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { databaseClient, lastNight, runBackup } from "@/core/backup/run";
import { openStream, practiceKeys } from "@/core/backup/seal";
import type { BackupStore } from "@/core/backup/store";
import { throwawayDatabase } from "./guard";

// Audit DATA-01 (DL-5230..5234): backs up a full database, empties it, puts the backup back with the
// real restore tool and compares every row of every table.
const url = throwawayDatabase();
const place = mkdtempSync(join(tmpdir(), "hd-backup-"));
const keys = practiceKeys();
const openers = { passphrase: "a long practice passphrase 1234", publicKeys: [keys.publicKey] };
const db = new pg.Client({ connectionString: url });
const removed: string[] = [];

const store: BackupStore = {
  async save(to, data) {
    await mkdir(dirname(join(place, to)), { recursive: true });
    await pipeline(data, createWriteStream(join(place, to)));
  },
  open: async (from) => createReadStream(join(place, from)),
  async remove(places) {
    removed.push(...places);
  },
};
const photo = Buffer.from("not really a photo \u0000\u0001 but bytes");
const downloads: string[] = [];
let unreadable = "";
const files = {
  storage: {
    from: (bucket: string) => ({
      download: async (name: string) => {
        downloads.push(`${bucket}/${name}`);
        return name === unreadable
          ? { data: null, error: new Error("gone") }
          : { data: new Blob([photo]), error: null };
      },
    }),
  },
} as unknown as SupabaseClient;
const back = async (over: Partial<Parameters<typeof runBackup>[0]> = {}) =>
  (await runBackup({
    databaseUrl: url,
    plainConnection: true,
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
    openStream({ passphrase: openers.passphrase }),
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
       where (tableowner = 'postgres' or schemaname = 'auth') and schemaname <> 'supabase_migrations' and tablename not in ('schema_migrations', 'backup_runs', 'backup_files') order by 1`,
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
    `insert into storage.objects (bucket_id, name, metadata) select 'attachments', 'backup-test/' || n, '{"size": 20, "mimetype": "image/jpeg", "eTag": "a"}' from generate_series(1, 6) n`,
  );
  await db.query("reset session_replication_role");
});
afterAll(async () => {
  await db.query("set session_replication_role = replica").catch(() => null);
  await db.query("delete from storage.objects where name like 'backup-test/%'").catch(() => null);
  await db.end();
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
    expect(await fingerprints()).toEqual(before);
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
    const late = async (hours: number) =>
      (
        await db.query(
          "select job from app.jobs_late(now() + make_interval(hours => $1)) where job = 'homedesk-nightly-backup'",
          [hours],
        )
      ).rows.length;
    expect(await late(1000)).toBe(0);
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
    await back();
    expect([await late(25), await late(27)]).toEqual([0, 1]);
  });

  it("is done once a night, and tried again until it is good", async () => {
    await db.query("delete from app.backup_runs");
    const since = new Date(Date.now() - 60_000);
    unreadable = "backup-test/3";
    await db.query("delete from app.backup_files where place like 'files/attachments/%'");
    expect(await back({ notIfSince: since })).toMatchObject({ ok: false });
    unreadable = "";
    expect(await back({ notIfSince: since })).toMatchObject({ ok: true });
    expect(await back({ notIfSince: since })).toBeNull();
    expect(await back({ notIfSince: new Date(Date.now() + 1000) })).toMatchObject({ ok: true });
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
    await db.query("select pg_advisory_lock(hashtextextended('homedesk-nightly-backup', 0))");
    await expect(back()).rejects.toThrow("backup_already_running");
    await db.query("select pg_advisory_unlock(hashtextextended('homedesk-nightly-backup', 0))");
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
