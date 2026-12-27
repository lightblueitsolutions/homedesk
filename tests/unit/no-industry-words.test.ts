// HomeDesk is for companies of any industry. A company sets its own words in Settings; the product's
// own texts name no line of work, not even as an example (build brief, rule 7; DL-6234).
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

const dir = join(__dirname, "../../src/locales/en");
const WORDS =
  /\b(?:patients?|medic\w*|clinic\w*|hospitals?|prescri\w*|health\w*|doctors?|physicians?|nurses?|nursing|pharmac\w*|laborator\w*|labs?|blood|diagnos\w*|therap\w*|surger\w*|surgical|dental|dentists?|vaccin\w*|syringes?|specimens?|dosage|ambulances?|salons?|plumb\w*|laundr\w*|bakery|bakeries|restaurants?)\b/gi;

const industryWords = (text: string): string[] =>
  [...text.replace(/\{[^}]*\}/g, " ").matchAll(WORDS)].map((m) => m[0]);

function scan(): string[] {
  const found: string[] = [];
  const walk = (node: unknown, path: string) => {
    if (typeof node === "string")
      for (const w of industryWords(node)) found.push(`${path}: "${w}"`);
    else if (node && typeof node === "object")
      for (const [k, v] of Object.entries(node)) walk(v, `${path}.${k}`);
  };
  for (const f of readdirSync(dir).filter((f) => f.endsWith(".json")))
    walk(JSON.parse(readFileSync(join(dir, f), "utf8")), f.replace(/\.json$/, ""));
  return found;
}

describe("words of one industry", () => {
  it("are recognised", () => {
    expect(industryWords("a photo of the prescription")).toEqual(["prescription"]);
    expect(industryWords("Clinics and Pharmacy")).toEqual(["Clinics", "Pharmacy"]);
    expect(industryWords("Labels, collaborate, {patient}")).toEqual([]);
  });

  it("stand in no text of the product", () => {
    expect(scan()).toEqual([]);
  });
});
