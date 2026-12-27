// Gates G5, G6, G7: runs every supabase/tests/database/*.test.sql file (pgTAP) against a database
// that already has all migrations and both seed files applied.
// Each file runs in its own psql session and its own transaction (rolled back at the end).
// Fails when psql errors, when any test is "not ok", or when the count does not match the plan.
//
// Usage: DATABASE_URL=postgresql://postgres:postgres@127.0.0.1:54322/postgres node scripts/db-test.mjs [files...]
//        ... node scripts/db-test.mjs --part 2/3      one of the parts CI runs side by side (DL-5263)
import { spawnSync } from "node:child_process";
import path from "node:path";

import {
  DATABASE_DIR as dir,
  DATABASE_PARTS,
  databaseFiles,
  databasePlan,
  output,
  parsePart,
} from "./test-parts.mjs";

const url = process.env.DATABASE_URL;
if (!url) {
  console.error("DATABASE_URL is not set.");
  process.exit(2);
}

const args = process.argv.slice(2);
const part = args[0] === "--part" ? parsePart(args[1], DATABASE_PARTS) : null;
const inFolder = (names) => names.map((f) => path.join(dir, f));
const files = part
  ? inFolder(databasePlan(databaseFiles())[part - 1])
  : args.length
    ? args
    : inFolder(databaseFiles());

if (!files.length) {
  console.error(`No test files found in ${dir}.`);
  process.exit(1);
}

let failedFiles = 0;
let total = 0;
/** File name to number of tests, of what really ran: the count behind "All gates" reads it. */
const ran = {};

for (const file of files) {
  // Every file rolls back, but the rows it wrote stay behind as dead rows until a vacuum. The
  // speed files load tens of thousands of rows each, so by the last of them the tables were
  // hundreds of MB of dead rows (the Phase 2 speed file took 274 s instead of 107 s). A live
  // database has autovacuum; here each speed file starts from a vacuumed database instead. The
  // speed limits themselves are unchanged.
  if (/_speed\.test\.sql$/.test(file)) {
    const vacuum = spawnSync(
      "psql",
      [url, "-X", "-q", "-v", "ON_ERROR_STOP=1", "-c", "vacuum analyze"],
      {
        encoding: "utf8",
      },
    );
    if (vacuum.status !== 0) {
      console.log(`FAIL vacuum before ${file}: ${vacuum.stderr.trim()}`);
      process.exit(1);
    }
  }
  const run = spawnSync(
    "psql",
    [url, "-X", "-q", "-A", "-t", "-v", "ON_ERROR_STOP=1", "-f", file],
    { encoding: "utf8", maxBuffer: 64 * 1024 * 1024 },
  );
  const lines = run.stdout.split("\n");
  const planLine = lines.find((l) => /^1\.\.\d+$/.test(l.trim()));
  const planned = planLine ? Number(planLine.trim().slice(3)) : NaN;
  const results = lines.filter((l) => /^(not )?ok \d+/.test(l));
  const failed = lines.filter((l) => /^not ok \d+/.test(l));
  total += results.length;
  ran[path.basename(file)] = results.length;

  const problems = [];
  if (run.status !== 0) problems.push(`psql exited with ${run.status}: ${run.stderr.trim()}`);
  if (Number.isNaN(planned)) problems.push("no plan line");
  else if (planned === 0) problems.push("plans zero tests");
  else if (planned !== results.length)
    problems.push(`planned ${planned} tests, ran ${results.length}`);
  if (failed.length) problems.push(`${failed.length} failed`);

  if (problems.length) {
    failedFiles += 1;
    console.log(`FAIL ${file}: ${problems.join("; ")}`);
    // Print failing tests with their diagnostics.
    let printing = false;
    for (const line of lines) {
      if (/^not ok \d+/.test(line)) printing = true;
      else if (/^ok \d+/.test(line)) printing = false;
      if (printing) console.log(`  ${line}`);
    }
  } else {
    console.log(`ok   ${file}: ${results.length} tests`);
  }
}

console.log(`\n${total} database tests in ${files.length} files; ${failedFiles} files failed.`);
if (total === 0) {
  console.error("No database tests ran.");
  process.exit(1);
}
if (part && !failedFiles) output(`ran_${part}`, ran);
process.exit(failedFiles ? 1 : 0);
