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
// The passphrase is asked for on screen and not shown. For a practice restore set
// BACKUP_PRACTICE_PRIVATE_KEY instead. Neither is ever written anywhere.
import { spawn } from "node:child_process";
import { createReadStream, existsSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { Readable, Writable } from "node:stream";
import { pipeline } from "node:stream/promises";
import { parseArgs } from "node:util";
import { createGunzip } from "node:zlib";
import pg from "pg";
import { countRows } from "../src/core/backup/count.ts";
import { openStream } from "../src/core/backup/seal.ts";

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
const privateKey = process.env.BACKUP_PRACTICE_PRIVATE_KEY;
const by = privateKey
  ? { privateKey }
  : { passphrase: process.env.BACKUP_PASSPHRASE ?? (await ask("Backup passphrase: ")) };

async function read(place) {
  const parts = [];
  await pipeline(await src.open(place), openStream(by), async (s) => {
    for await (const c of s) parts.push(c);
  });
  return Buffer.concat(parts);
}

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
  const { createClient } = await import("@supabase/supabase-js");
  const to = createClient(process.env.NEXT_PUBLIC_SUPABASE_URL, process.env.SUPABASE_SECRET_KEY, {
    auth: { persistSession: false },
  });
  let bad = 0;
  for (const f of contents.files) {
    try {
      const body = await read(`files/${f.bucket}/${f.id}.${f.version}.hdb`);
      const { error } = await to.storage
        .from(f.bucket)
        .upload(f.name, body, { contentType: f.type ?? undefined, upsert: true });
      if (error) throw error;
    } catch (e) {
      bad += 1;
      console.error(`  not put back: ${f.bucket} ${f.id} (${e.message})`);
    }
  }
  console.log(`Stored files put back: ${contents.files.length - bad} of ${contents.files.length}.`);
  process.exit(bad ? 1 : 0);
}

compare(await countRows(await src.open(`${night}/data.sql.gz.hdb`), by), "file");
if (opt.check) process.exit(0);

const url = process.env.DATABASE_URL;
if (!url) stop("DATABASE_URL is not set");
const db = new pg.Client({ connectionString: url });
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

console.log("Loading...");
const psql = spawn("psql", [url, "-X", "-q", "-v", "ON_ERROR_STOP=1", "-o", "/dev/null"], {
  stdio: ["pipe", "inherit", "inherit"],
});
const ended = new Promise((ok) => psql.on("close", ok));
// The whole file is one transaction ended by its last line: cut short, nothing is kept.
await pipeline(
  await src.open(`${night}/data.sql.gz.hdb`),
  openStream(by),
  createGunzip(),
  psql.stdin,
).catch((e) => console.error(e.message));
if ((await ended) !== 0) stop("the database refused the data; nothing was kept");

const found = {};
for (const [t] of tables) {
  const name = t.split(".").map(pg.escapeIdentifier).join(".");
  found[t] = (await db.query(`select count(*)::int as n from ${name}`)).rows[0].n;
}
await db.end();
compare(found, "database");

if (contents.files.length)
  console.log(
    `${contents.files.length} stored files are still to be put back: run this again with --files.`,
  );
