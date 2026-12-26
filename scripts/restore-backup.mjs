// Puts a nightly backup into an EMPTY HomeDesk database (docs/runbook.md, "Restore a backup",
// DL-5234). It refuses a database that already holds a company or an account, so it cannot
// overwrite the live one. Needs psql and Node 22.18 or newer.
//
//   node scripts/restore-backup.mjs <backup> --check
//   DATABASE_URL=... node scripts/restore-backup.mjs <backup>
//   node scripts/restore-backup.mjs <backup> --files        (after the database is loaded)
//
// <backup> is a folder on this computer that holds the copies, or "store" to read them from the
// private store (BLOB_READ_WRITE_TOKEN). --at database/2027-01-31T20-30-00Z picks a night; without
// it the newest finished one is used. --files puts only the stored photos and papers back (needs
// NEXT_PUBLIC_SUPABASE_URL and SUPABASE_SECRET_KEY of the new project).
//
// The passphrase is asked for on screen and not shown; when some parts were locked with an older one
// it asks for that too. Without a screen: BACKUP_PASSPHRASE and BACKUP_OLD_PASSPHRASE. For a
// practice restore set BACKUP_PRACTICE_PRIVATE_KEY instead. None is ever written anywhere.
import { spawn } from "node:child_process";
import { createReadStream, existsSync, mkdtempSync, readdirSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { Readable, Writable } from "node:stream";
import { pipeline } from "node:stream/promises";
import { parseArgs } from "node:util";
import { createGunzip } from "node:zlib";
import pg from "pg";
import { DATABASE_ROOTS } from "../src/core/backup/ca.ts";
import { countRows } from "../src/core/backup/count.ts";
import { Keyring, openStream } from "../src/core/backup/seal.ts";

const { values: opt, positionals } = parseArgs({
  allowPositionals: true,
  options: {
    at: { type: "string" },
    check: { type: "boolean", default: false },
    files: { type: "boolean", default: false },
  },
});
const stop = (why) => {
  console.error(`STOPPED: ${why}`);
  process.exit(1);
};
const from = positionals[0];
if (!from) stop("say where the backup is: a folder, or the word store");

async function source() {
  if (from !== "store")
    return {
      nights: async () =>
        existsSync(join(from, "database"))
          ? readdirSync(join(from, "database"))
              .filter((n) => existsSync(join(from, "database", n, "contents.json.hdb")))
              .map((n) => `database/${n}`)
          : [],
      open: async (place) => createReadStream(join(from, place)),
    };
  const { get, list } = await import("@vercel/blob");
  if (!process.env.BLOB_READ_WRITE_TOKEN) stop("BLOB_READ_WRITE_TOKEN is not set");
  return {
    async nights() {
      const found = [];
      let cursor;
      do {
        const page = await list({ prefix: "database/", cursor });
        for (const b of page.blobs)
          if (b.pathname.endsWith("/contents.json.hdb"))
            found.push(b.pathname.slice(0, -"/contents.json.hdb".length));
        cursor = page.hasMore ? page.cursor : undefined;
      } while (cursor);
      return found;
    },
    async open(place) {
      const got = await get(place, { access: "private", useCache: false });
      if (!got?.stream) throw new Error(`missing from the store: ${place}`);
      return Readable.fromWeb(got.stream);
    },
  };
}

async function ask(question) {
  if (!process.stdin.isTTY) stop("no passphrase: run this in a terminal, or set BACKUP_PASSPHRASE");
  process.stdout.write(question);
  const quiet = new Writable({ write: (_c, _e, done) => done() });
  const rl = createInterface({ input: process.stdin, output: quiet, terminal: true });
  const answer = await new Promise((ok) => rl.question("", ok));
  rl.close();
  process.stdout.write("\n");
  return answer;
}

const src = await source();
const { BACKUP_PASSPHRASE, BACKUP_OLD_PASSPHRASE, BACKUP_PRACTICE_PRIVATE_KEY } = process.env;
const given = { passphrases: [], privateKeys: [] };
if (BACKUP_PRACTICE_PRIVATE_KEY) given.privateKeys.push(BACKUP_PRACTICE_PRIVATE_KEY);
for (const p of [BACKUP_PASSPHRASE, BACKUP_OLD_PASSPHRASE]) if (p) given.passphrases.push(p);
if (given.privateKeys.length + given.passphrases.length === 0)
  given.passphrases.push(await ask("Backup passphrase: "));
const keys = new Keyring(given);

/** Runs `work`; when a part needs another passphrase and someone is there, asks for it. */
async function withKeys(work) {
  for (;;)
    try {
      return await work();
    } catch (e) {
      if (e.message !== "wrong_passphrase_or_key" || !process.stdin.isTTY) throw e;
      const another = await ask(
        "That does not open this part. Another passphrase, or Enter to skip: ",
      );
      if (!another) throw e;
      keys.passphrases.push(another);
    }
}
const read = (place) =>
  withKeys(async () => {
    const parts = [];
    await pipeline(await src.open(place), openStream(keys, place), async (s) => {
      for await (const c of s) parts.push(c);
    });
    return Buffer.concat(parts);
  });

const night = opt.at ?? (await src.nights()).sort().at(-1);
if (!night) stop("no finished backup found there");
const contents = JSON.parse((await read(`${night}/contents.json.hdb`)).toString());
const tables = Object.entries(contents.tables);
const total = tables.reduce((a, [, n]) => a + n, 0);
console.log(
  `Backup ${night}, taken ${contents.taken_at}: ${tables.length} tables, ${total} rows, ${contents.files.length} stored files.`,
);

function compare(found, where) {
  const wrong = tables.filter(([t, n]) => found[t] !== n);
  for (const [t, n] of wrong) console.error(`  ${t}: backup ${n}, ${where} ${found[t] ?? "none"}`);
  if (wrong.length > 0) stop(`${wrong.length} tables do not match`);
  console.log(
    `All ${tables.length} tables match: ${total} rows in the backup and in the ${where}.`,
  );
}

if (opt.files) {
  const address = process.env.NEXT_PUBLIC_SUPABASE_URL;
  if (!address || !process.env.SUPABASE_SECRET_KEY)
    stop("NEXT_PUBLIC_SUPABASE_URL and SUPABASE_SECRET_KEY of the new project are not set");
  if (new URL(address).host === contents.project)
    stop("that is the project the backup was taken from. Files only go into a new project.");
  const { createClient } = await import("@supabase/supabase-js");
  const to = createClient(address, process.env.SUPABASE_SECRET_KEY, {
    auth: { persistSession: false },
  });
  const done = { put: 0, there: 0, bad: 0 };
  for (const f of contents.files) {
    try {
      const body = await read(`files/${f.bucket}/${f.id}.${f.version}.hdb`);
      // Never over a file that is already there.
      const { error } = await to.storage
        .from(f.bucket)
        .upload(f.name, body, { contentType: f.type ?? undefined, upsert: false });
      if (error && !/exists/i.test(error.message)) throw error;
      done[error ? "there" : "put"] += 1;
    } catch (e) {
      done.bad += 1;
      console.error(`  not put back: ${f.bucket} ${f.id} (${e.message})`);
    }
  }
  console.log(
    `Stored files: ${done.put} put back, ${done.there} already there, ${done.bad} not put back, of ${contents.files.length}.`,
  );
  process.exit(done.bad ? 1 : 0);
}

const dataPlace = `${night}/data.sql.gz.hdb`;
compare(await withKeys(async () => countRows(await src.open(dataPlace), keys, dataPlace)), "file");
if (opt.check) process.exit(0);

const url = process.env.DATABASE_URL;
if (!url) stop("DATABASE_URL is not set");
const at = new URL(url);
const here = ["127.0.0.1", "localhost", "[::1]"].includes(at.hostname);
for (const k of [...at.searchParams.keys()]) if (k.startsWith("ssl")) at.searchParams.delete(k);
const db = new pg.Client({
  connectionString: at.toString(),
  ssl: here ? false : { ca: DATABASE_ROOTS },
});
await db.connect();
const used = await db.query(
  "select (select count(*) from public.tenants)::int as companies, (select count(*) from auth.users)::int as accounts",
);
const { companies, accounts } = used.rows[0];
if (companies || accounts)
  stop(`that database is in use (${companies} companies, ${accounts} accounts). Use an empty one.`);
const has = await db.query("select version from supabase_migrations.schema_migrations");
const there = new Set(has.rows.map((r) => r.version));
const missing = contents.migrations.filter((m) => !there.delete(m));
if (missing.length || there.size)
  stop(
    `the database's structure is from another day: ${missing.length} changes missing, ${there.size} too many. Check out the commit that was live on the night of the backup and apply its migrations.`,
  );

// The new project's scheduled jobs would change the data while it is counted, and act on it.
if ((await db.query("select to_regclass('cron.job') is not null as there")).rows[0].there) {
  const off = await db.query(
    "select cron.alter_job(jobid, active := false) from cron.job where active",
  );
  console.log(
    `${off.rows.length} scheduled jobs switched off. docs/runbook.md says when to switch them on.`,
  );
}

console.log("Loading...");
// The address goes by environment, because arguments can be seen by everyone on the computer.
const roots = join(mkdtempSync(join(tmpdir(), "homedesk-roots-")), "roots.pem");
writeFileSync(roots, DATABASE_ROOTS.join("\n"));
const psql = spawn("psql", ["-X", "-q", "-v", "ON_ERROR_STOP=1", "-o", "/dev/null"], {
  stdio: ["pipe", "inherit", "inherit"],
  env: {
    PATH: process.env.PATH,
    HOME: process.env.HOME,
    PGHOST: at.hostname,
    PGPORT: at.port || "5432",
    PGUSER: decodeURIComponent(at.username),
    PGPASSWORD: decodeURIComponent(at.password),
    PGDATABASE: decodeURIComponent(at.pathname.slice(1)) || "postgres",
    PGSSLMODE: here ? "disable" : "verify-full",
    PGSSLROOTCERT: roots,
    PGCLIENTENCODING: "UTF8",
  },
});
const ended = new Promise((ok) => psql.on("close", ok));
// The whole file is one transaction ended by its last line: cut short, nothing is kept.
await pipeline(
  await src.open(dataPlace),
  openStream(keys, dataPlace),
  createGunzip(),
  psql.stdin,
).catch((e) => console.error(e.message));
if ((await ended) !== 0) stop("the database refused the data; nothing was kept");

const found = {};
for (const [t] of tables) {
  const name = t.split(".").map(pg.escapeIdentifier).join(".");
  found[t] = (await db.query(`select count(*)::int as n from ${name}`)).rows[0].n;
}
// The new project counts its scheduled runs from its own start again.
await db.query(
  "update app.job_health_state set first_runid = (select coalesce(max(runid), 0) from cron.job_run_details)",
);
await db.end();
compare(found, "database");

if (contents.files.length)
  console.log(
    `${contents.files.length} stored files are still to be put back: run this again with --files.`,
  );
