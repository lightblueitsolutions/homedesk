import { describe, expect, it } from "vitest";
import { readTable, type Table } from "./table";
import { fileOf, makeXlsx, makeZip } from "./test-zip";

const texts = (t: Table, sheet = 0) => t.sheets[sheet]!.rows.map((r) => r.cells.map((c) => c.text));
const lines = (t: Table, sheet = 0) => t.sheets[sheet]!.rows.map((r) => r.line);
const fails = async (f: ReturnType<typeof fileOf>) => {
  try {
    await readTable(f);
  } catch (e) {
    return (e as { code?: string }).code;
  }
  return "read";
};

describe("a CSV file", () => {
  it("keeps the line number of the file, over empty lines and quoted line breaks", async () => {
    const t = await readTable(fileOf("a.csv", 'No,Net\r\n\r\n"A\n1",10\r\nA2,"1,250.50"\r\n'));
    expect(texts(t)).toEqual([
      ["No", "Net"],
      ["A\n1", "10"],
      ["A2", "1,250.50"],
    ]);
    expect(lines(t)).toEqual([1, 3, 5]);
  });

  it("finds out by itself what separates the columns", async () => {
    for (const s of [",", ";", "\t", "|"]) {
      const t = await readTable(fileOf("a.csv", `No${s}Net\nA1${s}"10${s}5"\nA2${s}7\n`));
      expect(texts(t)[1]).toEqual(["A1", `10${s}5`]);
    }
    // Commas inside the amounts do not make it a comma file.
    expect(texts(await readTable(fileOf("a.csv", "No;Net\nA1;1,180,00\nA2;2,360,00")))[1]).toEqual([
      "A1",
      "1,180,00",
    ]);
    // Nothing but the one amount to go by.
    expect(texts(await readTable(fileOf("a.csv", "101;1180,50\n102;20,75")))[0]).toEqual([
      "101",
      "1180,50",
    ]);
    // Excel's own first line about the separator is not data.
    expect(texts(await readTable(fileOf("a.csv", "sep=;\nNo;Net\nA1;5")))[0]).toEqual([
      "No",
      "Net",
    ]);
  });

  it("reads every usual encoding", async () => {
    const want = [["Bill", "Café ₹"]];
    expect(texts(await readTable(fileOf("a.csv", "\uFEFFBill,Café ₹")))).toEqual(want);
    const le = new Uint8Array(Buffer.from("\uFEFFBill,Café ₹", "utf16le"));
    expect(texts(await readTable(fileOf("a.csv", le)))).toEqual(want);
    const be = new Uint8Array(Buffer.from("\uFEFFBill,Café ₹", "utf16le").swap16());
    expect(texts(await readTable(fileOf("a.csv", be)))).toEqual(want);
    const noMark = new Uint8Array(Buffer.from("Bill,Net\nA1,5", "utf16le"));
    expect(texts(await readTable(fileOf("a.csv", noMark)))[1]).toEqual(["A1", "5"]);
    // An old Windows file: é is one byte there, which is not valid UTF-8.
    const win = new Uint8Array(Buffer.from("Bill,Caf\xe9", "latin1"));
    expect(texts(await readTable(fileOf("a.csv", win)))).toEqual([["Bill", "Café"]]);
  });

  it('reads ="0012" as the text 0012, and leaves other formulas as text', async () => {
    const t = await readTable(fileOf("a.csv", '="0012","=""0013""",=1+1'));
    expect(texts(t)).toEqual([["0012", "0013", "=1+1"]]);
  });

  it("reads a quote that is never closed without losing the lines after it", async () => {
    const t = await readTable(fileOf("a.csv", 'No,Name,Net\nA1,"Broken,10\nA2,Fine,20\n'));
    expect(t.brokenQuote).toBe(true);
    expect(texts(t)).toEqual([
      ["No", "Name", "Net"],
      ["A1", '"Broken', "10"],
      ["A2", "Fine", "20"],
    ]);
    expect(lines(t)).toEqual([1, 2, 3]);
  });
});

describe("a stray quote mark", () => {
  it("never swallows the lines after it, also when a later quote closes it", async () => {
    const t = await readTable(
      fileOf("a.csv", 'Bill No,Party,Net Amount\n1,"abc,100\n2,"def",200\n3,ghi,300\n'),
    );
    expect(texts(t).slice(1)).toEqual([
      ["1", '"abc', "100"],
      ["2", "def", "200"],
      ["3", "ghi", "300"],
    ]);
    expect(lines(t)).toEqual([1, 2, 3, 4]);
    expect(t.brokenQuote).toBe(true);
  });

  it("is told apart from a proper quote with spaces after it, and from inches", async () => {
    const t = await readTable(fileOf("a.csv", '"A" ,5" pipe,"say ""hi"""\n'));
    expect(texts(t)).toEqual([["A", '5" pipe', 'say "hi"']]);
    expect(t.brokenQuote).toBe(false);
  });

  it("is a quote also after a space, and a ditto mark is not one", async () => {
    const t = await readTable(fileOf("a.csv", '101, "Smith, John", 2, "1,180.00"\n'));
    expect(texts(t)).toEqual([["101", "Smith, John", " 2", "1,180.00"]]);
    const d = await readTable(fileOf("a.csv", '101,",1,500\n102,",1,600\n'));
    expect(texts(d)).toEqual([
      ["101", '"', "1", "500"],
      ["102", '"', "1", "600"],
    ]);
    expect(d.brokenQuote).toBe(true);
    // An address over two lines is one cell.
    const a = await readTable(fileOf("a.csv", 'A,"12, High Road\nKochi, Kerala",5\nB,x,6\n'));
    expect(texts(a)).toHaveLength(2);
    expect(a.brokenQuote).toBe(false);
  });

  it("does not make a large broken file slow", async () => {
    const started = Date.now();
    const t = await readTable(fileOf("a.csv", 'x,"y\n'.repeat(60_000)));
    expect(t.sheets[0]!.rows).toHaveLength(60_000);
    expect(Date.now() - started).toBeLessThan(3000);
  });
});

describe("an Excel file", () => {
  const styles =
    '<styleSheet><numFmts count="3"><numFmt numFmtId="164" formatCode="dd\\-mmm\\-yy"/><numFmt numFmtId="165" formatCode="0000"/><numFmt numFmtId="166" formatCode="&quot;Rs. &quot;#,##0.00"/></numFmts>' +
    '<cellXfs><xf numFmtId="0"/><xf numFmtId="14"/><xf numFmtId="164"/><xf numFmtId="165"/><xf numFmtId="166"/></cellXfs></styleSheet>';

  it("reads texts, numbers, days and the row numbers Excel shows", async () => {
    const t = await readTable(
      fileOf(
        "a.xlsx",
        makeXlsx(
          [
            {
              name: "Sales",
              data:
                '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="C1" t="inlineStr"><is><t>Net</t></is></c></row>' +
                '<row r="4"><c r="A4"><v>1012</v></c><c r="B4" s="1"><v>46000.75</v></c><c r="C4" s="4"><v>1180.0000000000002</v></c></row>' +
                '<row r="5"><c r="A5" s="3"><v>12</v></c><c r="B5" s="2"><v>46001</v></c><c r="C5"><v>-20</v></c></row>',
            },
          ],
          { shared: ["Bill &amp; No"], styles },
        ),
      ),
    );
    const rows = t.sheets[0]!.rows;
    expect(lines(t)).toEqual([1, 4, 5]);
    expect(rows[0]!.cells.map((c) => c.text)).toEqual(["Bill & No", "", "Net"]);
    expect(rows[1]!.cells[0]).toMatchObject({ text: "1012", number: 1012 });
    expect(rows[1]!.cells[1]).toMatchObject({ day: "2025-12-09" });
    expect(rows[1]!.cells[2]!.number).toBeCloseTo(1180, 6);
    // A number shown with leading zeros is read as it is shown.
    expect(rows[2]!.cells[0]!.text).toBe("0012");
    expect(rows[2]!.cells[1]!.day).toBe("2025-12-10");
  });

  it("reads a number the way its format shows it, and keeps what the format says beside it", async () => {
    const t = await readTable(
      fileOf(
        "a.xlsx",
        makeXlsx(
          [
            {
              name: "S",
              data: '<row r="1"><c r="A1" s="1"><v>12</v></c><c r="B1" s="2"><v>7</v></c><c r="C1" s="3"><v>200</v></c><c r="D1" s="4"><v>5</v></c><c r="E1" s="5"><v>12</v></c><c r="F1" s="6"><v>120045</v></c><c r="G1" s="7"><v>200</v></c><c r="H1" s="8"><v>12</v></c></row>',
            },
          ],
          {
            styles:
              '<styleSheet><numFmts><numFmt numFmtId="164" formatCode="&quot;INV-&quot;0000"/><numFmt numFmtId="165" formatCode="00\\/&quot;26&quot;"/><numFmt numFmtId="166" formatCode="#,##0.00&quot; Cr&quot;"/><numFmt numFmtId="167" formatCode="0"/><numFmt numFmtId="168" formatCode="&quot;INV-&quot;#"/><numFmt numFmtId="169" formatCode="00-0000"/><numFmt numFmtId="170" formatCode="#,##0.00 \\C\\r"/><numFmt numFmtId="171" formatCode="&quot;INV-&quot;General"/></numFmts>' +
              '<cellXfs><xf numFmtId="0"/><xf numFmtId="164"/><xf numFmtId="165"/><xf numFmtId="166"/><xf numFmtId="167"/><xf numFmtId="168"/><xf numFmtId="169"/><xf numFmtId="170"/><xf numFmtId="171"/></cellXfs></styleSheet>',
          },
        ),
      ),
    );
    const cells = t.sheets[0]!.rows[0]!.cells;
    expect(cells.map((c) => c.text)).toEqual([
      "INV-0012",
      "07/26",
      "200",
      "5",
      "INV-12",
      "12-0045",
      "200",
      "INV-12",
    ]);
    expect(cells[2]).toMatchObject({ number: 200, beside: " Cr" });
    expect(cells[6]!.beside).toContain("Cr");
  });

  it("does not fill a wide sheet with empty cells", async () => {
    const t = await readTable(
      fileOf(
        "a.xlsx",
        makeXlsx([
          { name: "S", data: '<row r="1"><c r="A1"><v>1</v></c><c r="XFD1" s="0"/></row>' },
        ]),
      ),
    );
    expect(t.sheets[0]!.rows[0]!.cells).toHaveLength(1);
  });

  it("knows the other calendar Excel can use", async () => {
    const t = await readTable(
      fileOf(
        "a.xlsx",
        makeXlsx([{ name: "S", data: '<row r="1"><c r="A1" s="1"><v>44538</v></c></row>' }], {
          styles,
          date1904: true,
        }),
      ),
    );
    expect(t.sheets[0]!.rows[0]!.cells[0]!.day).toBe("2025-12-09");
  });

  it("uses the saved answer of a formula, and says so when there is none", async () => {
    const t = await readTable(
      fileOf(
        "a.xlsx",
        makeXlsx([
          {
            name: "S",
            data: '<row r="1"><c r="A1"><f>5*2</f><v>10</v></c><c r="B1"><f>SUM(A1:A9)</f></c><c r="C1" t="e"><f>1/0</f><v>#DIV/0!</v></c></row>',
          },
        ]),
      ),
    );
    const [a, b, c] = t.sheets[0]!.rows[0]!.cells;
    expect(a).toMatchObject({ text: "10", number: 10 });
    expect(b).toMatchObject({ text: "", noAnswer: true });
    expect(c).toMatchObject({ text: "#DIV/0!", noAnswer: true });
  });

  it("offers every sheet with lines, not the hidden or empty ones", async () => {
    const row = '<row r="1"><c r="A1"><v>1</v></c></row>';
    const t = await readTable(
      fileOf(
        "a.xlsx",
        makeXlsx([
          { name: "Cover", data: "" },
          { name: "Old", data: row, hidden: true },
          { name: "April", data: row },
          { name: "May", data: row },
        ]),
      ),
    );
    expect(t.sheets.map((s) => s.name)).toEqual(["April", "May"]);
  });

  it("reads files whose parts are written with a prefix", async () => {
    const t = await readTable(
      fileOf(
        "a.xlsx",
        makeXlsx([{ name: "S", data: '<x:row r="2"><x:c r="A2"><x:v>7</x:v></x:c></x:row>' }], {
          prefix: "x",
        }),
      ),
    );
    expect(t.sheets[0]!.rows).toEqual([{ line: 2, cells: [{ text: "7", number: 7 }] }]);
  });

  it("looks at the content, not at the name", async () => {
    const x = makeXlsx([{ name: "S", data: '<row r="1"><c r="A1"><v>1</v></c></row>' }]);
    expect(texts(await readTable(fileOf("sales.csv", x)))).toEqual([["1"]]);
    expect(texts(await readTable(fileOf("sales.xlsx", "No,Net")))).toEqual([["No", "Net"]]);
  });
});

describe("a file that cannot be read says why", () => {
  it("old Excel, web pages, broken and empty files", async () => {
    expect(await fails(fileOf("a.xls", new Uint8Array([0xd0, 0xcf, 0x11, 0xe0, 1, 2, 3])))).toBe(
      "old_excel",
    );
    expect(await fails(fileOf("a.xls", "<html><table><tr><td>1</td></tr></table>"))).toBe(
      "web_page",
    );
    expect(await fails(fileOf("a.csv", "%PDF-1.7 ..."))).toBe("not_a_table");
    expect(await fails(fileOf("a.csv", new Uint8Array([0, 1, 2, 3, 250, 0, 9, 1])))).toBe(
      "not_a_table",
    );
    const whole = new Uint8Array(
      makeXlsx([{ name: "S", data: '<row r="1"><c r="A1"><v>1</v></c></row>' }]),
    );
    expect(await fails(fileOf("a.xlsx", whole.slice(0, whole.length - 60)))).toBe("broken");
    expect(await fails(fileOf("a.xlsx", makeZip({ "word/document.xml": "<a/>" })))).toBe(
      "not_a_table",
    );
    expect(await fails(fileOf("a.csv", ""))).toBe("empty");
    expect(await fails(fileOf("a.csv", "\n\n ,,\n"))).toBe("empty");
    expect(await fails(fileOf("a.xlsx", makeXlsx([{ name: "S", data: "" }])))).toBe("empty");
  });

  it("stops a small file that unpacks to something huge", async () => {
    const f = fileOf("a.xlsx", makeXlsx([{ name: "S", data: " ".repeat(130 * 1024 * 1024) }]));
    expect(await fails(f)).toBe("too_big");
  });
});
