// Standard 6.1 §3.7 (DL-3660): the company's own word for a branch goes through the label helper.
// Every language text writes it as {Loc}, {locs}, {LocHead}... (src/core/i18n/words.ts), so this
// scan fails when a text writes the default word literally. Allowed on purpose:
//   - "branch manager(s)": the name of a default role, not the company's word for a place (DL-3660);
//   - {branch}, {branches}, {branch trade name}: a value or a template placeholder, not a word;
//   - platform.json: HomeDesk's own console has no company behind it, so no company words.
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

const dir = join(__dirname, "../../src/locales/en");
const SKIP_FILES = new Set(["platform.json"]);
const DEFAULT_WORDS = /\b(?:branch(?:es)?|location heads?)\b/gi;

function literalWords(text: string): string[] {
  const cleaned = text.replace(/\{[^}]*\}/g, " ").replace(/\bbranch managers?\b/gi, " ");
  return [...cleaned.matchAll(DEFAULT_WORDS)].map((m) => m[0]);
}

function scan(): string[] {
  const found: string[] = [];
  const walk = (node: unknown, path: string) => {
    if (typeof node === "string") {
      for (const w of literalWords(node)) found.push(`${path}: "${w}"`);
    } else if (node && typeof node === "object") {
      for (const [k, v] of Object.entries(node)) walk(v, path ? `${path}.${k}` : k);
    }
  };
  for (const f of readdirSync(dir).filter((f) => f.endsWith(".json") && !SKIP_FILES.has(f))) {
    walk(JSON.parse(readFileSync(join(dir, f), "utf8")), f.replace(/\.json$/, ""));
  }
  return found;
}

describe("company words (§3.7)", () => {
  it("finds a literal branch word", () => {
    expect(literalWords("Add a branch")).toEqual(["branch"]);
    expect(literalWords("Branches and location head")).toEqual(["Branches", "location head"]);
  });

  it("allows placeholders and the Branch Manager role name", () => {
    expect(literalWords("{Loc} for {branch}: ask a branch manager")).toEqual([]);
    expect(literalWords("Use {branch trade name}")).toEqual([]);
  });

  it("no language text writes the branch word literally", () => {
    expect(scan()).toEqual([]);
  });
});
