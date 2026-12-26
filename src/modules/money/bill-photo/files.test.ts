import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

// The reader's files are served from our own address, so they are copies. They must stay the copies
// that belong to the installed version (docs/bill-photo-check.md says how to update them).
const hash = (path: string) => createHash("sha256").update(readFileSync(path)).digest("hex");
const { version } = JSON.parse(readFileSync("node_modules/tesseract.js/package.json", "utf8")) as {
  version: string;
};
const served = `public/bill-reader/${version}`;

describe("the bill reader's own files", () => {
  it("are the installed version's scripts", () => {
    expect(hash(`${served}/worker.min.js`)).toBe(
      hash("node_modules/tesseract.js/dist/worker.min.js"),
    );
    expect(hash(`${served}/tesseract-core-simd-lstm.wasm.js`)).toBe(
      hash("node_modules/tesseract.js-core/tesseract-core-simd-lstm.wasm.js"),
    );
  });

  it("have the language file that was measured, and their licences beside them", () => {
    const page = readFileSync("docs/bill-photo-check.md", "utf8");
    expect(page).toContain(hash(`${served}/eng.traineddata.gz`));
    for (const name of ["tesseract.js", "tesseract.js-core", "eng.traineddata"])
      expect(readFileSync(`${served}/LICENSE-${name}.txt`, "utf8")).toContain("Apache License");
  });

  it("are asked for only from our own address, in that version's folder", () => {
    const code = readFileSync("src/modules/money/bill-photo/reader.ts", "utf8");
    expect(code).toContain(`"/bill-reader/${version}"`);
    expect(code).not.toMatch(/https?:/);
  });
});
