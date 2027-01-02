// Reads the whole database as one moment in time and writes it as a plain SQL data file, the form
// psql can load without HomeDesk (DL-5231). Tables, functions and rules are not in it: they come
// from supabase/migrations, which git keeps.
import type { Writable } from "node:stream";
import type { Client } from "pg";
import { to as copyTo } from "pg-copy-streams";

/** Left out: the engine itself, the platform's own working tables, and secrets (vault). */
const SKIPPED_SCHEMAS = [
  "information_schema",
  "cron",
  "realtime",
  "vault",
  "extensions",
  "graphql",
  "graphql_public",
  "net",
  "pgbouncer",
  "pgsodium",
  "pgsodium_masks",
  "pgtap",
  "supabase_functions",
  "supabase_migrations",
  // Files are copied one by one and put back through the file store, which writes these rows.
  "storage",
];
/** The sign-in service's own version list, written when an empty project is made. */
const SKIPPED_TABLES = ["auth.schema_migrations"];

export interface StoredFile {
  id: string;
  bucket: string;
  name: string;
  size: number;
  type: string | null;
  version: string;
}
export interface Contents {
  /** The project it was taken from, so that a restore can refuse to go back over it. */
  project: string;
  /** When the picture of the database was taken (database clock). */
  taken_at: string;
  migrations: string[];
  tables: Record<string, number>;
  files: StoredFile[];
}

const quote = (s: string) => `"${s.replaceAll('"', '""')}"`;

const write = (out: Writable, data: string | Buffer) =>
  new Promise<void>((ok, fail) => out.write(data, (e) => (e ? fail(e) : ok())));

async function copyTable(db: Client, table: string, columns: string[], out: Writable) {
  const list = columns.map(quote).join(", ");
  await write(out, `COPY ${table} (${list}) FROM stdin;\n`);
  // SELECT, not the table itself, so parts and inherited tables behave the same.
  const rows = db.query(copyTo(`COPY (SELECT ${list} FROM ONLY ${table}) TO STDOUT`));
  for await (const chunk of rows) await write(out, chunk as Buffer);
  await write(out, "\\.\n\n");
  return rows.rowCount;
}

/** Every table that belongs in a backup, with the columns that are saved. */
export async function listTables(db: Client) {
  const tables = await db.query<{ name: string; quoted: string; columns: string[] }>(
    `select n.nspname || '.' || c.relname as name,
            format('%I.%I', n.nspname, c.relname) as quoted,
            array_agg(a.attname::text order by a.attnum) as columns
     from pg_class c
     join pg_namespace n on n.oid = c.relnamespace
     join pg_attribute a on a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped and a.attgenerated = ''
     where c.relkind = 'r' and c.relpersistence = 'p'
       and n.nspname !~ '^(pg_|_)' and n.nspname <> all ($1)
       and n.nspname || '.' || c.relname <> all ($2)
       and not exists (select 1 from pg_depend d where d.classid = 'pg_class'::regclass and d.objid = c.oid and d.deptype = 'e')
     group by 1, 2 order by 1`,
    [SKIPPED_SCHEMAS, SKIPPED_TABLES],
  );
  return tables.rows;
}

/** The files kept now: photos, papers. A file that changed has a new version. */
export async function listFiles(db: Client): Promise<StoredFile[]> {
  const files = await db.query<StoredFile>(
    `select o.id::text as id, o.bucket_id as bucket, o.name, coalesce((o.metadata->>'size')::bigint, 0)::float8 as size,
            o.metadata->>'mimetype' as type,
            md5(coalesce(o.version, '') || '|' || coalesce(o.metadata->>'eTag', '') || '|' || coalesce(o.updated_at::text, '')) as version
     from storage.objects o where o.name not like '%/.emptyFolderPlaceholder' order by o.bucket_id, o.name`,
  );
  return files.rows;
}

/**
 * Writes the data to `out` (which the caller ends) and says what it holds. The lock lets the next
 * run find and end this read if the server doing it was stopped half-way (READER in run.ts).
 */
export async function dumpDatabase(
  db: Client,
  out: Writable,
  about: { project: string; lock: [number, number] },
): Promise<Contents> {
  await db.query("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
  try {
    await db.query("select pg_advisory_xact_lock_shared($1, $2)", about.lock);
    // Exact numbers and times, whatever the connection's own settings are.
    await db.query(
      "SET LOCAL statement_timeout = 0; SET LOCAL idle_in_transaction_session_timeout = 0; SET LOCAL extra_float_digits = 3; SET LOCAL DateStyle = 'ISO, YMD'; SET LOCAL IntervalStyle = 'postgres'; SET LOCAL TimeZone = 'UTC'; SET LOCAL row_security = off",
    );
    const taken = await db.query<{ now: string }>("select now()::text as now");
    const tables = await listTables(db);
    if (tables.length === 0) throw new Error("backup_no_tables");
    await write(
      out,
      [
        "-- HomeDesk data. Load only into an empty database that already has every migration listed",
        "-- in the contents file. docs/runbook.md says how.",
        "\\set ON_ERROR_STOP on",
        "BEGIN;",
        "SET LOCAL client_encoding = 'UTF8';",
        "SET LOCAL statement_timeout = 0;",
        "SET LOCAL session_replication_role = replica;",
        "SET LOCAL DateStyle = 'ISO, YMD';",
        "SET LOCAL TimeZone = 'UTC';",
        `TRUNCATE ${tables.map((t) => t.quoted).join(", ")} CASCADE;`,
        "",
        "",
      ].join("\n"),
    );
    const counts: Record<string, number> = {};
    for (const t of tables) counts[t.name] = await copyTable(db, t.quoted, t.columns, out);

    const sequences = await db.query<{ line: string }>(
      `select format('SELECT pg_catalog.setval(%L, %s, %L);', format('%I.%I', schemaname, sequencename),
                     coalesce(last_value, start_value), last_value is not null) as line
       from pg_sequences where schemaname !~ '^(pg_|_)' and schemaname <> all ($1) order by 1`,
      [SKIPPED_SCHEMAS],
    );
    await write(out, sequences.rows.map((s) => s.line).join("\n") + "\nCOMMIT;\n");

    const files = await listFiles(db);
    const migrations = await db.query<{ version: string }>(
      "select version from supabase_migrations.schema_migrations order by version",
    );
    await db.query("COMMIT");
    return {
      project: about.project,
      taken_at: taken.rows[0]!.now,
      migrations: migrations.rows.map((m) => m.version),
      tables: counts,
      files,
    };
  } catch (e) {
    await db.query("ROLLBACK").catch(() => undefined);
    throw e;
  }
}
