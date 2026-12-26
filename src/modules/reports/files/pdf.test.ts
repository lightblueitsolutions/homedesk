import { inflateSync } from "node:zlib";
import { describe, expect, it } from "vitest";
import { sampleDocument, SAMPLE_FORMATS, collect } from "./sample";
import { writePdf } from "./pdf/write";
import type { Cell } from "./document";

const pdf = async (over = {}) =>
  Buffer.from(await collect((sink) => writePdf(sampleDocument(over), SAMPLE_FORMATS, sink)));

/** Every object by number, from the list of positions at the end of the file. */
function objects(d: Buffer): Map<number, string> {
  const text = d.toString("latin1");
  const at = Number(/startxref\n(\d+)\n%%EOF\s*$/.exec(text)![1]);
  expect(text.slice(at, at + 4)).toBe("xref");
  const [, count] = /xref\n0 (\d+)\n/.exec(text.slice(at))!;
  const out = new Map<number, string>();
  const first = text.indexOf("\n", at + 5) + 1;
  for (let i = 1; i < Number(count); i++) {
    const pos = Number(text.slice(first + i * 20, first + i * 20 + 10));
    expect(text.slice(pos, pos + `${i} 0 obj`.length)).toBe(`${i} 0 obj`);
    out.set(i, text.slice(pos, text.indexOf("endobj", pos)));
  }
  return out;
}
/** The letters of the file, read back through its own letter tables as a reader does when copying. */
function letters(d: Buffer): string {
  const obj = objects(d);
  const stream = (o: string) => {
    const from = o.indexOf("stream\n") + 7;
    return inflateSync(Buffer.from(o.slice(from, o.lastIndexOf("\nendstream")), "latin1")).toString(
      "latin1",
    );
  };
  const ref = (o: string, key: string) =>
    obj.get(Number(new RegExp(`/${key} (\\d+) 0 R`).exec(o)?.[1]));
  const maps = new Map<string, Map<string, string>>();
  const fonts = [...obj.values()].find((o) => o.includes("/Font <<"))!;
  for (const [, name, id] of fonts.matchAll(/\/(F\d+) (\d+) 0 R/g)) {
    const m = new Map<string, string>();
    for (const [, g, u] of stream(ref(obj.get(Number(id))!, "ToUnicode")!).matchAll(
      /<([0-9A-F]{4})> <([0-9A-F]+)>/g,
    ))
      m.set(g!, Buffer.from(u!, "hex").swap16().toString("utf16le"));
    maps.set(name!, m);
  }
  let out = "\n";
  for (const o of obj.values()) {
    const content = /\/Type \/Page\b/.test(o)
      ? ref(o, "Contents")!
      : o.includes("/Subtype /Form")
        ? o
        : null;
    if (!content) continue;
    let font = "";
    let marked = false;
    for (const m of stream(content).matchAll(
      /\/(F\d+) [\d.]+ Tf|<FEFF([0-9A-F]+)>|<([0-9A-F]+)>|(\bET\b)|(\bEMC\b)/g,
    )) {
      if (m[1]) font = m[1];
      else if (m[2]) {
        out += Buffer.from(m[2], "hex").swap16().toString("utf16le");
        marked = true;
      } else if (m[5]) marked = false;
      else if (m[3]) {
        if (!marked) for (const g of m[3].match(/.{4}/g)!) out += maps.get(font)!.get(g) ?? "";
      } else out += "\n";
    }
    out += "\n";
  }
  return out;
}

describe("the PDF file", () => {
  it("holds the company, the filters, every row, the total row and the count", async () => {
    const text = letters(await pdf());
    for (const part of [
      "Demo Healthcare",
      "Collections",
      "1 Dec 2026 to 24 Dec 2026",
      "What was received.",
      "PD-1",
      "PD-2",
      "PD-3",
      "₹1,250.50",
      "-₹250.00",
      "24 Dec 2026",
      "Total",
      "3 rows",
      "Page 1 of",
    ])
      expect(text).toContain(part);
  });

  it("carries the letters of Malayalam, Hindi and Arabic names", async () => {
    const d = await pdf();
    const text = letters(d);
    for (const name of [
      "അനിൽ",
      "കുമാർ",
      "अनिल",
      "कुमार",
      [..."أحمد"].reverse().join(""),
      [..."علي"].reverse().join(""),
    ])
      expect(text).toContain(name);
    const fonts = d.toString("latin1").match(/\/BaseFont \/[A-Z]{6}\+[\w-]+/g)!;
    for (const name of ["NotoSansMalayalam", "NotoSansDevanagari", "NotoSansArabic"])
      expect(fonts.join(" ")).toContain(name);
    // Only the letters used are carried, so the file stays small.
    expect(d.length).toBeLessThan(120_000);
  });

  it("repeats the column names on every page and loses no row", async () => {
    const rows: Cell[][] = Array.from({ length: 300 }, (_, i) => [
      `R-${1000 + i}`,
      "Name",
      i,
      "2026-12-24",
      null,
    ]);
    const text = letters(
      await pdf({ sections: [{ ...sampleDocument().sections[0]!, rows: [rows], count: 300 }] }),
    );
    for (const r of rows) expect(text).toContain(r[0]);
    const pages = text.match(/Page \d+ of/g)!.length;
    expect(pages).toBeGreaterThan(4);
    expect(text.match(/\nOrder\n/g)!.length).toBe(pages);
    // "Page 3 of 7": the number of pages is known only at the end.
    expect(text).toContain(`\n${pages}\n`);
  });

  it("wraps a long note instead of cutting it", async () => {
    const note = Array.from({ length: 700 }, (_, i) => `word${i}`).join(" ");
    const text = letters(
      await pdf({
        sections: [
          { ...sampleDocument().sections[0]!, rows: [[["PD-9", "A", 1, null, note]]], count: 1 },
        ],
      }),
    );
    for (let i = 0; i < 700; i += 33) expect(text).toContain(`word${i}`);
    expect(text).toContain("word699");
  });

  it("never breaks a phone number, also when the columns are tight", async () => {
    const wide = Array.from({ length: 14 }, (_, i) => ({
      label: `Col ${i}`,
      type: "text" as const,
    }));
    const rows = [wide.map((_, i) => (i === 7 ? "+91 99000 20012" : "Demo Receptionist"))];
    const text = letters(
      await pdf({ sections: [{ columns: wide, rows: [rows], totals: null, count: 1 }] }),
    );
    expect(text).toContain("+91 99000 20012");
    // Words still go under each other, so the test stands in a tight table.
    expect(text).toContain("Demo\nReceptionist");
  });

  it("breaks a word that is wider than its column", async () => {
    const long = "x".repeat(400);
    const text = letters(
      await pdf({
        sections: [
          { ...sampleDocument().sections[0]!, rows: [[["PD-9", long, 1, null, null]]], count: 1 },
        ],
      }),
    );
    expect(text.match(/x/g)!.length).toBeGreaterThanOrEqual(400);
  });

  it("says so when there is nothing", async () => {
    expect(
      letters(
        await pdf({
          sections: [{ ...sampleDocument().sections[0]!, rows: [], totals: null, count: 0 }],
        }),
      ),
    ).toContain("Nothing in this period.");
  });

  it("draws a letter that turns into another one when it is composed", async () => {
    // These look plain, but their composed form is not: the text tools must be there for it.
    for (const mark of ["\u2329", "\u232A", "\u2ADC"])
      expect(
        (await pdf({ company: `A ${mark} B`, title: "T", lines: [], note: "", sections: [] }))
          .length,
      ).toBeGreaterThan(500);
  });
});
