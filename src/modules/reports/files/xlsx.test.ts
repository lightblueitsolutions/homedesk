import { inflateRawSync } from "node:zlib";
import { describe, expect, it } from "vitest";
import { sampleDocument, SAMPLE_FORMATS, collect } from "./sample";
import { bindFormats, FALLBACK_REGIONAL } from "@/core/regional/bound";
import { writeXlsx, MAX_SHEET_ROWS, columnName, sheetName } from "./xlsx";
import type { Cell } from "./document";

/** The files inside a zip, read from its list of contents at the end. */
function unzip(b: Uint8Array): Record<string, string> {
  const d = Buffer.from(b);
  const end = d.lastIndexOf(Buffer.from([0x50, 0x4b, 5, 6]));
  let at = d.readUInt32LE(end + 16);
  const out: Record<string, string> = {};
  for (let i = 0; i < d.readUInt16LE(end + 10); i++) {
    expect(d.readUInt32LE(at)).toBe(0x02014b50);
    const size = d.readUInt32LE(at + 20);
    const plain = d.readUInt32LE(at + 24);
    const name = d.subarray(at + 46, at + 46 + d.readUInt16LE(at + 28)).toString();
    const local = d.readUInt32LE(at + 42);
    const from = local + 30 + d.readUInt16LE(local + 26) + d.readUInt16LE(local + 28);
    const text = inflateRawSync(d.subarray(from, from + size));
    expect(text.length).toBe(plain);
    out[name] = text.toString("utf8");
    at += 46 + d.readUInt16LE(at + 28) + d.readUInt16LE(at + 30) + d.readUInt16LE(at + 32);
  }
  return out;
}
const xlsx = async (over = {}) =>
  unzip(await collect((sink) => writeXlsx(sampleDocument(over), SAMPLE_FORMATS, sink)));

describe("the Excel file", () => {
  it("holds the parts Excel needs", async () => {
    const files = await xlsx();
    expect(Object.keys(files).sort()).toEqual([
      "[Content_Types].xml",
      "_rels/.rels",
      "xl/_rels/workbook.xml.rels",
      "xl/styles.xml",
      "xl/workbook.xml",
      "xl/worksheets/sheet1.xml",
    ]);
  });

  it("holds the company, the filters, every row, the total row and the count", async () => {
    const sheet = (await xlsx())["xl/worksheets/sheet1.xml"]!;
    for (const text of [
      "Demo Healthcare",
      "Collections",
      "1 Dec 2026 to 24 Dec 2026",
      "What was received.",
      "PD-1",
      "PD-2",
      "PD-3",
      "Total",
      "3 rows",
      "അനിൽ കുമാർ",
      "अनिल कुमार",
      "أحمد علي",
    ])
      expect(sheet).toContain(text);
  });

  it("writes amounts as numbers and days as days", async () => {
    const sheet = (await xlsx())["xl/worksheets/sheet1.xml"]!;
    expect(sheet).toMatch(/<c r="C\d+" s="\d+"><v>1250.5<\/v><\/c>/);
    expect(sheet).toMatch(/<c r="C\d+" s="\d+"><v>-250<\/v><\/c>/);
    // 24 December 2026 is day 46380 in a spreadsheet.
    expect(sheet).toMatch(/<c r="D\d+" s="\d+"><v>46380<\/v><\/c>/);
  });

  it("writes a formula as text, never as a formula", async () => {
    const sheet = (await xlsx())["xl/worksheets/sheet1.xml"]!;
    expect(sheet).not.toContain("<f>");
    expect(sheet).toMatch(
      /t="inlineStr"><is><t xml:space="preserve">=HYPERLINK\(&quot;http:\/\/x&quot;\)<\/t>/,
    );
    const styles = (await xlsx())["xl/styles.xml"]!;
    expect(styles).toContain('quotePrefix="1"');
  });

  it("shows a date and time in the company's time zone", async () => {
    const files = await xlsx({
      sections: [
        {
          columns: [{ label: "At", type: "datetime" }],
          rows: [[["2026-12-24T20:00:00Z"]]],
          totals: null,
          count: 1,
        },
      ],
    });
    // 20:00 UTC is 01:30 the next day in India: 46381.0625.
    expect(files["xl/worksheets/sheet1.xml"]).toContain("<v>46381.0625</v>");
  });

  it("leaves out letters a spreadsheet cannot hold", async () => {
    const files = await xlsx({ company: "A\u0001B & <C>" });
    expect(files["xl/worksheets/sheet1.xml"]).toContain("AB &amp; &lt;C&gt;");
  });

  it("gives each table of a file with several its own sheet", async () => {
    const s = sampleDocument().sections[0]!;
    const files = await xlsx({
      sections: [
        { ...s, heading: "Orders" },
        { ...s, heading: "Bills: a/b [1]" },
        { ...s, heading: "orders" },
      ],
    });
    expect(files["xl/workbook.xml"]).toContain('name="Orders"');
    expect(files["xl/workbook.xml"]).toContain('name="Bills a b 1"');
    expect(files["xl/workbook.xml"]).toContain('name="orders 2"');
    expect(files["xl/worksheets/sheet3.xml"]).toContain("PD-3");
  });

  it("goes on in a second sheet when a sheet is full", async () => {
    function* rows(): Iterable<Cell[][]> {
      for (let i = 0; i < 7; i++) yield [[i]];
    }
    const files = await collect((sink) =>
      writeXlsx(
        sampleDocument({
          sections: [
            { columns: [{ label: "N", type: "int" }], rows: rows(), totals: [21], count: 7 },
          ],
        }),
        SAMPLE_FORMATS,
        sink,
        4,
      ),
    ).then(unzip);
    expect(files["xl/worksheets/sheet2.xml"]).toContain("<v>6</v>");
    expect(files["xl/worksheets/sheet1.xml"]).not.toContain("<v>6</v>");
    expect(files["xl/worksheets/sheet2.xml"]).toContain("7 rows");
    expect(MAX_SHEET_ROWS).toBeLessThan(1_048_576);
  });

  it("names columns the spreadsheet way", () => {
    expect([0, 25, 26, 51, 52, 701, 702].map(columnName)).toEqual([
      "A",
      "Z",
      "AA",
      "AZ",
      "BA",
      "ZZ",
      "AAA",
    ]);
  });

  it("groups Indian amounts of every size and keeps the minus sign", async () => {
    const amounts = [-99, 99999.99, 99999.996, -250000, 12345678.5, -1234567890, 123456789012];
    const files = unzip(
      await collect((sink) =>
        writeXlsx(
          sampleDocument({
            sections: [
              {
                columns: [{ label: "Amount", type: "money" }],
                rows: [amounts.map((n) => [n])],
                totals: [-250000],
                count: amounts.length,
              },
            ],
          }),
          bindFormats({ ...FALLBACK_REGIONAL, numberFormat: "indian" }),
          sink,
        ),
      ),
    );
    const styles = files["xl/styles.xml"]!;
    const codes = new Map(
      [...styles.matchAll(/numFmtId="(\d+)" formatCode="([^"]*)"/g)].map((m) => [m[1]!, m[2]!]),
    );
    const cells = [...styles.split("<cellXfs")[1]!.matchAll(/<xf numFmtId="(\d+)" fontId="(\d)"/g)];
    const used = [...files["xl/worksheets/sheet1.xml"]!.matchAll(/s="(\d+)"><v>/g)].map(
      (m) => cells[Number(m[1])]!,
    );
    const small = "#,##0.00";
    const lakh = "##\\,##\\,##0.00";
    const crore = `##\\,${lakh}`;
    expect(used.map((x) => codes.get(x[1]!))).toEqual([
      small,
      small,
      lakh,
      lakh,
      crore,
      `##\\,${crore}`,
      `##\\,##\\,${crore}`,
      lakh,
    ]);
    // Conditions in a format would leave out the minus sign.
    expect(styles).not.toContain("[&gt;");
    expect(used.at(-1)![2]).toBe("1");
  });

  it("shows points without a loose point behind a whole number, in lakhs too", async () => {
    const show = async (numberFormat: "indian" | "comma_dot") => {
      const points = [12, 12.5, 250000, 250000.25];
      const files = unzip(
        await collect((sink) =>
          writeXlsx(
            sampleDocument({
              sections: [
                {
                  columns: [{ label: "Points", type: "decimal" }],
                  rows: [points.map((n) => [n])],
                  totals: null,
                  count: points.length,
                },
              ],
            }),
            bindFormats({ ...FALLBACK_REGIONAL, numberFormat }),
            sink,
          ),
        ),
      );
      const styles = files["xl/styles.xml"]!;
      const codes = new Map(
        [...styles.matchAll(/numFmtId="(\d+)" formatCode="([^"]*)"/g)].map((m) => [m[1]!, m[2]!]),
      );
      const cells = [...styles.split("<cellXfs")[1]!.matchAll(/<xf numFmtId="(\d+)"/g)];
      return [...files["xl/worksheets/sheet1.xml"]!.matchAll(/s="(\d+)"><v>/g)].map((m) =>
        codes.get(cells[Number(m[1])]![1]!),
      );
    };
    expect(await show("indian")).toEqual([
      "#,##0",
      "#,##0.##",
      "##\\,##\\,##0",
      "##\\,##\\,##0.##",
    ]);
    expect(await show("comma_dot")).toEqual(["#,##0", "#,##0.##", "#,##0", "#,##0.##"]);
  });

  it("never gives a sheet a name Excel refuses", () => {
    const used = new Set<string>();
    expect(sheetName("Bills of the shop at the 27'th street", used)).toBe(
      "Bills of the shop at the 27",
    );
    expect(sheetName("Bills of the shop at the 2' then", new Set())).toBe(
      "Bills of the shop at the 2",
    );
    expect(sheetName("History", used).toLowerCase()).not.toBe("history");
    expect(sheetName("history", used).toLowerCase()).not.toBe("history");
  });
});
