import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

// The server key opens no table (standard 8.1 §1.1, §6.7; DL-5945). The database refuses it; this
// test says so before it gets that far. Files in storage are the one thing the key opens directly.

/** Every table or view that `source` opens. Files in storage and the likes of Array.from are not. */
function tablesOpened(source: string): string[] {
  const code = source.replace(/\/\*[\s\S]*?\*\/|(?<!:)\/\/.*$/gm, "");
  return [
    ...code.matchAll(
      /(\w*)\s*[)!]?\s*(?:\?\.|(?<!\.)\.)\s*(?:from|schema)\s*(?:<[^()]*>)?\(\s*(["'`]?)([\w$]*)/g,
    ),
  ]
    .filter((m) => !["storage", "Array", "Buffer", "Readable"].includes(m[1] ?? ""))
    .map((m) => m[3] ?? "");
}

function filesIn(folder: string): string[] {
  return readdirSync(folder, { withFileTypes: true }).flatMap((f) => {
    const path = join(folder, f.name);
    if (f.isDirectory()) return filesIn(path);
    return /\.tsx?$/.test(f.name) && !f.name.includes(".test.") ? [path] : [];
  });
}
const read = (paths: string[]) =>
  paths.map((path) => ({ path, source: readFileSync(path, "utf8") }));

/** Files that hold the server key too, but open these tables as the signed-in person. */
const AS_THE_PERSON: Record<string, string[]> = {
  "src/core/regional/server.ts": [
    "region_countries",
    "region_states",
    "branches",
    "tenant_settings",
  ],
  "src/app/(staff)/activity/download/route.ts": ["staff_profiles", "branches"],
  "src/app/(staff)/money/bill-photos.ts": ["jobs", "tenant_settings"],
  "src/modules/loyalty/server/actions.ts": ["jobs"],
  "src/modules/sms-options/server/actions.ts": ["jobs"],
};
/** Files that are handed the key by another one. */
const HANDED = [
  "src/modules/reports/server/make.ts",
  "src/modules/platform/server/storage-removals.ts",
];

describe("the server key", () => {
  it.each([
    'await serverKeyClient()\n  .from("customers")',
    'const db = serverKeyClient();\nawait db.from("customers").select()',
    'let db; db = serverKeyClient(); db?.from("customers")',
    '(serverKeyClient() as X).from("customers")',
    'c.admin.from<Row>("customers")',
    'db /* the key */ .from("customers")',
  ])("is seen when it opens a table: %s", (source) => {
    expect(tablesOpened(source)).toEqual(["customers"]);
  });

  it("is left alone with functions and files", () => {
    expect(
      tablesOpened(
        'serverKeyClient().rpc("a"); db.storage\n.from("files"); Array.from(x); // db.from("a")',
      ),
    ).toEqual([]);
  });

  it("opens no table anywhere in the app", () => {
    const users = read(filesIn("src")).filter(
      (f) =>
        (f.source.includes("serverKeyClient") && f.path !== "src/core/auth/supabase.ts") ||
        HANDED.includes(f.path),
    );
    expect(users.length).toBeGreaterThan(20);
    const opened = users
      .map((f) => [f.path, tablesOpened(f.source)] as const)
      .filter(([, t]) => t.length);
    expect(Object.fromEntries(opened)).toEqual(AS_THE_PERSON);
  });

  it("nor in the scripts", () => {
    const scripts = readdirSync("scripts").filter((f) => f.endsWith(".mjs"));
    const holders = read(scripts.map((f) => join("scripts", f))).filter((f) =>
      f.source.includes("@supabase/supabase-js"),
    );
    expect(holders.length).toBeGreaterThan(0);
    expect(holders.flatMap((f) => tablesOpened(f.source).map((t) => `${f.path}: ${t}`))).toEqual(
      [],
    );
  });
});
