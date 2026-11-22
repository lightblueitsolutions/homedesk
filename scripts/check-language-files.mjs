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

if (failures) process.exit(1);
console.log("Language keys OK.");
