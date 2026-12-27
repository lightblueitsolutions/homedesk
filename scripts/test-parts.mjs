// The long gates run in parts, side by side (DL-5263). This file says which part runs which test
// file, and proves afterwards that together they ran every file of the folder: "All gates" stays red
// when a file ran in no part, ran twice, or ran without a test.
// The proof itself is scripts/check-parts.mjs.
import { appendFileSync, readdirSync } from "node:fs";

export const DATABASE_DIR = "supabase/tests/database";
export const DATABASE_PARTS = 3;
export const BROWSER_PARTS = 3;

// Seconds on GitHub, 26 Dec 2026, of the files that take more than 15. A name that is missing here
// still runs: it counts as a short one. Only the balance between the parts depends on this list.
const SLOW = {
  "86_money_speed.test.sql": 220,
  "91_p2_schema_speed.test.sql": 172,
  "99_campaign_reports_speed.test.sql": 143,
  "99_std61_location_walk.test.sql": 124,
  "89_earnings_speed.test.sql": 105,
  "98_driver_pay_speed.test.sql": 90,
  "93_dashboard_speed.test.sql": 67,
  "89_today_speed.test.sql": 65,
  "99_m9_speed.test.sql": 62,
  "99_m5_reports_speed.test.sql": 45,
  "81_field_review_fixes.test.sql": 42,
  "96_delay_alerts_speed.test.sql": 37,
  "99_m7_recurring_speed.test.sql": 36,
  "99_m6_matching_speed.test.sql": 36,
  "99_console_terms_random.test.sql": 32,
  "99_m13_company_walk.test.sql": 28,
  "99_m13_permission_walk.test.sql": 28,
  "77_jobs_review_fixes.test.sql": 19,
  "99_m13_builtin_roles.test.sql": 17,
  "95_leads_speed.test.sql": 16,
};
const secondsOf = (file) => SLOW[file] ?? (file.endsWith("_speed.test.sql") ? 60 : 1.5);
// The first part also does what is done once: the lint, the races, the restore of a backup.
const FIRST_PART_EXTRA = 90;

export function databaseFiles(dir = DATABASE_DIR) {
  return readdirSync(dir)
    .filter((f) => f.endsWith(".test.sql"))
    .sort();
}

/** The files of every part, longest first into the part with the least to do; each part in name order. */
export function databasePlan(files, parts = DATABASE_PARTS) {
  const plan = Array.from({ length: parts }, (_, i) => ({
    seconds: i === 0 ? FIRST_PART_EXTRA : 0,
    files: [],
  }));
  const order = [...files].sort((a, b) => secondsOf(b) - secondsOf(a) || (a < b ? -1 : 1));
  for (const file of order) {
    const least = plan.reduce((a, b) => (b.seconds < a.seconds ? b : a));
    least.files.push(file);
    least.seconds += secondsOf(file);
  }
  return plan.map((p) => p.files.sort());
}

/** "2/3" as [2, 3]. Anything else stops the run: a part that is not understood must not run nothing. */
export function parsePart(text, parts) {
  const m = /^(\d+)\/(\d+)$/.exec(text ?? "");
  const [part, of] = m ? [Number(m[1]), Number(m[2])] : [0, 0];
  if (of !== parts || part < 1 || part > parts)
    throw new Error(`"${text}" is not a part: expected 1/${parts} to ${parts}/${parts}.`);
  return part;
}

// "gates" first; "acceptance" and "final" change data, so they come after the gates of their part, and
// "final" (M13) goes one test at a time: its tests look at the whole company, and one that adds records
// disturbs one that measures a page. "walks" (every page and button as every role) change nothing and
// come last. Each part takes about 20 minutes.
const BROWSER_PLAN = {
  1: { gates: /e2e\/.*\.spec\.ts/, final: /acceptance\/m13-.*\.spec\.ts/ },
  2: {
    gates: /widths\/.*\.spec\.ts/,
    acceptance: /acceptance\/(?!m13-|walk-).*\.spec\.ts/,
    walks: /acceptance\/walk-pages\.spec\.ts/,
  },
  3: { walks: /acceptance\/walk-(?!pages\.).*\.spec\.ts/ },
};
const BROWSER_ALL = {
  gates: /(e2e|widths)\/.*\.spec\.ts/,
  acceptance: /acceptance\/(?!m13-|walk-).*\.spec\.ts/,
  final: /acceptance\/m13-.*\.spec\.ts/,
  walks: /acceptance\/walk-.*\.spec\.ts/,
};
/** In the order they run: each waits for the one before it in the same part. */
export const BROWSER_STEPS = ["gates", "acceptance", "final", "walks"];

/** Which browser tests playwright.config.ts takes: everything, or one part ("1/3"). */
export function browserPlan(part = process.env.BROWSER_PART) {
  return part ? BROWSER_PLAN[parsePart(part, BROWSER_PARTS)] : BROWSER_ALL;
}

/** { file: number of tests that ran } from a Playwright JSON result; skipped tests do not count. */
export function browserCounts(result, { listed = false } = {}) {
  const counts = {};
  const walk = (suite) => {
    for (const spec of suite.specs ?? [])
      for (const test of spec.tests ?? [])
        if (listed || (test.results ?? []).some((r) => r.status !== "skipped"))
          counts[spec.file] = (counts[spec.file] ?? 0) + 1;
    for (const inner of suite.suites ?? []) walk(inner);
  };
  for (const suite of result.suites ?? []) walk(suite);
  return counts;
}

/** What is wrong when the parts together did not run exactly the tests that exist. Empty = proven. */
export function partProblems({ what, files, ran, listed = null, everyPart = [] }) {
  const problems = [];
  const seen = new Map();
  ran.forEach((counts, i) => {
    if (!counts) return problems.push(`${what}, part ${i + 1}: did not say what it ran.`);
    for (const [file, tests] of Object.entries(counts)) {
      if (everyPart.includes(file)) continue;
      if (seen.has(file)) problems.push(`${what}: ${file} ran in more than one part.`);
      seen.set(file, tests);
      if (!files.includes(file)) problems.push(`${what}: ${file} is not in the folder.`);
      if (!(tests > 0)) problems.push(`${what}: ${file} ran without a test.`);
      if (listed && listed[file] !== tests)
        problems.push(`${what}: ${file} has ${listed[file] ?? 0} tests, ${tests} ran.`);
    }
    for (const file of everyPart)
      if (!(counts[file] > 0)) problems.push(`${what}, part ${i + 1}: ${file} did not run.`);
  });
  for (const file of files) if (!seen.has(file)) problems.push(`${what}: ${file} ran in no part.`);
  return problems;
}

/** Every browser test file under tests/, wherever it lies: one in a folder no part takes is found too. */
export function browserFiles(dir = "tests") {
  return readdirSync(dir, { recursive: true })
    .map((f) => String(f).replaceAll("\\", "/"))
    .filter((f) => f.endsWith(".spec.ts"))
    .sort();
}

/** Hands a value to the next job. */
export function output(name, value) {
  const line = `${name}=${typeof value === "string" ? value : JSON.stringify(value)}\n`;
  if (process.env.GITHUB_OUTPUT) appendFileSync(process.env.GITHUB_OUTPUT, line);
}
