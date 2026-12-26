import { describe, expect, it } from "vitest";
import { sampleDocument, SAMPLE_FORMATS, collect } from "./sample";
import { csvText, writeCsv } from "./csv";

const csv = async (over = {}) =>
  new TextDecoder("utf-8", { ignoreBOM: true }).decode(
    await collect((sink) => writeCsv(sampleDocument(over), SAMPLE_FORMATS, sink)),
  );

describe("the CSV file", () => {
  it("starts with the company, the report, the filters and what it counts", async () => {
    const lines = (await csv()).split("\r\n");
    expect(lines[0]).toBe("\uFEFFDemo Healthcare");
    expect(lines[1]).toBe("Collections");
    expect(lines).toContain('"1 Dec 2026 to 24 Dec 2026, all day"');
    expect(lines).toContain("What was received.");
  });

  it("holds every row, the total row and the row count", async () => {
    const text = await csv();
    expect(text).toContain("PD-1,Anil,1250.50,24 Dec 2026");
    expect(text).toContain("Total,,1000.50,");
    expect(text).toContain("3 rows");
  });

  it("writes text that starts like a formula as text, and leaves amounts as numbers", async () => {
    const text = await csv();
    expect(text).toContain('"\'=HYPERLINK(""http://x"")"');
    expect(text).toContain("'+919700009501");
    expect(text).toContain("'@cmd");
    expect(text).toContain(",-250.00,");
    expect(text).not.toContain("'-250");
  });

  it("also when the sign is a wide one, or stands behind marks nobody sees", () => {
    for (const s of [
      "\uFF1D1+1",
      "\uFF0B1",
      "\uFF0D1",
      "\uFF20cmd",
      "\u0001=1",
      "\u200B=1",
      " \u0000 @x",
    ])
      expect(csvText(s)).toBe(`'${s}`);
    for (const s of ["Anil", "a=b", "1-2"]) expect(csvText(s)).toBe(s);
  });

  it("keeps a semicolon inside its cell where a spreadsheet splits on it", () => {
    expect(csvText("Anil;=1+1")).toBe('"Anil;=1+1"');
  });

  it("keeps commas, quotes and new lines inside a cell", async () => {
    expect(await csv()).toContain('"Line one\nline ""two"", end"');
  });

  it("keeps names in every script", async () => {
    const text = await csv();
    for (const name of ["അനിൽ കുമാർ", "अनिल कुमार", "أحمد علي"]) expect(text).toContain(name);
  });
});
