// Gate G10 (code scan). The rendered-page scan lives in tests/e2e/checkbox-ban.spec.ts.
import { readdirSync, readFileSync, statSync } from "node:fs";
import { join, relative } from "node:path";
import { scanText } from "./checkbox-scan.mjs";

const root = new URL("..", import.meta.url).pathname;
const roots = ["src", "tests", "public"];
const skipDirs = new Set(["node_modules", ".next"]);
const skipFiles = new Set(["tests/unit/checkbox-scan.test.ts", "tests/e2e/checkbox-ban.spec.ts"]);
const exts = /\.(ts|tsx|js|jsx|mjs|css|html|json|svg)$/;

function* walk(dir) {
  for (const name of readdirSync(dir)) {
    if (skipDirs.has(name)) continue;
    const full = join(dir, name);
    if (statSync(full).isDirectory()) yield* walk(full);
    else if (exts.test(name)) yield full;
  }
}

let failures = 0;
for (const r of roots) {
  for (const file of walk(join(root, r))) {
    const rel = relative(root, file);
    if (skipFiles.has(rel)) continue;
    for (const hit of scanText(readFileSync(file, "utf8"))) {
      console.error(`${rel}:${hit.line}  banned: ${hit.name}`);
      failures++;
    }
  }
}
if (failures) {
  console.error(
    `\nToggles only. Found ${failures} banned selector(s). Use Toggle from "@/core/ui".`,
  );
  process.exit(1);
}
console.log("No tick-box controls found in code.");
