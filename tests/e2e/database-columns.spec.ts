import { spawnSync } from "node:child_process";
import { readdirSync, readFileSync } from "node:fs";
import path from "node:path";
import { expect, test } from "@playwright/test";

// A screen that asks the database for a column that does not exist gets an error instead of rows,
// and most screens then show an empty list. Unit tests cannot see it, because they hand the screen
// its lists. This gate reads every written-out `.from("table").select("columns")` in the code and
// checks each table and column against the real database (DL-5400).

/** Splits "a, b(c, d), e" at the top level only. */
function topLevel(list: string): string[] {
  const out: string[] = [];
  let depth = 0;
  let cur = "";
  for (const ch of list) {
    if (ch === "(") depth++;
    if (ch === ")") depth--;
    if (ch === "," && depth === 0) {
      out.push(cur);
      cur = "";
    } else cur += ch;
  }
  return [...out, cur].map((s) => s.trim()).filter(Boolean);
}

/** The columns a select names, per table (embedded tables such as "branches(id, name)" included). */
export function columnsAsked(table: string, select: string): Array<[string, string]> {
  return topLevel(select).flatMap((part): Array<[string, string]> => {
    const embedded = /^(?:\w+:)?(\w+)(?:!\w+)*\(([\s\S]*)\)$/.exec(part);
    if (embedded) return columnsAsked(embedded[1]!, embedded[2]!);
    const column = part.replace(/^\w+:(?!:)/, "").split(/::|->/)[0]!;
    return column === "*" ? [] : [[table, column]];
  });
}

const sources = (dir: string): string[] =>
  readdirSync(dir, { withFileTypes: true }).flatMap((e) =>
    e.isDirectory()
      ? sources(path.join(dir, e.name))
      : /\.tsx?$/.test(e.name) && !/\.test\./.test(e.name)
        ? [path.join(dir, e.name)]
        : [],
  );

test("every column the code asks for exists in the database", () => {
  const url = process.env.DATABASE_URL;
  if (!url) throw new Error("DATABASE_URL is not set (see playwright.config.ts).");
  const r = spawnSync(
    "psql",
    [
      url,
      "-XAtc",
      "select table_name || '.' || column_name from information_schema.columns where table_schema = 'public'",
    ],
    { encoding: "utf8" },
  );
  if (r.status !== 0) throw new Error(`psql failed: ${r.stderr}`);
  const real = new Set(r.stdout.trim().split("\n"));

  const missing: string[] = [];
  let selects = 0;
  for (const file of sources("src")) {
    const text = readFileSync(file, "utf8");
    for (const m of text.matchAll(/\.from\(\s*"(\w+)"\s*\)\s*\.select\(\s*"([^"]*)"/g)) {
      selects++;
      for (const [table, column] of columnsAsked(m[1]!, m[2]!))
        if (!real.has(`${table}.${column}`)) missing.push(`${file}: ${table}.${column}`);
    }
  }
  expect(selects, "selects found in the code").toBeGreaterThan(100);
  expect(missing).toEqual([]);
});
