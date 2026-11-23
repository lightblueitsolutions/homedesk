import { describe, expect, it } from "vitest";
import { deflateRawSync } from "node:zlib";
import {
  errorKeysFrom,
  formatDay,
  isoToZoned,
  isUnanswered,
  outcomeNeeds,
  tomorrowLocal,
  zonedToIso,
} from "./model";
import {
  buildLeadErrorCsv,
  chunkLeadRows,
  guessLeadMapping,
  importInParts,
  mergeLeadRows,
  parseCsv,
  parseXlsx,
  previewCounts,
  readSheet,
  toLeadRows,
} from "./lib/sheet";

describe("lead model", () => {
  it("reads a typed date-time in the company's time zone", () => {
    expect(zonedToIso("2026-11-24T10:30", "Asia/Kolkata")).toBe("2026-11-24T05:00:00.000Z");
    expect(zonedToIso("2026-11-24T10:30", "UTC")).toBe("2026-11-24T10:30:00.000Z");
    expect(zonedToIso("tomorrow", "Asia/Kolkata")).toBeNull();
    expect(zonedToIso("", "Asia/Kolkata")).toBeNull();
  });

  it("shows an instant as a date-time field value in the company's time zone", () => {
    expect(isoToZoned("2026-11-24T05:00:00.000Z", "Asia/Kolkata")).toBe("2026-11-24T10:30");
    expect(
      zonedToIso(isoToZoned("2026-03-08T12:15:00.000Z", "America/New_York"), "America/New_York"),
    ).toBe("2026-03-08T12:15:00.000Z");
  });

  it("defaults the next call to tomorrow at this time", () => {
    expect(tomorrowLocal(new Date("2026-11-23T05:00:00Z"), "Asia/Kolkata")).toBe(
      "2026-11-24T10:30",
    );
  });

  it("asks for the next call time on Call later and a reason on Not interested", () => {
    expect(outcomeNeeds("interested_later")).toEqual({ nextCall: true, reason: false });
    expect(outcomeNeeds("not_interested")).toEqual({ nextCall: false, reason: true });
    expect(outcomeNeeds("no_answer")).toEqual({ nextCall: false, reason: false });
    expect(isUnanswered("no_answer") && isUnanswered("not_reachable")).toBe(true);
    expect(isUnanswered("wrong_number")).toBe(false);
  });

  it("turns the database's refusals into language keys", () => {
    expect(errorKeysFrom({ hint: "lead_closed" })).toEqual(["lead_closed"]);
    expect(errorKeysFrom({ hint: "something_else", code: "42501" })).toEqual(["not_allowed"]);
    expect(errorKeysFrom({ hint: null, code: "P0001" })).toEqual(["failed"]);
    expect(errorKeysFrom(null)).toEqual(["failed"]);
  });

  it("writes a day without moving it across time zones", () => {
    expect(formatDay("2026-11-24", "America/Los_Angeles")).toBe("24 Nov 2026");
  });
});

describe("lead import file", () => {
  it("guesses the columns from the header row", () => {
    const m = guessLeadMapping(["Full Name", "Mobile No", "Locality", "PIN", "Remarks", "Other"]);
    expect(m).toEqual({ mobile: 1, name: 0, area_text: 2, pin_code: 3, notes: 4 });
    expect(guessLeadMapping(["a", "b"]).mobile).toBe(-1);
  });

  it("turns rows into import rows with their line numbers, leaving out blank rows", () => {
    const rows = parseCsv('mobile,name\n98470 12345,Asha\n,\n"9847012346","Biju, Jr"\n');
    const out = toLeadRows(rows.slice(1), guessLeadMapping(rows[0]!));
    expect(out).toEqual([
      { row: 2, mobile: "98470 12345", name: "Asha" },
      { row: 3, mobile: "9847012346", name: "Biju, Jr" },
    ]);
  });

  it("previews what the import will do: merged mobiles and rows with a problem", () => {
    const counts = previewCounts(
      [
        { row: 2, mobile: "9847012345", name: "Asha" },
        { row: 3, mobile: "+91 98470 12345" },
        { row: 4, mobile: "12" },
        { row: 5, mobile: "9847012347", pin_code: "#" },
        { row: 6, mobile: "9847012348", name: "x".repeat(121) },
        { row: 7, mobile: "9847012349" },
      ],
      "+91",
    );
    expect(counts).toEqual({
      rows: 6,
      leads: 2,
      merged: 1,
      invalid: [
        { row: 4, problem: "mobile_invalid" },
        { row: 5, problem: "pin_invalid" },
        { row: 6, problem: "text_too_long" },
      ],
    });
  });

  it("writes the rows not imported with the reason, never as formulas", () => {
    const csv = buildLeadErrorCsv(
      ["mobile", "name"],
      [
        ["98470", "=HYPERLINK()"],
        ["9847012345", "Ok"],
      ],
      [{ row: 2, message: "The mobile number is not valid." }],
      "Why not imported",
    );
    expect(csv).toBe(
      "mobile,name,Why not imported\r\n98470,'=HYPERLINK(),The mobile number is not valid.\r\n",
    );
  });
});

describe("lead import in parts (DL-611)", () => {
  it("merges repeated mobiles across the whole file and keeps rows with a problem", () => {
    const out = mergeLeadRows(
      [
        { row: 2, mobile: "9847012345", name: "Asha" },
        { row: 3, mobile: "12" },
        { row: 4, mobile: "+91 98470 12345", area_text: "Kochi", name: "Other" },
      ],
      "+91",
    );
    expect(out.merged).toBe(1);
    expect(out.rows).toEqual([
      { row: 2, mobile: "9847012345", name: "Asha", area_text: "Kochi" },
      { row: 3, mobile: "12" },
    ]);
  });

  it("keeps every part under 1,000 rows and about half a megabyte", () => {
    const rows = Array.from({ length: 5000 }, (_, i) => ({
      row: i + 2,
      mobile: `98${47000000 + i}`,
      notes: "n".repeat(150),
    }));
    const parts = chunkLeadRows(rows);
    expect(parts.flat()).toHaveLength(5000);
    for (const p of parts) {
      expect(p.length).toBeLessThanOrEqual(1000);
      expect(JSON.stringify(p).length).toBeLessThan(600 * 1024);
    }
    const wide = Array.from({ length: 400 }, (_, i) => ({
      row: i + 2,
      mobile: "9847012345",
      notes: "x".repeat(4000),
    }));
    for (const p of chunkLeadRows(wide)) expect(JSON.stringify(p).length).toBeLessThan(600 * 1024);
    // Malayalam is 3 bytes a letter: parts are measured in bytes, not letters (re-review).
    const bytes = (p: unknown[]) => new TextEncoder().encode(JSON.stringify(p)).length;
    const malayalam = Array.from({ length: 5000 }, (_, i) => ({
      row: i + 2,
      mobile: `98${47000000 + i}`,
      name: "ആശ",
      notes: "വീട്ടിൽ വന്ന് പരിശോധന വേണം. ".repeat(14).slice(0, 400),
    }));
    const mlParts = chunkLeadRows(malayalam);
    expect(mlParts.flat()).toHaveLength(5000);
    for (const p of mlParts) expect(bytes(p)).toBeLessThanOrEqual(512 * 1024 + 2);
  });

  it("adds up the parts, passing the batch and the leads made so far, and stops at a failed part", async () => {
    const part = (created: number) => ({
      ok: true as const,
      data: {
        batch_id: "b1",
        created,
        merged: 0,
        skipped: [{ row: 9, mobile: "x" }],
        skipped_at_same_time: 0,
        invalid: [],
      },
    });
    const calls: Array<[string | null, number]> = [];
    const ok = await importInParts(
      [[{ row: 2, mobile: "1" }], [{ row: 3, mobile: "2" }]],
      async (_r, b, o) => {
        calls.push([b, o]);
        return part(1);
      },
    );
    expect(calls).toEqual([
      [null, 0],
      ["b1", 1],
    ]);
    expect(ok.total).toEqual(
      expect.objectContaining({
        created: 2,
        skipped: [
          { row: 9, mobile: "x" },
          { row: 9, mobile: "x" },
        ],
      }),
    );
    expect(ok.failed).toBe(false);
    const bad = await importInParts<"failed">(
      [[{ row: 2, mobile: "1" }], [{ row: 3, mobile: "2" }]],
      async (_r, b) => (b ? { ok: false, errors: ["failed"] } : part(1)),
    );
    expect(bad).toEqual(expect.objectContaining({ failed: true, errors: ["failed"], sentRows: 1 }));
    const thrown = await importInParts([[{ row: 2, mobile: "1" }]], async () => {
      throw new Error("Body exceeded 1 MB limit");
    });
    expect(thrown).toEqual({ total: null, errors: null, failed: true, sentRows: 0 });
  });
});

// A minimal .xlsx: a zip of the parts Excel writes, one entry stored and the others deflated.
function zip(files: Record<string, string>, storeFirst = true): ArrayBuffer {
  const enc = new TextEncoder();
  const locals: Uint8Array[] = [];
  const centrals: Uint8Array[] = [];
  let offset = 0;
  Object.entries(files).forEach(([name, text], i) => {
    const raw = enc.encode(text);
    const stored = storeFirst && i === 0;
    const data = stored ? raw : new Uint8Array(deflateRawSync(raw));
    const nameBytes = enc.encode(name);
    const local = new Uint8Array(30 + nameBytes.length + data.length);
    const lv = new DataView(local.buffer);
    lv.setUint32(0, 0x04034b50, true);
    lv.setUint16(8, stored ? 0 : 8, true);
    lv.setUint32(18, data.length, true);
    lv.setUint32(22, raw.length, true);
    lv.setUint16(26, nameBytes.length, true);
    local.set(nameBytes, 30);
    local.set(data, 30 + nameBytes.length);
    const central = new Uint8Array(46 + nameBytes.length);
    const cv = new DataView(central.buffer);
    cv.setUint32(0, 0x02014b50, true);
    cv.setUint16(10, stored ? 0 : 8, true);
    cv.setUint32(20, data.length, true);
    cv.setUint32(24, raw.length, true);
    cv.setUint16(28, nameBytes.length, true);
    cv.setUint32(42, offset, true);
    central.set(nameBytes, 46);
    locals.push(local);
    centrals.push(central);
    offset += local.length;
  });
  const cdSize = centrals.reduce((n, c) => n + c.length, 0);
  const end = new Uint8Array(22);
  const ev = new DataView(end.buffer);
  ev.setUint32(0, 0x06054b50, true);
  ev.setUint16(8, centrals.length, true);
  ev.setUint16(10, centrals.length, true);
  ev.setUint32(12, cdSize, true);
  ev.setUint32(16, offset, true);
  const all = new Uint8Array(offset + cdSize + 22);
  let p = 0;
  for (const part of [...locals, ...centrals, end]) {
    all.set(part, p);
    p += part.length;
  }
  return all.buffer;
}

const workbook = {
  "xl/workbook.xml":
    '<workbook xmlns:r="r"><sheets><sheet name="Leads" sheetId="1" r:id="rId9"/></sheets></workbook>',
  "xl/_rels/workbook.xml.rels":
    '<Relationships><Relationship Id="rId9" Type="worksheet" Target="worksheets/sheet3.xml"/></Relationships>',
  "xl/sharedStrings.xml":
    "<sst><si><t>Mobile</t></si><si><t>Name</t></si><si><r><t>Asha </t></r><r><t>K &amp; Co</t></r></si></sst>",
  "xl/worksheets/sheet3.xml":
    "<worksheet><sheetData>" +
    '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c><c r="D1" t="inlineStr"><is><t>Pin</t></is></c></row>' +
    '<row r="2"><c r="A2"><v>9847012345</v></c><c r="B2" t="s"><v>2</v></c><c r="D2"><v>682001</v></c></row>' +
    '<row r="3"/>' +
    '<row r="4"><c r="A4"><v>9.847012346E9</v></c></row>' +
    "</sheetData></worksheet>",
  "xl/worksheets/sheet1.xml":
    "<worksheet><sheetData><row><c><v>wrong sheet</v></c></row></sheetData></worksheet>",
};

describe("Excel files", () => {
  it("reads the first sheet's cells, shared and inline text, and numbers as typed", async () => {
    const rows = await parseXlsx(zip(workbook));
    expect(rows).toEqual([
      ["Mobile", "Name", "", "Pin"],
      ["9847012345", "Asha K & Co", "", "682001"],
      ["9847012346"],
    ]);
  });

  it("picks the reader from the file name", async () => {
    const xlsx = zip(workbook, false);
    const asFile = (name: string, body: ArrayBuffer | string) => ({
      name,
      text: async () => (typeof body === "string" ? body : ""),
      arrayBuffer: async () => (typeof body === "string" ? new ArrayBuffer(0) : body),
    });
    expect((await readSheet(asFile("leads.XLSX", xlsx)))[1]![0]).toBe("9847012345");
    expect(await readSheet(asFile("leads.csv", "mobile\n9847012345\n"))).toEqual([
      ["mobile"],
      ["9847012345"],
    ]);
  });

  it("refuses a file that is not a zip", async () => {
    await expect(parseXlsx(new TextEncoder().encode("mobile,name").buffer)).rejects.toThrow();
  });
});
