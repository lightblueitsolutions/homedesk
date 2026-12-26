// Standard 6.1 §13.3 A26, B11 (DL-3624): first-load JavaScript per route stays under 200 KB
// (compressed, as browsers download it). Run after `npm run build`.
// For every page, adds the files every page loads (rootMainFiles) to the files its layouts and page
// list (entryJSFiles in the page's client reference manifest), counts each file once, gzips it, and
// fails when any page is over the budget. Prints the five heaviest pages either way.
//
// The standard's goal is 200 KB. Today every page is over it (the English language file, about 77 KB,
// goes to every page; see DL-3624), so CI runs with a ceiling at today's heaviest page plus a little:
// nothing may grow while the language file is split. Lower the ceiling as pages get lighter.
//
// Usage: node scripts/check-bundle-size.mjs [ceilingKB]   (default 200, the standard's goal)
import { readFileSync, readdirSync, statSync } from "node:fs";
import path from "node:path";
import { gzipSync } from "node:zlib";
import vm from "node:vm";

const GOAL_KB = 200;
const budgetKB = Number(process.argv[2] ?? GOAL_KB);
const next = ".next";
const buildManifest = JSON.parse(readFileSync(path.join(next, "build-manifest.json"), "utf8"));
const root = buildManifest.rootMainFiles ?? [];

const sizes = new Map();
function gzipKB(file) {
  if (!sizes.has(file)) {
    const bytes = readFileSync(path.join(next, file.replace(/^\/_next\//, "")));
    sizes.set(file, gzipSync(bytes, { level: 9 }).length / 1024);
  }
  return sizes.get(file);
}

function manifests(dir) {
  const out = [];
  for (const name of readdirSync(dir)) {
    const full = path.join(dir, name);
    if (statSync(full).isDirectory()) out.push(...manifests(full));
    else if (name === "page_client-reference-manifest.js") out.push(full);
  }
  return out;
}

const rows = [];
for (const file of manifests(path.join(next, "server", "app"))) {
  const sandbox = { globalThis: {} };
  sandbox.globalThis = sandbox;
  vm.runInNewContext(readFileSync(file, "utf8"), sandbox);
  for (const [route, manifest] of Object.entries(sandbox.__RSC_MANIFEST ?? {})) {
    if (route.startsWith("/_")) continue; // Next's own error pages
    const files = new Set(root);
    for (const list of Object.values(manifest.entryJSFiles ?? {}))
      for (const f of list) files.add(f);
    const kb = [...files].filter((f) => f.endsWith(".js")).reduce((sum, f) => sum + gzipKB(f), 0);
    rows.push({ route: route.replace(/\/page$/, "") || "/", kb });
  }
}

if (!rows.length) {
  console.error("No page manifests found: run `npm run build` first.");
  process.exit(2);
}
rows.sort((a, b) => b.kb - a.kb);
console.log(
  `First-load JavaScript, ${rows.length} pages, ceiling ${budgetKB} KB, goal ${GOAL_KB} KB (gzip). Heaviest:`,
);
for (const r of rows.slice(0, 5)) console.log(`  ${r.kb.toFixed(1).padStart(7)} KB  ${r.route}`);
const over = rows.filter((r) => r.kb > budgetKB);
if (over.length) {
  console.error(`\n${over.length} page(s) over ${budgetKB} KB:`);
  for (const r of over) console.error(`  ${r.kb.toFixed(1)} KB  ${r.route}`);
  process.exit(1);
}
const overGoal = rows.filter((r) => r.kb > GOAL_KB).length;
console.log(
  `All pages within the ${budgetKB} KB ceiling; ${overGoal} of ${rows.length} still over the ${GOAL_KB} KB goal.`,
);
