import { spawnSync } from "node:child_process";
import { readdirSync, readFileSync } from "node:fs";
import path from "node:path";
import { expect, test } from "@playwright/test";

// A screen that asks the database for a column that does not exist gets an error instead of rows,
// and most screens then show an empty list. Unit tests cannot see it, because they hand the screen
// its lists. This gate reads every query written out in one chain in the code,
// `.from("table").select("columns").eq("column", …).order("column")`, and checks each table and
// column against the real database (DL-5400). Column lists kept in a constant, and filters added
// to a query later through a variable, are not read.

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

/** Filters and sorts whose first argument is a column. */
const BY_COLUMN = new Set(
  "eq neq gt gte lt lte like ilike is in contains containedBy overlaps not filter order".split(" "),
);

/** The calls chained after `from`, each with its written-out first argument (null when it has none). */
export function chainedCalls(text: string, from: number): Array<[string, string | null]> {
  const calls: Array<[string, string | null]> = [];
  for (let at = from; ;) {
    const call = /^\s*(?:\/\/[^\n]*\s*)*\.(\w+)(?:<[^()]*>)?\(/.exec(text.slice(at, at + 2000));
    if (!call) return calls;
    const start = at + call[0].length;
    let i = start;
    let quote = "";
    for (let depth = 1; depth > 0 && i < text.length; i++) {
      const ch = text[i]!;
      if (quote) {
        if (ch === "\\") i++;
        else if (ch === quote) quote = "";
      } else if ("\"'`".includes(ch)) quote = ch;
      else if (ch === "(") depth++;
      else if (ch === ")") depth--;
    }
    calls.push([call[1]!, /^\s*"([^"]*)"/.exec(text.slice(start, i))?.[1] ?? null]);
    at = i;
  }
}

/** Every [table, column] a source file asks for. */
export function queriesIn(text: string): Array<[string, string]> {
  return [...text.matchAll(/\.from\(\s*"(\w+)"\s*\)/g)].flatMap((m) => {
    const table = m[1]!;
    return chainedCalls(text, m.index + m[0].length).flatMap(
      ([name, arg]): Array<[string, string]> => {
        if (arg === null) return [];
        if (name === "select") return columnsAsked(table, arg);
        if (!BY_COLUMN.has(name)) return [];
        // "branches.name" filters an embedded table; "payload->>x" looks inside a column.
        const [a, b] = arg.split("->")[0]!.split(".");
        return [b ? [a!, b] : [table, a!]];
      },
    );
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

test("the reader sees selected, filtered and sorted columns", () => {
  expect(
    queriesIn(`db.from("workspaces").select("id, b:branches(name)")
      .eq("tenant_id", f(")"))
      .order("name");`),
  ).toEqual([
    ["workspaces", "id"],
    ["branches", "name"],
    ["workspaces", "tenant_id"],
    ["workspaces", "name"],
  ]);
});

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
  let columns = 0;
  for (const file of sources("src"))
    for (const [table, column] of queriesIn(readFileSync(file, "utf8"))) {
      columns++;
      if (!real.has(`${table}.${column}`)) missing.push(`${file}: ${table}.${column}`);
    }
  expect(columns, "columns found in the code").toBeGreaterThan(500);
  expect(missing).toEqual([]);
});
