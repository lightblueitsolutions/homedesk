// Gate G14 (key check). Hard-coded text in components is caught by the lint rule.
// Here: every language key used in code exists in the English files, and no file has empty text.
import { readdirSync, readFileSync, statSync } from "node:fs";
import { join, relative } from "node:path";

const root = new URL("..", import.meta.url).pathname;
const localesDir = join(root, "src/locales/en");
const dict = {};
for (const f of readdirSync(localesDir).filter((f) => f.endsWith(".json"))) {
  dict[f.replace(/\.json$/, "")] = JSON.parse(readFileSync(join(localesDir, f), "utf8"));
}

const lookup = (key) =>
  key.split(".").reduce((n, p) => (n && typeof n === "object" ? n[p] : undefined), dict);

function* walk(dir) {
  for (const name of readdirSync(dir)) {
    const full = join(dir, name);
    if (statSync(full).isDirectory()) yield* walk(full);
    else if (/\.(ts|tsx)$/.test(name) && !name.endsWith(".generated.ts")) yield full;
  }
}

let failures = 0;
const re = /\b(?:t|labelKey:)\(?\s*["'`]([a-z][A-Za-z0-9]*(?:\.[A-Za-z0-9]+)+)["'`]/g;
for (const file of walk(join(root, "src"))) {
  const text = readFileSync(file, "utf8");
  for (const m of text.matchAll(re)) {
    if (typeof lookup(m[1]) !== "string") {
      console.error(`${relative(root, file)}: missing language key ${m[1]}`);
      failures++;
    }
  }
}
(function empties(node, path) {
  for (const [k, v] of Object.entries(node)) {
    if (typeof v === "string" && v.trim() === "") {
      console.error(`empty text: ${path}${k}`);
      failures++;
    } else if (v && typeof v === "object") empties(v, `${path}${k}.`);
  }
})(dict, "");

// Standard 3.2 (DL-2771): no fixed word for a branch in the company's screens. Texts write the
// company's own word as {Loc} {loc} {Locs} {locs} ({LocHead} {locHead} for the head). Left alone:
// the HomeDesk console (platform), placeholders in braces, and the built-in role "Branch Manager".
const fixedBranchWord = /(?<![{\w])(?:branch|branches)(?![}\w])(?!\s+managers?\b)/i;
// In these files "location" meant a branch (standard step 3 wording); elsewhere it is a map position.
const locationFiles = ["campaignReports.", "insights."];
const fixedLocationWord = /(?<![{\w-])(?:location|locations)(?![}\w])/i;
const wordExempt = new Set(["platform", "settings.templates.placeholders"]);
(function branchWords(node, path) {
  for (const [k, v] of Object.entries(node)) {
    const key = `${path}${k}`;
    if ([...wordExempt].some((e) => key === e || key.startsWith(`${e}.`))) continue;
    const fixed =
      typeof v === "string" &&
      (fixedBranchWord.test(v) ||
        (locationFiles.some((f) => key.startsWith(f)) && fixedLocationWord.test(v)));
    if (fixed) {
      console.error(`fixed branch word in ${key}: use {Loc}, {loc}, {Locs} or {locs}`);
      failures++;
    } else if (v && typeof v === "object") branchWords(v, `${key}.`);
  }
})(dict, "");

if (failures) process.exit(1);
console.log("Language keys OK.");
