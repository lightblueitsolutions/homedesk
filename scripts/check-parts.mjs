// The proof behind "All gates": the parts of the long gates together ran every test file (DL-5263).
//
// Usage: node scripts/check-parts.mjs browser-ran <result.json> <name>   hands on what one browser part ran
//        node scripts/check-parts.mjs check                              the proof; reads PARTS_DATABASE and
//                                                                        PARTS_BROWSER, the outputs of the jobs
import { readFileSync } from "node:fs";

import {
  BROWSER_PARTS,
  DATABASE_PARTS,
  browserCounts,
  browserFiles,
  databaseFiles,
  output,
  partProblems,
} from "./test-parts.mjs";

const read = (text) => {
  try {
    const value = JSON.parse(text);
    return value && typeof value === "object" ? value : null;
  } catch {
    return null;
  }
};
const sum = (counts) => Object.values(counts ?? {}).reduce((a, b) => a + b, 0);

function check(env) {
  const parts = (outputs, n) => Array.from({ length: n }, (_, i) => read(outputs[`ran_${i + 1}`]));
  const database = read(env.PARTS_DATABASE) ?? {};
  const browser = read(env.PARTS_BROWSER) ?? {};
  const listed = read(browser.listed);
  const dbRan = parts(database, DATABASE_PARTS);
  const brRan = parts(browser, BROWSER_PARTS);
  const dbFiles = databaseFiles();
  const brFiles = browserFiles();
  const problems = [
    ...partProblems({ what: "Database tests", files: dbFiles, ran: dbRan }),
    ...partProblems({
      what: "Browser tests",
      files: brFiles,
      ran: brRan,
      listed: listed ?? {},
      everyPart: ["e2e/auth.setup.ts"],
    }),
  ];
  if (database.once !== "done")
    problems.push("Database gates: the lint, the races or the restore did not run.");
  dbRan.forEach((c, i) =>
    console.log(`Database part ${i + 1}: ${Object.keys(c ?? {}).length} files, ${sum(c)} tests.`),
  );
  brRan.forEach((c, i) =>
    console.log(`Browser part ${i + 1}: ${Object.keys(c ?? {}).length} files, ${sum(c)} tests.`),
  );
  console.log(`In the folders: ${dbFiles.length} database files, ${brFiles.length} browser files.`);
  return problems;
}

const [mode, file, name] = process.argv.slice(2);
if (mode === "browser-ran" && file && name) {
  const counts = browserCounts(JSON.parse(readFileSync(file, "utf8")));
  if (!sum(counts)) {
    console.error("No browser test ran.");
    process.exit(1);
  }
  console.log(`${sum(counts)} browser tests ran in ${Object.keys(counts).length} files.`);
  output(name, counts);
} else if (mode === "check") {
  const problems = check(process.env);
  for (const p of problems) console.error(p);
  if (problems.length) process.exit(1);
  console.log("Every test file ran in exactly one part.");
} else {
  console.error("Usage: check-parts.mjs browser-ran <result.json> <name> | check");
  process.exit(2);
}
