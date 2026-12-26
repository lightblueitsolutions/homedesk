// Audit FEAT-01: what a person reads is printed in the company's own style. New code uses
// useFormats() (client) or getFormats() (server) from core/regional. The list holds the files that
// still print by hand, or that only work out a calendar day. It may only get shorter.
import { readdirSync, readFileSync } from "node:fs";
import { join, relative, sep } from "node:path";
import { describe, expect, it } from "vitest";
import waiting from "./display-formats.waiting.json";

const root = process.cwd();
const BY_HAND =
  /Intl\.(?:DateTimeFormat|NumberFormat)\b|\.toLocale(?:String|DateString|TimeString)\(|from "@\/core\/dates"|import \{[^}]*\bformatMoney\b[^}]*\} from "@\/modules\/money\/model"/g;

function sources(dir: string): string[] {
  return readdirSync(dir, { withFileTypes: true }).flatMap((e) => {
    const p = join(dir, e.name);
    if (e.isDirectory()) return sources(p);
    return /\.tsx?$/.test(e.name) && !e.name.includes(".test.") ? [p] : [];
  });
}

describe("dates, times, numbers and amounts", () => {
  it("are printed by core/regional, except in the files on the shrinking list", () => {
    const found: Record<string, number> = {};
    for (const file of sources(join(root, "src"))) {
      const path = relative(root, file).split(sep).join("/");
      if (path.startsWith("src/core/regional/") || path === "src/core/dates.ts") continue;
      const n = readFileSync(file, "utf8").match(BY_HAND)?.length ?? 0;
      if (n) found[path] = n;
    }
    // A new file or a higher number: use core/regional. A lower number: lower it in the list too.
    expect(found).toEqual(waiting);
  });
  it("take useFormats() only in client files; a server screen is given its formats", () => {
    const wrong = sources(join(root, "src"))
      .filter((file) => {
        const text = readFileSync(file, "utf8");
        return (
          /\buseFormats\(\)/.test(text.replace(/\/\/.*|\/\*[\s\S]*?\*\//g, "")) &&
          !/^"use client"/m.test(text)
        );
      })
      .map((file) => relative(root, file));
    expect(wrong).toEqual([]);
  });
});
