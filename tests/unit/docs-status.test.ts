// Audit CON-08 and SCOPE-01 (DL-5301, DL-5303): the decision log never repeats a number, and the
// progress page never calls a step built without naming code that exists.
import { readFileSync, existsSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

const root = process.cwd();

describe("decision log", () => {
  it("uses every DL number once", () => {
    const text = readFileSync(join(root, "docs/decision-log.md"), "utf8");
    const ids = [...text.matchAll(/^## (DL-\d+[a-z]?)\b/gm)].map((m) => m[1] ?? "");
    const seen = new Set<string>();
    const repeated = ids.filter((id) => (seen.has(id) ? true : (seen.add(id), false)));
    expect(repeated).toEqual([]);
  });
});

describe("progress page", () => {
  it("names existing code for every step marked built", () => {
    const text = readFileSync(join(root, "docs/progress.md"), "utf8");
    const problems: string[] = [];
    for (const line of text.split("\n")) {
      const cells = line.split("|").map((c) => c.trim());
      // | Step | What | Status | Code |
      if (cells.length !== 6 || !/^Built\b/.test(cells[3] ?? "")) continue;
      const code = cells[4] ?? "";
      if (!code || !existsSync(join(root, code)))
        problems.push(`${cells[1]}: ${code || "no code path"}`);
    }
    expect(problems).toEqual([]);
  });

  it("does not claim every phase is built", () => {
    const text = readFileSync(join(root, "docs/progress.md"), "utf8");
    expect(text).not.toMatch(/All of Phases 1 to 4 are built/);
  });
});
