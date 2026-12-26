import { existsSync, readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

// docs/acceptance/final-checks.md names the test that proves each acceptance line of the four phase
// documents. A renamed or removed test would leave the line without proof: this fails then (P1B-213).

const page = readFileSync("docs/acceptance/final-checks.md", "utf8");

const plain = (text: string) =>
  text.replaceAll("''", "'").replaceAll('\\"', '"').replaceAll("\\'", "'");
const files = new Map<string, string>();
const textOf = (file: string) => {
  if (!files.has(file)) files.set(file, existsSync(file) ? plain(readFileSync(file, "utf8")) : "");
  return files.get(file)!;
};

const rows = page
  .split("\n")
  .filter((l) => l.startsWith("|") && !/^\| (Line|-+) /.test(l))
  .map((l) => {
    const [, line = "", proof = ""] = l.split(/(?<!\\)\|/).map((c) => c.trim());
    return { line, proof };
  });

describe("the final checks", () => {
  it("has every phase", () => {
    for (const phase of ["Phase 1", "Phase 2", "Phase 3", "Phase 4"])
      expect(page).toContain(`## ${phase}\n`);
    expect(rows.length).toBeGreaterThan(110);
  });

  it("names a proof for each line", () => {
    expect(rows.filter((r) => !r.line || !/^`.+` ".+"$/.test(r.proof))).toEqual([]);
  });

  it("names only tests that exist", () => {
    const missing = rows
      .flatMap((r) => r.proof.split("<br>"))
      .filter((p) => {
        const [, file, name] = p.match(/^`([^`]+)` "(.*)"$/) ?? [];
        return !file || !name || !textOf(file).includes(plain(name));
      });
    expect(missing).toEqual([]);
  });
});
