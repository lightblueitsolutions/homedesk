// A test run that finds zero tests must FAIL, not pass (gates G4 and G9).
// Usage: node scripts/check-tests-ran.mjs unit      runs the unit tests and checks the count
//        node scripts/check-tests-ran.mjs browser   checks the browser tests are discovered
import { spawnSync } from "node:child_process";
import { mkdtempSync, readFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import { browserCounts, output } from "./test-parts.mjs";

const mode = process.argv[2];
// Raise these as tests are added: about 90% of the count on main (DL-5202).
const MIN_UNIT = 1000;
const MIN_BROWSER = 700;

function run(cmd, args) {
  const r = spawnSync(cmd, args, { encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
  return r;
}

if (mode === "unit") {
  const out = join(mkdtempSync(join(tmpdir(), "vitest-")), "result.json");
  const r = run("npx", ["vitest", "run", "--reporter=json", `--outputFile=${out}`, "--no-color"]);
  let result;
  try {
    result = JSON.parse(readFileSync(out, "utf8"));
  } catch {
    console.error(r.stdout || r.stderr);
    console.error("Could not read the unit test results.");
    process.exit(1);
  }
  const { numTotalTests: total, numPassedTests: passed, numFailedTests: failed } = result;
  console.log(`Unit tests: ${passed} passed, ${failed} failed, ${total} found.`);
  // Name what failed, so a failure on the server can be looked into without guessing.
  for (const file of result.testResults ?? []) {
    if (file.status === "failed" && file.message)
      console.error(`FAILED ${file.name}\n${file.message}`);
    for (const test of file.assertionResults ?? [])
      if (test.status === "failed")
        console.error(`FAILED ${file.name}: ${test.fullName}\n${test.failureMessages.join("\n")}`);
  }
  if (r.status !== 0 && !failed) console.error(r.stderr);
  if (r.status !== 0 || failed > 0) process.exit(1);
  if (!total || total < MIN_UNIT) {
    console.error(
      `Expected at least ${MIN_UNIT} unit tests but found ${total}. A run with no tests is a failure.`,
    );
    process.exit(1);
  }
} else if (mode === "browser") {
  const r = run("npx", ["playwright", "test", "--list", "--reporter=json"]);
  let listed = {};
  try {
    listed = browserCounts(JSON.parse(r.stdout), { listed: true });
  } catch {
    console.error(r.stdout || r.stderr);
  }
  const total = Object.values(listed).reduce((a, b) => a + b, 0);
  console.log(`Browser tests found: ${total}.`);
  if (!total || total < MIN_BROWSER) {
    console.error(
      `Expected at least ${MIN_BROWSER} browser tests but found ${total}. A run with no tests is a failure.`,
    );
    process.exit(1);
  }
  output("listed", listed);
} else {
  console.error("Usage: check-tests-ran.mjs unit|browser");
  process.exit(2);
}
